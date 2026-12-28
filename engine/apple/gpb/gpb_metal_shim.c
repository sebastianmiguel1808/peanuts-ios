/*
 * Shim gpb_* (interfaz GPU de Peanuts 0.2.3, pensada para el replay Vulkan)
 * -> mtl_* (backend Metal de nxnative). Código nuevo de este port, GPL-3.0.
 *
 * Tanda 6 — reconciliación nvn_obj.h (ver audit/motor-reunion.md):
 * tex_t, view_t y samp_par tienen layout idéntico en ambos árboles
 * (tex_t 0x80 con serial al final, view_t 16, samp_par 40 desde byte 8);
 * prog_t difiere solo en nstage (u32 en Peanuts, u8+depth en nxnative)
 * con sd[] en offset 8 y serial en el mismo offset en ambos, así que el
 * puntero viaja tal cual y depth queda a 0 (PROG_DEPTH_UNSET) en objetos
 * creados por la capa NVN de Peanuts. Por eso reg/tex/prog/present
 * delegan ya en mtl_* con los tipos de Peanuts.
 *
 * exec: los records de Peanuts y de nxnative comparten op_hdr y los ops
 * 0..53; difieren en 54..57 (WAIT_EVENT/WAIT_SYNC/DLSS/PATCH_SIZE en
 * Peanuts, DLSS/MULTI_DRAW/WAIT_EVENT/WAIT_SYNC/PATCH_SIZE en nxnative)
 * y en tres payloads (p_bind_tex1 con bases, p_dlss_t2t sin equivalente,
 * p_draw/p_draw_idx mdi_n/mdi_stride). gpb_sub_index traduce todos los
 * handles de la sumisión a piezas propias partidas en cada
 * OP_WAIT_EVENT/OP_WAIT_SYNC (índice de lookahead: gpb_exec_rest valida
 * el sufijo y al reproducir cada pieza el replay recibe en
 * mtl_exec_rest los buffers traducidos que la siguen en orden de
 * reproducción, sin cruzar una espera aparcada) y el módulo gpb_esperas
 * decide reproducir o aparcar cada pieza (ver gpb_esperas.h: reordenar
 * productor/consumidor como qsched/nq_worker, porque en la única cola
 * Metal una espera GPU bloquearía al productor que va detrás). OP_CALL
 * se inlinea recursivamente y OP_JUMP se sigue, como hace el replay.
 * Un multi-draw indirect-count expandido por el recorder de Peanuts en
 * mdi_n records (cada uno con mdi_n/mdi_stride) se recompone en un solo
 * OP_MULTI_DRAW de nxnative, que conserva n y stride para el enmascarado
 * GPU del rango entero (mdx_run/draw_multi); si la serie no está
 * contigua o no es representable, los records viajan sueltos con el pad
 * a cero, como los escribe el recorder de nxnative. Hueco exacto:
 * OP_DLSS con p_dlss_t2t no tiene equivalente Metal (queda el p_dlss
 * normal, que sí viaja).
 *
 * Todo mtl_* se declara débil: si el backend Metal no está enlazado, el
 * símbolo vale NULL y el shim devuelve el resultado seguro registrando
 * el hueco una vez por tipo, sin fingir trabajo GPU.
 */
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include <pthread.h>
#include <sched.h>
#include <time.h>
#include <unistd.h>

#include "nvn_obj.h"   /* tipos de Peanuts (include path: engine/peanuts/gfx/nvn) */
#include "gpb_esperas.h"

/* Layouts de nxnative que deben coincidir (audit/motor-reunion.md §tanda 6) */
_Static_assert(sizeof(tex_t) == 0x80, "tex_t de Peanuts != 0x80 de nxnative");
_Static_assert(sizeof(view_t) == 16, "view_t != 16");
_Static_assert(sizeof(samp_par) == 40, "samp_par != 40");
_Static_assert(offsetof(prog_t, sd) == 8, "prog_t.sd no está en offset 8 como en nxnative");

/* weak_import en Apple: plain weak en una declaración externa no es
 * referencia débil en Mach-O (el propio ConstructorJuego lo documenta);
 * con weak a secas, un mtl_* ausente tumbaba el enlace en vez de valer
 * NULL como promete el comentario de cabecera. En ELF, weak. */
