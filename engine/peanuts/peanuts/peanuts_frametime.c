// the time between the game's own presented frames (peanuts_frametime.h). Written on the present thread (pn_ft_note from peanuts_tick), read from
// the UI thread (Bridge.frameTimes over JNI, below). Each entry is one atomic word, stored relaxed; the write counter is stored with release after the entry and
// read with acquire, so a reader sees every entry the counter covers. An entry being overwritten while it is read can tear into an older or newer value: accepted.
#include "peanuts_frametime.h"
#include <pthread.h>   // r93
#include <stdatomic.h>
#include <time.h>

#define FT_MAX_DELTA_NS 1000000000ull   // a gap over 1 s is a pause, not a frame time

static _Atomic uint32_t g_ft[PN_FT_CAP];   // intervals in microseconds, entry i of the sequence at i % PN_FT_CAP
static _Atomic uint64_t g_w;               // how many intervals were ever stored
static uint64_t g_last_ns;                 // the previous presented frame (present thread only)
static int g_have_last;
/* r93: "present thread only" was an assumption, not a guard: two queues
 * presenting at once (or a reset racing a present) raced on g_last_ns /
 * g_have_last and on the load-store of g_w, losing intervals, storing
 * two into one slot, and letting a reader's counter cover an entry that
 * was not stored yet. One mutex around push/read/reset; the atomics stay
 * for the entry/counter publication the header describes. The lock is
 * uncontended on the present path and held for at most a 512-float copy
 * on the read side. */
static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;

void pn_ft_push(uint64_t now_ns) {
    pthread_mutex_lock(&g_mu);   // r93
    if (!g_have_last) { g_last_ns = now_ns; g_have_last = 1; pthread_mutex_unlock(&g_mu); return; }
    uint64_t last = g_last_ns;
    g_last_ns = now_ns;
    if (now_ns <= last || now_ns - last > FT_MAX_DELTA_NS) { pthread_mutex_unlock(&g_mu); return; }   // a clock that went back, or a pause; r32: a 0 interval is no frame time and dragged the graph target to 0
    uint64_t us = (now_ns - last + 500) / 1000;   // rounded to the microsecond
    if (!us) { pthread_mutex_unlock(&g_mu); return; }   // r80: a sub-500ns interval stored 0, the graph target r32 removed
    if (us > UINT32_MAX) us = UINT32_MAX;
    uint64_t w = atomic_load_explicit(&g_w, memory_order_relaxed);
    atomic_store_explicit(&g_ft[w % PN_FT_CAP], (uint32_t)us, memory_order_relaxed);
    atomic_store_explicit(&g_w, w + 1, memory_order_release);
    pthread_mutex_unlock(&g_mu);   // r93
}

void pn_ft_note(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) || ts.tv_sec < 0 || ts.tv_nsec < 0 || ts.tv_nsec >= 1000000000L || (uint64_t)ts.tv_sec > (UINT64_MAX - (uint64_t)ts.tv_nsec) / 1000000000ull) return;   // r32/r80: failed read / wrapped epoch
    pn_ft_push((uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec);
}

int pn_ft_read(float *out_ms, int n) {
    if (!out_ms || n <= 0) return 0;
    pthread_mutex_lock(&g_mu);   // r93: a reset mid-read emptied the ring under the copy
    uint64_t w = atomic_load_explicit(&g_w, memory_order_acquire);
    uint64_t stored = w < PN_FT_CAP ? w : PN_FT_CAP;
    uint64_t m = (uint64_t)n < stored ? (uint64_t)n : stored;
    for (uint64_t i = 0; i < m; i++) {
        uint32_t us = atomic_load_explicit(&g_ft[(w - m + i) % PN_FT_CAP], memory_order_relaxed);
        out_ms[i] = (float)us / 1000.0f;
    }
    pthread_mutex_unlock(&g_mu);   // r93
    return (int)m;
}

void pn_ft_reset(void) {
    pthread_mutex_lock(&g_mu);   // r93
    atomic_store_explicit(&g_w, 0, memory_order_release);
    g_have_last = 0; g_last_ns = 0;
    pthread_mutex_unlock(&g_mu);   // r93
}

// ---- JNI: dev.peanuts.Bridge.frameTimes(float[] out) -> the number of values written (oldest first, milliseconds) ----
// Same guard as peanuts_services.c, whose JNI functions this library also holds.
#if defined(__ANDROID__)
#include <jni.h>
JNIEXPORT jint JNICALL Java_dev_peanuts_Bridge_frameTimes(JNIEnv *env, jclass cls, jfloatArray out) {
    (void)cls;
    if (!env || !out) return 0;   // r93: (*env) was dereferenced unchecked
    jsize n = (*env)->GetArrayLength(env, out);
    if (n > PN_FT_CAP) n = PN_FT_CAP;
    float buf[PN_FT_CAP];
    int m = pn_ft_read(buf, (int)n);
    if (m > 0) (*env)->SetFloatArrayRegion(env, out, 0, m, buf);
    return (jint)m;
}
#endif
