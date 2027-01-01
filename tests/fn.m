#import <CoreGraphics/CoreGraphics.h>
#include <assert.h>

// Inspect the actual native events without posting them or starting dictation.
static int posts;
static void inspect(CGEventTapLocation tap, CGEventRef event) {
    assert(tap == kCGHIDEventTap);
    if (posts >= 2) {
        const int phases[] = {kCGScrollPhaseBegan, kCGScrollPhaseChanged, kCGScrollPhaseEnded, 0};
        const int dx[] = {-20, -10, 0, 0};
        assert(posts < 6);
        assert(CGEventGetType(event) == kCGEventScrollWheel);
        assert(CGEventGetIntegerValueField(event, kCGScrollWheelEventScrollPhase) == phases[posts - 2]);
        assert(CGEventGetIntegerValueField(event, kCGScrollWheelEventPointDeltaAxis2) == dx[posts - 2]);
        assert(CGEventGetIntegerValueField(event, kCGScrollWheelEventPointDeltaAxis1) == (posts == 5 ? 6 : 0));
        posts++;
        return;
    }
    assert(CGEventGetType(event) == kCGEventFlagsChanged);
    assert(CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) == 0x3f);
    assert(CGEventGetFlags(event) == (posts ? 0 : kCGEventFlagMaskSecondaryFn));
    posts++;
}
#define CGEventPost inspect
#include "../native/mac.m"

int main(void) {
    assert(kn_send(232));
    assert(kn_send(-232));
    assert(posts == 2);
    assert(kn_scroll(-20, 0, 1));
    assert(kn_scroll(-10, 0, 2));
    assert(kn_scroll(0, 0, 4));
    assert(kn_scroll(0, 0, 0));
    assert(kn_scroll(0, 6, 0));
    assert(posts == 6);
}
