#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/hidraw.h>
#include <linux/uinput.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <unistd.h>
#include "bus.h"
#include "voice.h"

static struct pollfd inputs[19];
static nfds_t count;
static int keyboard = -1, mouse = -1, raw = -1;
static int mx = -1;
static bool want_mx, want_au, monitoring, detect_au, detect_mx;
static int hotplug = -1;
static uint64_t next_scan;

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
    char path[256];
    snprintf(path, sizeof(path), "/dev/input/%s", strrchr(event, '/') + 1);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) { perror(path); return false; }
    struct input_id id;
    if (ioctl(fd, EVIOCGID, &id) < 0 || id.bustype != BUS_USB ||
        id.vendor != AU_VENDOR || id.product != AU_PRODUCT || count == 16) {
        close(fd);
        fprintf(stderr, "knurl: unexpected input device: %s\n", path);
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
            ioctl(fd, UI_SET_RELBIT, REL_WHEEL) < 0 || ioctl(fd, UI_SET_RELBIT, REL_HWHEEL) < 0 ||
#ifdef REL_WHEEL_HI_RES
            ioctl(fd, UI_SET_RELBIT, REL_WHEEL_HI_RES) < 0 ||
#endif
#ifdef REL_HWHEEL_HI_RES
            ioctl(fd, UI_SET_RELBIT, REL_HWHEEL_HI_RES) < 0 ||
#endif
            ioctl(fd, UI_SET_KEYBIT, BTN_MIDDLE) < 0 || ioctl(fd, UI_SET_KEYBIT, BTN_SIDE) < 0 ||
            ioctl(fd, UI_SET_KEYBIT, BTN_EXTRA) < 0) return false;
    } else {
        for (int i = 4; i < 256; i++)
            if (codes[i] && ioctl(fd, UI_SET_KEYBIT, codes[i]) < 0) return false;
    }
    struct uinput_setup setup = { .id.bustype = BUS_VIRTUAL };
    snprintf(setup.name, sizeof(setup.name), "Knurl %s", pointer ? "wheel" : "keyboard");
    return ioctl(fd, UI_DEV_SETUP, &setup) == 0 && ioctl(fd, UI_DEV_CREATE) == 0;
}

static void close_au(void) {
    for (nfds_t i = 0; i < count; i++) close(inputs[i].fd);
    raw = -1;
    count = 0;
    voice_held = false;
}

static void find_au(void) {
    glob_t paths = {0};
    bool ok = true;
    glob("/sys/class/input/event*", 0, NULL, &paths);
    for (size_t i = 0; i < paths.gl_pathc && ok; i++) {
        const char *event = paths.gl_pathv[i];
        if (read_id(event, "vendor") != AU_VENDOR || read_id(event, "product") != AU_PRODUCT ||
            read_id(event, "bustype") != BUS_USB) continue;
        if (detect_au) {
            enqueue(OFFER_AU);
            detect_au = false;
            break;
        }
        ok = capture(event);
    }
    globfree(&paths);
    if (raw >= 0) inputs[count++] = (struct pollfd){ .fd = raw, .events = POLLIN };
    if (!ok) { close_au(); return; }
    if (!count) return;
    if (raw < 0) fprintf(stderr, "knurl: check AU05 hidraw access for the voice key\n");
    enqueue(AU_ON);
}

static bool is_mx(const char *device) {
    char path[256], line[256];
    snprintf(path, sizeof(path), "%s/device/uevent", device);
    FILE *f = fopen(path, "r");
    if (!f) return false;
    unsigned bus, vendor, product;
    bool match = false;
    while (fgets(line, sizeof(line), f)) {
        if (sscanf(line, "HID_ID=%x:%x:%x", &bus, &vendor, &product) != 3) continue;
        match = bus == BUS_BLUETOOTH && vendor == 0x046d &&
                (product == 0xb042 || product == 0xb048);
        break;
    }
    fclose(f);
    return match;
}

