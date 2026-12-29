// Host common miscellany: guest object side table, monotonic clock, C library imports that none of the modules define.
// (The former 136 HLE entries for nn::os/mem/lmem/C++ ABI have been deleted: the SDK brings its own nn::os, and at load time not one of these entries was resolved and used.)
#include <pthread.h>
#include <errno.h>
#include "hle.h"
#include <stdatomic.h>
#include "sa_align.h"

// ---------- Side table ----------
// Root guards (declared since R9, closed in R15): NULL is the empty
// slot and (void *)1 the tombstone, so neither is a key — a guest NULL
// reaching del used to tombstone empty slots until the table had no
// empty slot left, and every probe is capped at OM_SIZE turns: with
// the table full of live entries (or tombstones, for get/del) the
// uncapped probe spun forever holding g_om_lock, deadlocking every
// objmap user. put also stops only at the key or an empty slot,
// remembering the first tombstone: stopping at the tombstone inserted
// a duplicate when the key already lived past it, and the later del
// removed the new entry and resurrected the old (stale host pointer).
#define OM_SIZE (1u << 18)
static struct { const void *k; void *v; } g_om[OM_SIZE];
static pthread_mutex_t g_om_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned om_h(const void *k) { uint64_t x = (uint64_t)k; x ^= x >> 29; x *= 0xbf58476d1ce4e5b9ull; return (unsigned)(x >> 40) & (OM_SIZE - 1); }
static int om_key_ok(const void *k) { return k && k != (void *)1; }
void *objmap_get(const void *k) {
    if (!om_key_ok(k)) return NULL;
    pthread_mutex_lock(&g_om_lock);
    void *r = NULL;
    for (unsigned n = 0, i = om_h(k); n < OM_SIZE; n++, i = (i + 1) & (OM_SIZE - 1)) {
        if (g_om[i].k == k) { r = g_om[i].v; break; }
        if (!g_om[i].k) break;
    }
    pthread_mutex_unlock(&g_om_lock);
    return r;
}
void objmap_put(const void *k, void *v) {
    if (!om_key_ok(k)) return;
    pthread_mutex_lock(&g_om_lock);
    unsigned tomb = OM_SIZE;   // first tombstone in the chain, if any
    for (unsigned n = 0, i = om_h(k); n < OM_SIZE; n++, i = (i + 1) & (OM_SIZE - 1)) {
        if (g_om[i].k == k) { g_om[i].v = v; pthread_mutex_unlock(&g_om_lock); return; }
        if (g_om[i].k == (void *)1) { if (tomb == OM_SIZE) tomb = i; continue; }
        if (!g_om[i].k) {
            unsigned at = tomb != OM_SIZE ? tomb : i;
            g_om[at].k = k; g_om[at].v = v;
            pthread_mutex_unlock(&g_om_lock); return;
        }
    }
    if (tomb != OM_SIZE) {   // no empty slot, but a tombstone to reuse
        g_om[tomb].k = k; g_om[tomb].v = v;
        pthread_mutex_unlock(&g_om_lock); return;
    }
    pthread_mutex_unlock(&g_om_lock);
    die("objmap full: %u live guest objects, no slot for %p", OM_SIZE, k);
}
void *objmap_del(const void *k) {
    if (!om_key_ok(k)) return NULL;
    pthread_mutex_lock(&g_om_lock);
    void *r = NULL;
    for (unsigned n = 0, i = om_h(k); n < OM_SIZE; n++, i = (i + 1) & (OM_SIZE - 1)) {
        if (g_om[i].k == k) { r = g_om[i].v; g_om[i].k = (void *)1; g_om[i].v = NULL; break; }
        if (!g_om[i].k) break;
    }
    pthread_mutex_unlock(&g_om_lock);
    return r;
}
uint64_t now_ns(void) {
    static plat_timebase_t tb;
    if (!tb.denom) plat_timebase(&tb);
    return plat_abs_time() * tb.numer / tb.denom;
}
// Guest clock: the system counters the guest can read (mrs cntpct gate, svc GetSystemTick) all go through here. Default = now_ns().
// Freeze (only for the test driver DM_TICK_HOLD): while frozen the guest clock does not advance ⇒ the game's next tick never comes due; after unfreezing the frozen duration is subtracted, the guest clock is continuous with no jump
// DM_DETCLOCK=<step ns> (for replay / test runs; product runs do not set it = wall clock): from the first present on the guest clock becomes "advance a fixed step per present", not following the wall clock --
// the client's per-frame dt and the server tick catch-up snapshots are both determined by the present count, so frame N in a run is byte-for-byte comparable between two passes of the same replay (the foundation of byte-for-byte picture proof).
// Before the first frame the wall clock is still used (the boot period has waits that poll by time, freezing would hang them); at the switch it continues from the guest clock value at that time, no jump. It does not advance while frozen.
static _Atomic uint64_t g_gfrozen, g_glag, g_gdet, g_guest_frame; static _Atomic int g_gfz, g_gdet_on; static uint64_t g_gdet_step = 1;
uint64_t dm_guest_frame(void) { return atomic_load(&g_guest_frame); }
static int detclock_cfg(void) {
    static int c = -1; if (c < 0) { const char *e = getenv("DM_DETCLOCK"); g_gdet_step = e ? strtoull(e, 0, 0) : 0; c = g_gdet_step > 0; }
    return c;
}
static uint64_t wall_guest_ns(void) { return atomic_load(&g_gfz) ? atomic_load(&g_gfrozen) : now_ns() - atomic_load(&g_glag); }
uint64_t guest_ns(void) { return atomic_load(&g_gdet_on) ? atomic_load(&g_gdet) : wall_guest_ns(); }
/* Tanda 23 (CI #47): proyección host->guest idéntica a nxnative
 * (dm/host/hle_os.c); la mitad Apple la usa para los timestamps GPU.
 * Sin ella quedaba la débil identidad de nvn_mtl.m y una pausa o
 * DM_DETCLOCK desalineaba los reportes del guest clock. */