#if defined(__APPLE__)
#define DEBIL __attribute__((weak_import))
#else
#define DEBIL __attribute__((weak))
#endif
DEBIL void mtl_set_depth_zero(int);
DEBIL void mtl_set_origin_lower_left(int);
DEBIL void mtl_set_queue_origin_lower_left(int);
DEBIL void mtl_pool_add(const void *, uint64_t);
DEBIL void mtl_pool_del(const void *);
DEBIL void mtl_alias_drop_pool(const void *);
DEBIL int mtl_addr(uint64_t, uint64_t, void **, uint64_t *);
DEBIL void mtl_prepare(void);
DEBIL void mtl_sub_begin(void);
DEBIL uint64_t mtl_sub_commit(void);
DEBIL uint64_t mtl_last_fence(void);
DEBIL void mtl_queue_activate(uint64_t);
DEBIL void mtl_queue_forget(uint64_t);
DEBIL int mtl_wait(uint64_t, uint64_t);
DEBIL int mtl_wait_acq(uint64_t, uint64_t);
DEBIL void mtl_finish(void);
DEBIL void mtl_drain(void);
DEBIL void mtl_present_wait(uint64_t);
DEBIL void mtl_exec(const uint8_t *);
DEBIL void mtl_exec_rest(const uint64_t *, int);
DEBIL uint64_t mtl_present(const tex_t *, double, const int [4], unsigned, uint64_t *);
DEBIL void mtl_present_flush(void);
DEBIL int mtl_display_hz(void);
DEBIL void mtl_set_tex_pool_n(int);
DEBIL void mtl_set_frame(uint64_t);
DEBIL double mtl_gpu_ms(uint64_t);
DEBIL void mtl_stats(uint64_t *, uint64_t *);
DEBIL uint64_t mtl_drawable_ns_take(void);
DEBIL int mtl_has_window(void);
DEBIL int mtl_fps_target(void);
DEBIL double mtl_presented_time(uint64_t);
DEBIL void mtl_tex_init(const tex_t *);
DEBIL int mtl_tex_release(tex_t *);
DEBIL void mtl_pkg_stats(uint64_t *, uint64_t *);
DEBIL unsigned mtl_cpu_tex_count(void);
DEBIL uint64_t mtl_upload_ns_take(void);
DEBIL void mtl_create_stats(uint64_t *, uint64_t *);
DEBIL void mtl_read_texels(const tex_t *, unsigned, unsigned, const NVNcopyRegion *, uint8_t *, size_t, size_t);
DEBIL void mtl_reg_tex(int, const tex_t *, const view_t *);
DEBIL void mtl_reg_image(int, const tex_t *, const view_t *);
DEBIL void mtl_tex_cpu_written(const tex_t *);
DEBIL int mtl_tex_cpu_flushed(const tex_t *);
DEBIL void mtl_reg_samp(int, const samp_par *);
DEBIL void mtl_prog_release(prog_t *);
DEBIL void mtl_prog_forget(const prog_t *);
DEBIL void mtl_prog_prefetch(const prog_t *);
DEBIL void mtl_present_progress(uint64_t *, uint64_t *);
DEBIL uint64_t mtl_upload_bytes(void);
DEBIL void mtl_create_ns(uint64_t *, uint64_t *);
DEBIL void mtl_hybrid_stats(uint64_t *, uint64_t *, uint64_t *);
DEBIL void mtl_pso_line(char *, size_t);
DEBIL uint64_t mtl_completed_fence(void);
DEBIL int mtl_tex_init_gl(tex_t *, uint32_t);
DEBIL int mtl_tex_write_subregion(const tex_t *, unsigned, unsigned, const NVNcopyRegion *, const uint8_t *, size_t, size_t, int, int, int);
DEBIL void mtl_tex_storage_cpu_written(const tex_t *);
DEBIL int nvn_fmt_bpb(int, int *, int *);   /* nvn_tex.c: bytes por bloque y bw/bh del formato */
DEBIL int nvn_gl_sync_wait(uint64_t, uint64_t);   /* front_adaptador.m: fence GL real */
extern pthread_mutex_t g_sub_mu;                 /* nvn_present.c: una sumisión cada vez */

/* Aviso una vez por tipo de hueco (por contenido de la cadena), no
 * una vez global: el primer hueco no debe tapar los demás. */
static void hueco(const char *que) {
    static const char *dichos[64];
    static int n_dichos;
    static _Atomic int cerrojo;
    while (atomic_exchange_explicit(&cerrojo, 1, memory_order_acquire)) sched_yield();
    int ya = 0;
    for (int i = 0; i < n_dichos; i++)
        if (!strcmp(dichos[i], que)) { ya = 1; break; }
    if (!ya && n_dichos < 64) dichos[n_dichos++] = que;
    atomic_store_explicit(&cerrojo, 0, memory_order_release);
    if (!ya)
        fprintf(stderr, "[peanuts-ios] gpb sin backend Metal enlazado: %s\n", que);
}

/* ---- Esperas GPU (gpb_esperas): backend Metal y estado de sumisión ---- */
static int g_esperas_on = -1;
static _Atomic int g_poll_pausa;
static uint64_t g_sub_serial;
static int g_sub_origin_ll;
static esp_pieza *g_piezas;
static unsigned g_npiezas, g_cpiezas;
static uint64_t *g_index;   /* índice de lookahead (gpb_sub_index, abajo) */
static int g_nindex, g_index_pos, g_index_active;

static uint64_t esp_reproducir(void *ctx, uint64_t serial, int origin_ll,
                               const esp_trozo *trozos, unsigned n) {
    (void)ctx;
    if (!mtl_exec || !mtl_sub_begin || !mtl_sub_commit) return 0;
    if (mtl_queue_activate) mtl_queue_activate(serial);
    if (mtl_set_queue_origin_lower_left) mtl_set_queue_origin_lower_left(origin_ll);
    mtl_sub_begin();
    /* Lookahead (gpb_exec_rest/gpb_sub_index): antes de cada pieza, el
     * replay sabe qué buffers traducidos la siguen en esta misma
     * reproducción. No se le da trabajo aparcado tras una espera: eso
     * no es lo que sigue en orden de reproducción. */
    uint64_t rest_stack[64];
    uint64_t *rest = n > 64 ? malloc(n * sizeof *rest) : rest_stack;
    if (rest) for (unsigned i = 0; i < n; i++) rest[i] = (uint64_t)(uintptr_t)trozos[i].p;
    for (unsigned i = 0; i < n; i++) {
        if (mtl_exec_rest) mtl_exec_rest(rest ? rest + i + 1 : NULL, rest ? (int)(n - i - 1) : 0);
        mtl_exec(trozos[i].p);
    }
    if (mtl_exec_rest) mtl_exec_rest(NULL, 0);
    if (rest != rest_stack) free(rest);
    return mtl_sub_commit();
}
static uint64_t esp_completado(void *ctx) { (void)ctx; return mtl_completed_fence ? mtl_completed_fence() : 0; }
static uint64_t esp_ultimo_fisico(void *ctx) { (void)ctx; return mtl_last_fence ? mtl_last_fence() : 0; }
static int esp_esperar_fisico(void *ctx, uint64_t fence, uint64_t timeout_ns, int acq) {
    (void)ctx;
    if (acq) return mtl_wait_acq ? mtl_wait_acq(fence, timeout_ns) : 0;
    return mtl_wait ? mtl_wait(fence, timeout_ns) : 0;
}
static int esp_esperar_gl(void *ctx, uint64_t handle, uint64_t timeout_ns) {
    (void)ctx;
    return nvn_gl_sync_wait ? nvn_gl_sync_wait(handle, timeout_ns) : 1;
}
static uint64_t esp_ahora(void *ctx) {
    (void)ctx; struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}
