// DM_HLECOUNT=<output file, may contain %d = process id> (Mac diagnostic, for HLE coverage audit): count how many times each HLE is called by the guest and write a TSV "category name count" on exit (including 0 counts).
// Method: at load time, resolve guest references to host implementations (forced takeover / HLE table / libc passthrough / unimplemented stubs) to a counting stub:
//   ldr x16, =&count; movz x17, #1; stadd x17, [x16]; ldr x16, =implementation; br x16
// Touches only x16 / x17, which may be clobbered between calls; arguments and return values pass through unchanged. Stubs are written in a writable page and sealed read-only executable when loading ends (hlecount_seal).
// svc is counted separately by number (the hle_svc.c dispatch entry calls hlecount_svc). Unavailable on iOS (code written at runtime cannot execute).
#include "dm.h"
#include <stdatomic.h>
#include <sys/mman.h>
#include <unistd.h>
#define HC_MAX 8192
static struct { const char *kind, *name; void *fn; _Atomic uint64_t n; } g_hc[HC_MAX];
static unsigned g_nhc; static uint32_t *g_hcode; static int g_hon = -1, g_hsealed; static const char *g_hpath;
static _Atomic uint64_t g_hsvc[256];
static int hc_on(void) { if (g_hon < 0) { g_hpath = getenv("DM_HLECOUNT"); g_hon = g_hpath != NULL; } return g_hon; }
static pthread_mutex_t g_hmu = PTHREAD_MUTEX_INITIALIZER;   // r86: the snapshot thread, hlecount_flush and atexit could truncate/write the same file at once
static void hc_write_to(const char *suffix) {
    // r33: the path was the printf format itself: a DM_HLECOUNT with %s/%n read/wrote through varargs that are not there.
    // Only %d is substituted (the process id, parallel runs each write their own copy); every other % is literal.
    // r86: a path (or snapshot suffix) that did not fit was silently truncated and the TSV
    // landed in a different file than DM_HLECOUNT named; refuse instead, as amiibo's put does.
    char pth[1024]; size_t n = 0; const char *q = g_hpath ? g_hpath : "";
    for (; *q && n + 1 < sizeof pth; q++) {
        if (q[0] == '%' && q[1] == 'd') { int w = snprintf(pth + n, sizeof pth - n, "%d", (int)getpid()); if (w < 0 || (size_t)w >= sizeof pth - n) { LOG("[RED] DM_HLECOUNT path too long, not written"); return; } n += (size_t)w; q++; }
        else pth[n++] = *q;
    }
    if (*q || !n) { LOG("[RED] DM_HLECOUNT path too long or empty, not written"); return; }
    pth[n] = 0;
    if (suffix && snprintf(pth + n, sizeof pth - n, "%s", suffix) >= (int)(sizeof pth - n)) { LOG("[RED] DM_HLECOUNT path too long, not written"); return; }
    pthread_mutex_lock(&g_hmu);
    FILE *f = fopen(pth, "w"); if (!f) { LOG("[RED] DM_HLECOUNT cannot write %s", pth); pthread_mutex_unlock(&g_hmu); return; }
    fprintf(f, "kind\tname\tcount\n");
    for (unsigned i = 0; i < g_nhc; i++) fprintf(f, "%s\t%s\t%llu\n", g_hc[i].kind, g_hc[i].name, (unsigned long long)atomic_load(&g_hc[i].n));
    for (int k = 0; k < 256; k++) if (atomic_load(&g_hsvc[k])) fprintf(f, "SVC\t%#x\t%llu\n", k, (unsigned long long)atomic_load(&g_hsvc[k]));
    fclose(f); LOG("DM_HLECOUNT: %u entries → %s", g_nhc, pth);
    pthread_mutex_unlock(&g_hmu);
}
static void hc_write(void) { hc_write_to(NULL); }
// DM_HLECOUNT_AT=<s>[,<s>…]: also a snapshot at those seconds from process start, as <file>.<s>: the difference of two shows what the guest calls in between (where the exit
// never comes, as on Android, where the launcher kills the game process; or to see what a game polls while it waits, Donkey Kong Bananza's boot screen)
extern uint64_t g_t0_ns;
static void *hc_at_main(void *arg) {
    char *list = arg, *save = NULL;
    for (char *t = strtok_r(list, ",", &save); t; t = strtok_r(NULL, ",", &save)) {
        double at = atof(t);
        if (!(at >= 0) || at > 86400) continue;   // r33: Inf/NaN/huge atof spun this thread forever; a day is past any snapshot
        while (now_ns() >= g_t0_ns && (now_ns() - g_t0_ns) / 1e9 < at) usleep(20000);
        char suf[32]; snprintf(suf, sizeof suf, ".%s", t); hc_write_to(suf);
    }
    free(list); return NULL;
}
void *hlecount_wrap(const char *kind, const char *name, void *fn) {
    if (!hc_on() || !fn) return fn;
    if (!name) name = "?"; if (!kind) kind = "?";   // r33: strcmp/%s on NULL
    if (g_hsealed) { static int once; if (!once++) LOG("[RED] DM_HLECOUNT: resolution after the pages were sealed (%s), later entries are not counted", name); return fn; }
    for (unsigned i = 0; i < g_nhc; i++) if (g_hc[i].fn == fn && !strcmp(g_hc[i].name, name)) return g_hcode + 12 * i;   // Same name and same implementation reuse one stub
    if (g_nhc == HC_MAX) die("DM_HLECOUNT more than %d entries", HC_MAX);
    if (!g_hcode) { g_hcode = mmap(NULL, HC_MAX * 48, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0); if (g_hcode == MAP_FAILED) die("DM_HLECOUNT mmap"); atexit(hc_write); }
    unsigned i = g_nhc++; g_hc[i].kind = kind; g_hc[i].name = name; g_hc[i].fn = fn;
    uint32_t *w = g_hcode + 12 * i;                                  // 48 bytes: 5 instructions + 1 empty + two 8-byte literals (offsets 0x18 / 0x20)
    w[0] = 0x58000000 | ((0x18 / 4) << 5) | 16;                      // ldr x16, [pc+0x18]   → &count
    w[1] = 0xD2800031;                                                // movz x17, #1
    w[2] = 0xF8200000 | (17u << 16) | (16u << 5) | 31;               // stadd x17, [x16] (ldadd with destination xzr)
    w[3] = 0x58000000 | (((0x20 - 0xc) / 4) << 5) | 16;              // ldr x16, [pc+0x14]   → implementation
    w[4] = 0xD61F0200;                                                // br x16
    w[5] = 0xD503201F;                                                // nop
    uint64_t a = (uint64_t)&g_hc[i].n, b = (uint64_t)fn; memcpy(w + 6, &a, 8); memcpy(w + 8, &b, 8);
    return w;
}
void hlecount_seal(void) {
    if (!hc_on() || !g_hcode || g_hsealed) return;   // r86: a second seal re-mprotected and spawned a second snapshot thread writing the same files
    if (mprotect(g_hcode, HC_MAX * 48, PROT_READ | PROT_EXEC)) die("DM_HLECOUNT mprotect");
    g_hsealed = 1;
    plat_icache_invalidate(g_hcode, HC_MAX * 48);
    LOG("DM_HLECOUNT: %u counting stubs sealed", g_nhc);
    const char *at = getenv("DM_HLECOUNT_AT"); pthread_t th;
    if (at && *at) { char *copy = strdup(at); if (copy && !pthread_create(&th, NULL, hc_at_main, copy)) pthread_detach(th); else free(copy); }
}
void hlecount_svc(int num) { if (g_hon > 0 && num >= 0 && num < 256) atomic_fetch_add(&g_hsvc[num], 1); }
void hlecount_flush(void) { if (hc_on() && g_hcode) hc_write(); }   // Also write a copy on the graceful exit path (SIGTERM / scene disconnect)