int guest_clock_pinned(void) { return atomic_load(&g_gdet_on) || atomic_load(&g_gfz); }
int guest_clock_frozen(void) { return atomic_load(&g_gfz); }
uint64_t guest_ns_at_host_time(uint64_t host_ns) {
    if (atomic_load(&g_gdet_on)) return atomic_load(&g_gdet);
    if (atomic_load(&g_gfz)) return atomic_load(&g_gfrozen);
    uint64_t lag = atomic_load(&g_glag);
    return host_ns >= lag ? host_ns - lag : 0;
}
// The system counter on that clock: 19.2 MHz on the Switch, 31.25 MHz (32 ns a tick) on the Switch 2, whose SDK reads cntpct_el0 and converts with that rate
// (nn::os::GetSystemTickFrequency answers 0x1dcd650, sdk 20.5.19 Ounce). Read at 19.2 MHz, every tick span a Switch 2 game measured came out 1.63 times too short, and the
// same clock's GPU timestamps 1.63 times too late: Donkey Kong Bananza's frame-rate controller took its frame for seconds long and held it at 20 fps (present interval 3)
uint64_t guest_ticks(void) { return dm_sdk_ounce() ? guest_ns() / 32 : guest_ns() * 12 / 625; }
int dm_detclock_enabled(void) { return detclock_cfg() && atomic_load(&g_gdet_on); }
void dm_guest_frame_tick(void) {
    crash_watch_frame();
    atomic_fetch_add(&g_guest_frame, 1);
    if (!detclock_cfg()) return;
    if (!atomic_load(&g_gdet_on)) {
        atomic_store(&g_gdet, wall_guest_ns()); atomic_store(&g_gdet_on, 1);
        LOG("DM_DETCLOCK: from the first present on, the guest clock advances by presents, step %llu ns", (unsigned long long)g_gdet_step); return;
    }
    if (!atomic_load(&g_gfz)) { atomic_fetch_add(&g_gdet, g_gdet_step); dm_guest_clock_advanced(); }
}
static void guest_clock_freeze_apply(int on) {
    if (on && !atomic_load(&g_gfz)) { atomic_store(&g_gfrozen, now_ns() - atomic_load(&g_glag)); atomic_store(&g_gfz, 1); }
    else if (!on && atomic_load(&g_gfz)) { atomic_store(&g_glag, now_ns() - atomic_load(&g_gfrozen)); atomic_store(&g_gfz, 0); }
}
// Freezing has several unrelated reasons (0 freeze tick for testing / loading screen, 1 App in background, 2 system keyboard up): freeze if any holds, release only when all are lifted --
// otherwise "switch to background and back while the keyboard is up" would be released early by the unfreeze on returning to foreground
static pthread_mutex_t g_gfz_mu = PTHREAD_MUTEX_INITIALIZER; static unsigned g_gfz_reasons;
// A suspended application does not run: Horizon suspends the whole process out of focus, iOS suspends a background app. The host freezes the guest clock in the background but its
// guest threads go on until they block, so a guest reading the clock twice there saw no time pass. Super Mario Galaxy 2's frame pacing (main+0x5926a8) took the interval between two
// frames as its period, got 0, and the next frame's loop that steps by it (main+0x9abd0) never ended. Guest reads of the system counter (the cntpct gate, svc GetSystemTick) wait while
// the app is in the background (reason 1); host work (dm_host_work: inside a submit or present, which the graphics suspend waits for) reads the frozen clock, as do the other reasons
static pthread_cond_t g_gfz_cv = PTHREAD_COND_INITIALIZER; static _Atomic int g_gfz_bg;
void guest_clock_read_wait(void) {
    if (!atomic_load(&g_gfz_bg) || atomic_load(&dm_host_work)) return;
    pthread_mutex_lock(&g_gfz_mu);
    while (g_gfz_reasons & 2u) pthread_cond_wait(&g_gfz_cv, &g_gfz_mu);
    pthread_mutex_unlock(&g_gfz_mu);
}
void guest_clock_freeze_for(int reason, int on) {
    pthread_mutex_lock(&g_gfz_mu);
    if (on) g_gfz_reasons |= 1u << reason; else g_gfz_reasons &= ~(1u << reason);
    guest_clock_freeze_apply(g_gfz_reasons != 0);
    atomic_store(&g_gfz_bg, (g_gfz_reasons & 2u) != 0);
    if (!(g_gfz_reasons & 2u)) pthread_cond_broadcast(&g_gfz_cv);   // after the clock is running again: a released read sees it continue
    pthread_mutex_unlock(&g_gfz_mu);
}
void guest_clock_freeze(int on) { guest_clock_freeze_for(0, on); }
// The suspended application (Android: the game paused by the user or on its return, and in the background; nxhost_lifecycle). The clock freeze above stops only the threads
// that read the clock: guest sleeps and timed waits run on host time, so a thread looping on a timed wait, a sleep, a yield or a spin gate went on waking hundreds of times a
// second with the game frozen, which burns power for nothing. Horizon suspends the whole process; here each guest thread stops at its next SVC (hle.c gate_dispatch), spin
// gate (dm_spin_wait) or sleep (dm_guest_sleep_ns), and waits on a condition variable without waking until the suspend ends. Host work (a submit or present that is under way)
// is never stopped. Set after the graphics suspend has drained the GPU work, lifted before the graphics resume
static pthread_mutex_t g_gs_mu = PTHREAD_MUTEX_INITIALIZER; static pthread_cond_t g_gs_cv = PTHREAD_COND_INITIALIZER; static _Atomic int g_gs;
void dm_guest_suspend(int on) {
    pthread_mutex_lock(&g_gs_mu);
    atomic_store(&g_gs, on != 0);
    if (!on) pthread_cond_broadcast(&g_gs_cv);
    pthread_mutex_unlock(&g_gs_mu);
}
int dm_guest_suspended(void) { return atomic_load(&g_gs); }
// Only guest threads stop: a host thread that runs guest code (the movie decoder calling the game's operator delete, hle_movie.c) is no guest thread of the suspended app.
// hle_thread.c answers by its thread record; a unit linked without it has no guest threads to stop
__attribute__((weak)) int dm_is_guest_thread(void) { return 0; }
void dm_guest_suspend_wait(void) {
    if (!atomic_load(&g_gs) || atomic_load(&dm_host_work) || !dm_is_guest_thread()) return;
    pthread_mutex_lock(&g_gs_mu);
    while (atomic_load(&g_gs)) pthread_cond_wait(&g_gs_cv, &g_gs_mu);
    pthread_mutex_unlock(&g_gs_mu);
}
// Entropy source: true random by default (arc4random); with DM_DETCLOCK on it becomes a fixed-seed splitmix64 stream (so that replay pictures are byte-for-byte comparable, the camp blue fire particles differed between two passes).
// The two outlets (libc getentropy, svc GetInfo RandomEntropy) share one stream; the call count is reported in the log (first call and every 1000 calls)
static _Atomic uint64_t g_detrng = 0x5357444554524e47ull; static _Atomic uint64_t g_detrng_n;
uint64_t dm_entropy64(void) {
    if (!detclock_cfg()) return ((uint64_t)arc4random() << 32) | arc4random();
    uint64_t z = atomic_fetch_add(&g_detrng, 0x9E3779B97F4A7C15ull) + 0x9E3779B97F4A7C15ull;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull; z = (z ^ (z >> 27)) * 0x94D049BB133111EBull; z ^= z >> 31;
    uint64_t n = atomic_fetch_add(&g_detrng_n, 1) + 1; if (n == 1 || n % 1000 == 0) LOG("DM_DETCLOCK: deterministic entropy call %llu", (unsigned long long)n);
    return z;
}
HLE("getentropy", int, g_getentropy, void *p, size_t n) {
    /* r94: p is a guest pointer and was filled in place: a buffer at a
     * page end (or in read-only guest memory, or NULL with n > 0) crashed
     * the host instead of failing. Fill a host chunk and copy it out
     * through plat_mem_write; what does not fit whole is EFAULT. */
    if (!n) return 0;
    if (!p) { errno = EFAULT; return -1; }
    int det = detclock_cfg();
    for (size_t i = 0; i < n; ) {
        uint8_t buf[4096]; size_t k = n - i < sizeof buf ? n - i : sizeof buf;
        if (!det) arc4random_buf(buf, k);
        else for (size_t j = 0; j < k; j += 8) { uint64_t v = dm_entropy64(); memcpy(buf + j, &v, k - j < 8 ? k - j : 8); }
        if (plat_mem_write((uint64_t)(uintptr_t)p + i, buf, k)) { errno = EFAULT; return -1; }
        i += k;
    }
    return 0;
}
// The SDK's own getentropy (Unicorn Overlord, SDK 16.2.4: std::random_device at nnMain) fills through nn::crypto::GenerateCryptographicallyRandomBytes, which opens the csrng service;
// Pokémon Legends: Z-A (SDK 19) calls it first thing in nnMain (main+0x1734b4)
// (InitializeCsrng → sm::Initialize, the game aborted there). The call goes through the sdk's PLT, so the takeover gives it the same stream as getentropy above
HLE_FORCE("_ZN2nn6crypto36GenerateCryptographicallyRandomBytesEPvm", "csrng service; host entropy (the getentropy stream)", void, g_csrng_bytes, void *p, size_t n) {
    g_getentropy(p, n);
}

