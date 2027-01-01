#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/hid/IOHIDManager.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#include "bus.h"
#include "voice.h"

static IOHIDManagerRef manager, mouse_manager;
static IOHIDDeviceRef mouse;
static bool detect_au, detect_mx;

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
    close_manager(manager);
    close_manager(mouse_manager);
    if (mouse) CFRelease(mouse);
    mouse = NULL;
    manager = mouse_manager = NULL;
}

bool kn_send(int32_t event) {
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

bool kn_scroll(int32_t dx, int32_t dy, uint8_t phase) {
    if (!dx && !dy && !phase) return true;
    CGEventRef e = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel, 2, dy, dx, 0);
    if (!e) return false;
    if (phase) CGEventSetIntegerValueField(e, kCGScrollWheelEventScrollPhase, phase);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    return true;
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
