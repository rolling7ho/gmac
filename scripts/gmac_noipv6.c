/*
 * gmac_noipv6.c
 *
 * This file is part of Gmac, a fork of Whisky.
 *
 * Gmac is free software: you can redistribute it and/or modify it under the terms
 * of the GNU General Public License as published by the Free Software Foundation,
 * either version 3 of the License, or (at your option) any later version.
 *
 * Gmac is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
 * without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
 * See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with Gmac.
 * If not, see https://www.gnu.org/licenses/.
 */

#include <arpa/inet.h>
#include <arpa/nameser.h>
#include <errno.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <netinet/in.h>
#include <pthread.h>
#include <resolv.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

#define DYLD_INTERPOSE(_replacement, _replacee) \
    __attribute__((used)) static struct { \
        const void *replacement; \
        const void *replacee; \
    } _interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = { \
        (const void *)(unsigned long)&_replacement, \
        (const void *)(unsigned long)&_replacee \
    };

#ifndef ns_t_a
#define ns_t_a 1
#endif

#ifndef ns_t_aaaa
#define ns_t_aaaa 28
#endif

#ifndef ns_c_in
#define ns_c_in 1
#endif

struct ifaddrs_tracking {
    struct ifaddrs *copy_nodes;
    struct ifaddrs *raw_head;
    struct ifaddrs_tracking *next;
};

struct v4mapped_addrinfo_tracking {
    struct addrinfo *head;
    struct sockaddr_in6 *addrs;
    char *canonname;
    struct v4mapped_addrinfo_tracking *next;
};

static int g_shim_active = 1;
static int g_shim_debug = 0;
static pthread_mutex_t g_ifaddrs_mutex = PTHREAD_MUTEX_INITIALIZER;
static struct ifaddrs_tracking *g_ifaddrs_list = NULL;
static pthread_mutex_t g_addrinfo_mutex = PTHREAD_MUTEX_INITIALIZER;
static struct v4mapped_addrinfo_tracking *g_addrinfo_list = NULL;

__attribute__((constructor))
static void gmac_noipv6_init(void) {
    const char *enabled = getenv("GMAC_NOIPV6");
    if (enabled != NULL && strcmp(enabled, "0") == 0) {
        g_shim_active = 0;
    }
    const char *debug = getenv("GMAC_NOIPV6_DEBUG");
    if (debug != NULL && strcmp(debug, "1") == 0) {
        g_shim_debug = 1;
    }
    if (g_shim_debug) {
        fprintf(stderr, "[gmac-noipv6] initialized pid=%d active=%d\n", getpid(), g_shim_active);
    }
}

static void debug_log(const char *fmt, ...) {
    if (!g_shim_debug) {
        return;
    }
    va_list args;
    va_start(args, fmt);
    fprintf(stderr, "[gmac-noipv6] ");
    vfprintf(stderr, fmt, args);
    fprintf(stderr, "\n");
    va_end(args);
}

static int is_blocked_ipv6_addr(const struct in6_addr *addr) {
    if (addr == NULL) {
        return 0;
    }
    if (IN6_IS_ADDR_LOOPBACK(addr)
        || IN6_IS_ADDR_UNSPECIFIED(addr)
        || IN6_IS_ADDR_V4MAPPED(addr)
        || IN6_IS_ADDR_LINKLOCAL(addr)
        || IN6_IS_ADDR_MC_NODELOCAL(addr)
        || IN6_IS_ADDR_MC_LINKLOCAL(addr)) {
        return 0;
    }
    return 1;
}

static int is_blocked_ipv6_sockaddr(const struct sockaddr *sa, socklen_t len) {
    if (sa == NULL || len < (socklen_t)sizeof(struct sockaddr_in6) || sa->sa_family != AF_INET6) {
        return 0;
    }
    const struct sockaddr_in6 *sin6 = (const struct sockaddr_in6 *)sa;
    return is_blocked_ipv6_addr(&sin6->sin6_addr);
}

static int my_connect(int socket, const struct sockaddr *address, socklen_t address_len) {
    if (g_shim_active && is_blocked_ipv6_sockaddr(address, address_len)) {
        debug_log("blocked connect() to non-local IPv6 address");
        errno = ENETUNREACH;
        return -1;
    }
    return connect(socket, address, address_len);
}
DYLD_INTERPOSE(my_connect, connect)

