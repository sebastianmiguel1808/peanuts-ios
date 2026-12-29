/* Adaptador front Peanuts -> front iOS de nxnative. GPL-3.0.
 * front_user_select tiene la misma firma en nombre y distinta en ABI:
 * Peanuts pasa (names, offered, n, def) y espera índice/-1/-2;
 * nxnative pasa front_user[] y devuelve slot/CREATE/SKIP/CANCEL.
 * Aquí se convierte y se mapea el resultado; sin ventana, el picker
 * iOS devuelve CANCEL y el host de Peanuts toma el preseleccionado
 * solo con -2, así que CANCEL se traduce a -1 (cancelado), fiel. */
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "front.h"                    /* front_user, front_user_select_ios */

/* dm_pad_letters (apple/host/dm_input.h): la caché vive aquí, en una
 * sola TU. Como static inline en el header cada TU tenía la suya y un
 * dm_pad_letters_reset en una no llegaba a las demás. 0 sin cachear,
 * 1 apagado, 2 por letra (DM_PAD_LETTERS>0 o DM_PAD_LABELLED=1),
 * 3 DM_PAD_LABELLED=2 (A/B por letra, X/Y por posición).
 * r21: el catálogo emite DM_PAD_LABELLED (conLector) pero el único
 * lector iOS era el parche de fuentes (hle_fs labels_on, y solo con
 * DM_XBOX_LABELS): los botones seguían por posición y el interruptor
 * no hacía lo que su significado promete. DM_PAD_LETTERS, si está
 * fijado, manda (es la clave que ya usaba el front). */
static _Atomic int g_pad_letters_cache;
static int pad_letters_raw(void) {
    int raw = atomic_load_explicit(&g_pad_letters_cache, memory_order_relaxed);
    if (!raw) {
        const char *e = getenv("DM_PAD_LETTERS");
        if (e && *e) raw = atoi(e) > 0 ? 2 : 1;
        else {
            const char *l = getenv("DM_PAD_LABELLED");
            int v = l && *l ? atoi(l) : 0;
            raw = v == 2 ? 3 : v == 1 ? 2 : 1;
        }
        atomic_store_explicit(&g_pad_letters_cache, raw, memory_order_relaxed);
    }
    return raw;
}
int dm_pad_letters(void) { return pad_letters_raw() == 2; }
int dm_pad_labelled_mode(void) { int r = pad_letters_raw(); return r == 2 ? 1 : r == 3 ? 2 : 0; }
void dm_pad_letters_reset(void) {
    atomic_store_explicit(&g_pad_letters_cache, 0, memory_order_relaxed);
}
/* firma de Peanuts declarada a mano: incluir su front.h choca con el de
 * nxnative (ambos definen dm_touch como struct anónimo) */
int front_user_select(const char *const *names, const int *offered, int n, int def);

int front_user_select(const char *const *names, const int *offered, int n, int def) {
    (void)def;
    if (!names || n <= 0) return -2;
    front_user users[16];
    int idx[16], m = 0;
    for (int i = 0; i < n && m < 16; i++) {
        if (offered && !offered[i]) continue;
        users[m].slot = i;
        users[m].open = 0;
        strncpy(users[m].nickname, names[i] ? names[i] : "", sizeof users[m].nickname - 1);
        users[m].nickname[sizeof users[m].nickname - 1] = 0;
        /* No partir un carácter UTF-8: stringWithUTF8String devolvía nil
         * y el nombre salía vacío (apodo japonés largo). */
        {
            size_t len = strlen(users[m].nickname), i = len;
            while (i > 0 && (users[m].nickname[i - 1] & 0xC0) == 0x80) i--;
            if (i > 0 && (users[m].nickname[i - 1] & 0xC0) == 0xC0) {
                unsigned char lead = (unsigned char)users[m].nickname[i - 1];
                size_t espera = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : 2;
                if (len - (i - 1) < espera) users[m].nickname[i - 1] = 0;
            }
        }
        idx[m++] = i;
    }
    if (!m) return -2;
    int r = front_user_select_ios(users, m, 0, 0);
    if (r < 0) return -1;             /* cancelado */
    for (int i = 0; i < m; i++) if (idx[i] == r) return r;
    return -1;
}