static int open_mx(const char *device) {
    char path[256];
    snprintf(path, sizeof(path), "/dev/%s", strrchr(device, '/') + 1);
    int fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) { perror(path); return -1; }
    struct hidraw_devinfo id;
    struct hidraw_report_descriptor desc = {0};
    if (ioctl(fd, HIDIOCGRAWINFO, &id) >= 0 && id.bustype == BUS_BLUETOOTH &&
        id.vendor == 0x046d && ((uint16_t)id.product == 0xb042 || (uint16_t)id.product == 0xb048) &&
        ioctl(fd, HIDIOCGRDESCSIZE, &desc.size) >= 0 && desc.size <= sizeof(desc.value) &&
        ioctl(fd, HIDIOCGRDESC, &desc) >= 0) {
        for (unsigned i = 1; i < desc.size; ++i)
            if (desc.value[i-1] == 0x85 && desc.value[i] == 0x11) return fd;
    }
    close(fd);
    return -1;
}

// Wait for device-node changes instead of repeatedly opening sysfs while away.
static void watch_devices(void) {
    hotplug = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (hotplug < 0) return;
    uint32_t mask = IN_CREATE | IN_MOVED_TO | IN_ATTRIB;
    if (inotify_add_watch(hotplug, "/dev", mask) < 0 ||
        ((want_au || detect_au) && inotify_add_watch(hotplug, "/dev/input", mask) < 0 && errno != ENOENT)) {
        close(hotplug);
        hotplug = -1;
    }
}

static void device_changes(void) {
    _Alignas(struct inotify_event) char bytes[4096];
    ssize_t n = read(hotplug, bytes, sizeof(bytes));
    for (ssize_t pos = 0; pos < n;) {
        const struct inotify_event *e = (const void *)(bytes + pos);
        if (e->mask & IN_Q_OVERFLOW || (e->len && (!strncmp(e->name, "hidraw", 6) ||
            !strncmp(e->name, "event", 5) || !strcmp(e->name, "input")))) {
            next_scan = millis() + 150; // Let udev finish assigning access.
        }
        if ((want_au || detect_au) && e->len && !strcmp(e->name, "input"))
            inotify_add_watch(hotplug, "/dev/input", IN_CREATE | IN_MOVED_TO | IN_ATTRIB);
        pos += sizeof(*e) + e->len;
    }
}

static void scan(void) {
    next_scan = hotplug < 0 ? millis() + 60000 : UINT64_MAX;
    if ((want_au || detect_au) && !count) find_au();
    if ((want_mx || detect_mx) && mx < 0) {
        glob_t paths = {0};
        glob("/sys/class/hidraw/hidraw*", 0, NULL, &paths);
        for (size_t i = 0; i < paths.gl_pathc && mx < 0; ++i) {
            if (!is_mx(paths.gl_pathv[i])) continue;
            if (detect_mx) {
                enqueue(OFFER_MX);
                detect_mx = false;
                break;
            }
            mx = open_mx(paths.gl_pathv[i]);
        }
        globfree(&paths);
        if (mx >= 0) enqueue(MX_ON);
    }
    if (!monitoring && (count || mx >= 0) && keyboard < 0 &&
        (!create_device(&keyboard, false) || !create_device(&mouse, true))) {
        perror("knurl: /dev/uinput");
        lost = true;
    }
}

bool kn_start(bool monitor, bool keypad, bool mx4, bool discover) {
    reset_bus();
    want_mx = mx4;
    want_au = keypad;
    detect_au = discover && !keypad;
    detect_mx = discover && !mx4;
    monitoring = monitor;
    if (keypad || mx4 || discover) watch_devices();
    scan();
    return !lost;
}

void kn_close(void) {
    if (keyboard >= 0) close(keyboard);
    if (mouse >= 0) close(mouse);
    if (mx >= 0) close(mx);
    if (hotplug >= 0) close(hotplug);
    hotplug = -1;
    keyboard = mouse = mx = -1;
    close_au();
}

static bool mx_write(const uint8_t frame[20]) {
    return mx >= 0 && write(mx, frame, 20) == 20;
}