static ssize_t my_sendto(
    int socket,
    const void *buffer,
    size_t length,
    int flags,
    const struct sockaddr *dest_addr,
    socklen_t dest_len
) {
    if (g_shim_active && dest_addr != NULL && is_blocked_ipv6_sockaddr(dest_addr, dest_len)) {
        debug_log("blocked sendto() to non-local IPv6 address");
        errno = ENETUNREACH;
        return -1;
    }
    return sendto(socket, buffer, length, flags, dest_addr, dest_len);
}
DYLD_INTERPOSE(my_sendto, sendto)

static ssize_t my_sendmsg(int socket, const struct msghdr *message, int flags) {
    if (g_shim_active
        && message != NULL
        && message->msg_name != NULL
        && is_blocked_ipv6_sockaddr((const struct sockaddr *)message->msg_name, message->msg_namelen)) {
        debug_log("blocked sendmsg() to non-local IPv6 address");
        errno = ENETUNREACH;
        return -1;
    }
    return sendmsg(socket, message, flags);
}
DYLD_INTERPOSE(my_sendmsg, sendmsg)

static int synthesize_v4mapped_getaddrinfo(
    const char *node,
    const char *service,
    const struct addrinfo *hints,
    struct addrinfo **res
) {
    if (res == NULL) {
        return EAI_NONAME;
    }
    *res = NULL;

    struct addrinfo v4_hints = *hints;
    v4_hints.ai_family = AF_INET;
    v4_hints.ai_flags &= ~(AI_V4MAPPED | AI_ALL);
#ifdef AI_V4MAPPED_CFG
    v4_hints.ai_flags &= ~AI_V4MAPPED_CFG;
#endif

    struct addrinfo *v4_res = NULL;
    int gai = getaddrinfo(node, service, &v4_hints, &v4_res);
    if (gai != 0) {
        return gai;
    }

    size_t count = 0;
    const char *first_canon = NULL;
    for (struct addrinfo *cur = v4_res; cur != NULL; cur = cur->ai_next) {
        if (cur->ai_family == AF_INET && cur->ai_addr != NULL
            && cur->ai_addrlen >= (socklen_t)sizeof(struct sockaddr_in)) {
            if (first_canon == NULL && cur->ai_canonname != NULL) {
                first_canon = cur->ai_canonname;
            }
            count++;
        }
    }

    if (count == 0) {
        freeaddrinfo(v4_res);
        return EAI_NONAME;
    }

    struct addrinfo *nodes = calloc(count, sizeof(struct addrinfo));
    struct sockaddr_in6 *addrs = calloc(count, sizeof(struct sockaddr_in6));
    struct v4mapped_addrinfo_tracking *tracking = malloc(sizeof(struct v4mapped_addrinfo_tracking));
    char *canon_copy = NULL;
    if (first_canon != NULL) {
        size_t canon_len = strlen(first_canon);
        canon_copy = malloc(canon_len + 1);
        if (canon_copy != NULL) {
            memcpy(canon_copy, first_canon, canon_len + 1);
        }
    }

    if (nodes == NULL || addrs == NULL || tracking == NULL || (first_canon != NULL && canon_copy == NULL)) {
        free(canon_copy);
        free(tracking);
        free(addrs);
        free(nodes);
        freeaddrinfo(v4_res);
        return EAI_MEMORY;
    }

    size_t idx = 0;
    for (struct addrinfo *cur = v4_res; cur != NULL; cur = cur->ai_next) {
        if (cur->ai_family != AF_INET || cur->ai_addr == NULL
            || cur->ai_addrlen < (socklen_t)sizeof(struct sockaddr_in)) {
            continue;
        }
        const struct sockaddr_in *sin = (const struct sockaddr_in *)cur->ai_addr;
        addrs[idx].sin6_len = (uint8_t)sizeof(struct sockaddr_in6);
        addrs[idx].sin6_family = AF_INET6;
        addrs[idx].sin6_port = sin->sin_port;
        memset(addrs[idx].sin6_addr.s6_addr, 0, 10);
        addrs[idx].sin6_addr.s6_addr[10] = 0xFF;
        addrs[idx].sin6_addr.s6_addr[11] = 0xFF;
        memcpy(&addrs[idx].sin6_addr.s6_addr[12], &sin->sin_addr.s_addr, 4);

        nodes[idx].ai_flags = cur->ai_flags;
        nodes[idx].ai_family = AF_INET6;
        nodes[idx].ai_socktype = cur->ai_socktype;
        nodes[idx].ai_protocol = cur->ai_protocol;
        nodes[idx].ai_addrlen = (socklen_t)sizeof(struct sockaddr_in6);
        nodes[idx].ai_addr = (struct sockaddr *)&addrs[idx];
        nodes[idx].ai_canonname = (idx == 0) ? canon_copy : NULL;
        nodes[idx].ai_next = (idx + 1 < count) ? &nodes[idx + 1] : NULL;
        idx++;
    }

    freeaddrinfo(v4_res);

    tracking->head = nodes;
    tracking->addrs = addrs;
    tracking->canonname = canon_copy;
    pthread_mutex_lock(&g_addrinfo_mutex);
    tracking->next = g_addrinfo_list;
    g_addrinfo_list = tracking;
    pthread_mutex_unlock(&g_addrinfo_mutex);

    debug_log("synthesized %zu v4-mapped IPv6 entries in getaddrinfo(%s)", count, node);
    *res = nodes;
    return 0;
}