/* Applet web: web_apple.m (nxnative) reporta a dm_web_* del hle_web.c de
 * nxnative, que el núcleo de Peanuts no trae (sin front_web_open nadie abre
 * páginas). Stubs débiles para enlazar; si un hle_web real llega, gana él. */
#include <stddef.h>
#include <stdint.h>
__attribute__((weak)) void dm_web_message(const char *msg, size_t n) { (void)msg; (void)n; }
__attribute__((weak)) void dm_web_ended(uint32_t reason, const char *url) { (void)reason; (void)url; }
__attribute__((weak)) void dm_web_failed(const char *why) { (void)why; }

/* dm_players_reported (dm_input.h de nxnative): el hle_hid.c de Peanuts no
 * lo define; su equivalente es dm_pad_usable (bit por jugador que el juego
 * lee). Sin el desdoble de Joy-Con en dos npads, que Peanuts no modela. */
#include <stdint.h>
uint32_t dm_pad_usable(void);
int dm_players_reported(void) {
    uint32_t m = dm_pad_usable();
    int n = 0;
    while (m) { n += (int)(m & 1u); m >>= 1; }
    return n ? n : 1;
}

/* Tanda 12: símbolos que el front iOS de nxnative espera de su hle_hid.c /
 * app Swift y que el núcleo de Peanuts no define (sin desdoble Joy-Con,
 * sin applet web, sin launcher Swift de nxnative: la app es la nuestra).
 * Stubs débiles con la semántica vacía veraz; si el núcleo real llega,
 * gana él. dm_audio_input_* no va aquí: audio_input.c se copió entero. */
#include <stdbool.h>
__attribute__((weak)) void dm_joy_attach(int pad, uint32_t sides) { (void)pad; (void)sides; }
__attribute__((weak)) void dm_joy_colors(int pad, int side, const uint8_t rgb[9]) { (void)pad; (void)side; (void)rgb; }
__attribute__((weak)) void dm_joy_set(int pad, int side, uint64_t buttons, int32_t sx, int32_t sy) { (void)pad; (void)side; (void)buttons; (void)sx; (void)sy; }
__attribute__((weak)) void dm_motion_set_joy(int pad, int side, const float acc[3], const float rot[3], uint64_t sample_ns) { (void)pad; (void)side; (void)acc; (void)rot; (void)sample_ns; }
__attribute__((weak)) void dm_motion_clear_joy(int pad, int side) { (void)pad; (void)side; }
__attribute__((weak)) void dm_joy_mouse(int pad, int side, int32_t dx, int32_t dy, uint32_t state) { (void)pad; (void)side; (void)dx; (void)dy; (void)state; }
__attribute__((weak)) int dm_joy_mouse_wanted(void) { return 0; }
__attribute__((weak)) uint32_t dm_joy_npad(int player, int side) { (void)side; return player <= 0 ? 0x20u : (uint32_t)player; }
__attribute__((weak)) void dm_input_peek(uint64_t *buttons, int32_t axes[4]) {
    if (buttons) *buttons = 0;
    if (axes) axes[0] = axes[1] = axes[2] = axes[3] = 0;
}
__attribute__((weak)) void *dm_game_menu(void) { return NULL; }
__attribute__((weak)) bool dm_show_launcher(void *view_controller, void (*done)(void)) { (void)view_controller; (void)done; return false; }
__attribute__((weak)) unsigned dm_account_users_reload(void) { return 1u; }
__attribute__((weak)) int dm_account_parse_user_env(const char *value) {
    if (!value || value[0] < '1' || value[0] > '8' || value[1]) return -1;
    return value[0] - '1';
}
__attribute__((weak)) void front_ios_boot(void) { }
__attribute__((weak)) int front_ios_boot_ok(void) { return 0; }   /* sin main.m de nxnative: ningún juego montado aún */
__attribute__((weak)) const char *front_ios_boot_message(void) { return NULL; }
#include <stdarg.h>
#include <stdio.h>
__attribute__((weak)) void dm_log(const char *fmt, ...) {
    if (!fmt) return;
    va_list ap; va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}
__attribute__((weak)) int dm_vi_docked_res(int *w, int *h) { (void)w; (void)h; return 0; }
__attribute__((weak)) void dm_audio_device_changed(void) { }
/* Tanda 28: audio_input.c lo llama al cambiar la ruta de entrada; su
 * definición nxnative vive en su hle_audren.c (no compilado: entra el
 * de Peanuts, donde las notificaciones de dispositivo se atan y nunca
 * se señalan). Débil no-op = comportamiento exacto de Peanuts. */
