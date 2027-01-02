// In-process receiver fixture. Run only in the isolated package from replay.sh.
#ifdef __APPLE__
#include <Carbon/Carbon.h>
#else
#include <linux/input.h>
#endif
#undef NDEBUG
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "bus.h"

static unsigned changes, restored, settings, round_number, outputs;
static const int expected[] = {
    232, 224, 6, -6, -224, 256, 256, 259, 41, -41,
    224, 6, -6, -224, 40, -40, 259, -232
};

static bool setup, au_active, mx_active, au_seen, mx_seen;
static const char *scroll;

bool kn_start(bool monitor, bool keypad, bool mx4, bool discover) {
    reset_bus();
    scroll = getenv("KNURL_REPLAY_SCROLL");
    if (scroll) {
        assert(!monitor && !keypad && mx4 && !discover);
        enqueue(MX_ON);
        return true;
    }
    setup = getenv("KNURL_REPLAY_SETUP") != NULL;
    if (setup) {
        assert(!monitor && discover);
        au_active = keypad;
        mx_active = mx4;
        au_seen = mx_seen = false;
        return true;
    }
    assert(!monitor && !discover && keypad && mx4);
    enqueue(MX_ON);
    return true;
}

void kn_close(void) {
    if (scroll) {
        assert(changes == 2 && restored == 2 && outputs == 5);
        printf("Smooth wheel directions and restoration passed: %s\n", scroll);
        return;
    }
    if (setup) {
        assert(!settings && restored == changes);
        if (mx_active && mx_seen) assert(changes == 2);
        return;
    }
    assert(restored == 4 && changes == 4 && settings == 3);
    assert(outputs == sizeof(expected) / sizeof(*expected));
    puts("Passed hardware-free HID++ session and restoration");
}

bool kn_send(int32_t code) {
    if (setup) {
        assert(au_active && (code == 232 || code == -232));
        if (code == -232) fprintf(stderr, "Fn released\n");
        return true;
    }
    assert(outputs < sizeof(expected) / sizeof(*expected));
    assert(expected[outputs++] == code);
    return true;
}

bool kn_scroll(int32_t dx, int32_t dy, uint8_t phase) {
    assert(scroll && outputs < 5);
    // Positive CG deltas move content down/right. A roll away/up must move it up/left in Natural.
    bool mixed = !strcmp(scroll, "mixed");
    int v = mixed || !strcmp(scroll, "natural") ? -48 : 48;
    int h = mixed || !strcmp(scroll, "standard") ? 75 : -75;
    const int expected_y[] = {v, -v, 0, 0, 0};
    const int expected_x[] = {0, 0, h, -h, 0};
    const int phases[] = {0, 0, 1, 2, 4};
    assert(dy == expected_y[outputs] && dx == expected_x[outputs] && phase == phases[outputs]);
    outputs++;
    return true;
}
bool kn_mission_control(void) { return true; }

#ifdef __APPLE__
uint64_t kn_front(uint8_t *out, size_t cap) {
    assert(cap >= 4);
    memcpy(out, "test", 4);
    return 4;
}
bool kn_mic(void) { assert(0); return false; }
uint64_t kn_discover(uint8_t *buf, size_t n) {
    const char hosts[] = "left.local;9123\nright.local;9123\n";
    assert(n >= sizeof(hosts));
    memcpy(buf, hosts, sizeof(hosts));
    return sizeof(hosts) - 1;
}
#endif

