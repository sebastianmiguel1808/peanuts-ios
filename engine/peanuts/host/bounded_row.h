// One bounded row from a pack table (fixups/gates/nro.tsv, pack.tsv,
// programs.tsv): the row is consumed whole and stored truncated, so a
// newline-free or torn file never allocates its whole length first
// (getline did, and the >255/>1023 checks of r27/r28 ran only after
// that allocation -- a one-line gigabyte table was an OOM under
// LiveContainer before it could be refused). Pure C, no host state.
#pragma once
#include <stddef.h>
#include <stdio.h>
#include <string.h>

// Reads one row (up to and including its '\n', or to EOF) into buf,
// NUL-terminated, storing at most cap-1 bytes. Returns 1 for a row,
// 0 at EOF with nothing read, -1 on a read error with nothing read
// (r31: that returned 0 too, so a torn table read as a clean EOF and
// its rows so far were trusted whole; *bad is set as well). *len
// (when given) is the row's real
// length in bytes, newline included, saturating at SIZE_MAX; *bad
// (when given) is set when the row did not fit or held an embedded
// NUL -- either way the stored prefix must not be trusted as the row.
static inline int pn_bounded_row(FILE *fp, char *buf, size_t cap,
                                 size_t *len, int *bad) {
    size_t real = 0, stored = 0;
    int any = 0, b = 0, c;
    if (len) *len = 0;
    if (bad) *bad = 0;
    if (!fp || !buf || !cap) { if (buf && cap) buf[0] = '\0'; if (bad) *bad = 1; return -1; }   // r75: read as a clean EOF
    while ((c = fgetc(fp)) != EOF) {
        any = 1;
        if (real < (size_t)-1) real++;
        if (c == '\0') b = 1;
        if (stored + 1 < cap) buf[stored++] = (char)c;
        else b = 1;
        if (c == '\n') break;
    }
    if (!any) { if (ferror(fp)) { buf[0] = '\0'; if (bad) *bad = 1; return -1; } return 0; }
    if (ferror(fp)) b = 1;   // r30: a read error mid-row returned its prefix as a whole row
    buf[stored] = '\0';
    if (len) *len = real;
    if (bad) *bad = b;
    return 1;
}