__attribute__((weak)) void dm_audio_input_device_changed(void) { }
__attribute__((weak)) void dm_haptics_set_enabled(int on) { (void)on; }
__attribute__((weak)) int dm_oe_request_exit(void (*done)(void)) { (void)done; return 0; }
__attribute__((weak)) int dm_net_dup_native(int fd, uint64_t *generation) { (void)fd; if (generation) *generation = 0; return -1; }
__attribute__((weak)) int dm_net_close_generation(int fd, uint64_t generation) { (void)fd; (void)generation; return -1; }
/* Tanda 22: dm.h de nxnative sin equivalente en Peanuts. El host
 * genérico sirve un solo programa: count 1 y by_program nunca se
 * llama (nvn_mtl.m lo guarda tras count > 1). */
__attribute__((weak)) void dm_fstep_settle(void) { }
typedef struct dm_game_s { const char *id; } dm_game_t;
__attribute__((weak)) const dm_game_t *dm_game_by_program(int index) { (void)index; return NULL; }
__attribute__((weak)) int dm_game_program_count(void) { return 1; }
__attribute__((weak)) const char *front_ios_device_check(void) { return NULL; }
__attribute__((weak)) bool front_ios_hud_enabled_from_saved_choice(void) { return false; }

/* Tanda 32 (CI #73, enlazador): servicios que el backend Metal y el
 * HLE de Peanuts esperan de piezas no compiladas aquí. Cada uno con
 * la semántica veraz de este diseño, no un stub que mienta. */
#include <stdatomic.h>

/* Cola nxnative (nvn_queue.inc): no hay scheduler aquí, el submit de
 * Peanuts es síncrono; publicar el evento es la escritura atómica con
 * fence del original, sin latch de colas aparcadas porque no existen.
 * gpu_progress solo podaba esa cola: nada que podar. */
void nvn_event_publish_gpu(volatile uint32_t *word, unsigned mode, uint32_t value, uint64_t fence) {
    (void)fence;
    if (!word) return;
    if (mode == 1) atomic_fetch_add_explicit((_Atomic uint32_t *)word, value, memory_order_release);
    else atomic_store_explicit((_Atomic uint32_t *)word, value, memory_order_release);
    atomic_thread_fence(memory_order_seq_cst);
}
void nvn_queue_gpu_progress(void) { }

/* Memoria guest en ficheros (DM_GUEST_FILE de nxnative): aquí la
 * reserva es anónima, así que 0 es la verdad y salta el mlock previo
 * de buffers compartidos. La subida de prewarm es de nxnative (Swift
 * no compilado): no-op, no se envía nada a terceros. */
int dm_guest_file_active(void) { return 0; }
void dm_prewarm_upload_schedule(void) { }

/* Orden GOB Switch 2: Peanuts lo guarda en este global (nvn_device.c
 * lo escribe desde dm_sdk_ounce) y su deswizzle lo leía; el de Apple
 * lee gob_order por textura. El global existe para el llamante; la
 * traducción del campo va en nvn_texture.c. */
int nvn_gob_switch2;

/* Familia vk_android (backend Vulkan de Android, no compilado):
 * - tex_follow modo 1: Metal ya tiene el mecanismo equivalente
 *   (registro ft + chequeo GPU-owned); 0 lo apagaría.
 * - panel_tick identidad: el periodo ya es nominal en iOS y el
 *   vsync real lo hace el display link de Metal (fallback Android).
 * - contadores a cero y líneas de log no-op: solo diagnóstico.
 * - tf_ctl_note no-op: Metal saca el layout de transform feedback
 *   de los metadatos de la librería de shaders; nadie consume la nota.
 * - GL textura: la imagen se comparte tal cual (la capa GL ya dibuja
 *   sobre MTLTexture): desc lee la MTLTexture del nombre GL y
 *   TextureInitialize la adopta por gpb_tex_init_gl/mtl_tex_init_gl.
 *   bind/release no tienen nada que soltar: la imagen vive en la tabla
 *   de seriales y la suelta gpb_tex_release.
 * - GL sync real sobre la capa GL de Apple compilada (hle_gl.m):
 *   el handle es el serial del evento compartido codificado +1
 *   (0 = fallo, como espera nvn_sync.c). */