// Use nonstandard feature indexes to catch assumptions about firmware order.
static bool mx_write(const uint8_t frame[20]) {
    assert(frame[0] == 0x11 && frame[1] == 255 && (frame[3] & 15));
    uint8_t r[20] = {0x11, 0, frame[2], frame[3]};
    unsigned fn = frame[3] >> 4, a = frame[4], b = frame[5], c = frame[6];
    switch (frame[2]) {
        case 0:
            assert(!fn);
            switch ((a << 8) + b) {
                case 0x2201: r[4] = 6; break;
                case 0x2111: r[4] = 7; break;
                case 0x19b0: r[4] = 8; break;
                case 0x1b04: r[4] = 9; break;
                case 0x2121: r[4] = 10; break;
                case 0x2150: r[4] = 11; break;
                default: assert(0);
            }
            break;
        case 6: assert(fn == 3 && a == 0 && b == 6 && c == 64); settings++; break;
        case 7: assert(fn == 2 && a == 2 && b == 255 && c == 0); settings++; break;
        case 8:
            if (fn == 1) { r[4] = 2; r[5] = 30; }
            else { assert(fn == 2 && a == 3 && b == 55); settings++; }
            break;
        case 9:
            assert(!a && (b == 0x53 || b == (setup ? 0x56 : 0xc3)));
            if (fn == 2) { r[4] = a; r[5] = b; }
            else {
                assert(fn == 3);
                if (c & 1) { assert(c == (b == 0xc3 ? 0x33 : 3)); changes++; }
                else { assert(c == (b == 0xc3 ? 0x22 : 2)); restored++; }
            }
            break;
        case 10:
        case 11:
            if (scroll) {
                unsigned bit = frame[2] == 10 ? 4 : 1;
                if (fn == 1) { r[frame[2] == 10 ? 4 : 5] = bit; break; }
                assert(fn == 2);
                unsigned inversion = frame[2] == 10 ? a & 4 : b;
                if (a & 1) {
                    assert(inversion == (!strcmp(scroll, "mouse") ? bit : 0));
                    changes++;
                } else {
                    assert(inversion == bit);
                    restored++;
                }
                break;
            }
            if (fn == 1) break;
            assert(fn == 2);
            if (frame[2] == 10) assert((a & 0xfe) == 4);
            else assert(b == 1);
            if (a & 1) changes++; else restored++;
            break;
        default: assert(0);
    }
    mx_input(r, sizeof(r));
    return true;
}

static void notify(uint8_t idx, uint8_t event, uint8_t a, uint8_t b, uint8_t c) {
    uint8_t p[20] = {0x11, 255, idx, event, a, b, c};
    mx_input(p, sizeof(p));
}

static void pump(int ms) {
    if (scroll) {
        if (round_number++) { stopped = 1; return; }
        // MX4 without firmware inversion: away is positive, thumb up is negative.
        notify(10, 0, 0, 0, 25);
        notify(10, 0, 0, 255, 231);
        notify(11, 0, 255, 246, 0);
        notify(11, 0, 0, 10, 0);
        notify(11, 0, 0, 0, 0);
        return;
    }
    if (setup) {
        if (!au_seen && access("plug-au05", F_OK) == 0) {
            au_seen = true;
            enqueue(au_active ? AU_ON : OFFER_AU);
        }
        if (!mx_seen && access("plug-mx4", F_OK) == 0) {
            mx_seen = true;
            enqueue(mx_active ? MX_ON : OFFER_MX);
        }
        if (au_active && unlink("press") == 0) { enqueue(1); enqueue(-1); }
        usleep(10000);
        return;
    }
    (void)ms;
    if (round_number == 2) { stopped = 1; return; }
    if (round_number++ == 1) {
        assert(changes == 4 && settings == 3 && restored == 0);
        assert(outputs == 16);
        changes = settings = 0;
        enqueue(MX_ON);
        notify(11, 0, 0, 1, 0);
        enqueue(AU_OFF);
        return;
    }
    enqueue(1);
    notify(9, 0, 0, 0x53, 0);
    notify(9, 0, 0, 0, 0);
    notify(10, 0, 0, 0, 2);
    notify(11, 0, 0, 1, 0);
    notify(9, 0, 0, 0xc3, 0);
    notify(9, 0x10, 255, 160, 0);
    notify(9, 0, 0, 0, 0);
    // Disconnect with the mouse shortcut down. AU05 Fn must stay down.
    notify(9, 0, 0, 0x53, 0);
    enqueue(MX_OFF);
    enqueue(40);
    enqueue(-40);
}
