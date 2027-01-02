#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <limits.h>
#include <linux/videodev2.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <time.h>
#include <unistd.h>

// v4l2loopback's client-usage event (also sent on STREAMOFF / reader exit).
#define CLIENT_USAGE (V4L2_EVENT_PRIVATE_START + 0x08e00000 + 1)
enum { WIDTH = 1280, HEIGHT = 720, STRIDE = WIDTH * 2 };
static int output = -1, input = -1;
static bool reading;
static uint8_t picture[HEIGHT * STRIDE];
static struct { void *data; size_t size; } buffers[4];
static struct v4l2_pix_format source;
static volatile sig_atomic_t stopping;
static pid_t parent;
static uint64_t last_frame, last_blank;

static void interrupted(int sig) { (void)sig; stopping = 1; }
static uint64_t millis(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static bool field(const char *dir, const char *key, char *value, size_t cap) {
    char path[PATH_MAX];
    if (snprintf(path, sizeof(path), "%s/%s", dir, key) >= (int)sizeof(path)) return false;
    FILE *f = fopen(path, "re");
    if (!f) return false;
    bool ok = fgets(value, (int)cap, f) && (strchr(value, '\n') || feof(f));
    fclose(f);
    if (!ok) return false;
    value[strcspn(value, "\r\n")] = 0;
    return *value != 0;
}

// Never identify a source by its changing /dev/videoN number or friendly name.
static bool identity(const char *dir, char id[513]) {
    char path[PATH_MAX], iface[32], vendor[8], product[8], serial[240];
    if (!field(dir, "index", iface, sizeof(iface)) || strcmp(iface, "0") ||
        !realpath(dir, path) || strstr(path, "/virtual/")) return false;
    for (char *end; (end = strrchr(path, '/')); ) {
        *end = 0;
        if (!field(path, "idVendor", vendor, sizeof(vendor))) continue;
        if (!field(path, "idProduct", product, sizeof(product)) ||
            !field(path, "serial", serial, sizeof(serial))) return false;
        int used = snprintf(id, 513, "usb:%s:%s:", vendor, product);
        for (size_t i = 0; serial[i]; ++i)
            used += snprintf(id + used, 513 - used, "%02x", (unsigned char)serial[i]);
        return true;
    }
    return false;
}

static int open_node(const char *dir) {
    char path[PATH_MAX], dev[40];
    if (!field(dir, "dev", dev, sizeof(dev))) return -1;
    snprintf(path, sizeof(path), "/dev%s", strrchr(dir, '/'));
    int fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return -1;
    struct stat st;
    if (!fstat(fd, &st) && S_ISCHR(st.st_mode)) {
        char actual[40];
        snprintf(actual, sizeof(actual), "%u:%u", major(st.st_rdev), minor(st.st_rdev));
        if (!strcmp(actual, dev)) return fd;
    }
    close(fd);
    return -1;
}

int32_t kn_cam_inventory(uint8_t *dst, size_t cap) {
    glob_t nodes = {0};
    glob("/sys/class/video4linux/video*", 0, NULL, &nodes);
    size_t used = 0;
    for (size_t i = 0; i < nodes.gl_pathc; ++i) {
        const char *dir = nodes.gl_pathv[i];
        char id[513], name[193];
        if (!identity(dir, id) || !field(dir, "name", name, sizeof(name))) continue;
        for (char *p = name; *p; ++p) if ((unsigned char)*p < 32 || *p == 127) *p = ' ';
        int n = snprintf((char *)dst + used, cap - used, "%s\t%s\n", id, name);
        if (n < 0 || (size_t)n >= cap - used) { globfree(&nodes); return -1; }
        used += n;
    }
    globfree(&nodes);
    return (int32_t)used;
}

static bool blank(void) {
    // Limited-range YUYV black, not the last frame from a disconnected camera.
    for (size_t i = 0; i < sizeof(picture); i += 2) {
        picture[i] = 16;
        picture[i+1] = 128;
    }
    last_blank = millis();
    return write(output, picture, sizeof(picture)) == sizeof(picture);
}

static bool format(int fd, enum v4l2_buf_type type, struct v4l2_pix_format *actual) {
    struct v4l2_format fmt = { .type = type, .fmt.pix = {
        .width = WIDTH, .height = HEIGHT, .pixelformat = V4L2_PIX_FMT_YUYV, .field = V4L2_FIELD_NONE
    }};
    if (ioctl(fd, VIDIOC_S_FMT, &fmt) < 0 || fmt.fmt.pix.pixelformat != V4L2_PIX_FMT_YUYV) return false;
    *actual = fmt.fmt.pix;
    return true;
}

int32_t kn_cam_start(const uint8_t *mode, size_t n) {
    if ((n == 7 && !memcmp(mode, "managed", 7)) || (n == 14 && !memcmp(mode, "desktop-camera", 14)))
        parent = getppid();
    if (!parent && (n != 3 || memcmp(mode, "run", 3))) return -1;
    glob_t nodes = {0};
    glob("/sys/class/video4linux/video*", 0, NULL, &nodes);
    for (size_t i = 0; i < nodes.gl_pathc; ++i) {
        char name[64];
        const char *dir = nodes.gl_pathv[i];
        if (!field(dir, "name", name, sizeof(name)) || strcmp(name, "Knurl Camera")) continue;
        int fd = open_node(dir);
        if (fd < 0) continue;
        struct v4l2_capability caps = {0};
        if (ioctl(fd, VIDIOC_QUERYCAP, &caps) || strcasecmp((char *)caps.driver, "v4l2 loopback") ||
            !(caps.device_caps & V4L2_CAP_VIDEO_OUTPUT)) { close(fd); continue; }
        if (output >= 0) { close(fd); close(output); output = -1; break; }
        output = fd;
    }
    globfree(&nodes);
    if (output < 0) {
        fprintf(stderr, "Knurl Camera: need one writable v4l2loopback device labeled 'Knurl Camera'.\n");
        return -1;
    }
    struct v4l2_pix_format fmt;
    struct v4l2_event_subscription sub = { .type = CLIENT_USAGE, .flags = V4L2_EVENT_SUB_FL_SEND_INITIAL };
    if (!format(output, V4L2_BUF_TYPE_VIDEO_OUTPUT, &fmt) || fmt.width != WIDTH || fmt.height != HEIGHT ||
        fmt.bytesperline != STRIDE || ioctl(output, VIDIOC_SUBSCRIBE_EVENT, &sub) || !blank()) {
        fprintf(stderr, "Knurl Camera: need a free 720p YUYV loopback with client-usage events.\n");
        close(output);
        output = -1;
        return -1;
    }
    signal(SIGINT, interrupted);
    signal(SIGTERM, interrupted);
    if (!parent) fprintf(stderr, "Select Knurl Camera in your video app. Ctrl+C to stop.\n");
    return 1;
}

void kn_cam_stop(void) {
    if (input < 0) return;
    enum v4l2_buf_type type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    ioctl(input, VIDIOC_STREAMOFF, &type);
    for (size_t i = 0; i < 4; ++i) {
        if (buffers[i].data) munmap(buffers[i].data, buffers[i].size);
        buffers[i].data = NULL;
    }
    close(input);
    input = -1;
    blank();
}

bool kn_cam_open(const uint8_t *wanted, size_t n, int32_t fps) {
    (void)fps; // V4L2 loopback keeps its existing fixed format.
    glob_t nodes = {0};
    glob("/sys/class/video4linux/video*", 0, NULL, &nodes);
    const char *match = NULL;
    for (size_t i = 0; i < nodes.gl_pathc; ++i) {
        char id[513];
        if (!identity(nodes.gl_pathv[i], id) || strlen(id) != n || memcmp(id, wanted, n)) continue;
        if (match) { match = NULL; break; }
        match = nodes.gl_pathv[i];
    }
    char id[513];
    if (match) input = open_node(match);
    if (input >= 0 && (!identity(match, id) || strlen(id) != n || memcmp(id, wanted, n))) {
        close(input);
        input = -1;
    }
    globfree(&nodes);
    if (input < 0) return false;
    struct v4l2_capability caps = {0};
    struct v4l2_requestbuffers req = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP, .count = 4 };
    if (ioctl(input, VIDIOC_QUERYCAP, &caps) || !(caps.device_caps & V4L2_CAP_VIDEO_CAPTURE) ||
        !format(input, req.type, &source) || !source.width || source.width > 8192 || source.width % 2 ||
        !source.height || source.height > 8192 || source.bytesperline < source.width * 2 ||
        ioctl(input, VIDIOC_REQBUFS, &req) || req.count < 2 || req.count > 4) goto fail;
    for (unsigned i = 0; i < req.count; ++i) {
        struct v4l2_buffer buf = { .type = req.type, .memory = req.memory, .index = i };
        if (ioctl(input, VIDIOC_QUERYBUF, &buf)) goto fail;
        void *ptr = mmap(NULL, buf.length, PROT_READ | PROT_WRITE, MAP_SHARED, input, buf.m.offset);
        if (ptr == MAP_FAILED) goto fail;
        buffers[i].data = ptr;
        buffers[i].size = buf.length;
        if (ioctl(input, VIDIOC_QBUF, &buf)) goto fail;
    }
    if (ioctl(input, VIDIOC_STREAMON, &req.type)) goto fail;
    last_frame = millis();
    return true;
fail:
    fprintf(stderr, "Knurl Camera: cannot start this source; check access and YUYV support.\n");
    kn_cam_stop();
    return false;
}

