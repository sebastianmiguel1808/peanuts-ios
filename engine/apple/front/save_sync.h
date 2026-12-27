/* Forward al host de Peanuts (tanda 17): este archivo era copia del
 * save_sync.h de nxnative y front_ios.m lo incluía desde su propia carpeta,
 * con deriva latente frente al núcleo de Peanuts (ss_meta con campo bytes,
 * ss_way con SS_ASK, save_sync_mount devolviendo int, front_save_sync_*
 * de 3 argumentos). La ABI real es la de Peanuts; una sola declaración. */
#pragma once
#include "../../peanuts/host/save_sync.h"
