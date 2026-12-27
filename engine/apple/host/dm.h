/* Forward al host de Peanuts: el árbol apple espera dm/host, aquí el host es peanuts/host. */
#pragma once
#include <stdint.h>   /* tanda 38: autosuficiente antes del forward */
#include "../../peanuts/host/dm.h"
/* Tanda 22 (CI #43): declaraciones del dm.h de nxnative que la mitad
 * Apple usa y el dm.h de Peanuts no trae. dm_log estaba solo en
 * apple/host/hle.h y nvn_owner.m/nvn_mtl.m incluyen este dm.h por
 * ruta relativa, sin alcanzarlo: 19 errores. Aquí quedan visibles
 * para toda la mitad Apple; definiciones débiles en
 * front_adaptador.m (dm_gfx_capture_next la define nvn_mtl.m). */
#include <stdint.h>
__attribute__((format(printf, 1, 2))) void dm_log(const char *fmt, ...);
void dm_fstep_settle(void);
uint64_t dm_gfx_capture_next(void (*cb)(void *cgimage, void *ctx), void *ctx);
/* game_profile.h de nxnative no viaja: el host genérico de Peanuts
 * sirve un solo programa (profile_rt/g_profile). Solo se lee ->id
 * (nvn_mtl.m, tablas hermanas multi-programa). */
typedef struct dm_game_s { const char *id; } dm_game_t;
const dm_game_t *dm_game_by_program(int index);
int dm_game_program_count(void);
/* Tanda 23 (CI #47): guest_ns_at_host_time es del dm.h de nxnative
 * (dm.h:250); el de Peanuts no lo trae y nvn_mtl.m lo usa antes de
 * su definición débil. Definición fuerte en peanuts/host/hle_os.c,
 * idéntica a la de nxnative. getpagesize: _XOPEN_SOURCE=700 lo
 * esconde en unistd.h; nvn_mtl.m incluye este dm.h tras los headers
 * gfx, que lo declaran por su cuenta. */
uint64_t guest_ns_at_host_time(uint64_t host_ns);
int guest_clock_pinned(void);
int getpagesize(void);
/* Tanda 23: front_ios.m llama dm_gfx_capture_cancel/dm_movie_active
 * (dm.h de nxnative:383/257) sin declaración alcanzable. */
void dm_gfx_capture_cancel(uint64_t id);
void dm_movie_active(int active);
/* Tanda 29 (CI #66): ver apple/host/hle.h. */
void hle_destroy_system_event(void *g);
