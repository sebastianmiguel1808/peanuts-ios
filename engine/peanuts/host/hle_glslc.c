// GLSLC at run time. Fire Emblem: Three Houses (KTGL, SDK 6.5.0) compiles 9 built-in GLSL shaders at boot with the game's own runtime compiler (subsdk0, glslcCompile called through a function
// table from main+0x9c89f8; the sources are plain strings in main, e.g. "in vec3 ktglPosition0; …"). Their outputs are in no game file, and shaders are translated offline only, so the
// outputs are captured once on the Mac: DM_GLSLC_CAPTURE=<dir> writes every successful compile's GLSLC output (magic 0x19866891, the whole output's length at +0x44) to
// <dir>/<FNV-1a of the output>.glslc. shader_split.py reads that folder like any other source of GLSLC outputs (the NSP script makes it for a game whose main holds GLSL sources and imports glslcCompile).
// The compile object's first word points at its last results {GLSLCcompilationStatus *, GLSLCoutput *}; the status has "success" at +0xc and "allocation error" at +0xd, which is what the
// game itself reads after the call (main+0x9c8a04)
#include "hle.h"
#include <pthread.h>
#include <sys/stat.h>

static const char *g_capture_dir;
static void capture_init(void) { g_capture_dir = getenv("DM_GLSLC_CAPTURE"); if (g_capture_dir) { mkdir(g_capture_dir, 0755); LOG("glslc: run-time compile outputs are saved to %s", g_capture_dir); } }
/* r91: obj, its results and the output are guest pointers. They were
 * dereferenced directly and the header's length (up to 64 MiB) hashed
 * and written to disk as-is: a corrupt or short output read host
 * memory past the guest allocation and saved it. Every read now goes
 * through plat_mem_read into a host copy, and only the copy is used. */
static int grd(uint64_t a, void *out, size_t n) { return a >= 0x1000 && !plat_mem_read(a, out, n); }
static void capture(const void *obj) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    if (!obj) return;
    pthread_once(&once, capture_init);
    const char *dir = g_capture_dir; if (!dir) return;
    uint64_t res = 0, status = 0, outp = 0;
    if (!grd((uint64_t)(uintptr_t)obj, &res, sizeof res) || res > UINT64_MAX - 16 || !grd(res, &status, sizeof status) ||
        !grd(res + sizeof status, &outp, sizeof outp)) return;
    uint8_t st[2];
    if (status > UINT64_MAX - 0xe || !grd(status + 0xc, st, sizeof st) || !st[0] || st[1]) return;
    uint8_t hdr[0x48]; uint32_t n, magic;
    if (!grd(outp, hdr, sizeof hdr)) return;
    memcpy(&n, hdr + 0x44, 4); memcpy(&magic, hdr, 4);   // the output need not be aligned
    if (magic != 0x19866891 || n < 0x48 || n > (64u << 20)) { LOG("[RED] glslc: unknown output header (magic %#x length %#x), not saved", magic, n); return; }
    uint8_t *out = malloc(n);
    if (!out || !grd(outp, out, n)) { free(out); LOG("[RED] glslc: output of %u bytes is not readable whole, not saved", n); return; }
    uint64_t h = 0xcbf29ce484222325ull; for (uint32_t i = 0; i < n; i++) h = (h ^ out[i]) * 0x100000001b3ull;
    char path[1024]; if (snprintf(path, sizeof path, "%s/%016llx.glslc", dir, (unsigned long long)h) >= (int)sizeof path) { LOG("[RED] glslc: DM_GLSLC_CAPTURE path too long, output not saved"); free(out); return; }
    struct stat fst; if (!stat(path, &fst) && fst.st_size == (off_t)n) { free(out); return; }   // a cut-short earlier save is written again, not kept
    FILE *f = fopen(path, "wb"); if (!f) { LOG("[RED] glslc: cannot write %s", path); free(out); return; }
    int wrote = fwrite(out, 1, n, f) == n; free(out);
    if (fclose(f) || !wrote) { LOG("[RED] glslc: short write of %s", path); remove(path); return; }
    LOG("glslc: saved a run-time compile output %s (%u bytes)", path, n);
}

// The GPU code version the game's own GLSLC writes (glslcGetVersion returns GLSLCversion {apiMajor, apiMinor, gpuCodeVersionMajor, gpuCodeVersionMinor, package, …}, 0x34 bytes, through x8),
// 0 when the game carries no GLSLC. nvnDeviceGetInteger reports at least this as the driver's newest supported GPU code version (nvn_device.c): a game's driver, in the same SDK, runs that code
int dm_glslc_gpu_code(int *major, int *minor) {
    if (!major || !minor) return 0;
    static int v[2] = {-1, -1};
    if (v[0] < 0) {
        typedef struct { uint32_t w[16]; } glslc_version_t;
        glslc_version_t (*get)(void) = (glslc_version_t (*)(void))guest_sym("glslcGetVersion");
        v[0] = v[1] = 0;
        if (get) { glslc_version_t r = get(); v[0] = r.w[2] > 9999 ? 0 : (int)r.w[2]; v[1] = r.w[3] > 9999 ? 0 : (int)r.w[3]; LOG("glslc: GLSLC API %u.%u, GPU code version %d.%d", r.w[0], r.w[1], v[0], v[1]); }
    }
    *major = v[0]; *minor = v[1];
    return v[0] > 0;
}

HLE_FORCE("glslcCompile", "run-time GLSL compile (the game's own GLSLC compiles as usual; with DM_GLSLC_CAPTURE the outputs are saved to disk for offline translation)", uint8_t, h_glslc_Compile, void *obj) {
    static uint8_t (*orig)(void *);
    if (!orig && !(orig = guest_sym("glslcCompile"))) die("glslcCompile missing");
    uint8_t ok = orig(obj);
    if (ok) capture(obj);
    return ok;
}
