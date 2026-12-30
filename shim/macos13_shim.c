/* macOS 13 compatibility shims for Blood's macOS 14.4+ wait/wake primitives.
 *
 * Blood's std and compiler runtime call:
 *   os_sync_wait_on_address
 *   os_sync_wait_on_address_with_timeout
 *   os_sync_wake_by_address_any
 *   os_sync_wake_by_address_all
 *
 * Those symbols were introduced in macOS 14.4 and are not exported by macOS 13
 * libSystem. This shim implements them with Darwin's older __ulock_wait2 and
 * __ulock_wake, which are available on macOS 13.
 */

#include <errno.h>
#include <stdint.h>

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
