// Open-addressing hash table from fixed-length byte keys -> pointers (linear probing + backward shift on deletion, no tombstones).
// The replay hot path uses it instead of NSDictionary: keys are not boxed, no allocation, a lookup does only one hash + memcmp.
// No locking: callers protect it with their own locks. Ownership of values belongs to the caller (put / del return the replaced / deleted old value). Unit test tests/t_hmap.c.
#pragma once
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint8_t *keys; void **vals; uint32_t klen, cap, n; } nvn_hmap;   // vals[i] == NULL means an empty slot

static inline uint64_t nvn_hm_hash(const void *k, uint32_t len) {
    if (!k) len = 0;   // r31: a NULL key with a length read through it
    const uint8_t *p = k; uint64_t h = 0x9e3779b97f4a7c15ull ^ len;
    for (; len >= 8; p += 8, len -= 8) { uint64_t w; memcpy(&w, p, 8); h = (h ^ w) * 0xff51afd7ed558ccdull; h ^= h >> 32; }
    if (len) { uint64_t w = 0; memcpy(&w, p, len); h = (h ^ w) * 0xff51afd7ed558ccdull; }
    h ^= h >> 33; h *= 0xc4ceb9fe1a85ec53ull; h ^= h >> 33;
    return h;
}
static inline void nvn_hm_init(nvn_hmap *m, uint32_t klen) { if (!m) return; memset(m, 0, sizeof *m); m->klen = klen ? klen : 8; }   /* klen 0: todas las claves iguales, memcmp con NULL */
/* r31: cap is a power of two by construction (64, doubled); a cap
 * that is not, or arrays that are NULL under a live cap, made the
 * mask probe a subset of the slots (misses for present keys) or read
 * through NULL. Such a table answers as empty / refuses, never probes. */
