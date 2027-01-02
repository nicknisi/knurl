#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/hid/IOHIDManager.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#include <math.h>
#include "bus.h"
#include "voice.h"

#ifndef KN_NOW_NS
#define KN_NOW_NS() clock_gettime_nsec_np(CLOCK_MONOTONIC)
#endif
#ifndef KN_MOD_FLAGS
#define KN_MOD_FLAGS() (CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) & \
    (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift))
#endif
#ifndef KN_MOUSE_BUTTONS
#define KN_MOUSE_BUTTONS() \
    ((CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonLeft) ? 1u : 0u) | \
     (CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonRight) ? 2u : 0u))
#endif

static IOHIDManagerRef manager, mouse_manager;
static IOHIDDeviceRef mouse;
static bool detect_au, detect_mx;

// macOS vertical smooth-scroll physics: emits gesture phases for native elastic
// overscroll and velocity-based acceleration with 120 Hz momentum decay.
enum { SCROLL_IDLE = 0, SCROLL_ACTIVE = 1, SCROLL_MOMENTUM = 2 };

static struct {
    int state;
    double vel;
    double raw_speed;
    double pending;
    double carry;
    double stroke_raw;
    int dir;
    uint64_t last_in_ns;
    uint64_t last_tick_ns;
    CGEventFlags flags;
    uint32_t buttons;
    bool mom_began;
    bool mom_armed;
    bool no_physics;
} vscroll;

static CFRunLoopTimerRef scroll_timer;
static void scroll_cancel(void);

static void keyboard_report(void *ctx, IOReturn status, void *sender, IOHIDReportType type,
                            uint32_t id, uint8_t *bytes, CFIndex size) {
    (void)ctx; (void)sender;
    if (status != kIOReturnSuccess) { lost = true; return; }
    if (type != kIOHIDReportTypeInput || id != 3) return;
    int event = voice_event(&voice_held, bytes, size);
    if (event) enqueue(event);
}

static void input(void *ctx, IOReturn status, void *sender, IOHIDValueRef value) {
    (void)ctx; (void)sender;
    if (status != kIOReturnSuccess) { lost = true; return; }
    IOHIDElementRef element = IOHIDValueGetElement(value);
    uint32_t page = IOHIDElementGetUsagePage(element);
    uint32_t id = IOHIDElementGetUsage(element);
    // Never interpret the receiver's vendor reports as keyboard values.
    if (page != kHIDPage_KeyboardOrKeypad && page != kHIDPage_GenericDesktop) return;
    if (IOHIDValueGetLength(value) > (CFIndex)sizeof(int32_t)) return;
    CFIndex v = IOHIDValueGetIntegerValue(value);
    int event;
    CFIndex count = 1;
    if (page == kHIDPage_KeyboardOrKeypad && id >= 4 && id <= 255) {
        event = v ? (int)id : -(int)id;
    } else if (page == kHIDPage_GenericDesktop && id == kHIDUsage_GD_Wheel && v) {
        event = v > 0 ? WHEEL_UP : WHEEL_DOWN;
        count = labs(v);
    } else {
        return;
    }
    while (!lost && count-- > 0) enqueue(event);
}

static void connected(void *ctx, IOReturn status, void *sender, IOHIDDeviceRef device) {
    (void)sender;
    if (status != kIOReturnSuccess) return;
    if (ctx == &manager) enqueue(detect_au ? OFFER_AU : AU_ON);
    else if (detect_mx) enqueue(OFFER_MX);
    else if (!mouse) {
        mouse = (IOHIDDeviceRef)CFRetain(device);
        enqueue(MX_ON);
    }
}

static void removed(void *ctx, IOReturn status, void *sender, IOHIDDeviceRef device) {
    (void)status; (void)sender;
    if (ctx == &manager && !detect_au) { voice_held = false; enqueue(AU_OFF); }
    else if (device == mouse) {
        scroll_cancel();
        CFRelease(mouse);
        mouse = NULL;
        reply_state = -1;
        enqueue(MX_OFF);
    }
}

static void mouse_report(void *ctx, IOReturn status, void *sender, IOHIDReportType type,
                         uint32_t id, uint8_t *bytes, CFIndex size) {
    (void)ctx;
    if (!mouse || (sender != mouse && sender != mouse_manager) ||
        status || type != kIOHIDReportTypeInput || id != 0x11) return;
    mx_input(bytes, size);
}

static bool mx_write(const uint8_t frame[20]) {
    return mouse && IOHIDDeviceSetReport(mouse, kIOHIDReportTypeOutput, 0x11, frame, 20) == kIOReturnSuccess;
}

