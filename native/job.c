// Built into the editor and input loop. At most one light request can be in flight
// per process. Never queue stale actions while offline or hold up key releases.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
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
bool kn_camera_exec(const uint8_t *program, size_t pn, const uint8_t *mode, size_t mn,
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
