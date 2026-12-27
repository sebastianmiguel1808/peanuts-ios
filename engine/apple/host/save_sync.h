/* Forward al host de Peanuts: el árbol apple espera dm/host, aquí el host es
 * peanuts/host. Sin este forwarder, el orden de HEADER_SEARCH_PATHS hacía que
 * save_sync_apple.m incluyera el save_sync.h de Peanuts esperando el de
 * nxnative (ss_cloud_id/ss_fetch_copy/SS_STORE_ERR, ABI de 3 argumentos),
 * cuando el núcleo de Peanuts usa la ABI de 2 argumentos de su propio header
 * (tanda 17). El forwarder en la propia carpeta gana siempre y deja la ABI
 * única y explícita. */
#pragma once
#include "../../peanuts/host/save_sync.h"
