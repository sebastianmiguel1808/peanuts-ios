/* Guest Vulkan en iOS: en Android vka_guest_import da una tabla de
 * despacho separada según el perfil verificado (vk_android); en Apple
 * los vk* del juego se enlazan por la tabla swhle de hle_vk.m
 * (DM_REGISTER), así que aquí no hay despacho separado que dar y
 * resolve_import cae a hle_find, que es donde viven. GPL-3.0. */
#include <stddef.h>
void *vka_guest_import(const char *name) { (void)name; return NULL; }
int vka_guest_enabled(void) { return 0; }
