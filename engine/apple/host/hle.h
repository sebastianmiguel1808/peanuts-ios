/* Forward al host de Peanuts: el árbol apple espera dm/host, aquí el host es peanuts/host. */
#pragma once
#include "../../peanuts/host/hle.h"
/* Tanda 12: declaraciones de nxnative que la mitad Apple usa y el hle.h de
 * Peanuts no trae; definiciones débiles en front_adaptador.m. */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
__attribute__((format(printf, 1, 2))) void dm_log(const char *fmt, ...);
static inline int dm_control_read(off_t off, void *out, size_t len, char *path_out, size_t path_cap) {
    (void)off; (void)out; (void)len;
    if (path_out && path_cap) path_out[0] = 0;
    return -1;   /* sin control data de nxnative: el llamante pone ceros */
}
int dm_vi_docked_res(int *w, int *h);
void dm_audio_device_changed(void);
int dm_audio_muted(void);   /* hle_audio.c (tanda 22: front_ios.m lo llama) */
int dm_audio_route(void);   /* hle_audio.c */
void dm_haptics_set_enabled(int on);
int dm_oe_request_exit(void (*done)(void));
/* Tanda 23: front_ios.m/hle_movie.c llaman estos sin declaración
 * alcanzable (definiciones en hle_audio.c/hle_thread.c). */
void dm_audio_mute_set(int on);
void dm_audio_route_changed(void);
#include <pthread.h>
void dm_host_lock(pthread_mutex_t *m);
/* Tanda 19: registration.h de nxnative no viaja; hle_gl.m/hle_vk.m usan
 * DM_REGISTER y getsectiondata(DM_HOST_IMAGE, ...) sin que nadie los
 * definiera (fallo latente: aún no compilaban en CI #34). Mismo diseño
 * que el original: sección __DATA,<sect> recogida por el enlazador, y
 * la imagen propia vía __dso_handle (en LiveContainer el ejecutable
 * anfitrión no lleva nuestras secciones; _mh_execute_header apuntaría
 * a él). */
#include <mach-o/getsect.h>
#define DM_REGISTER(sect, type, name, ...) \
    __attribute__((used, section("__DATA," sect), aligned(_Alignof(type)), no_sanitize("address"))) \
    static const type name = __VA_ARGS__
extern const struct mach_header_64 __dso_handle;
#define DM_HOST_IMAGE (&__dso_handle)
/* Tanda 26 (CI #57): guest arm32 no existe en este port. Peanuts es
 * Switch 1 solo y su guest es arm64; el runtime arm32 de nxnative
 * (arm32.h/hle_arm32.c) quedó excluido en la tanda 5 y no viaja.
 * hle_movie.c/hle_audio.c de la mitad Apple traen la rama arm32 de
 * nxnative (g_is_arm32, arm32_call/ptr/addr/...): 20 errores en CI
 * y más tras el límite de errores. El propio arm32.h de nxnative ya
 * trae defaults débiles no-op cuando DM_ARM32_IMPL no está definido;
 * aquí g_is_arm32 es constante 0 en compilación, así la rama muerta
 * desaparece entera y no queda ningún símbolo arm32 que enlazar. La
 * ruta arm64 queda intacta: cada uso arm32 va tras g_is_arm32
 * (if/ternario/&&), verificado uso a uso. Firmas idénticas a
 * arm32.h; arm32_ctx_t solo necesita r[] (la rama muerta toca
 * r[13]). Va en este forwarder y no en apple/host/dm.h porque
 * hle_movie.c/hle_audio.c incluyen "hle.h" de su carpeta y el
 * dm.h que alcanza peanuts/host/hle.h es el de peanuts/host. */
enum { g_is_arm32 = 0 };
#define g_guest32_base ((uint8_t *)0)
typedef struct arm32_ctx { uint32_t r[16]; } arm32_ctx_t;
static inline arm32_ctx_t *arm32_thread_ctx(void) { return NULL; }
static inline uint32_t arm32_alloc_aux(size_t size, size_t align) { (void)size; (void)align; return 0; }
static inline uint32_t arm32_dup_str(const char *s) { (void)s; return 0; }
static inline uint32_t arm32_call(uint32_t fn, uint32_t r0, uint32_t r1, uint32_t r2, uint32_t r3) {
    (void)fn; (void)r0; (void)r1; (void)r2; (void)r3; return 0;
}
static inline uint32_t arm32_call6(uint32_t fn, uint32_t r0, uint32_t r1, uint32_t r2, uint32_t r3, uint32_t s0, uint32_t s1) {
    (void)fn; (void)r0; (void)r1; (void)r2; (void)r3; (void)s0; (void)s1; return 0;
}
static inline void *arm32_ptr(uint32_t addr32) { (void)addr32; return NULL; }
static inline uint32_t arm32_addr(const void *host_ptr) { (void)host_ptr; return 0; }
/* Tanda 28 (CI #62): aout_buf y DM_AUDIO_SINK_CHANNELS viven en el
 * hle.h de nxnative; el de Peanuts no los trae (su hle_audio.c usa
 * un gbuf privado de 24 B y no compila aquí: entra el Apple).
 * aout_buf es el AudioOutBuffer del SDK tal cual (40 B: next, data
 * +0x08, buffer_size +0x10, data_size +0x18, data_offset +0x20);
 * las funciones descriptoras corren en el SDK del juego y escriben
 * esos offsets, así que el host lee el mismo layout. Los bloques
 * internos del renderer de Peanuts (hle_audren.c/hle_audren_svc.c)
 * pasan a este layout en esta tanda: con el gbuf de 24 B el Apple
 * leería cap como puntero. DM_AUDIO_SINK_CHANNELS = 8 es el bloque
 * DeviceSink de nxnative (6 canales + fold estéreo); el renderer de
 * Peanuts abre dm_pcmout_open(2) estéreo como en el original y no
 * usa el sink, pero hle_audio.c lo compila entero. */
typedef struct { void *next; void *ptr; uint64_t cap, size, offset; } aout_buf;
_Static_assert(sizeof(aout_buf) == 40 && offsetof(aout_buf, ptr) == 0x08 && offsetof(aout_buf, cap) == 0x10 && offsetof(aout_buf, size) == 0x18 && offsetof(aout_buf, offset) == 0x20,
               "nn::audio::AudioOutBuffer layout");
enum { DM_AUDIO_SINK_CHANNELS = 8 };
int dm_audio_output_channels(void);   /* hle_audio.c */
void dm_audio_pause(int on);          /* hle_audio.c */
void *dm_pcmout_open(int ch);
void *dm_pcmout_open_sink(void);
void dm_pcmout_wait(void *k, int ms);
void dm_pcmout_start(void *k);
void dm_pcmout_close(void *k);
int dm_pcmout_append(void *k, void *b);
void *dm_pcmout_released(void *k);
/* Tanda 29 (CI #66): hle_destroy_system_event es del dm.h de
 * nxnative (dm.h:280); el de Peanuts no lo trae y apple hle_audio.c
 * lo llama al cerrar el InputStream (ReleaseStreamDataEvent ->
 * DestroySystemEvent). Definición real en peanuts/host/hle_thread.c:
 * ejecuta el DestroySystemEvent del SDK del juego en hilo guest,
 * que cierra los handles y desvincula. Declarado también en el
 * forwarder dm.h, como dm_log. */
void hle_destroy_system_event(void *g);
