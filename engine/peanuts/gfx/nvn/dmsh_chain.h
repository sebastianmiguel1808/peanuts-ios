// Una sola cadena DMSH_CHAIN en este port: la del backend Apple/Metal
// (engine/apple/gfx/nvn/dmsh_chain.h, a0c0ae340c91), que es la que
// nvn_mtl.m exige a la librería de shaders b-<V>/. La copia de
// Peanuts traía otra (077302b21a05, de su packer Vulkan): con dos
// cadenas el host de Peanuts (host/main.c, único que incluye este
// archivo) anunciaba una versión que el backend Metal nunca acepta.
// Este archivo solo reenvía al del backend; no definas DMSH_CHAIN
// aquí. Al regenerar la cadena se toca solo el archivo de apple.
#include "../../../apple/gfx/nvn/dmsh_chain.h"