static void esp_dormir(void *ctx, uint64_t ns) {
    (void)ctx; struct timespec ts = {(time_t)(ns / 1000000000ull), (long)(ns % 1000000000ull)};
    nanosleep(&ts, NULL);
}
static void esp_log(void *ctx, const char *msg) { (void)ctx; fprintf(stderr, "%s\n", msg); }
static void esp_lock(void *ctx) { (void)ctx; pthread_mutex_lock(&g_sub_mu); }
static void esp_unlock(void *ctx) { (void)ctx; pthread_mutex_unlock(&g_sub_mu); }

/* Hilo poll: libera aparcadas por señal CPU/almacén directo y por tope
 * aunque no llegue otra sumisión (qsched sondea cada 1 ms). Pausado en
 * suspensión (gpb_drain): no se emite GPU en segundo plano. */
static void *esp_poll_main(void *arg) {
    (void)arg;
    for (;;) {
        usleep(1000);
        if (atomic_load(&g_poll_pausa) || !esp_hay_aparcadas()) continue;
        pthread_mutex_lock(&g_sub_mu);
        if (!atomic_load(&g_poll_pausa)) esp_poll();
        pthread_mutex_unlock(&g_sub_mu);
    }
    return NULL;
}
static int esperas_on(void) {
    if (g_esperas_on < 0) {
        const char *e = getenv("DM_GPB_ESPERAS");
        g_esperas_on = !(e && !strcmp(e, "0"));
        if (g_esperas_on) {
            uint64_t park_ms = 200;
            const char *m = getenv("DM_GPB_ESPERA_MS");
            if (m && atol(m) > 0) park_ms = (uint64_t)atol(m);
            static const esp_backend backend = {
                NULL, esp_reproducir, esp_completado, esp_ultimo_fisico,
                esp_esperar_fisico, esp_esperar_gl, esp_ahora, esp_dormir,
                esp_log, esp_lock, esp_unlock,
            };
            esp_init(&backend, park_ms * 1000000ull);
            pthread_t th;
            if (!pthread_create(&th, NULL, esp_poll_main, NULL)) pthread_detach(th);
            fprintf(stderr, "[peanuts-ios] esperas GPU: aparcar/reordenar (tope %llu ms; DM_GPB_ESPERAS=0: descartar como antes)\n",
                    (unsigned long long)park_ms);
        }
    }
    return g_esperas_on;
}

/* Delegación directa (misma firma que mtl_*) */
void gpb_set_depth_zero(int on) { if (mtl_set_depth_zero) mtl_set_depth_zero(on); else hueco("set_depth_zero"); }
void gpb_set_origin_lower_left(int on) { if (mtl_set_origin_lower_left) mtl_set_origin_lower_left(on); else hueco("set_origin_lower_left"); }
void gpb_set_queue_origin_lower_left(int on) { g_sub_origin_ll = on != 0; if (!esperas_on()) { if (mtl_set_queue_origin_lower_left) mtl_set_queue_origin_lower_left(on); else hueco("set_queue_origin_lower_left"); } }
static _Atomic int g_present_origin_ll;
void gpb_set_present_origin_lower_left(int on) { atomic_store(&g_present_origin_ll, on != 0); }
void gpb_pool_add(const void *mem, uint64_t size) { if (mtl_pool_add) mtl_pool_add(mem, size); else hueco("pool_add"); }
void gpb_pool_del(const void *mem) { if (mtl_pool_del) mtl_pool_del(mem); else hueco("pool_del"); }
void gpb_pool_need(const void *addr, uint64_t len, const char *why) {
    (void)why; /* En Metal el pool es zero-copy: registrar el rango basta. */
    if (mtl_pool_add) mtl_pool_add(addr, len); else hueco("pool_need");
}
void gpb_pool_place(const void *addr, uint64_t len, const char *why) { gpb_pool_need(addr, len, why); }
void gpb_alias_drop_pool(const void *pool) { if (mtl_alias_drop_pool) mtl_alias_drop_pool(pool); else hueco("alias_drop_pool"); }
int gpb_addr(uint64_t addr, uint64_t len, void **buf, uint64_t *off) {
    if (mtl_addr) return mtl_addr(addr, len, buf, off);
    hueco("addr"); return 0;
}
void gpb_prepare(void) { if (mtl_prepare) mtl_prepare(); else hueco("prepare"); }
void gpb_sub_begin(void) {
    atomic_store(&g_poll_pausa, 0);
    free(g_index); g_index = NULL; g_nindex = g_index_pos = g_index_active = 0;
    g_npiezas = 0;
    if (esperas_on()) return;   /* las piezas se reproducen en el commit */
    if (mtl_sub_begin) mtl_sub_begin(); else hueco("sub_begin");
}
uint64_t gpb_sub_commit(void);   /* tras la traducción de records, abajo */
uint64_t gpb_last_fence(void) {
    if (esperas_on()) return esp_ultimo_logico();
    if (mtl_last_fence) return mtl_last_fence();
    return 0;
}
uint64_t gpb_acquire_fence(uint64_t presented) { return presented; }
void gpb_queue_activate(uint64_t serial) {
    g_sub_serial = serial;
    if (!esperas_on()) { if (mtl_queue_activate) mtl_queue_activate(serial); else hueco("queue_activate"); }
}
void gpb_queue_forget(uint64_t serial) {   /* g_sub_mu tomado (nvn_sync.c) */
    if (esperas_on()) esp_forzar(ESP_FORZAR_FORGET);
    if (mtl_queue_forget) mtl_queue_forget(serial); else hueco("queue_forget");
}
void gpb_queue_wait_fence(uint64_t serial, uint64_t fence) {   /* g_sub_mu tomado */
    if (esperas_on()) { esp_espera_cola(serial, fence); return; }
    if (mtl_wait) mtl_wait(fence, UINT64_MAX); else hueco("queue_wait_fence");
}
void gpb_event_cpu_signal(void) { if (esperas_on()) esp_senal_cpu(); }
int gpb_wait(uint64_t fence, uint64_t timeout_ns) {
    if (esperas_on()) return esp_esperar_logico(fence, timeout_ns, 0);
    if (mtl_wait) return mtl_wait(fence, timeout_ns);
    hueco("wait"); return 0;
}
int gpb_wait_acq(uint64_t fence, uint64_t timeout_ns) {
    if (esperas_on()) return esp_esperar_logico(fence, timeout_ns, 1);
    if (mtl_wait_acq) return mtl_wait_acq(fence, timeout_ns);
    hueco("wait_acq"); return 0;
}
void gpb_finish(void) {
    if (esperas_on()) {
        pthread_mutex_lock(&g_sub_mu); esp_forzar(ESP_FORZAR_FINISH); pthread_mutex_unlock(&g_sub_mu);
    }
    if (mtl_finish) mtl_finish(); else hueco("finish");
}
void gpb_drain(void) {
    atomic_store(&g_poll_pausa, 1);   /* suspensión: el poll no emite GPU */
    if (esperas_on()) {
        pthread_mutex_lock(&g_sub_mu); esp_forzar(ESP_FORZAR_FINISH); pthread_mutex_unlock(&g_sub_mu);
    }
    if (mtl_drain) mtl_drain(); else hueco("drain");
}
void gpb_present_wait(uint64_t ticket) { if (mtl_present_wait) mtl_present_wait(ticket); else hueco("present_wait"); }