// ---------- getenv: the game profile's game_env ----------
// Horizon gives a program no environment, and the SDK's C library starts with an empty environ. Runtimes that take their settings from the environment then run on defaults sized for the
// Switch's 64 GB alias region: Absolum's .NET GC (NativeAOT) reserves 5 × its heap limit as its region range, 3.75 GB, unless DOTNET_GCRegionRange says otherwise.
// The profile's game_env (KEY=VALUE, separated by spaces; DM_GAME_ENV overrides it, also from Documents/env.txt) answers getenv for those names; any other name goes to the SDK's own getenv
static const char **g_env_kv;   // "KEY=VALUE" strings, NULL-terminated
static void game_env_init(void) {
    const char *e = getenv("DM_GAME_ENV"); if (!e) e = DM_GAME_ENV; if (!e) e = "";   /* r37: perfil sin env */
    int n = 0; for (const char *p = e; *p; p++) n += *p == '=';
    if (!(g_env_kv = calloc((size_t)n + 1, sizeof *g_env_kv))) die("game_env allocation failed");
    char *s = strdup(e); if (!s) die("game_env allocation failed");   /* r37: strtok(NULL) */
    int k = 0;
    /* r52: strtok_r, not strtok: this runs on the guest's first getenv,
     * with other guest threads live and sharing the host libc, so the
     * global strtok state raced a guest strtok on another thread (and
     * could hand it this copy's tokens, or take its). The other strtok
     * sites run in host preload, before any guest thread exists. */
    char *save = NULL;
    for (char *t = strtok_r(s, " ", &save); t && k < n; t = strtok_r(NULL, " ", &save)) if (strchr(t, '=')) g_env_kv[k++] = t;
    if (k) LOG("game environment (%s): %s", getenv("DM_GAME_ENV") ? "DM_GAME_ENV" : "game profile game_env", e);
    else free(s);   // no accepted entry points into the copy
}
static const char *const *game_env(void) { static pthread_once_t once = PTHREAD_ONCE_INIT; pthread_once(&once, game_env_init); return g_env_kv; }
HLE_FORCE("getenv", "the game profile's game_env answers its names; the SDK's own getenv (an empty environ on Horizon) the rest", char *, g_getenv, const char *name) {
    /* r52: atomic: two guest threads' first getenv raced the plain
     * static's read/write (same value, but a data race all the same). */
    static _Atomic(char *(*)(const char *)) orig;
    size_t n = name ? strlen(name) : 0;
    for (const char *const *p = game_env(); n && *p; p++) if (!strncmp(*p, name, n) && (*p)[n] == '=') return (char *)*p + n + 1;
    char *(*f)(const char *) = atomic_load(&orig);
    if (!f) { f = guest_sym("getenv"); if (!f) return NULL; atomic_store(&orig, f); }
    return f(name);
}

