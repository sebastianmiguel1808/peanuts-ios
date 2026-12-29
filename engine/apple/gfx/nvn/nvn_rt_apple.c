// Time-constraint (real-time) policy for the threads that carry a frame: nxnative's rt_* from hle_nvn.c, extracted whole (tanda 32, CI #73) because
// Peanuts' split HLE has no equivalent -- Android declared the deadline through ADPF (dm_perf_time_constraint, below). The encode thread joins with
// nvn_rt_join and ticks before each piece of work (nvn_rec.h); the acquire thread declares through dm_perf_time_constraint, which Peanuts calls when
// the present period changes. Adaptations only: the frame count is Peanuts' dm_nvn_frame_count(), now_ns is local, LOG is dm_log.
#include "nvn_rt.h"
#include <stdatomic.h>
#include <pthread.h>
#include <stdio.h>
#include <time.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <dispatch/dispatch.h>
__attribute__((format(printf, 1, 2))) void dm_log(const char *fmt, ...);
#define LOG(fmt, ...) dm_log(fmt, ##__VA_ARGS__)
uint64_t dm_nvn_frame_count(void);   // nvn_present.c
extern int thread_selfcounts(int type, void *buf, size_t nbytes);   // This thread's cumulative {instructions, cycles} (libSystem private interface, present on both Mac and iOS; declared in hle_nvn.c upstream, tanda 33 CI #79)
static uint64_t now_ns(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec; }
static void thr_counts(uint64_t *instr, uint64_t *cyc) { uint64_t c[2] = {0, 0}; if (!instr || !cyc) return; thread_selfcounts(1, c, sizeof c); *instr = c[0]; *cyc = c[1]; }   /* r92 */
static double g_rt_comp_ms;   // The computation the acquire thread declares (ms; 0 = not declared)
/* Atómicos: acquire y encode pueden llamar a la vez la primera vez y
 * el static pelado era una carrera (mismo valor, pero UB y LOG doble). */
