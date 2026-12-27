/* Host genérico (nxhost_add_generic): perfil en runtime, sin header por título. */
#pragma once
#include "../peanuts/peanuts/profile/game_profile_generic.h"
/* Upscaler (nvn_mtl.m up_mfx_*): el perfil genérico de Peanuts no trae
 * upscaler_keys/upscaler_n (son del game_profile.h de nxnative, cuyo
 * perfil por defecto es "" y 0). Sin claves compiladas por título, las
 * claves en runtime siguen entrando por DM_NVN_SHMAP (#NDSR@0x). */
#ifndef DM_GAME_UPSCALER_KEYS
#define DM_GAME_UPSCALER_KEYS ""
#endif
#ifndef DM_GAME_UPSCALER_N
#define DM_GAME_UPSCALER_N 0
#endif
#ifndef DM_GAME_INVALIDATE_WAIT
#define DM_GAME_INVALIDATE_WAIT 0   /* nvn_queue.inc (sin compilar hoy): off por defecto en el original, DM_NVN_INVALIDATE_WAIT manda */
#endif
