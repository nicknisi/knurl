#pragma once
#include <limits.h>
#include <poll.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include "keys.h"

// The two transports and Blood's dispatcher run on one thread. A setup reply
// can be interleaved with key-up events, so never drop input while waiting.
enum { MX_ON = 1000, MX_REPORT, MX_OFF, AU_OFF, AU_ON, RELOAD, NOT_FOUND,
       OFFER_AU, OFFER_MX, ANSWER };
static struct { int code; uint8_t packet[20]; } queue[256];
static size_t head, tail;
static bool lost;
static bool voice_held;
static char watched[PATH_MAX];
static struct stat snapshot;
static uint64_t checked;
static uint8_t sequence;
static uint8_t pending[20], answer[16];
static int reply_state;

static void pump(int ms);
int32_t kn_take(uint8_t *buf, size_t capacity);
bool kn_alive(void);
static bool mx_write(const uint8_t frame[20]);

static uint64_t millis(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void reset_bus(void) {
    head = tail = 0;
    lost = voice_held = false;
    handle_signals();
}

static void enqueue(int code) {
    if (tail - head == 256) { lost = true; return; }
    queue[tail++ % 256].code = code;
}

static void mx_input(const uint8_t *data, size_t n) {
    if (n != 20 || data[0] != 0x11 || (data[1] && data[1] != 0xff)) return;
    if (data[2] == 0xff) {
        if (data[3] == pending[2] && data[4] == pending[3]) reply_state = -1;
    } else if (data[2] == pending[2] && data[3] == pending[3] && pending[3]) {
        memcpy(answer, data + 4, sizeof(answer));
        reply_state = 1;
    } else if ((data[3] & 15) == 0 && data[2]) {
        enqueue(MX_REPORT);
        if (!lost) memcpy(queue[(tail - 1) % 256].packet, data, 20);
    }
}

bool kn_request(uint8_t feature, uint8_t function, const uint8_t *data, size_t n,
                uint8_t *out, size_t capacity) {
    if (n > 16 || function > 15 || capacity != 16) return false;
    sequence = sequence % 15 + 1;
    memset(pending, 0, sizeof(pending));
    pending[0] = 0x11;
    pending[1] = 0xff;
    pending[2] = feature;
    pending[3] = (function << 4) | sequence;
    if (n) memcpy(pending + 4, data, n);
    reply_state = 0;
    if (!mx_write(pending)) return false;
    uint64_t end = millis() + 600;
    while (!reply_state) {
        uint64_t now = millis();
        if (now >= end) return false;
        pump((int)(end - now));
    }
    if (reply_state != 1) return false;
    memcpy(out, answer, 16);
    return true;
}

void kn_watch(const uint8_t *path, size_t size) {
    if (!size || size >= sizeof(watched)) return;
    memcpy(watched, path, size);
    watched[size] = 0;
    if (stat(watched, &snapshot)) memset(&snapshot, 0, sizeof(snapshot));
    checked = millis();
}

enum { CONFIG_POLL_MS = 150 };
static bool changed(void) {
    struct stat now;
    if (!watched[0] || millis() - checked < CONFIG_POLL_MS) return false;
    checked = millis();
    if (stat(watched, &now)) return false;
#ifdef __APPLE__
    bool nanos = now.st_mtimespec.tv_nsec != snapshot.st_mtimespec.tv_nsec;
#else
    bool nanos = now.st_mtim.tv_nsec != snapshot.st_mtim.tv_nsec;
#endif
    bool dirty = nanos || now.st_ino != snapshot.st_ino || now.st_mtime != snapshot.st_mtime ||
                 now.st_size != snapshot.st_size;
    snapshot = now;
    return dirty;
}

int32_t kn_next(uint8_t *packet, size_t size, bool probe, bool asking) {
    uint64_t until = probe ? millis() + 1000 : 0;
    while (!lost && !stopped && head == tail) {
        if (probe && millis() >= until) return NOT_FOUND;
        kn_take(NULL, 0);
        if (!kn_alive()) return 0;
        if (changed()) return RELOAD;
        // Keep releasing held keys while a user considers another peripheral.
        if (asking) {
            struct pollfd input = { .fd = 0, .events = POLLIN };
            if (poll(&input, 1, 0) > 0) return ANSWER;
        }
        pump(asking || watched[0] ? CONFIG_POLL_MS : 1000);
    }
    if (stopped) return 0;
    if (lost || size != 20) return LOST;
    size_t slot = head++ % 256;
    if (queue[slot].code == MX_REPORT) memcpy(packet, queue[slot].packet, 20);
    return queue[slot].code;
}
