/* Forward: el front iOS (DmGamepad.m) usa el dm_input.h de nxnative
   (DM_BTN_GL/GR, dm_pad_letters, dm_players_reported); sin este archivo
   ganaba el de peanuts/host por orden de búsqueda y no compilaba. */
#pragma once
#include <stdint.h>   /* tanda 38 (CI #106): autosuficiente */
#include "../host/dm_input.h"