static void pump(int ms) {
    if (!manager && !mouse_manager) { poll(NULL, 0, ms); return; }
    @autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, ms / 1000.0, true); }
}

static bool start_manager(IOHIDManagerRef *slot, bool exclusive, bool passive) {
    IOHIDManagerRegisterDeviceMatchingCallback(*slot, connected, slot);
    IOHIDManagerRegisterDeviceRemovalCallback(*slot, removed, slot);
    IOHIDManagerScheduleWithRunLoop(*slot, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    // Matching notifications don't need an open device or input reports.
    if (passive) return true;
    IOReturn result = IOHIDManagerOpen(*slot, exclusive ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone);
    if (result) fprintf(stderr, "knurl: %s unavailable (%#x); check Input Monitoring and other remappers\n",
                        exclusive ? "AU05" : "MX Master 4", result);
    return !result;
}

bool kn_start(bool monitor, bool keypad, bool mx4, bool discover) {
    @autoreleasepool {
        reset_bus();
        detect_au = discover && !keypad;
        detect_mx = discover && !mx4;
        if (!monitor && (keypad || mx4) && !CGPreflightPostEventAccess()) {
            CGRequestPostEventAccess();
            fprintf(stderr, "knurl: shortcut output needs Accessibility for the launching app in Privacy & Security\n");
            return false;
        }
        bool ok = !keypad && !mx4 && !discover;
        if (keypad || detect_au) {
            manager = IOHIDManagerCreate(NULL, kIOHIDOptionsTypeNone);
            if (!manager) return false;
            NSDictionary *match = @{ @kIOHIDVendorIDKey: @(AU_VENDOR), @kIOHIDProductIDKey: @(AU_PRODUCT),
                                     @kIOHIDPrimaryUsagePageKey: @(kHIDPage_Consumer) };
            IOHIDManagerSetDeviceMatching(manager, (__bridge CFDictionaryRef)match);
            if (keypad) {
                IOHIDManagerRegisterInputReportCallback(manager, keyboard_report, NULL);
                IOHIDManagerRegisterInputValueCallback(manager, input, NULL);
            }
            ok = start_manager(&manager, true, detect_au);
        }
        if (mx4 || detect_mx) {
            mouse_manager = IOHIDManagerCreate(NULL, kIOHIDOptionsTypeNone);
            if (!mouse_manager) return ok;
            // Match the HID++ collection only. Never seize the pointing device.
            NSMutableArray *matches = [NSMutableArray array];
            for (NSNumber *pid in @[@0xb042, @0xb048]) {
                for (NSNumber *page in @[@0xff43, @0xff00]) {
                    [matches addObject:@{ @kIOHIDVendorIDKey: @0x046d, @kIOHIDProductIDKey: pid,
                                         @kIOHIDDeviceUsagePageKey: page }];
                }
            }
            IOHIDManagerSetDeviceMatchingMultiple(mouse_manager, (__bridge CFArrayRef)matches);
            if (mx4) IOHIDManagerRegisterInputReportCallback(mouse_manager, mouse_report, NULL);
            ok = start_manager(&mouse_manager, false, detect_mx) || ok;
        }
        return ok;
    }
}

static void close_manager(IOHIDManagerRef ref) {
    if (!ref) return;
    IOHIDManagerUnscheduleFromRunLoop(ref, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    IOHIDManagerClose(ref, kIOHIDOptionsTypeNone);
    CFRelease(ref);
}

void kn_close(void) {
    scroll_cancel();
    close_manager(manager);
    close_manager(mouse_manager);
    if (mouse) CFRelease(mouse);
    mouse = NULL;
    manager = mouse_manager = NULL;
}

bool kn_send(int32_t event) {
    if (event > 0 && vscroll.state == SCROLL_MOMENTUM) scroll_cancel();
    static const CGEventFlags masks[] = {
        kCGEventFlagMaskControl | NX_DEVICELCTLKEYMASK, kCGEventFlagMaskShift | NX_DEVICELSHIFTKEYMASK,
        kCGEventFlagMaskAlternate | NX_DEVICELALTKEYMASK, kCGEventFlagMaskCommand | NX_DEVICELCMDKEYMASK,
        kCGEventFlagMaskControl | NX_DEVICERCTLKEYMASK, kCGEventFlagMaskShift | NX_DEVICERSHIFTKEYMASK,
        kCGEventFlagMaskAlternate | NX_DEVICERALTKEYMASK, kCGEventFlagMaskCommand | NX_DEVICERCMDKEYMASK,
        kCGEventFlagMaskSecondaryFn,
    };
    static bool held[9];
    int key = abs(event);
    CGEventRef e;
    if (key >= 260 && key <= 262) {
        CGEventRef cursor = CGEventCreate(NULL);
        if (!cursor) return false;
        CGPoint point = CGEventGetLocation(cursor);
        CFRelease(cursor);
        e = CGEventCreateMouseEvent(NULL, event > 0 ? kCGEventOtherMouseDown : kCGEventOtherMouseUp,
                                    point, (CGMouseButton)(key - 258));
    } else if (key == 258 || key == 259) {
        e = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, 0, key == 258 ? 24 : -24, 0);
    } else if (key == WHEEL_UP || key == WHEEL_DOWN) {
        e = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitLine, 1, key == WHEEL_UP ? 1 : -1, 0, 0);
    } else {
        if (key >= 256 || (!codes[key] && key != 4)) return false;
        e = CGEventCreateKeyboardEvent(NULL, codes[key], event > 0);
        if (key >= 224 && key <= 232) held[key - 224] = event > 0;
    }
    if (!e) return false;
    CGEventFlags flags = 0;
    for (int i = 0; i < 9; i++) if (held[i]) flags |= masks[i];
    if (key >= 79 && key <= 82) flags |= kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn;
    if (key >= 224 && key <= 232) CGEventSetType(e, kCGEventFlagsChanged);
    if (key < 256 || key >= 260) CGEventSetFlags(e, flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    return true;
}

static bool post_scroll(int32_t dx, int32_t dy, uint32_t phase, uint32_t momentum) {
    if (!dx && !dy && !phase && !momentum) return true;
    CGEventRef e = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, dy, dx, 0);
    if (!e) return false;
    if (phase) CGEventSetIntegerValueField(e, kCGScrollWheelEventScrollPhase, phase);
    if (momentum) CGEventSetIntegerValueField(e, kCGScrollWheelEventMomentumPhase, momentum);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    return true;
}