/* reg/tex/prog/present: layouts reconciliados arriba, delegación real */
uint64_t gpb_present(const tex_t *t, double period_s, const int crop[4]) {
    if (!mtl_present) { hueco("present"); return 0; }
    atomic_store(&g_poll_pausa, 0);
    if (esperas_on() && esp_hay_aparcadas()) {
        /* El frame presentado incluye el trabajo aparcado (QS_WHY_PRESENT) */
        pthread_mutex_lock(&g_sub_mu); esp_forzar(ESP_FORZAR_PRESENT); pthread_mutex_unlock(&g_sub_mu);
    }
    uint64_t copy = 0;
    unsigned flags = atomic_load(&g_present_origin_ll) ? 2u /* PRESENT_ORIGIN_LL */ : 0u;
    return mtl_present(t, period_s, crop, flags, &copy);
}
void gpb_present_flush(void) { if (mtl_present_flush) mtl_present_flush(); else hueco("present_flush"); }
int gpb_display_hz(void) { return mtl_display_hz ? mtl_display_hz() : 0; }
void gpb_set_tex_pool_n(int n) { if (mtl_set_tex_pool_n) mtl_set_tex_pool_n(n); }
void gpb_set_frame(uint64_t f) { if (mtl_set_frame) mtl_set_frame(f); }
double gpb_gpu_ms(uint64_t f) { return mtl_gpu_ms ? mtl_gpu_ms(f) : -1; }
void gpb_stats(uint64_t *passes, uint64_t *draws) {
    if (mtl_stats) mtl_stats(passes, draws);
    else { if (passes) *passes = 0; if (draws) *draws = 0; }
}
uint64_t gpb_drawable_ns_take(void) { return mtl_drawable_ns_take ? mtl_drawable_ns_take() : 0; }
int gpb_has_window(void) { return mtl_has_window ? mtl_has_window() : 0; }
int gpb_fps_target(void) { return mtl_fps_target ? mtl_fps_target() : 0; }
double gpb_presented_time(uint64_t n) { return mtl_presented_time ? mtl_presented_time(n) : 0; }
void gpb_tex_init(const tex_t *t) { if (mtl_tex_init) mtl_tex_init(t); }
int gpb_tex_init_gl(tex_t *t, uint32_t name) {
    /* La imagen es la textura GL del juego, compartida sin copia: la
     * misma MTLTexture que dibuja la capa GL (mtl_tex_init_gl). */
    if (mtl_tex_init_gl) return mtl_tex_init_gl(t, name);
    hueco("tex_init_gl");
    return 0;
}
int gpb_tex_release(tex_t *t) { return mtl_tex_release ? mtl_tex_release(t) : 1; }
void gpb_pkg_stats(uint64_t *uploads, uint64_t *reuploads) {
    if (mtl_pkg_stats) mtl_pkg_stats(uploads, reuploads);
    else { if (uploads) *uploads = 0; if (reuploads) *reuploads = 0; }
}
unsigned gpb_cpu_tex_count(void) { return mtl_cpu_tex_count ? mtl_cpu_tex_count() : 0; }
uint64_t gpb_upload_ns_take(void) { return mtl_upload_ns_take ? mtl_upload_ns_take() : 0; }
void gpb_create_stats(uint64_t *lib, uint64_t *pso) {
    if (mtl_create_stats) mtl_create_stats(lib, pso);
    else { if (lib) *lib = 0; if (pso) *pso = 0; }
}
void gpb_read_texels(const tex_t *t, unsigned level, unsigned layer0,
                     const NVNcopyRegion *r, uint8_t *dst, size_t row, size_t img) {
    if (mtl_read_texels) mtl_read_texels(t, level, layer0, r, dst, row, img);
    else hueco("read_texels");
}
void gpb_reg_tex(int id, const tex_t *t, const view_t *v) { if (mtl_reg_tex) mtl_reg_tex(id, t, v); else hueco("reg_tex"); }
void gpb_reg_image(int id, const tex_t *t, const view_t *v) { if (mtl_reg_image) mtl_reg_image(id, t, v); else hueco("reg_image"); }
void gpb_reg_samp(int id, const samp_par *p) { if (mtl_reg_samp) mtl_reg_samp(id, p); else hueco("reg_samp"); }
void gpb_tex_cpu_written(const tex_t *t) { if (mtl_tex_cpu_written) mtl_tex_cpu_written(t); }
void gpb_tex_flushed(const tex_t *t) { if (mtl_tex_cpu_flushed) (void)mtl_tex_cpu_flushed(t); }
int gpb_tex_write_region(const tex_t *t, unsigned level, unsigned layer0,
                         const NVNcopyRegion *r, const uint8_t *src, size_t row, size_t img) {
    /* Staging directo (mtl_tex_write_subregion, como el llamante de
     * nxnative): el parche se copia a un slab lineal y llega a la
     * MTLTexture por blit en la siguiente sumisión; el propio staging
     * mantiene el almacenamiento guest coherente byte a byte por su
     * alias RW, sin ensuciar páginas dirty. Por eso se intenta ANTES
     * de escribir el guest (nvn_texture.c): si se escribiera antes, el
     * chequeo de dirty del staging lo rechazaría y tocaría re-subir la
     * textura entera. bw/bh/bpb salen de la tabla de formatos.
     * 1 = staged (solo se marca storage_cpu_written, como upstream;
     * marcar cpu_written re-subiría entero). 0 = no staged: el
     * llamante escribe el guest y marca cpu_written. */
    if (!mtl_tex_write_subregion || !nvn_fmt_bpb) { hueco("tex_write_region"); return 0; }
    int bw = 1, bh = 1, bpb = nvn_fmt_bpb(t->d.format, &bw, &bh);
    if (!bpb) return 0;
    if (!mtl_tex_write_subregion(t, level, layer0, r, src, row, img, bw, bh, bpb)) return 0;
    if (mtl_tex_storage_cpu_written) mtl_tex_storage_cpu_written(t);
    return 1;
}
void gpb_prog_release(prog_t *p) { if (mtl_prog_release) mtl_prog_release(p); }
void gpb_prog_forget(const prog_t *p, uint64_t serial) {
    (void)serial; /* nxnative retira por serial en su owner; forget suelta los bindings */
    if (mtl_prog_forget) mtl_prog_forget(p);
}
void gpb_prog_prefetch(const prog_t *p) { if (mtl_prog_prefetch) mtl_prog_prefetch(p); }

