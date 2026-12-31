// Exercise the same nonblocking path used by both the editor and device bindings.
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "../native/job.c"

int main(int argc, char **argv) {
    assert(argc == 3);
    const uint8_t *exe = (uint8_t *)argv[1], *config = (uint8_t *)argv[2];
    const uint8_t command[] = "all:status";
    assert(kn_job(exe, strlen(argv[1]), config, strlen(argv[2]), command, sizeof(command) - 1));
    uint8_t reply[8192];
    for (int i = 0; i < 600; ++i) {
        int n = kn_take(reply, sizeof(reply) - 1);
        assert(n >= 0);
        if (n) {
            reply[n] = 0;
            puts((char *)reply);
            assert(kn_take(reply, sizeof(reply)) < 0);
            return 0;
        }
        usleep(10000);
    }
    return 1;
}
