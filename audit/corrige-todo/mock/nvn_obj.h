/* Mock mínimo de nvn_obj.h para prueba-shim.c: solo los tipos que el
 * shim toca, con los layouts que sus static_asserts exigen. */
#pragma once
#include <stddef.h>
#include <stdint.h>
typedef struct { uint32_t op, size; } op_hdr;
typedef struct { int target, format, flags, samples; uint32_t width, height, depth, levels, stride; int pkg_block_h; } nvn_texdesc;
typedef struct { uint64_t size, layer_size; uint32_t align, layers, bpb; unsigned tileH, tileD; } nvn_texlayout;
typedef struct { void *dev; nvn_texdesc d; void *pool; int64_t off; uint8_t rest[0x80 - 8 - sizeof(nvn_texdesc) - 8 - 8]; } tex_t;
_Static_assert(sizeof(tex_t) == 0x80, "tex_t mock");
typedef struct { uint64_t a, b; } view_t;
typedef struct { uint8_t b[40]; } samp_par;
typedef struct { uint32_t nstage, pad; uint64_t sd[4]; } prog_t;
typedef struct { uint32_t magic, fenced; uint64_t fence; } sync_t;
typedef struct { int32_t xoffset, yoffset, zoffset, width, height, depth; } NVNcopyRegion;
