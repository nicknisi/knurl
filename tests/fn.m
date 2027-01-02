#import <CoreGraphics/CoreGraphics.h>
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

// Inspect the actual native events without posting them or starting dictation.
typedef struct {
    CGEventType type;
    int64_t dx;
    int64_t dy;
    int64_t phase;
    int64_t momentum;
    int64_t continuous;
    int64_t keycode;
    CGEventFlags flags;
} Captured;

static Captured log_events[512];
static int posts;
static uint64_t fake_now_ns = 1000000000ULL;
static CGEventFlags fake_flags;
static uint32_t fake_buttons;

static void reset_log(void) { posts = 0; }

static void inspect(CGEventTapLocation tap, CGEventRef event) {
    assert(tap == kCGHIDEventTap);
    assert(posts < (int)(sizeof(log_events) / sizeof(*log_events)));
    Captured *c = &log_events[posts++];
    c->type = CGEventGetType(event);
    c->dx = CGEventGetIntegerValueField(event, kCGScrollWheelEventPointDeltaAxis2);
    c->dy = CGEventGetIntegerValueField(event, kCGScrollWheelEventPointDeltaAxis1);
    c->phase = CGEventGetIntegerValueField(event, kCGScrollWheelEventScrollPhase);
    c->momentum = CGEventGetIntegerValueField(event, kCGScrollWheelEventMomentumPhase);
    c->continuous = CGEventGetIntegerValueField(event, kCGScrollWheelEventIsContinuous);
    c->keycode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    c->flags = CGEventGetFlags(event);
}

#define CGEventPost inspect
#define KN_NOW_NS() (fake_now_ns)
#define KN_MOD_FLAGS() (fake_flags)
#define KN_MOUSE_BUTTONS() (fake_buttons)
#include "../native/mac.m"

static void advance_until_idle(int max_frames) {
    for (int i = 0; i < max_frames && vscroll.state != SCROLL_IDLE; i++) {
        fake_now_ns += 8333333ULL;
        scroll_step(fake_now_ns, fake_flags, fake_buttons);
    }
    assert(vscroll.state == SCROLL_IDLE);
    assert(scroll_timer == NULL);
}

static void assert_valid_scroll_stream(int start, int end) {
    bool in_gesture = false;
    bool in_momentum = false;
    for (int i = start; i < end; i++) {
        Captured c = log_events[i];
        assert(c.type == kCGEventScrollWheel);
        assert(c.continuous == 1);
        assert(!(c.phase != 0 && c.momentum != 0));
        if (c.phase == kCGScrollPhaseBegan) {
            assert(!in_gesture && !in_momentum);
            assert(c.dx != 0 || c.dy != 0);
            in_gesture = true;
        } else if (c.phase == kCGScrollPhaseChanged) {
            assert(in_gesture && !in_momentum);
            assert(c.dx != 0 || c.dy != 0);
        } else if (c.phase == kCGScrollPhaseEnded) {
            assert(in_gesture && !in_momentum);
            assert(c.dx == 0 && c.dy == 0);
            in_gesture = false;
        } else if (c.momentum == kCGMomentumScrollPhaseBegin) {
            assert(!in_gesture && !in_momentum);
            assert(c.dy != 0);
            in_momentum = true;
        } else if (c.momentum == kCGMomentumScrollPhaseContinue) {
            assert(!in_gesture && in_momentum);
            assert(c.dy != 0);
        } else if (c.momentum == kCGMomentumScrollPhaseEnd) {
            assert(!in_gesture && in_momentum);
            assert(c.dx == 0 && c.dy == 0);
            in_momentum = false;
        } else {
            assert(0);
        }
    }
    assert(!in_gesture && !in_momentum);
}

static void feed_flick(int sign) {
    const int deltas[] = {18, 22, 24, 24, 22, 20, 18, 16};
    for (int i = 0; i < 8; i++) {
        assert(kn_scroll(0, sign * deltas[i], 0));
        fake_now_ns += 5000000ULL;
        scroll_step(fake_now_ns, fake_flags, fake_buttons);
        fake_now_ns += 5000000ULL;
        scroll_step(fake_now_ns, fake_flags, fake_buttons);
    }
}

