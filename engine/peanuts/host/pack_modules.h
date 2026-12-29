// The modules an Android pack was made with: the "modules" row of <pack>/pack.tsv (scripts/pack_android.py writes it: the names of the modules it rewrote, separated by spaces).
// A game whose registered builds have different module sets (Mario Kart World: 1.8.0 has a subsdk1 that 1.0.0 lacks) lists every module in its profile, and a dump packs those of its own build.
#pragma once
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "bounded_row.h"

// Fills names (at most max pointers into buf, split in place) from <dir>/pack.tsv and returns how many; 0 when there is no pack.tsv, no "modules" row, an empty row, more names than max, or a name
// that is not a plain module name (a '/', or a leading '.'): the caller then takes the profile's list
static inline int pack_modules(const char *dir, char *buf, size_t bufn, const char **names, int max) {
    char path[1024], line[1024];
    if (!dir || !*dir || !buf || !bufn || !names || max <= 0) return 0;
    if (snprintf(path, sizeof path, "%s/pack.tsv", dir) >= (int)sizeof path) return 0;
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    int n = 0, seen_modules = 0;
    /* r29: getline allocated the whole row before the 1023 check,
     * and the scan had no total bound (ArranqueHost caps pack.tsv at
     * 1 MiB; a torn or planted one here was read without limit).
     * Bounded rows, same 1 MiB total: past it, no row is trusted. */
    size_t total = 0;
    for (;;) {
        size_t got = 0;
        int bad = 0;
        int rc = pn_bounded_row(f, line, sizeof line, &got, &bad);
        if (rc <= 0) { if (rc < 0) n = 0; break; }   // r31: a read error is not a clean EOF
        /* r31: got saturates at SIZE_MAX on a torn row, so total += got
         * wrapped back under the cap and the scan ran on unbounded. */
        if (got > (1u << 20) || total > (1u << 20) - got) { n = 0; break; }
        total += got;
        /* r28: an embedded NUL ended strlen early and the row's
         * prefix was trusted (a modules row cut at the NUL loaded a
         * prefix list); a row past 1023 bytes loaded a prefix of
         * the pack's modules. Either is no row at all: the caller
         * takes the profile's list. */
        if (bad) {
            // r31: after a good row, any torn row (a second modules row
            // cut by a NUL need not even start with the prefix) voids it
            if (seen_modules || !strncmp(line, "modules\t", 8)) { n = 0; break; }
            continue;
        }
        if (strncmp(line, "modules\t", 8)) continue;
        /* r31: a second modules row was never even looked at (the scan
         * broke on the first), so a torn/mixed pack.tsv loaded the
         * first build's module list in silence. Two rows name no list:
         * the caller takes the profile's. The scan therefore runs to
         * the end (still under the 1 MiB cap) after a good row. */
        if (seen_modules) { n = 0; break; }
        seen_modules = 1;
        line[strcspn(line, "\r\n")] = 0;
        if (strlen(line + 8) >= bufn) break;
        strcpy(buf, line + 8);
        for (char *t = strtok(buf, " "); t; t = strtok(NULL, " ")) {
            int bad_name = n >= max || strchr(t, '/') || strchr(t, '\\') || t[0] == '.';
            for (const unsigned char *p = (const unsigned char *)t; !bad_name && *p; p++)
                if (*p <= ' ' || *p == 0x7f) bad_name = 1;
            for (int i = 0; !bad_name && i < n; i++) {
                const unsigned char *x = (const unsigned char *)names[i], *y = (const unsigned char *)t;
                while (*x && (*x | 32) == (*y | 32) && ((*x >= 'A' && *x <= 'Z') || (*x >= 'a' && *x <= 'z') || *x == *y)) { x++; y++; }
                if (!*x && !*y) bad_name = 1;
            }
            if (bad_name) { n = 0; break; }
            names[n++] = t;
        }
        if (!n) break;   // an empty or refused row: no list, as before
    }
    fclose(f);
    return n;
}