static int my_getaddrinfo(
    const char *node,
    const char *service,
    const struct addrinfo *hints,
    struct addrinfo **res
) {
    if (!g_shim_active) {
        return getaddrinfo(node, service, hints, res);
    }
    if (node == NULL || node[0] == '\0') {
        return getaddrinfo(node, service, hints, res);
    }
    if (strcasecmp(node, "localhost") == 0 || strchr(node, ':') != NULL) {
        return getaddrinfo(node, service, hints, res);
    }
    if (hints != NULL && (hints->ai_flags & (AI_NUMERICHOST | AI_PASSIVE)) != 0) {
        return getaddrinfo(node, service, hints, res);
    }
    if (hints != NULL && hints->ai_family == AF_INET) {
        return getaddrinfo(node, service, hints, res);
    }
    if (hints != NULL && hints->ai_family == AF_INET6) {
        if ((hints->ai_flags & AI_V4MAPPED) == 0) {
            debug_log("blocked getaddrinfo(%s, AF_INET6)", node);
            if (res != NULL) {
                *res = NULL;
            }
            return EAI_NONAME;
        }
        return synthesize_v4mapped_getaddrinfo(node, service, hints, res);
    }

    struct addrinfo local_hints;
    if (hints != NULL) {
        local_hints = *hints;
    } else {
        memset(&local_hints, 0, sizeof(local_hints));
    }
    local_hints.ai_family = AF_INET;
    debug_log("forcing AF_INET in getaddrinfo(%s)", node);
    return getaddrinfo(node, service, &local_hints, res);
}
DYLD_INTERPOSE(my_getaddrinfo, getaddrinfo)

static void my_freeaddrinfo(struct addrinfo *ai) {
    if (ai == NULL) {
        return;
    }

    struct v4mapped_addrinfo_tracking *found = NULL;
    pthread_mutex_lock(&g_addrinfo_mutex);
    struct v4mapped_addrinfo_tracking **link = &g_addrinfo_list;
    while (*link != NULL) {
        if ((*link)->head == ai) {
            found = *link;
            *link = found->next;
            break;
        }
        link = &(*link)->next;
    }
    pthread_mutex_unlock(&g_addrinfo_mutex);

    if (found != NULL) {
        free(found->canonname);
        free(found->addrs);
        free(found->head);
        free(found);
        return;
    }

    freeaddrinfo(ai);
}
DYLD_INTERPOSE(my_freeaddrinfo, freeaddrinfo)