int main(void) {
    // 1. Fn modifier key events.
    assert(kn_send(232));
    assert(kn_send(-232));
    assert(posts == 2);
    assert(log_events[0].type == kCGEventFlagsChanged && log_events[0].keycode == 0x3f);
    assert(log_events[0].flags == kCGEventFlagMaskSecondaryFn);
    assert(log_events[1].type == kCGEventFlagsChanged && log_events[1].keycode == 0x3f);
    assert(log_events[1].flags == 0);

    // 2. Horizontal thumb wheel phases pass through unchanged.
    reset_log();
    assert(kn_scroll(-20, 0, 1));
    assert(kn_scroll(-10, 0, 2));
    assert(kn_scroll(0, 0, 4));
    assert(kn_scroll(0, 0, 0));
    assert(posts == 3);
    assert_valid_scroll_stream(0, posts);
    assert(log_events[0].dx == -20 && log_events[0].phase == kCGScrollPhaseBegan);
    assert(log_events[1].dx == -10 && log_events[1].phase == kCGScrollPhaseChanged);
    assert(log_events[2].dx == 0 && log_events[2].phase == kCGScrollPhaseEnded);

    // 3. Slow vertical scroll: elastic phases, exact pixel conservation, no momentum.
    reset_log();
    assert(kn_scroll(0, 6, 0));
    assert(posts == 1 && log_events[0].phase == kCGScrollPhaseBegan && log_events[0].dy > 0);
    advance_until_idle(40);
    assert_valid_scroll_stream(0, posts);
    int64_t slow_sum = 0;
    for (int i = 0; i < posts; i++) {
        assert(log_events[i].momentum == 0);
        slow_sum += log_events[i].dy;
    }
    assert(slow_sum == 6);

    // 4. Fast vertical flick: acceleration + smooth momentum handoff + elastic phases.
    reset_log();
    fake_now_ns += 500000000ULL;
    feed_flick(-1);
    advance_until_idle(300);
    assert_valid_scroll_stream(0, posts);
    int64_t active_sum = 0, mom_sum = 0;
    int64_t last_active = 0, first_mom = 0;
    for (int i = 0; i < posts; i++) {
        if (log_events[i].phase == kCGScrollPhaseBegan || log_events[i].phase == kCGScrollPhaseChanged) {
            active_sum += log_events[i].dy;
            last_active = log_events[i].dy;
        } else if (log_events[i].momentum == kCGMomentumScrollPhaseBegin) {
            first_mom = log_events[i].dy;
            mom_sum += log_events[i].dy;
        } else if (log_events[i].momentum == kCGMomentumScrollPhaseContinue) {
            mom_sum += log_events[i].dy;
        }
    }
    assert(active_sum < -164); // accelerated beyond raw sum (-164)
    assert(mom_sum < -100);    // substantial inertial coasting
    assert(llabs(first_mom) <= llabs(last_active)); // monotonic transition, no upward speed jump

    // 5. Positive flick (scrolling up / top-edge bounce) mirrors identically.
    reset_log();
    fake_now_ns += 500000000ULL;
    feed_flick(1);
    advance_until_idle(300);
    assert_valid_scroll_stream(0, posts);
    int64_t up_active = 0, up_mom = 0;
    for (int i = 0; i < posts; i++) {
        if (log_events[i].phase == kCGScrollPhaseBegan || log_events[i].phase == kCGScrollPhaseChanged)
            up_active += log_events[i].dy;
        else if (log_events[i].momentum == kCGMomentumScrollPhaseBegin ||
                 log_events[i].momentum == kCGMomentumScrollPhaseContinue)
            up_mom += log_events[i].dy;
    }
    assert(up_active == -active_sum && up_mom == -mom_sum);

    // 6. Reversing direction mid-momentum ends momentum and begins opposite gesture.
    reset_log();
    fake_now_ns += 500000000ULL;
    feed_flick(-1);
    for (int i = 0; i < 12; i++) {
        fake_now_ns += 8333333ULL;
        scroll_step(fake_now_ns, fake_flags, fake_buttons);
    }
    assert(vscroll.state == SCROLL_MOMENTUM && vscroll.mom_began);
    int before_rev = posts;
    assert(kn_scroll(0, 12, 0));
    assert(posts == before_rev + 2);
    assert(log_events[before_rev].momentum == kCGMomentumScrollPhaseEnd);
    assert(log_events[before_rev + 1].phase == kCGScrollPhaseBegan && log_events[before_rev + 1].dy > 0);
    advance_until_idle(60);
    assert_valid_scroll_stream(0, posts);

    // 7. Cmd+Scroll stays 1:1 with no momentum; pressing Cmd mid-momentum cancels immediately.
    reset_log();
    fake_now_ns += 500000000ULL;
    fake_flags = kCGEventFlagMaskCommand;
    feed_flick(-1);
    advance_until_idle(100);
    assert_valid_scroll_stream(0, posts);
    int64_t cmd_sum = 0;
    for (int i = 0; i < posts; i++) {
        assert(log_events[i].momentum == 0);
        cmd_sum += log_events[i].dy;
    }
    assert(cmd_sum == -164);
    fake_flags = 0;

    reset_log();
    fake_now_ns += 500000000ULL;
    feed_flick(-1);
    for (int i = 0; i < 12; i++) {
        fake_now_ns += 8333333ULL;
        scroll_step(fake_now_ns, fake_flags, fake_buttons);
    }
    assert(vscroll.state == SCROLL_MOMENTUM && vscroll.mom_began);
    fake_flags = kCGEventFlagMaskCommand;
    fake_now_ns += 8333333ULL;
    scroll_step(fake_now_ns, fake_flags, fake_buttons);
    assert(vscroll.state == SCROLL_IDLE && scroll_timer == NULL);
    assert_valid_scroll_stream(0, posts);
    fake_flags = 0;

    // 8. Mouse click or horizontal scroll mid-momentum cleanly ends momentum first.
    reset_log();
    fake_now_ns += 500000000ULL;
    feed_flick(-1);
    for (int i = 0; i < 12; i++) {
        fake_now_ns += 8333333ULL;
        scroll_step(fake_now_ns, fake_flags, fake_buttons);
    }
    assert(vscroll.state == SCROLL_MOMENTUM && vscroll.mom_began);
    fake_buttons = 1u;
    fake_now_ns += 8333333ULL;
    scroll_step(fake_now_ns, fake_flags, fake_buttons);
    assert(vscroll.state == SCROLL_IDLE);
    assert_valid_scroll_stream(0, posts);
    fake_buttons = 0;

    reset_log();
    fake_now_ns += 500000000ULL;
    feed_flick(-1);
    for (int i = 0; i < 12; i++) {
        fake_now_ns += 8333333ULL;
        scroll_step(fake_now_ns, fake_flags, fake_buttons);
    }
    assert(vscroll.state == SCROLL_MOMENTUM && vscroll.mom_began);
    int before_h = posts;
    assert(kn_scroll(-15, 0, 1));
    assert(kn_scroll(0, 0, 4));
    assert(log_events[before_h].momentum == kCGMomentumScrollPhaseEnd);
    assert(log_events[before_h + 1].phase == kCGScrollPhaseBegan && log_events[before_h + 1].dx == -15);
    assert(log_events[before_h + 2].phase == kCGScrollPhaseEnded);
    assert_valid_scroll_stream(0, posts);

    // 9. kn_close mid-gesture emits Ended and tears down the timer.
    reset_log();
    fake_now_ns += 500000000ULL;
    assert(kn_scroll(0, 10, 0));
    assert(vscroll.state == SCROLL_ACTIVE && scroll_timer != NULL);
    kn_close();
    assert(vscroll.state == SCROLL_IDLE && scroll_timer == NULL);
    assert_valid_scroll_stream(0, posts);
}