// Scale pairs together so the shared U/V bytes never swap. Center crop to 16:9.
static void convert(const uint8_t *data) {
    if (source.width == WIDTH && source.height == HEIGHT && source.bytesperline == STRIDE) {
        memcpy(picture, data, sizeof(picture));
        return;
    }
    unsigned w = source.width, h = source.height;
    if (w * HEIGHT > h * WIDTH) w = h * WIDTH / HEIGHT;
    else h = w * HEIGHT / WIDTH;
    unsigned left = ((source.width - w) / 2) & ~1U, top = (source.height - h) / 2;
    for (unsigned y = 0; y < HEIGHT; ++y) {
        const uint8_t *row = data + (size_t)(top + y * h / HEIGHT) * source.bytesperline;
        for (unsigned x = 0; x < WIDTH; x += 2)
            memcpy(picture + y * STRIDE + x * 2, row + 2 * (left + ((x * w / WIDTH) & ~1U)), 4);
    }
}

int32_t kn_cam_tick(void) {
    uint64_t end = millis() + 500;
    while (!stopping && (!parent || getppid() == parent)) {
        uint64_t now = millis();
        if (now >= end) return reading;
        struct pollfd fds[] = {{output, POLLPRI, 0}, {input, POLLIN, 0}};
        int timeout = (int)(end - now);
        if (reading && timeout > 50) timeout = input < 0 ? 34 : 50;
        if (poll(fds, 2, timeout) < 0) { if (errno == EINTR) continue; return -2; }
        if (fds[0].revents & (POLLHUP | POLLERR | POLLNVAL)) return -2;
        if (fds[0].revents & POLLPRI) {
            struct v4l2_event ev = {0};
            if (ioctl(output, VIDIOC_DQEVENT, &ev)) return -2;
            uint32_t count;
            memcpy(&count, ev.u.data, sizeof(count));
            if (ev.type == CLIENT_USAGE) reading = count != 0;
            return reading;
        }
        if (!reading) continue;
        if (input < 0) {
            if (millis() - last_blank >= 33 && !blank()) return -2;
            continue;
        }
        if (fds[1].revents & (POLLHUP | POLLERR | POLLNVAL) || millis() - last_frame > 2000) return 2;
        if (!fds[1].revents && millis() - last_frame > 200 && !blank()) return -2;
        if (fds[1].revents & POLLIN) {
            struct v4l2_buffer buf = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP };
            if (ioctl(input, VIDIOC_DQBUF, &buf)) { if (errno == EAGAIN) continue; return 2; }
            if (buf.index >= 4 || !buffers[buf.index].data || buf.bytesused > buffers[buf.index].size ||
                buf.bytesused < (size_t)source.bytesperline * source.height || buf.flags & V4L2_BUF_FLAG_ERROR) return 2;
            convert(buffers[buf.index].data);
            if (ioctl(input, VIDIOC_QBUF, &buf)) return 2;
            if (write(output, picture, sizeof(picture)) != sizeof(picture)) return -2;
            last_frame = millis();
        }
    }
    return -1;
}

void kn_cam_watch(const uint8_t *path, size_t n) { (void)path; (void)n; }
void kn_cam_configure(const uint8_t *json, size_t n) { (void)json; (void)n; }

void kn_cam_close(void) {
    kn_cam_stop();
    if (output >= 0) close(output);
}
