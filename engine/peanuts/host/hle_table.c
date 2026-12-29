// libc passthrough table: C library functions consistent with AAPCS64 and with no struct layout dependency, connected directly to the host libc (Apple libc, Bionic). Goes into the swhle section.
#include "dm.h"
#include <math.h>
#include <ctype.h>
#include <time.h>
typedef struct { const char *name; void *fn; } hle_ent;
#define L(n) PLAT_TABLE(swhle) static const hle_ent hle_lib_##n = { #n, (void *)n };
#define LW(n) PLAT_TABLE(swhle) static const hle_ent hle_lib_##n = { #n, (void *)hle_##n };
/* r100: the errno-setting entries went straight to the host libc, so
 * strtol("99999999999999999999") returned LONG_MAX with the HOST errno
 * ERANGE while the guest read its own __errno_location, still whatever
 * it held before (usually 0): the standard overflow check never fired.
 * Same for strtod and the domain/range math and time entries. These
 * wrappers clear the host errno, call through, and copy a set host
 * errno into the guest's (Linux numbering: EINVAL/EDOM/ERANGE already
 * agree on Darwin and Android; EOVERFLOW does not). A success that
 * leaves the host errno at 0 leaves the guest's untouched, as C says. */
static void guest_errno_sync(void) {
    int e = errno;
    if (!e) return;
    static int *(*loc)(void);
    if (!loc) loc = (int *(*)(void))guest_sym("__errno_location");
    if (loc) *loc() = e == EOVERFLOW ? 75 : e;
}
#define W1(ret, n, t1) static ret hle_##n(t1 a) { errno = 0; ret r = n(a); guest_errno_sync(); return r; }
#define W2(ret, n, t1, t2) static ret hle_##n(t1 a, t2 b) { errno = 0; ret r = n(a, b); guest_errno_sync(); return r; }
#define W3(ret, n, t1, t2, t3) static ret hle_##n(t1 a, t2 b, t3 c) { errno = 0; ret r = n(a, b, c); guest_errno_sync(); return r; }
W3(long, strtol, const char *, char **, int)
W3(unsigned long, strtoul, const char *, char **, int)
W3(long long, strtoll, const char *, char **, int)
W3(unsigned long long, strtoull, const char *, char **, int)
W2(double, strtod, const char *, char **)
W2(float, strtof, const char *, char **)
W1(float, sqrtf, float) W1(float, expf, float) W1(float, acosf, float) W1(float, asinf, float)
W2(float, fmodf, float, float)
W1(double, log10, double) W1(float, logf, float) W1(float, log10f, float) W1(double, log, double)
W1(float, exp2f, float) W1(double, exp2, double) W1(float, log2f, float) W1(double, log2, double)
W2(float, powf, float, float) W2(double, pow, double, double)
W2(float, ldexpf, float, int) W2(double, ldexp, double, int)
W1(time_t, mktime, struct tm *) W1(time_t, timegm, struct tm *)
W2(struct tm *, gmtime_r, const time_t *, struct tm *)
W2(struct tm *, localtime_r, const time_t *, struct tm *)
L(memcpy) L(memset) L(memmove) L(memcmp) L(memchr) L(strlen) L(strnlen) L(strcmp) L(strncmp)
L(strcpy) L(strncpy) L(strcat) L(strncat) L(strchr) L(strrchr) L(strstr) L(strspn) L(strcspn)
L(strpbrk) L(strcasecmp) L(strncasecmp) L(atoi) L(atof) LW(strtol) LW(strtoul) LW(strtoll) LW(strtoull)
LW(strtod) LW(strtof) LW(sqrtf) L(cbrtf) LW(expf) LW(acosf) L(cosf) L(sinf) L(atan2f) LW(fmodf) L(cos)
L(sin) LW(powf) L(atanf) L(tanf) LW(asinf) LW(log10) LW(pow) LW(logf) LW(ldexpf) LW(log10f) LW(log)
LW(ldexp) L(frexp) L(atan2) L(modff) LW(exp2f) LW(exp2) LW(log2f) LW(log2) L(lroundf)
LW(mktime) LW(timegm) LW(gmtime_r) LW(localtime_r) L(strftime)