static void scroll_timer_stop(void) {
    if (!scroll_timer) return;
    CFRunLoopTimerInvalidate(scroll_timer);
    CFRelease(scroll_timer);
    scroll_timer = NULL;
}

static void scroll_reset(void) {
    scroll_timer_stop();
    memset(&vscroll, 0, sizeof(vscroll));
}

static void scroll_cancel(void) {
    if (vscroll.state == SCROLL_ACTIVE) {
        post_scroll(0, 0, kCGScrollPhaseEnded, 0);
    } else if (vscroll.state == SCROLL_MOMENTUM && vscroll.mom_began) {
        post_scroll(0, 0, 0, kCGMomentumScrollPhaseEnd);
    }
    scroll_reset();
}

static const double SCROLL_FOLLOW_FAST_TAU = 0.036;
static const double SCROLL_MOM_MIN_SPEED = 600.0;

static double scroll_accel(double raw_speed) {
    if (raw_speed <= 480.0) return 1.0;
    double excess = (raw_speed - 480.0) / 1400.0;
    double a = 1.0 + 1.05 * pow(excess, 1.2);
    return a > 2.6 ? 2.6 : a;
}

static void scroll_step(uint64_t now_ns, CGEventFlags flags, uint32_t buttons) {
    static const uint64_t GRACE_FAST_NS = 36000000ULL;
    static const uint64_t GRACE_SLOW_NS = 75000000ULL;
    static const double FOLLOW_SLOW_TAU = 0.024;
    static const double MOM_TAU = 0.25;
    static const double MOM_MIN_VEL = 480.0;
    static const double MOM_STOP_VEL = 55.0;
    static const double MAX_VEL = 6000.0;

    if (vscroll.state == SCROLL_IDLE || now_ns <= vscroll.last_tick_ns) return;
    double dt = (double)(now_ns - vscroll.last_tick_ns) / 1e9;
    if (dt < 0.002) return;
    if (dt > 0.05) dt = 0.05;
    vscroll.last_tick_ns = now_ns;

    if (vscroll.state == SCROLL_ACTIVE) {
        uint64_t since = now_ns > vscroll.last_in_ns ? (now_ns - vscroll.last_in_ns) : 0;
        uint64_t grace = vscroll.mom_armed ? GRACE_FAST_NS : GRACE_SLOW_NS;
        bool fresh = since < grace;

        double tau = vscroll.mom_armed ? SCROLL_FOLLOW_FAST_TAU : FOLLOW_SLOW_TAU;
        double step = vscroll.pending * (1.0 - exp(-dt / tau));
        if (!fresh && !vscroll.mom_armed && fabs(vscroll.pending) < 1.5) step = vscroll.pending;
        vscroll.pending -= step;

        double inst_vel = step / dt;
        vscroll.vel = vscroll.vel * 0.40 + inst_vel * 0.60;

        vscroll.carry += step;
        int32_t px = (int32_t)trunc(vscroll.carry);
        vscroll.carry -= (double)px;
        if (px != 0) post_scroll(0, px, kCGScrollPhaseChanged, 0);

        if (!fresh) {
            if (flags != vscroll.flags) {
                scroll_cancel();
                return;
            }
            bool can_coast = !vscroll.no_physics && buttons == vscroll.buttons;
            double mag = fmin(fabs(vscroll.vel), fabs(inst_vel));
            if (mag > MAX_VEL) mag = MAX_VEL;
            if (can_coast && vscroll.mom_armed && vscroll.raw_speed >= SCROLL_MOM_MIN_SPEED &&
                mag >= MOM_MIN_VEL && ((inst_vel > 0) == (vscroll.dir > 0))) {
                post_scroll(0, 0, kCGScrollPhaseEnded, 0);
                vscroll.state = SCROLL_MOMENTUM;
                vscroll.vel = (double)vscroll.dir * mag;
                vscroll.pending = 0;
                vscroll.carry = 0;
                vscroll.mom_began = false;
                return;
            }
            vscroll.mom_armed = false;
            if (fabs(vscroll.pending) < 0.5) {
                int32_t rem = (int32_t)llround(vscroll.pending + vscroll.carry);
                if (rem != 0) post_scroll(0, rem, kCGScrollPhaseChanged, 0);
                post_scroll(0, 0, kCGScrollPhaseEnded, 0);
                scroll_reset();
            }
        }
        return;
    }

    if (vscroll.state == SCROLL_MOMENTUM) {
        if (flags != vscroll.flags || buttons != vscroll.buttons) {
            scroll_cancel();
            return;
        }
        double v_next = vscroll.vel * exp(-dt / MOM_TAU);
        double step = 0.5 * (vscroll.vel + v_next) * dt;
        vscroll.vel = v_next;
        vscroll.carry += step;
        int32_t px = (int32_t)trunc(vscroll.carry);
        vscroll.carry -= (double)px;
        if (px != 0) {
            uint32_t mph = vscroll.mom_began ? kCGMomentumScrollPhaseContinue : kCGMomentumScrollPhaseBegin;
            vscroll.mom_began = true;
            post_scroll(0, px, 0, mph);
        }
        if (fabs(vscroll.vel) < MOM_STOP_VEL) {
            if (vscroll.mom_began) post_scroll(0, 0, 0, kCGMomentumScrollPhaseEnd);
            scroll_reset();
        }
    }
}