static int encode_dns_qname(const char *dname, unsigned char *buf, int buf_cap, int *out_len) {
    if (dname == NULL || dname[0] == '\0' || buf_cap < 2) {
        return -1;
    }

    size_t name_len = strlen(dname);
    if (name_len > 0 && dname[name_len - 1] == '.') {
        name_len--;
    }
    if (name_len == 0 || name_len > 253) {
        return -1;
    }

    int pos = 0;
    size_t i = 0;
    while (i < name_len) {
        size_t label_start = i;
        while (i < name_len && dname[i] != '.') {
            i++;
        }
        size_t label_len = i - label_start;
        if (label_len == 0 || label_len > 63 || pos + 1 + (int)label_len >= buf_cap) {
            return -1;
        }
        buf[pos++] = (unsigned char)label_len;
        memcpy(buf + pos, dname + label_start, label_len);
        pos += (int)label_len;
        if (i < name_len && dname[i] == '.') {
            i++;
            if (i == name_len) {
                return -1;
            }
        }
    }

    if (pos + 1 > buf_cap || pos + 1 > 255) {
        return -1;
    }
    buf[pos++] = 0;
    *out_len = pos;
    return 0;
}

static int synthesize_a_response(
    const char *dname,
    const uint32_t *addrs,
    size_t addr_count,
    unsigned char *answer,
    int anslen
) {
    if (answer == NULL || anslen < 12 || addr_count == 0) {
        return -1;
    }

    int qname_len = 0;
    if (encode_dns_qname(dname, answer + 12, anslen - 12, &qname_len) != 0) {
        return -1;
    }

    int pos = 12 + qname_len;
    if (pos + 4 > anslen) {
        return -1;
    }
    answer[pos++] = 0x00;
    answer[pos++] = 0x01;
    answer[pos++] = 0x00;
    answer[pos++] = 0x01;

    uint16_t written = 0;
    for (size_t i = 0; i < addr_count && pos + 16 <= anslen; i++) {
        answer[pos++] = 0xC0;
        answer[pos++] = 0x0C;
        answer[pos++] = 0x00;
        answer[pos++] = 0x01;
        answer[pos++] = 0x00;
        answer[pos++] = 0x01;
        answer[pos++] = 0x00;
        answer[pos++] = 0x00;
        answer[pos++] = 0x00;
        answer[pos++] = 0x3C;
        answer[pos++] = 0x00;
        answer[pos++] = 0x04;
        memcpy(answer + pos, &addrs[i], 4);
        pos += 4;
        written++;
    }

    if (written == 0) {
        return -1;
    }

    answer[0] = 0x00;
    answer[1] = 0x00;
    answer[2] = 0x81;
    answer[3] = 0x80;
    answer[4] = 0x00;
    answer[5] = 0x01;
    answer[6] = (unsigned char)((written >> 8) & 0xFF);
    answer[7] = (unsigned char)(written & 0xFF);
    answer[8] = 0x00;
    answer[9] = 0x00;
    answer[10] = 0x00;
    answer[11] = 0x00;
    return pos;
}

static int my_res_9_query(
    const char *dname,
    int class_val,
    int type,
    unsigned char *answer,
    int anslen
) {
    if (g_shim_active && type == ns_t_aaaa) {
        debug_log("blocked res_9_query(%s, AAAA)", dname != NULL ? dname : "(null)");
        h_errno = NO_DATA;
        return -1;
    }
    if (g_shim_active
        && class_val == ns_c_in
        && type == ns_t_a
        && dname != NULL
        && dname[0] != '\0'
        && answer != NULL
        && anslen >= 12) {
        struct addrinfo hints;
        memset(&hints, 0, sizeof(hints));
        hints.ai_family = AF_INET;
        hints.ai_socktype = SOCK_STREAM;

        struct addrinfo *res = NULL;
        int gai = getaddrinfo(dname, NULL, &hints, &res);
        if (gai != 0) {
            if (gai == EAI_NONAME) {
                h_errno = HOST_NOT_FOUND;
#ifdef EAI_NODATA
            } else if (gai == EAI_NODATA) {
                h_errno = NO_DATA;
#endif
            } else {
                h_errno = TRY_AGAIN;
            }
            debug_log("res_9_query(%s, A) via mDNSResponder failed: gai=%d h_errno=%d", dname, gai, h_errno);
            return -1;
        }

        uint32_t addrs[32];
        size_t count = 0;
        for (struct addrinfo *cur = res; cur != NULL && count < 32; cur = cur->ai_next) {
            if (cur->ai_family == AF_INET && cur->ai_addr != NULL) {
                uint32_t saddr = ((const struct sockaddr_in *)cur->ai_addr)->sin_addr.s_addr;
                int dup = 0;
                for (size_t j = 0; j < count; j++) {
                    if (addrs[j] == saddr) {
                        dup = 1;
                        break;
                    }
                }
                if (!dup) {
                    addrs[count++] = saddr;
                }
            }
        }
        freeaddrinfo(res);

        if (count == 0) {
            h_errno = NO_DATA;
            return -1;
        }

        int packet_len = synthesize_a_response(dname, addrs, count, answer, anslen);
        if (packet_len > 0) {
            debug_log("res_9_query(%s, A) synthesized %zu records (%d bytes)", dname, count, packet_len);
            return packet_len;
        }
    }
    return res_9_query(dname, class_val, type, answer, anslen);
}
DYLD_INTERPOSE(my_res_9_query, res_9_query)