static bool read_au(int fd) {
    if (fd == raw) {
        uint8_t report[64];
        ssize_t n = read(raw, report, sizeof(report));
        if (n <= 0) return false;
        int event = voice_event(&voice_held, report, n);
        if (event) enqueue(event);
        return true;
    }
    struct input_event e;
    if (read(fd, &e, sizeof(e)) != sizeof(e)) return false;
    if (e.type == EV_SYN && e.code == SYN_DROPPED) return false;
    if (e.type == EV_REL && e.code == REL_WHEEL) {
        if (e.value > 127 || e.value < -127) return false;
        for (int i = 0; i < abs(e.value); i++) enqueue(e.value > 0 ? WHEEL_UP : WHEEL_DOWN);
    }
    if (e.type == EV_KEY && e.code && e.value != 2) {
        for (int k = 4; k < 256; k++)
            if (codes[k] == e.code) { enqueue(e.value ? k : -k); break; }
    }
    return true;
}

static void pump(int ms) {
    uint64_t now = millis();
    if (now >= next_scan) { scan(); return; }
    if (next_scan - now < (uint64_t)ms) ms = (int)(next_scan - now);
    inputs[count] = (struct pollfd){ .fd = mx, .events = POLLIN };
    inputs[count + 1] = (struct pollfd){ .fd = hotplug, .events = POLLIN };
    int ready = poll(inputs, count + 2, ms);
    if (ready < 0 && errno != EINTR) lost = true;
    if (ready <= 0) return;
    if (inputs[count + 1].revents & POLLIN) device_changes();
    if (inputs[count].revents) {
        uint8_t data[64];
        ssize_t n = read(mx, data, sizeof(data));
        if (n > 0) mx_input(data, n);
        else if (!n || (errno != EAGAIN && errno != EINTR)) {
            close(mx);
            mx = -1;
            reply_state = -1;
            enqueue(MX_OFF);
            next_scan = millis() + 200;
        }
    }
    for (nfds_t i = 0; i < count; ++i) {
        if (!inputs[i].revents) continue;
        if (!(inputs[i].revents & POLLIN) || !read_au(inputs[i].fd)) {
            close_au();
            enqueue(AU_OFF);
            next_scan = millis() + 200;
            break;
        }
    }
}

bool kn_send(int32_t event) {
    int key = abs(event);
    int fd = keyboard;
    struct input_event e = { .type = EV_KEY, .value = event > 0 };
    if (key >= 256 && key <= 259) {
        fd = mouse;
        e.type = EV_REL;
        e.code = key < 258 ? REL_WHEEL : REL_HWHEEL;
        e.value = (key == WHEEL_UP || key == 259) ? 1 : -1;
    } else if (key >= 260 && key <= 262) {
        fd = mouse;
        e.code = BTN_MIDDLE + key - 260;
    } else {
        if (key >= 256 || !codes[key]) return false;
        e.code = codes[key];
    }
    struct input_event events[] = { e, { .type = EV_SYN, .code = SYN_REPORT } };
    return write(fd, events, sizeof(events)) == sizeof(events);
}

bool kn_scroll(int32_t dx, int32_t dy, uint8_t phase) {
    (void)phase;
    if (mouse < 0 || (!dx && !dy)) return true;
    struct input_event events[3];
    size_t n = 0;
#ifdef REL_WHEEL_HI_RES
    if (dy) events[n++] = (struct input_event){ .type = EV_REL, .code = REL_WHEEL_HI_RES, .value = dy * 4 };
#else
    if (dy) events[n++] = (struct input_event){ .type = EV_REL, .code = REL_WHEEL, .value = dy > 0 ? 1 : -1 };
#endif
#ifdef REL_HWHEEL_HI_RES
    if (dx) events[n++] = (struct input_event){ .type = EV_REL, .code = REL_HWHEEL_HI_RES, .value = -dx * 4 };
#else
    if (dx) events[n++] = (struct input_event){ .type = EV_REL, .code = REL_HWHEEL, .value = dx > 0 ? -1 : 1 };
#endif
    events[n++] = (struct input_event){ .type = EV_SYN, .code = SYN_REPORT };
    return write(mouse, events, n * sizeof(events[0])) == (ssize_t)(n * sizeof(events[0]));
}

bool kn_mission_control(void) { return false; }
