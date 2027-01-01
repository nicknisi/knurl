// Built into the editor and input loop. At most one light request can be in flight
// per process. Never queue stale actions while offline or hold up key releases.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static pid_t worker;
static int output = -1;

// Zero: pending. Positive: JSON byte count. Negative: no reply.
int32_t kn_take(uint8_t *buf, size_t capacity) {
    if (!worker) return -1;
    int status;
    pid_t done = waitpid(worker, &status, WNOHANG);
    if (!done || (done < 0 && errno == EINTR)) return 0;
    worker = 0;
    ssize_t n = -1;
    if (done > 0 && WIFEXITED(status) && capacity) {
        do { n = read(output, buf, capacity); } while (n < 0 && errno == EINTR);
    }
    close(output);
    output = -1;
    return n > 0 ? (int32_t)n : -1;
}

bool kn_job(const uint8_t *program, size_t pn, const uint8_t *path, size_t n,
            const uint8_t *action, size_t an) {
    char exe[PATH_MAX], config[PATH_MAX], verb[160];
    if (kn_take(NULL, 0) == 0 || !pn || pn >= sizeof(exe) || !n || n >= sizeof(config) ||
        !an || an >= sizeof(verb) || memchr(program, 0, pn) || memchr(path, 0, n) ||
        memchr(action, 0, an)) return false;
    memcpy(exe, program, pn); exe[pn] = 0;
    memcpy(config, path, n); config[n] = 0;
    memcpy(verb, action, an); verb[an] = 0;
    bool cameras = !strcmp(verb, "camera-list");
    char *args[] = {exe, cameras ? "camera" : "lights", "--config", config, cameras ? "list" : verb, NULL};
    int pipefd[2];
    if (pipe(pipefd)) return false;
    posix_spawn_file_actions_t io;
    int error = posix_spawn_file_actions_init(&io);
    if (!error) {
        error = posix_spawn_file_actions_addclose(&io, pipefd[0]);
        if (!error) error = posix_spawn_file_actions_adddup2(&io, pipefd[1], STDOUT_FILENO);
        if (!error && pipefd[1] != STDOUT_FILENO) error = posix_spawn_file_actions_addclose(&io, pipefd[1]);
        pid_t pid;
        if (!error) error = posix_spawn(&pid, exe, &io, NULL, args, environ);
        if (!error) worker = pid;
        posix_spawn_file_actions_destroy(&io);
    }
    close(pipefd[1]);
    if (error) { close(pipefd[0]); return false; }
    output = pipefd[0];
    fcntl(output, F_SETFD, FD_CLOEXEC);
    return true;
}

// Replace the CLI so Ctrl+C, login supervisors and camera access belong to
// the worker, not a second idle parent process.
bool kn_exec(const uint8_t *program, size_t pn, const uint8_t *mode, size_t mn,
                    const uint8_t *path, size_t n) {
    char exe[PATH_MAX], verb[32], config[PATH_MAX];
    if (!pn || pn >= sizeof(exe) || !mn || mn >= sizeof(verb) || !n || n >= sizeof(config) ||
        memchr(program, 0, pn) || memchr(mode, 0, mn) || memchr(path, 0, n)) return false;
    memcpy(exe, program, pn); exe[pn] = 0;
    memcpy(verb, mode, mn); verb[mn] = 0;
    memcpy(config, path, n); config[n] = 0;
    char *args[] = {exe, verb, config, NULL};
    execv(exe, args);
    return false;
}

// Keep a second launch (for example, opening the app after login) from
// claiming the same inputs. The kernel drops the lock on process exit.
static int manager_lock = -1;
static pid_t video, desktop_parent;
static bool reporting;

bool kn_lock(bool desktop) {
    char file[PATH_MAX];
    const char *dir = getenv("TMPDIR");
    if (!dir || *dir != '/') dir = "/tmp";
    if (snprintf(file, sizeof(file), "%s/knurl-%u.lock", dir, (unsigned)getuid()) >= (int)sizeof(file)) return false;
    manager_lock = open(file, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0600);
    struct stat st;
    if (manager_lock < 0 || fstat(manager_lock, &st) || !S_ISREG(st.st_mode) ||
        st.st_uid != getuid() || flock(manager_lock, LOCK_EX | LOCK_NB)) return false;
    reporting = desktop;
    if (desktop) desktop_parent = getppid();
    return true;
}

bool kn_alive(void) {
    if (video && waitpid(video, NULL, WNOHANG) == video) {
        video = 0;
        if (reporting) dprintf(1, "Camera: unavailable\n");
        fprintf(stderr, "knurl: camera stopped; check setup and save settings to retry\n");
    }
    return !desktop_parent || getppid() == desktop_parent;
}

static void stop_video(void) {
    if (!video) return;
    kill(video, SIGTERM);
    for (int i = 0; i < 40; i++) {
        if (waitpid(video, NULL, WNOHANG) == video) { video = 0; return; }
        usleep(50000);
    }
    kill(video, SIGKILL);
    while (waitpid(video, NULL, 0) < 0 && errno == EINTR) {}
    video = 0;
}

void kn_manage(const uint8_t *program, size_t pn, const uint8_t *path, size_t n) {
    char exe[PATH_MAX], config[PATH_MAX];
    kn_alive();
    if (!pn || pn >= sizeof(exe) || !n || n >= sizeof(config) ||
        memchr(program, 0, pn) || memchr(path, 0, n)) {
        stop_video();
        if (reporting) dprintf(1, "Camera: off\n");
        return;
    }
    if (video) return; // The worker watches the same file for priority changes.
    memcpy(exe, program, pn); exe[pn] = 0;
    memcpy(config, path, n); config[n] = 0;
    char *args[] = {exe, reporting ? "desktop-camera" : "managed", config, NULL};
    pid_t pid;
    if (!posix_spawn(&pid, exe, NULL, NULL, args, environ)) video = pid;
    else {
        if (reporting) dprintf(1, "Camera: unavailable\n");
        fprintf(stderr, "knurl: camera helper unavailable; check the Knurl installation\n");
    }
}

void kn_finish(void) {
    stop_video();
    if (manager_lock >= 0) close(manager_lock);
    manager_lock = -1;
}
