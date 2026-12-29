// nvdrv (the NVIDIA driver service): the host takes over NVN entirely and has no use for it; only the SDK movie library's hardware decoder (subsdk0's NVOMX → NvRmChannelOpen) opens /dev/nvhost-* directly.
// The original NvOsDrvOpen first connects to the nvdrv service; the host has no service process and the SDK aborts on the spot (Engage aborted when Unity created a decoder at startup).
// Takeover: opening a device always fails (fd = -1), and ioctls / mappings / event queries all return an error, so the decoder takes its own failure path
#include "hle.h"
#include <stdatomic.h>

#define NV_ERR 3   // NvError: non-zero means failure (3 = not initialized)

HLE_FORCE("NvOsDrvOpen", "nvdrv open device: the host has no nvdrv, returns −1", int, h_nvos_Open, const char *path) {
    static _Atomic int red;
    if (!atomic_fetch_add(&red, 1)) {
        /* r94: path is a guest string and %s walked it in place: one
         * running off a page end crashed the host in the log line meant
         * to explain the refusal. Copy a bounded prefix out first. */
        char shown[128]; size_t done = 0; shown[0] = 0;
        if (path) {
            while (done + 1 < sizeof shown) {
                size_t want = sizeof shown - 1 - done < 32 ? sizeof shown - 1 - done : 32;
                if (plat_mem_read((uint64_t)(uintptr_t)path + done, shown + done, want)) {
                    while (done + 1 < sizeof shown && !plat_mem_read((uint64_t)(uintptr_t)path + done, shown + done, 1) && shown[done]) done++;
                    break;
                }
                char *z = memchr(shown + done, 0, want);
                if (z) { done = (size_t)(z - shown); break; }
                done += want;
            }
            shown[done] = 0;
        }
        LOG("[RED] nvdrv: cannot open %s (the host has no nvdrv; only hardware movie decoding uses it)", path ? (done ? shown : "(unreadable)") : "(null)");
    }
    return -1;
}
HLE_FORCE("NvOsDrvClose", "nvdrv close device; nothing to do", void, h_nvos_Close, int fd) { (void)fd; }
HLE_FORCE("NvOsDrvIoctl", "nvdrv ioctl: returns an error", int, h_nvos_Ioctl, int fd, uint32_t req, void *arg, size_t n) { (void)fd; (void)req; (void)arg; (void)n; return NV_ERR; }
HLE_FORCE("NvOsDrvIoctl2", "nvdrv ioctl2: returns an error", int, h_nvos_Ioctl2, int fd, uint32_t req, void *arg, size_t n) { (void)fd; (void)req; (void)arg; (void)n; return NV_ERR; }
HLE_FORCE("NvOsDrvIoctl3", "nvdrv ioctl3: returns an error", int, h_nvos_Ioctl3, int fd, uint32_t req, void *arg, size_t n) { (void)fd; (void)req; (void)arg; (void)n; return NV_ERR; }
HLE_FORCE("NvOsDrvMapSharedMem", "nvdrv shared memory map: returns an error", int, h_nvos_MapShared, int fd) { (void)fd; return NV_ERR; }
HLE_FORCE("_Z17NvOsDrvQueryEventijPN2nn2os15SystemEventTypeE", "nvdrv query event: returns an error", int, h_nvos_QueryEvent, int fd, uint32_t id, void *ev) { (void)fd; (void)id; (void)ev; return NV_ERR; }