/* Estadísticas: delegan en mtl_* (los de nxnative escriben sin
 * comprobar NULL, así que aquí se les pasan temporales si el
 * llamante deja algún puntero a NULL). Sin backend, ceros. */
void gpb_present_progress(uint64_t *queued, uint64_t *done) {
    uint64_t q = 0, d = 0;
    if (mtl_present_progress) mtl_present_progress(&q, &d);
    if (queued) *queued = q;
    if (done) *done = d;
}
uint64_t gpb_upload_bytes(void) { return mtl_upload_bytes ? mtl_upload_bytes() : 0; }
void gpb_create_ns(uint64_t *lib_ns, uint64_t *pso_ns) {
    uint64_t lib = 0, pso = 0;
    if (mtl_create_ns) mtl_create_ns(&lib, &pso);
    if (lib_ns) *lib_ns = lib;
    if (pso_ns) *pso_ns = pso;
}
void gpb_hybrid_stats(uint64_t *draws, uint64_t *made, uint64_t *none) {
    uint64_t dr = 0, ma = 0, no = 0;
    if (mtl_hybrid_stats) mtl_hybrid_stats(&dr, &ma, &no);
    if (draws) *draws = dr;
    if (made) *made = ma;
    if (none) *none = no;
}
void gpb_pso_line(char *out, size_t n) {
    if (!out || !n) return;
    if (mtl_pso_line) mtl_pso_line(out, n);
    else out[0] = 0;
}
/* frame_extra/gpu_extra no tienen equivalente mtl_*: neutras. */
void gpb_frame_extra(uint64_t f, char *out, size_t n) { (void)f; if (out && n) out[0] = 0; }
void gpb_gpu_extra(uint64_t f, char *out, size_t n) { (void)f; if (out && n) out[0] = 0; }

/* ---- exec: traducción de records Peanuts -> nxnative, partida en esperas ---- */
/* Ops de Peanuts (nvn_obj.h): 0..53 idénticos en nxnative. */
enum { P_OP_END = 0, P_OP_JUMP = 1, P_OP_CALL = 3, P_OP_SIGNAL_EVENT = 4,
       P_OP_DRAW = 25, P_OP_DRAW_IDX = 26, P_OP_FENCE_SYNC = 42,
       P_OP_BIND_TEX1 = 47, P_OP_WAIT_EVENT = 54, P_OP_WAIT_SYNC = 55,
       P_OP_DLSS = 56, P_OP_PATCH_SIZE = 57 };
/* Ops de nxnative para los mismos records. */
enum { A_OP_DLSS = 54, A_OP_MULTI_DRAW = 55, A_OP_PATCH_SIZE = 58 };

struct buf { uint8_t *p; size_t n, cap; int oom; };
static void buf_put(struct buf *b, const void *src, size_t n) {
    if (b->oom) return;
    if (b->n + n > b->cap) {
        size_t cap = b->cap ? b->cap : 4096;
        while (cap < b->n + n) cap *= 2;
        uint8_t *p = realloc(b->p, cap);
        if (!p) { b->oom = 1; return; }
        b->p = p; b->cap = cap;
    }
    memcpy(b->p + b->n, src, n); b->n += n;
}