static int rt_env_flag(_Atomic int *slot, const char *name) {
    int v = atomic_load_explicit(slot, memory_order_acquire);
    if (v < 0) {
        const char *e = getenv(name);
        int nv = !(e && !strcmp(e, "0"));
        if (atomic_compare_exchange_strong_explicit(slot, &v, nv,
                memory_order_acq_rel, memory_order_acquire)) v = nv;
    }
    return v;
}
static int rt_on(void) { static _Atomic int v = -1; int r = rt_env_flag(&v, "DM_RT"); if (!r) { static _Atomic int said; if (!atomic_exchange(&said, 1)) LOG("[nvn] DM_RT=0: no thread gets a time-constraint policy (QoS only)"); } return r; }
static int rt_frame_on(void) { static _Atomic int v = -1; int r = rt_env_flag(&v, "DM_RT_FRAME"); if (!r && rt_on()) { static _Atomic int said; if (!atomic_exchange(&said, 1)) LOG("[nvn] DM_RT_FRAME=0: only the acquire thread declares a time-constraint policy"); } return r; }
static int rt_comp_fixed_ms(void) {   // −1 = auto
    static _Atomic int v = -2;
    int cur = atomic_load_explicit(&v, memory_order_acquire);
    if (cur == -2) {
        const char *e = getenv("DM_RT_COMP");
        /* r92: atoi de un valor enorme es UB; strtol con tope */
        int nv = -1;
        if (e && *e && strcmp(e, "auto")) { char *end; long v = strtol(e, &end, 10); nv = end != e && !*end && v > 0 && v <= 1000 ? (int)v : -1; }
        if (atomic_compare_exchange_strong_explicit(&v, &cur, nv,
                memory_order_acq_rel, memory_order_acquire)) cur = nv;
    }
    return cur;
}
#define RT_THREADS 8
typedef struct {
    const char *name; mach_port_t port; uint64_t tid; int acq;   // tid: the thread's ID (pthread_threadid_np), which the port is checked against before another thread acts on it; acq: an acquire thread
    nvn_rt r; uint64_t cyc;   // the thread's cycles at its last sample
    _Atomic uint64_t period_ns, comp_us;   // the period and computation declared (0: none), read by the thread policy line
    unsigned ndecl; int retired;   // retired: an acquire thread that stopped acquiring, put back on the standard policy (rt_retire); the slot may go to the next acquire thread
    _Atomic uint64_t seen_ns;   // an acquire thread's last acquire (now_ns), which rt_stall_check reads: wall time, as the frame count stands still while the only acquire thread is away
    _Atomic int ready, pri, base, pol;   // the thread's priority, base priority and policy at its last sample (thread_info)
    _Atomic uint64_t frames, demoted, cpu_ns, cycles;   // since the last thread policy line: frames sampled, of them declared but below real-time priority (the kernel's fail-safe demotes
                                                        // a real-time thread that runs about 1.5 s without blocking), and the thread's CPU time and cycles
} rt_thr;
static rt_thr g_rtt[RT_THREADS]; static _Atomic int g_rtt_n;
static _Atomic uint64_t g_rt_frame_ns;   // the period the acquire thread declares; the frame threads follow it
static pthread_mutex_t g_rt_mu = PTHREAD_MUTEX_INITIALIZER;   // the acquire threads' slots (rt_acquire): several threads may acquire, and one retires another's
static void rt_init(rt_thr *t, const char *name, int acq, uint64_t tid) {   // on the thread itself
    t->name = name; t->acq = acq; t->tid = tid; t->port = pthread_mach_thread_np(pthread_self());
    memset(&t->r, 0, sizeof t->r); t->cyc = 0; t->ndecl = 0; t->retired = 0; atomic_store(&t->period_ns, 0); atomic_store(&t->comp_us, 0);
    atomic_store(&t->seen_ns, 0);
    atomic_store(&t->frames, 0); atomic_store(&t->demoted, 0); atomic_store(&t->cpu_ns, 0); atomic_store(&t->cycles, 0); atomic_store(&t->ready, 1);
}
static uint64_t rt_self_tid(void) { uint64_t id = 0; pthread_threadid_np(NULL, &id); return id; }
static rt_thr *rt_register(const char *name, int acq) {   // on the thread itself
    int i = atomic_fetch_add(&g_rtt_n, 1); if (i >= RT_THREADS) { atomic_fetch_sub(&g_rtt_n, 1); return NULL; }
    rt_thr *t = &g_rtt[i]; rt_init(t, name, acq, rt_self_tid()); return t;
}
static int rt_allowed(const rt_thr *t) { return rt_on() && (t->acq || rt_frame_on()); }
static mach_timebase_info_data_t g_tb;
static void tb_init(void) { mach_timebase_info(&g_tb); }
static void rt_declare(rt_thr *t, uint64_t period_ns, double comp_ms) {
    /* tb estática sin sincronizar: frame y acquire a la vez la
     * primera vez = carrera de escritura. pthread_once. */
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, tb_init);
    mach_timebase_info_data_t tb = g_tb;
    if (!t || !tb.numer || !period_ns || !(comp_ms > 0) || !isfinite(comp_ms)) return;   /* r92: división por tb.numer / comp inf */   /* comp NaN: cast UB; periodo 0: comp>periodo */
    /* period_ns * denom desbordaba y el cast a uint32 truncaba la
     * política a un periodo absurdo: capar a 1 s (ningún frame). */
    if (period_ns > 1000000000ull) period_ns = 1000000000ull;
    double cap = period_ns * 0.9 / 1e6; if (comp_ms > cap) comp_ms = cap; if (comp_ms < 1) comp_ms = 1;
    uint64_t comp_ns = (uint64_t)(comp_ms * 1e6);
    thread_time_constraint_policy_data_t p = {
        .period = (uint32_t)(period_ns * tb.denom / tb.numer), .computation = (uint32_t)(comp_ns * tb.denom / tb.numer),
        .constraint = (uint32_t)(period_ns * tb.denom / tb.numer), .preemptible = 1};
    kern_return_t kr = thread_policy_set(t->port, THREAD_TIME_CONSTRAINT_POLICY, (thread_policy_t)&p, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
    if (kr == KERN_SUCCESS) { t->r.comp_ms = comp_ms; atomic_store(&t->period_ns, period_ns); atomic_store(&t->comp_us, comp_ns / 1000); if (t->acq) g_rt_comp_ms = comp_ms; }
    if (++t->ndecl <= 20 || kr != KERN_SUCCESS)
        LOG("[nvn] %s time-constraint policy (period %.3f ms, computation %.3f ms) %s%s", t->name, period_ns / 1e6, comp_ms, kr == KERN_SUCCESS ? "set" : "failed to set", t->ndecl == 20 ? "; further declarations of this thread only in the thread policy line" : "");
}
// On the thread itself, before each piece of its work: one sample a presented frame (its CPU and cycles, its priority), and the declaration when the period or the need moved
static void rt_tick(rt_thr *t, uint64_t period_ns) { if (!t) return;   /* r92 */
    uint64_t f = dm_nvn_frame_count(), declared = atomic_load_explicit(&t->period_ns, memory_order_relaxed);
    int period_moved = period_ns && period_ns != declared && (t->acq || t->r.comp_ms > 0);
    if (f == t->r.frame && !period_moved) return;
    if (f != t->r.frame) {
        uint64_t cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), ins, cyc; thr_counts(&ins, &cyc);
        if (t->r.frame && f > t->r.frame) {
            thread_extended_info_data_t xi; mach_msg_type_number_t xc = THREAD_EXTENDED_INFO_COUNT;
            if (thread_info(t->port, THREAD_EXTENDED_INFO, (thread_info_t)&xi, &xc) == KERN_SUCCESS) {
                atomic_store(&t->pri, xi.pth_curpri); atomic_store(&t->base, xi.pth_priority); atomic_store(&t->pol, xi.pth_policy);
                if (declared && xi.pth_curpri < 97) atomic_fetch_add(&t->demoted, 1);   // 97: BASEPRI_RTQUEUES, where a time-constraint thread runs
            }
            atomic_fetch_add(&t->frames, 1); atomic_fetch_add(&t->cpu_ns, cpu - t->r.cpu); atomic_fetch_add(&t->cycles, cyc - t->cyc);
        }
        t->cyc = cyc;
        double c = nvn_rt_sample(&t->r, f, cpu, (double)(period_ns ? period_ns : declared) / 1e6);
        if (c > 0 && period_ns && rt_allowed(t) && !(t->acq && rt_comp_fixed_ms() > 0) && (declared || !t->acq)) { rt_declare(t, period_ns, c); return; }
    }
    if (period_moved && rt_allowed(t)) {   // a new period: the acquire thread declares at once (DM_RT_COMP, what it declared so far, or 2 ms the first time), a frame thread with what it measured
        int fx = t->acq ? rt_comp_fixed_ms() : -1;
        rt_declare(t, period_ns, fx > 0 ? fx : t->r.comp_ms > 0 ? t->r.comp_ms : 2);
    }
}
// Back from a time-constraint policy, set from another thread. That policy took the thread's QoS away, which the standard policy does not restore and the thread cannot set again
// itself (EPERM), so it would run at priority 31 beside guest threads at user-interactive (47). Importance 15 gives it 46; its next time-constraint declaration replaces it
static void rt_standard(thread_act_t port) {
    thread_standard_policy_data_t st = {0}; thread_policy_set(port, THREAD_STANDARD_POLICY, (thread_policy_t)&st, THREAD_STANDARD_POLICY_COUNT);
    thread_precedence_policy_data_t pr = {15}; thread_policy_set(port, THREAD_PRECEDENCE_POLICY, (thread_policy_t)&pr, THREAD_PRECEDENCE_POLICY_COUNT);
}
// Under g_rt_mu, on the acquire thread `self`: another acquire thread that has not acquired for a whole window of frames goes back to the standard policy. It no longer carries
// the frame, and a time-constraint policy left on it would keep the deadline and the computation it declared for whatever it runs now. Its port is used only while it still
// names that thread (a thread that ended leaves its port name free for reuse). The slot is reused for the next new acquire thread, or by its own thread when it acquires again
static void rt_retire(const rt_thr *self) {
    uint64_t f = dm_nvn_frame_count(); int nt = atomic_load(&g_rtt_n); if (nt > RT_THREADS) nt = RT_THREADS;
    for (int i = 0; i < nt; i++) { rt_thr *o = &g_rtt[i];
        if (o == self || !atomic_load(&o->ready) || !o->acq || o->retired || f < o->r.frame + RT_WIN) continue;
        thread_identifier_info_data_t ii; mach_msg_type_number_t ic = THREAD_IDENTIFIER_INFO_COUNT; int same = thread_info(o->port, THREAD_IDENTIFIER_INFO, (thread_info_t)&ii, &ic) == KERN_SUCCESS && ii.thread_id == o->tid;
        if (same && atomic_load(&o->period_ns)) rt_standard(o->port);
        LOG("[nvn] acquire thread %llu stopped acquiring %llu frames ago%s", (unsigned long long)o->tid, (unsigned long long)(f - o->r.frame), same ? (atomic_load(&o->period_ns) ? ": back to the standard policy" : "") : " and has ended");
        o->retired = 1; atomic_store(&o->period_ns, 0); atomic_store(&o->comp_us, 0);
    }
}
// An acquire thread that stops acquiring for RT_STALL_NS of wall time (and 8 of its periods) goes back to the standard policy, whether or not another thread acquires.
// rt_retire counts presented frames and runs on another acquire thread, so it never acts for the only acquire thread: when the game's main thread leaves the frame loop
// for one long piece of CPU work (Mario Kart World at the end of a race, GitHub issue #1859), no frame is presented and the policy stayed. The kernel's fail-safe demotes a
// time-constraint thread that computes about 0.9 s without blocking to priority 0 until it blocks, which puts the rest of the work on the efficiency cores. Measured on an M2 Max
// with a fixed burst: 13-18% of it on performance cores and 2.1-2.7 times its wall time on an idle Mac, and 32.7 s against 3.5 s beside 12 busy user-interactive threads; back
// on the standard policy, also when that comes after the demotion, 100% and its own time. A timer on a host queue looks every 100 ms, as the thread itself runs guest code.
// Its next acquire declares at once what it had (rt_acquire). The caller holds no lock
#define RT_STALL_NS 250000000ull
static uint64_t rt_stall_wait(uint64_t pn) { if (pn > 1000000000ull) pn = 1000000000ull; return pn * 8 > RT_STALL_NS ? pn * 8 : RT_STALL_NS; }   /* r92: pn*8 envolvía y retiraba al instante */
static int rt_any_stalled(uint64_t now) {   // lock-free fast path so the utility timer does not take g_rt_mu against the RT acquire thread during normal frames
    int nt = atomic_load(&g_rtt_n); if (nt > RT_THREADS) nt = RT_THREADS;
    for (int i = 0; i < nt; i++) { rt_thr *o = &g_rtt[i];
        if (!atomic_load(&o->ready)) continue;
        uint64_t pn = atomic_load(&o->period_ns), seen = atomic_load(&o->seen_ns);
        if (pn && seen && now >= seen + rt_stall_wait(pn)) return 1;
    }
    return 0;
}
static void rt_stall_check(uint64_t now) {
    if (!rt_any_stalled(now)) return;
    pthread_mutex_lock(&g_rt_mu);
    int nt = atomic_load(&g_rtt_n); if (nt > RT_THREADS) nt = RT_THREADS;
    for (int i = 0; i < nt; i++) { rt_thr *o = &g_rtt[i];
        if (!atomic_load(&o->ready) || !o->acq || o->retired) continue;
        uint64_t pn = atomic_load(&o->period_ns), seen = atomic_load(&o->seen_ns);
        if (!pn || !seen || now < seen + rt_stall_wait(pn)) continue;
        thread_identifier_info_data_t ii; mach_msg_type_number_t ic = THREAD_IDENTIFIER_INFO_COUNT; int same = thread_info(o->port, THREAD_IDENTIFIER_INFO, (thread_info_t)&ii, &ic) == KERN_SUCCESS && ii.thread_id == o->tid;
        if (same) rt_standard(o->port);
        static int nl; if (nl++ < 8) LOG("[nvn] acquire thread %llu has not acquired for %.0f ms%s", (unsigned long long)o->tid, (now - seen) / 1e6, same ? ": back to the standard policy until it acquires again" : " and has ended");
        o->retired = 1; atomic_store(&o->period_ns, 0); atomic_store(&o->comp_us, 0);
    }
    pthread_mutex_unlock(&g_rt_mu);
}
#ifndef RT_STALL_NO_TIMER   // t_rt_comp and t_rt_stall drive rt_stall_check themselves: a late timer on a loaded machine would change the policy counts they check
static void rt_stall_tick(void *unused) { (void)unused; rt_stall_check(now_ns()); }
static dispatch_source_t g_rt_stall_timer;   // held for good: this file is also built under ARC by tests that include it, where a local would end the timer
static void rt_stall_init(void *unused) {
    (void)unused; g_rt_stall_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(g_rt_stall_timer, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), 100 * NSEC_PER_MSEC, 20 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler_f(g_rt_stall_timer, rt_stall_tick); dispatch_resume(g_rt_stall_timer);
}
#endif
// The acquire threads, every acquire. Each thread that acquires has its own slot: a thread's CPU clock and its policy are its own, so a game that acquires from a new thread
// (or from two in turn) gets each thread's computation measured on that thread and declared on it, not one thread's clock subtracted from another's and the policy left on the
// first (PR #2137). Sampling once per presented frame (rt_tick) covers a frame acquired in several calls with its whole work
static void rt_acquire(uint64_t period_ns) {
    static _Thread_local rt_thr *t; static _Thread_local uint64_t tid; static int full;
    if (!tid) tid = rt_self_tid();
    atomic_store_explicit(&g_rt_frame_ns, period_ns, memory_order_relaxed);
    pthread_mutex_lock(&g_rt_mu);
    if (t && t->tid != tid) t = NULL;   // its slot went to another acquire thread after it stopped acquiring
    if (!t) {   // this thread's first acquire, or its first since its slot was reused: a retired slot, else a new one
        int nt = atomic_load(&g_rtt_n); if (nt > RT_THREADS) nt = RT_THREADS;
        for (int i = 0; i < nt && !t; i++) if (atomic_load(&g_rtt[i].ready) && g_rtt[i].acq && g_rtt[i].retired) { t = &g_rtt[i]; rt_init(t, "acquire thread", 1, tid); }
        if (!t && !(t = rt_register("acquire thread", 1)) && !full) { full = 1; LOG("[nvn] [RED] no time-constraint slot is left for another acquire thread (%d slots)", RT_THREADS); }
    } else if (t->retired) { t->r.frame = 0; t->retired = 0; }   // acquiring again: the computation it had, declared at once, and a new baseline, so the time away is no sample. The window stays: a thread away once in every 120 frames would never finish one
    if (t) { atomic_store(&t->seen_ns, now_ns()); rt_tick(t, period_ns); rt_retire(t); }
    pthread_mutex_unlock(&g_rt_mu);
#ifndef RT_STALL_NO_TIMER
    if (rt_on()) { static dispatch_once_t once; dispatch_once_f(&once, NULL, rt_stall_init); }
#endif
}
void *nvn_rt_join(const char *name) { return rt_register(name ? name : "frame thread", 0); }   /* r92: %s de NULL en el log de declare */
void nvn_rt_tick(void *h) { if (h) rt_tick(h, atomic_load_explicit(&g_rt_frame_ns, memory_order_relaxed)); }
// Peanuts' acquire-side deadline declaration (Android: ADPF session, vka_perf.c): on iOS it is the time-constraint policy above.
void dm_perf_time_constraint(uint64_t period_ns) { if (period_ns) rt_acquire(period_ns); }
