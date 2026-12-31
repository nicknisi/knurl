#import <CoreGraphics/CoreGraphics.h>
#include <assert.h>

// Inspect the actual native events without posting them or starting dictation.
static int posts;
static void inspect(CGEventTapLocation tap, CGEventRef event) {
    assert(tap == kCGHIDEventTap);
    assert(CGEventGetType(event) == kCGEventFlagsChanged);
    assert(CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == 0x3f);
    assert(CGEventGetFlags(event) == (posts ? 0 : kCGEventFlagMaskSecondaryFn));
    posts++;
}
#define CGEventPost inspect
#include "../native/mac.m"

int main(void) {
    assert(au_send(232));
    assert(au_send(-232));
    assert(posts == 2);
}