static void scroll_timer_cb(CFRunLoopTimerRef timer, void *info) {
    (void)timer; (void)info;
    scroll_step(KN_NOW_NS(), KN_MOD_FLAGS(), KN_MOUSE_BUTTONS());
}

static void scroll_timer_start(void) {
    if (scroll_timer) return;
    double step = 1.0 / 120.0;
    scroll_timer = CFRunLoopTimerCreate(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + step,
                                        step, 0, 0, scroll_timer_cb, NULL);
    if (scroll_timer) CFRunLoopAddTimer(CFRunLoopGetCurrent(), scroll_timer, kCFRunLoopCommonModes);
}

static bool scroll_feed(int32_t dy, uint64_t now_ns, CGEventFlags flags, uint32_t buttons) {
    static const double MOM_MIN_STROKE = 65.0;

    int dir = dy > 0 ? 1 : -1;
    bool zoom_mod = (flags & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl)) != 0;

    if (vscroll.state == SCROLL_MOMENTUM) {
        if (vscroll.mom_began) post_scroll(0, 0, 0, kCGMomentumScrollPhaseEnd);
        vscroll.state = SCROLL_IDLE;
        vscroll.mom_began = false;
        if (dir != vscroll.dir || zoom_mod) {
            vscroll.vel = 0;
            vscroll.raw_speed = 0;
            vscroll.pending = 0;
            vscroll.carry = 0;
            vscroll.stroke_raw = 0;
            vscroll.mom_armed = false;
        } else {
            vscroll.pending = vscroll.vel * SCROLL_FOLLOW_FAST_TAU * 0.85;
            vscroll.carry = 0;
        }
    } else if (vscroll.state == SCROLL_ACTIVE && dir != vscroll.dir) {
        vscroll.vel = 0;
        vscroll.raw_speed = 0;
        vscroll.pending = 0;
        vscroll.carry = 0;
        vscroll.stroke_raw = 0;
        vscroll.mom_armed = false;
    }

    bool continuing = (vscroll.last_in_ns != 0 && dir == vscroll.dir && now_ns > vscroll.last_in_ns &&
                       (now_ns - vscroll.last_in_ns) <= 120000000ULL);
    if (continuing && !zoom_mod) {
        double dt = (double)(now_ns - vscroll.last_in_ns) / 1e9;
        if (dt < 0.006) dt = 0.006;
        double inst = fabs((double)dy) / dt;
        double alpha = exp(-dt / 0.045);
        vscroll.raw_speed = vscroll.raw_speed * alpha + inst * (1.0 - alpha);
    } else {
        vscroll.raw_speed = 0.0;
        vscroll.stroke_raw = 0.0;
        vscroll.mom_armed = false;
    }

    double a = zoom_mod ? 1.0 : scroll_accel(vscroll.raw_speed);
    vscroll.pending += (double)dy * a;
    vscroll.stroke_raw += fabs((double)dy);
    vscroll.dir = dir;
    vscroll.last_in_ns = now_ns;
    vscroll.flags = flags;
    vscroll.buttons = buttons;
    vscroll.no_physics = zoom_mod;

    if (!zoom_mod && vscroll.raw_speed >= SCROLL_MOM_MIN_SPEED && vscroll.stroke_raw >= MOM_MIN_STROKE) {
        vscroll.mom_armed = true;
    }

    if (vscroll.state == SCROLL_IDLE) {
        vscroll.state = SCROLL_ACTIVE;
        vscroll.last_tick_ns = now_ns;
        double step = vscroll.pending * 0.30;
        if (fabs(step) < 1.0) step = (double)dir;
        if (fabs(step) > fabs(vscroll.pending)) step = vscroll.pending;
        vscroll.pending -= step;
        vscroll.carry += step;
        int32_t px = (int32_t)trunc(vscroll.carry);
        if (px == 0) px = dir;
        vscroll.carry -= (double)px;
        vscroll.vel = (double)px * 120.0;
        if (!post_scroll(0, px, kCGScrollPhaseBegan, 0)) {
            scroll_reset();
            return false;
        }
        scroll_timer_start();
    }
    return true;
}

