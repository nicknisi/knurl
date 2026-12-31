#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/hidraw.h>
#include <linux/uinput.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "keys.h"
#include "voice.h"

static struct pollfd inputs[17];
static nfds_t count;
static int keyboard = -1, mouse = -1, raw = -1;
static int remaining;

static int read_id(const char *event, const char *field) {
    char path[256];
    snprintf(path, sizeof(path), "%s/device/id/%s", event, field);
    FILE *f = fopen(path, "r");
    if (!f) return -1;
    unsigned value;
    int ok = fscanf(f, "%x", &value);
    fclose(f);
    return ok == 1 ? (int)value : -1;
}

// Only inspect the hidraw sibling of an already verified AU05 input device.
static int raw_sibling(const char *event) {
    char pattern[256], path[256];
    snprintf(pattern, sizeof(pattern), "%s/device/device/hidraw/hidraw*", event);
    glob_t paths = {0};
    int fd = -1;
    if (glob(pattern, 0, NULL, &paths) == 0 && paths.gl_pathc == 1) {
        snprintf(path, sizeof(path), "/dev/%s", strrchr(paths.gl_pathv[0], '/') + 1);
        fd = open(path, O_RDONLY | O_CLOEXEC);
        struct hidraw_devinfo id;
        if (fd >= 0 && (ioctl(fd, HIDIOCGRAWINFO, &id) < 0 || id.bustype != BUS_USB ||
                        (uint16_t)id.vendor != AU_VENDOR || id.product != AU_PRODUCT)) {
            close(fd);
            fd = -1;
        }
    }
    globfree(&paths);
    return fd;
}

// Filter via sysfs first, then verify the opened descriptor before grabbing it.
static bool capture(const char *event) {
    if (read_id(event, "vendor") != AU_VENDOR || read_id(event, "product") != AU_PRODUCT)
        return true;
    char path[256];
    snprintf(path, sizeof(path), "/dev/input/%s", strrchr(event, '/') + 1);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) { perror(path); return false; }
    struct input_id id;
    if (ioctl(fd, EVIOCGID, &id) < 0 || id.bustype != BUS_USB ||
        id.vendor != AU_VENDOR || id.product != AU_PRODUCT || count == 16) {
        close(fd);
        fprintf(stderr, "au05: unexpected input device: %s\n", path);
        return false;
    }
    if (ioctl(fd, EVIOCGRAB, 1) < 0) { perror(path); close(fd); return false; }
    inputs[count++] = (struct pollfd){ .fd = fd, .events = POLLIN };
    if (raw < 0) raw = raw_sibling(event);
    return true;
}

// Separate pointer capabilities so libinput recognizes the wheel under Wayland.
static bool create_device(int *out, bool pointer) {
    int fd = *out = open("/dev/uinput", O_WRONLY | O_CLOEXEC);
    if (fd < 0 || ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0) return false;
    if (pointer) {
        if (ioctl(fd, UI_SET_KEYBIT, BTN_LEFT) < 0 || ioctl(fd, UI_SET_EVBIT, EV_REL) < 0 ||
            ioctl(fd, UI_SET_RELBIT, REL_X) < 0 || ioctl(fd, UI_SET_RELBIT, REL_Y) < 0 ||
            ioctl(fd, UI_SET_RELBIT, REL_WHEEL) < 0) return false;
    } else {
        for (int i = 4; i < 256; i++)
            if (codes[i] && ioctl(fd, UI_SET_KEYBIT, codes[i]) < 0) return false;
    }
    struct uinput_setup setup = { .id.bustype = BUS_VIRTUAL };
    snprintf(setup.name, sizeof(setup.name), "au05 %s", pointer ? "wheel" : "keyboard");
    return ioctl(fd, UI_DEV_SETUP, &setup) == 0 && ioctl(fd, UI_DEV_CREATE) == 0;
}

bool au_start(bool monitor) {
    handle_signals();
    glob_t paths = {0};
    bool ok = true;
    glob("/sys/class/input/event*", 0, NULL, &paths);
    for (size_t i = 0; i < paths.gl_pathc && ok; i++) ok = capture(paths.gl_pathv[i]);
    globfree(&paths);
    if (raw >= 0) inputs[count++] = (struct pollfd){ .fd = raw, .events = POLLIN };
    if (!ok) return false;
    if (!count) {
        fprintf(stderr, "au05: no AU05 USB input devices found (fff1:00dd)\n");
        return false;
    }
    if (raw < 0) fprintf(stderr, "au05: no readable receiver hidraw node; the special voice key is unavailable\n");
    if (!monitor && (!create_device(&keyboard, false) || !create_device(&mouse, true))) {
        perror("au05: /dev/uinput");
        return false;
    }
    return true;
}

void au_close(void) {
    if (keyboard >= 0) close(keyboard);
    if (mouse >= 0) close(mouse);
    for (nfds_t i = 0; i < count; i++) close(inputs[i].fd);
}

int32_t au_next(void) {
    while (!stopped) {
        if (remaining > 0) { remaining--; return WHEEL_UP; }
        if (remaining < 0) { remaining++; return WHEEL_DOWN; }
        int ready = poll(inputs, count, 1000);
        if (ready < 0 && errno == EINTR) continue;
        if (ready < 0) return LOST;
        for (nfds_t i = 0; i < count; i++) {
            if (!inputs[i].revents) continue;
            if (!(inputs[i].revents & POLLIN)) return LOST;
            if (inputs[i].fd == raw) {
                static bool held;
                uint8_t report[64];
                ssize_t n = read(raw, report, sizeof(report));
                if (n <= 0) return LOST;
                int event = voice_event(&held, report, n);
                if (event) return event;
                continue;
            }
            struct input_event e;
            if (read(inputs[i].fd, &e, sizeof(e)) != sizeof(e)) return LOST;
            if (e.type == EV_SYN && e.code == SYN_DROPPED) return LOST;
            if (e.type == EV_REL && e.code == REL_WHEEL) {
                if (e.value > 127 || e.value < -127) return LOST;
                remaining = e.value;
                break;
            }
            if (e.type == EV_KEY && e.code && e.value != 2) {
                for (int k = 4; k < 256; k++)
                    if (codes[k] == e.code) return e.value ? k : -k;
            }
        }
    }
    return 0;
}

bool au_send(int32_t event) {
    int key = abs(event);
    bool wheel = key == WHEEL_UP || key == WHEEL_DOWN;
    if (!wheel && (key >= 256 || !codes[key])) return false;
    struct input_event events[] = {
        { .type = wheel ? EV_REL : EV_KEY, .code = wheel ? REL_WHEEL : codes[key],
          .value = wheel ? (key == WHEEL_UP ? 1 : -1) : (event > 0) },
        { .type = EV_SYN, .code = SYN_REPORT },
    };
    return write(wheel ? mouse : keyboard, events, sizeof(events)) == sizeof(events);
}