static inline int nvn_hm_sound(const nvn_hmap *m) {
    return m && m->klen && (!m->cap || (m->keys && m->vals && !(m->cap & (m->cap - 1))));
}
static inline void *nvn_hm_get(const nvn_hmap *m, const void *k) {
    if (!k || !nvn_hm_sound(m) || !m->cap) return NULL;   // r79
    if (m->klen == 8) {   // 8-byte keys (serials, pointers): one word compared per probe instead of a memcmp call with a run-time length (same probes, same answer; MacNativeGames 7431eb7)
        uint64_t kk; memcpy(&kk, k, 8);
        for (uint32_t sondas = 0, i = (uint32_t)nvn_hm_hash(k, 8) & (m->cap - 1); sondas < m->cap; sondas++, i = (i + 1) & (m->cap - 1)) {   /* tabla llena/corrupta: sin tope giraba */
            if (!m->vals[i]) return NULL;
            uint64_t ki; memcpy(&ki, m->keys + (size_t)i * 8, 8);
            if (ki == kk) return m->vals[i];
        }
        return NULL;
    }
    if (m->klen == 16) {
        uint64_t kk[2]; memcpy(kk, k, 16);
        for (uint32_t sondas = 0, i = (uint32_t)nvn_hm_hash(k, 16) & (m->cap - 1); sondas < m->cap; sondas++, i = (i + 1) & (m->cap - 1)) {   /* tabla llena/corrupta: sin tope giraba */
            if (!m->vals[i]) return NULL;
            uint64_t p[2]; memcpy(p, m->keys + (size_t)i * 16, 16);
            if (p[0] == kk[0] && p[1] == kk[1]) return m->vals[i];
        }
        return NULL;
    }
    if (m->klen == 24) {
        uint64_t kk[3]; memcpy(kk, k, 24);   // NOLINT(clang-analyzer-unix.cstring.UninitializedRead): m->klen == 24 guarantees a 24-byte key
        for (uint32_t sondas = 0, i = (uint32_t)nvn_hm_hash(k, 24) & (m->cap - 1); sondas < m->cap; sondas++, i = (i + 1) & (m->cap - 1)) {   /* tabla llena/corrupta: sin tope giraba */
            if (!m->vals[i]) return NULL;
            uint64_t p[3]; memcpy(p, m->keys + (size_t)i * 24, 24);
            if (p[0] == kk[0] && p[1] == kk[1] && p[2] == kk[2]) return m->vals[i];
        }
        return NULL;
    }
    for (uint32_t sondas = 0, i = (uint32_t)nvn_hm_hash(k, m->klen) & (m->cap - 1); sondas < m->cap; sondas++, i = (i + 1) & (m->cap - 1)) {
        if (!m->vals[i]) return NULL;
        if (!memcmp(m->keys + (size_t)i * m->klen, k, m->klen)) return m->vals[i];
    }
    return NULL;
}
static inline void *nvn_hm_put(nvn_hmap *m, const void *k, void *v);
static inline void *nvn_hm_del(nvn_hmap *m, const void *k);
static inline void nvn_hm_grow(nvn_hmap *m) {
    nvn_hmap o = *m;
    if (o.cap >= (1u << 30)) abort();   /* cap·2 envolvía y la tabla quedaba corrupta */
    m->cap = o.cap ? o.cap * 2 : 64; m->n = 0;
    if ((size_t)m->klen > (size_t)-1 / m->cap) abort();   // r31: cap * klen wrapped to a small allocation
    m->keys = malloc((size_t)m->cap * m->klen); m->vals = calloc(m->cap, sizeof *m->vals);
    if (!m->keys || !m->vals) abort();
    for (uint32_t i = 0; i < o.cap; i++) if (o.vals[i]) nvn_hm_put(m, o.keys + (size_t)i * o.klen, o.vals[i]);
    free(o.keys); free(o.vals);
}
// v must not be NULL; returns the old value for the same key (NULL if none)
static inline void *nvn_hm_put(nvn_hmap *m, const void *k, void *v) {
    if (!k || !nvn_hm_sound(m)) return NULL;
    if (!v) return nvn_hm_del(m, k);   /* NULL es el hueco vacío: guardarlo rompía el invariante */
    if (((uint64_t)m->n + 1) * 4 > (uint64_t)m->cap * 3) nvn_hm_grow(m);   // Load factor <= 3/4
    for (int intento = 0; intento < 2; intento++) {
        uint32_t sondas = 0;
        for (uint32_t i = (uint32_t)nvn_hm_hash(k, m->klen) & (m->cap - 1); sondas < m->cap; sondas++, i = (i + 1) & (m->cap - 1)) {
            uint8_t *ki = m->keys + (size_t)i * m->klen;
            if (!m->vals[i]) { memcpy(ki, k, m->klen); m->vals[i] = v; m->n++; return NULL; }
            if (!memcmp(ki, k, m->klen)) { void *old = m->vals[i]; m->vals[i] = v; if (!m->n) m->n = 1; return old; }
        }
        /* Tabla llena con n desincronizado: get/del ya tenían tope de
         * sondas; put giraba para siempre. Crecer y reintentar una vez. */
        if (!intento) nvn_hm_grow(m);
    }
    abort();   /* ni creciendo hay hueco: invariante roto, como el OOM de grow */
}
// After deletion, shift back later entries on the same probe chain to fill the hole, so that a lookup can stop at the first empty slot
static inline void *nvn_hm_del(nvn_hmap *m, const void *k) {
    if (!k || !nvn_hm_sound(m) || !m->cap) return NULL;   // r79
    uint32_t mask = m->cap - 1, i = (uint32_t)nvn_hm_hash(k, m->klen) & mask;
    uint32_t sondas = 0;
    for (;; i = (i + 1) & mask) {
        if (!m->vals[i] || sondas++ >= m->cap) return NULL;   /* idem */
        if (!memcmp(m->keys + (size_t)i * m->klen, k, m->klen)) break;
    }
    void *old = m->vals[i];
    for (uint32_t j = i;;) {
        m->vals[i] = NULL;
        uint32_t pasos = 0;
        for (;;) {
            j = (j + 1) & mask;
            if (!m->vals[j]) { if (m->n) m->n--; return old; }
            if (++pasos >= m->cap) { if (m->n) m->n--; return old; }   /* tabla llena/corrupta sin hueco: el shift giraba; el hueco queda en i */
            uint32_t h = (uint32_t)nvn_hm_hash(m->keys + (size_t)j * m->klen, m->klen) & mask;
            if (i <= j ? (i < h && h <= j) : (i < h || h <= j)) continue;   // Ideal position is within (i, j]: cannot move forward
            break;
        }
        memcpy(m->keys + (size_t)i * m->klen, m->keys + (size_t)j * m->klen, m->klen); m->vals[i] = m->vals[j];
        i = j;
    }
}
// Clear; when rel is non-null, call it once for each value (releasing ownership)
static inline void nvn_hm_clear(nvn_hmap *m, void (*rel)(void *)) {
    if (!nvn_hm_sound(m) || !m->vals) { if (m) m->n = 0; return; }
    for (uint32_t i = 0; i < m->cap; i++) if (m->vals[i]) { if (rel) rel(m->vals[i]); m->vals[i] = NULL; }
    m->n = 0;
}
