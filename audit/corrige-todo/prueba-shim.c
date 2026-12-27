/*
 * Prueba Linux del shim gpb (corrige-todo 02): compila
 * engine/apple/gpb/gpb_metal_shim.c + gpb_esperas.c con un mock de
 * nvn_obj.h (audit/corrige-todo/mock/) y dobles mtl_* que registran
 * los buffers reproducidos y cada mtl_exec_rest. Verifica: colapso
 * mdi_n/mdi_stride -> OP_MULTI_DRAW, pad a cero si no colapsa,
 * exec_rest/sub_index (lookahead traducido, sin cruzar esperas
 * aparcadas), renumeración DLSS/PATCH_SIZE, BIND_TEX1 sin doble base
 * y tex_write_region con staging (bw/bh/bpb, marcas).
 *
 *   cc -Wall -Wextra -Werror -Wno-address -g \
 *      -fsanitize=address,undefined -Iaudit/corrige-todo/mock \
 *      -Iengine/apple/gpb audit/corrige-todo/prueba-shim.c -o /tmp/prueba-shim -lpthread
 *   /tmp/prueba-shim on    # esperas activas (defecto)
 *   DM_GPB_ESPERAS=0 /tmp/prueba-shim off
 */
#define _GNU_SOURCE
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <unistd.h>
#include "mock/nvn_obj.h"

pthread_mutex_t g_sub_mu = PTHREAD_MUTEX_INITIALIZER;

/* ---- dobles mtl_*: registran reproducción y lookahead ---- */
static struct { uint8_t recs[8192]; size_t n; int nrest; uint32_t rest_op[16]; } m_exec[64];
static int m_nexec, m_nbegin, m_ncommit;
static uint64_t m_fence, m_completed;
static const uint64_t *m_rest; static int m_nrest;
void mtl_exec_rest(const uint64_t *h, int n) { m_rest = h; m_nrest = n; }
void mtl_exec(const uint8_t *p) {
    /* tamaño: hasta OP_END inclusive */
    size_t n = 0;
    for (;;) { op_hdr h; memcpy(&h, p + n, 8); n += h.size; if (!h.op) break; }
    memcpy(m_exec[m_nexec].recs, p, n); m_exec[m_nexec].n = n;
    /* el replay real escribe la palabra de OP_SIGNAL_EVENT al ejecutar */
    for (size_t o = 0; o < n;) {
        op_hdr h; memcpy(&h, p + o, 8);
        if (h.op == 4) {
            volatile uint32_t *w; uint32_t mode, val;
            memcpy(&w, p + o + 8, 8); memcpy(&mode, p + o + 16, 4); memcpy(&val, p + o + 20, 4);
            *w = mode == 1 ? *w + val : val;
        }
        o += h.size; if (!h.op) break;
    }
    m_exec[m_nexec].nrest = m_nrest;
    for (int i = 0; i < m_nrest && i < 16; i++) {
        op_hdr rh; memcpy(&rh, (const void *)(uintptr_t)m_rest[i], 8);
        m_exec[m_nexec].rest_op[i] = rh.op;
    }
    m_nexec++;
}
void mtl_sub_begin(void) { m_nbegin++; }
uint64_t mtl_sub_commit(void) { m_ncommit++; return ++m_fence; }
uint64_t mtl_last_fence(void) { return m_fence; }
uint64_t mtl_completed_fence(void) { return m_completed; }
int mtl_wait(uint64_t f, uint64_t t) { (void)t; return f <= m_completed; }
int mtl_wait_acq(uint64_t f, uint64_t t) { return mtl_wait(f, t); }
void mtl_queue_activate(uint64_t s) { (void)s; }
void mtl_set_queue_origin_lower_left(int on) { (void)on; }
static int m_tex_cpu_written, m_tex_storage_written, m_stage_ret, m_stage_bw, m_stage_bh, m_stage_bpb;
void mtl_tex_cpu_written(const tex_t *t) { (void)t; m_tex_cpu_written++; }
void mtl_tex_storage_cpu_written(const tex_t *t) { (void)t; m_tex_storage_written++; }
int mtl_tex_write_subregion(const tex_t *t, unsigned l, unsigned l0, const NVNcopyRegion *r,
                            const uint8_t *src, size_t row, size_t img, int bw, int bh, int bpb) {
    (void)t; (void)l; (void)l0; (void)r; (void)src; (void)row; (void)img;
    m_stage_bw = bw; m_stage_bh = bh; m_stage_bpb = bpb;
    return m_stage_ret;
}
int nvn_fmt_bpb(int format, int *bw, int *bh) {
    if (format == 0x100) { *bw = 4; *bh = 4; return 16; }   /* BC7-like */
    if (format == 0x200) { *bw = 1; *bh = 1; return 4; }    /* RGBA8-like */
    return 0;
}