/* Traductor de una sumisión: piezas partidas en cada WAIT, con las
 * señales y los sync de OP_FENCE_SYNC de cada pieza (gpb_esperas). */
struct trad {
    struct buf cur;
    esp_senal *sen; unsigned nsen, csen;
    esp_sync **syncs; unsigned nsync, csync;
    int espera_kind;
    volatile uint32_t *word; uint32_t mode, value;
    uint32_t sync_fenced; uint64_t sync_fence;
};
static void trad_pieza_cierra(struct trad *t) {
    op_hdr end = { P_OP_END, 8 };
    buf_put(&t->cur, &end, 8);
    if (g_npiezas == g_cpiezas) {
        unsigned c = g_cpiezas ? g_cpiezas * 2 : 16;
        esp_pieza *np = realloc(g_piezas, c * sizeof *np);
        if (!np) { t->cur.oom = 1; return; }
        g_piezas = np; g_cpiezas = c;
    }
    esp_pieza *pz = &g_piezas[g_npiezas++];
    memset(pz, 0, sizeof *pz);
    pz->recs = t->cur.p; pz->n = t->cur.oom ? 0 : t->cur.n;
    pz->senales = t->sen; pz->nsenales = t->nsen;
    pz->syncs = t->syncs; pz->nsyncs = t->nsync;
    pz->espera_kind = t->espera_kind;
    pz->word = t->word; pz->mode = t->mode; pz->value = t->value;
    pz->sync_fenced = t->sync_fenced; pz->sync_fence = t->sync_fence;
    memset(t, 0, sizeof *t);
}
static void trad_senal(struct trad *t, volatile uint32_t *word, uint32_t mode, uint32_t value) {
    if (t->nsen == t->csen) {
        unsigned c = t->csen ? t->csen * 2 : 8;
        esp_senal *ns = realloc(t->sen, c * sizeof *ns);
        if (!ns) return;
        t->sen = ns; t->csen = c;
    }
    t->sen[t->nsen++] = (esp_senal){word, mode, value};
}
static void trad_sync(struct trad *t, esp_sync *sync) {
    if (t->nsync == t->csync) {
        unsigned c = t->csync ? t->csync * 2 : 8;
        esp_sync **ns = realloc(t->syncs, c * sizeof *ns);
        if (!ns) return;
        t->syncs = ns; t->csync = c;
    }
    t->syncs[t->nsync++] = sync;
}

/* Multi-draw indirect-count: el recorder de Peanuts lo expande en
 * mdi_n records OP_DRAW/OP_DRAW_IDX contiguos, cada uno con su mdi_i,
 * el mdi_n total y el mdi_stride (p_draw/p_draw_idx, últimos 4 bytes,
 * donde nxnative tiene pad). Si la serie completa está contigua y es
 * exactamente la que el recorder escribe (mismo prim/itype/ibuf/cnt,
 * ind avanzando stride a stride), se recompone en el OP_MULTI_DRAW de
 * nxnative (p_multi_draw), que conserva n y stride: el replay enmascara
 * el rango entero en GPU (mdx_run) o lee el conteo una vez
 * (draw_multi), en vez de decidir draw a draw. Si no (serie partida
 * por un salto de segmento, stride 0 no representable, record suelto),
 * viaja suelto con el pad a cero, como lo escribe nxnative. */
struct a_multi_draw { uint64_t ind, cnt, ibuf; int64_t stride; int32_t max, prim, itype, pad; };
_Static_assert(sizeof(struct a_multi_draw) == 48, "p_multi_draw de nxnative != 48");
static int mdi_colapsa(struct trad *t, const uint8_t *p, op_hdr h, const uint8_t **next) {
    int idx = h.op == P_OP_DRAW_IDX;
    unsigned full = idx ? 64 : 56;   /* 8 de cabecera + p_draw_idx/p_draw entero */
    if (h.size < full) return 0;
    const uint8_t *a = p + 8;
    int32_t prim, itype = -1, mdi_i; uint16_t mdi_n, mdi_stride;
    uint64_t ind, cnt, ibuf = 0;
    memcpy(&prim, a, 4);
    if (idx) { memcpy(&itype, a + 4, 4); memcpy(&ibuf, a + 24, 8); memcpy(&ind, a + 32, 8);
               memcpy(&cnt, a + 40, 8); memcpy(&mdi_i, a + 48, 4);
               memcpy(&mdi_n, a + 52, 2); memcpy(&mdi_stride, a + 54, 2); }
    else     { memcpy(&ind, a + 24, 8); memcpy(&cnt, a + 32, 8); memcpy(&mdi_i, a + 40, 4);
               memcpy(&mdi_n, a + 44, 2); memcpy(&mdi_stride, a + 46, 2); }
    if (!cnt || mdi_i != 0 || mdi_n < 2 || !mdi_stride) return 0;
    const uint8_t *q = p;
    for (int i = 1; i < mdi_n; i++) {
        q += full;
        op_hdr qh; memcpy(&qh, q, sizeof qh);
        if (qh.op != h.op || qh.size != h.size) return 0;
        const uint8_t *b = q + 8;
        int32_t qprim, qitype = -1, qmdi_i; uint16_t qn, qstride;
        uint64_t qind, qcnt, qibuf = 0;
        memcpy(&qprim, b, 4);
        if (idx) { memcpy(&qitype, b + 4, 4); memcpy(&qibuf, b + 24, 8); memcpy(&qind, b + 32, 8);
                   memcpy(&qcnt, b + 40, 8); memcpy(&qmdi_i, b + 48, 4);
                   memcpy(&qn, b + 52, 2); memcpy(&qstride, b + 54, 2); }
        else     { memcpy(&qind, b + 24, 8); memcpy(&qcnt, b + 32, 8); memcpy(&qmdi_i, b + 40, 4);
                   memcpy(&qn, b + 44, 2); memcpy(&qstride, b + 46, 2); }
        if (qprim != prim || qitype != itype || qibuf != ibuf || qcnt != cnt ||
            qmdi_i != i || qn != mdi_n || qstride != mdi_stride ||
            qind != ind + (uint64_t)i * mdi_stride) return 0;
    }
    op_hdr o = { A_OP_MULTI_DRAW, 8 + (uint32_t)sizeof(struct a_multi_draw) };
    struct a_multi_draw m = { ind, cnt, ibuf, mdi_stride, mdi_n, prim, itype, 0 };
    buf_put(&t->cur, &o, 8); buf_put(&t->cur, &m, sizeof m);
    *next = q + full;
    return 1;
}

