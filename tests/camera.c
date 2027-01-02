// Synthetic camera inventory and a sequence of consumer/USB events. No capture.
#undef NDEBUG
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int step;
static char active;

int32_t kn_cam_inventory(uint8_t *dst, size_t cap) {
    const char *list = "usb:desk\tDesk\nmac:built-in\tLaptop\nusb:other\tOther\n"
                       "usb:duplicate\tLeft\nusb:duplicate\tRight\n";
    if (step == 2) list = "usb:other\tDesk\nmac:built-in\tLaptop\n";
    if (step == 3) list = "usb:other\tDesk\n";
    if (step == 4) list = "mac:built-in\tLaptop\nusb:desk\tReconnected\n";
    assert(strlen(list) < cap);
    memcpy(dst, list, strlen(list));
    return (int32_t)strlen(list);
}

int32_t kn_cam_start(const uint8_t *mode, size_t len) {
    assert(len == 3 && !memcmp(mode, "run", 3));
    return 1;
}

int32_t kn_cam_tick(void) {
    static const char expected[] = {0, 'd', 'l', 0, 'd', 0, 'd', 0};
    assert(active == expected[step]);
    if (++step == 8) return -1;
    if (step == 7) return 0;
    if (step == 5) assert(!rename("cleared", "during-call"));
    if (step == 6) assert(!rename("saved", "during-call"));
    if (step > 1) usleep(1010000);
    return 1;
}

bool kn_cam_open(const uint8_t *id, size_t n, int32_t fps) {
    assert(fps == 30);
    assert(!active);
    if (n == 8 && !memcmp(id, "usb:desk", n)) active = 'd';
    else if (n == 12 && !memcmp(id, "mac:built-in", n)) active = 'l';
    else assert(false);
    return true;
}

void kn_cam_watch(const uint8_t *path, size_t n) { (void)path; (void)n; }
void kn_cam_configure(const uint8_t *json, size_t n) { (void)json; (void)n; }
void kn_cam_stop(void) { active = 0; }
void kn_cam_close(void) { assert(step == 8 && !active); }