int nvn_tex_follow(void) { return 1; }
void nvn_tex_follow_counts(uint64_t *c) { if (c) memset(c, 0, 9 * sizeof *c); }   /* NVN_TF_N */
void vka_tex_follow_line(unsigned long long frame) { (void)frame; }
void vka_panel_line(unsigned long long frame, const double *iv_ms, unsigned n, uint64_t nominal_ns, uint64_t tick_ns) {
    (void)frame; (void)iv_ms; (void)n; (void)nominal_ns; (void)tick_ns;
}
uint64_t vka_panel_tick(uint64_t period_ns) { return period_ns; }
void nvn_tf_ctl_note(const uint8_t key[8], const void *control) { (void)key; (void)control; }
#import <Metal/Metal.h>
/* nvn_texdesc (nvn_tex.h) sin incluirlo: esta TU no puede ver los
 * headers NVN de Peanuts y nxnative a la vez. Layout comprobado. */
typedef struct { int target, format, flags, samples;
                 uint32_t width, height, depth, levels, stride; int pkg_block_h; } esp_texdesc;
_Static_assert(sizeof(esp_texdesc) == 40, "nvn_texdesc != 40");
__attribute__((weak)) void *dm_gl_retain_texture_2d(uint32_t name);
int nvn_gl_tex_desc(uint32_t name, void *d) {
    if (!name || !d || !dm_gl_retain_texture_2d) return 0;
    @autoreleasepool {
        id<MTLTexture> tex = (__bridge_transfer id<MTLTexture>)dm_gl_retain_texture_2d(name);
        if (!tex) return 0;
        int format;
        switch (tex.pixelFormat) {   /* los mismos que mtl_tex_init_gl adopta */
            case MTLPixelFormatRGBA8Unorm: format = 0x25; break;       /* NVN_FORMAT_RGBA8 */
            case MTLPixelFormatRGBA8Unorm_sRGB: format = 0x38; break;  /* NVN_FORMAT_RGBA8_SRGB */
            case MTLPixelFormatR8Unorm: format = 0x1; break;           /* NVN_FORMAT_R8 */
            case MTLPixelFormatRG8Unorm: format = 0xD; break;          /* NVN_FORMAT_RG8 */
            default: return 0;
        }
        esp_texdesc *o = d;
        memset(o, 0, sizeof *o);   /* flags/pkg_block_h quedaban con basura del llamante */
        o->target = 0x1;   /* NVN_TEXTURE_TARGET_2D */
        o->format = format;
        o->width = (uint32_t)tex.width; o->height = (uint32_t)tex.height;
        o->depth = 1; o->levels = (uint32_t)tex.mipmapLevelCount;
        o->samples = 0; o->stride = 0;
        return 1;
    }
}
void nvn_gl_tex_bind(uint64_t serial, uint32_t name) { (void)serial; (void)name; }
void nvn_gl_tex_release(uint64_t serial) { (void)serial; }

void *dm_gl_sync_publish(uint64_t serial, int from_nvn);
int dm_gl_sync_serial(const void *sync, uint64_t *serial, int *from_nvn);
int dm_gl_wait_serial(uint64_t serial, uint64_t timeout_ns);
uint64_t nvn_gl_sync_from_gl(const void *glsync) {
    uint64_t serial; int from_nvn;
    if (!glsync || !dm_gl_sync_serial(glsync, &serial, &from_nvn)) return 0;
    return serial + 1;
}
int nvn_gl_sync_wait(uint64_t h, uint64_t timeout_ns) {
    if (!h) return 0;
    uint64_t serial = h - 1;
    if (timeout_ns == UINT64_MAX) {   /* QueueWaitSync: esperar de verdad, en tramos */
        /* Sin tope por semántica, pero no en silencio: si el serial
         * nunca se señala (cola GL muerta), esto cuelga bajo
         * g_sub_mu y el log debe decir dónde. */
        for (int tramos = 0; !dm_gl_wait_serial(serial, 1000000000ull); tramos++)
            if (tramos == 9 || (tramos > 9 && tramos % 30 == 0))
                dm_log("[RED] espera GL sin fin: serial %llu lleva %d s sin señalarse (bajo g_sub_mu)",
                       (unsigned long long)serial, tramos + 1);
        return 1;
    }
    return dm_gl_wait_serial(serial, timeout_ns);
}
void nvn_gl_sync_free(uint64_t h) { (void)h; }   /* el handle es un serial codificado: nada que liberar */
uint64_t nvn_gl_sync_to_gl(uint64_t fence, uint32_t fenced) {
    (void)fenced;
    return (uint64_t)(uintptr_t)dm_gl_sync_publish(fence, 1);
}