/* Tope de OP_JUMP por sumisión: un ciclo de saltos sin OP_END no debe
 * colgar el traductor para siempre. El contador es de toda la
 * sumisión (se comparte con los OP_CALL anidados). */
#define MAX_SALTOS 1000000u
static void traducir(struct trad *t, const uint8_t *p, int profundidad,
                     unsigned *saltos) {
    if (profundidad > 16) { hueco("exec: OP_CALL demasiado profundo"); return; }
    for (;;) {
        op_hdr h; memcpy(&h, p, sizeof h);
        if (h.size < 8 || (h.size & 7)) { hueco("exec: record corrupto"); return; }
        const uint8_t *a = p + 8;
        /* Payload mínimo de cada op que se lee aquí: un record corto
         * (corrupto o de otra versión) leía más allá del buffer. */
        {
            unsigned minimo = 8;
            switch (h.op) {
            case P_OP_JUMP: case P_OP_CALL: case P_OP_FENCE_SYNC: minimo = 16; break;
            case P_OP_WAIT_EVENT: case P_OP_WAIT_SYNC:
            case P_OP_SIGNAL_EVENT: case P_OP_BIND_TEX1: minimo = 24; break;
            default: break;
            }
            if (h.size < minimo) { hueco("exec: record corto para su op"); return; }
        }
        switch (h.op) {
        case P_OP_END: return;
        case P_OP_JUMP: {
            if (++*saltos > MAX_SALTOS) {
                hueco("exec: demasiados OP_JUMP (ciclo sin OP_END)");
                return;
            }
            const uint8_t *tgt; memcpy(&tgt, a, 8); p = tgt; continue; }
        case P_OP_CALL: { uint64_t tgt; memcpy(&tgt, a, 8);
            traducir(t, (const uint8_t *)(uintptr_t)tgt, profundidad + 1, saltos); break; }
        case P_OP_WAIT_EVENT: case P_OP_WAIT_SYNC: {
            if (!esperas_on()) break;   /* DM_GPB_ESPERAS=0: descartada, como antes */
            trad_pieza_cierra(t);
            if (h.op == P_OP_WAIT_EVENT) {
                volatile uint32_t *word; uint32_t mode, value;
                memcpy(&word, a, 8); memcpy(&mode, a + 8, 4); memcpy(&value, a + 12, 4);
                t->espera_kind = ESP_ESPERA_EVENTO;
                t->word = word; t->mode = mode; t->value = value;
            } else {
                const sync_t *sync; memcpy(&sync, a, 8);
                if ((uintptr_t)sync >= 0x10000) {   /* snapshot al enviar */
                    t->espera_kind = ESP_ESPERA_SYNC;
                    t->sync_fenced = sync->fenced; t->sync_fence = sync->fence;
                }
            }
            break; }
        case P_OP_SIGNAL_EVENT: {
            volatile uint32_t *word; uint32_t mode, value;
            memcpy(&word, a, 8); memcpy(&mode, a + 8, 4); memcpy(&value, a + 12, 4);
            trad_senal(t, word, mode, value);
            buf_put(&t->cur, p, h.size);
            break; }
        case P_OP_FENCE_SYNC: {
            esp_sync *sync; memcpy(&sync, a, 8);
            if ((uintptr_t)sync >= 0x10000) trad_sync(t, sync);
            buf_put(&t->cur, p, h.size);
            break; }
        case P_OP_BIND_TEX1: {
            /* Handle relativo a los pools activos al ejecutar, como en
             * nxnative (bind_rec): las bases del record NO se suman
             * aquí, bound_handle suma las de la cola al usarlo. Sumarlas
             * en los dos sitios era la doble base con segundo pool. */
            int32_t stage, slot; uint64_t hh;
            memcpy(&stage, a, 4); memcpy(&slot, a + 4, 4); memcpy(&hh, a + 8, 8);
            op_hdr o = { P_OP_BIND_TEX1, 24 };
            int32_t st = stage & ~0x100;   /* fuera BIND_TEX1_NOBASE */
            uint64_t h2 = (uint32_t)hh;
            buf_put(&t->cur, &o, 8); buf_put(&t->cur, &st, 4);
            buf_put(&t->cur, &slot, 4); buf_put(&t->cur, &h2, 8);
            break; }
        case P_OP_DRAW: case P_OP_DRAW_IDX: {
            const uint8_t *next = NULL;
            if (mdi_colapsa(t, p, h, &next)) { p = next; continue; }
            buf_put(&t->cur, p, h.size);
            /* mdi_n/mdi_stride ocupan el pad de nxnative: a cero, como
             * lo escribe su recorder, para que ningún lector del pad
             * vea n|stride<<16 como un valor. */
            unsigned off = h.op == P_OP_DRAW_IDX ? 52 : 44;
            if (!t->cur.oom && h.size >= 8 + off + 4)
                memset(t->cur.p + t->cur.n - h.size + 8 + off, 0, 4);
            break; }
        case P_OP_DLSS: case P_OP_PATCH_SIZE: {
            op_hdr o = h; o.op = h.op == P_OP_DLSS ? A_OP_DLSS : A_OP_PATCH_SIZE;
            buf_put(&t->cur, &o, 8); buf_put(&t->cur, a, h.size - 8);
            break; }
        default:
            if (h.op > P_OP_PATCH_SIZE) { hueco("exec: op desconocido"); return; }
            buf_put(&t->cur, p, h.size);
            break;
        }
        p += h.size;
    }
}