// ---------- nn::mem::StandardAllocator::Allocate(size): blocks of 64 KB and more start on a 64 KB boundary, as a memory pool's GPU address does on hardware (sa_align.h) ----------
// Found on 13 Sentinels 1.10's own malloc (main 4b632573…, main+0x310550), which is StandardAllocator::Allocate(size). It gets the storage of a GPU memory pool from malloc rounded only to 4 KB (main+0x3073b8),
//   then cuts three ring heaps out of the pool at 64 KB alignment relative to the GPU address (main+0x30c118), and the pool size is exactly their sum (main+0x307adc). On the Switch a pool's GPU address is aligned to a big page;
//   the host's GPU address is the CPU address, which is only 4 KB aligned, so up to 60 KB is lost at the start, the third ring heap (16 MB, used by the main thread's allocations while a command buffer is recorded) does not fit and keeps base 0,
//   and the first allocation while recording writes through a null pointer (main+0x2fa9a0, when the prologue enters its first battle).
// Unicorn Overlord 1.05 (main c841ffe2…), the same engine: operator new (main+0x5a55d4) takes the calling thread's ring heap (bump allocator main+0x5b8504: cursor +0x20 starts at the base) and one kept base 0.
//   Past the title screen the first allocation from it returned 0, which operator new's null check skipped, and the next returned 0x200; its constructor (main+0x5a3224 via main+0x4c754) wrote to 0x268.
// This was the profile key alloc_big_align (those two games' five profiles); it is now the default for every game, so a pool's storage from the SDK's allocator gets the alignment
//   its GPU address has on hardware whatever engine cuts it. DM_ALLOC_BIG_ALIGN=0 turns it off for one run. An aligned request the heap refuses is asked again without the
//   alignment (the request hardware would have seen). Counters and the cost model: sa_align.h; the log line at the 1st, 2nd, 4th … aligned block gives them with the heap's free space
static void *(*g_sa_alloc)(void *, size_t), *(*g_sa_alloc_al)(void *, size_t, size_t);
static size_t (*g_sa_free_size)(const void *), (*g_sa_free_big)(const void *);   // GetTotalFreeSize / GetAllocatableSize, for the log line only (NULL in an SDK without them)
static int g_sa_big_align;
static sa_stats g_sa_st;
static pthread_once_t g_sa_once = PTHREAD_ONCE_INIT;
static void sa_init(void) {
    module_t *ms = NULL; for (int i = 0; i < g_nmod; i++) if (!strcmp(g_mod[i].name, "sdk")) ms = &g_mod[i];
    g_sa_alloc = ms ? module_sym(ms, "_ZN2nn3mem17StandardAllocator8AllocateEm") : NULL;
    g_sa_alloc_al = ms ? module_sym(ms, "_ZN2nn3mem17StandardAllocator8AllocateEmm") : NULL;
    if (!g_sa_alloc || !g_sa_alloc_al) die("StandardAllocator::Allocate not found in the SDK");
    g_sa_free_size = ms ? module_sym(ms, "_ZNK2nn3mem17StandardAllocator16GetTotalFreeSizeEv") : NULL;
    g_sa_free_big = ms ? module_sym(ms, "_ZNK2nn3mem17StandardAllocator18GetAllocatableSizeEv") : NULL;
    const char *why; g_sa_big_align = sa_align_mode(getenv("DM_ALLOC_BIG_ALIGN"), DM_GAME_ALLOC_BIG_ALIGN, &why);
    LOG("StandardAllocator::Allocate: allocations ≥ 64 KB %s (%s; a memory pool's GPU address on hardware, see sa_align.h)", g_sa_big_align ? "are 64 KB aligned" : "keep the SDK's alignment", why);
}
HLE_FORCE("_ZN2nn3mem17StandardAllocator8AllocateEm", "blocks of 64 KB and more 64 KB aligned for every game (a memory pool's GPU address on hardware, sa_align.h; DM_ALLOC_BIG_ALIGN=0 off), smaller ones passed straight to the SDK", void *, h_mem_SAAllocate, void *self, size_t size) {
    pthread_once(&g_sa_once, sa_init);
    size_t al = sa_align_for(size, g_sa_big_align);
    if (!al) return g_sa_alloc(self, size);
    void *p = g_sa_alloc_al(self, size, al); int res = 1;
    if (!p) { p = g_sa_alloc(self, size); res = p ? 2 : 0; }
    if (sa_note(&g_sa_st, size, res)) {
        double M = 1048576.0;
        LOG("%sStandardAllocator::Allocate: %s %#zx at %p; aligned so far %llu (%.1f MiB, %llu a whole number of 4 KB pages), refused aligned %llu, refused %llu; at most %.1f MiB left unused before them; heap free %.1f MiB, largest block %.1f MiB",
            res == 1 ? "" : "[RED] ", res == 1 ? "64 KB aligned" : res == 2 ? "refused 64 KB aligned, given unaligned:" : "refused:", size, p,
            (unsigned long long)atomic_load(&g_sa_st.n), atomic_load(&g_sa_st.bytes) / M, (unsigned long long)atomic_load(&g_sa_st.pool_shape),
            (unsigned long long)atomic_load(&g_sa_st.fallback), (unsigned long long)atomic_load(&g_sa_st.failed), sa_pad_bound(&g_sa_st) / M,
            g_sa_free_size ? g_sa_free_size(self) / M : -1.0, g_sa_free_big ? g_sa_free_big(self) / M : -1.0);
    }
    return p;
}
