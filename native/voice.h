#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

// K1 on the AU05 sends one ErrorRollOver usage, not the six of a real rollover.
// Match the observed report exactly, before the OS discards it as a non-key.
static inline int voice_event(bool *held, const uint8_t *report, size_t size) {
    static const uint8_t pressed[] = {3, 0, 0, 1, 0, 0, 0, 0, 0};
    if (size != sizeof(pressed) || report[0] != 3) return 0;
    bool down = memcmp(report, pressed, size) == 0;
    if (*held == down) return 0;
    *held = down;
    return down ? 1 : -1;
}
