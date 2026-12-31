// One bounded Bonjour search, only when the user asks to discover lights.
#include <dns_sd.h>
#include <poll.h>
#include <arpa/inet.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

struct search {
    DNSServiceRef connection;
    DNSServiceRef queries[16];
    size_t count, used, limit;
    char *out;
};

static void resolved(DNSServiceRef ref, DNSServiceFlags flags, uint32_t interface,
                     DNSServiceErrorType error, const char *full, const char *host,
                     uint16_t port, uint16_t len, const unsigned char *txt, void *context) {
    (void)ref; (void)flags; (void)interface; (void)full; (void)len; (void)txt;
    struct search *s = context;
    if (error || !host || strpbrk(host, "\r\n;")) return;
    size_t available = s->limit - s->used;
    int n = snprintf(s->out + s->used, available, "%s;%u\n", host, ntohs(port));
    if (n > 0 && (size_t)n < available) s->used += (size_t)n;
}

static void found(DNSServiceRef ref, DNSServiceFlags flags, uint32_t interface,
                  DNSServiceErrorType error, const char *name, const char *type,
                  const char *domain, void *context) {
    (void)ref;
    struct search *s = context;
    if (error || !(flags & kDNSServiceFlagsAdd) || s->count == 16) return;
    DNSServiceRef query = s->connection;
    if (!DNSServiceResolve(&query, kDNSServiceFlagsShareConnection, interface,
                           name, type, domain, resolved, s)) s->queries[s->count++] = query;
}

static uint64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

uint64_t kn_discover(uint8_t *buffer, size_t size) {
    struct search s = { .limit = size, .out = (char *)buffer };
    if (DNSServiceCreateConnection(&s.connection)) return 0;
    DNSServiceRef browser = s.connection;
    if (!DNSServiceBrowse(&browser, kDNSServiceFlagsShareConnection, 0,
                          "_elg._tcp", "local.", found, &s)) {
        struct pollfd p = { .fd = DNSServiceRefSockFD(s.connection), .events = POLLIN };
        uint64_t end = now_ms() + 1400;
        for (;;) {
            uint64_t now = now_ms();
            if (now >= end || poll(&p, 1, (int)(end - now)) <= 0 ||
                !(p.revents & POLLIN) || DNSServiceProcessResult(s.connection)) break;
        }
    }
    // The shared parent owns the browse and resolve operations.
    DNSServiceRefDeallocate(s.connection);
    return s.used;
}