bool kn_scroll(int32_t dx, int32_t dy, uint8_t phase) {
    if (!dx && !dy && !phase) return true;
    if (phase || dx) {
        scroll_cancel();
        return post_scroll(dx, dy, phase, 0);
    }
    return scroll_feed(dy, KN_NOW_NS(), KN_MOD_FLAGS(), KN_MOUSE_BUTTONS());
}

bool kn_mission_control(void) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:@"/System/Applications/Mission Control.app"];
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:cfg completionHandler:nil];
        return true;
    }
}

uint64_t kn_front(uint8_t *buf, size_t size) {
    @autoreleasepool {
        NSString *app = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier;
        return [app getCString:(char *)buf maxLength:size encoding:NSUTF8StringEncoding] ? strlen((char *)buf) : 0;
    }
}

bool kn_mic(void) {
    AudioObjectPropertyAddress devices = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectPropertyAddress streams = { kAudioDevicePropertyStreams, kAudioDevicePropertyScopeInput, 0 };
    AudioObjectPropertyAddress name = { kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectPropertyAddress input = { kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectID system = kAudioObjectSystemObject, selected = kAudioObjectUnknown;
    UInt32 size;
    if (AudioObjectGetPropertyDataSize(system, &devices, 0, NULL, &size)) return false;
    AudioObjectID *ids = malloc(size);
    if (!ids) return false;
    if (AudioObjectGetPropertyData(system, &devices, 0, NULL, &size, ids)) { free(ids); return false; }
    for (size_t i = 0; i < size / sizeof(*ids); i++) {
        UInt32 n;
        if (AudioObjectGetPropertyDataSize(ids[i], &streams, 0, NULL, &n) || !n) continue;
        CFStringRef label = NULL;
        n = sizeof(label);
        if (AudioObjectGetPropertyData(ids[i], &name, 0, NULL, &n, &label) || !label) continue;
        bool match = CFStringFind(label, CFSTR("AU05"), kCFCompareCaseInsensitive).location != kCFNotFound;
        CFRelease(label);
        if (!match) continue;
        if (selected != kAudioObjectUnknown) { free(ids); return false; }
        selected = ids[i];
    }
    free(ids);
    return selected != kAudioObjectUnknown &&
        AudioObjectSetPropertyData(system, &input, 0, NULL, sizeof(selected), &selected) == noErr;
}
