#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/hid/IOHIDManager.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#include "keys.h"
#include "voice.h"

static IOHIDManagerRef manager;
static int queue[128];
static size_t head, tail;
static bool lost;

// The callbacks and au_next all run on the same CFRunLoop thread.
static void enqueue(int event) {
    if (tail - head == 128) { lost = true; return; }
    queue[tail++ % 128] = event;
}

static void keyboard_report(void *ctx, IOReturn status, void *sender, IOHIDReportType type,
                            uint32_t id, uint8_t *bytes, CFIndex size) {
    (void)ctx; (void)sender;
    static bool held;
    if (status != kIOReturnSuccess) { lost = true; return; }
    if (type != kIOHIDReportTypeInput || id != 3) return;
    int event = voice_event(&held, bytes, size);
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

static void removed(void *ctx, IOReturn result, void *sender, IOHIDDeviceRef device) {
    (void)ctx; (void)result; (void)sender; (void)device;
    lost = true;
}

bool au_start(bool monitor) {
    @autoreleasepool {
        manager = IOHIDManagerCreate(NULL, kIOHIDOptionsTypeNone);
        if (!manager) return false;
        NSDictionary *match = @{ @kIOHIDVendorIDKey: @(AU_VENDOR),
                                 @kIOHIDProductIDKey: @(AU_PRODUCT),
                                 @kIOHIDPrimaryUsagePageKey: @(kHIDPage_Consumer) };
        IOHIDManagerSetDeviceMatching(manager, (__bridge CFDictionaryRef)match);
        CFSetRef devices = IOHIDManagerCopyDevices(manager);
        bool found = devices && CFSetGetCount(devices);
        if (devices) CFRelease(devices);
        if (!found) {
            fprintf(stderr, "au05: no AU05 USB receiver found (fff1:00dd)\n");
            return false;
        }
        if (!monitor && !CGPreflightPostEventAccess()) {
            fprintf(stderr, "au05: shortcut output needs Accessibility (System & App Protection Override on macOS 27.3) in Privacy & Security for the launching app\n");
            return false;
        }
        IOHIDManagerRegisterInputReportCallback(manager, keyboard_report, NULL);
        IOHIDManagerRegisterInputValueCallback(manager, input, NULL);
        IOHIDManagerRegisterDeviceRemovalCallback(manager, removed, NULL);
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
        IOReturn status = IOHIDManagerOpen(manager, kIOHIDOptionsTypeSeizeDevice);
        if (status != kIOReturnSuccess) {
            fprintf(stderr, "au05: cannot capture AU05 (%#x); check Input Monitoring and close other remappers\n", status);
            return false;
        }
        handle_signals();
        return true;
    }
}

int32_t au_next(void) {
    while (!lost && !stopped && head == tail) {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.5, true);
        }
    }
    if (stopped) return 0;
    return lost ? LOST : queue[head++ % 128];
}

void au_close(void) {
    if (!manager) return;
    IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
    IOHIDManagerClose(manager, kIOHIDOptionsTypeNone);
    CFRelease(manager);
}

bool au_send(int32_t event) {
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
    if (key == WHEEL_UP || key == WHEEL_DOWN) {
        e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 1, key == WHEEL_UP ? 1 : -1);
    } else {
        if (key >= 256 || (!codes[key] && key != 4)) return false;
        e = CGEventCreateKeyboardEvent(NULL, codes[key], event > 0);
        if (key >= 224 && key <= 232) held[key - 224] = event > 0;
    }
    if (!e) return false;
    CGEventFlags flags = 0;
    for (int i = 0; i < 9; i++) if (held[i]) flags |= masks[i];
    if (key == 232) CGEventSetType(e, kCGEventFlagsChanged);
    CGEventSetFlags(e, flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    return true;
}

uint64_t au_front(uint8_t *buf, size_t size) {
    @autoreleasepool {
        NSString *app = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier;
        return [app getCString:(char *)buf maxLength:size encoding:NSUTF8StringEncoding] ? strlen((char *)buf) : 0;
    }
}

bool au_mic(void) {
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
