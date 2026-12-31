#include <assert.h>
#include "../native/voice.h"

int main(void) {
    bool held = false;
    const uint8_t voice[] = {3, 0, 0, 1, 0, 0, 0, 0, 0};
    const uint8_t up[] = {3, 0, 0, 0, 0, 0, 0, 0, 0};
    const uint8_t enter[] = {3, 0, 0, 40, 0, 0, 0, 0, 0};
    const uint8_t rollover[] = {3, 0, 0, 1, 1, 1, 1, 1, 1};
    const uint8_t wheel[] = {2, 0, 0, 0, 255, 0};
    assert(voice_event(&held, enter, sizeof enter) == 0);
    assert(voice_event(&held, rollover, sizeof rollover) == 0);
    assert(voice_event(&held, voice, 4) == 0);
    assert(voice_event(&held, voice, sizeof voice) == 1);
    assert(voice_event(&held, voice, sizeof voice) == 0);
    assert(voice_event(&held, wheel, sizeof wheel) == 0);
    assert(voice_event(&held, up, sizeof up) == -1);
    assert(voice_event(&held, up, sizeof up) == 0);
}
