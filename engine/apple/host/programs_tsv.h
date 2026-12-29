// Shared reader for DM_PROGRAMS (programs.tsv), the tab-separated table of a multi-program application's programs:
//   <program index>\t<KEY=VALUE>\t...
// Written by build_ipa_from_nsp.py (Mac dev), dm/mac/launcher.c (Mac app) and dm/ios/Sources/main.m (iOS app).
// Used by hle_fs.c (cross-program MountRom by index) and nvn_mtl.m (sibling NVN shader libraries).
#pragma once
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Extract KEY=VALUE from one programs.tsv row into out[0..n-1]. Returns 1 if present and non-empty and fits, 0 otherwise.
static int dm_programs_row_get(const char *row, const char *key, char *out, size_t n) {
    if (!row || !key || !*key || strchr(key, '=') || strchr(key, '\t') || !out || n < 2) return 0;
    size_t kl = strlen(key);
    const char *found = NULL; size_t found_len = 0;
    for (const char *f = strchr(row, '\t'); f && f[1]; f = strchr(f + 1, '\t')) {
        const char *p = f + 1;
        if (!strncmp(p, key, kl) && p[kl] == '=') {
            /* r31: a key twice in one row took the first value in
             * silence (a torn/mixed row could point a program at the
             * other build's RomFS/shader library). Twice names none. */
            if (found) return 0;
            const char *val = p + kl + 1;
            const char *end = strchr(val, '\t');
            found = val; found_len = end ? (size_t)(end - val) : strlen(val);
        }
    }
    if (!found || !found_len || found_len >= n) return 0;
    memcpy(out, found, found_len);
    out[found_len] = '\0';
    return 1;
}

static int dm_programs_parse_index(const char *line, int *out_idx) {
    if (!line || !out_idx || *line < '0' || *line > '9' || (line[0] == '0' && line[1] >= '0' && line[1] <= '9')) return 0;   // r76: NULL out, 01 as 1
    char *end = NULL;
    errno = 0;
    long v = strtol(line, &end, 10);
    if (errno || !end || *end != '\t' || v < 0 || v > INT_MAX) return 0;
    *out_idx = (int)v;
    return 1;
}

// r27: DM_PROGRAMS is not a protected key, so the player's env.txt can
// point it at any file. getline() made one newline-free file allocate
// without bound before either consumer could reject it, and an embedded
// NUL silently truncated the row the C-string parsers then trusted.
// Rows are bounded and consumed whole: an overlong or NUL-bearing row
// is skipped entire (never its prefix), with one [RED] per call, and
// the following rows still parse. 16 KiB is far beyond a generated row
// (index plus a handful of paths; consumers cap values at 2048).
#define DM_PROGRAMS_LINE_MAX 16384
/* r29: the row was bounded, the file was not: a newline-free device
 * or a table of millions of rows (DM_PROGRAMS is the player's env)
 * was read to its end on every lookup. A generated table holds at
 * most a row a program (index byte: 256) of at most the row cap, so
 * 4 MiB is past any real one; past it the rest is not read at all. */
#define DM_PROGRAMS_TOTAL_MAX (4u << 20)
static int dm_programs_next(FILE *fp, char *line, int *warned, size_t *budget) {
    size_t len = 0;
    int bad = 0, any = 0, c;
    while ((c = fgetc(fp)) != EOF) {
        if (!*budget) {
            if (*warned != 2) {
                *warned = 2;
                fprintf(stderr, "[RED] DM_PROGRAMS: table over %u bytes, the rest was not read\n",
                        DM_PROGRAMS_TOTAL_MAX);
            }
            return -2;
        }
        (*budget)--;
        any = 1;
        if (c == '\n') break;
        if (c == '\0') bad = 1;
        if (len < DM_PROGRAMS_LINE_MAX) line[len++] = (char)c;
        else bad = 1;
    }
    if (!any) {
        if (ferror(fp)) {   // r31: a read error with no byte read read as a clean EOF
            if (*warned != 2) { *warned = 2; fprintf(stderr, "[RED] DM_PROGRAMS: read error, the rest was not read\n"); }
            return -2;
        }
        return 0;
    }
    if (ferror(fp)) bad = 1;   // r30: a read error mid-row trusted its prefix
    line[len] = '\0';
    if (bad) {
        if (!*warned) {
            *warned = 1;
            fprintf(stderr, "[RED] DM_PROGRAMS: a row over %d bytes or with an embedded NUL was skipped whole\n",
                    DM_PROGRAMS_LINE_MAX);
        }
        return -1;
    }
    while (len > 0 && line[len - 1] == '\r') line[--len] = '\0';
    return 1;
}