#include "../../engine/apple/gpb/gpb_esperas.c"
#include "../../engine/apple/gpb/gpb_metal_shim.c"

/* ---- constructor de records Peanuts ---- */
struct recbuf { uint8_t b[16384]; size_t n; };
static void rb_put(struct recbuf *r, uint32_t op, const void *payload, uint32_t payload_n) {
    op_hdr h = {op, 8 + payload_n};
    memcpy(r->b + r->n, &h, 8); r->n += 8;
    if (payload_n) { memcpy(r->b + r->n, payload, payload_n); r->n += payload_n; }
    while (r->n & 7) r->b[r->n++] = 0;
}
static void rb_end(struct recbuf *r) { rb_put(r, 0, NULL, 0); }
static void rb_draw_mdi(struct recbuf *r, int idx, int prim, int itype, uint64_t ibuf,
                        uint64_t ind, uint64_t cnt, int i, int n, int stride) {
    uint8_t p[56] = {0};
    memcpy(p, &prim, 4);
    if (idx) {
        memcpy(p + 4, &itype, 4); int32_t inst = 1; memcpy(p + 20, &inst, 4);
        memcpy(p + 24, &ibuf, 8); memcpy(p + 32, &ind, 8); memcpy(p + 40, &cnt, 8);
        memcpy(p + 48, &i, 4); uint16_t nn = (uint16_t)n, st = (uint16_t)stride;
        memcpy(p + 52, &nn, 2); memcpy(p + 54, &st, 2);
        rb_put(r, 26, p, 56);
    } else {
        int32_t inst = 1; memcpy(p + 12, &inst, 4);
        memcpy(p + 24, &ind, 8); memcpy(p + 32, &cnt, 8); memcpy(p + 40, &i, 4);
        uint16_t nn = (uint16_t)n, st = (uint16_t)stride;
        memcpy(p + 44, &nn, 2); memcpy(p + 46, &st, 2);
        rb_put(r, 25, p, 48);
    }
}
static int ops_of(int exec_i, uint32_t *ops, int max) {
    size_t n = 0; int k = 0;
    while (n < m_exec[exec_i].n && k < max) {
        op_hdr h; memcpy(&h, m_exec[exec_i].recs + n, 8);
        ops[k++] = h.op; n += h.size; if (!h.op) break;
    }
    return k;
}
static const uint8_t *find_op(int exec_i, uint32_t op) {
    size_t n = 0;
    while (n < m_exec[exec_i].n) {
        op_hdr h; memcpy(&h, m_exec[exec_i].recs + n, 8);
        if (h.op == op) return m_exec[exec_i].recs + n;
        n += h.size; if (!h.op) break;
    }
    return NULL;
}

static int checks, failed;
#define CHECK(label, c) do { checks++; if (!(c)) { failed++; fprintf(stderr, "FAIL: %s (línea %d)\n", label, __LINE__); } } while (0)