// Latent undefineds the archive dead-strip hid (tanda 32 sweep; their callers are compiled but were not pulled into the app link yet):
// DM_CTL "env" lines (hle_hid.c) and the live-control switches
// (tanda 39, CI #108): upstream defines vka_env_gen / vka_env_str /
// nxhost_env_str in vk_android/vka_ctl.c, which is not compiled here
// (Vulkan/Android replay), so probe.o and hle_mod.o carried three
// undefineds once force_load retained them; their weak declarations
// do not save the link on Mach-O (weak is not weak_import in Darwin).
// Real definitions with vka_ctl.c/vka_ctlenv.h semantics: an override
// table (64 switches, key < 64, value < 256; "env KEY=" clears and
// reads as unset) read before the process environment, generation
// starting at 1 and bumped on every applied line so cached readers
// (probe.c live_env/devtools/drs_clamp, mod env_str) re-read.
// Deviations, both declared: lines apply at once on the control
// thread instead of at the next frame boundary under a submit lock
// (the Metal backend has no vka_ctl_sub hook yet), and the value also
// goes to the process environment so DM_* readers that re-read
// getenv see it (upstream avoids setenv for Bionic's environ race;
// here that was already the shipped behaviour). Online keys never
// reach here (hle_hid.c refuses them first).
#include <pthread.h>
_Atomic uint32_t vka_env_gen = 1;   // 1: zeroed caches read their switch on the first call (vka_ctl.c)
__attribute__((visibility("default"))) void nxhost_env_changed(void) { atomic_fetch_add(&vka_env_gen, 1); }
enum { PN_CTLENV_N = 64, PN_CTLENV_KEY = 64, PN_CTLENV_VAL = 256 };
static struct { char key[PN_CTLENV_KEY]; char val[PN_CTLENV_VAL]; int set; } g_ctl_ovr[PN_CTLENV_N];
static int g_ctl_novr;
static pthread_mutex_t g_ctl_mu = PTHREAD_MUTEX_INITIALIZER;
static int pn_ctl_env_get(const char *key, char *out, size_t n) {   // 1 = set and not empty (vka_ctlenv_get)
    if (!key) return 0;
    pthread_mutex_lock(&g_ctl_mu);
    const char *v = NULL; int found = 0;
    for (int i = 0; i < g_ctl_novr; i++)
        if (!strcmp(g_ctl_ovr[i].key, key)) { found = 1; v = g_ctl_ovr[i].set ? g_ctl_ovr[i].val : NULL; break; }
    if (!found) v = getenv(key);
    int r = v && *v; if (r && out && n) snprintf(out, n, "%s", v);
    pthread_mutex_unlock(&g_ctl_mu);
    return r;
}
int vka_env_str(const char *key, char *out, size_t n) { return pn_ctl_env_get(key, out, n); }
__attribute__((visibility("default"))) int nxhost_env_str(const char *key, char *out, size_t n) { return pn_ctl_env_get(key, out, n); }
void dm_gfx_ctl_env(const char *key, const char *val) {
    if (!key || !*key || strlen(key) >= PN_CTLENV_KEY || !val || strlen(val) >= PN_CTLENV_VAL) {
        dm_log("[RED] DM_CTL: env %s: key or value too long", key ? key : "");
        return;
    }
    /* r83: una clave con espacios o '=' (la línea DM_CTL se parte en
     * el primer '=', pero "env  KEY =v" deja los espacios) se guardaba
     * en la tabla bajo ese nombre inusable y setenv fallaba sin
     * mirarse: el interruptor parecía aplicado (gen subía) y ningún
     * lector lo veía. Misma validación que el env.txt del arranque. */
    for (const char *c = key; *c; c++)
        if (!((*c >= 'A' && *c <= 'Z') || (*c >= 'a' && *c <= 'z') ||
              (*c >= '0' && *c <= '9') || *c == '_')) {
            dm_log("[RED] DM_CTL: env %s: invalid key, dropped", key);
            return;
        }
    pthread_mutex_lock(&g_ctl_mu);
    int i = 0; while (i < g_ctl_novr && strcmp(g_ctl_ovr[i].key, key)) i++;
    if (i == PN_CTLENV_N) {
        pthread_mutex_unlock(&g_ctl_mu);
        dm_log("[RED] DM_CTL: env %s dropped: %d switches set live already", key, PN_CTLENV_N);
        return;
    }
    if (i == g_ctl_novr) g_ctl_novr++;
    snprintf(g_ctl_ovr[i].key, PN_CTLENV_KEY, "%s", key);
    snprintf(g_ctl_ovr[i].val, PN_CTLENV_VAL, "%s", val);
    g_ctl_ovr[i].set = val[0] != 0;
    /* "env KEY=" limpia: unsetenv, no setenv a vacío (getenv
     * distinguía "" de no fijado y los lectores que miran NULL
     * veían la clave puesta). Dentro del mutex: fuera, dos líneas
     * DM_CTL corrían setenv contra el getenv de pn_ctl_env_get. */
    if ((val[0] ? setenv(key, val, 1) : unsetenv(key)) != 0)
        dm_log("[RED] DM_CTL: env %s: setenv failed, override table only", key);
    pthread_mutex_unlock(&g_ctl_mu);
    atomic_fetch_add(&vka_env_gen, 1);
}
// DM_CTL "capture"/"screenshot"/"stats" were the Vulkan replay's (vka_ctl.c): not handled here, and said so instead of falling into the key parser.
int dm_gfx_ctl(const char *line) {
    if (!line) return 0;
    if (!strncmp(line, "capture", 7) || !strncmp(line, "screenshot", 10) || !strcmp(line, "stats")) {
        dm_log("[RED] DM_CTL: %s is the Vulkan backend's line; the Metal backend does not take it", line);
        return 1;
    }
    return 0;
}
// vi vsync rate (nvn_mtl.m mtl_link_wait_vsync): 90/120 while a 90/120 fps mode holds.
// The launcher sets DM_VSYNC_HZ=120 with DM_PRESENT_HZ=120 for a 120 fps
// mode (Android fpsModeEnv), and hle_sdk16.c already ticks the vsync
// event at DM_VSYNC_HZ; mirror it here so the display-link wait counts
// the same tick. Anything else is the console's 60.
int nvn_vsync_hz(void) {
    const char *e = getenv("DM_VSYNC_HZ");
    if (!e || !*e) return 60;
    char *fin = NULL; long v = strtol(e, &fin, 10);
    /* 90 también (r22): el límite de 90 fps emite DM_VSYNC_HZ=90 y
     * devolver 60 hacía que la espera del display link contara un
     * tick distinto del evento vi, que sí va a 90 (hle_sdk16.c). */
    return fin && *fin == '\0' && (v == 90 || v == 120) ? (int)v : 60;
}
// The mod hook's viewport adjust (hle_mod.c host table): thread-local, reset by the draw that reads it; the Metal draw does not read it yet.
typedef struct { int on; float fx, fy, kx, ky; } dm_mod_vp_adjust_t;
static _Thread_local dm_mod_vp_adjust_t g_vp_adjust;
dm_mod_vp_adjust_t *vka_vp_adjust_get(void) { return &g_vp_adjust; }
// The mod host table's frame and vertex hook (hle_mod.c): both lived in
// vk_android (vka_exec.c/vka_draw.c), which is not compiled here, so
// hle_mod.o carried two undefineds the archive dead-strip hid until
// ArranqueHost pulled the engine in (tanda 36 link sweep). Truthful
// Metal equivalents: the frame is the host's presented-frame count
// (dm_guest_frame, hle_os.c: it grows by one a frame, as the table
// promises), and the hook storage is real -- host_vertex_hook in
// hle_mod.c sets it and refuses a second -- but the Metal draw path
// does not call it yet, like vka_vp_adjust_get above: a mod that sets
// it is accepted and simply never invoked, never lied to about draws.
uint64_t dm_guest_frame(void);
uint64_t vka_frame(void) { return dm_guest_frame(); }
typedef void (*dm_mod_vertex_hook_t)(uint64_t vs, uint64_t vb, uint32_t stride, uint64_t ib, int itype, int32_t bv, int32_t first, int32_t count, float vpw, float vph);
dm_mod_vertex_hook_t vka_vertex_hook;
