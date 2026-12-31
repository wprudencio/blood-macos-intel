/* macOS 13 compatibility shims for Linux-hosted macos-x64 Blood builds.
 *
 * 1. Blood's std and compiler runtime call:
 *      os_sync_wait_on_address
 *      os_sync_wait_on_address_with_timeout
 *      os_sync_wake_by_address_any
 *      os_sync_wake_by_address_all
 *    Those symbols were introduced in macOS 14.4 and are not exported by
 *    macOS 13 libSystem. Implement them with Darwin's older __ulock_wait2
 *    and __ulock_wake, which are available on macOS 13.
 *
 * 2. Clang lowers @available() checks on Apple targets to calls to
 *    __isPlatformVersionAtLeast. Apple's clang links that helper from
 *    compiler-rt/libSystem; Linux cross builds must provide it. Our
 *    implementation parses kern.osproductversion once with sysctl.
 */

#include <errno.h>
#include <stdint.h>
#include <sys/sysctl.h>

extern int __ulock_wait2(uint32_t operation, void *addr, uint64_t value,
                         uint64_t timeout_ns, uint64_t addr2);
extern int __ulock_wake(uint32_t operation, void *addr, uint64_t wake_value);

#define UL_COMPARE_AND_WAIT 1u
#define ULF_WAKE_ALL 0x100u

/* timeout_ns == 0 waits indefinitely (same convention as __ulock_wait2). */
static int wait_common(void *addr, uint64_t expected, uint64_t timeout_ns) {
    int r = __ulock_wait2(UL_COMPARE_AND_WAIT, addr, expected, timeout_ns, 0);
    if (r == 0) return 0;
    int e = errno;
    /* The value already differs from expected: os_sync reports a wake, not an error. */
    if (e == EFAULT || e == EWOULDBLOCK || e == EAGAIN) return 0;
    errno = e;
    return -1;
}

int os_sync_wait_on_address(void *addr, uint64_t expected, uint64_t size, uint32_t flags) {
    (void)size;
    (void)flags;
    return wait_common(addr, expected, 0);
}

int os_sync_wait_on_address_with_timeout(void *addr, uint64_t expected, uint64_t size,
                                         uint32_t flags, uint32_t clockid, uint64_t timeout_ns) {
    (void)size;
    (void)flags;
    (void)clockid;
    return wait_common(addr, expected, timeout_ns);
}

int os_sync_wake_by_address_any(void *addr, uint64_t size, uint32_t flags) {
    (void)size;
    (void)flags;
    return __ulock_wake(UL_COMPARE_AND_WAIT, addr, 0);
}

int os_sync_wake_by_address_all(void *addr, uint64_t size, uint32_t flags) {
    (void)size;
    (void)flags;
    return __ulock_wake(UL_COMPARE_AND_WAIT | ULF_WAKE_ALL, addr, 0);
}

/* ---- @available() runtime helper ---------------------------------------- */

static int g_osver_ready = 0;
static unsigned g_os_major = 0, g_os_minor = 0, g_os_patch = 0;

static void read_os_version(void) {
    char buf[64];
    size_t len = sizeof(buf);
    if (sysctlbyname("kern.osproductversion", buf, &len, 0, 0) != 0) return;
    unsigned a = 0, b = 0, c = 0;
    size_t i = 0;
    size_t n = len > 0 && buf[len - 1] == 0 ? len - 1 : len;
    while (i < n && buf[i] >= '0' && buf[i] <= '9') a = a * 10u + (unsigned)(buf[i++] - '0');
    if (i < n && buf[i] == '.') i++;
    while (i < n && buf[i] >= '0' && buf[i] <= '9') b = b * 10u + (unsigned)(buf[i++] - '0');
    if (i < n && buf[i] == '.') i++;
    while (i < n && buf[i] >= '0' && buf[i] <= '9') c = c * 10u + (unsigned)(buf[i++] - '0');
    g_os_major = a;
    g_os_minor = b;
    g_os_patch = c;
    __atomic_store_n(&g_osver_ready, 1, __ATOMIC_RELEASE);
}

int __isPlatformVersionAtLeast(unsigned platform, unsigned major, unsigned minor, unsigned patch) {
    if (platform != 1u) return 0; /* PLATFORM_MACOS */
    if (!__atomic_load_n(&g_osver_ready, __ATOMIC_ACQUIRE)) read_os_version();
    if (g_os_major != major) return g_os_major > major;
    if (g_os_minor != minor) return g_os_minor > minor;
    return g_os_patch >= patch;
}