int main(int argc, char **argv) {
    int esperas = argc < 2 || strcmp(argv[1], "off");
    m_completed = 1000;   /* todo fence completa: nada aparca por fence */

    /* Sumisión de 2 handles: mdi arrays x3 + BIND_TEX1 / mdi idx x2 + DLSS + PATCH */
    struct recbuf h1 = {0}, h2 = {0};
    for (int i = 0; i < 3; i++)
        rb_draw_mdi(&h1, 0, 4, 0, 0, 0x10000 + (uint64_t)i * 20, 0x20000, i, 3, 20);
    {   /* BIND_TEX1 con NOBASE y handle con bits altos */
        uint8_t p[16] = {0}; int32_t stage = 0x100 | 2, slot = 5; uint64_t hh = 0xdead000000000123ull;
        memcpy(p, &stage, 4); memcpy(p + 4, &slot, 4); memcpy(p + 8, &hh, 8);
        rb_put(&h1, 47, p, 16);
    }
    rb_end(&h1);
    for (int i = 0; i < 2; i++)
        rb_draw_mdi(&h2, 1, 4, 2, 0x30000, 0x11000 + (uint64_t)i * 32, 0x21000, i, 2, 32);
    { uint8_t p[8] = {0}; rb_put(&h2, 56, p, 8); }   /* DLSS Peanuts */
    { uint8_t p[8] = {0}; rb_put(&h2, 57, p, 8); }   /* PATCH_SIZE Peanuts */
    rb_end(&h2);

    uint64_t handles[2] = {(uint64_t)(uintptr_t)h1.b, (uint64_t)(uintptr_t)h2.b};
    pthread_mutex_lock(&g_sub_mu);
    gpb_queue_activate(1); gpb_set_queue_origin_lower_left(0);
    gpb_sub_begin();
    gpb_sub_index(handles, 2);
    gpb_exec_rest(handles + 1, 1); gpb_exec(h1.b);
    gpb_exec_rest(NULL, 0); gpb_exec(h2.b);
    gpb_exec_rest(NULL, 0);
    uint64_t fence = gpb_sub_commit();
    pthread_mutex_unlock(&g_sub_mu);
    CHECK("fence de sumisión", fence != 0);
    CHECK("dos piezas reproducidas (una por handle, sin espera)", m_nexec == 2);
    uint32_t ops[16];
    int nops = ops_of(0, ops, 16);
    CHECK("mdi arrays colapsado a un OP_MULTI_DRAW", nops == 3 && ops[0] == 55 && ops[1] == 47 && ops[2] == 0);
    const uint8_t *md = find_op(0, 55);
    uint64_t ind, cnt, ibuf; int64_t stride; int32_t max, prim, itype;
    memcpy(&ind, md + 8, 8); memcpy(&cnt, md + 16, 8); memcpy(&ibuf, md + 24, 8);
    memcpy(&stride, md + 32, 8); memcpy(&max, md + 40, 4); memcpy(&prim, md + 44, 4); memcpy(&itype, md + 48, 4);
    CHECK("MULTI_DRAW arrays: ind/cnt/stride/max/prim/itype",
          ind == 0x10000 && cnt == 0x20000 && ibuf == 0 && stride == 20 && max == 3 && prim == 4 && itype == -1);
    const uint8_t *bt = find_op(0, 47);
    int32_t stage; uint64_t hh; memcpy(&stage, bt + 8, 4); memcpy(&hh, bt + 16, 8);
    CHECK("BIND_TEX1 sin NOBASE y handle truncado", stage == 2 && hh == 0x123);
    nops = ops_of(1, ops, 16);
    CHECK("mdi idx colapsado + DLSS/PATCH renumerados", nops == 4 && ops[0] == 55 && ops[1] == 54 && ops[2] == 58 && ops[3] == 0);
    md = find_op(1, 55);
    memcpy(&ind, md + 8, 8); memcpy(&ibuf, md + 24, 8); memcpy(&stride, md + 32, 8);
    memcpy(&max, md + 40, 4); memcpy(&itype, md + 48, 4);
    CHECK("MULTI_DRAW idx: ind/ibuf/stride/max/itype",
          ind == 0x11000 && ibuf == 0x30000 && stride == 32 && max == 2 && itype == 2);
    /* lookahead: la primera pieza ve la segunda; la segunda, ninguna */
    CHECK("exec_rest de la 1ª pieza = 2ª pieza traducida (empieza en MULTI_DRAW)",
          m_exec[0].nrest == 1 && m_exec[0].rest_op[0] == 55);
    CHECK("exec_rest de la última = vacío", m_exec[1].nrest == 0);

    /* Serie mdi incompleta: no colapsa, pad a cero */
    struct recbuf h3 = {0};
    rb_draw_mdi(&h3, 0, 4, 0, 0, 0x10000, 0x20000, 0, 3, 20);
    rb_draw_mdi(&h3, 0, 4, 0, 0, 0x10014, 0x20000, 1, 3, 20);
    rb_end(&h3);   /* falta el tercero */
    /* stride 0: no representable */
    struct recbuf h4 = {0};
    rb_draw_mdi(&h4, 1, 4, 1, 0x30000, 0x11000, 0x21000, 0, 2, 0);
    rb_draw_mdi(&h4, 1, 4, 1, 0x30000, 0x11000, 0x21000, 1, 2, 0);
    rb_end(&h4);
    uint64_t handles2[2] = {(uint64_t)(uintptr_t)h3.b, (uint64_t)(uintptr_t)h4.b};
    int exec0 = m_nexec;
    pthread_mutex_lock(&g_sub_mu);
    gpb_sub_begin(); gpb_sub_index(handles2, 2);
    gpb_exec_rest(handles2 + 1, 1); gpb_exec(h3.b);
    gpb_exec_rest(NULL, 0); gpb_exec(h4.b);
    gpb_sub_commit();
    pthread_mutex_unlock(&g_sub_mu);
    nops = ops_of(exec0, ops, 16);
    CHECK("serie incompleta no colapsa", nops == 3 && ops[0] == 25 && ops[1] == 25);
    const uint8_t *d0 = find_op(exec0, 25);
    uint32_t pad; memcpy(&pad, d0 + 8 + 44, 4);
    CHECK("pad (mdi_n/stride) a cero en record suelto", pad == 0);
    nops = ops_of(exec0 + 1, ops, 16);
    CHECK("stride 0 no colapsa", nops == 3 && ops[0] == 26 && ops[1] == 26);
    d0 = find_op(exec0 + 1, 26);
    memcpy(&pad, d0 + 8 + 52, 4);
    CHECK("pad idx a cero", pad == 0);

    if (esperas) {
        /* WAIT: el consumidor aparca; su lookahead no cruza al productor */
        static volatile uint32_t word;
        word = 0;
        struct recbuf hc = {0}, hp = {0};
        { uint8_t p[16] = {0}; uint64_t w = (uint64_t)(uintptr_t)&word; uint32_t mode = 0, val = 7;
          memcpy(p, &w, 8); memcpy(p + 8, &mode, 4); memcpy(p + 12, &val, 4);
          rb_put(&hc, 54, p, 16); }   /* WAIT_EVENT */
        rb_draw_mdi(&hc, 0, 4, 0, 0, 0x10000, 0x20000, 0, 1, 20);
        rb_end(&hc);
        { uint8_t p[16] = {0}; uint64_t w = (uint64_t)(uintptr_t)&word; uint32_t mode = 0, val = 7;
          memcpy(p, &w, 8); memcpy(p + 8, &mode, 4); memcpy(p + 12, &val, 4);
          rb_put(&hp, 4, p, 16); }    /* SIGNAL_EVENT */
        rb_end(&hp);
        int before = m_nexec;
        uint64_t hcons[1] = {(uint64_t)(uintptr_t)hc.b};
        pthread_mutex_lock(&g_sub_mu);
        gpb_queue_activate(2); gpb_sub_begin(); gpb_sub_index(hcons, 1);
        gpb_exec_rest(NULL, 0); gpb_exec(hc.b); gpb_sub_commit();
        pthread_mutex_unlock(&g_sub_mu);
        CHECK("consumidor aparcado (solo la pieza vacía previa al WAIT)", m_nexec == before + 1);
        uint64_t hprod[1] = {(uint64_t)(uintptr_t)hp.b};
        pthread_mutex_lock(&g_sub_mu);
        gpb_queue_activate(3); gpb_sub_begin(); gpb_sub_index(hprod, 1);
        gpb_exec_rest(NULL, 0); gpb_exec(hp.b); gpb_sub_commit();
        pthread_mutex_unlock(&g_sub_mu);
        usleep(50000);   /* el hilo poll libera al consumidor por la señal */
        /* productor reproducido; la señal en vuelo libera al consumidor */
        CHECK("productor + consumidor liberado", m_nexec == before + 3);
        nops = ops_of(before + 2, ops, 16);
        CHECK("consumidor reproduce su draw tras la espera", nops >= 1 && ops[0] == 25);
        CHECK("lookahead del consumidor no cruza a otra sumisión", m_exec[before + 2].nrest == 0);
    }

    /* tex_write_region: staging y marcas */
    tex_t tex; memset(&tex, 0, sizeof tex); tex.d.format = 0x100;
    NVNcopyRegion region = {0, 0, 0, 16, 16, 1};
    uint8_t src[256] = {0};
    m_stage_ret = 1;
    int cpu0 = m_tex_cpu_written, stor0 = m_tex_storage_written;
    CHECK("tex_write staged devuelve 1", gpb_tex_write_region(&tex, 0, 0, &region, src, 64, sizeof src) == 1);
    CHECK("bw/bh/bpb del formato BC", m_stage_bw == 4 && m_stage_bh == 4 && m_stage_bpb == 16);
    CHECK("staged marca storage, no cpu_written",
          m_tex_storage_written == stor0 + 1 && m_tex_cpu_written == cpu0);
    m_stage_ret = 0; tex.d.format = 0x200;
    CHECK("tex_write no staged devuelve 0", gpb_tex_write_region(&tex, 0, 0, &region, src, 64, sizeof src) == 0);
    CHECK("bw/bh/bpb RGBA8", m_stage_bw == 1 && m_stage_bh == 1 && m_stage_bpb == 4);
    CHECK("no staged no marca nada (marca el llamante)",
          m_tex_storage_written == stor0 + 1 && m_tex_cpu_written == cpu0);
    tex.d.format = 0x999;
    CHECK("formato desconocido devuelve 0", gpb_tex_write_region(&tex, 0, 0, &region, src, 64, sizeof src) == 0);

    printf("prueba-shim (%s): %d comprobaciones, %d fallos\n", esperas ? "on" : "off", checks, failed);
    return failed ? 1 : 0;
}