/* Índice de lookahead de la sumisión (gpb_sub_index/gpb_exec_rest):
 * sub_index traduce todos los handles por adelantado, en orden, a las
 * piezas de g_piezas; exec_rest valida que el sufijo que anuncia el
 * llamante es el del índice y exec valida la posición. Al reproducir,
 * esp_reproducir entrega a mtl_exec_rest los buffers traducidos que
 * siguen a cada pieza (nunca trabajo aparcado tras una espera).
 * Traducir en sub_index en vez de en cada exec no cambia la semántica:
 * entre ambos no corre código del juego (misma llamada de sumisión) y
 * los binds diferidos guardan la dirección, que el replay lee al
 * ejecutar. Sin índice (llamante que no pasa por sub_index), exec
 * traduce su handle como antes y el lookahead se limita a las piezas
 * de ese handle. */
static void traducir_handle(const uint8_t *handle) {
    struct trad t; memset(&t, 0, sizeof t);
    unsigned saltos = 0;
    traducir(&t, handle, 0, &saltos);
    trad_pieza_cierra(&t);
}
static void reproducir_local(esp_pieza *piezas, unsigned n) {
    /* DM_GPB_ESPERAS=0: reproducción inmediata con el mismo lookahead */
    uint64_t rest_stack[64];
    uint64_t *rest = n > 64 ? malloc(n * sizeof *rest) : rest_stack;
    if (rest) for (unsigned i = 0; i < n; i++) rest[i] = (uint64_t)(uintptr_t)piezas[i].recs;
    for (unsigned i = 0; i < n; i++) {
        if (!piezas[i].n) continue;
        if (mtl_exec_rest) mtl_exec_rest(rest ? rest + i + 1 : NULL, rest ? (int)(n - i - 1) : 0);
        mtl_exec(piezas[i].recs);
    }
    if (mtl_exec_rest) mtl_exec_rest(NULL, 0);
    if (rest != rest_stack) free(rest);
    for (unsigned i = 0; i < n; i++) {
        free(piezas[i].recs); free(piezas[i].senales); free(piezas[i].syncs);
    }
}
void gpb_sub_index(const uint64_t *h, int n) {
    free(g_index); g_index = NULL; g_nindex = g_index_pos = 0; g_index_active = 1;
    if (!mtl_exec) { hueco("exec"); return; }
    if (n > 0 && h) {
        g_index = malloc((size_t)n * sizeof *g_index);
        if (!g_index) { hueco("sub_index: sin memoria"); g_index_active = 0; return; }
        memcpy(g_index, h, (size_t)n * sizeof *g_index);
        g_nindex = n;
    }
    for (int i = 0; i < g_nindex; i++)
        if (g_index[i]) traducir_handle((const uint8_t *)(uintptr_t)g_index[i]);
}
void gpb_exec_rest(const uint64_t *handles, int n) {
    if (!g_index_active) {
        if (n > 0) hueco("exec_rest sin sub_index: lookahead solo dentro del handle");
        return;
    }
    int esperado = g_nindex - g_index_pos - 1;
    if (esperado < 0) esperado = 0;
    if (n != esperado || (n > 0 && (!handles || memcmp(handles, g_index + g_index_pos + 1, (size_t)n * sizeof *handles))))
        hueco("exec_rest no casa con el índice de sub_index");
}
void gpb_exec(const uint8_t *handle) {
    if (!handle) return;
    if (!mtl_exec) { hueco("exec"); return; }
    if (g_index_active) {
        if (g_index_pos >= g_nindex || g_index[g_index_pos] != (uint64_t)(uintptr_t)handle)
            hueco("exec no casa con el índice de sub_index");
        g_index_pos++;
        return;   /* ya traducido en sub_index */
    }
    traducir_handle(handle);
    if (!esperas_on()) {   /* vía antigua: exec inmediato, esperas descartadas */
        reproducir_local(g_piezas, g_npiezas);
        g_npiezas = 0;
    }
}
uint64_t gpb_sub_commit(void) {
    if (g_index_active && g_index_pos != g_nindex)
        hueco("sub_commit sin exec de todos los handles del índice");
    free(g_index); g_index = NULL; g_nindex = g_index_pos = g_index_active = 0;
    if (!esperas_on()) {
        reproducir_local(g_piezas, g_npiezas);
        g_npiezas = 0;
        if (mtl_sub_commit) return mtl_sub_commit();
        hueco("sub_commit");
        return 0;
    }
    if (!g_npiezas) {   /* sumisión vacía: una pieza sin records */
        struct trad t; memset(&t, 0, sizeof t);
        trad_pieza_cierra(&t);
    }
    esp_pieza *piezas = malloc(g_npiezas * sizeof *piezas);
    if (!piezas) { hueco("sub_commit: sin memoria"); g_npiezas = 0; return 0; }
    memcpy(piezas, g_piezas, g_npiezas * sizeof *piezas);
    unsigned n = g_npiezas;
    g_npiezas = 0;
    return esp_enviar(g_sub_serial, g_sub_origin_ll, piezas, n);
}