// Iterate every valid program row in DM_PROGRAMS in file order. Strips trailing CR/LF before passing row to cb.
static void dm_programs_each(void (*cb)(int idx, const char *row, void *ctx), void *ctx) {
    const char *pf = getenv("DM_PROGRAMS");
    if (!pf || !*pf || !cb) return;
    FILE *fp = fopen(pf, "r");
    if (!fp) return;
    char line[DM_PROGRAMS_LINE_MAX + 1];
    int *seen = NULL, *dup = NULL; size_t nseen = 0, capseen = 0, ndup = 0, capdup = 0;
        for (int pass = 0; pass < 2; pass++) {
        int warned = 0, rc; size_t budget = DM_PROGRAMS_TOTAL_MAX;
        if (pass && fseek(fp, 0, SEEK_SET)) break;
        while ((rc = dm_programs_next(fp, line, &warned, &budget)) > 0 || rc == -1) {
            if (rc < 0) continue;
            int idx = -1;
            if (!dm_programs_parse_index(line, &idx)) continue;
            size_t i = 0; while (i < nseen && seen[i] != idx) i++;
            if (!pass) {
                if (i < nseen) {
                    size_t j = 0; while (j < ndup && dup[j] != idx) j++;
                    if (j == ndup) {
                        if (ndup == capdup) { size_t nc = capdup ? capdup * 2 : 16; int *q = realloc(dup, nc * sizeof *q); if (!q) goto out; dup = q; capdup = nc; }
                        dup[ndup++] = idx;
                        fprintf(stderr, "[RED] DM_PROGRAMS: program %d listed twice, no row is trusted\n", idx);
                    }
                    continue;
                }
                if (nseen == capseen) { size_t nc = capseen ? capseen * 2 : 16; int *q = realloc(seen, nc * sizeof *q); if (!q) goto out; seen = q; capseen = nc; }
                seen[nseen++] = idx;
            } else {
                size_t j = 0; while (j < ndup && dup[j] != idx) j++;
                if (j == ndup && i < nseen) { seen[i] = -1; cb(idx, line, ctx); }   // once: a repeat's first row is skipped too
            }
        }
    }
out:
    free(seen); free(dup);
    fclose(fp);
}

// Look up KEY=VALUE on the row for program index idx in DM_PROGRAMS. Returns 1 if found, 0 otherwise.
static int dm_programs_lookup(int idx, const char *key, char *out, size_t n) {
    if (idx < 0 || !key || !*key || !out || n < 2) return 0;
    const char *pf = getenv("DM_PROGRAMS");
    if (!pf || !*pf) return 0;
    FILE *fp = fopen(pf, "r");
    if (!fp) return 0;
    char line[DM_PROGRAMS_LINE_MAX + 1];
    int warned = 0, rc, found = 0;
    size_t budget = DM_PROGRAMS_TOTAL_MAX;
    while ((rc = dm_programs_next(fp, line, &warned, &budget)) > 0 || rc == -1) {
        if (rc < 0) continue;
        int row_idx = -1;
        if (dm_programs_parse_index(line, &row_idx) && row_idx == idx) {
            /* r31: the first row for an index won in silence; a second
             * row for it (torn/mixed table) makes the answer none. The
             * scan runs to the end, still under the total cap. */
            if (found) { if (!warned) { warned = 1; fprintf(stderr, "[RED] DM_PROGRAMS: program %d listed twice, no row is trusted\n", idx); } found = 0; break; }
            found = dm_programs_row_get(line, key, out, n) ? 1 : -1;
        }
    }
    if (found < 0) found = 0;
    fclose(fp);
    return found;
}