static int should_filter_ifaddr(const struct ifaddrs *entry) {
    if (entry == NULL || entry->ifa_addr == NULL || entry->ifa_addr->sa_family != AF_INET6) {
        return 0;
    }
    const struct sockaddr_in6 *sin6 = (const struct sockaddr_in6 *)entry->ifa_addr;
    return is_blocked_ipv6_addr(&sin6->sin6_addr);
}

static int my_getifaddrs(struct ifaddrs **ifap) {
    if (!g_shim_active || ifap == NULL) {
        return getifaddrs(ifap);
    }

    struct ifaddrs *raw_head = NULL;
    int status = getifaddrs(&raw_head);
    if (status != 0 || raw_head == NULL) {
        *ifap = raw_head;
        return status;
    }

    size_t total = 0;
    size_t kept = 0;
    for (struct ifaddrs *cur = raw_head; cur != NULL; cur = cur->ifa_next) {
        total++;
        if (!should_filter_ifaddr(cur)) {
            kept++;
        }
    }

    if (kept == total) {
        *ifap = raw_head;
        return 0;
    }

    if (kept == 0) {
        freeifaddrs(raw_head);
        *ifap = NULL;
        return 0;
    }

    struct ifaddrs *copy_nodes = calloc(kept, sizeof(struct ifaddrs));
    struct ifaddrs_tracking *tracking = malloc(sizeof(struct ifaddrs_tracking));
    if (copy_nodes == NULL || tracking == NULL) {
        free(copy_nodes);
        free(tracking);
        *ifap = raw_head;
        return 0;
    }

    size_t idx = 0;
    for (struct ifaddrs *cur = raw_head; cur != NULL; cur = cur->ifa_next) {
        if (should_filter_ifaddr(cur)) {
            continue;
        }
        copy_nodes[idx] = *cur;
        copy_nodes[idx].ifa_next = NULL;
        if (idx > 0) {
            copy_nodes[idx - 1].ifa_next = &copy_nodes[idx];
        }
        idx++;
    }

    tracking->copy_nodes = copy_nodes;
    tracking->raw_head = raw_head;

    pthread_mutex_lock(&g_ifaddrs_mutex);
    tracking->next = g_ifaddrs_list;
    g_ifaddrs_list = tracking;
    pthread_mutex_unlock(&g_ifaddrs_mutex);

    debug_log("filtered %zu non-local IPv6 entries from getifaddrs", total - kept);
    *ifap = copy_nodes;
    return 0;
}
DYLD_INTERPOSE(my_getifaddrs, getifaddrs)

static void my_freeifaddrs(struct ifaddrs *ifa) {
    if (ifa == NULL) {
        return;
    }

    struct ifaddrs_tracking *found = NULL;
    pthread_mutex_lock(&g_ifaddrs_mutex);
    struct ifaddrs_tracking **link = &g_ifaddrs_list;
    while (*link != NULL) {
        if ((*link)->copy_nodes == ifa) {
            found = *link;
            *link = found->next;
            break;
        }
        link = &(*link)->next;
    }
    pthread_mutex_unlock(&g_ifaddrs_mutex);

    if (found != NULL) {
        struct ifaddrs *raw_head = found->raw_head;
        free(found->copy_nodes);
        free(found);
        freeifaddrs(raw_head);
        return;
    }

    freeifaddrs(ifa);
}
DYLD_INTERPOSE(my_freeifaddrs, freeifaddrs)
