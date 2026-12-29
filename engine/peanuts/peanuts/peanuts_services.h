// Peanuts Native: the parts of peanuts_services.c that only compute, so a PC test can run them (rt/test/svc_test.cpp): the add-on content spec, the frame
// totals' arithmetic over the replay's ring of GPU times, and when a pushed battery reading is still believed.
#pragma once
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- add-on content ----
// The spec the host's own mount makes for an index (engine/host/hle_fs.c aoc_dir): "<dir>/<i>.nup:aoc/<i>" or "nsp:<dir>/<i>.nsp|aoc/<i>", and for a link whose target
// is fd:<n>/<name> (the launcher's descriptor of a file used where it is) the target in place of the path. 0: the index is neither (a folder, an image, nothing)
static inline int pn_fd_spec_ok(const char *t) {
    if (strncmp(t,"fd:",3)||t[3]<'0'||t[3]>'9'||(t[3]=='0'&&t[4]>='0'&&t[4]<='9')) return 0;
    const char *p=t+3; long v=0;
    while (*p>='0'&&*p<='9') if ((v=v*10+(*p++-'0'))>1048576) return 0;
    if (*p++!='/'||!*p) return 0;
    for (;*p;p++) if ((uint8_t)*p<0x20||*p==0x7f||*p==':'||*p=='|') return 0;
    return 1;
}
static inline int pn_aoc_spec(char *spec, size_t n, const char *base, int index) {
    char p[1024], t[512]; struct stat st; ssize_t len;
    /* r31: a negative index named "<base>/-1.nup" and a NULL base/spec
     * crashed; a snprintf error (negative) compared as fitting and
     * stat'd a truncated path. An index is a count from 0. */
    if (!spec || !n || !base || !*base || index < 0) return 0;
    int w = snprintf(p, sizeof p, "%s/%d.nup", base, index);
    if (w >= 0 && w < (int)sizeof p) {
        if (!stat(p, &st) && S_ISREG(st.st_mode)) { w = snprintf(spec, n, "%s:aoc/%d", p, index); return w >= 0 && (size_t)w < n; }
        if ((len = readlink(p, t, sizeof t - 1)) > 3 && len < (ssize_t)sizeof t - 1 && (t[len] = 0, pn_fd_spec_ok(t))) { w = snprintf(spec, n, "%s:aoc/%d", t, index); return w >= 0 && (size_t)w < n; }
    }
    w = snprintf(p, sizeof p, "%s/%d.nsp", base, index);
    if (w >= 0 && w < (int)sizeof p) {
        if (!stat(p, &st) && S_ISREG(st.st_mode)) { w = snprintf(spec, n, "nsp:%s|aoc/%d", p, index); return w >= 0 && (size_t)w < n; }
        if ((len = readlink(p, t, sizeof t - 1)) > 3 && len < (ssize_t)sizeof t - 1 && (t[len] = 0, pn_fd_spec_ok(t))) { w = snprintf(spec, n, "nsp:%s|aoc/%d", t, index); return w >= 0 && (size_t)w < n; }
    }
    return 0;
}

// ---- frame totals ----
// The replay keeps each frame's GPU time in a ring of PN_PERF_RING frames, in about PN_PERF_LAG frames after the frame; gpu_ms(f) is frame f's time in ms, or
// negative while it is not in (or no longer). A step at frame number `frame` adds the frames from the last step's end up to frame - PN_PERF_LAG whose time is in;
// frames the ring has already dropped (a step came late) are passed over, never counted with another frame's time
enum { PN_PERF_RING = 64, PN_PERF_LAG = 9 };
typedef struct { uint64_t next, frames; int64_t sum_ns; } pn_perf_acc;
static inline void pn_perf_step(pn_perf_acc *a, uint64_t frame, double (*gpu_ms)(uint64_t f)) {
    if (!a || !gpu_ms) return;
    if (frame < a->next) a->next = 0;                                              // (the counter never goes back; a guard, not a case)
    if (frame >= PN_PERF_LAG) { uint64_t end = frame - PN_PERF_LAG + 1;             // frames [next, end) are due
        if (end > PN_PERF_RING - PN_PERF_LAG && a->next < end - (PN_PERF_RING - PN_PERF_LAG)) a->next = end - (PN_PERF_RING - PN_PERF_LAG);   // older ones left the ring
        for (; a->next < end; a->next++) {
            double g = gpu_ms(a->next);
            /* r31: an Inf/huge GPU time cast to int64 (UB) and the sum
             * wrapped; a frame time past a minute is no frame. */
            if (isfinite(g) && g >= 0 && g <= 60000.0) {
                int64_t add = (int64_t)(g * 1e6);
                a->sum_ns = add > INT64_MAX - a->sum_ns ? INT64_MAX : a->sum_ns + add;
                a->frames++;
            }
        } }
}

// ---- battery ----
// A reading the app pushed is believed for PN_BATTERY_FRESH_NS; older (the app's loop stopped), the kernel's files are asked instead. pushed_pct: -2 never
// pushed, -1 the device has no battery, else 0..100
#define PN_BATTERY_FRESH_NS 60000000000ull
static inline int pn_battery_pushed_fresh(int pushed_pct, uint64_t pushed_ns, uint64_t now_ns) {
    /* r31: any other pushed value (101, -3: a torn push) was believed
     * as a percent; only -1 (no battery) and 0..100 are readings. */
    return (pushed_pct == -1 || (pushed_pct >= 0 && pushed_pct <= 100)) && now_ns >= pushed_ns && now_ns - pushed_ns < PN_BATTERY_FRESH_NS;
}
// The kernel's two lines as an answer: 1 with *percent 0..100 and *charging ("Charging" or "Full", as the emulator's Android side counts it); 0 when the level is no number
static inline int pn_battery_parse(const char *capacity, const char *status, int *percent, int *charging) {
    /* r31: sscanf took "50junk" and "+50" as 50, and NULL outputs
     * crashed. The kernel writes plain digits, maybe a newline. */
    if (!capacity || !percent || !charging) return 0;
    long v = 0; int digits = 0;
    for (const char *p = capacity; *p >= '0' && *p <= '9'; p++) { v = v * 10 + (*p - '0'); digits++; if (v > 100) return 0; }
    const char *rest = capacity + digits;
    if (!digits || (digits > 1 && capacity[0] == '0') || (*rest && strcmp(rest, "\n") && strcmp(rest, "\r\n"))) return 0;
    *percent = (int)v;
    if (status) { size_t sl = strlen(status); while (sl && (status[sl - 1] == '\n' || status[sl - 1] == '\r')) sl--; *charging = (sl == 8 && !strncmp(status, "Charging", 8)) || (sl == 4 && !strncmp(status, "Full", 4)); }
    else *charging = 0;
    return 1;
}

#ifdef __cplusplus
}
#endif
