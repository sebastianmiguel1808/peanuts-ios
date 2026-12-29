// OpenGL → Metal layer for games that render with OpenGL through EGL (Digimon Story Cyber Sleuth: Complete Edition: Media.Vision's MVGL engine on NVIDIA's desktop GL 4.5 core
// driver, subsdk0, which the host does not load; Balatro: LÖVE 11.4 on SDL, the same driver). main imports the EGL functions, which bind to the ones here through the host's import
// table (hle.h swhle). GL functions use that same table for direct imports and eglGetProcAddress (a glad loader asks for 2,956 names; Digimon's code calls 79 of them,
// LÖVE's about 150, counted with dm/tools/loader_census.py). Only those are implemented; every other loader name gets a null pointer (DM_GL_STUBS=1: a stub that reports its first call).
// LÖVE takes the core profile's paths (GL_CONTEXT_PROFILE_MASK): its vertex streams are persistently mapped buffers (glBufferStorage, glMapBufferRange) that fences
// (glFenceSync / glClientWaitSync) keep the CPU from rewriting while a frame reads them; with a compatibility profile it would draw from client memory, which Metal cannot.
// Model:
//   · one context, used from the thread that made it current; GL calls are encoded into Metal as they come: one MTLCommandBuffer per frame on this layer's own queue,
//     committed at eglSwapBuffers (signalling g_ev with its serial for the present path), a render encoder per stretch of draws into one framebuffer;
//   · rendering keeps GL's orientation: images are stored bottom row first, viewports are flipped (negative height), the winding is reversed, and the present flips the
//     window image (lower-left origin passed to mtl_present_ext); scissor rectangles and gl_FragCoord then need no change;
//   · the window surface is three textures registered with the NVN layer's present path (mtl_ext_tex), as the Vulkan layer's swapchain, plus a depth / stencil texture;
//   · buffers are shared MTLBuffers; glBufferData on a buffer the GPU may still read gets a new one (orphaning, as GL drivers do);
//   · textures are created on first use from the levels given so far (the game defines a texture level by level, and Metal needs the level count up front); an upload into a
//     texture the GPU may still read goes through a blit in command order, any other is a CPU write;
//   · shaders come from the offline library built by dm/gfx/tools/gl_shaders.py (<DM_MSL_DIR>/gl/): a shader is found by the hash of its source and its stage; its table row lists the
//     vertex inputs, the members of its default uniform block (glUniform* writes CPU copies, snapshotted into transient buffers) and its samplers. Each stage reads all its
//     resources through one argument buffer at buffer(0), independent of GL's binding numbers and Metal's 16 direct sampler slots. Mac capture uses the same compiler for missing stages.
//     glGetAttribLocation returns the Metal attribute index of the input, so the game's attribute index is the Metal one; vertex buffers are at slot 30 − index.
// Environment: DM_GL_LOG=1 logs object creation and the deletion of shaders and programs; DM_GL_CAPTURE=<dir> writes every shader source the game compiles (<key>.vert / <key>.frag, read by gl_shaders.py).
#include "../../host/hle.h"
#include "../nvn/nvn_mtl.h"
#include "../nvn/host_msl.h"
#include "gl_aliases.h"
#import <Metal/Metal.h>
#include <CommonCrypto/CommonDigest.h>
#include <TargetConditionals.h>
#include <mach/mach.h>
#include <math.h>
#include <stdatomic.h>
#include <time.h>
#if TARGET_OS_OSX
#include <crt_externs.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#endif

int mtl_fps_target(void);
int mtl_link_active(void); int mtl_link_wait_tick(int vsyncs, uint64_t timeout_ns);   // nvn_mtl.m
void dm_vi_layer_size(int *w, int *h);   // hle_vi.c: the size of the last sized vi::CreateLayer

#define GLOG(...) LOG("[gl] " __VA_ARGS__)
#define RED1(...) do { static int once_; if (!once_) { once_ = 1; LOG("[gl] [RED] " __VA_ARGS__); } } while (0)
static int g_log;
#define OLOG(...) do { if (g_log) GLOG(__VA_ARGS__); } while (0)

typedef uint32_t GLenum, GLuint, GLbitfield; typedef int32_t GLint, GLsizei; typedef float GLfloat; typedef double GLdouble; typedef char GLchar; typedef intptr_t GLsizeiptr, GLintptr;
typedef void *EGLDisplay, *EGLConfig, *EGLContext, *EGLSurface; typedef int32_t EGLint; typedef uint32_t EGLBoolean, EGLenum;

// GL: one GL function, registered in the host's import table for both direct imports and eglGetProcAddress. GLB: the same, run on the thread's big host stack
// (hle_bigstack.c, register arguments only) for the functions that call into Metal: a game thread's stack can be small. EGL uses the same import table and big-stack entry.
// GLboolean and other arguments narrower than 32 bits are taken as uint32_t and truncated here (hle.h: Switch callers do not extend them)
// Serialize entry to the GL encoder and select the calling thread's EGL state.
// Stack arguments use the guest ABI. GL_SPLIT_STACK names the few calls with
// arguments beyond x0–x7 that pack them before entering the big host stack.
static void gl_enter(void) __attribute__((used));
static void gl_leave(void) __attribute__((used));
static void gl_wait_begin(void);
static void gl_wait_end(void);
__asm__(
    ".text\n.p2align 2\n_dm_gl_call:\n"
    "    sub sp, sp, #0xf0\n"
    "    stp x29, x30, [sp, #0xe0]\n"
    "    add x29, sp, #0xe0\n"
    "    stp x0, x1, [sp, #0x40]\n"
    "    stp x2, x3, [sp, #0x50]\n"
    "    stp x4, x5, [sp, #0x60]\n"
    "    stp x6, x7, [sp, #0x70]\n"
    "    stp x8, x16, [sp, #0x80]\n"
    "    stp d0, d1, [sp, #0x90]\n"
    "    stp d2, d3, [sp, #0xa0]\n"
    "    stp d4, d5, [sp, #0xb0]\n"
    "    stp d6, d7, [sp, #0xc0]\n"
    "    cbz x17, 1f\n"
    "    add x9, sp, #0xf0\n"
    "    mov x10, sp\n"
    "2:  ldr x11, [x9], #8\n"
    "    str x11, [x10], #8\n"
    "    subs x17, x17, #8\n"
    "    b.ne 2b\n"
    "1:  bl _gl_enter\n"
    "    ldp x0, x1, [sp, #0x40]\n"
    "    ldp x2, x3, [sp, #0x50]\n"
    "    ldp x4, x5, [sp, #0x60]\n"
    "    ldp x6, x7, [sp, #0x70]\n"
    "    ldp x8, x16, [sp, #0x80]\n"
    "    ldp d0, d1, [sp, #0x90]\n"
    "    ldp d2, d3, [sp, #0xa0]\n"
    "    ldp d4, d5, [sp, #0xb0]\n"
    "    ldp d6, d7, [sp, #0xc0]\n"
    "    blr x16\n"
    "    str x0, [sp, #0x40]\n"
    "    str d0, [sp, #0x90]\n"
    "    bl _gl_leave\n"
    "    ldr x0, [sp, #0x40]\n"
    "    ldr d0, [sp, #0x90]\n"
    "    ldp x29, x30, [sp, #0xe0]\n"
    "    add sp, sp, #0xf0\n"
    "    ret\n");

#define GL_STRING_INNER(x) #x
#define GL_STRING(x) GL_STRING_INNER(x)
#define GL_GUARD(fn, stack)                                                                     \
    extern const char fn##_ctx[];                                                              \
    __asm__(".text\n.p2align 2\n_" #fn "_ctx:\n"                                             \
            "    adrp x16, _" #fn "@PAGE\n    add x16, x16, _" #fn "@PAGEOFF\n"                 \
            "    mov x17, #" GL_STRING(stack) "\n    b _dm_gl_call\n")
#define GL_SPLIT_STACK(name, ret, stack, ...)                                                    \
    static ret h_##name(__VA_ARGS__) __attribute__((used));                                     \
    GL_GUARD(h_##name, stack);                                                                 \
    DM_REGISTER("swhle", hle_ent, e_##name, {#name, (void *)h_##name##_ctx});                    \
    static ret h_##name(__VA_ARGS__)
#define GL(name, ret, ...) GL_SPLIT_STACK(name, ret, 0, __VA_ARGS__)
#define BIGSTUB_AS(entry, fn)                                                                  \
    extern const char entry[];                                                                \
    __asm__(".text\n.p2align 2\n.globl _" #entry "\n.private_extern _" #entry "\n_" #entry ":\n" \
            "    adrp x16, _" #fn "@PAGE\n    add x16, x16, _" #fn "@PAGEOFF\n"                 \
            "    b _dm_bigstack_enter\n")
#define BIGSTUB(fn) BIGSTUB_AS(fn##_bs, fn)
#define GLB(name, ret, ...)                                                                     \
    static ret h_##name(__VA_ARGS__) __attribute__((used));                                     \
    GL_GUARD(h_##name, 0);                                                                     \
    BIGSTUB_AS(h_##name##_bs, h_##name##_ctx);                                                   \
    DM_REGISTER("swhle", hle_ent, e_##name, {#name, (void *)h_##name##_bs});                     \
    static ret h_##name(__VA_ARGS__)
#define EGL(name, ret, ...) GLB(name, ret, __VA_ARGS__)

// ---------- GL enums ----------
enum {
    GL_NO_ERROR = 0, GL_INVALID_ENUM = 0x500, GL_INVALID_VALUE, GL_INVALID_OPERATION, GL_OUT_OF_MEMORY = 0x505,
    GL_POINTS = 0, GL_LINES, GL_LINE_LOOP, GL_LINE_STRIP, GL_TRIANGLES, GL_TRIANGLE_STRIP, GL_TRIANGLE_FAN, GL_QUADS,
    GL_NEVER = 0x200, GL_SRC_COLOR = 0x300, GL_ONE_MINUS_SRC_COLOR, GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_DST_ALPHA, GL_ONE_MINUS_DST_ALPHA, GL_DST_COLOR,
    GL_ONE_MINUS_DST_COLOR, GL_SRC_ALPHA_SATURATE,
    GL_FRONT = 0x404, GL_BACK = 0x405, GL_FRONT_AND_BACK = 0x408,
    GL_CULL_FACE = 0xb44, GL_DEPTH_TEST = 0xb71, GL_STENCIL_TEST = 0xb90, GL_VIEWPORT = 0xba2, GL_BLEND = 0xbe2, GL_SCISSOR_TEST = 0xc11,
    GL_UNPACK_ROW_LENGTH = 0xcf2, GL_UNPACK_ALIGNMENT = 0xcf5, GL_MAX_TEXTURE_SIZE = 0xd33, GL_INDEX_SHIFT = 0xd12, GL_INDEX_OFFSET = 0xd13,
    GL_TEXTURE_2D = 0xde1, GL_TEXTURE_BORDER_COLOR = 0x1004,
    GL_BYTE = 0x1400, GL_UNSIGNED_BYTE, GL_SHORT, GL_UNSIGNED_SHORT, GL_INT, GL_UNSIGNED_INT, GL_FLOAT, GL_HALF_FLOAT = 0x140b,
    GL_INVERT = 0x150a, GL_COLOR_INDEX = 0x1900, GL_STENCIL_INDEX = 0x1901, GL_DEPTH_COMPONENT = 0x1902, GL_RED = 0x1903, GL_GREEN, GL_BLUE, GL_ALPHA, GL_RGB, GL_RGBA,
    GL_LUMINANCE, GL_LUMINANCE_ALPHA,
    GL_KEEP = 0x1e00, GL_REPLACE, GL_INCR, GL_DECR, GL_VENDOR = 0x1f00, GL_RENDERER, GL_VERSION, GL_EXTENSIONS,
    GL_CLIP_DISTANCE0 = 0x3000, GL_MAX_CLIP_DISTANCES = 0xd32,
    GL_NEAREST = 0x2600, GL_LINEAR, GL_NEAREST_MIPMAP_NEAREST = 0x2700, GL_LINEAR_MIPMAP_NEAREST, GL_NEAREST_MIPMAP_LINEAR, GL_LINEAR_MIPMAP_LINEAR,
    GL_TEXTURE_MAG_FILTER = 0x2800, GL_TEXTURE_MIN_FILTER, GL_TEXTURE_WRAP_S, GL_TEXTURE_WRAP_T, GL_CLAMP = 0x2900, GL_REPEAT,
    GL_FUNC_ADD = 0x8006, GL_MIN, GL_MAX, GL_FUNC_SUBTRACT = 0x800a, GL_FUNC_REVERSE_SUBTRACT,
    GL_UNSIGNED_SHORT_4_4_4_4 = 0x8033, GL_UNSIGNED_SHORT_5_5_5_1, GL_POLYGON_OFFSET_FILL = 0x8037,
    GL_RGB8 = 0x8051, GL_RGBA4 = 0x8056, GL_RGB5_A1, GL_RGBA8, GL_RGB10_A2, GL_RGBA16 = 0x805b,
    GL_TEXTURE_WRAP_R = 0x8072, GL_COLOR_TABLE = 0x80d0, GL_BGRA = 0x80e1,
    GL_MAX_ELEMENTS_VERTICES = 0x80e8, GL_MAX_ELEMENTS_INDICES = 0x80e9,
    GL_CLAMP_TO_BORDER = 0x812d, GL_CLAMP_TO_EDGE = 0x812f, GL_TEXTURE_MIN_LOD = 0x813a, GL_TEXTURE_MAX_LOD, GL_TEXTURE_MAX_LEVEL = 0x813d,
    GL_GENERATE_MIPMAP = 0x8191,
    GL_DEPTH_COMPONENT16 = 0x81a5, GL_DEPTH_COMPONENT24, GL_DEPTH_COMPONENT32,
    GL_MAJOR_VERSION = 0x821b, GL_MINOR_VERSION, GL_NUM_EXTENSIONS, GL_RG = 0x8227, GL_RG_INTEGER, GL_R8, GL_RG8 = 0x822b, GL_RG16, GL_R16F, GL_R32F, GL_RG16F, GL_RG32F,
    GL_R16UI = 0x8234, GL_RG32UI = 0x823c, GL_RGBA32UI = 0x8d70, GL_RED_INTEGER = 0x8d94, GL_RGBA_INTEGER = 0x8d99, GL_INT_2_10_10_10_REV = 0x8d9f,
    GL_UNSIGNED_SHORT_5_6_5 = 0x8363, GL_UNSIGNED_INT_2_10_10_10_REV = 0x8368, GL_MIRRORED_REPEAT = 0x8370,
    GL_COMPRESSED_RGB_S3TC_DXT1 = 0x83f0, GL_COMPRESSED_RGBA_S3TC_DXT1, GL_COMPRESSED_RGBA_S3TC_DXT3, GL_COMPRESSED_RGBA_S3TC_DXT5,
    GL_TEXTURE0 = 0x84c0, GL_MAX_RENDERBUFFER_SIZE = 0x84e8, GL_DEPTH_STENCIL = 0x84f9, GL_UNSIGNED_INT_24_8 = 0x84fa, GL_MAX_TEXTURE_LOD_BIAS = 0x84fd,
    GL_TEXTURE_MAX_ANISOTROPY = 0x84fe, GL_MAX_TEXTURE_MAX_ANISOTROPY, GL_TEXTURE_LOD_BIAS = 0x8501,
    GL_INCR_WRAP = 0x8507, GL_DECR_WRAP, GL_TEXTURE_CUBE_MAP = 0x8513, GL_TEXTURE_CUBE_MAP_POSITIVE_X = 0x8515, GL_TEXTURE_CUBE_MAP_NEGATIVE_Z = 0x851a,
    GL_MAX_VERTEX_ATTRIBS = 0x8869, GL_MAX_TEXTURE_IMAGE_UNITS = 0x8872, GL_RGBA32F = 0x8814, GL_RGB32F, GL_RGBA16F = 0x881a, GL_RGB16F,
    GL_TEXTURE_COMPARE_MODE = 0x884c, GL_TEXTURE_COMPARE_FUNC,
    GL_ARRAY_BUFFER = 0x8892, GL_ELEMENT_ARRAY_BUFFER, GL_DEPTH24_STENCIL8 = 0x88f0, GL_UNIFORM_BUFFER = 0x8a11,
    GL_FRAGMENT_SHADER = 0x8b30, GL_VERTEX_SHADER, GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS = 0x8b4d, GL_SHADER_TYPE = 0x8b4f, GL_DELETE_STATUS = 0x8b80, GL_COMPILE_STATUS,
    GL_LINK_STATUS, GL_VALIDATE_STATUS, GL_INFO_LOG_LENGTH, GL_ATTACHED_SHADERS, GL_ACTIVE_UNIFORMS, GL_ACTIVE_UNIFORM_MAX_LENGTH, GL_SHADER_SOURCE_LENGTH,
    GL_ACTIVE_ATTRIBUTES, GL_ACTIVE_ATTRIBUTE_MAX_LENGTH, GL_SHADING_LANGUAGE_VERSION = 0x8b8c, GL_CURRENT_PROGRAM,
    GL_R11F_G11F_B10F = 0x8c3a, GL_UNSIGNED_INT_10F_11F_11F_REV = 0x8c3b, GL_SRGB8_ALPHA8 = 0x8c43,
    GL_TEXTURE_BUFFER = 0x8c2a, GL_MAX_TEXTURE_BUFFER_SIZE, GL_TEXTURE_BINDING_BUFFER,
    GL_SAMPLER_BUFFER = 0x8dc2, GL_UNSIGNED_INT_SAMPLER_2D = 0x8dd2,
    GL_COMPRESSED_SRGB_S3TC_DXT1 = 0x8c4c, GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT1, GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT3,
    GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT5, GL_DEPTH_COMPONENT32F = 0x8cac, GL_DEPTH32F_STENCIL8,
    GL_FRAMEBUFFER_BINDING = 0x8ca6, GL_RENDERBUFFER_BINDING, GL_COLOR_ATTACHMENT0 = 0x8ce0, GL_DEPTH_ATTACHMENT = 0x8d00, GL_STENCIL_ATTACHMENT = 0x8d20,
    GL_FRAMEBUFFER = 0x8d40, GL_RENDERBUFFER, GL_STENCIL_INDEX8 = 0x8d48, GL_RGB565 = 0x8d62, GL_MAX_SAMPLES = 0x8d57,
    GL_COMPRESSED_RED_RGTC1 = 0x8dbb, GL_COMPRESSED_SIGNED_RED_RGTC1, GL_COMPRESSED_RG_RGTC2, GL_COMPRESSED_SIGNED_RG_RGTC2,
    GL_SHADER_BINARY_FORMATS = 0x8df8, GL_NUM_SHADER_BINARY_FORMATS, GL_SHADER_COMPILER,
    GL_MAX_VERTEX_UNIFORM_VECTORS = 0x8dfb, GL_MAX_VARYING_VECTORS, GL_MAX_FRAGMENT_UNIFORM_VECTORS,
    GL_COMPRESSED_RGBA_BPTC_UNORM = 0x8e8c, GL_COMPRESSED_SRGB_ALPHA_BPTC_UNORM, GL_COMPRESSED_RGB_BPTC_SIGNED_FLOAT, GL_COMPRESSED_RGB_BPTC_UNSIGNED_FLOAT,
    GL_COMPRESSED_R11_EAC = 0x9270, GL_COMPRESSED_SIGNED_R11_EAC, GL_COMPRESSED_RG11_EAC, GL_COMPRESSED_SIGNED_RG11_EAC,
    GL_COMPRESSED_RGB8_ETC2, GL_COMPRESSED_SRGB8_ETC2, GL_COMPRESSED_RGB8_PUNCHTHROUGH_ALPHA1_ETC2, GL_COMPRESSED_SRGB8_PUNCHTHROUGH_ALPHA1_ETC2,
    GL_COMPRESSED_RGBA8_ETC2_EAC, GL_COMPRESSED_SRGB8_ALPHA8_ETC2_EAC,
    GL_COMPRESSED_RGBA_ASTC_4x4 = 0x93b0, GL_COMPRESSED_SRGB8_ALPHA8_ASTC_4x4 = 0x93d0,
    GL_DEPTH_STENCIL_ATTACHMENT = 0x821a,
    GL_BLEND_COLOR = 0x8005, GL_SAMPLE_MASK = 0x8e51, GL_MAX_SAMPLE_MASK_WORDS = 0x8e59,
    GL_QUERY_RESULT = 0x8866, GL_QUERY_RESULT_AVAILABLE, GL_SAMPLES_PASSED = 0x8914, GL_TIMESTAMP = 0x8e28,
    GL_READ_ONLY = 0x88b8, GL_WRITE_ONLY = 0x88b9, GL_READ_WRITE = 0x88ba,
    GL_PIXEL_PACK_BUFFER = 0x88eb, GL_PIXEL_UNPACK_BUFFER = 0x88ec, GL_PIXEL_PACK_BUFFER_BINDING = 0x88ed, GL_PIXEL_UNPACK_BUFFER_BINDING = 0x88ef,
    GL_GEOMETRY_SHADER = 0x8dd9,
    GL_ANY_SAMPLES_PASSED = 0x8c2f, GL_ANY_SAMPLES_PASSED_CONSERVATIVE = 0x8d6a,
    GL_CW = 0x900, GL_CCW, GL_POINT_SIZE = 0xb11, GL_POINT_SIZE_RANGE, GL_CULL_FACE_MODE = 0xb45, GL_FRONT_FACE, GL_SCISSOR_BOX = 0xc10, GL_PACK_ALIGNMENT = 0xd05,
    GL_MAX_VIEWPORT_DIMS = 0xd3a, GL_COLOR = 0x1800, GL_DEPTH, GL_STENCIL, GL_ZERO = 0, GL_ONE = 1,
    GL_TEXTURE_BINDING_3D = 0x806a, GL_TEXTURE_3D = 0x806f, GL_MAX_3D_TEXTURE_SIZE = 0x8073, GL_SAMPLE_BUFFERS = 0x80a8, GL_SAMPLES, GL_CONTEXT_FLAGS = 0x821e,
    GL_ALIASED_POINT_SIZE_RANGE = 0x846d, GL_TEXTURE_BINDING_CUBE_MAP = 0x8514, GL_MAX_CUBE_MAP_TEXTURE_SIZE = 0x851c, GL_MAX_DRAW_BUFFERS = 0x8824, GL_MAX_ARRAY_TEXTURE_LAYERS = 0x88ff,
    GL_FLOAT_VEC2 = 0x8b50, GL_FLOAT_VEC3, GL_FLOAT_VEC4, GL_INT_VEC2, GL_INT_VEC3, GL_INT_VEC4, GL_BOOL, GL_FLOAT_MAT2 = 0x8b5a, GL_FLOAT_MAT3, GL_FLOAT_MAT4, GL_SAMPLER_2D = 0x8b5e,
    GL_SAMPLER_3D, GL_SAMPLER_CUBE, GL_SAMPLER_2D_SHADOW = 0x8b62, GL_FLOAT_MAT2x3 = 0x8b65, GL_FLOAT_MAT2x4, GL_FLOAT_MAT3x2, GL_FLOAT_MAT3x4, GL_FLOAT_MAT4x2, GL_FLOAT_MAT4x3, GL_TEXTURE_2D_ARRAY = 0x8c1a, GL_TEXTURE_BINDING_2D_ARRAY = 0x8c1d,
    GL_READ_FRAMEBUFFER = 0x8ca8, GL_DRAW_FRAMEBUFFER, GL_READ_FRAMEBUFFER_BINDING, GL_RENDERBUFFER_SAMPLES, GL_FRAMEBUFFER_COMPLETE = 0x8cd5,
    GL_FRAMEBUFFER_INCOMPLETE_ATTACHMENT = 0x8cd6, GL_FRAMEBUFFER_INCOMPLETE_MISSING_ATTACHMENT = 0x8cd7, GL_FRAMEBUFFER_UNSUPPORTED = 0x8cdd,
    GL_MAX_COLOR_ATTACHMENTS = 0x8cdf, GL_FRAMEBUFFER_INCOMPLETE_MULTISAMPLE = 0x8d56,
    GL_RENDERBUFFER_WIDTH = 0x8d42, GL_RENDERBUFFER_HEIGHT, GL_RENDERBUFFER_INTERNAL_FORMAT, GL_FRAMEBUFFER_SRGB = 0x8db9, GL_SAMPLER_2D_ARRAY = 0x8dc1,
    GL_UNSIGNED_INT_VEC2 = 0x8dc6, GL_UNSIGNED_INT_VEC3, GL_UNSIGNED_INT_VEC4, GL_TEXTURE_SWIZZLE_R = 0x8e42, GL_TEXTURE_SWIZZLE_A = 0x8e45, GL_TEXTURE_SWIZZLE_RGBA = 0x8e46,
    GL_OBJECT_TYPE = 0x9112, GL_SYNC_CONDITION, GL_SYNC_STATUS, GL_SYNC_FLAGS, GL_SYNC_FENCE, GL_SYNC_GPU_COMMANDS_COMPLETE, GL_UNSIGNALED, GL_SIGNALED,
    GL_ALREADY_SIGNALED, GL_TIMEOUT_EXPIRED, GL_CONDITION_SATISFIED, GL_CONTEXT_PROFILE_MASK = 0x9126,
};
#define GL_MAP_READ_BIT 0x1
#define GL_MAP_WRITE_BIT 0x2
#define GL_MAP_INVALIDATE_RANGE_BIT 0x4
#define GL_MAP_INVALIDATE_BUFFER_BIT 0x8
#define GL_MAP_UNSYNCHRONIZED_BIT 0x20
#define GL_MAP_PERSISTENT_BIT 0x40
#define GL_DYNAMIC_STORAGE_BIT 0x100
#define GL_SYNC_FLUSH_COMMANDS_BIT 0x1
#define GL_COLOR_BUFFER_BIT 0x4000
#define GL_DEPTH_BUFFER_BIT 0x100
#define GL_STENCIL_BUFFER_BIT 0x400
#define NGL_COLORS 8
#define NUNITS 96

static uint32_t umin(uint32_t a, uint32_t b) { return a < b ? a : b; }
static uint32_t umax(uint32_t a, uint32_t b) { return a > b ? a : b; }
static void *zalloc(size_t n) { void *p = calloc(1, n); if (!p) die("[gl] out of memory %zu", n); return p; }

// ---------- Device-wide state ----------
static id<MTLDevice> g_dev;
static id<MTLCommandQueue> g_q;
static id<MTLSharedEvent> g_ev;                  // signalled with a command buffer's serial at its end
static id<MTLTexture> g_tex0, g_cube0, g_tex3d0, g_arr0, g_uint0, g_tbuf0;   // opaque black for incomplete textures
static id<MTLSamplerState> g_samp0;
static id<MTLLibrary> g_lib, g_util;             // the game's shaders; the layer's own (clears)
static const char *g_capture_dir, *g_capture_compiler;
static uint64_t g_serial = 1;                    // serial of the command buffer being recorded (g_cb); committed ones have lower serials
static _Atomic uint64_t g_done;                  // highest serial whose command buffer has completed

// r24: classic-Metal device lost, as in hle_vk.m: tell the front end once
// instead of only logging the first failed command buffers.
__attribute__((weak)) void front_gpu_lost(void);
static _Atomic int g_gl_gpu_lost;
static int gl_gpu_err_revoked(NSError *e, int depth) {
    if (!e || depth > 3) return 0;
    if ([e.domain isEqualToString:MTLCommandBufferErrorDomain] &&
        (e.code == MTLCommandBufferErrorAccessRevoked ||
         e.code == MTLCommandBufferErrorDeviceRemoved))
        return 1;
    for (NSError *u in e.underlyingErrors)
        if (gl_gpu_err_revoked(u, depth + 1)) return 1;
    return 0;
}
static void gl_gpu_lost_check(NSError *e) {
    if (!gl_gpu_err_revoked(e, 0) || atomic_exchange(&g_gl_gpu_lost, 1)) return;
    GLOG("[RED] GPU access revoked/device removed: no more GPU work will run");
    if (front_gpu_lost) front_gpu_lost();
}
static id<MTLCommandBuffer> g_cb;
static NSMutableSet<id<MTLSamplerState>> *g_cb_samplers;   // argument buffers do not retain the sampler states they reference
static __unsafe_unretained id g_cb_smp_fast[16];
static int g_cb_smp_n;
static id<MTLRenderCommandEncoder> g_enc;
static _Atomic uint64_t g_n_draw, g_n_pass, g_n_up, g_n_blit, g_n_pso, g_n_cb;
static _Atomic uint64_t g_sk_prog, g_sk_pass, g_sk_attr, g_sk_pso;   // draws dropped in draw_setup, by reason

// ---------- Shader table (<DM_MSL_DIR>/gl/gl_shaders.tsv) ----------
enum { T_FLOAT, T_VEC2, T_VEC3, T_VEC4, T_INT, T_IVEC2, T_IVEC3, T_IVEC4, T_UINT, T_UVEC2, T_UVEC3, T_UVEC4, T_BOOL,
       T_MAT2, T_MAT3, T_MAT4, T_MAT2X3, T_MAT2X4, T_MAT3X2, T_MAT3X4, T_MAT4X2, T_MAT4X3,
       T_SAMP2D, T_SAMPCUBE, T_SAMP3D, T_SAMP2DARR, T_SAMP2DSH, T_SAMPBUF, T_USAMP2D, T_OTHER };
static const char *const g_tnames[] = {"float", "vec2", "vec3", "vec4", "int", "ivec2", "ivec3", "ivec4", "uint", "uvec2", "uvec3", "uvec4", "bool",
                                       "mat2", "mat3", "mat4", "mat2x3", "mat2x4", "mat3x2", "mat3x4", "mat4x2", "mat4x3",
                                       "sampler2D", "samplerCube", "sampler3D", "sampler2DArray", "sampler2DShadow", "samplerBuffer", "usampler2D"};
static const GLenum g_tenums[] = {GL_FLOAT, GL_FLOAT_VEC2, GL_FLOAT_VEC3, GL_FLOAT_VEC4, GL_INT, GL_INT_VEC2, GL_INT_VEC3, GL_INT_VEC4, GL_UNSIGNED_INT, GL_UNSIGNED_INT_VEC2,
                                  GL_UNSIGNED_INT_VEC3, GL_UNSIGNED_INT_VEC4, GL_BOOL,
                                  GL_FLOAT_MAT2, GL_FLOAT_MAT3, GL_FLOAT_MAT4, GL_FLOAT_MAT2x3, GL_FLOAT_MAT2x4, GL_FLOAT_MAT3x2, GL_FLOAT_MAT3x4, GL_FLOAT_MAT4x2, GL_FLOAT_MAT4x3,
                                  GL_SAMPLER_2D, GL_SAMPLER_CUBE, GL_SAMPLER_3D, GL_SAMPLER_2D_ARRAY, GL_SAMPLER_2D_SHADOW, GL_SAMPLER_BUFFER, GL_UNSIGNED_INT_SAMPLER_2D, GL_FLOAT};   // glGetActiveUniform's types
static int tcode(const char *s) { for (int i = 0; i < T_OTHER; i++) if (!strcmp(s, g_tnames[i])) return i; return T_OTHER; }
static int tcomps(int t) { static const int c[] = {1, 2, 3, 4, 1, 2, 3, 4, 1, 2, 3, 4, 1, 4, 9, 16, 6, 8, 6, 12, 8, 12}; return t < T_SAMP2D ? c[t] : 1; }
static int tcols(int t) { static const int c[] = {2, 3, 4, 2, 2, 3, 3, 4, 4}; return t >= T_MAT2 && t <= T_MAT4X3 ? c[t - T_MAT2] : 0; }
static int is_samp(int t) { return t >= T_SAMP2D && t < T_OTHER; }
static int is_intt(int t) { return t >= T_INT && t <= T_BOOL; }
typedef struct { char name[48]; uint8_t slot, type; } shattr;                         // a vertex input
typedef struct { char name[48]; uint16_t off, count, stride; uint8_t type; } shuni;   // a default block member (count 0 = not an array)
typedef struct { char name[48]; uint16_t slot, count; uint8_t type; int sampler, unit; } shsamp;   // combined sampler, count 0 for scalar, unit -1 for implicit binding
#define NUBO 72   // uniform buffer binding points, GL 4.5's minimum GL_MAX_UNIFORM_BUFFER_BINDINGS
typedef struct { char name[48]; uint16_t slot; uint32_t size; int binding; } shblk; // a named uniform block: argument ID, size and GLSL binding (-1 if omitted)
typedef struct { char name[96]; uint16_t slot, count, stride, mstride; uint32_t off; uint8_t type, row_major; } shbm;   // a named block's member: its block argument ID, offset and reflected layout
typedef struct { char key[17]; int frag, depth_output, clip, ub_slot, ub_size, arg_slot, nargs, na, nu, nt, nb, nm; shattr *a; shuni *u; shsamp *t; shblk *b; shbm *m; } shinfo;
static shinfo *g_sh; static int g_nsh;
static int sh_cmp(const void *a, const void *b) { int c = memcmp(((const shinfo *)a)->key, ((const shinfo *)b)->key, 16); return c ? c : ((const shinfo *)a)->frag - ((const shinfo *)b)->frag; }
static size_t sh_chomp(char *line) {
    size_t n = strlen(line);
    if (n && line[n - 1] == '\n') { line[--n] = 0; if (n && line[n - 1] == '\r') line[--n] = 0; }
    return n;
}
static int sh_read_abi(FILE *f) {
    char line[64];
    if (!fgets(line, sizeof line, f)) {
        if (ferror(f)) GLOG("[RED] cannot read GL shader table header: %s", strerror(errno));
        return 0;
    }
    sh_chomp(line);
    return !strcmp(line, "# GL shader ABI 2") || !strcmp(line, "# GL shader ABI 3") ||
           !strcmp(line, "# GL shader ABI 4") || !strcmp(line, "# GL shader ABI 5");
}
static void sh_free(shinfo *s) { free(s->a); free(s->u); free(s->t); free(s->b); free(s->m); }
static int sh_read_row(char *line, shinfo *s) {
    sh_chomp(line);
    char *rest = line, *key = strsep(&rest, "\t"), *stage = strsep(&rest, "\t"), *res = strsep(&rest, "\t");
    if (!key || !stage || strlen(key) != 16 || (strcmp(stage, "vert") && strcmp(stage, "frag"))) return 0;
    *s = (shinfo){.frag = !strcmp(stage, "frag"), .ub_slot = -1, .arg_slot = -1, .nargs = -1};
    memcpy(s->key, key, 16);
    if (!res || sscanf(res, "r:%d:%d", &s->arg_slot, &s->nargs) != 2 || s->nargs < 0 || s->nargs > 512 || (s->nargs ? s->arg_slot != 0 : s->arg_slot != -1)) {
        GLOG("[RED] shader %s: invalid argument buffer in the GL shader table", s->key);
        return 0;
    }
    int na = 0, nu = 0, nt = 0, nb = 0, nmem = 0;
    for (const char *c = res; *c; c++) if (c == res || c[-1] == ' ') { na += *c == 'a'; nu += *c == 'u'; nt += *c == 't'; nb += *c == 'n'; nmem += *c == 'm'; }
    s->a = zalloc((na + 1) * sizeof *s->a); s->u = zalloc((nu + 1) * sizeof *s->u); s->t = zalloc((nt + 1) * sizeof *s->t); s->b = zalloc((nb + 1) * sizeof *s->b);
    s->m = zalloc((nmem + 1) * sizeof *s->m);
    int bad = 0;
    char *save;
    for (char *t = strtok_r(res, " ", &save); t; t = strtok_r(NULL, " ", &save)) {
        char nm[96], ty[32]; unsigned a1, a2, a3; int sa;
        if (!strcmp(t, "d:1")) {
            s->depth_output = s->frag;
        } else if (t[0] == 'a' && (unsigned)s->na < (unsigned)na && sscanf(t, "a:%63[^=]=%u:%31s", nm, &a1, ty) == 3 && a1 < 16) {
            shattr *x = &s->a[s->na++]; strlcpy(x->name, nm, sizeof x->name); x->slot = a1; x->type = tcode(ty);
        } else if (!strcmp(t, "c:1") && !s->frag) {
            s->clip = 1;
        } else if (t[0] == 'u' && (unsigned)s->nu < (unsigned)nu && sscanf(t, "u:%63[^=]=%u:%31[^:]:%u:%u", nm, &a1, ty, &a2, &a3) == 5) {
            shuni *x = &s->u[s->nu++]; strlcpy(x->name, nm, sizeof x->name); x->off = a1; x->type = tcode(ty); x->count = a2; x->stride = a3;
        } else if (t[0] == 't' && (unsigned)s->nt < (unsigned)nt) {
            unsigned count = 0; int unit = -1, end4 = 0, end5 = 0, end6 = 0;
            int n = sscanf(t, "t:%63[^=]=%u:%d:%31[^:]%n:%d%n:%u%n", nm, &a1, &sa, ty, &end4, &unit, &end5, &count, &end6);
            if ((n == 4 && !t[end4]) || (n == 5 && !t[end5]) || (n == 6 && !t[end6])) {
                unsigned span = count ? count : 1;
                if (span > NUNITS || a1 >= (unsigned)s->nargs || span > (unsigned)s->nargs - a1 ||
                    sa < -1 || (sa >= 0 && sa > s->nargs - (int)span) || unit < -1 || unit >= NUNITS ||
                    (unit >= 0 && unit + (int)span > NUNITS)) { bad = 1; continue; }
                shsamp *x = &s->t[s->nt++]; strlcpy(x->name, nm, sizeof x->name);
                x->slot = a1; x->sampler = sa; x->type = tcode(ty); x->unit = unit; x->count = count;
            }
        } else if (t[0] == 'b' && sscanf(t, "b:%u:%u", &a1, &a2) == 2) {
            if (a1 >= (unsigned)s->nargs) { bad = 1; continue; } s->ub_slot = a1; s->ub_size = a2;
        } else if (t[0] == 'n' && (unsigned)s->nb < (unsigned)nb) {
            int binding = -1, end3 = 0, end4 = 0;
            int n = sscanf(t, "n:%63[^=]=%u:%u%n:%d%n", nm, &a1, &a2, &end3, &binding, &end4);
            if (!((n == 3 && !t[end3]) || (n == 4 && !t[end4] && binding >= 0 && binding < NUBO)) || a1 >= (unsigned)s->nargs) {
                bad = 1; continue;
            }
            shblk *x = &s->b[s->nb++]; strlcpy(x->name, nm, sizeof x->name); x->slot = a1; x->size = a2; x->binding = binding;
        } else if (t[0] == 'm' && (unsigned)s->nm < (unsigned)nmem) {
            unsigned a4, a5, a6; int end = 0;
            if (sscanf(t, "m:%95[^=]=%u:%u:%31[^:]:%u:%u:%u:%u%n", nm, &a1, &a2, ty, &a3, &a4, &a5, &a6, &end) != 8 || t[end]) continue;
            if (a1 >= (unsigned)s->nargs || a6 > 1) { bad = 1; continue; }
            shbm *x = &s->m[s->nm++]; strlcpy(x->name, nm, sizeof x->name);
            x->slot = a1; x->off = a2; x->type = tcode(ty); x->count = a3; x->stride = a4; x->mstride = a5; x->row_major = a6;
        }
    }
    if (bad) { GLOG("[RED] shader %s: invalid argument IDs in the GL shader table", s->key); sh_free(s); }
    return !bad;
}
static id<MTLLibrary> sh_library(const char *path) {
    NSError *err = nil;
    id<MTLLibrary> lib = [g_dev newLibraryWithURL:[NSURL fileURLWithPath:@(path)] error:&err];
    if (!lib) GLOG("[RED] shader library failed to load %s: %s", path, err.localizedDescription.UTF8String);
    return lib;
}
static id<MTLFunction> sh_function(id<MTLLibrary> lib, const shinfo *s, id<MTLFunction> __strong *no_depth) {
    NSString *name = [NSString stringWithFormat:@"gl_%s_%c", s->key, s->frag ? 'f' : 'v'];
    if (!s->depth_output) return [lib newFunctionWithName:name];
    MTLFunctionConstantValues *constants = [MTLFunctionConstantValues new];
    bool write_depth = false;
    NSError *err = nil;
    [constants setConstantValue:&write_depth type:MTLDataTypeBool atIndex:0];
    *no_depth = [lib newFunctionWithName:name constantValues:constants error:&err];
    if (*no_depth) {
        write_depth = true;
        [constants setConstantValue:&write_depth type:MTLDataTypeBool atIndex:0];
        id<MTLFunction> fn = [lib newFunctionWithName:name constantValues:constants error:&err];
        if (fn) return fn;
    }
    GLOG("[RED] cannot specialize depth output of %s: %s", s->key, err.localizedDescription.UTF8String ?: "Metal function unavailable");
    return nil;
}
static void sh_load(void) {
    const char *d = getenv("DM_MSL_DIR"); char p[1024];
    if (!d) { GLOG("[RED] DM_MSL_DIR not set: the GL shader library cannot be found"); return; }
    snprintf(p, sizeof p, "%s/gl/gl_shaders.tsv", d);
    FILE *f = fopen(p, "r");
    if (!f) {
        if (!g_capture_compiler || errno != ENOENT) GLOG("[RED] cannot open %s (run dm/gfx/tools/gl_shaders.py first)", p);
        return;
    }
    static char line[65536]; int cap = g_nsh;
    if (!sh_read_abi(f)) {
        GLOG("[RED] GL shader table has an incompatible ABI; rebuild with dm/gfx/tools/gl_shaders.py"); fclose(f); return;
    }
    while (fgets(line, sizeof line, f)) {
        if (!sh_chomp(line) || line[0] == '#') continue;
        shinfo s; if (!sh_read_row(line, &s)) continue;
        if (g_nsh == cap) { cap = cap ? cap * 2 : 1024; shinfo *grown = realloc(g_sh, cap * sizeof *g_sh); if (!grown) die("[gl] out of memory for the shader table"); g_sh = grown; }
        g_sh[g_nsh++] = s;
    }
    fclose(f);
    qsort(g_sh, g_nsh, sizeof *g_sh, sh_cmp);
    snprintf(p, sizeof p, "%s/gl/gl_shaders.metallib", d);
    g_lib = sh_library(p);
}
static const shinfo *sh_find(const char *key, int frag) { shinfo k; memcpy(k.key, key, 16); k.frag = frag; return g_nsh ? bsearch(&k, g_sh, g_nsh, sizeof *g_sh, sh_cmp) : NULL; }


static void dev_init_once(void) {
    @autoreleasepool {
        g_log = getenv("DM_GL_LOG") && atoi(getenv("DM_GL_LOG"));
        g_capture_dir = getenv("DM_GL_CAPTURE");
#if TARGET_OS_OSX
        if (g_capture_dir) g_capture_compiler = getenv("DM_GL_CAPTURE_COMPILER");
#endif
        if (g_capture_dir) GLOG("shader capture → %s", g_capture_dir);
        g_dev = (__bridge id<MTLDevice>)mtl_device_classic();
        g_q = [g_dev newCommandQueueWithMaxCommandBufferCount:64]; g_q.label = @"gl";
        g_ev = [g_dev newSharedEvent];
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
        const uint32_t black = 0xff000000u, blk6[6] = {black, black, black, black, black, black};
        g_tex0 = [g_dev newTextureWithDescriptor:td];
        [g_tex0 replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&black bytesPerRow:4];
        td = [MTLTextureDescriptor textureCubeDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm size:1 mipmapped:NO];
        g_cube0 = [g_dev newTextureWithDescriptor:td];
        for (int f = 0; f < 6; f++) [g_cube0 replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 slice:f withBytes:&blk6[f] bytesPerRow:4 bytesPerImage:4];
        td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
        td.textureType = MTLTextureType3D; g_tex3d0 = [g_dev newTextureWithDescriptor:td];
        [g_tex3d0 replaceRegion:MTLRegionMake3D(0, 0, 0, 1, 1, 1) mipmapLevel:0 slice:0 withBytes:&black bytesPerRow:4 bytesPerImage:4];
        td.textureType = MTLTextureType2DArray; g_arr0 = [g_dev newTextureWithDescriptor:td];
        [g_arr0 replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 slice:0 withBytes:&black bytesPerRow:4 bytesPerImage:0];
        td.textureType = MTLTextureType2D; td.pixelFormat = MTLPixelFormatRGBA32Uint;
        g_uint0 = [g_dev newTextureWithDescriptor:td];
        const uint32_t black_uint[] = {0, 0, 0, 1};
        [g_uint0 replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:black_uint bytesPerRow:sizeof black_uint];
        MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.supportArgumentBuffers = YES;
        g_samp0 = [g_dev newSamplerStateWithDescriptor:sd];
        NSError *err = nil;
        g_util = host_msl_lib(g_dev, nil, "gl_util", &err);   // dm/gfx/msl/gl_util.metal: a quad that clears what a scissored or masked glClear covers (a render pass can only clear its attachments whole)
        if (!g_util) GLOG("[RED] the layer's own shaders do not compile: %s", err.localizedDescription.UTF8String);
        sh_load();
        GLOG("Metal device %s; %d shader table entries", g_dev.name.UTF8String, g_nsh);
    }
}
static void dev_init(void) { static pthread_once_t once = PTHREAD_ONCE_INIT; pthread_once(&once, dev_init_once); }

// ---------- Command buffers ----------
// Transient memory (converted indices, staging for blits, large uniform blocks): bump allocation in 4 MB shared buffers, each reused once the command buffer that last used it completed
typedef struct { __strong id<MTLBuffer> buf; size_t used; uint64_t serial; } arena_t;
static arena_t g_arena[64]; static int g_narena, g_cur_arena = -1;
static id<MTLBuffer> arena_alloc(size_t n, size_t *off) {
    if (n > SIZE_MAX - 255) die("[gl] transient allocation too large %zu", n);   /* r47 */
    n = (n + 255) & ~(size_t)255;
    if (g_cur_arena >= 0) { arena_t *a = &g_arena[g_cur_arena]; if (a->used + n <= a->buf.length) { *off = a->used; a->used += n; a->serial = g_serial; return a->buf; } }
    size_t sz = n > (4u << 20) ? n : (4u << 20);   /* r47: (uint32_t)n truncaba: n=4 GiB+16 pedía un bloque de 4 MiB y el llamante escribía n bytes en él */
    for (int i = 0; i < g_narena; i++) {
        arena_t *a = &g_arena[i];
        if (i != g_cur_arena && a->serial <= atomic_load(&g_done) && a->buf.length >= sz) { g_cur_arena = i; a->used = n; a->serial = g_serial; *off = 0; return a->buf; }
    }
    int k = -1;
    if (g_narena < 64) k = g_narena++;
    else for (int i = 0; i < 64; i++) if (g_arena[i].serial <= atomic_load(&g_done)) { k = i; break; }
    if (k < 0) { RED1("transient memory: all 64 blocks in flight"); k = (g_cur_arena + 1) % 64; }
    g_arena[k].buf = [g_dev newBufferWithLength:sz options:MTLResourceStorageModeShared];
    if (!g_arena[k].buf) die("[gl] out of transient memory %zu", sz);   /* r47: nil.contents=NULL y el llamante hacía memcpy ahí */
    g_arena[k].used = n; g_arena[k].serial = g_serial;
    g_cur_arena = k; *off = 0; return g_arena[k].buf;
}
// The last command buffer committed (frame or upload): the GPU runs them in order, so waiting for it waits for all (dm_gl_drain, when the app goes to the background)
static id<MTLCommandBuffer> g_last_cb; static pthread_mutex_t g_last_mu = PTHREAD_MUTEX_INITIALIZER;
static void cb_commit_one(id<MTLCommandBuffer> cb) {
    if (cb == g_cb && g_cb_samplers.count) {
        NSSet *samplers = g_cb_samplers; g_cb_samplers = nil; g_cb_smp_n = 0;
        [cb addCompletedHandler:^(id<MTLCommandBuffer> done) { (void)done; (void)samplers.count; }];
    } else if (cb == g_cb) {
        g_cb_smp_n = 0;
    }
    pthread_mutex_lock(&g_last_mu); [cb commit]; g_last_cb = cb; pthread_mutex_unlock(&g_last_mu); g_n_cb++;
}
void dm_gl_drain(void) {   // dm_gfx_suspend (hle_nvn.c)
    pthread_mutex_lock(&g_last_mu); id<MTLCommandBuffer> cb = g_last_cb; pthread_mutex_unlock(&g_last_mu);
    [cb waitUntilCompleted];
}
static id<MTLCommandBuffer> cb_get(void) {
    if (!g_cb) { g_cb = [g_q commandBuffer]; g_cb.label = @"gl frame"; }
    return g_cb;
}
static void pass_end(void);
// Commit the frame's command buffer: the event and g_done reach its serial when it completes
static uint64_t cb_commit(void) {
    pass_end();
    id<MTLCommandBuffer> cb = cb_get();
    uint64_t s = g_serial++;
    [cb encodeSignalEvent:g_ev value:s];
    [cb addCompletedHandler:^(id<MTLCommandBuffer> c) {
        if (c.status == MTLCommandBufferStatusError) {
            gl_gpu_lost_check(c.error);
            static int n; if (n++ < 10) GLOG("[RED] command buffer %llu failed: %s", (unsigned long long)s, c.error.localizedDescription.UTF8String);
            if (g_ev.signaledValue < s) g_ev.signaledValue = s;
        }
        uint64_t d = atomic_load(&g_done); while (d < s && !atomic_compare_exchange_weak(&g_done, &d, s)) {}
    }];
    cb_commit_one(cb);
    g_cb = nil;
    return s;
}

// ---------- Objects ----------
// GL names index plain tables; a name is handed out by glGen* / glCreate* and its slot freed by glDelete*
/* r43 (pendiente r42): la cota glGen* era por llamada; llamadas repetidas acumulaban objetos hasta
 * jetsam (tex_t ~3 KiB: 65536 por llamada ya son ~200 MiB) y name_new barría la tabla entera por
 * nombre. Ahora cada tabla lleva free-list (los glDelete* empujan el hueco; validación perezosa al
 * sacar, así un hueco ocupado luego por name_at o un empuje duplicado se descarta) y cuenta de
 * vivos con tope total NAME_LIVE_MAX por tabla —el mismo 65536 de r42, pero acumulado entre
 * llamadas—: al llegar, name_new devuelve 0 / name_at NULL con GL_OUT_OF_MEMORY y no aloca nada.
 * Los huecos que name_at deja al saltar a un nombre disperso (<=2^20 en los bind) se recogen en un
 * barrido único cuando la free-list se vacía y quedan huecos (n-1 > vivos): amortizado O(1). */
#define NAMES(T, tab, n, cap) static T **tab; static uint32_t n, cap, tab##_live, tab##_nfree, tab##_capfree; static uint32_t *tab##_free;
#define NAME_LIVE_MAX 65536u
static void gl_error_at(GLenum e, const char *fn);
typedef struct { void ***tab; uint32_t *n, *cap, *live, **free_list, *nfree, *capfree; } name_tab;
#define NAME_TAB(tab, n, cap) (&(name_tab){(void ***)&tab, &n, &cap, &tab##_live, &tab##_free, &tab##_nfree, &tab##_capfree})
static void name_push_raw(name_tab *t, uint32_t k) {
    if (*t->nfree >= *t->capfree) { *t->capfree = *t->capfree ? *t->capfree * 2 : 256; uint32_t *nf = realloc(*t->free_list, *t->capfree * sizeof *nf); if (!nf) die("[gl] out of memory for the name free list"); *t->free_list = nf; }
    (*t->free_list)[(*t->nfree)++] = k;
}
static void name_release(name_tab *t, uint32_t k) {   // a deleted name: its slot is a hole again
    if (!k) return;
    if (*t->live) (*t->live)--;
    name_push_raw(t, k);
}
static int name_live_full(name_tab *t) {
    if (*t->live < NAME_LIVE_MAX) return 0;
    RED1("GL name table at %u live objects: no more names", NAME_LIVE_MAX);
    gl_error_at(GL_OUT_OF_MEMORY, "glGen*");
    return 1;
}
static uint32_t name_new(name_tab *t, size_t sz) {
    if (name_live_full(t)) return 0;
    for (;;) {
        while (*t->nfree) {
            uint32_t k = (*t->free_list)[--(*t->nfree)];
            if (k && k < *t->n && !(*t->tab)[k]) { (*t->tab)[k] = zalloc(sz); (*t->live)++; return k; }
        }
        if (*t->n > 1 && *t->n - 1 > *t->live) {   // holes name_at left behind a sparse name: collect once
            for (uint32_t i = 1; i < *t->n; i++) if (!(*t->tab)[i]) name_push_raw(t, i);
            continue;
        }
        break;
    }
    if (*t->n == 0) *t->n = 1;
    if (*t->n >= *t->cap) { *t->cap = *t->cap ? *t->cap * 2 : 256; void **nt = realloc(*t->tab, *t->cap * sizeof **t->tab); if (!nt) die("[gl] out of memory for the name table"); *t->tab = nt; memset(*t->tab + *t->n, 0, (*t->cap - *t->n) * sizeof **t->tab); }
    (*t->tab)[*t->n] = zalloc(sz); (*t->live)++; return (*t->n)++;
}
static void *name_at(name_tab *t, uint32_t k, size_t sz) {   // the object of name k, made if it is not there
    if (k < *t->n && (*t->tab)[k]) return (*t->tab)[k];
    if (name_live_full(t)) return NULL;
    if (k >= *t->cap) { uint32_t c = *t->cap ? *t->cap : 256; while (c <= k) c *= 2; void **nt = realloc(*t->tab, c * sizeof **t->tab); if (!nt) die("[gl] out of memory for the name table"); *t->tab = nt; memset(*t->tab + *t->cap, 0, (c - *t->cap) * sizeof **t->tab); *t->cap = c; }
    if (*t->n <= k) *t->n = k + 1;
    if (!(*t->tab)[k]) { (*t->tab)[k] = zalloc(sz); (*t->live)++; }
    return (*t->tab)[k];
}

// use: serial of the last command buffer that read it; immutable: made by glBufferStorage (LÖVE's persistently mapped streams), never orphaned, the game keeps a pointer into it.
// created: made by glCreateBuffers or bound at least once (DSA rejects names that glGenBuffers only reserved);
// refs: 1 for the name-table slot (g_bufs) plus one per live context binding, VAO binding or buffer-texture attachment (OpenGL §5.1.3).
typedef struct { __strong id<MTLBuffer> mb; size_t size; uint64_t use, write_use; int immutable; GLenum usage; uint8_t dynamic_storage, created, mapped; void *map_ptr; unsigned refs;
    int64_t map_off, map_len; uint32_t map_access, storage_flags; } buf_t;   /* r70 */
typedef struct { GLuint name; buf_t *obj; } buf_bind_t;
NAMES(buf_t, g_bufs, g_nbufs, g_capbufs)
static buf_t *buf_of(GLuint n) { return n && n < g_nbufs ? g_bufs[n] : NULL; }
static void buf_free(buf_t *b) { b->mb = nil; free(b); }
static void buf_release(buf_t *b) { if (b && --b->refs == 0) buf_free(b); }
static void buf_bind_set(buf_bind_t *slot, GLuint name, buf_t *obj) {
    if (obj) obj->refs++;
    buf_release(slot->obj);
    slot->name = name;
    slot->obj = obj;
}

// The sampling parameters GL keeps both in a texture and in a sampler object (GL 3.3): filters, wraps, the LOD range and bias, the depth comparison, anisotropy and border colour.
// A sampler object bound to a unit replaces all of them for the texture that unit samples; the texture's own levels (GL_TEXTURE_MAX_LEVEL, the levels it has) still bound the LOD.
// cmode: GL_TEXTURE_COMPARE_MODE on, cfunc: GL_TEXTURE_COMPARE_FUNC (kept apart, so a function set before the mode is not lost); lodbias: GL_TEXTURE_LOD_BIAS
typedef struct { GLint minf, magf, ws, wt, wr, cmode, cfunc; float aniso, lodbias, minlod, maxlod, border[4]; } samp_p;
static const samp_p SAMP_P0 = {.minf = GL_NEAREST_MIPMAP_LINEAR, .magf = GL_LINEAR, .ws = GL_REPEAT, .wt = GL_REPEAT, .wr = GL_REPEAT, .cfunc = 0x203 /* LEQUAL */,
                               .aniso = 1, .minlod = -1000, .maxlod = 1000};
// A texture: target, format, levels given so far (pend[face][level], until the Metal texture is made), its sampling parameters. d: depth (3D) or layers (2D array);
// slevels: the level count glTexStorage gave (LÖVE allocates every level up front); swz: GL_TEXTURE_SWIZZLE_R..A (LÖVE's LA8 is RG8 read as R, R, R, G in a core profile)
#define MAXLV 16
typedef struct { void *data; size_t pitch, size; uint32_t w, h, d; } level_t;
typedef struct {
    GLenum target; int made, fmt, levels, slevels; uint32_t w, h, d; uint64_t use, gen;
    level_t pend[6][MAXLV]; int defined;   // defined: bit per level whose face(s) were given
    __strong id<MTLTexture> tex, linear_rt; __strong id<MTLSamplerState> smp;   // smp: the Metal sampler of its own parameters, made again when smp_dirty
    samp_p sp; GLint maxlv, swz[4]; int smp_dirty, gen_mip;
    GLint ifmt;   // GL base image format, including RGB images expanded to RGBA in Metal
    buf_t *buffer; uint64_t buf_off, buf_size;   // GL_TEXTURE_BUFFER object (survives until detached) and its range (r64: glTexBufferRange; size 0 = to the end)
    unsigned refs;   // 1 for g_texs slot plus one per live context texture-unit binding or framebuffer attachment (OpenGL §5.1.3)
} tex_t;
typedef struct { GLuint name; tex_t *obj; } tex_bind_t;
NAMES(tex_t, g_texs, g_ntexs, g_captexs)
static tex_t *tex_of(GLuint n) { return n && n < g_ntexs ? g_texs[n] : NULL; }
static void tex_release(tex_t *t);
static void tex_bind_set(tex_bind_t *slot, GLuint name, tex_t *obj) {
    if (obj) obj->refs++;
    tex_release(slot->obj);
    slot->name = name;
    slot->obj = obj;
}
static GLuint tex_new(void) { GLuint n = name_new(NAME_TAB(g_texs, g_ntexs, g_captexs), sizeof(tex_t)); if (n) g_texs[n]->refs = 1; return n; }
static tex_t *tex_at(GLuint n) { tex_t *t = name_at(NAME_TAB(g_texs, g_ntexs, g_captexs), n, sizeof(tex_t)); if (t && !t->refs) t->refs = 1; return t; }
// A sampler object (glGenSamplers): its parameters only; glBindSampler puts it on a unit (Mega Man Legacy Collection sets its filters and wraps on one per unit, none on its textures)
// refs: 1 for g_sos slot plus one per live context sampler-unit binding (OpenGL §5.1.3)
typedef struct { samp_p sp; unsigned refs; } so_t;
typedef struct { GLuint name; so_t *obj; } so_bind_t;
NAMES(so_t, g_sos, g_nsos, g_capsos)
static so_t *so_of(GLuint n) { return n && n < g_nsos ? g_sos[n] : NULL; }
static void so_release(so_t *s) { if (s && --s->refs == 0) free(s); }
static void so_bind_set(so_bind_t *slot, GLuint name, so_t *obj) {
    if (obj) obj->refs++;
    so_release(slot->obj);
    slot->name = name;
    slot->obj = obj;
}
static GLuint so_new(void) { GLuint n = name_new(NAME_TAB(g_sos, g_nsos, g_capsos), sizeof(so_t)); if (n) { g_sos[n]->sp = SAMP_P0; g_sos[n]->refs = 1; } return n; }

// ifmt: the internal format glRenderbufferStorage was given, which GL_RENDERBUFFER_INTERNAL_FORMAT reports (0 before any storage: GL's initial value, GL_RGBA, or GL_RGBA4 in OpenGL ES)
// refs: 1 for g_rbs slot plus one per live context GL_RENDERBUFFER binding or framebuffer attachment (OpenGL §5.1.3)
typedef struct { int fmt; GLint ifmt; uint32_t w, h; __strong id<MTLTexture> tex, linear_rt; uint64_t gen; uint8_t bound; unsigned refs; } rb_t;
typedef struct { GLuint name; rb_t *obj; } rb_bind_t;
NAMES(rb_t, g_rbs, g_nrbs, g_caprbs)
static rb_t *rb_of(GLuint n) { return n && n < g_nrbs ? g_rbs[n] : NULL; }
static void rb_release(rb_t *r);
static void rb_bind_set(rb_bind_t *slot, GLuint name, rb_t *obj) {
    if (obj) obj->refs++;
    rb_release(slot->obj);
    slot->name = name;
    slot->obj = obj;
}
static GLuint rb_new(void) { GLuint n = name_new(NAME_TAB(g_rbs, g_nrbs, g_caprbs), sizeof(rb_t)); if (n) g_rbs[n]->refs = 1; return n; }
static rb_t *rb_at(GLuint n) { rb_t *r = name_at(NAME_TAB(g_rbs, g_nrbs, g_caprbs), n, sizeof(rb_t)); if (r && !r->refs) r->refs = 1; return r; }

typedef struct { int kind; GLuint name; int level, face; tex_t *tex; rb_t *rb; } att_t;   // kind 0 none, 1 texture, 2 renderbuffer; face: a cube face, an array layer or a 3D slice
// The draw table maps output locations to attachments (+1, with 0 for GL_NONE).
typedef struct { att_t col[NGL_COLORS], depth, stencil; uint64_t gen; uint8_t draw[NGL_COLORS], read, bound; } fb_t;
NAMES(fb_t, g_fbs, g_nfbs, g_capfbs)
static fb_t *fb_of(GLuint n) { return n && n < g_nfbs ? g_fbs[n] : NULL; }

// A vertex array as GL 4.3 keeps it: 16 attributes and the 16 buffer bindings they read (glVertexAttribFormat, glVertexAttribBinding, glBindVertexBuffer).
// vattr_t: on (the array enabled), the format (size, type, norm), rel: the attribute's offset in its binding's element, bind: its binding + 1, 0 = its own
//   (attribute i reads binding i, GL's default).
// vbind_t: buf and off: the buffer and where its first element starts; client: no buffer, off points into the game's memory (glVertexAttribPointer with no
//   array buffer bound). stride: bytes between elements, 0 = every vertex reads the first (glBindVertexBuffer's 0 is literal); div: an element per div
//   instances, 0 = per vertex.
// glVertexAttribPointer is GL's shorthand for a format, binding i and that binding's buffer, offset and stride; glVertexAttribDivisor for binding i and its
// divisor. A draw reads an attribute through its binding (vb_of), so every attribute on a binding follows a change to it.
typedef struct { uint8_t on, size, norm, bind, integer; GLenum type; uint32_t rel; } vattr_t;   /* r66: integer = IFormat/IPointer */
typedef struct { buf_bind_t buf; GLsizei stride; GLuint div; uint8_t client; uint64_t off; } vbind_t;   /*r71: divisor >255 se truncaba*/
typedef struct { vattr_t a[16]; vbind_t b[16]; buf_bind_t ebo; uint8_t bound; } vao_t;
static vbind_t *vb_of(vao_t *v, int i) { int b = v->a[i].bind; return &v->b[b ? b - 1 : i]; }
static void vao_release_buffers(vao_t *v) {
    buf_bind_set(&v->ebo, 0, NULL);
    for (int i = 0; i < 16; i++) buf_bind_set(&v->b[i].buf, 0, NULL);
}
NAMES(vao_t, g_vaos, g_nvaos, g_capvaos)
static vao_t g_vao0;   // the default vertex array (GL core has none, the compatibility profile does)

// refs: the programs it is attached to; deleted: glDeleteShader flagged it while attached (it keeps its name and goes with its last attachment, as in GL)
typedef struct { GLenum type; char *src; size_t len; char key[17]; const shinfo *si; __strong id<MTLFunction> fn, no_depth; int compiled, refs, deleted; } shader_t;
typedef struct {
    char name[48]; uint8_t type; uint16_t count; int32_t off[2]; uint16_t stride[2];
    int slot[2], sampler[2]; uint16_t samp_count[2]; GLint unit, *array_units, loc;
} puni_t;   // [0] vertex, [1] fragment
typedef struct {
    uint32_t vf[16]; uint16_t stride[16]; uint8_t div[16];
    uint32_t cpf[NGL_COLORS], dpf, spf;
    uint8_t mask[NGL_COLORS], blend[NGL_COLORS], bsrc[NGL_COLORS], bdst[NGL_COLORS], bsa[NGL_COLORS], bda[NGL_COLORS], eqc[NGL_COLORS], eqa[NGL_COLORS], samples, a2c, a2one;   /* r60: samples; r61: a2c; r63: blend por attachment + alpha-to-one */
} pkey_t;
typedef struct { pkey_t k; void *pso; } pent_t;   // pso: a retained id<MTLRenderPipelineState>, NULL = failed
// amap: the game's attribute index of each Metal vertex input (glBindAttribLocation before the link, else the input's own number, which glGetAttribLocation returns);
// LÖVE binds VertexPosition, VertexTexCoord, VertexColor and ConstantColor to 0–3 in every program
typedef struct { char *name; int index; } abind_t;
// A linked uniform block: argument slot per stage (−1 if absent), size and the GL binding point (declared in GLSL or set by glUniformBlockBinding).
typedef struct { char name[48]; int slot[2]; uint32_t size; int binding; } pblk_t;
// A member of a named block, as GL lists it after the default uniforms (glGetActiveUniform, glGetActiveUniformsiv): its block index in blk, offset and reflected layout
typedef struct { char name[96]; int blk; uint32_t off; uint16_t count, stride, mstride; uint8_t type, row_major; } pbm_t;
// vs, fs: the attached shaders, each counted in its refs; deleted: glDeleteProgram flagged it while current (it goes at the next glUseProgram of another);
// what the link took from them (si, fn, the uniform table) is the program's own, so attaching, detaching or deleting a shader later leaves the linked program as it is
typedef struct {
    GLuint vs, fs, other; int linked, deleted, validated; char validation_log[160]; const shinfo *si[2]; __strong id<MTLFunction> fn[2], no_depth;
    int nu; puni_t *u; uint8_t *ub[2]; uint64_t ub_gen[2]; uint32_t serial;
    __strong id<MTLArgumentEncoder> ae[2]; __strong id<MTLBuffer> ub_buf[2]; size_t ub_off[2]; uint64_t ub_serial[2], ub_written_gen[2];
    pent_t *pc; int npc, cappc;
    abind_t *bind; int nbind, capbind; int8_t amap[16];
    abind_t *fbind; int nfbind, capfbind; uint8_t separable, bin_retr;   /* r66 */
    pblk_t *blk; int nblk;
    pbm_t *bm; int nbm;
} prog_t;
// Shaders and programs share one name space, as in GL
typedef struct { int is_prog; union { shader_t s; prog_t p; }; } sp_t;
NAMES(sp_t, g_sps, g_nsps, g_capsps)
static shader_t *shader_of(GLuint n) { return n && n < g_nsps && g_sps[n] && !g_sps[n]->is_prog ? &g_sps[n]->s : NULL; }
static prog_t *prog_of(GLuint n) { return n && n < g_nsps && g_sps[n] && g_sps[n]->is_prog ? &g_sps[n]->p : NULL; }
// GL's error flag: the first error since the last glGetError, which returns it and clears it; another error is not recorded while one is (GL lets an implementation keep
// one flag). Recorded only where GL requires an error and the host does what GL does: a call or a value the host does not implement says so in a red line instead and
// records nothing. A link the offline library cannot serve still reports success and its draws are skipped. The capture compiler reports the actual compile and link outcomes.
// The first 8 errors are logged with the call that recorded them (a game's misuse, not a host fault: no red line)
static GLenum g_gl_error;
static void gl_error_at(GLenum e, const char *fn) {
    if (!g_gl_error) g_gl_error = e;
    static int n; if (n < 8) { n++; GLOG("GL error %#x recorded by %s (glGetError returns it once)%s", e, fn, n == 8 ? "; no more of these lines" : ""); }
}
#define gl_error(e) gl_error_at(e, __func__)
/* r42: cuentas guest en glGen*/glCreate* dimensionaban memoria host sin cota: cada nombre aloca su objeto
 * (zalloc muere al fallar), la tabla se duplica y name_new barre la tabla por nombre (O(n^2): 2^20 nombres
 * cuelga el host), y out[] se escribía muy fuera del array dado. 65536 por llamada va muy por encima de
 * cualquier juego; fuera de eso GL_OUT_OF_MEMORY y no se escribe nada. glDelete* leía ids[] sin cota:
 * 2^20. Arrays de consulta/fuente: 65536. Negativo: GL_INVALID_VALUE, como manda la especificación
 * (varias vías Gen/Delete ni lo comprobaban). */
static int gen_count_ok(GLsizei n, const void *a, const char *fn) {   /*r71*/
    if (n < 0 || (n && !a)) { gl_error_at(GL_INVALID_VALUE, fn); return 0; }
    if (n > 65536) { RED1("%s with %d names", fn, n); gl_error_at(GL_OUT_OF_MEMORY, fn); return 0; }
    return 1;
}
static int del_count_ok(GLsizei n, const void *a, const char *fn) {   /*r71*/
    if (n < 0 || (n && !a) || n > (1 << 20)) { if (n > (1 << 20)) RED1("%s with %d names", fn, n); gl_error_at(GL_INVALID_VALUE, fn); return 0; }
    return 1;
}
static int arr_count_ok(GLsizei n, const char *fn) {
    if (n < 0 || n > 65536) { if (n > 65536) RED1("%s with %d entries", fn, n); gl_error_at(GL_INVALID_VALUE, fn); return 0; }
    return 1;
}
#define GEN_OK(n,a) gen_count_ok(n, a, __func__)   /*r71*/
#define DEL_OK(n,a) del_count_ok(n, a, __func__)   /*r71*/
#define ARR_OK(n) arr_count_ok(n, __func__)
static int out_ok(const void *v, const char *fn) { if (!v) gl_error_at(GL_INVALID_VALUE, fn); return v != 0; }   /*r72*/
#define OUT_OK(v) out_ok(v, __func__)
static int range_ok(GLuint first, GLsizei n, GLuint max, GLenum e, const char *fn) {   /*r72: first+n envolvia (UINT_MAX+2->0) y mutaba a medias*/
    if (n < 0 || first > max || (GLuint)n > max - first) { gl_error_at(e, fn); return 0; } return 1; }
#define RANGE_OK(f,n,m,e) range_ok(f, n, m, e, __func__)
static int buf_tgt_ok(GLenum t) { return t == GL_ARRAY_BUFFER || t == GL_ELEMENT_ARRAY_BUFFER || t == GL_UNIFORM_BUFFER || t == GL_TEXTURE_BUFFER || t == GL_PIXEL_PACK_BUFFER || t == GL_PIXEL_UNPACK_BUFFER || t == 0x8f36 || t == 0x8f37; }   /*r73*/
static int buf_tgt_unimpl(GLenum t) { return t == 0x8c8e || t == 0x90d2 || t == 0x92c0 || t == 0x8f3f || t == 0x90ee || t == 0x9192; }   /*r73*/
static int tex_tgt_unimpl(GLenum t) { return t == 0xde0 || t == 0x8c18 || t == 0x84f5 || t == 0x9009 || t == 0x9100 || t == 0x9102; }   /*r73*/
static GLenum clear_err(GLenum b, GLint d, int k) {   /*r73*/
    int col = b == GL_COLOR, alt = k == 0 ? b == GL_DEPTH : k == 1 ? b == GL_STENCIL : k == 3 ? b == 0x84f9 : 0;
    if (k == 3) return alt ? (d ? GL_INVALID_VALUE : 0) : GL_INVALID_ENUM;
    if (col) return d < 0 || d >= NGL_COLORS ? GL_INVALID_VALUE : 0;
    return alt ? (d ? GL_INVALID_VALUE : 0) : GL_INVALID_ENUM; }
// A shader or program name, as a call that takes one checks it: 1 for an object of that kind; else GL_INVALID_VALUE (no such object) or GL_INVALID_OPERATION (the other kind)
static int sp_check(GLuint n, int prog, const char *fn) {
    if (!n || n >= g_nsps || !g_sps[n]) { gl_error_at(GL_INVALID_VALUE, fn); return 0; }
    if (!g_sps[n]->is_prog != !prog) { gl_error_at(GL_INVALID_OPERATION, fn); return 0; }
    return 1;
}
#define SP_CHECK(n, prog) sp_check(n, prog, __func__)

// ---------- Context state ----------
// units: as many as GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS says (LÖVE binds a texture of each type to every one at start); fb / read_fb: the draw and read framebuffers;
// va: each attribute's current value (glVertexAttrib4f), what a vertex input reads when its array is disabled: LÖVE's VertexColor and ConstantColor
// A face's stencil state: GL keeps one for front faces and one for back faces (glStencilFuncSeparate, glStencilOpSeparate, glStencilMaskSeparate); glStencilFunc / Op / Mask set both
typedef struct { GLenum func, fail, zfail, pass; GLint ref; GLuint mask, wmask; } stface_t;
#define STFACE0 {0x207 /* ALWAYS */, GL_KEEP, GL_KEEP, GL_KEEP, 0, 0xffffffff, 0xffffffff}
#define NCLIP 8
typedef struct {
    buf_bind_t array_buf, uniform_buf, texture_buf, pack_buf, unpack_buf, copy_buf[2];   /* r65: COPY_READ/WRITE */
    rb_bind_t rb;
    GLuint fb, read_fb, prog, vao; int unit;
    struct { buf_bind_t buf; GLintptr off; GLsizeiptr size; } ubo[NUBO];   // glBindBufferRange / Base (size 0: the whole buffer)
    struct { tex_bind_t t2d, tcube, t3d, t2da, tbuf; so_bind_t samp; } units[NUNITS];   // samp: the sampler object bound to the unit (glBindSampler), 0 for the texture's own parameters
    float clear_c[4], blend_c[4]; double clear_d; int clear_s;
    uint8_t cmask[NGL_COLORS], default_read;
    GLenum default_draw, default_read_e;   /* r70 */
    uint8_t dmask, depth, cull, scissor, stencil, poffset, poffset_line, lines, srgb, depth_clamp, rast_discard;   /* r62; r63: blend pasa a por-attachment */   // lines: glPolygonMode GL_LINE
    uint8_t blend[NGL_COLORS];   /* r63: glEnablei(GL_BLEND, i) */
    uint8_t clip[NCLIP];   // shader-written clipping distances enabled in this context
    GLenum dfunc, cull_face, front, bsrc[NGL_COLORS], bdst[NGL_COLORS], bsa[NGL_COLORS], bda[NGL_COLORS], eqc[NGL_COLORS], eqa[NGL_COLORS];   /* r63: glBlendFunci/Equationi (core 4.0) no existían: eglGetProcAddress devolvía nulo */
    uint8_t sample_mask_on, a2c, a2one, sample_cov_on, sample_cov_invert; GLbitfield sample_mask; float min_sample_shading, sample_cov;   /* r61 */
    uint8_t restart, restart_fixed; GLuint restart_index;
    stface_t st[2];   // [0] front faces, [1] back faces
    GLint vp[4], sc[4]; float pfactor, punits, pclamp, psize, dnear, dfar;   /*r70*/
    float va[16][4]; int32_t va_i[16][4]; uint8_t va_kind[16];   /* r66: valor actual entero (kind 1/2 = i/ui) */
    int unpack_align, unpack_row, pack_align, unpack_swap;
    uint32_t palette[256]; int npalette, color_table, index_shift, index_offset;
    int swap_interval;
    uint64_t caps2; int px[20]; float lwidth; uint8_t pmode[2]; uint16_t hint[8];   /*r70*/
} gl_state;
#define GL_STATE_DEFAULT { .cmask = {0xf, 0xf, 0xf, 0xf, 0xf, 0xf, 0xf, 0xf}, .default_draw = GL_BACK, .default_read = 1, .default_read_e = GL_BACK, \
       .dmask = 1, .dfunc = 0x201, .cull_face = GL_BACK, .front = GL_CCW, .bsrc = {1,1,1,1,1,1,1,1}, .bdst = {0}, .bsa = {1,1,1,1,1,1,1,1}, .bda = {0}, .eqc = {GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD}, .eqa = {GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD,GL_FUNC_ADD}, \
       .st = {STFACE0, STFACE0}, .clear_d = 1, .unpack_align = 4, .pack_align = 4, \
       .swap_interval = 1, .psize = 1, .dfar = 1, .sample_mask = UINT32_MAX, .caps2 = 3, .lwidth = 1, .pmode = {2, 2}, .hint = {0x1100,0x1100,0x1100,0x1100,0x1100,0x1100,0x1100,0x1100}, \
       .va = {{0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, \
              {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}, {0, 0, 0, 1}}}
static void state_release_objects(gl_state *s) {
    buf_bind_set(&s->array_buf, 0, NULL);
    buf_bind_set(&s->uniform_buf, 0, NULL);
    buf_bind_set(&s->texture_buf, 0, NULL);
    buf_bind_set(&s->pack_buf, 0, NULL);
    buf_bind_set(&s->unpack_buf, 0, NULL);
    buf_bind_set(&s->copy_buf[0], 0, NULL); buf_bind_set(&s->copy_buf[1], 0, NULL);   /* r65 */
    for (int i = 0; i < NUBO; i++) {
        buf_bind_set(&s->ubo[i].buf, 0, NULL);
        s->ubo[i].off = 0; s->ubo[i].size = 0;
    }
    rb_bind_set(&s->rb, 0, NULL);
    for (int u = 0; u < NUNITS; u++) {
        tex_bind_set(&s->units[u].t2d, 0, NULL);
        tex_bind_set(&s->units[u].tcube, 0, NULL);
        tex_bind_set(&s->units[u].t3d, 0, NULL);
        tex_bind_set(&s->units[u].t2da, 0, NULL);
        tex_bind_set(&s->units[u].tbuf, 0, NULL);
        so_bind_set(&s->units[u].samp, 0, NULL);
    }
}
static gl_state S = GL_STATE_DEFAULT;
static vao_t *cur_vao(void) { return S.vao && S.vao < g_nvaos && g_vaos[S.vao] ? g_vaos[S.vao] : &g_vao0; }
static tex_bind_t *unit_slot(int unit, GLenum target) {   // a unit's binding of a texture target (a cube face names the cube); NULL for a target this layer does not have
    if (target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z) target = GL_TEXTURE_CUBE_MAP;
    if (unit < 0 || unit >= NUNITS) return NULL;
    switch (target) {
        case GL_TEXTURE_2D: return &S.units[unit].t2d; case GL_TEXTURE_CUBE_MAP: return &S.units[unit].tcube;
        case GL_TEXTURE_3D: return &S.units[unit].t3d; case GL_TEXTURE_2D_ARRAY: return &S.units[unit].t2da;
        case GL_TEXTURE_BUFFER: return &S.units[unit].tbuf;
    }
    return NULL;
}
static tex_t *bound_tex(GLenum target) { tex_bind_t *s = unit_slot(S.unit, target);   /*r73*/
    if (!s && !tex_tgt_unimpl(target)) gl_error(GL_INVALID_ENUM); return s ? s->obj : NULL; }

// ---------- The window surface ----------
#define NWIN 3
enum { WIN_COLOR_BITS = 8, WIN_DEPTH_BITS = 24, WIN_STENCIL_BITS = 8 };
static struct { int made; uint32_t w, h; __strong id<MTLTexture> col[NWIN], srgb_rt[NWIN], ds; uint64_t serial[NWIN], ticket[NWIN]; int cur; } g_win;
static void win_make(uint32_t w, uint32_t h) {
    @autoreleasepool {
        pass_end();
        for (int i = 0; i < NWIN; i++) if (g_win.ticket[i]) mtl_present_wait(g_win.ticket[i]);
        for (int i = 0; i < NWIN; i++) if (g_win.serial[i]) mtl_ext_tex_release(g_win.serial[i]);   // the surface it replaces (another size): let go once its presents complete
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
        td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
        for (int i = 0; i < NWIN; i++) {
            g_win.srgb_rt[i] = nil;
            g_win.col[i] = [g_dev newTextureWithDescriptor:td];
            g_win.serial[i] = mtl_ext_tex((__bridge void *)g_win.col[i]); g_win.ticket[i] = 0;
        }
        td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float_Stencil8 width:w height:h mipmapped:NO];
        td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
        g_win.ds = [g_dev newTextureWithDescriptor:td];
        // Horizon's graphic buffers start zeroed, whereas private Metal textures leave lossless-compression
        // metadata uninitialized until first written (sampling before a draw decodes as magenta).
        id<MTLCommandBuffer> cb = cb_get();
        for (int i = 0; i < NWIN; i++) {
            if (!g_win.col[i]) continue;
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture = g_win.col[i];
            rp.colorAttachments[0].loadAction = MTLLoadActionClear;
            rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
            rp.colorAttachments[0].storeAction = MTLStoreActionStore;
            if (i == 0 && g_win.ds) {
                rp.depthAttachment.texture = g_win.ds;
                rp.depthAttachment.loadAction = MTLLoadActionClear;
                rp.depthAttachment.clearDepth = 1.0;
                rp.depthAttachment.storeAction = MTLStoreActionStore;
                rp.stencilAttachment.texture = g_win.ds;
                rp.stencilAttachment.loadAction = MTLLoadActionClear;
                rp.stencilAttachment.clearStencil = 0;
                rp.stencilAttachment.storeAction = MTLStoreActionStore;
            }
            id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
            [enc endEncoding];
        }
        g_win.w = w; g_win.h = h; g_win.cur = 0; g_win.made = 1;
    }
    GLOG("window surface %ux%u (RGBA8, depth 32F + stencil 8, %d images)", w, h, NWIN);
}
// The Switch's desktop GL window can encode sRGB when GL_FRAMEBUFFER_SRGB is enabled.
// Present and read back through the raw view so the stored display values are used directly.
static id<MTLTexture> win_color_attachment(void) {
    int i = g_win.cur;
    if (!S.srgb) return g_win.col[i];
    if (!g_win.srgb_rt[i]) {
        g_win.srgb_rt[i] = [g_win.col[i] newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB];
        if (!g_win.srgb_rt[i]) die("[gl] cannot make the sRGB view of the window colour attachment");
    }
    return g_win.srgb_rt[i];
}

// ---------- Formats ----------
// fmt: index into g_fmt. A swizzle only where Metal's default differs from GL's: Metal reads a channel a format lacks as 0 (alpha 1), as GL does, so only the luminance /
// alpha formats and DXT1 without alpha have one (Metal refuses a swizzle on a render target, and GL cannot render into those). Conversions on upload: CV_COPY (the bytes as given), CV_RGB8 (RGB → RGBA), CV_CONVERT (per-pixel conversion), CV_565 / CV_4444 / CV_5551 (16-bit packed → RGBA8), CV_INDEX (8-bit colour
// indices through the glColorTable palette). bw / bh: block size of a compressed format, bytes: per texel or per block
enum { CV_COPY, CV_RGB8, CV_565, CV_4444, CV_5551, CV_INDEX, CV_SWAP_RB, CV_NONE, CV_CONVERT };
enum { K_COL, K_DEPTH, K_DS, K_BLOCK };
typedef struct { MTLPixelFormat pf; uint8_t bytes, bw, bh, kind; MTLTextureSwizzleChannels swz; const char *name; } fmt_t;
#define SWZ(r, g, b, a) {MTLTextureSwizzle##r, MTLTextureSwizzle##g, MTLTextureSwizzle##b, MTLTextureSwizzle##a}
#define SW0 SWZ(Red, Green, Blue, Alpha)
enum { F_RGBA8, F_BGRA8, F_SRGBA8, F_R8, F_RG8, F_L8, F_A8, F_LA8, F_RGBA16F, F_RGBA32F, F_R16F, F_RG16F, F_R32F, F_RG32F, F_RG11B10F, F_RGB10A2, F_RGBA16,
       F_D16, F_D32F, F_D32FS8, F_S8, F_BC1_RGB, F_BC1, F_BC2, F_BC3, F_BC1_SRGB, F_BC2_SRGB, F_BC3_SRGB, F_BC4, F_BC4S, F_BC5, F_BC5S, F_BC7, F_BC7_SRGB, F_BC6S, F_BC6U,
       F_ETC2_RGB8, F_ETC2_SRGB8, F_ETC2_RGB8A1, F_ETC2_SRGB8A1, F_EAC_RGBA8, F_EAC_SRGBA8, F_EAC_R11, F_EAC_R11S, F_EAC_RG11, F_EAC_RG11S,
       F_ASTC4, F_ASTC4_SRGB, F_R16UI, F_RG32UI, F_RGBA32UI, F_RG16, F_N };
static const fmt_t g_fmt[F_N] = {
    [F_RGBA8] = {MTLPixelFormatRGBA8Unorm, 4, 1, 1, K_COL, SW0, "RGBA8"}, [F_BGRA8] = {MTLPixelFormatBGRA8Unorm, 4, 1, 1, K_COL, SW0, "BGRA8"},
    [F_SRGBA8] = {MTLPixelFormatRGBA8Unorm_sRGB, 4, 1, 1, K_COL, SW0, "SRGB8_ALPHA8"},
    [F_R8] = {MTLPixelFormatR8Unorm, 1, 1, 1, K_COL, SW0, "R8"}, [F_RG8] = {MTLPixelFormatRG8Unorm, 2, 1, 1, K_COL, SW0, "RG8"},
    [F_RG16] = {MTLPixelFormatRG16Unorm, 4, 1, 1, K_COL, SW0, "RG16"},
    [F_L8] = {MTLPixelFormatR8Unorm, 1, 1, 1, K_COL, SWZ(Red, Red, Red, One), "LUMINANCE"}, [F_A8] = {MTLPixelFormatR8Unorm, 1, 1, 1, K_COL, SWZ(Zero, Zero, Zero, Red), "ALPHA"},
    [F_LA8] = {MTLPixelFormatRG8Unorm, 2, 1, 1, K_COL, SWZ(Red, Red, Red, Green), "LUMINANCE_ALPHA"},
    [F_RGBA16F] = {MTLPixelFormatRGBA16Float, 8, 1, 1, K_COL, SW0, "RGBA16F"}, [F_RGBA32F] = {MTLPixelFormatRGBA32Float, 16, 1, 1, K_COL, SW0, "RGBA32F"},
    [F_R16F] = {MTLPixelFormatR16Float, 2, 1, 1, K_COL, SW0, "R16F"}, [F_RG16F] = {MTLPixelFormatRG16Float, 4, 1, 1, K_COL, SW0, "RG16F"},
    [F_R32F] = {MTLPixelFormatR32Float, 4, 1, 1, K_COL, SW0, "R32F"}, [F_RG32F] = {MTLPixelFormatRG32Float, 8, 1, 1, K_COL, SW0, "RG32F"},
    [F_RG11B10F] = {MTLPixelFormatRG11B10Float, 4, 1, 1, K_COL, SW0, "R11F_G11F_B10F"},
    [F_RGB10A2] = {MTLPixelFormatRGB10A2Unorm, 4, 1, 1, K_COL, SW0, "RGB10_A2"}, [F_RGBA16] = {MTLPixelFormatRGBA16Unorm, 8, 1, 1, K_COL, SW0, "RGBA16"},
    [F_D16] = {MTLPixelFormatDepth16Unorm, 2, 1, 1, K_DEPTH, SW0, "DEPTH16"}, [F_D32F] = {MTLPixelFormatDepth32Float, 4, 1, 1, K_DEPTH, SW0, "DEPTH24/32"},
    [F_D32FS8] = {MTLPixelFormatDepth32Float_Stencil8, 8, 1, 1, K_DS, SW0, "DEPTH24_STENCIL8"}, [F_S8] = {MTLPixelFormatStencil8, 1, 1, 1, K_DS, SW0, "STENCIL8"},
    [F_BC1_RGB] = {MTLPixelFormatBC1_RGBA, 8, 4, 4, K_BLOCK, SWZ(Red, Green, Blue, One), "DXT1 RGB"}, [F_BC1] = {MTLPixelFormatBC1_RGBA, 8, 4, 4, K_BLOCK, SW0, "DXT1"},
    [F_BC2] = {MTLPixelFormatBC2_RGBA, 16, 4, 4, K_BLOCK, SW0, "DXT3"}, [F_BC3] = {MTLPixelFormatBC3_RGBA, 16, 4, 4, K_BLOCK, SW0, "DXT5"},
    [F_BC1_SRGB] = {MTLPixelFormatBC1_RGBA_sRGB, 8, 4, 4, K_BLOCK, SW0, "DXT1 sRGB"}, [F_BC2_SRGB] = {MTLPixelFormatBC2_RGBA_sRGB, 16, 4, 4, K_BLOCK, SW0, "DXT3 sRGB"},
    [F_BC3_SRGB] = {MTLPixelFormatBC3_RGBA_sRGB, 16, 4, 4, K_BLOCK, SW0, "DXT5 sRGB"},
    [F_BC4] = {MTLPixelFormatBC4_RUnorm, 8, 4, 4, K_BLOCK, SW0, "RGTC1"}, [F_BC4S] = {MTLPixelFormatBC4_RSnorm, 8, 4, 4, K_BLOCK, SW0, "RGTC1 signed"},
    [F_BC5] = {MTLPixelFormatBC5_RGUnorm, 16, 4, 4, K_BLOCK, SW0, "RGTC2"}, [F_BC5S] = {MTLPixelFormatBC5_RGSnorm, 16, 4, 4, K_BLOCK, SW0, "RGTC2 signed"},
    [F_BC7] = {MTLPixelFormatBC7_RGBAUnorm, 16, 4, 4, K_BLOCK, SW0, "BPTC"}, [F_BC7_SRGB] = {MTLPixelFormatBC7_RGBAUnorm_sRGB, 16, 4, 4, K_BLOCK, SW0, "BPTC sRGB"},
    [F_BC6S] = {MTLPixelFormatBC6H_RGBFloat, 16, 4, 4, K_BLOCK, SW0, "BPTC signed float"},
    [F_BC6U] = {MTLPixelFormatBC6H_RGBUfloat, 16, 4, 4, K_BLOCK, SW0, "BPTC unsigned float"},
    [F_ETC2_RGB8] = {MTLPixelFormatETC2_RGB8, 8, 4, 4, K_BLOCK, SW0, "ETC2 RGB8"}, [F_ETC2_SRGB8] = {MTLPixelFormatETC2_RGB8_sRGB, 8, 4, 4, K_BLOCK, SW0, "ETC2 sRGB8"},
    [F_ETC2_RGB8A1] = {MTLPixelFormatETC2_RGB8A1, 8, 4, 4, K_BLOCK, SW0, "ETC2 RGB8A1"}, [F_ETC2_SRGB8A1] = {MTLPixelFormatETC2_RGB8A1_sRGB, 8, 4, 4, K_BLOCK, SW0, "ETC2 sRGB8A1"},
    [F_EAC_RGBA8] = {MTLPixelFormatEAC_RGBA8, 16, 4, 4, K_BLOCK, SW0, "EAC RGBA8"}, [F_EAC_SRGBA8] = {MTLPixelFormatEAC_RGBA8_sRGB, 16, 4, 4, K_BLOCK, SW0, "EAC sRGBA8"},
    [F_EAC_R11] = {MTLPixelFormatEAC_R11Unorm, 8, 4, 4, K_BLOCK, SW0, "EAC R11"}, [F_EAC_R11S] = {MTLPixelFormatEAC_R11Snorm, 8, 4, 4, K_BLOCK, SW0, "EAC R11 signed"},
    [F_EAC_RG11] = {MTLPixelFormatEAC_RG11Unorm, 16, 4, 4, K_BLOCK, SW0, "EAC RG11"}, [F_EAC_RG11S] = {MTLPixelFormatEAC_RG11Snorm, 16, 4, 4, K_BLOCK, SW0, "EAC RG11 signed"},
    [F_ASTC4] = {MTLPixelFormatASTC_4x4_LDR, 16, 4, 4, K_BLOCK, SW0, "ASTC 4x4"}, [F_ASTC4_SRGB] = {MTLPixelFormatASTC_4x4_sRGB, 16, 4, 4, K_BLOCK, SW0, "ASTC 4x4 sRGB"},
    [F_RG32UI] = {MTLPixelFormatRG32Uint, 8, 1, 1, K_COL, SW0, "RG32UI"}, [F_RGBA32UI] = {MTLPixelFormatRGBA32Uint, 16, 1, 1, K_COL, SW0, "RGBA32UI"},
    [F_R16UI] = {MTLPixelFormatR16Uint, 2, 1, 1, K_COL, SW0, "R16UI"},
};
// internal format (+ format / type for unsized ones) → fmt and the conversion of the given data; -1 when not mapped
static int fmt_pick(GLint ifmt, GLenum format, GLenum type, int *cv) {
    *cv = CV_COPY;
    if (ifmt == GL_RG16) return F_RG16;
    if (format == GL_COLOR_INDEX) { *cv = type == GL_UNSIGNED_BYTE ? CV_INDEX : CV_NONE; return F_RGBA8; }
    if (type == GL_UNSIGNED_SHORT_5_6_5) { *cv = CV_565; return F_RGBA8; }
    if (type == GL_UNSIGNED_SHORT_4_4_4_4) { *cv = CV_4444; return F_RGBA8; }
    if (type == GL_UNSIGNED_SHORT_5_5_5_1) { *cv = CV_5551; return F_RGBA8; }
    int half = type == GL_HALF_FLOAT, fl = type == GL_FLOAT;
    int rg = format == GL_RED || format == GL_RG;
    switch (ifmt) {
        case GL_RGBA: case GL_RGBA8: case 4:
            if (rg && ifmt == GL_RGBA8) return F_RGBA8;
            if (fl) return F_RGBA32F;
            if (half) return F_RGBA16F;
            if (format == GL_BGRA) return F_BGRA8;
            if (format == GL_RGB) { *cv = CV_RGB8; return F_RGBA8; }
            return F_RGBA8;
        case GL_RGB: case GL_RGB8: case 3:
            if (rg && ifmt == GL_RGB8) return F_RGBA8;
            if (fl || half) { if (!rg) *cv = CV_NONE; return F_RGBA16F; }
            if (format == GL_RGBA || rg) return F_RGBA8;
            *cv = CV_RGB8; return F_RGBA8;
        case GL_BGRA: return F_BGRA8;
        case GL_RGBA4: case GL_RGB5_A1: case GL_RGB565: return F_RGBA8;   // glTexStorage2D's sized formats (no data: the uploads are converted by their type)
        case GL_SRGB8_ALPHA8: if (format == GL_BGRA && type == GL_UNSIGNED_BYTE) *cv = CV_SWAP_RB; return F_SRGBA8;
        case GL_RED: case GL_R8: return fl ? F_R32F : half ? F_R16F : F_R8;
        case GL_RG: case GL_RG8: return fl ? F_RG32F : half ? F_RG16F : F_RG8;
        case GL_LUMINANCE: case 1: return F_L8;
        case GL_ALPHA: return F_A8;
        case GL_LUMINANCE_ALPHA: case 2: return F_LA8;
        case GL_RGBA16F: if (fl && !rg) { *cv = CV_NONE; } return F_RGBA16F;
        case GL_RGB16F: if ((format && format != GL_RGBA) || (fl && !rg)) *cv = CV_NONE; return F_RGBA16F;
        case GL_RGBA32F: return F_RGBA32F;
        case GL_RGB32F: if (format && format != GL_RGBA) *cv = CV_NONE; return F_RGBA32F;
        case GL_R16F: return F_R16F;
        case GL_RG16F: return F_RG16F;
        case GL_R32F: return F_R32F;
        case GL_RG32F: return F_RG32F;
        case GL_R16UI: if (format != GL_RED_INTEGER || type != GL_UNSIGNED_SHORT) *cv = CV_NONE; return F_R16UI;
        case GL_RG32UI: if (format != GL_RG_INTEGER || type != GL_UNSIGNED_INT) *cv = CV_NONE; return F_RG32UI;
        case GL_RGBA32UI: if (format != GL_RGBA_INTEGER || type != GL_UNSIGNED_INT) *cv = CV_NONE; return F_RGBA32UI;
        case GL_R11F_G11F_B10F: if (type != GL_UNSIGNED_INT_10F_11F_11F_REV) *cv = CV_NONE; return F_RG11B10F;
        case GL_RGB10_A2: return F_RGB10A2;
        case GL_RGBA16: return F_RGBA16;
        case GL_DEPTH_COMPONENT16: return F_D16;
        case GL_DEPTH_COMPONENT: case GL_DEPTH_COMPONENT24: case GL_DEPTH_COMPONENT32: case GL_DEPTH_COMPONENT32F: if (type != GL_FLOAT) *cv = CV_NONE; return F_D32F;
        case GL_DEPTH_STENCIL: case GL_DEPTH24_STENCIL8: case GL_DEPTH32F_STENCIL8: *cv = CV_NONE; return F_D32FS8;
        case GL_STENCIL_INDEX8: *cv = CV_NONE; return F_S8;
        case GL_COMPRESSED_RGB_S3TC_DXT1: return F_BC1_RGB;
        case GL_COMPRESSED_RGBA_S3TC_DXT1: return F_BC1;
        case GL_COMPRESSED_RGBA_S3TC_DXT3: return F_BC2;
        case GL_COMPRESSED_RGBA_S3TC_DXT5: return F_BC3;
        case GL_COMPRESSED_SRGB_S3TC_DXT1: case GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT1: return F_BC1_SRGB;
        case GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT3: return F_BC2_SRGB;
        case GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT5: return F_BC3_SRGB;
        case GL_COMPRESSED_RED_RGTC1: return F_BC4;
        case GL_COMPRESSED_SIGNED_RED_RGTC1: return F_BC4S;
        case GL_COMPRESSED_RG_RGTC2: return F_BC5;
        case GL_COMPRESSED_SIGNED_RG_RGTC2: return F_BC5S;
        case GL_COMPRESSED_RGBA_BPTC_UNORM: return F_BC7;
        case GL_COMPRESSED_SRGB_ALPHA_BPTC_UNORM: return F_BC7_SRGB;
        case GL_COMPRESSED_RGB_BPTC_SIGNED_FLOAT: return F_BC6S;
        case GL_COMPRESSED_RGB_BPTC_UNSIGNED_FLOAT: return F_BC6U;
        case GL_COMPRESSED_R11_EAC: return F_EAC_R11;
        case GL_COMPRESSED_SIGNED_R11_EAC: return F_EAC_R11S;
        case GL_COMPRESSED_RG11_EAC: return F_EAC_RG11;
        case GL_COMPRESSED_SIGNED_RG11_EAC: return F_EAC_RG11S;
        case GL_COMPRESSED_RGB8_ETC2: return F_ETC2_RGB8;
        case GL_COMPRESSED_SRGB8_ETC2: return F_ETC2_SRGB8;
        case GL_COMPRESSED_RGB8_PUNCHTHROUGH_ALPHA1_ETC2: return F_ETC2_RGB8A1;
        case GL_COMPRESSED_SRGB8_PUNCHTHROUGH_ALPHA1_ETC2: return F_ETC2_SRGB8A1;
        case GL_COMPRESSED_RGBA8_ETC2_EAC: return F_EAC_RGBA8;
        case GL_COMPRESSED_SRGB8_ALPHA8_ETC2_EAC: return F_EAC_SRGBA8;
        case GL_COMPRESSED_RGBA_ASTC_4x4: return F_ASTC4;
        case GL_COMPRESSED_SRGB8_ALPHA8_ASTC_4x4: return F_ASTC4_SRGB;
    }
    return -1;
}
static size_t fmt_pitch(int f, uint32_t w) { const fmt_t *m = &g_fmt[f]; return (size_t)((w + m->bw - 1) / m->bw) * m->bytes; }
static size_t fmt_rows(int f, uint32_t h) { const fmt_t *m = &g_fmt[f]; return (h + m->bh - 1) / m->bh; }

static GLenum convert_pixel(int f, GLenum format, GLenum type, const void *data, uint8_t *out);

static const struct { GLenum type; uint8_t n, bytes, bits[4], rev; } packed_pixels[] = {
    {0x8032, 3, 1, {3, 3, 2}, 0}, {0x8362, 3, 1, {3, 3, 2}, 1},
    {GL_UNSIGNED_SHORT_5_6_5, 3, 2, {5, 6, 5}, 0}, {0x8364, 3, 2, {5, 6, 5}, 1},
    {GL_UNSIGNED_SHORT_4_4_4_4, 4, 2, {4, 4, 4, 4}, 0}, {0x8365, 4, 2, {4, 4, 4, 4}, 1},
    {GL_UNSIGNED_SHORT_5_5_5_1, 4, 2, {5, 5, 5, 1}, 0}, {0x8366, 4, 2, {5, 5, 5, 1}, 1},
    {0x8035, 4, 4, {8, 8, 8, 8}, 0}, {0x8367, 4, 4, {8, 8, 8, 8}, 1},
    {0x8036, 4, 4, {10, 10, 10, 2}, 0}, {GL_UNSIGNED_INT_2_10_10_10_REV, 4, 4, {10, 10, 10, 2}, 1},
};

static int packed_pixel_index(GLenum type) {
    for (unsigned i = 0; i < sizeof packed_pixels / sizeof *packed_pixels; i++)
        if (packed_pixels[i].type == type) return (int)i;
    return -1;
}

// Unpack row geometry for a client pointer or GL_PIXEL_UNPACK_BUFFER upload.
static size_t unpack_layout(uint32_t w, uint32_t h, GLenum format, GLenum type, int f, int cv, int *comps_out, int *tbytes_out, size_t *sp_out) {
    if (g_fmt[f].kind == K_BLOCK) {
        if (comps_out) *comps_out = 0;
        if (tbytes_out) *tbytes_out = 0;
        if (sp_out) *sp_out = 0;
        return fmt_pitch(f, w) * fmt_rows(f, h);
    }
    static const int comps_of[] = {[GL_RED - GL_RED] = 1, [GL_GREEN - GL_RED] = 1, [GL_BLUE - GL_RED] = 1, [GL_ALPHA - GL_RED] = 1, [GL_RGB - GL_RED] = 3, [GL_RGBA - GL_RED] = 4,
                                   [GL_LUMINANCE - GL_RED] = 1, [GL_LUMINANCE_ALPHA - GL_RED] = 2};
    int comps = format == GL_BGRA || format == GL_RGBA_INTEGER ? 4 : format == GL_RG || format == GL_RG_INTEGER ? 2 :
                format == GL_COLOR_INDEX || format == GL_DEPTH_COMPONENT || format == GL_RED_INTEGER ? 1 :
                format >= GL_RED && format <= GL_LUMINANCE_ALPHA ? comps_of[format - GL_RED] : 4;
    int tbytes = type == GL_FLOAT || type == GL_UNSIGNED_INT || type == GL_INT ? 4 : type == GL_HALF_FLOAT || type == GL_UNSIGNED_SHORT || type == GL_SHORT ? 2 : 1;
    if (cv == CV_565 || cv == CV_4444 || cv == CV_5551) { comps = 1; tbytes = 2; }
    else if (type == GL_UNSIGNED_INT_2_10_10_10_REV || type == GL_UNSIGNED_INT_10F_11F_11F_REV) { comps = 1; tbytes = 4; }
    else if (f == F_RG16) {
        int packed = packed_pixel_index(type);
        if (packed >= 0) { comps = 1; tbytes = packed_pixels[packed].bytes; }
        else if (type == 0x8c3e /* UNSIGNED_INT_5_9_9_9_REV */) { comps = 1; tbytes = 4; }
        else if (format == 0x80e0 /* GL_BGR */) comps = 3;
    }
    size_t row = (size_t)w * comps * tbytes;
    size_t sp = (size_t)(S.unpack_row ? S.unpack_row : w) * comps * tbytes;
    sp = (sp + S.unpack_align - 1) / S.unpack_align * S.unpack_align;
    if (comps_out) *comps_out = comps;
    if (tbytes_out) *tbytes_out = tbytes;
    if (sp_out) *sp_out = sp;
    __uint128_t need = (__uint128_t)(uint32_t)S.px[0] * sp + (__uint128_t)(uint32_t)S.px[1] * comps * tbytes + (__uint128_t)sp * (h ? h - 1 : 0) + row;   /*r70*/
    return w && h ? need > SIZE_MAX ? SIZE_MAX : (size_t)need : 0;
}

// The given pixels (GL unpack rules: rows of unpack_row or w pixels, each row aligned to unpack_align) → the Metal texture's bytes, rows packed. NULL data → zeros
static void *pixels_convert(const void *src, uint32_t w, uint32_t h, GLenum format, GLenum type, int f, int cv, size_t *pitch_out) {
    size_t dp = fmt_pitch(f, w), rows = fmt_rows(f, h);
    uint8_t *dst = zalloc(dp * rows + 1); *pitch_out = dp;
    if (!src) return dst;
    if (g_fmt[f].kind == K_BLOCK) { memcpy(dst, src, dp * rows); return dst; }   // compressed data has no unpack rows
    int comps, tbytes; size_t sp;
    unpack_layout(w, h, format, type, f, cv, &comps, &tbytes, &sp);
    if (cv == CV_COPY && (format == GL_RED || format == GL_RG) &&
        ((type >= GL_BYTE && type <= GL_FLOAT) || type == GL_HALF_FLOAT) &&
        (f == F_RGBA8 || f == F_SRGBA8 || f == F_RGBA16 || f == F_RGBA16F || f == F_RGBA32F))
        cv = CV_CONVERT;
    if (f == F_RG16 && (format != GL_RG || type != GL_UNSIGNED_SHORT)) cv = CV_CONVERT;
    const uint8_t *source = src + (size_t)S.px[0] * sp + (size_t)S.px[1] * comps * tbytes;   /* r70 */
    // GL_UNPACK_SWAP_BYTES: each 2- or 4-byte element of the source in the other byte order (DOOM 3's light images are RGB565 stored big-endian), swapped into a copy
    // of the rows as given, each row without its alignment padding
    uint8_t *swapped = NULL;
    if (S.unpack_swap && tbytes > 1 && h) {
        size_t row = (size_t)w * comps * tbytes; if (sp > (SIZE_MAX - row) / (h - 1 ? h - 1 : 1)) die("[gl] unpack swap size overflow"); swapped = malloc(sp * (h - 1) + row); if (!swapped) die("[gl] out of memory for the unpack swap");
        for (uint32_t y = 0; y < h; y++) for (size_t i = 0; i < row; i += tbytes) for (int b = 0; b < tbytes; b++) swapped[y * sp + i + b] = source[y * sp + i + tbytes - 1 - b];
        source = swapped;
    }
    for (uint32_t y = 0; y < h; y++) {
        const uint8_t *s = source + y * sp;
        uint8_t *d = dst + y * dp;
        switch (cv) {
            case CV_COPY: memcpy(d, s, umin((uint32_t)dp, (uint32_t)((size_t)w * comps * tbytes))); break;
            case CV_SWAP_RB: for (uint32_t x = 0; x < w; x++) { d[4 * x] = s[4 * x + 2]; d[4 * x + 1] = s[4 * x + 1]; d[4 * x + 2] = s[4 * x]; d[4 * x + 3] = s[4 * x + 3]; } break;
            case CV_RGB8: for (uint32_t x = 0; x < w; x++) { d[4 * x] = s[3 * x]; d[4 * x + 1] = s[3 * x + 1]; d[4 * x + 2] = s[3 * x + 2]; d[4 * x + 3] = 255; } break;
            case CV_CONVERT:
                if (type == GL_UNSIGNED_BYTE && (f == F_RGBA8 || f == F_SRGBA8)) {
                    for (uint32_t x = 0; x < w; x++) {
                        d[4 * x] = s[comps * x];
                        if (comps == 2) d[4 * x + 1] = s[comps * x + 1];
                        d[4 * x + 3] = 255;
                    }
                } else {
                    for (uint32_t x = 0; x < w; x++)
                        convert_pixel(f, format, type, s + (size_t)x * comps * tbytes, d + (size_t)x * g_fmt[f].bytes);
                }
                break;
            case CV_565: for (uint32_t x = 0; x < w; x++) { uint16_t v; memcpy(&v, s + 2 * x, 2); d[4 * x] = (v >> 11) * 255 / 31; d[4 * x + 1] = (v >> 5 & 63) * 255 / 63; d[4 * x + 2] = (v & 31) * 255 / 31; d[4 * x + 3] = 255; } break;
            case CV_4444: for (uint32_t x = 0; x < w; x++) { uint16_t v; memcpy(&v, s + 2 * x, 2); d[4 * x] = (v >> 12) * 17; d[4 * x + 1] = (v >> 8 & 15) * 17; d[4 * x + 2] = (v >> 4 & 15) * 17; d[4 * x + 3] = (v & 15) * 17; } break;
            case CV_5551: for (uint32_t x = 0; x < w; x++) { uint16_t v; memcpy(&v, s + 2 * x, 2); d[4 * x] = (v >> 11) * 255 / 31; d[4 * x + 1] = (v >> 6 & 31) * 255 / 31; d[4 * x + 2] = (v >> 1 & 31) * 255 / 31; d[4 * x + 3] = v & 1 ? 255 : 0; } break;
            case CV_INDEX:
                for (uint32_t x = 0; x < w; x++) {
                    int sh = S.index_shift < 0 ? 0 : S.index_shift > 24 ? 24 : S.index_shift;   /* shift guest fuera de [0,31]: UB */
                    int i = ((int)s[x] << sh) + S.index_offset; uint32_t c = S.npalette ? S.palette[i < 0 ? 0 : i >= S.npalette ? S.npalette - 1 : i] : 0xff000000u | s[x] * 0x10101u;
                    memcpy(d + 4 * x, &c, 4);
                }
                break;
        }
    }
    free(swapped);
    return dst;
}

// ---------- Textures ----------
static MTLSamplerAddressMode wrap_of(GLint w) {
    switch (w) { case GL_CLAMP_TO_EDGE: case GL_CLAMP: return MTLSamplerAddressModeClampToEdge; case GL_MIRRORED_REPEAT: return MTLSamplerAddressModeMirrorRepeat;
                 case GL_CLAMP_TO_BORDER: return MTLSamplerAddressModeClampToBorderColor; default: return MTLSamplerAddressModeRepeat; }
}
static void tex_init_params(tex_t *t, GLenum target) {
    t->target = target; t->sp = SAMP_P0; t->maxlv = 1000; t->smp_dirty = 1; t->fmt = -1;
    for (int c = 0; c < 4; c++) t->swz[c] = GL_RED + c;
}
static int tex_faces(const tex_t *t) { return t->target == GL_TEXTURE_CUBE_MAP ? 6 : 1; }
// The swizzle a texture is made with: its format's own (only where Metal's reading differs from GL's), then GL_TEXTURE_SWIZZLE_R..A over it
static MTLTextureSwizzleChannels tex_swz(const tex_t *t) {
    MTLTextureSwizzleChannels f = g_fmt[t->fmt].swz, o;
    const MTLTextureSwizzle src[4] = {f.red, f.green, f.blue, f.alpha};
    MTLTextureSwizzle out[4];
    for (int c = 0; c < 4; c++) { GLint p = t->swz[c]; out[c] = p >= GL_RED && p <= GL_ALPHA ? src[p - GL_RED] : p == GL_ONE ? MTLTextureSwizzleOne : MTLTextureSwizzleZero; }
    o.red = out[0]; o.green = out[1]; o.blue = out[2]; o.alpha = out[3];
    return o;
}
// The Metal sampler for parameters p sampling texture t: sampler states are shared, one per distinct set (the texture's level count and target are part of it)
static id<MTLSamplerState> samp_state(const samp_p *p, const tex_t *t) {
    typedef struct { GLint minf, magf, ws, wt, wr, cmp; float lo, hi, aniso, b, bias; } skey;
    static struct { skey k; __strong id<MTLSamplerState> s; } cache[256]; static int n;
    int mips = t->levels > 1;
    float top = mips ? (float)umin((uint32_t)t->maxlv, (uint32_t)t->levels - 1) : 0;
    skey k = {p->minf, p->magf, p->ws, p->wt, t->target == GL_TEXTURE_CUBE_MAP ? GL_CLAMP_TO_EDGE : p->wr, p->cmode ? p->cfunc : 0,
              mips ? fmaxf(0, fminf(top, p->minlod)) : 0, mips ? fmaxf(0, fminf(top, p->maxlod)) : 0, p->aniso,
              p->border[3] > 0.5f ? (p->border[0] > 0.5f ? 2.f : 1.f) : 0.f, fmaxf(-15, fminf(15, p->lodbias))};   // GL clamps the bias to GL_MAX_TEXTURE_LOD_BIAS
    for (int i = 0; i < n; i++) if (!memcmp(&cache[i].k, &k, sizeof k)) return cache[i].s;
    MTLSamplerDescriptor *d = [MTLSamplerDescriptor new];
    d.supportArgumentBuffers = YES;
    d.magFilter = k.magf == GL_NEAREST ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    d.minFilter = k.minf == GL_NEAREST || k.minf == GL_NEAREST_MIPMAP_NEAREST || k.minf == GL_NEAREST_MIPMAP_LINEAR ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    // a texture of one level samples level 0 whatever its minifying filter (GL would call it incomplete with a mipmap filter and sample black)
    d.mipFilter = !mips || k.minf == GL_NEAREST || k.minf == GL_LINEAR ? MTLSamplerMipFilterNotMipmapped :
                  k.minf == GL_NEAREST_MIPMAP_NEAREST || k.minf == GL_LINEAR_MIPMAP_NEAREST ? MTLSamplerMipFilterNearest : MTLSamplerMipFilterLinear;
    d.lodMinClamp = k.lo; d.lodMaxClamp = k.hi;   // GL_TEXTURE_MIN_LOD / MAX_LOD within the levels the texture has
    d.sAddressMode = wrap_of(k.ws); d.tAddressMode = wrap_of(k.wt); d.rAddressMode = wrap_of(k.wr);
    d.borderColor = k.b == 2.f ? MTLSamplerBorderColorOpaqueWhite : k.b == 1.f ? MTLSamplerBorderColorOpaqueBlack : MTLSamplerBorderColorTransparentBlack;
    d.maxAnisotropy = (NSUInteger)fmaxf(1, fminf(16, k.aniso));
    d.lodBias = k.bias;   // added to the level of detail a sample computes, as GL adds the texture's (Metal 4: macOS and iOS 26, the host's minimum)
    if (k.cmp) d.compareFunction = (MTLCompareFunction)(k.cmp - GL_NEVER);
    id<MTLSamplerState> s = [g_dev newSamplerStateWithDescriptor:d];
    if (n < 256) { cache[n].k = k; cache[n].s = s; n++; } else RED1("more than 256 distinct sampler parameter sets");
    return s;
}
// The Metal sampler a draw uses for texture t on a unit: the bound sampler object's parameters when there is one, else the texture's own (kept on the texture until they change)
static id<MTLSamplerState> tex_sampler(tex_t *t, so_t *so) {
    if (so) return samp_state(&so->sp, t);
    if (t->smp_dirty || !t->smp) { t->smp = samp_state(&t->sp, t); t->smp_dirty = 0; }
    return t->smp;
}
static void lv_free(level_t *l) { free(l->data); memset(l, 0, sizeof *l); }
static void tex_drop(tex_t *t) { for (int f = 0; f < 6; f++) for (int l = 0; l < MAXLV; l++) lv_free(&t->pend[f][l]); t->tex = t->linear_rt = nil; t->made = 0; t->defined = 0; t->levels = 0; t->gen++; }
static void texture_buffer_attach(tex_t *t, buf_t *b) {
    if (b != t->buffer) {
        if (b) b->refs++;
        buf_release(t->buffer);
        t->buffer = b;
    }
    t->tex = nil;
}
static void tex_free(tex_t *t) { texture_buffer_attach(t, NULL); tex_drop(t); t->smp = nil; free(t); }
static void tex_release(tex_t *t) { if (t && --t->refs == 0) tex_free(t); }
static void rb_free(rb_t *r) { r->tex = r->linear_rt = nil; free(r); }
static void rb_release(rb_t *r) { if (r && --r->refs == 0) rb_free(r); }
static void att_set(att_t *slot, att_t a) {
    if (a.kind == 1 && a.tex) a.tex->refs++;
    else if (a.kind == 2 && a.rb) a.rb->refs++;
    if (slot->kind == 1) tex_release(slot->tex);
    else if (slot->kind == 2) rb_release(slot->rb);
    *slot = a;
}
static void fb_release_attachments(fb_t *f) {
    if (!f) return;
    att_t none = {0};
    for (int i = 0; i < NGL_COLORS; i++) att_set(&f->col[i], none);
    att_set(&f->depth, none);
    att_set(&f->stencil, none);
}
/* r60: GL_MAX_SAMPLES se anunciaba 8 fijo y el renderbuffer multisample
 * nacía con 1 muestra; ahora el máximo es el del device (cap 8, como VK)
 * y el renderbuffer nace multisample de verdad. */
static int gl_max_samples(void) {
    dev_init();
    for (int s = 8; s > 1; s /= 2) if ([g_dev supportsTextureSampleCount:(NSUInteger)s]) return s;
    return 1;
}
static NSUInteger texture_buffer_limit(void) {
    NSUInteger limit = g_dev.maxBufferLength / 16;
    return limit < (1u << 28) ? limit : (1u << 28);
}
static id<MTLTexture> texture_buffer_view(id<MTLBuffer> b, MTLPixelFormat pf, size_t width, size_t elem, size_t off) {
    NSUInteger alignment = [g_dev minimumTextureBufferAlignmentForPixelFormat:pf];
    size_t pitch = (width * elem + alignment - 1) / alignment * alignment;
    if (off % alignment || off > b.length || pitch > b.length - off) { RED1("buffer texture: offset %zu + %zu bytes of aligned storage, has %zu", off, pitch, (size_t)b.length); return nil; }
    MTLTextureDescriptor *d = [MTLTextureDescriptor textureBufferDescriptorWithPixelFormat:pf width:width resourceOptions:b.resourceOptions usage:MTLTextureUsageShaderRead];
    return [b newTextureWithDescriptor:d offset:off bytesPerRow:pitch];
}
static id<MTLTexture> texture_buffer(tex_t *t) {
    buf_t *b = t ? t->buffer : NULL;
    if (b && b->mb) {
        const fmt_t *f = &g_fmt[t->fmt];
        uint64_t avail = t->buf_off < b->size ? b->size - t->buf_off : 0;   /* r64: el rango de glTexBufferRange */
        if (t->buf_size && t->buf_size < avail) avail = t->buf_size;
        size_t width = (size_t)(avail / f->bytes), limit = texture_buffer_limit();
        if (width > limit) width = limit;
        if (width) {
            // A storage replacement or a size change needs a new view. Already encoded draws keep the old one.
            if (!t->tex || t->tex.buffer != b->mb || t->tex.width != width || t->tex.bufferOffset != t->buf_off)
                t->tex = texture_buffer_view(b->mb, f->pf, width, f->bytes, (size_t)t->buf_off);
            if (t->tex) { b->use = g_serial; return t->tex; }
        }
    }
    if (!g_tbuf0) {
        NSUInteger align = [g_dev minimumTextureBufferAlignmentForPixelFormat:MTLPixelFormatRGBA32Float];
        id<MTLBuffer> black = [g_dev newBufferWithLength:(16 + align - 1) / align * align options:MTLResourceStorageModeShared];
        memset(black.contents, 0, black.length);
        ((float *)black.contents)[3] = 1;
        g_tbuf0 = texture_buffer_view(black, MTLPixelFormatRGBA32Float, 1, 16, 0);
    }
    return g_tbuf0;
}
static void tex_write(tex_t *t, int face, int lv, uint32_t x, uint32_t y, uint32_t z, uint32_t w, uint32_t h, const void *data, size_t pitch);
// Make the Metal texture from the levels given so far: as many levels as are given in a row from level 0 (and fit the size), or as glTexStorage said. rt: made for a framebuffer attachment
static int tex_make(tex_t *t, int rt) {
    if (t->made) return t->tex != nil;
    if (t->fmt < 0 || !t->w || !t->h) return 0;
    int faces = tex_faces(t), lv = 0, vol = t->target == GL_TEXTURE_3D, arr = t->target == GL_TEXTURE_2D_ARRAY;
    if ((arr || vol) && !t->d) return 0;
    uint32_t full = 1; for (uint32_t m = umax(umax(t->w, t->h), vol ? t->d : 1); m > 1; m >>= 1) full++;
    if (t->slevels) lv = (int)umin(umin((uint32_t)t->slevels, full), MAXLV);
    else {
        while (lv < MAXLV && lv < (int)full && (t->defined >> lv & 1)) {
            level_t *p = &t->pend[0][lv];
            uint32_t lw = umax(1, t->w >> lv), lh = umax(1, (faces == 6 ? t->w : t->h) >> lv);
            uint32_t ld = arr ? t->d : vol ? umax(1, t->d >> lv) : 1;
            if (p->w != lw || p->h != lh || (p->d && p->d != ld)) break;
            lv++;
        }
        if (!lv) lv = 1;
    }
    const fmt_t *m = &g_fmt[t->fmt];
    @autoreleasepool {
        MTLTextureDescriptor *td = [MTLTextureDescriptor new];
        td.textureType = faces == 6 ? MTLTextureTypeCube : vol ? MTLTextureType3D : arr ? MTLTextureType2DArray : MTLTextureType2D;
        td.pixelFormat = m->pf; td.width = t->w; td.height = faces == 6 ? t->w : t->h;
        if (vol) td.depth = umax(1, t->d); else if (arr) td.arrayLength = umax(1, t->d);
        td.mipmapLevelCount = lv;
        MTLTextureSwizzleChannels sw = tex_swz(t);
        int swz = sw.red != MTLTextureSwizzleRed || sw.green != MTLTextureSwizzleGreen || sw.blue != MTLTextureSwizzleBlue || sw.alpha != MTLTextureSwizzleAlpha;
        int data = 0; for (int f = 0; f < faces; f++) for (int l = 0; l < lv; l++) data |= t->pend[f][l].data != NULL;
        td.usage = MTLTextureUsageShaderRead | (m->kind != K_BLOCK && !swz ? MTLTextureUsageRenderTarget : 0);
        // a render target (first made as an attachment, with no data given): private, so Metal can compress it, and its uploads are blits (tex_write). Textures the CPU fills stay
        // shared: the movie planes, made with no data and filled by glTexSubImage2D every frame, are written in place once the GPU is done with them
        td.storageMode = m->kind == K_DEPTH || m->kind == K_DS || (rt && !data) ? MTLStorageModePrivate : MTLStorageModeShared;
        if (swz) td.swizzle = sw;
        if (swz && rt) RED1("texture %ux%u %s with a swizzle is a framebuffer attachment (Metal renders into no swizzled texture)", t->w, t->h, m->name);
        t->linear_rt = nil; t->tex = [g_dev newTextureWithDescriptor:td];
        if (!t->tex) { GLOG("[RED] texture %ux%u %s (%d levels) could not be made", t->w, t->h, m->name, lv); t->made = 1; return 0; }
        // The levels given so far go in through tex_write: a CPU write into a shared texture, a blit into a private one. Depth textures are always private, and a
        // glTexImage2D(GL_DEPTH_COMPONENT, ..., pixels) level was once freed here unwritten (only shared textures were filled). No command buffer has the new texture yet
        t->use = 0;
        for (int f = 0; f < faces; f++) for (int l = 0; l < lv; l++) {
            level_t *p = &t->pend[f][l];
            if (p->data) {
                size_t layer = p->pitch * fmt_rows(t->fmt, p->h);
                uint32_t slices = arr ? t->d : vol ? umax(1, t->d >> l) : 1;
                if (p->d && p->d < slices) slices = p->d;
                for (uint32_t k = 0; k < slices; k++)
                    tex_write(t, arr ? (int)k : f, l, 0, 0, vol ? k : 0, p->w, p->h, (uint8_t *)p->data + k * layer, p->pitch);
            }
        }
    }
    for (int f = 0; f < 6; f++) for (int l = 0; l < MAXLV; l++) lv_free(&t->pend[f][l]);
    t->levels = lv; t->made = 1; t->smp_dirty = 1;
    OLOG("texture %ux%u %s, %d levels%s", t->w, t->h, m->name, lv, faces == 6 ? ", cube" : "");
    return 1;
}
void *dm_gl_retain_texture_2d(uint32_t name) {
    gl_enter();
    tex_t *t = tex_of(name);
    id<MTLTexture> texture = t && t->target == GL_TEXTURE_2D && tex_make(t, 0) ? t->tex : nil;
    gl_leave();
    return (__bridge_retained void *)texture;
}
// Write one level's (or a part's) bytes into a made texture, in command order: a CPU write when no command buffer that may still read it is pending,
// else a blit from transient memory (in this frame's command buffer, after ending its render pass, when this frame used it; in a command buffer of its own otherwise).
// face: the cube face or array layer; z: the slice of a 3D texture
static void tex_write(tex_t *t, int face, int lv, uint32_t x, uint32_t y, uint32_t z, uint32_t w, uint32_t h, const void *data, size_t pitch) {
    g_n_up++;
    size_t rows = fmt_rows(t->fmt, h);
    if (t->use <= atomic_load(&g_done) && t->tex.storageMode == MTLStorageModeShared) {
        [t->tex replaceRegion:MTLRegionMake3D(x, y, z, w, h, 1) mipmapLevel:lv slice:face withBytes:data bytesPerRow:pitch bytesPerImage:t->target == GL_TEXTURE_3D ? pitch * rows : 0];
        return;
    }
    size_t off; id<MTLBuffer> st = arena_alloc(pitch * rows, &off);
    memcpy((uint8_t *)st.contents + off, data, pitch * rows);
    id<MTLCommandBuffer> cb;
    if (t->use >= g_serial) { pass_end(); cb = cb_get(); }
    else { cb = [g_q commandBuffer]; cb.label = @"gl upload"; }
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
    [b copyFromBuffer:st sourceOffset:off sourceBytesPerRow:pitch sourceBytesPerImage:pitch * rows sourceSize:MTLSizeMake(w, h, 1) toTexture:t->tex
       destinationSlice:face destinationLevel:lv destinationOrigin:MTLOriginMake(x, y, z)];
    [b endEncoding]; g_n_blit++;
    if (cb != g_cb) { dm_gfx_enter(); cb_commit_one(cb); dm_gfx_leave(); }   // no GPU work goes out while the app is in the background (dm_gfx_suspend)
}
static int tex_image_cube_face(GLenum target) { return target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z; }
static tex_t *tex_image_bound(GLenum target) {
    return target == GL_TEXTURE_2D || target == GL_TEXTURE_2D_ARRAY || target == GL_TEXTURE_3D || tex_image_cube_face(target) ? bound_tex(target) : NULL;
}
// glTexImage2D / glTexImage3D / glCompressedTexImage2D / glCompressedTexImage3D: the level's bytes, converted
static void tex_image(tex_t *t, GLenum target, GLint level, GLint ifmt, int f, uint32_t w, uint32_t h, uint32_t depth, void *conv, size_t pitch) {
    int face = tex_image_cube_face(target) ? (int)(target - GL_TEXTURE_CUBE_MAP_POSITIVE_X) : 0;
    if (!t || level < 0 || level >= MAXLV) { RED1("glTexImage target %#x level %d with no texture bound", target, level); free(conv); return; }
    uint32_t w0 = level ? w << level : w, h0 = level ? h << level : h, d0 = target == GL_TEXTURE_3D && level ? depth << level : depth;
    if (level == 0 && (t->fmt != f || t->w != w || t->h != h || t->d != depth) && (t->made || t->defined)) tex_drop(t);   // level 0 respecified: a new texture
    if (!t->made && !t->defined) { t->fmt = f; t->w = level ? umax(w0, 1) : w; t->h = level ? umax(h0, 1) : h; t->d = target == GL_TEXTURE_3D && level ? umax(d0, 1) : depth; }
    if (t->fmt != f) { RED1("texture level %d in format %s, its level 0 in %s", level, g_fmt[f].name, g_fmt[t->fmt].name); free(conv); return; }
    if (!level) t->ifmt = ifmt;
    if (t->made && level < t->levels && t->tex) {
        if (conv) for (uint32_t k = 0; k < depth; k++)
            tex_write(t, target == GL_TEXTURE_2D_ARRAY ? (int)k : face, level, 0, 0, target == GL_TEXTURE_3D ? k : 0, w, h, (uint8_t *)conv + k * pitch * fmt_rows(f, h), pitch);
        free(conv); return;
    }
    if (t->made) { RED1("texture level %d given after the texture was made with %d levels: ignored", level, t->levels); free(conv); return; }
    level_t *l = &t->pend[face][level]; lv_free(l);
    *l = (level_t){conv, pitch, pitch * fmt_rows(f, h) * depth, w, h, depth};
    int faces = t->target == GL_TEXTURE_CUBE_MAP ? 6 : 1, all = 1;
    for (int k = 0; k < faces; k++) all &= faces == 1 || t->pend[k][level].data != NULL || (level == 0 && !conv);
    if (all) t->defined |= 1 << level;
}

// ---------- Render passes ----------
// The pass being encoded: framebuffer name, its attachments' generation (a changed attachment ends the pass), clears waiting for the pass to begin
static struct { GLuint fb; uint64_t gen; int open, visibility; uint32_t w, h, samples; MTLPixelFormat cpf[NGL_COLORS], dpf, spf; } P;   /* r60: samples del pass */
static struct { int bits; uint8_t colors; double c[NGL_COLORS][4]; double d;   /* r64: double guarda exacto un clear uiv/iv de 32 bits; float lo redondeaba */ int s; GLuint fb; } g_pend_clear;
static struct { void *pso; void *dss; int cull, wind, fill, clip, vp[4], sc[4], sref[2];   /* r62: clip */ float pf, pu, dn, df, blend_c[4]; } E;   // encoder state set so far (NULL / -1 = unset)

// One visibility result per render pass. Queries sharing the pass retain the same sample count and combine their passes after completion.
typedef struct {
    GLenum target; int deleted; uint64_t serial, result; GLuint name;   /* r65: CURRENT_QUERY */
    __strong NSMutableArray<id<MTLBuffer>> *passes;
    __strong id<MTLCommandBuffer> timestamp;
} gl_query_t;
NAMES(gl_query_t, g_queries, g_nqueries, g_capqueries)
static gl_query_t *g_active_query[3];
static id<MTLBuffer> query_buffer(void) {
    if (!g_active_query[0] && !g_active_query[1] && !g_active_query[2]) return nil;
    id<MTLBuffer> b = [g_dev newBufferWithLength:sizeof(uint64_t) options:MTLResourceStorageModeShared];
    if (!b) die("[gl] cannot allocate a visibility result");
    *(uint64_t *)b.contents = 0;
    for (int i = 0; i < 3; i++) if (g_active_query[i]) {
        [g_active_query[i]->passes addObject:b];
        g_active_query[i]->serial = g_serial;
    }
    return b;
}

static void query_count(int enabled) {
    if (P.visibility) [g_enc setVisibilityResultMode:enabled ? MTLVisibilityResultModeCounting : MTLVisibilityResultModeDisabled offset:0];
}

static id<MTLTexture> att_tex(const att_t *a, uint64_t *gen) {
    if (a->kind == 1) { tex_t *t = a->tex; if (!t) return nil; if (!t->made) tex_make(t, 1); *gen += t->gen; t->use = g_serial; return t->tex; }
    if (a->kind == 2) { rb_t *r = a->rb; if (!r) return nil; *gen += r->gen; return r->tex; }
    return nil;
}
// Sampling keeps the texture's sRGB format. Framebuffer writes and destination blending use
// that format only while GL_FRAMEBUFFER_SRGB is enabled; otherwise the same bytes are linear.
static id<MTLTexture> color_attachment(const att_t *a, id<MTLTexture> image) {
    if (S.srgb || image.pixelFormat != MTLPixelFormatRGBA8Unorm_sRGB) return image;
    tex_t *t = a->kind == 1 ? a->tex : NULL;
    rb_t *r = a->kind == 2 ? a->rb : NULL;
    id<MTLTexture> view = t ? t->linear_rt : r ? r->linear_rt : nil;
    if (!view) {
        view = [image newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm];
        if (!view) die("[gl] cannot make the linear view of an sRGB colour attachment");
        if (t) t->linear_rt = view; else if (r) r->linear_rt = view;
    }
    return view;
}
static uint64_t fb_gen(GLuint fb) {
    fb_t *f = fb_of(fb); if (!f) return 0;
    uint64_t g = f->gen;
    for (int i = 0; i < NGL_COLORS; i++) if (f->draw[i]) att_tex(&f->col[f->draw[i] - 1], &g);
    att_tex(&f->depth, &g); att_tex(&f->stencil, &g);
    return g;
}
/* r44: nivel/cara guardados al attach se usaban luego en shifts y descriptores Metal sin revalidar
 * contra la textura real (que puede definirse después del attach, o con menos niveles/capas). */
static int att_tex_ok(id<MTLTexture> t, int level, int face) {
    if (!t || level < 0 || (NSUInteger)level >= t.mipmapLevelCount || face < 0) return 0;
    NSUInteger slices = t.textureType == MTLTextureType3D ? umax(1, (uint32_t)t.depth >> level) : t.arrayLength;
    return (NSUInteger)face < slices;
}
// The size of a framebuffer (its first attachment's level), 0 when it has none
static void fb_size(GLuint fb, uint32_t *w, uint32_t *h) {
    *w = *h = 0;
    if (!fb) { *w = g_win.w; *h = g_win.h; return; }
    fb_t *f = fb_of(fb); if (!f) return;
    const att_t *a = f->depth.kind ? &f->depth : &f->stencil;
    for (int i = 0; i < NGL_COLORS; i++) if (f->col[i].kind) { a = &f->col[i]; break; }
    uint64_t g = 0;
    id<MTLTexture> t = att_tex(a, &g); if (att_tex_ok(t, a->level, a->face)) { *w = umax(1, (uint32_t)t.width >> a->level); *h = umax(1, (uint32_t)t.height >> a->level); }
}
static void pass_end(void) {
    if (g_enc) { [g_enc endEncoding]; g_enc = nil; }
    P.open = P.visibility = 0;
}
static void enc_reset(void) { memset(&E, 0, sizeof E); E.cull = E.wind = E.fill = E.clip = E.sref[0] = E.sref[1] = -1;   /* r62 */ E.vp[2] = E.sc[2] = -1; E.pf = E.pu = E.dn = E.df = E.blend_c[0] = NAN; }
// A partial clear can bind one draw buffer at output 0 for the clear shader.
// Ordinary draws use the framebuffer's full draw table (only == -1).
static void pass_begin(int only) {
    @autoreleasepool {
        id<MTLCommandBuffer> cb = cb_get();
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        id<MTLTexture> d = nil, s = nil; int dl = 0, sl = 0, df = 0, sf = 0;   /* r45: cara/capa guardada */
        uint64_t gen = 0;
        fb_t *f = fb_of(S.fb);
        if (!S.fb) {
            if (!g_win.made) { int w, h; dm_vi_layer_size(&w, &h); win_make(w > 0 ? w : 1280, h > 0 ? h : 720); }
            d = s = g_win.ds;
        } else {
            if (f) {
                d = att_tex(&f->depth, &gen); s = att_tex(&f->stencil, &gen);
                dl = f->depth.level; sl = f->stencil.level; df = f->depth.face; sf = f->stencil.face;
                gen += f->gen;
            }
            if (d && d.pixelFormat != MTLPixelFormatDepth32Float && d.pixelFormat != MTLPixelFormatDepth16Unorm && d.pixelFormat != MTLPixelFormatDepth32Float_Stencil8) d = nil;
            if (s && s.pixelFormat != MTLPixelFormatDepth32Float_Stencil8 && s.pixelFormat != MTLPixelFormatStencil8) s = nil;
            if (d && !att_tex_ok(d, dl, f->depth.face)) d = nil;   /* r44 */
            if (s && !att_tex_ok(s, sl, f->stencil.face)) s = nil;
            // a depth / stencil texture attached as GL's depth attachment alone (or stencil alone) is both of Metal's: its pixel format has both, and the pipelines say so
            if (d && !s && d.pixelFormat == MTLPixelFormatDepth32Float_Stencil8) { s = d; sl = dl; sf = df; }
            else if (s && !d && s.pixelFormat == MTLPixelFormatDepth32Float_Stencil8) { d = s; dl = sl; df = sf; }
        }
        int pc = g_pend_clear.fb == S.fb ? g_pend_clear.bits : 0;
        id<MTLTexture> first = nil; int first_lv = 0;
        memset(P.cpf, 0, sizeof P.cpf);
        for (int i = 0; i < NGL_COLORS; i++) {
            if (only >= 0 && only != i) continue;
            const att_t *att = f && f->draw[i] ? &f->col[f->draw[i] - 1] : NULL;
            id<MTLTexture> c = att ? color_attachment(att, att_tex(att, &gen)) : !S.fb && !i && S.default_draw ? win_color_attachment() : nil;
            if (!c) continue;
            int loc = only < 0 ? i : 0, cl = att ? att->level : 0, cs = att ? att->face : 0;
            if (att && !att_tex_ok(c, cl, cs)) continue;   /* r44: nivel/cara fuera de la textura real */
            /* r60: attachments con distinto sampleCount en un pass abortan
             * en la validación Metal (fb_check ya lo llama incompleto; el
             * guest que dibuja sin comprobar no debe tumbar el host). */
            if (first && c.sampleCount != first.sampleCount) { RED1("framebuffer colour attachment %d has %lu samples, the first has %lu", i, (unsigned long)c.sampleCount, (unsigned long)first.sampleCount); continue; }
            MTLRenderPassColorAttachmentDescriptor *a = rp.colorAttachments[loc]; a.texture = c; a.level = cl; a.storeAction = MTLStoreActionStore;
            if (c.textureType == MTLTextureType3D) a.depthPlane = cs; else a.slice = cs;
            if ((pc & GL_COLOR_BUFFER_BIT) && (g_pend_clear.colors & (1u << i))) {
                const double *v = g_pend_clear.c[i]; a.loadAction = MTLLoadActionClear; a.clearColor = MTLClearColorMake(v[0], v[1], v[2], v[3]);
            }
            else a.loadAction = MTLLoadActionLoad;
            P.cpf[loc] = c.pixelFormat;
            if (!first) { first = c; first_lv = cl; }
        }
        /* r60: el sampleCount del pass manda en el PSO; depth/stencil que
         * no casan se caen con RED en vez de abortar al crear el encoder. */
        P.samples = (uint32_t)(first ? first.sampleCount : d ? d.sampleCount : s ? s.sampleCount : 1);
        if (d && d.sampleCount != P.samples) { RED1("framebuffer depth has %lu samples, colour has %u", (unsigned long)d.sampleCount, P.samples); d = nil; }
        if (s && s.sampleCount != P.samples) { RED1("framebuffer stencil has %lu samples, colour has %u", (unsigned long)s.sampleCount, P.samples); s = nil; }
        if (d) {
            /* r45: la cara/capa guardada se validaba (r44) pero nunca se
             * aplicaba: un depth de capa 3 se renderizaba en la 0. */
            rp.depthAttachment.texture = d; rp.depthAttachment.level = dl; rp.depthAttachment.storeAction = MTLStoreActionStore;
            if (d.textureType == MTLTextureType3D) rp.depthAttachment.depthPlane = df; else rp.depthAttachment.slice = df;
            if (pc & GL_DEPTH_BUFFER_BIT) { rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.clearDepth = g_pend_clear.d; }
            else rp.depthAttachment.loadAction = MTLLoadActionLoad;
        }
        if (s) {
            rp.stencilAttachment.texture = s; rp.stencilAttachment.level = sl; rp.stencilAttachment.storeAction = MTLStoreActionStore;
            if (s.textureType == MTLTextureType3D) rp.stencilAttachment.depthPlane = sf; else rp.stencilAttachment.slice = sf;   /* r45 */
            if (pc & GL_STENCIL_BUFFER_BIT) { rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.clearStencil = g_pend_clear.s; }
            else rp.stencilAttachment.loadAction = MTLLoadActionLoad;
        }
        if (g_pend_clear.fb == S.fb) { g_pend_clear.bits = 0; g_pend_clear.colors = 0; }
        if (!first && !d && !s) { RED1("framebuffer %u has no usable attachment", S.fb); return; }
        id<MTLTexture> any = first ? first : d ? d : s; int lv = first ? first_lv : d ? dl : sl;
        P.w = umax(1, (uint32_t)any.width >> lv); P.h = umax(1, (uint32_t)any.height >> lv);
        if (!first) { rp.renderTargetWidth = P.w; rp.renderTargetHeight = P.h; }
        P.dpf = d ? d.pixelFormat : MTLPixelFormatInvalid; P.spf = s ? s.pixelFormat : MTLPixelFormatInvalid;
        id<MTLBuffer> visibility = query_buffer();
        if (visibility) rp.visibilityResultBuffer = visibility;
        g_enc = [cb renderCommandEncoderWithDescriptor:rp];
        P.fb = S.fb; P.gen = gen; P.open = 1; g_n_pass++;
        P.visibility = visibility != nil;
        query_count(1);
        enc_reset();
    }
}
// The encoder for the bound framebuffer (a new pass when the binding or an attachment changed)
static int pass_ensure(void) {
    if (P.open && P.fb == S.fb && (!S.fb || fb_gen(S.fb) == P.gen)) return 1;
    pass_end(); pass_begin(-1);
    return P.open;
}
// Clears no draw followed: a pass that only clears
static void clears_flush(void) {
    if (g_pend_clear.bits) { GLuint keep = S.fb; S.fb = g_pend_clear.fb; pass_end(); pass_begin(-1); pass_end(); S.fb = keep; }
}
// Detach a deleted texture (kind=1) or renderbuffer (kind=2) from a currently bound framebuffer,
// flushing any pending clear on that framebuffer and closing an open pass first.
static void fb_detach_obj(GLuint fb, int kind, const void *obj) {
    fb_t *f = fb_of(fb);
    if (!f || !obj) return;
    int hit = 0;
    for (int i = 0; i < NGL_COLORS; i++)
        if (f->col[i].kind == kind && (kind == 1 ? (const void *)f->col[i].tex : (const void *)f->col[i].rb) == obj) hit = 1;
    if (f->depth.kind == kind && (kind == 1 ? (const void *)f->depth.tex : (const void *)f->depth.rb) == obj) hit = 1;
    if (f->stencil.kind == kind && (kind == 1 ? (const void *)f->stencil.tex : (const void *)f->stencil.rb) == obj) hit = 1;
    if (!hit) return;
    if (g_pend_clear.bits && g_pend_clear.fb == fb) clears_flush();
    if (P.open && P.fb == fb) pass_end();
    att_t none = {0};
    for (int i = 0; i < NGL_COLORS; i++)
        if (f->col[i].kind == kind && (kind == 1 ? (const void *)f->col[i].tex : (const void *)f->col[i].rb) == obj) att_set(&f->col[i], none);
    if (f->depth.kind == kind && (kind == 1 ? (const void *)f->depth.tex : (const void *)f->depth.rb) == obj) att_set(&f->depth, none);
    if (f->stencil.kind == kind && (kind == 1 ? (const void *)f->stencil.tex : (const void *)f->stencil.rb) == obj) att_set(&f->stencil, none);
    f->gen++;
}

// ---------- Pipelines ----------
static MTLVertexFormat vfmt_of(const vattr_t *a) {
    int n = a->size < 1 ? 1 : a->size > 4 ? 4 : a->size, no = a->norm;
    static const MTLVertexFormat fl[] = {MTLVertexFormatFloat, MTLVertexFormatFloat2, MTLVertexFormatFloat3, MTLVertexFormatFloat4},
        hf[] = {MTLVertexFormatHalf, MTLVertexFormatHalf2, MTLVertexFormatHalf3, MTLVertexFormatHalf4},
        ub[] = {MTLVertexFormatUChar, MTLVertexFormatUChar2, MTLVertexFormatUChar3, MTLVertexFormatUChar4},
        ubn[] = {MTLVertexFormatUCharNormalized, MTLVertexFormatUChar2Normalized, MTLVertexFormatUChar3Normalized, MTLVertexFormatUChar4Normalized},
        sb[] = {MTLVertexFormatChar, MTLVertexFormatChar2, MTLVertexFormatChar3, MTLVertexFormatChar4},
        sbn[] = {MTLVertexFormatCharNormalized, MTLVertexFormatChar2Normalized, MTLVertexFormatChar3Normalized, MTLVertexFormatChar4Normalized},
        us[] = {MTLVertexFormatUShort, MTLVertexFormatUShort2, MTLVertexFormatUShort3, MTLVertexFormatUShort4},
        usn[] = {MTLVertexFormatUShortNormalized, MTLVertexFormatUShort2Normalized, MTLVertexFormatUShort3Normalized, MTLVertexFormatUShort4Normalized},
        ss[] = {MTLVertexFormatShort, MTLVertexFormatShort2, MTLVertexFormatShort3, MTLVertexFormatShort4},
        ssn[] = {MTLVertexFormatShortNormalized, MTLVertexFormatShort2Normalized, MTLVertexFormatShort3Normalized, MTLVertexFormatShort4Normalized},
        ui[] = {MTLVertexFormatUInt, MTLVertexFormatUInt2, MTLVertexFormatUInt3, MTLVertexFormatUInt4},
        si[] = {MTLVertexFormatInt, MTLVertexFormatInt2, MTLVertexFormatInt3, MTLVertexFormatInt4};
    switch (a->type) {
        case GL_FLOAT: return fl[n - 1];
        case GL_HALF_FLOAT: return hf[n - 1];
        case GL_UNSIGNED_BYTE: return no ? ubn[n - 1] : ub[n - 1];
        case GL_BYTE: return no ? sbn[n - 1] : sb[n - 1];
        case GL_UNSIGNED_SHORT: return no ? usn[n - 1] : us[n - 1];
        case GL_SHORT: return no ? ssn[n - 1] : ss[n - 1];
        case GL_UNSIGNED_INT: if (no) RED1("normalized 32-bit integer attribute: Metal has no such vertex format (read unnormalized)"); return ui[n - 1];   /* r62 */
        case GL_INT: if (no) RED1("normalized 32-bit integer attribute: Metal has no such vertex format (read unnormalized)"); return si[n - 1];   /* r62 */
        case GL_INT_2_10_10_10_REV: return a->size == 4 && no ? MTLVertexFormatInt1010102Normalized : MTLVertexFormatInvalid;
        case GL_UNSIGNED_INT_2_10_10_10_REV: return a->size == 4 && no ? MTLVertexFormatUInt1010102Normalized : MTLVertexFormatInvalid;
    }
    return MTLVertexFormatInvalid;
}
// Bytes per component (packed 2_10_10_10_REV is 4 components in 4 bytes, so 1 byte/component yields 4 bytes when multiplied by size 4)
static int vtype_bytes(GLenum t) { return t == GL_FLOAT || t == GL_INT || t == GL_UNSIGNED_INT ? 4 : t == GL_HALF_FLOAT || t == GL_SHORT || t == GL_UNSIGNED_SHORT ? 2 : 1; }
// What a draw's pipeline takes of an attribute (vertex slot s): its format, and its binding's stride and divisor. Stride 0 is a constant fetch (pso_get),
// which has no divisor, so one pipeline serves either
static void vkey_set(pkey_t *k, int s, const vattr_t *a, const vbind_t *b) {
    k->vf[s] = (uint32_t)vfmt_of(a); k->stride[s] = (uint16_t)b->stride; k->div[s] = b->stride ? b->div : 0;
}
static MTLBlendFactor bf_of(GLenum f) {
    switch (f) {
        case 0: return MTLBlendFactorZero; case 1: return MTLBlendFactorOne;
        case GL_SRC_COLOR: return MTLBlendFactorSourceColor; case GL_ONE_MINUS_SRC_COLOR: return MTLBlendFactorOneMinusSourceColor;
        case GL_SRC_ALPHA: return MTLBlendFactorSourceAlpha; case GL_ONE_MINUS_SRC_ALPHA: return MTLBlendFactorOneMinusSourceAlpha;
        case GL_DST_ALPHA: return MTLBlendFactorDestinationAlpha; case GL_ONE_MINUS_DST_ALPHA: return MTLBlendFactorOneMinusDestinationAlpha;
        case GL_DST_COLOR: return MTLBlendFactorDestinationColor; case GL_ONE_MINUS_DST_COLOR: return MTLBlendFactorOneMinusDestinationColor;
        case GL_SRC_ALPHA_SATURATE: return MTLBlendFactorSourceAlphaSaturated;
        case 0x8001: return MTLBlendFactorBlendColor; case 0x8002: return MTLBlendFactorOneMinusBlendColor; case 0x8003: return MTLBlendFactorBlendAlpha; case 0x8004: return MTLBlendFactorOneMinusBlendAlpha;
        /* r61: dual-source (core desde 3.3, versión anunciada 4.5) caía a GL_ONE en silencio vía bcode/bdecode */
        case 0x88f9: return MTLBlendFactorSource1Color; case 0x88fa: return MTLBlendFactorOneMinusSource1Color;
        case 0x88fb: return MTLBlendFactorSource1Alpha; case 0x88fc: return MTLBlendFactorOneMinusSource1Alpha;
    }
    RED1("blend factor %#x not mapped", f); return MTLBlendFactorOne;
}
static MTLBlendOperation beq_of(GLenum e) {
    switch (e) { case GL_FUNC_SUBTRACT: return MTLBlendOperationSubtract; case GL_FUNC_REVERSE_SUBTRACT: return MTLBlendOperationReverseSubtract;
                 case GL_MIN: return MTLBlendOperationMin; case GL_MAX: return MTLBlendOperationMax; default: return MTLBlendOperationAdd; }
}
static uint8_t bcode(GLenum f) { return f < 2 ? (uint8_t)f : f >= GL_SRC_COLOR && f <= GL_SRC_ALPHA_SATURATE ? (uint8_t)(f - GL_SRC_COLOR + 2) : f >= 0x8001 && f <= 0x8004 ? (uint8_t)(f - 0x8001 + 11) : f >= 0x88f9 && f <= 0x88fc ? (uint8_t)(f - 0x88f9 + 15) : 19; }   /* r61: 15-18 dual-source */
static GLenum bdecode(uint8_t c) { return c < 2 ? c : c < 11 ? GL_SRC_COLOR + c - 2 : c < 15 ? 0x8001 + c - 11 : c < 19 ? 0x88f9 + c - 15 : 1; }   /* r61 */
static MTLColorWriteMask mtl_color_mask(unsigned m) {
    return (m & 1 ? MTLColorWriteMaskRed : 0) | (m & 2 ? MTLColorWriteMaskGreen : 0) |
           (m & 4 ? MTLColorWriteMaskBlue : 0) | (m & 8 ? MTLColorWriteMaskAlpha : 0);
}
static int color_is_uint(MTLPixelFormat pf) { return pf == MTLPixelFormatR16Uint || pf == MTLPixelFormatRG32Uint || pf == MTLPixelFormatRGBA32Uint; }

static id<MTLRenderPipelineState> pso_get(prog_t *p, const pkey_t *k) {
    for (int i = 0; i < p->npc; i++) if (!memcmp(&p->pc[i].k, k, sizeof *k)) return (__bridge id<MTLRenderPipelineState>)p->pc[i].pso;
    id<MTLRenderPipelineState> pso = nil;
    @autoreleasepool {
        MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
        pd.vertexFunction = p->fn[0];
        pd.fragmentFunction = !k->dpf && p->no_depth ? p->no_depth : p->fn[1];
        MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
        const shinfo *vs = p->si[0];
        for (int i = 0; i < vs->na; i++) {
            int s = vs->a[i].slot;
            if (k->vf[s]) {
                vd.attributes[s].format = (MTLVertexFormat)k->vf[s]; vd.attributes[s].offset = 0; vd.attributes[s].bufferIndex = 30 - s;
                if (!k->stride[s]) {   // a binding of stride 0: every vertex and instance reads its first element, as a disabled array's value is read
                    vd.layouts[30 - s].stride = 16; vd.layouts[30 - s].stepFunction = MTLVertexStepFunctionConstant; vd.layouts[30 - s].stepRate = 0;
                } else {
                    vd.layouts[30 - s].stride = k->stride[s];
                    if (k->div[s]) { vd.layouts[30 - s].stepFunction = MTLVertexStepFunctionPerInstance; vd.layouts[30 - s].stepRate = k->div[s]; }
                    else vd.layouts[30 - s].stepFunction = MTLVertexStepFunctionPerVertex;
                }
            } else {   // a disabled array: the attribute's current value (glVertexAttrib4f; (0, 0, 0, 1) by default)
                vd.attributes[s].format = MTLVertexFormatFloat4; vd.attributes[s].offset = 0; vd.attributes[s].bufferIndex = 30 - s;
                vd.layouts[30 - s].stride = 16; vd.layouts[30 - s].stepFunction = MTLVertexStepFunctionConstant; vd.layouts[30 - s].stepRate = 0;
            }
        }
        pd.vertexDescriptor = vd;
        for (int i = 0; i < NGL_COLORS; i++) if (k->cpf[i]) {
            MTLRenderPipelineColorAttachmentDescriptor *ca = pd.colorAttachments[i];
            ca.pixelFormat = (MTLPixelFormat)k->cpf[i];
            ca.writeMask = p->fn[1] ? mtl_color_mask(k->mask[i]) : MTLColorWriteMaskNone;
            if (k->blend[i] && !color_is_uint(ca.pixelFormat)) {   /* r63: por attachment */
                ca.blendingEnabled = YES;
                ca.sourceRGBBlendFactor = bf_of(bdecode(k->bsrc[i])); ca.destinationRGBBlendFactor = bf_of(bdecode(k->bdst[i]));
                ca.sourceAlphaBlendFactor = bf_of(bdecode(k->bsa[i])); ca.destinationAlphaBlendFactor = bf_of(bdecode(k->bda[i]));
                ca.rgbBlendOperation = (MTLBlendOperation)k->eqc[i]; ca.alphaBlendOperation = (MTLBlendOperation)k->eqa[i];
            }
        }
        pd.depthAttachmentPixelFormat = (MTLPixelFormat)k->dpf; pd.stencilAttachmentPixelFormat = (MTLPixelFormat)k->spf;
        pd.rasterSampleCount = k->samples ? k->samples : 1;   /* r60: sin esto un pass MSAA casaba un PSO de 1 muestra */
        pd.alphaToCoverageEnabled = k->a2c && pd.rasterSampleCount > 1;   /* r61: gemelo VK/NVN; sin MSAA no es válido en Metal (r58) */
        pd.alphaToOneEnabled = k->a2one && pd.rasterSampleCount > 1;   /* r63: SAMPLE_ALPHA_TO_ONE se aceptaba sin servir («Metal no tiene» era falso: alphaToOneEnabled) */
        NSError *err = nil;
        pso = [g_dev newRenderPipelineStateWithDescriptor:pd error:&err];
        if (!pso) { static int n; if (n++ < 20) GLOG("[RED] cannot build the pipeline (vs %s, fs %s): %s", p->si[0]->key, p->si[1]->key, err.localizedDescription.UTF8String); }
        else g_n_pso++;
    }
    if (p->npc == p->cappc) { int ncap = p->cappc ? p->cappc * 2 : 4; void *grown = realloc(p->pc, ncap * sizeof *p->pc); if (!grown) die("[gl] out of memory for the pipeline cache"); p->pc = grown; p->cappc = ncap; }
    p->pc[p->npc].k = *k; p->pc[p->npc].pso = pso ? (__bridge_retained void *)pso : NULL; p->npc++;
    return pso;
}
static id<MTLDepthStencilState> dss_get(void) {
    typedef struct { GLenum sf, s1, s2, s3; GLuint rm, wm; } dface;
    typedef struct { uint8_t dt, dm, st; GLenum df; dface f[2]; } dkey;
    static struct { dkey k; __strong id<MTLDepthStencilState> s; } cache[128]; static int n;
    dkey k; memset(&k, 0, sizeof k);   // padding too: the cache compares whole keys
    k.dt = S.depth && P.dpf; k.dm = S.dmask && S.depth && P.dpf; k.st = S.stencil && P.spf; k.df = S.depth ? S.dfunc : 0;
    if (k.st) for (int i = 0; i < 2; i++) { const stface_t *f = &S.st[i]; k.f[i] = (dface){f->func, f->fail, f->zfail, f->pass, f->mask & 0xff, f->wmask & 0xff}; }
    for (int i = 0; i < n; i++) if (!memcmp(&cache[i].k, &k, sizeof k)) return cache[i].s;
    MTLDepthStencilDescriptor *d = [MTLDepthStencilDescriptor new];
    if (k.dt) { d.depthCompareFunction = (MTLCompareFunction)(k.df - GL_NEVER); d.depthWriteEnabled = k.dm; }
    if (k.st) for (int fc = 0; fc < 2; fc++) {   // GL's front faces are Metal's (enc_state reverses the winding with the y flip)
        const dface *f = &k.f[fc];
        MTLStencilDescriptor *s = [MTLStencilDescriptor new];
        static const struct { GLenum gl; MTLStencilOperation m; } ops[] = {{GL_KEEP, MTLStencilOperationKeep}, {0, MTLStencilOperationZero}, {GL_REPLACE, MTLStencilOperationReplace},
            {GL_INCR, MTLStencilOperationIncrementClamp}, {GL_DECR, MTLStencilOperationDecrementClamp}, {GL_INVERT, MTLStencilOperationInvert},
            {GL_INCR_WRAP, MTLStencilOperationIncrementWrap}, {GL_DECR_WRAP, MTLStencilOperationDecrementWrap}};
        MTLStencilOperation o[3] = {MTLStencilOperationKeep, MTLStencilOperationKeep, MTLStencilOperationKeep}; GLenum g[3] = {f->s1, f->s2, f->s3};
        for (int j = 0; j < 3; j++) for (size_t i = 0; i < sizeof ops / sizeof *ops; i++) if (ops[i].gl == g[j]) o[j] = ops[i].m;
        s.stencilCompareFunction = (MTLCompareFunction)(f->sf - GL_NEVER); s.stencilFailureOperation = o[0]; s.depthFailureOperation = o[1]; s.depthStencilPassOperation = o[2];
        s.readMask = f->rm; s.writeMask = f->wm;
        if (fc) d.backFaceStencil = s; else d.frontFaceStencil = s;
    }
    id<MTLDepthStencilState> st = [g_dev newDepthStencilStateWithDescriptor:d];
    if (n < 128) { cache[n].k = k; cache[n].s = st; n++; } else RED1("more than 128 depth / stencil states");
    return st;
}

// ---------- Fixed function ----------
// OpenGL 1.x draws with no program current. UnMetal (Unepic Games' engine, SDK 14.3) does nothing else: its loader asks eglGetProcAddress for 26 GL names, and its code calls
// glVertexPointer / glColorPointer / glTexCoordPointer on client arrays, glMatrixMode / glLoadIdentity / glRotatef, glTexEnvi / glTexEnvf and glDrawArrays, and never
// glCreateShader (dm/tools/loader_census.py). The arrays are attributes of the vertex array at NVIDIA's aliased numbers (0 the vertex, 2 the normal, 3 the colour, 8 + n texture
// unit n's coordinates), as its compatibility driver keeps them, so a draw reads them as it reads any attribute (client memory copied per draw, a buffer bound as it is), and a
// disabled one reads its current value (glColor*: white at start; texture coordinates (0, 0, 0, 1)). The program is the layer's own (dm/gfx/msl/gl_ff.metal), its two uniform
// blocks written before each draw from the matrix stacks, the texture environment and the alpha test. Implemented: texture unit 0, no lighting, no fog, no texture coordinate
// generation; a game that turns one of those on gets a red line
enum { GL_MODELVIEW = 0x1700, GL_PROJECTION, GL_TEXTURE, GL_VERTEX_ARRAY = 0x8074, GL_NORMAL_ARRAY, GL_COLOR_ARRAY, GL_INDEX_ARRAY, GL_TEXTURE_COORD_ARRAY,
       GL_ALPHA_TEST = 0xbc0, GL_LIGHTING = 0xb50, GL_FOG = 0xb60, GL_TEXTURE_ENV = 0x2300, GL_TEXTURE_ENV_MODE = 0x2200, GL_TEXTURE_ENV_COLOR = 0x2201,
       GL_MODULATE = 0x2100, GL_DECAL = 0x2101, GL_ADD = 0x104, GL_DOUBLE = 0x140a };
enum { FF_DEPTH = 32, FF_UNITS = 8 };   // stack depth (GL's minimum for modelview), texture units with an environment and coordinates
typedef struct { float m[FF_DEPTH][16]; int top; } ff_stack;
static struct {
    ff_stack modelview, projection, texture[FF_UNITS], color; GLenum mode;   /*r70*/
    float color[4];                               // the current colour (glColor*)
    int client_unit;                              // glClientActiveTexture
    uint32_t tex2d, tex1d;                        // GL_TEXTURE_2D/1D, a bit per texture unit
    GLenum env[FF_UNITS]; float envc[FF_UNITS][4];
    uint8_t atest; GLenum afunc; float aref;      // GL_ALPHA_TEST, glAlphaFunc
    float sec[3], norm[3], rast[4], ppar[6], fogc, idx, clear_idx, accum[4];   /* r68 */
    uint32_t idx_mask; uint8_t edge, sec_on, fog_on, edge_on, idx_on; int porigin, list_base;
    const void *sec_ptr, *fog_ptr, *edge_ptr, *idx_ptr;
    float light[8][24],lm[7],mat[2][20],fog[10],tgen[8][4][9],zoom[2];double clip[8][4];/*r69*/
    int cm[2],envx[8][16],stip[2],logic,rmode,names[64],nname,sel_n,fb_n,fb_type;uint32_t pstip[32],caps,*sel;float *fb;uint8_t shade;
} F;
static int ff_cap_bit(GLenum c){/*r69:caps ff guardadas,RED al encender*/
if(c>=0x4000&&c<=0x4007)return 3+(int)(c-0x4000);
if(c>=0xc60&&c<=0xc63)return 11+(int)(c-0xc60);
switch(c){case GL_LIGHTING:return 0;case GL_FOG:return 1;case 0xb57:return 2;case 0xb24:return 15;case 0xb42:return 16;
case 0xbf2:return 17;case 0xbf1:return 18;case 0xba1:return 19;case 0x803a:return 20;case 0x8620:return 21;case 0x8804:return 22;}
return -1;}
static void m_ident(float *m) { memset(m, 0, 64); m[0] = m[5] = m[10] = m[15] = 1; }
static void ff_init(__typeof__(F) *f) {
    memset(f, 0, sizeof *f);
    f->mode = GL_MODELVIEW; f->afunc = GL_NEVER + 7; f->norm[2] = 1; f->rast[3] = 1; f->edge = 1; f->idx_mask = ~0u; f->porigin = 0x8ca1;
    f->ppar[1] = 511; f->ppar[2] = 1; f->ppar[3] = 1;   /* r68 */
    for (int k = 0; k < 4; k++) f->color[k] = 1;
    m_ident(f->modelview.m[0]); m_ident(f->projection.m[0]); m_ident(f->color.m[0]);
    for (int u = 0; u < FF_UNITS; u++) { m_ident(f->texture[u].m[0]); f->env[u] = GL_MODULATE; }
    f->fog[0]=0x800;f->fog[1]=1;f->fog[3]=1;f->fog[9]=0x8452;f->zoom[0]=f->zoom[1]=1;f->logic=0x1503;f->rmode=0x1c00;f->shade=1;f->stip[0]=1;f->stip[1]=0xffff;f->cm[0]=GL_FRONT_AND_BACK;f->cm[1]=0x1602;/*r69*/
    for(int k=0;k<32;k++)f->pstip[k]=~0u;
    f->lm[0]=f->lm[1]=f->lm[2]=.2f;f->lm[3]=1;f->lm[6]=0x81f9;
    for(int i=0;i<8;i++){float*L=f->light[i];L[3]=L[7]=L[11]=1;L[14]=1;if(!i)L[4]=L[5]=L[6]=L[8]=L[9]=L[10]=1;L[18]=-1;L[20]=180;L[21]=1;}
    for(int i=0;i<2;i++){float*M=f->mat[i];M[0]=M[1]=M[2]=.2f;M[3]=1;M[4]=M[5]=M[6]=.8f;M[7]=M[11]=M[15]=1;M[18]=M[19]=1;}
    for(int u=0;u<FF_UNITS;u++){int*E=f->envx[u];E[0]=E[1]=GL_MODULATE;E[2]=E[5]=GL_TEXTURE;E[3]=E[6]=0x8578;E[4]=E[7]=0x8576;E[8]=E[9]=E[10]=GL_SRC_COLOR;E[11]=E[12]=E[13]=GL_SRC_ALPHA;E[14]=E[15]=1;
    for(int c=0;c<4;c++){float*T=f->tgen[u][c];T[0]=0x2400;if(c<2)T[1+c]=T[5+c]=1;}}
}
static ff_stack *ff_matrix(void) {
    if (F.mode == GL_MODELVIEW) return &F.modelview;
    if (F.mode == GL_PROJECTION) return &F.projection;
    if (F.mode == 0x1800) return &F.color;   /*r70*/
    if (S.unit < FF_UNITS) return &F.texture[S.unit];
    RED1("fixed-function texture matrix on unsupported unit %d", S.unit);
    return NULL;
}
static void m_mul(float *o, const float *a, const float *b) {   // o = a × b (column-major; o may be a or b)
    float r[16];
    for (int c = 0; c < 4; c++) for (int k = 0; k < 4; k++) r[c * 4 + k] = a[k] * b[c * 4] + a[4 + k] * b[c * 4 + 1] + a[8 + k] * b[c * 4 + 2] + a[12 + k] * b[c * 4 + 3];
    memcpy(o, r, sizeof r);
}
static void m_apply(const float *b) { ff_stack *s = ff_matrix(); if (s) m_mul(s->m[s->top], s->m[s->top], b); }
// The layer's program: two uniform blocks (gl_ff.metal ff_vu / ff_fu) and one sampler, texture unit 0's GL_TEXTURE_2D
typedef struct { float mvp[16], tm[16], point_size, pad[3]; } ff_vu;
typedef struct { int32_t tex, env, has_c, has_a, atest, afunc; float aref, pad; float envc[4]; } ff_fu;
static prog_t g_ffp; static shinfo g_ffsi[2];
static shattr g_ffa[3] = {{"gl_Vertex", 0, T_VEC4}, {"gl_Color", 3, T_VEC4}, {"gl_MultiTexCoord0", 8, T_VEC4}};
static int g_ctx_fixed, g_ctx_profile = 1;
typedef struct {
    int major, minor;
    const char *version, *glsl;
} gl_es_version;
static const gl_es_version g_es_versions[] = {
    {1, 0, "OpenGL ES-CM 1.0", NULL},
    {1, 1, "OpenGL ES-CM 1.1", NULL},
    {2, 0, "OpenGL ES 2.0", "OpenGL ES GLSL ES 1.00"},
    {3, 0, "OpenGL ES 3.0", "OpenGL ES GLSL ES 3.00"},
    {3, 1, "OpenGL ES 3.1", "OpenGL ES GLSL ES 3.10"},
    {3, 2, "OpenGL ES 3.2", "OpenGL ES GLSL ES 3.20"},
};
static const gl_es_version *g_ctx_es;
static const float g_ff_va0[4] = {0, 0, 0, 1};
static const float *ff_current(int attr) { return attr == 3 ? F.color : attr >= 8 && attr < 16 ? S.va[attr] : g_ff_va0; }   /* r67: MultiTexCoord */   // what a disabled array reads
static int ff_texture_complete(const tex_t *t, GLint minf) {
    if (!t || t->fmt < 0 || !t->w || !t->h || (!(t->defined & 1) && !t->slevels)) return 0;
    if (minf == GL_LINEAR || minf == GL_NEAREST) return 1;
    unsigned needed = 1;
    for (uint32_t size = umax(t->w, t->h); size > 1 && needed < (unsigned)t->maxlv + 1 && needed < MAXLV; size >>= 1) needed++;
    unsigned mask = (1u << needed) - 1;
    return t->made ? t->levels >= (int)needed : t->slevels ? t->slevels >= (int)needed : (t->defined & mask) == mask;
}
static void ff_bind(void) {
    id<MTLRenderCommandEncoder> e = g_enc;
    ff_vu v = {.point_size = S.psize};
    m_mul(v.mvp, F.projection.m[F.projection.top], F.modelview.m[F.modelview.top]);
    memcpy(v.tm, F.texture[0].m[F.texture[0].top], sizeof v.tm);
    ff_fu f = {0};
    id<MTLTexture> texture = g_tex0;
    id<MTLSamplerState> sampler = g_samp0;
    tex_t *t = S.units[0].t2d.obj;
    so_t *so = S.units[0].samp.obj;
    if ((F.tex2d & 1) && t && ff_texture_complete(t, so ? so->sp.minf : t->sp.minf) && t->tex) {
        GLenum mode = F.env[0];
        f.tex = 1; f.env = mode == GL_REPLACE ? 1 : mode == GL_DECAL ? 2 : mode == GL_BLEND ? 3 : mode == GL_ADD ? 4 : 0;
        f.has_c = t->fmt != F_A8;
        f.has_a = t->fmt != F_L8 && t->fmt != F_BC1_RGB && t->ifmt != GL_RGB && t->ifmt != GL_RGB8 && t->ifmt != GL_RGB565 && t->ifmt != 3;
        memcpy(f.envc, F.envc[0], sizeof f.envc);
        texture = t->tex; sampler = tex_sampler(t, so); t->use = g_serial;
    }
    if (F.tex2d & ~1u) RED1("GL_TEXTURE_2D enabled on texture unit %d: the fixed pipeline textures from unit 0 only", __builtin_ctz(F.tex2d & ~1u));
    if (F.atest) { f.atest = 1; f.afunc = (int32_t)(F.afunc - GL_NEVER); f.aref = F.aref; }
    [e setVertexBytes:&v length:sizeof v atIndex:0];
    [e setFragmentBytes:&f length:sizeof f atIndex:0];
    [e setFragmentTexture:texture atIndex:0];
    [e setFragmentSamplerState:sampler atIndex:0];
}
static prog_t *ff_prog(void) {
    if (!g_ffp.linked) {
        static int failed; if (failed) return NULL;
        NSError *err = nil;
        id<MTLLibrary> lib = host_msl_lib(g_dev, nil, "gl_ff", &err);
        id<MTLFunction> vs = [lib newFunctionWithName:@"ff_vs"], fs = [lib newFunctionWithName:@"ff_fs"];
        if (!vs || !fs) { failed = 1; GLOG("[RED] the fixed pipeline's shaders (gl_ff) do not load: %s", err.localizedDescription.UTF8String); return NULL; }
        for (int st = 0; st < 2; st++) { strlcpy(g_ffsi[st].key, "fixed-function", sizeof g_ffsi[st].key); g_ffsi[st].frag = st; g_ffsi[st].ub_slot = 0; }
        g_ffsi[0].na = 3; g_ffsi[0].a = g_ffa;
        g_ffp.si[0] = &g_ffsi[0]; g_ffp.si[1] = &g_ffsi[1]; g_ffp.fn[0] = vs; g_ffp.fn[1] = fs;
        for (int i = 0; i < 16; i++) g_ffp.amap[i] = (int8_t)i;
        g_ffp.serial = 0xffffffffu;   // programs count up from 1 (glLinkProgram)
        g_ffp.linked = 1;
        GLOG("fixed pipeline: the first draw with no program current");
    }
    tex_t *t = S.units[0].t2d.obj;
    so_t *so = S.units[0].samp.obj;
    if ((F.tex2d & 1) && t && ff_texture_complete(t, so ? so->sp.minf : t->sp.minf) && !t->made) tex_make(t, 0);
    return &g_ffp;
}

// ---------- Drawing ----------
static void enc_state(void) {
    id<MTLRenderCommandEncoder> e = g_enc;
    // GL viewport (lower-left origin) → flipped Metal viewport (see the file header); the scissor rectangle is the same rows
    int vp[4] = {S.vp[0], S.vp[1], S.vp[2], S.vp[3]};
    if (!vp[2] && !vp[3]) { vp[2] = P.w; vp[3] = P.h; }
    // The depth range maps clip-space z (0..w from --fixup-clipspace) onto [S.dnear, S.dfar], matching GL's [-w, w] -> [n, f].
    if (memcmp(vp, E.vp, sizeof vp) || E.dn != S.dnear || E.df != S.dfar) {
        memcpy(E.vp, vp, sizeof vp); E.dn = S.dnear; E.df = S.dfar;
        [e setViewport:(MTLViewport){vp[0], (double)vp[1] + vp[3], vp[2], -(double)vp[3], S.dnear, S.dfar}];   /* r46: y+h desbordaba int */
    }
    int sc[4] = {0, 0, (int)P.w, (int)P.h};
    if (S.scissor) {
        int x0 = S.sc[0] < 0 ? 0 : S.sc[0], y0 = S.sc[1] < 0 ? 0 : S.sc[1]; int64_t x1 = (int64_t)S.sc[0] + S.sc[2], y1 = (int64_t)S.sc[1] + S.sc[3];   /* r46: x+w desbordaba int */
        if (x1 > (int)P.w) x1 = P.w; if (y1 > (int)P.h) y1 = P.h;
        sc[0] = x0 < (int)P.w ? x0 : (int)P.w; sc[1] = y0 < (int)P.h ? y0 : (int)P.h; sc[2] = x1 > sc[0] ? x1 - sc[0] : 0; sc[3] = y1 > sc[1] ? y1 - sc[1] : 0;
    }
    if (memcmp(sc, E.sc, sizeof sc)) { memcpy(E.sc, sc, sizeof sc); [e setScissorRect:(MTLScissorRect){sc[0], sc[1], sc[2], sc[3]}]; }
    int cull = !S.cull ? MTLCullModeNone : S.cull_face == GL_FRONT ? MTLCullModeFront : S.cull_face == GL_BACK ? MTLCullModeBack : MTLCullModeNone;
    if (cull != E.cull) { E.cull = cull; [e setCullMode:(MTLCullMode)cull]; }
    int wind = S.front == GL_CW ? MTLWindingCounterClockwise : MTLWindingClockwise;   // GL's winding, reversed by the y flip
    if (E.wind != wind) { E.wind = wind; [e setFrontFacingWinding:(MTLWinding)wind]; }
    if (E.fill != S.lines) { E.fill = S.lines; [e setTriangleFillMode:S.lines ? MTLTriangleFillModeLines : MTLTriangleFillModeFill]; }
    /* r62: DEPTH_CLAMP era no-op («Metal clamps already»): el encoder nace en Clip y la geometría fuera de [near,far]
     * se recortaba; gemelos VK (p->clip) y NVN (OP_DEPTH_CLAMP) ya ponían MTLDepthClipModeClamp. */
    if (E.clip != S.depth_clamp) { E.clip = S.depth_clamp; [e setDepthClipMode:S.depth_clamp ? MTLDepthClipModeClamp : MTLDepthClipModeClip]; }
    int off = S.pmode[0] == 0 ? (int)(S.caps2 >> 5 & 1) : S.lines ? S.poffset_line : S.poffset;   /*r70*/   // GL offsets a polygon by the offset enable of the mode it is drawn in
    float pf = off ? S.pfactor : 0, pu = off ? S.punits : 0;
    if (pf != E.pf || pu != E.pu) { E.pf = pf; E.pu = pu; [e setDepthBias:pu slopeScale:pf clamp:S.pclamp];   /* r70 */ }
    if (S.stencil && ((int)(S.st[0].ref & 0xff) != E.sref[0] || (int)(S.st[1].ref & 0xff) != E.sref[1])) {
        E.sref[0] = S.st[0].ref & 0xff; E.sref[1] = S.st[1].ref & 0xff; [e setStencilFrontReferenceValue:E.sref[0] backReferenceValue:E.sref[1]];
    }
    int blend_const = 0; for (int i = 0; i < NGL_COLORS; i++) blend_const |= S.blend[i] && (bcode(S.bsrc[i]) >= 11 || bcode(S.bdst[i]) >= 11 || bcode(S.bsa[i]) >= 11 || bcode(S.bda[i]) >= 11);   /* r63 */
    if (blend_const) {
        const float *c = S.blend_c;
        if (c[0] != E.blend_c[0] || c[1] != E.blend_c[1] || c[2] != E.blend_c[2] || c[3] != E.blend_c[3]) {
            memcpy(E.blend_c, c, sizeof E.blend_c);
            [e setBlendColorRed:c[0] green:c[1] blue:c[2] alpha:c[3]];
        }
    }
    id<MTLDepthStencilState> ds = dss_get();
    if ((__bridge void *)ds != E.dss) { E.dss = (__bridge void *)ds; [e setDepthStencilState:ds]; }
}
// A named uniform block's buffer and offset: the range at its binding point. A range shorter than the block (DOOM 3 binds only a skinned model's joints out of its 6,528-byte
// matrices_ubo), or a buffer that ends before the block does, is copied with zeros after it, so the shader reads no memory outside the buffer
static id<MTLBuffer> blk_buffer(const pblk_t *b, size_t *mo) {
    buf_t *x = S.ubo[b->binding].buf.obj;
    size_t off = (size_t)S.ubo[b->binding].off, len = 0;
    if (x && x->mb && off < x->size) len = S.ubo[b->binding].size ? ((size_t)S.ubo[b->binding].size < x->size - off ? (size_t)S.ubo[b->binding].size : x->size - off) : x->size - off;
    if (x) x->use = g_serial;
    if (x && x->mb && len >= b->size) { *mo = off; return x->mb; }
    if (!x || !x->mb) RED1("uniform block %s: no buffer at binding point %d (zeros)", b->name, b->binding);
    id<MTLBuffer> mb = arena_alloc(b->size, mo); memset((uint8_t *)mb.contents + *mo, 0, b->size);
    if (len) memcpy((uint8_t *)mb.contents + *mo, (const uint8_t *)x->mb.contents + off, len);
    return mb;
}
static inline void cb_keep_sampler(__unsafe_unretained id<MTLSamplerState> sm) {
    for (int i = 0; i < g_cb_smp_n; i++) if (g_cb_smp_fast[i] == sm) return;
    if (g_cb_smp_n < 16) g_cb_smp_fast[g_cb_smp_n++] = sm;
    if (!g_cb_samplers) g_cb_samplers = [NSMutableSet new];
    [g_cb_samplers addObject:sm];
}
static inline void res_batch_push(id<MTLRenderCommandEncoder> e, __unsafe_unretained id<MTLResource> buf[64], int *n, __unsafe_unretained id<MTLResource> r, int st) {
    for (int i = 0; i < *n; i++) if (buf[i] == r) return;
    if (*n == 64) { [e useResources:buf count:64 usage:MTLResourceUsageRead stages:st ? MTLRenderStageFragment : MTLRenderStageVertex]; *n = 0; }
    buf[(*n)++] = r;
}
static void bind_uniforms_textures(prog_t *p) {
    id<MTLRenderCommandEncoder> e = g_enc;
    __unsafe_unretained id<MTLResource> rbuf[2][64];
    int rn[2] = {0, 0};
    for (int st = 0; st < 2; st++) {
        const shinfo *si = p->si[st];
        id<MTLArgumentEncoder> ae = p->ae[st];
        if (!ae) continue;
        size_t off; id<MTLBuffer> ab = arena_alloc(ae.encodedLength, &off);
        memset((uint8_t *)ab.contents + off, 0, ae.encodedLength);
        [ae setArgumentBuffer:ab offset:off];
        if (st) [e setFragmentBuffer:ab offset:off atIndex:si->arg_slot]; else [e setVertexBuffer:ab offset:off atIndex:si->arg_slot];
        if (si->ub_slot >= 0 && si->ub_size > 0) {
            if (p->ub_serial[st] != g_serial || p->ub_written_gen[st] != p->ub_gen[st]) {
                p->ub_buf[st] = arena_alloc(si->ub_size, &p->ub_off[st]);
                memcpy((uint8_t *)p->ub_buf[st].contents + p->ub_off[st], p->ub[st], si->ub_size);
                p->ub_serial[st] = g_serial; p->ub_written_gen[st] = p->ub_gen[st];
            }
            [ae setBuffer:p->ub_buf[st] offset:p->ub_off[st] atIndex:si->ub_slot];
            res_batch_push(e, rbuf[st], &rn[st], p->ub_buf[st], st);
        }
    }
    for (int i = 0; i < p->nblk; i++) {
        const pblk_t *b = &p->blk[i]; size_t mo; id<MTLBuffer> mb = blk_buffer(b, &mo);
        for (int st = 0; st < 2; st++) if (b->slot[st] >= 0) {
            [p->ae[st] setBuffer:mb offset:mo atIndex:b->slot[st]];
            res_batch_push(e, rbuf[st], &rn[st], mb, st);
        }
    }
    for (int i = 0; i < p->nu; i++) {
        puni_t *u = &p->u[i];
        if (!is_samp(u->type)) continue;
        for (int k = 0; k < (u->count ? u->count : 1); k++) {
            int unit = u->count ? u->array_units[k] : u->unit;
            if (unit < 0 || unit >= NUNITS) unit = 0;
            GLenum target = u->type == T_SAMPCUBE ? GL_TEXTURE_CUBE_MAP : u->type == T_SAMP3D ? GL_TEXTURE_3D :
                            u->type == T_SAMP2DARR ? GL_TEXTURE_2D_ARRAY : u->type == T_SAMPBUF ? GL_TEXTURE_BUFFER : GL_TEXTURE_2D;
            tex_bind_t *slot = unit_slot(unit, target);
            tex_t *t = slot ? slot->obj : NULL;
            id<MTLTexture> tx = nil; id<MTLSamplerState> sm = g_samp0;
            if (target == GL_TEXTURE_BUFFER) tx = texture_buffer(t);
            else if (t && (t->made || tex_make(t, 0)) && t->tex) { tx = t->tex; sm = tex_sampler(t, S.units[unit].samp.obj); t->use = g_serial; }
            if (!tx) tx = u->type == T_SAMPCUBE ? g_cube0 : u->type == T_SAMP3D ? g_tex3d0 :
                          u->type == T_SAMP2DARR ? g_arr0 : u->type == T_USAMP2D ? g_uint0 : g_tex0;
            static int dl = -1; if (dl < 0) dl = getenv("DM_GL_DRAWLOG") != NULL;
            if (dl && tx == g_tex0 && t == NULL) {   // a sampler with no texture: the layer draws the 1x1 black placeholder
                static uint32_t seen_p[64]; static int seen_u[64], nseen;
                int dup = 0; for (int k = 0; k < nseen; k++) if (seen_p[k] == p->serial && seen_u[k] == unit) dup = 1;
                if (!dup && nseen < 64) { seen_p[nseen] = p->serial; seen_u[nseen++] = unit;
                    GLOG("program %u sampler %s (unit %d) has no texture: drawing the 1x1 black placeholder", p->serial, u->name, unit); } }
            for (int st = 0; st < 2; st++) {
                if (k >= u->samp_count[st]) continue;
                [p->ae[st] setTexture:tx atIndex:u->slot[st] + k];
                if (u->sampler[st] >= 0 && sm) {
                    [p->ae[st] setSamplerState:sm atIndex:u->sampler[st] + k];
                    cb_keep_sampler(sm);
                }
                res_batch_push(e, rbuf[st], &rn[st], tx, st);
            }
        }
    }
    for (int st = 0; st < 2; st++)
        if (rn[st]) [e useResources:rbuf[st] count:(NSUInteger)rn[st] usage:MTLResourceUsageRead stages:st ? MTLRenderStageFragment : MTLRenderStageVertex];
}
static int g_dl_mode, g_dl_n, g_dl_inst, g_dl_elems; static GLuint g_dl_base_inst;   /* r64: glDraw*BaseInstance (core 4.2) ni existía */   // the draw call being set up, for the DM_GL_DRAWLOG line
// The vertex range copied from client memory: draw_arrays' first..first+count, or the range of an indexed draw's indices plus its base vertex.
// draw_span scans the indices only when a vertex array needs that copy.
static int64_t g_dl_first, g_dl_vend; static const uint8_t *g_dl_idx; static int g_dl_isz, g_dl_spanned;
static uint32_t idx_read(const uint8_t *src, int isz, int i) {
    return isz == 4 ? ((const uint32_t *)src)[i] : isz == 2 ? ((const uint16_t *)src)[i] : src[i];
}
static void draw_span(void) {
    if (g_dl_spanned || !g_dl_idx) return;
    g_dl_spanned = 1;
    uint64_t lo = UINT64_MAX, hi = 0;
    for (int i = 0; i < g_dl_n; i++) {
        uint64_t x = idx_read(g_dl_idx, g_dl_isz, i);
        if (x < lo) lo = x; if (x > hi) hi = x;
    }
    if (lo == UINT64_MAX) lo = hi = 0;
    g_dl_first += (int64_t)lo; g_dl_vend = g_dl_first - (int64_t)lo + (int64_t)hi + 1;   // g_dl_first held the base vertex
}
// Everything a draw needs; 0 = skip it
static id<MTLTexture> fb_color(GLuint fb, int draw, int *level, int *slice);
static int draw_setup(void) {
    /* r61: GL_FRONT_AND_BACK descarta todo polígono (también en modo línea); mapeaba a MTLCullModeNone y dibujaba todo.
     * Gemelos VK (cull_both en pre_draw) y NVN ya saltaban el draw. Puntos/líneas no tienen caras: no se descartan. */
    /* r62: GL_RASTERIZER_DISCARD (core 3.0) caía en el RED de cap y rasterizaba igual; sin transform feedback ni
     * escrituras de shader en esta capa, saltar el draw es exacto (gemelos VK rasterizationEnabled=NO, NVN OP_RAST_DISCARD). */
    if (S.rast_discard) return 0;
    if (S.cull && S.cull_face == GL_FRONT_AND_BACK &&
        (g_dl_mode == GL_TRIANGLES || g_dl_mode == GL_TRIANGLE_STRIP || g_dl_mode == GL_TRIANGLE_FAN || g_dl_mode == GL_QUADS)) return 0;
    prog_t *p = S.prog ? prog_of(S.prog) : g_ctx_fixed ? ff_prog() : NULL;   // no program current: OpenGL 1.x's fixed pipeline (Fixed function), where the context has it
    if (!p || !p->linked) { g_sk_prog++; RED1("draw with no usable program (%u)", S.prog); return 0; }
    if (!pass_ensure()) { g_sk_pass++; return 0; }
    pkey_t k; memset(&k, 0, sizeof k);
    vao_t *v = cur_vao(); const shinfo *vs = p->si[0];
    id<MTLBuffer> cbuf[16] = {nil}; size_t coff[16] = {0};
    for (int i = 0; i < vs->na; i++) {
        int s = vs->a[i].slot; vattr_t *a = &v->a[p->amap[s]]; const vbind_t *vb = vb_of(v, p->amap[s]);
        if (!a->on) continue;
        vkey_set(&k, s, a, vb);
        if (p == &g_ffp && vb->client && vb->stride > 0 && vb->stride <= UINT16_MAX - 3)
            k.stride[s] = (uint16_t)((vb->stride + 3) & ~3);
        if (!k.vf[s] || vb->stride > 2048 || (k.stride[s] & 3)) { RED1("vertex attribute %d: type %#x size %d stride %d not mapped", p->amap[s], a->type, a->size, vb->stride); return 0; }   /* r58: stride >2048 (y el truncado a uint16 de vkey_set, p. ej. 65540->4) llegaba al layout Metal; VK anuncia 2048 */
        buf_t *b = vb->buf.obj;
        /* r45: offset guardado en el VAO sin revalidar contra el buffer
         * actual (encogido con glBufferData tras el AttribPointer, o
         * BindVertexBuffer con offset enorme/negativo): setVertexBuffer
         * recibía un offset fuera del MTLBuffer (excepción Metal). */
        if (b && b->mb && (vb->off >= b->mb.length || a->rel >= b->mb.length - vb->off)) { g_sk_attr++; RED1("vertex attribute %d offset %llu+%u outside its buffer %llu", p->amap[s], (unsigned long long)vb->off, a->rel, (unsigned long long)b->mb.length); return 0; }
        if (b && b->mb) continue;   // a vertex buffer: bound as it is
        if (vb->buf.name) { g_sk_attr++; RED1("vertex attribute %d reads a buffer with no data (%u)", p->amap[s], vb->buf.name); return 0; }
        if (!vb->client) { g_sk_attr++; RED1("vertex attribute %d reads a binding with no buffer", p->amap[s]); return 0; }   // GL leaves such a read undefined
        // Client memory: GL lets the game keep the vertices in its own array, Metal needs a buffer, so copy the span this draw touches into a
        // transient block (GameMaker's runner draws every sprite and the screen composite through such arrays). The block keeps vertex i at i * stride from
        // its start, as the array does, so the draw's own first vertex, indices and base vertex read the same vertices; only lo..hi is copied. A per-instance
        // attribute (divisor d) is read by instance: elements 0 .. ceil(instances / d)
        {   draw_span();
            int64_t lo = vb->div ? 0 : g_dl_first, hi = vb->div ? (int64_t)g_dl_base_inst + (g_dl_inst + (int64_t)vb->div - 1) / vb->div + 1 : g_dl_vend;   /* r64: el atributo por instancia lee desde baseInstance */ if (hi - lo < 1) hi = lo + 1;
            size_t stride = k.stride[s], esz = (size_t)a->size * (size_t)vtype_bytes(a->type);
            size_t len = lo < 0 ? 0 : (size_t)lo * stride + (size_t)(hi - lo - 1) * stride + esz;
            if (!esz || lo < 0 || len > (128u << 20)) { g_sk_attr++; RED1("vertex attribute %d: client array vertices %lld..%lld (%zu bytes) out of range", p->amap[s], (long long)lo, (long long)hi, len); return 0; }
            size_t off; id<MTLBuffer> mb = arena_alloc(len, &off);
            uint8_t *dst = (uint8_t *)mb.contents + off;
            const uint8_t *src = (const uint8_t *)(uintptr_t)(vb->off + a->rel);
            if (stride == (size_t)vb->stride) memcpy(dst + (size_t)lo * stride, src + (size_t)lo * stride, len - (size_t)lo * stride);
            else for (size_t i = (size_t)lo; i < (size_t)hi; i++) memcpy(dst + i * stride, src + i * (size_t)vb->stride, esz);
            cbuf[s] = mb; coff[s] = off;   // bound below
        }
    }
    for (int i = 0; i < NGL_COLORS; i++) if (P.cpf[i]) {   /* r63: blend por attachment */
        k.cpf[i] = (uint32_t)P.cpf[i]; k.mask[i] = S.cmask[i]; k.blend[i] = S.blend[i];
        if (S.blend[i]) { k.bsrc[i] = bcode(S.bsrc[i]); k.bdst[i] = bcode(S.bdst[i]); k.bsa[i] = bcode(S.bsa[i]); k.bda[i] = bcode(S.bda[i]); k.eqc[i] = beq_of(S.eqc[i]); k.eqa[i] = beq_of(S.eqa[i]); }
    }
    k.dpf = (uint32_t)P.dpf; k.spf = (uint32_t)P.spf; k.samples = (uint8_t)P.samples; k.a2c = S.a2c; k.a2one = S.a2one;   /* r60/r61/r63 */
    id<MTLRenderPipelineState> pso = pso_get(p, &k);
    if (!pso) { g_sk_pso++; return 0; }
    id<MTLRenderCommandEncoder> e = g_enc;
    if ((__bridge void *)pso != E.pso) { E.pso = (__bridge void *)pso; [e setRenderPipelineState:pso]; }
    enc_state();
    if (vs->clip) {
        uint32_t mask = 0;
        for (int i = 0; i < NCLIP; i++) mask |= (uint32_t)S.clip[i] << i;
        [e setVertexBytes:&mask length:sizeof mask atIndex:1];   // mask_clip_distances in gl_shaders.py
    }
    for (int i = 0; i < vs->na; i++) {
        int s = vs->a[i].slot, gi = p->amap[s]; vattr_t *a = &v->a[gi];
        if (a->on && cbuf[s]) [e setVertexBuffer:cbuf[s] offset:coff[s] atIndex:30 - s];
        else if (a->on) { const vbind_t *vb = vb_of(v, gi); buf_t *b = vb->buf.obj; b->use = g_serial; [e setVertexBuffer:b->mb offset:vb->off + a->rel atIndex:30 - s]; }
        else [e setVertexBytes:p == &g_ffp ? ff_current(gi) : S.va[gi] length:16 atIndex:30 - s];
    }
    if (p == &g_ffp) ff_bind(); else bind_uniforms_textures(p);
    g_n_draw++;
    // DM_GL_DRAWLOG=<n>[:<seconds>]: the first n draws after <seconds> of run time (default 0) with their target, viewport, scissor box and program
    // (a port's first question is where its draws go: a picture that stays black while the game keeps drawing is usually a target or a viewport, not a shader)
    { static long lim = -1, start_at; static double t0; static long n;
      if (lim < 0) { const char *e = getenv("DM_GL_DRAWLOG"); lim = e ? atol(e) : 0; if (e && strchr(e, ':')) start_at = atol(strchr(e, ':') + 1); t0 = now_ns() / 1e9; }
      if (n < lim && now_ns() / 1e9 - t0 >= (double)start_at) { int lv = 0, sl = 0; id<MTLTexture> t = fb_color(S.fb, 0, &lv, &sl); n++;
          const shinfo *vsi = p->si[0];
          fb_t *fbt = fb_of(S.fb);
          GLOG("draw %ld: framebuffer %u (colour tex %u) target %ux%u viewport %d,%d %dx%d scissor %d,%d %dx%d program %u blend %d mode %#x %s %d x%d",
               (long)n, S.fb, fbt && fbt->draw[0] ? fbt->col[fbt->draw[0] - 1].name : 0, t ? (unsigned)t.width : 0, t ? (unsigned)t.height : 0,
               S.vp[0], S.vp[1], S.vp[2], S.vp[3], S.sc[0], S.sc[1], S.sc[2], S.sc[3],
               S.prog, S.blend[0], (unsigned)g_dl_mode, g_dl_elems ? "indexed" : "array", g_dl_n, g_dl_inst);
          { static uint32_t dumped[32]; static int ndumped; int seen = 0; for (int k = 0; k < ndumped; k++) if (dumped[k] == p->serial) seen = 1;
            if (!seen && ndumped < 32) { dumped[ndumped++] = p->serial;
                GLOG("program %u blocks: vertex slot %d size %u, fragment slot %d size %u; %d uniforms:", p->serial, p->si[0]->ub_slot, p->si[0]->ub_size, p->si[1]->ub_slot, p->si[1]->ub_size, p->nu);
                for (int k = 0; k < p->nu; k++) GLOG("   uniform %s type %u count %u unit %d (offset vertex %d fragment %d)", p->u[k].name, p->u[k].type, p->u[k].count, p->u[k].unit, p->u[k].off[0], p->u[k].off[1]); } }
          // The textures the samplers point at: a full-screen composite of a 1280x720 surface must show that size in unit 0
          { char line[512] = ""; size_t o = 0;
            for (int i = 0; i < 16 && o + 1 < sizeof line; i++) { GLuint tn = S.units[i].t2d.name; tex_t *t = S.units[i].t2d.obj; if (!t || !t->tex) continue;
              int w = snprintf(line + o, sizeof line - o, "%s%d: tex %u %ux%u fmt %lu", o ? ", " : "", i, tn, (unsigned)t->tex.width, (unsigned)t->tex.height, (unsigned long)t->tex.pixelFormat);   // r50: snprintf devuelve la longitud sin truncar; sumar w tal cual pasaba o del buffer y la siguiente escritura envolvía sizeof-o
              if (w > 0) o += (size_t)w < sizeof line - o ? (size_t)w : sizeof line - o - 1; }
            GLOG("   samplers %s", line); }
          // The first three vertices of every active attribute: where a black frame's quads actually are and which part of a texture they read
          { vao_t *va = cur_vao();
            for (int i = 0; i < vsi->na && i < 8; i++) { int s = vsi->a[i].slot, gi = p->amap[s]; vattr_t *a = &va->a[gi]; const vbind_t *vb = vb_of(va, gi);
              if (!a->on || a->size < 1 || a->size > 4) continue;
              buf_t *b = vb->buf.obj; uint64_t at = vb->off + a->rel;
              const uint8_t *base = b && b->mb ? (const uint8_t *)b->mb.contents + at : vb->client ? (const uint8_t *)(uintptr_t)at : NULL;
              if (!base) { GLOG("   attribute %d: no data", gi); continue; }
              size_t st = (size_t)vb->stride;
              char v[3][64]; for (int k = 0; k < 3; k++) { const float *f = (const float *)(base + k * st); size_t o = (size_t)snprintf(v[k], sizeof v[k], "(");
                for (int c = 0; c < a->size && c < 4 && o + 1 < sizeof v[k]; c++) { int w = snprintf(v[k] + o, sizeof v[k] - o, "%s%.4f", c ? " " : "", f[c]);   // r50: un float guest enorme en %.4f pasa de 64 y envolvía el tamaño siguiente
                  if (w > 0) o += (size_t)w < sizeof v[k] - o ? (size_t)w : sizeof v[k] - o - 1; }
                if (o + 1 < sizeof v[k]) snprintf(v[k] + o, sizeof v[k] - o, ")"); }
              GLOG("   attribute %d: size %d type %#x stride %zu %s, first 3 vertices %s %s %s", gi, a->size, a->type, st, vb->buf.name ? "buffer" : "client memory", v[0], v[1], v[2]); } } } }

    return 1;
}
static MTLPrimitiveType prim_of(GLenum m, int *conv) {
    *conv = 0;
    switch (m) {
        case GL_POINTS: return MTLPrimitiveTypePoint; case GL_LINES: return MTLPrimitiveTypeLine; case GL_LINE_STRIP: return MTLPrimitiveTypeLineStrip;
        case GL_TRIANGLES: return MTLPrimitiveTypeTriangle; case GL_TRIANGLE_STRIP: return MTLPrimitiveTypeTriangleStrip;
        case GL_LINE_LOOP: *conv = 1; return MTLPrimitiveTypeLineStrip;
        case GL_TRIANGLE_FAN: *conv = 2; return MTLPrimitiveTypeTriangle;
        case GL_QUADS: *conv = 3; return MTLPrimitiveTypeTriangle;
        case 8: *conv = 4; return MTLPrimitiveTypeTriangle;   /*r71 QUAD_STRIP*/
        case 9: *conv = 2; return MTLPrimitiveTypeTriangle;   /*r71 POLYGON=fan*/
    }
    RED1("primitive mode %#x not implemented", m); *conv = -1; return MTLPrimitiveTypeTriangle;
}
// Indices of a mode Metal does not have (line loop, triangle fan, quads) as a list, from the given indices (or 0 … n−1); returns the new count
static uint32_t idx_convert(int conv, const uint32_t *in, uint32_t n, uint32_t base, uint32_t *out) {
    uint32_t m = 0;
#define IX(i) (in ? in[i] : base + (i))
    if (conv == 1) { for (uint32_t i = 0; i < n; i++) out[m++] = IX(i); if (n) out[m++] = IX(0); }
    else if (conv == 2) for (uint32_t i = 2; i < n; i++) { out[m++] = IX(0); out[m++] = IX(i - 1); out[m++] = IX(i); }
    else if (conv == 3) for (uint32_t i = 0; i + 3 < n; i += 4) { out[m++] = IX(i); out[m++] = IX(i + 1); out[m++] = IX(i + 2); out[m++] = IX(i); out[m++] = IX(i + 2); out[m++] = IX(i + 3); }
    else if (conv == 4) for (uint32_t i = 0; i + 3 < n; i += 2) { out[m++] = IX(i); out[m++] = IX(i + 1); out[m++] = IX(i + 2); out[m++] = IX(i + 2); out[m++] = IX(i + 1); out[m++] = IX(i + 3); }   /*r71*/
#undef IX
    return m;
}
static void draw_arrays(GLenum mode, GLint first, GLsizei count, GLsizei inst, GLuint base_inst) {
    if (first < 0 || count < 0 || inst < 0) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (!count || !inst) return;
    g_dl_mode = mode; g_dl_n = count; g_dl_inst = inst; g_dl_base_inst = base_inst; g_dl_elems = 0; g_dl_first = first; g_dl_vend = (int64_t)first + count; g_dl_idx = NULL;
    @autoreleasepool {
        int conv; MTLPrimitiveType pt = prim_of(mode, &conv);
        if (conv < 0) { if (mode > 14) gl_error(GL_INVALID_ENUM); return; }   /*r71: 10-14 adjacency/patches validos no impl.*/
        if (!draw_setup()) return;
        if (!conv) { [g_enc drawPrimitives:pt vertexStart:first vertexCount:count instanceCount:inst baseInstance:base_inst]; return; }
        if (count > (128u << 20) / 24) { RED1("glDrawArrays converted mode with %d vertices: skipped", count); return; }   /* r47: count guest dimensionaba la arena (hasta 48 GiB) sin cota; el span cliente sí capaba a 128 MiB */
        size_t off; id<MTLBuffer> b = arena_alloc((size_t)count * 6 * 4 + 16, &off);
        uint32_t n = idx_convert(conv, NULL, count, first, (uint32_t *)((uint8_t *)b.contents + off));
        if (n) [g_enc drawIndexedPrimitives:pt indexCount:n indexType:MTLIndexTypeUInt32 indexBuffer:b indexBufferOffset:off instanceCount:inst baseVertex:0 baseInstance:base_inst];
    }
}
// base: added to every index (glDrawElementsBaseVertex: LÖVE draws its batched quads with one shared index buffer so)
static void draw_elements_span(GLenum mode, GLsizei count, int isz, const uint8_t *src, buf_t *eb, uintptr_t io, GLint base, GLsizei inst) {
    @autoreleasepool {
        int conv; MTLPrimitiveType pt = prim_of(mode, &conv);
        if (conv < 0) { if (mode > 14) gl_error(GL_INVALID_ENUM); return; }   /*r71*/
        g_dl_mode = mode; g_dl_n = count; g_dl_inst = inst; g_dl_elems = 1;   /* g_dl_base_inst lo pone draw_elements */ g_dl_first = base; g_dl_idx = src; g_dl_isz = isz; g_dl_spanned = 0;   // draw_span reads them
        if (!draw_setup()) return;
        if (!conv && isz > 1 && eb && io % 4 == 0) {   // the game's own index buffer
            eb->use = g_serial;
            [g_enc drawIndexedPrimitives:pt indexCount:count indexType:isz == 4 ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16 indexBuffer:eb->mb indexBufferOffset:io
                           instanceCount:inst baseVertex:base baseInstance:g_dl_base_inst];
            return;
        }
        // client indices, 8-bit indices, an unaligned offset or a converted mode: 32-bit indices in transient memory
        if (count > (128u << 20) / (conv ? 24 : 4)) { RED1("glDrawElements with %d indices through transient memory: skipped", count); return; }   /* r47: como draw_arrays; la vía directa del index buffer no pasa por aquí */
        size_t off; id<MTLBuffer> b = arena_alloc((size_t)count * 4 * (conv ? 6 : 1) + 16, &off);
        uint32_t *tmp = conv ? malloc((size_t)count * 4) : (uint32_t *)((uint8_t *)b.contents + off);
        for (GLsizei i = 0; i < count; i++) tmp[i] = idx_read(src, isz, i);
        uint32_t n = count;
        if (conv) { n = idx_convert(conv, tmp, count, 0, (uint32_t *)((uint8_t *)b.contents + off)); free(tmp); }
        if (n) [g_enc drawIndexedPrimitives:pt indexCount:n indexType:MTLIndexTypeUInt32 indexBuffer:b indexBufferOffset:off instanceCount:inst baseVertex:base baseInstance:g_dl_base_inst];
    }
}
static void draw_elements(GLenum mode, GLsizei count, GLenum type, const void *indices, GLint base, GLsizei inst, GLuint base_inst) {
    if (count < 0 || inst < 0) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (type != GL_UNSIGNED_BYTE && type != GL_UNSIGNED_SHORT && type != GL_UNSIGNED_INT) { gl_error(GL_INVALID_ENUM); return; }   /*r71: antes se leia como ubyte*/
    if (!count || !inst) return;
    g_dl_base_inst = base_inst;
    buf_t *eb = cur_vao()->ebo.obj;
    uintptr_t io = (uintptr_t)indices;
    int isz = type == GL_UNSIGNED_INT ? 4 : type == GL_UNSIGNED_SHORT ? 2 : 1;
    if (eb && (!eb->mb || io > eb->size || (size_t)count > (eb->size - io) / isz)) { RED1("glDrawElements: indices outside their buffer"); return; }
    const uint8_t *src = eb ? (const uint8_t *)eb->mb.contents + io : indices;
    if (!src) { RED1("glDrawElements: indices outside their buffer"); return; }
    if (!S.restart && !S.restart_fixed) {
        draw_elements_span(mode, count, isz, src, eb, io, base, inst);
        return;
    }
    /* r62: el restart fijo se saltaba el troceado fiándolo al nativo de Metal, que solo reinicia strips y solo con
     * el índice del tipo del buffer: en listas (triángulos/líneas/puntos/fan/quads) y con índices de 8 bits
     * convertidos a 32, el marcador 0xff/0xffff se leía como vértice y desplazaba el agrupado. Trocear siempre. */
    GLuint ridx = S.restart_fixed ? (isz == 4 ? 0xffffffffu : isz == 2 ? 0xffffu : 0xffu) : S.restart_index;
    // The restart index is compared before baseVertex. Every span starts a new primitive, including for converted modes.
    GLsizei first = 0;
    for (GLsizei i = 0; i < count; i++) {
        if (idx_read(src, isz, i) != ridx) continue;
        if (i > first) draw_elements_span(mode, i - first, isz, src + (size_t)first * isz, eb, io + (size_t)first * isz, base, inst);
        first = i + 1;
    }
    if (first < count) draw_elements_span(mode, count - first, isz, src + (size_t)first * isz, eb, io + (size_t)first * isz, base, inst);
}
GLB(glDrawArrays, void, GLenum mode, GLint first, GLsizei count) { draw_arrays(mode, first, count, 1, 0); }
GLB(glDrawArraysInstanced, void, GLenum mode, GLint first, GLsizei count, GLsizei inst) { draw_arrays(mode, first, count, inst, 0); }
GLB(glDrawElements, void, GLenum mode, GLsizei count, GLenum type, const void *indices) { draw_elements(mode, count, type, indices, 0, 1, 0); }
// The range is the caller's bound on the indices. Client arrays already use the actual index span in draw_elements.
GLB(glDrawRangeElements, void, GLenum mode, GLuint start, GLuint end, GLsizei count, GLenum type, const void *indices) {
    if (end < start || count < 0) { gl_error(GL_INVALID_VALUE); return; }
    draw_elements(mode, count, type, indices, 0, 1, 0);
}
GLB(glDrawRangeElementsBaseVertex, void, GLenum mode, GLuint start, GLuint end, GLsizei count, GLenum type, const void *indices, GLint base) {
    if (end < start || count < 0) { gl_error(GL_INVALID_VALUE); return; }
    draw_elements(mode, count, type, indices, base, 1, 0);
}
GLB(glDrawElementsBaseVertex, void, GLenum mode, GLsizei count, GLenum type, const void *indices, GLint base) { draw_elements(mode, count, type, indices, base, 1, 0); }
GLB(glDrawElementsInstanced, void, GLenum mode, GLsizei count, GLenum type, const void *indices, GLsizei inst) { draw_elements(mode, count, type, indices, 0, inst, 0); }
GLB(glDrawElementsInstancedBaseVertex, void, GLenum mode, GLsizei count, GLenum type, const void *indices, GLsizei inst, GLint base) { draw_elements(mode, count, type, indices, base, inst, 0); }
/* r64: BaseInstance (core 4.2) y MultiDraw (core 1.4/3.1) no existían: eglGetProcAddress devolvía nulo a un guest que no
 * comprueba porque es core (los alias EXT sí apuntaban a estos nombres). Gemelos VK (firstInstance) y NVN (base_instance)
 * ya servían; Metal toma baseInstance tal cual. */
GLB(glDrawArraysInstancedBaseInstance, void, GLenum mode, GLint first, GLsizei count, GLsizei inst, GLuint base_inst) { draw_arrays(mode, first, count, inst, base_inst); }
GLB(glDrawElementsInstancedBaseInstance, void, GLenum mode, GLsizei count, GLenum type, const void *indices, GLsizei inst, GLuint base_inst) { draw_elements(mode, count, type, indices, 0, inst, base_inst); }
GLB(glDrawElementsInstancedBaseVertexBaseInstance, void, GLenum mode, GLsizei count, GLenum type, const void *indices, GLsizei inst, GLint base, GLuint base_inst) { draw_elements(mode, count, type, indices, base, inst, base_inst); }
GLB(glMultiDrawArrays, void, GLenum mode, const GLint *first, const GLsizei *count, GLsizei n) {
    if (n < 0 || (n && (!first || !count))) { gl_error(GL_INVALID_VALUE); return; }
    for (GLsizei i = 0; i < n; i++) draw_arrays(mode, first[i], count[i], 1, 0);
}
GLB(glMultiDrawElements, void, GLenum mode, const GLsizei *count, GLenum type, const void *const *indices, GLsizei n) {
    if (n < 0 || (n && (!count || !indices))) { gl_error(GL_INVALID_VALUE); return; }
    for (GLsizei i = 0; i < n; i++) draw_elements(mode, count[i], type, indices[i], 0, 1, 0);
}
GLB(glMultiDrawElementsBaseVertex, void, GLenum mode, const GLsizei *count, GLenum type, const void *const *indices, GLsizei n, const GLint *base) {
    if (n < 0 || (n && (!count || !indices || !base))) { gl_error(GL_INVALID_VALUE); return; }
    for (GLsizei i = 0; i < n; i++) draw_elements(mode, count[i], type, indices[i], base[i], 1, 0);
}

// ---------- Clears ----------
static uint8_t draw_colors(void) {
    if (!S.fb) return S.default_draw != 0;
    fb_t *f = fb_of(S.fb);
    uint8_t active = 0;
    if (f) for (int i = 0; i < NGL_COLORS; i++) if (f->draw[i] && f->col[f->draw[i] - 1].kind) active |= 1u << i;
    return active;
}
static void clear_quad(int bits, const double *color, unsigned cmask) {
    @autoreleasepool {
        static __strong id<MTLRenderPipelineState> cache[16]; static uint64_t ck[16]; static int nc;
        MTLPixelFormat pf = P.cpf[0];
        uint64_t key = (uint64_t)pf | (uint64_t)P.dpf << 16 | (uint64_t)P.spf << 32 | (uint64_t)cmask << 48 | (uint64_t)P.samples << 52;   /* r60 */
        id<MTLRenderPipelineState> pso = nil;
        for (int i = 0; i < nc; i++) if (ck[i] == key) pso = cache[i];
        if (!pso && g_util) {
            MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
            pd.vertexFunction = [g_util newFunctionWithName:@"clr_vs"];
            pd.fragmentFunction = [g_util newFunctionWithName:pf ? (color_is_uint(pf) ? @"clr_fs_uint" : @"clr_fs") : @"clr_fs_none"];
            pd.colorAttachments[0].pixelFormat = pf;
            pd.colorAttachments[0].writeMask = mtl_color_mask(cmask);
            pd.depthAttachmentPixelFormat = P.dpf; pd.stencilAttachmentPixelFormat = P.spf;
            pd.rasterSampleCount = P.samples ? P.samples : 1;   /* r60 */
            NSError *err = nil; pso = [g_dev newRenderPipelineStateWithDescriptor:pd error:&err];
            if (!pso) { RED1("clear pipeline: %s", err.localizedDescription.UTF8String); return; }
            if (nc < 16) { ck[nc] = key; cache[nc++] = pso; }
        }
        if (!pso) return;
        int d_clr = ((bits & GL_DEPTH_BUFFER_BIT) && P.dpf) != 0;
        int s_clr = ((bits & GL_STENCIL_BUFFER_BIT) && P.spf) != 0;
        uint32_t dkey = ((uint32_t)d_clr << 10) | ((uint32_t)s_clr << 9) | (s_clr ? (uint32_t)(S.st[0].wmask & 0xff) : 0u);
        static __strong id<MTLDepthStencilState> dcache[32]; static uint32_t dck[32]; static int ndc;
        id<MTLDepthStencilState> dss = nil;
        for (int i = 0; i < ndc; i++) if (dck[i] == dkey) { dss = dcache[i]; break; }
        if (!dss) {
            MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
            if (d_clr) { dd.depthCompareFunction = MTLCompareFunctionAlways; dd.depthWriteEnabled = YES; }
            if (s_clr) {
                MTLStencilDescriptor *s = [MTLStencilDescriptor new]; s.stencilCompareFunction = MTLCompareFunctionAlways; s.depthStencilPassOperation = MTLStencilOperationReplace;
                s.writeMask = S.st[0].wmask & 0xff; dd.frontFaceStencil = s; dd.backFaceStencil = s;
            }
            dss = [g_dev newDepthStencilStateWithDescriptor:dd];
            if (ndc < 32) { dck[ndc] = dkey; dcache[ndc++] = dss; }
        }
        id<MTLRenderCommandEncoder> e = g_enc;
        [e setRenderPipelineState:pso]; [e setDepthStencilState:dss];
        [e setCullMode:MTLCullModeNone]; [e setTriangleFillMode:MTLTriangleFillModeFill]; [e setStencilReferenceValue:S.clear_s & 0xff];
        [e setViewport:(MTLViewport){0, 0, P.w, P.h, 0, 1}];
        int sc[4] = {0, 0, (int)P.w, (int)P.h};
        if (S.scissor) {
            int x0 = S.sc[0] < 0 ? 0 : S.sc[0], y0 = S.sc[1] < 0 ? 0 : S.sc[1]; int64_t x1 = (int64_t)S.sc[0] + S.sc[2], y1 = (int64_t)S.sc[1] + S.sc[3];   /* r46: x+w desbordaba int */
            if (x1 > (int)P.w) x1 = P.w; if (y1 > (int)P.h) y1 = P.h;
            sc[0] = x0 < (int)P.w ? x0 : (int)P.w; sc[1] = y0 < (int)P.h ? y0 : (int)P.h; sc[2] = x1 > sc[0] ? x1 - sc[0] : 0; sc[3] = y1 > sc[1] ? y1 - sc[1] : 0;
        }
        [e setScissorRect:(MTLScissorRect){sc[0], sc[1], sc[2], sc[3]}];
        float z = (float)S.clear_d; [e setVertexBytes:&z length:4 atIndex:0];
        if (color_is_uint(pf)) {
            uint32_t c[4]; for (int i = 0; i < 4; i++) c[i] = color[i] != color[i] || color[i] <= 0 ? 0 : color[i] >= UINT32_MAX ? UINT32_MAX : (uint32_t)color[i];
            [e setFragmentBytes:c length:sizeof c atIndex:0];
        } else if (pf) { float c[4]; for (int i = 0; i < 4; i++) c[i] = (float)color[i]; [e setFragmentBytes:c length:sizeof c atIndex:0]; }
        query_count(0);   // this internal clear quad does not belong to a GL occlusion query
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        query_count(1);
        enc_reset();   // the next draw sets its own state again
    }
}
// Full clears become load actions. A partial colour clear uses a quad at one output at a time.
static void clear_buffers(GLbitfield mask, uint8_t colors, const double *color) {
    uint32_t fw, fh; fb_size(S.fb, &fw, &fh);
    int full = !S.scissor || (S.sc[0] <= 0 && S.sc[1] <= 0 && (int64_t)S.sc[0] + S.sc[2] >= (int64_t)fw && (int64_t)S.sc[1] + S.sc[3] >= (int64_t)fh);   /* r46 */
    int bits = mask & (GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    if (!S.dmask) bits &= ~GL_DEPTH_BUFFER_BIT;
    if ((bits & GL_STENCIL_BUFFER_BIT) && (S.st[0].wmask & 0xff) != 0xff) full = 0;
    uint8_t active = draw_colors(); colors &= active;
    for (int i = 0; i < NGL_COLORS; i++) if (colors & (1u << i)) {
        if (!S.cmask[i]) colors &= ~(1u << i);
        else if (S.cmask[i] != 0xf) full = 0;
    }
    if (!bits && !colors) return;
    if (full) {
        if (g_pend_clear.bits && g_pend_clear.fb != S.fb) clears_flush();
        if (P.open) pass_end();
        g_pend_clear.fb = S.fb; g_pend_clear.bits |= bits; g_pend_clear.colors |= colors;
        if (bits & GL_DEPTH_BUFFER_BIT) g_pend_clear.d = S.clear_d;
        if (bits & GL_STENCIL_BUFFER_BIT) g_pend_clear.s = S.clear_s;
        if (colors) g_pend_clear.bits |= GL_COLOR_BUFFER_BIT;
        for (int i = 0; i < NGL_COLORS; i++) if (colors & (1u << i)) memcpy(g_pend_clear.c[i], color, sizeof g_pend_clear.c[i]);
        return;
    }
    if (active <= 1) {
        if (pass_ensure()) clear_quad(bits, color, colors ? S.cmask[0] : 0);
        return;
    }
    clears_flush(); pass_end();
    for (int i = 0; i < NGL_COLORS; i++) if (colors & (1u << i)) {
        pass_begin(i);
        if (P.open) { clear_quad(bits, color, S.cmask[i]); bits = 0; }
        pass_end();
    }
    if (bits) {
        pass_begin(NGL_COLORS);
        if (P.open) clear_quad(bits, color, 0);
        pass_end();
    }
}
GLB(glClear, void, GLbitfield mask) {   /*r70*/
    if (mask & ~(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT | 0x80u)) { gl_error(GL_INVALID_VALUE); return; }
    if (mask & 0x80u) RED1("glClear(GL_ACCUM_BUFFER_BIT): no accumulation buffer");
    double c[4] = {S.clear_c[0], S.clear_c[1], S.clear_c[2], S.clear_c[3]}; clear_buffers(mask, mask & GL_COLOR_BUFFER_BIT ? UINT8_MAX : 0, c);
}
static float fin_f(float x) { uint32_t b; memcpy(&b, &x, 4); return (b & 0x7fffffff) > 0x7f800000 ? 0 : x > 1e30f ? 1e30f : x < -1e30f ? -1e30f : x; }   /*r72+r81: NaN por bits (x!=x se borra con finite-math-only)*/
GL(glClearColor, void, GLfloat r, GLfloat g, GLfloat b, GLfloat a) { S.clear_c[0] = fin_f(r); S.clear_c[1] = fin_f(g); S.clear_c[2] = fin_f(b); S.clear_c[3] = fin_f(a); }
GL(glClearDepth, void, GLdouble d) { S.clear_d = d != d ? 1 : d < 0 ? 0 : d > 1 ? 1 : d; }   /* r57: NaN slipped past both comparisons into clearDepth */
GL(glClearDepthf, void, GLfloat d) { S.clear_d = d != d ? 1 : d < 0 ? 0 : d > 1 ? 1 : d; }
GL(glClearStencil, void, GLint s) { S.clear_s = s; }
static float clamp01(double x) { uint64_t b; memcpy(&b, &x, 8); return (b & 0x7fffffffffffffffULL) > 0x7ff0000000000000ULL ? 0 : x < 0 ? 0 : x > 1 ? 1 : (float)x; }   /* r57+r81: NaN por bits */
GL(glDepthRange, void, GLdouble n, GLdouble f) { S.dnear = clamp01(n); S.dfar = clamp01(f); }
GL(glDepthRangef, void, GLfloat n, GLfloat f) { S.dnear = clamp01(n); S.dfar = clamp01(f); }
/* r64: solo existía glClearBufferfv; iv/uiv/fi (core 3.0) devolvían nulo. Gemelos NVN ClearColori/ui y VK clearValue ya
 * servían el clear tipado. El color viaja en double (exacto para int/uint de 32 bits) hasta el load action o el quad. */
GLB(glClearBufferfv, void, GLenum buffer, GLint drawbuffer, const GLfloat *v) {
    if (!v) { gl_error(GL_INVALID_VALUE); return; }
    { GLenum e = clear_err(buffer, drawbuffer, 0); if (e) { gl_error(e); return; } }   /*r73*/
    if (buffer == GL_COLOR && drawbuffer >= 0 && drawbuffer < NGL_COLORS) { double c[4] = {v[0], v[1], v[2], v[3]}; clear_buffers(0, 1u << drawbuffer, c); }
    else if (buffer == GL_DEPTH && !drawbuffer) { double keep = S.clear_d; S.clear_d = v[0] != v[0] ? 1 : v[0] < 0 ? 0 : v[0] > 1 ? 1 : v[0];   /* r57 */ h_glClear(GL_DEPTH_BUFFER_BIT); S.clear_d = keep; }
    else { gl_error(GL_INVALID_ENUM); RED1("glClearBufferfv(%#x, %d) not implemented", buffer, drawbuffer); }
}
GLB(glClearBufferiv, void, GLenum buffer, GLint drawbuffer, const GLint *v) {
    if (!v) { gl_error(GL_INVALID_VALUE); return; }
    { GLenum e = clear_err(buffer, drawbuffer, 1); if (e) { gl_error(e); return; } }   /*r73*/
    if (buffer == GL_COLOR && drawbuffer >= 0 && drawbuffer < NGL_COLORS) { double c[4] = {v[0], v[1], v[2], v[3]}; clear_buffers(0, 1u << drawbuffer, c); }
    else if (buffer == GL_STENCIL && !drawbuffer) { int keep = S.clear_s; S.clear_s = v[0]; h_glClear(GL_STENCIL_BUFFER_BIT); S.clear_s = keep; }
    else { gl_error(GL_INVALID_ENUM); RED1("glClearBufferiv(%#x, %d) not implemented", buffer, drawbuffer); }
}
GLB(glClearBufferuiv, void, GLenum buffer, GLint drawbuffer, const GLuint *v) {
    if (!v) { gl_error(GL_INVALID_VALUE); return; }
    { GLenum e = clear_err(buffer, drawbuffer, 2); if (e) { gl_error(e); return; } }   /*r73*/
    if (buffer == GL_COLOR && drawbuffer >= 0 && drawbuffer < NGL_COLORS) { double c[4] = {v[0], v[1], v[2], v[3]}; clear_buffers(0, 1u << drawbuffer, c); }
    else { gl_error(GL_INVALID_ENUM); RED1("glClearBufferuiv(%#x, %d) not implemented", buffer, drawbuffer); }
}
GLB(glClearBufferfi, void, GLenum buffer, GLint drawbuffer, GLfloat depth, GLint stencil) {
    { GLenum e = clear_err(buffer, drawbuffer, 3); if (e) { gl_error(e); return; } }   /*r73*/
    double keep_d = S.clear_d; int keep_s = S.clear_s;
    S.clear_d = depth != depth ? 1 : depth < 0 ? 0 : depth > 1 ? 1 : depth; S.clear_s = stencil;
    h_glClear(GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    S.clear_d = keep_d; S.clear_s = keep_s;
}

// ---------- State ----------
static uint8_t *cap_of(GLenum cap) {
    if (cap >= GL_CLIP_DISTANCE0 && cap < GL_CLIP_DISTANCE0 + NCLIP) return &S.clip[cap - GL_CLIP_DISTANCE0];
    switch (cap) { case GL_DEPTH_TEST: return &S.depth; case GL_CULL_FACE: return &S.cull; case GL_SCISSOR_TEST: return &S.scissor;   /* r63: GL_BLEND es por attachment, ver cap_set */
                   case GL_STENCIL_TEST: return &S.stencil; case GL_SAMPLE_MASK: return &S.sample_mask_on;
                   case 0x809e /* SAMPLE_ALPHA_TO_COVERAGE */: return &S.a2c; case 0x809f /* SAMPLE_ALPHA_TO_ONE */: return &S.a2one; case 0x80a0 /* SAMPLE_COVERAGE */: return &S.sample_cov_on;   /* r61/r63 */
                   case 0x8f9d /* PRIMITIVE_RESTART */: return &S.restart; case 0x8d69 /* PRIMITIVE_RESTART_FIXED_INDEX */: return &S.restart_fixed;
                   case 0x864f /* DEPTH_CLAMP */: return &S.depth_clamp; case 0x8c89 /* RASTERIZER_DISCARD */: return &S.rast_discard;   /* r62 */
                   case GL_POLYGON_OFFSET_FILL: return &S.poffset; case 0x2a02 /* POLYGON_OFFSET_LINE */: return &S.poffset_line; }
    return NULL;
}
static int cap_bit2(GLenum c) {   /*r70*/
    if (c >= 0xd90 && c <= 0xd98) return 17 + (int)(c - 0xd90);   // MAP1_*
    if (c >= 0xdb0 && c <= 0xdb8) return 26 + (int)(c - 0xdb0);   // MAP2_*
    switch (c) { case 0xbd0: return 0; case 0x809d: return 1; case 0xb10: return 2; case 0xb20: return 3; case 0xb41: return 4;
        case 0x2a01: return 5; case 0xd80: return 6; case 0x8458: return 7; case 0x8861: return 8; case 0x8642: return 9;
        case 0x8643: return 10; case 0x884f: return 11; case 0x92e0: return 12; case 0x8242: return 13;
        case 0x806f: return 14; case 0x8513: return 15; case 0x84f5: return 16; }
    return -1;
}
static void cap_set(GLenum cap, int on) {
    if (cap == GL_BLEND) { memset(S.blend, on, sizeof S.blend); return; }   /* r63: el global pone todos los attachments */
    uint8_t *c = cap_of(cap);
    if (c) { *c = on; if (on && cap == 0x80a0) RED1("SAMPLE_COVERAGE: sample coverage mask not implemented");   /* r61 */
             if (on && cap == GL_SAMPLE_MASK && S.sample_mask != UINT32_MAX) RED1("SAMPLE_MASK %#x: sample mask not implemented", S.sample_mask); return; }   /* r63: se aceptaba en silencio y se dibujaban todas las muestras */
    if (cap == GL_COLOR_TABLE) { S.color_table = on; return; }
    // the fixed pipeline's (Fixed function): texturing per texture unit, the alpha test; lighting and fog are not implemented
    if (cap == GL_TEXTURE_2D) { if (S.unit < 32) F.tex2d = on ? F.tex2d | 1u << S.unit : F.tex2d & ~(1u << S.unit); return; }
    if (cap == 0xde0) { if (S.unit < 32) F.tex1d = on ? F.tex1d | 1u << S.unit : F.tex1d & ~(1u << S.unit); if (on) RED1("GL_TEXTURE_1D: 1D texturing stored, not applied"); return; }   /* r70 */
    if (cap == GL_ALPHA_TEST) { F.atest = (uint8_t)on; return; }
    { int b = ff_cap_bit(cap); if (b >= 0) {   /* r69: luz/fog/texgen/stipple/logic/program ARB: estado guardado, no aplicado */
        if (on && !(F.caps >> b & 1)) RED1("glEnable(%#x): fixed-function state stored, not applied", cap);
        F.caps = on ? F.caps | 1u << b : F.caps & ~(1u << b); return; } }
    if (cap == GL_FRAMEBUFFER_SRGB) {
        if (S.srgb != on) { clears_flush(); pass_end(); S.srgb = on; }
        return;
    }
    { int b = cap_bit2(cap); if (b >= 0) {   /*r70*/
        if (on && !(S.caps2 >> b & 1) && b != 0 && b != 1 && b != 9 && b != 11 && b != 12 && b != 13)
            RED1("glEnable(%#x): capability stored, not applied", cap);
        S.caps2 = on ? S.caps2 | 1ull << b : S.caps2 & ~(1ull << b); return; } }
    gl_error(GL_INVALID_ENUM);   /*r70*/
    static GLenum seen[32]; static int n;
    for (int i = 0; i < n; i++) if (seen[i] == cap) return;
    if (n < 32) { seen[n++] = cap; GLOG("[RED] gl%s(%#x) not implemented", on ? "Enable" : "Disable", cap); }
}
GLB(glEnable, void, GLenum cap) { cap_set(cap, 1); }
GLB(glDisable, void, GLenum cap) { cap_set(cap, 0); }
GL(glPrimitiveRestartIndex, void, GLuint index) { S.restart_index = index; }
static uint8_t color_mask(uint32_t r, uint32_t g, uint32_t b, uint32_t a) {
    return (r & 0xff ? 1 : 0) | (g & 0xff ? 2 : 0) | (b & 0xff ? 4 : 0) | (a & 0xff ? 8 : 0);
}
GL(glColorMask, void, uint32_t r, uint32_t g, uint32_t b, uint32_t a) { memset(S.cmask, color_mask(r, g, b, a), sizeof S.cmask); }
GL(glColorMaski, void, GLuint buf, uint32_t r, uint32_t g, uint32_t b, uint32_t a) {
    if (buf >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; }
    S.cmask[buf] = color_mask(r, g, b, a);
}
GL(glDepthMask, void, uint32_t m) { S.dmask = (m & 0xff) != 0; }
GL(glDepthFunc, void, GLenum f) { if (f >= GL_NEVER && f <= GL_NEVER + 7) S.dfunc = f; else gl_error(GL_INVALID_ENUM); }   /*r70*/
/* r61: un factor/ecuación inválido se guardaba y luego caía a GL_ONE/ADD en silencio; GL manda INVALID_ENUM y conservar el estado */
static int blend_factor_ok(GLenum f) { return bcode(f) != 19; }
static int blend_dst_ok(GLenum f) { return blend_factor_ok(f) && f != GL_SRC_ALPHA_SATURATE; }   /* r61: saturate solo es factor fuente */
static int blend_eq_ok(GLenum e) { return e == GL_FUNC_ADD || e == GL_FUNC_SUBTRACT || e == GL_FUNC_REVERSE_SUBTRACT || e == GL_MIN || e == GL_MAX; }
/* r63: el estado global pone los 8 attachments; los indexados (core 4.0) solo el suyo. Gemelos VK (pAttachments) y NVN ya mezclaban por target; aquí el entry point ni existía. */
GL(glBlendFunc, void, GLenum s, GLenum d) { if (!blend_factor_ok(s) || !blend_dst_ok(d)) { gl_error(GL_INVALID_ENUM); return; } for (int i = 0; i < NGL_COLORS; i++) { S.bsrc[i] = S.bsa[i] = s; S.bdst[i] = S.bda[i] = d; } }
GL(glBlendFuncSeparate, void, GLenum sc, GLenum dc, GLenum sa, GLenum da) {
    if (!blend_factor_ok(sc) || !blend_dst_ok(dc) || !blend_factor_ok(sa) || !blend_dst_ok(da)) { gl_error(GL_INVALID_ENUM); return; }
    for (int i = 0; i < NGL_COLORS; i++) { S.bsrc[i] = sc; S.bdst[i] = dc; S.bsa[i] = sa; S.bda[i] = da; }
}
GL(glBlendEquation, void, GLenum e) { if (!blend_eq_ok(e)) { gl_error(GL_INVALID_ENUM); return; } for (int i = 0; i < NGL_COLORS; i++) S.eqc[i] = S.eqa[i] = e; }
GL(glBlendEquationSeparate, void, GLenum c, GLenum a) { if (!blend_eq_ok(c) || !blend_eq_ok(a)) { gl_error(GL_INVALID_ENUM); return; } for (int i = 0; i < NGL_COLORS; i++) { S.eqc[i] = c; S.eqa[i] = a; } }
GL(glBlendFunci, void, GLuint buf, GLenum s, GLenum d) { if (buf >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; } if (!blend_factor_ok(s) || !blend_dst_ok(d)) { gl_error(GL_INVALID_ENUM); return; } S.bsrc[buf] = S.bsa[buf] = s; S.bdst[buf] = S.bda[buf] = d; }
GL(glBlendFuncSeparatei, void, GLuint buf, GLenum sc, GLenum dc, GLenum sa, GLenum da) {
    if (buf >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; }
    if (!blend_factor_ok(sc) || !blend_dst_ok(dc) || !blend_factor_ok(sa) || !blend_dst_ok(da)) { gl_error(GL_INVALID_ENUM); return; }
    S.bsrc[buf] = sc; S.bdst[buf] = dc; S.bsa[buf] = sa; S.bda[buf] = da;
}
GL(glBlendEquationi, void, GLuint buf, GLenum e) { if (buf >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; } if (!blend_eq_ok(e)) { gl_error(GL_INVALID_ENUM); return; } S.eqc[buf] = S.eqa[buf] = e; }
GL(glBlendEquationSeparatei, void, GLuint buf, GLenum c, GLenum a) { if (buf >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; } if (!blend_eq_ok(c) || !blend_eq_ok(a)) { gl_error(GL_INVALID_ENUM); return; } S.eqc[buf] = c; S.eqa[buf] = a; }
static void capi_set(GLenum cap, GLuint i, int on) {   /*r70*/
    if (cap == GL_BLEND) { if (i < NGL_COLORS) S.blend[i] = (uint8_t)on; else gl_error(GL_INVALID_VALUE); return; }
    if (cap == GL_SCISSOR_TEST) { if (!i) S.scissor = (uint8_t)on; else gl_error(GL_INVALID_VALUE); return; }
    gl_error(GL_INVALID_ENUM); RED1("glEnablei(%#x, %u) not implemented", cap, i);
}
GL(glEnablei, void, GLenum cap, GLuint index) { capi_set(cap, index, 1); }
GL(glDisablei, void, GLenum cap, GLuint index) { capi_set(cap, index, 0); }
GL(glIsEnabledi, uint32_t, GLenum cap, GLuint index) {
    if (cap == GL_BLEND && index < NGL_COLORS) return S.blend[index];
    if (cap == GL_SCISSOR_TEST && !index) return S.scissor;
    gl_error(cap == GL_BLEND || cap == GL_SCISSOR_TEST ? GL_INVALID_VALUE : GL_INVALID_ENUM); return 0;
}
GL(glBlendColor, void, GLfloat r, GLfloat g, GLfloat b, GLfloat a) {   /*r72: GL clampa a [0,1], NaN incluido*/
    S.blend_c[0] = clamp01(r); S.blend_c[1] = clamp01(g); S.blend_c[2] = clamp01(b); S.blend_c[3] = clamp01(a);
}
// This state affects multisample fragments. The host's attachments currently have no sample buffers.
GL(glSampleMaski, void, GLuint index, GLbitfield mask) {
    if (index) { gl_error(GL_INVALID_VALUE); return; }
    S.sample_mask = mask;
    if (S.sample_mask_on && mask != UINT32_MAX) RED1("glSampleMaski(%#x): sample mask not implemented", mask);   /* r63 */
}
/* r61: core 4.0/1.3 sin entry point: eglGetProcAddress devolvía nulo y el guest que no comprueba (es core) saltaba a 0.
 * El sombreado por muestra y la cobertura por máscara no los sirve Metal en el PSO: se guarda el estado, se dice en RED
 * al pedirlo y el draw sigue por píxel (menor, como sampleRateShading VK). */
GL(glMinSampleShading, void, GLfloat v) {
    S.min_sample_shading = clamp01(v);   /*r72: NaN se guardaba*/
    if (S.min_sample_shading > 0) RED1("glMinSampleShading(%g): fragments are shaded per pixel", (double)v);
}
GL(glSampleCoverage, void, GLfloat v, uint32_t invert) {
    S.sample_cov = clamp01(v); S.sample_cov_invert = invert != 0;   /*r72*/
    if (S.sample_cov_on) RED1("glSampleCoverage: sample coverage mask not implemented");
}
GL(glGetMultisamplefv, void, GLenum pname, GLuint index, GLfloat *val) {
    if (pname != 0x8e50 /* SAMPLE_POSITION */) { gl_error(GL_INVALID_ENUM); return; }
    uint32_t samples = P.samples ? P.samples : 1;
    if (index >= samples || !OUT_OK(val)) { if (index >= samples) gl_error(GL_INVALID_VALUE); return; }   /*r72: val NULL*/
    val[0] = 0.5f; val[1] = 0.5f;   /* posición central: el patrón real de Metal no se expone (menor) */
}
GL(glCullFace, void, GLenum m) {   /* r61: inválido se guardaba y el query lo devolvía; GL manda INVALID_ENUM y conservar */
    if (m != GL_FRONT && m != GL_BACK && m != GL_FRONT_AND_BACK) { gl_error(GL_INVALID_ENUM); return; } S.cull_face = m;
}
GL(glFrontFace, void, GLenum m) { if (m == GL_CW || m == GL_CCW) S.front = m; else gl_error(GL_INVALID_ENUM); }   /* r61 */
// Points are as big as the vertex shader's point size output says (Metal has no fixed size). Wireframe is Metal's triangle fill mode, for both faces (DOOM 3 sets it once while it
// puts its state in order); points for polygons and a mode for one face only are not implemented
GL(glPointSize, void, GLfloat s) { if (!(s > 0) || s > 1e30f) { gl_error(GL_INVALID_VALUE); return; } S.psize = s; }   /*r72: Inf*/   /*r70*/
// Metal draws lines one pixel wide; Fate/hollow ataraxia REMASTERED sets 1 before its draws
GL(glLineWidth, void, GLfloat w) {   /*r70*/
    if (!(w > 0) || w > 1e30f) { gl_error(GL_INVALID_VALUE); return; }   /*r72: Inf*/
    S.lwidth = w; if (w != 1) RED1("glLineWidth(%g): lines are drawn one pixel wide", w);
}
GL(glPolygonMode, void, GLenum face, GLenum mode) {   /*r70*/
    if (mode < 0x1b00 || mode > 0x1b02 || (face != GL_FRONT && face != GL_BACK && face != GL_FRONT_AND_BACK)) { gl_error(GL_INVALID_ENUM); return; }
    if (face != GL_FRONT_AND_BACK) RED1("glPolygonMode of one face (%#x): both faces take it in Metal", face);
    if (mode == 0x1b00) RED1("glPolygonMode(GL_POINT): polygons are filled, not points");
    for (int i = 0; i < 2; i++) if (face == GL_FRONT_AND_BACK || face == (GLenum)(GL_FRONT + i)) S.pmode[i] = (uint8_t)(mode - 0x1b00);
    S.lines = S.pmode[0] == 1 || S.pmode[1] == 1;
}
static int hint_index(GLenum t) {   /* r70 */
    switch (t) { case 0xc50: return 0; case 0xc51: return 1; case 0xc52: return 2; case 0xc53: return 3; case 0xc54: return 4;
        case 0x84ef: return 5; case 0x8192: return 6; case 0x8b8b: return 7; }
    return -1;
}
GL(glHint, void, GLenum target, GLenum mode) {   /*r70*/
    int i = hint_index(target);
    if (i < 0 || mode < 0x1100 || mode > 0x1102) { gl_error(GL_INVALID_ENUM); return; }
    S.hint[i] = (uint16_t)mode;
}
// The compatibility profile's shading model applies to the fixed pipeline's colours; GLSL programs interpolate smoothly unless a varying says flat (DOOM 3 sets GL_SMOOTH)
GL(glShadeModel, void, GLenum mode) { if (mode != 0x1d00 && mode != 0x1d01) { gl_error(GL_INVALID_ENUM); return; } F.shade = mode == 0x1d01; if (!F.shade) RED1("glShadeModel(GL_FLAT): only GL_SMOOTH is implemented"); }   /* r69 */
// Two-sided stencil: DOOM 3's shadow volumes count front and back faces the other way in one draw (GL_ATI_separate_stencil, GL 2.0's glStencilOpSeparate)
static int st_faces(GLenum face, const char *fn) {   // bit 0 front, bit 1 back
    if (face == GL_FRONT) return 1; if (face == GL_BACK) return 2; if (face == GL_FRONT_AND_BACK) return 3;
    gl_error_at(GL_INVALID_ENUM, fn); return 0;
}
static void st_func(int faces, GLenum f, GLint ref, GLuint mask) {
    if (f < GL_NEVER || f > GL_NEVER + 7) { gl_error_at(GL_INVALID_ENUM, "glStencilFunc"); return; }
    for (int i = 0; i < 2; i++) if (faces >> i & 1) { S.st[i].func = f; S.st[i].ref = ref; S.st[i].mask = mask; }
}
static void st_op(int faces, GLenum sf, GLenum zf, GLenum zp) {   /*r70*/
    GLenum ops[3] = {sf, zf, zp};
    for (int k = 0; k < 3; k++) { GLenum o = ops[k];
        if (o != GL_KEEP && o != 0 && o != GL_REPLACE && o != GL_INCR && o != GL_DECR && o != GL_INVERT && o != GL_INCR_WRAP && o != GL_DECR_WRAP) {
            gl_error_at(GL_INVALID_ENUM, "glStencilOp"); return; } }
    for (int i = 0; i < 2; i++) if (faces >> i & 1) { S.st[i].fail = sf; S.st[i].zfail = zf; S.st[i].pass = zp; }
}
GL(glStencilFunc, void, GLenum f, GLint ref, GLuint mask) { st_func(3, f, ref, mask); }
GL(glStencilMask, void, GLuint m) { S.st[0].wmask = S.st[1].wmask = m; }
GL(glStencilOp, void, GLenum sf, GLenum zf, GLenum zp) { st_op(3, sf, zf, zp); }
GL(glStencilFuncSeparate, void, GLenum face, GLenum f, GLint ref, GLuint mask) { st_func(st_faces(face, __func__), f, ref, mask); }
GL(glStencilOpSeparate, void, GLenum face, GLenum sf, GLenum zf, GLenum zp) { st_op(st_faces(face, __func__), sf, zf, zp); }
GL(glStencilMaskSeparate, void, GLenum face, GLuint m) { int fs = st_faces(face, __func__); for (int i = 0; i < 2; i++) if (fs >> i & 1) S.st[i].wmask = m; }
GL(glStencilOpSeparateATI, void, GLenum face, GLenum sf, GLenum zf, GLenum zp) { st_op(st_faces(face, __func__), sf, zf, zp); }
GL(glStencilFuncSeparateATI, void, GLenum ff, GLenum bf, GLint ref, GLuint mask) { st_func(1, ff, ref, mask); st_func(2, bf, ref, mask); }
GL(glPolygonOffset, void, GLfloat f, GLfloat u) { S.pfactor = fin_f(f); S.punits = fin_f(u); S.pclamp = 0; }   /*r72*/
/* r46: w/h negativos guardados llegaban a MTLViewport/MTLScissorRect y
 * x+w desbordaba int en enc_state/clear; GL los rechaza y conserva el
 * estado anterior. */
GL(glViewport, void, GLint x, GLint y, GLsizei w, GLsizei h) { if (w < 0 || h < 0) { gl_error(GL_INVALID_VALUE); return; } S.vp[0] = x; S.vp[1] = y; S.vp[2] = w; S.vp[3] = h; }
GL(glScissor, void, GLint x, GLint y, GLsizei w, GLsizei h) { if (w < 0 || h < 0) { gl_error(GL_INVALID_VALUE); return; } S.sc[0] = x; S.sc[1] = y; S.sc[2] = w; S.sc[3] = h; }
/* r65: viewport/scissor/depth indexados (core 4.1) ausentes con el
 * singular servido; MAX_VIEWPORTS=1 (Metal: un viewport por draw), el
 * índice 0 es exacto y el resto INVALID_VALUE como manda GL. */
GL(glViewportIndexedf, void, GLuint i, GLfloat x, GLfloat y, GLfloat w, GLfloat h) {
    if (i) { gl_error(GL_INVALID_VALUE); return; }
    if (!(w >= 0) || !(h >= 0)) { gl_error(GL_INVALID_VALUE); return; }   /*r72: NaN pasaba a cast*/
    S.vp[0] = (GLint)x; S.vp[1] = (GLint)y; S.vp[2] = (GLint)w; S.vp[3] = (GLint)h;
}
GL(glViewportIndexedfv, void, GLuint i, const GLfloat *v) { if (OUT_OK(v)) h_glViewportIndexedf(i, v[0], v[1], v[2], v[3]); }   /*r72*/
GL(glViewportArrayv, void, GLuint first, GLsizei n, const GLfloat *v) {
    if (!RANGE_OK(first, n, 1, GL_INVALID_VALUE) || (n && !OUT_OK(v))) return;   /*r72*/
    for (GLsizei i = 0; i < n; i++) h_glViewportIndexedfv(first + (GLuint)i, v + 4 * i);
}
GL(glScissorIndexed, void, GLuint i, GLint x, GLint y, GLsizei w, GLsizei h) {
    if (i) { gl_error(GL_INVALID_VALUE); return; } h_glScissor(x, y, w, h);
}
GL(glScissorIndexedv, void, GLuint i, const GLint *v) { if (OUT_OK(v)) h_glScissorIndexed(i, v[0], v[1], v[2], v[3]); }   /*r72*/
GL(glScissorArrayv, void, GLuint first, GLsizei n, const GLint *v) {
    if (!RANGE_OK(first, n, 1, GL_INVALID_VALUE) || (n && !OUT_OK(v))) return;   /*r72*/
    for (GLsizei i = 0; i < n; i++) h_glScissorIndexedv(first + (GLuint)i, v + 4 * i);
}
GL(glDepthRangeIndexed, void, GLuint i, GLdouble n, GLdouble f) {
    if (i) { gl_error(GL_INVALID_VALUE); return; } h_glDepthRange(n, f);
}
GL(glDepthRangeArrayv, void, GLuint first, GLsizei n, const GLdouble *v) {
    if (!RANGE_OK(first, n, 1, GL_INVALID_VALUE) || (n && !OUT_OK(v))) return;   /*r72*/
    for (GLsizei i = 0; i < n; i++) h_glDepthRangeIndexed(first + (GLuint)i, v[2 * i], v[2 * i + 1]);
}
static int px_index(GLenum p) {   /*r70*/
    switch (p) { case 0xd00: return 9; case 0xd01: return 11; case 0xd02: return 2; case 0xd03: return 3; case 0xd04: return 4;
        case 0xcf1: return 10; case 0xcf3: return 0; case 0xcf4: return 1;
        case 0x806b: return 8; case 0x806c: return 7; case 0x806d: return 6; case 0x806e: return 5; }
    if (p >= 0x9127 && p <= 0x912e) return 12 + (int)(p - 0x9127);   // PACK/UNPACK_COMPRESSED_BLOCK_*
    return -1;
}
GL(glPixelStorei, void, GLenum p, GLint v) {
    if (p == GL_UNPACK_ALIGNMENT || p == GL_PACK_ALIGNMENT) {
        if (v != 1 && v != 2 && v != 4 && v != 8) { gl_error(GL_INVALID_VALUE); return; }
        if (p == GL_UNPACK_ALIGNMENT) S.unpack_align = v; else S.pack_align = v; return;
    }
    if (p == GL_UNPACK_ROW_LENGTH) { if (v < 0) gl_error(GL_INVALID_VALUE); else S.unpack_row = v; return; }
    if (p == 0xcf0) { S.unpack_swap = v != 0; return; }   // UNPACK_SWAP_BYTES (pixels_convert)
    int i = px_index(p);
    if (i < 0) { gl_error(GL_INVALID_ENUM); RED1("glPixelStorei(%#x, %d) not implemented", p, v); return; }
    if (v < 0 && i != 9 && i != 10 && i != 11) { gl_error(GL_INVALID_VALUE); return; }
    S.px[i] = i == 9 || i == 10 || i == 11 ? v != 0 : v;
    if (v && (i >= 5)) RED1("glPixelStorei(%#x, %d): stored, not applied", p, v);   // image height/skip images, LSB, compressed blocks
}
// Colour-index images through a palette (GL's compatibility pixel transfer: glColorTable, GL_INDEX_SHIFT / GL_INDEX_OFFSET); the game's texture loader sets a palette for its
// paletted images
GL(glPixelTransferi, void, GLenum p, GLint v) { if (p == GL_INDEX_SHIFT) S.index_shift = v; else if (p == GL_INDEX_OFFSET) S.index_offset = v; else RED1("glPixelTransferi(%#x) not implemented", p); }
GL(glColorTable, void, GLenum target, GLenum ifmt, GLsizei w, GLenum format, GLenum type, const void *table) {
    if (target != GL_COLOR_TABLE || type != GL_UNSIGNED_BYTE || (format != GL_RGBA && format != GL_RGB) || w <= 0 || !table) { RED1("glColorTable(%#x, %#x, %d, %#x, %#x) not implemented", target, ifmt, w, format, type); return; }
    S.npalette = w > 256 ? 256 : w; const uint8_t *s = table;
    for (int i = 0; i < S.npalette; i++) S.palette[i] = format == GL_RGBA ? (uint32_t)s[4 * i] | s[4 * i + 1] << 8 | s[4 * i + 2] << 16 | (uint32_t)s[4 * i + 3] << 24 : (uint32_t)s[3 * i] | s[3 * i + 1] << 8 | s[3 * i + 2] << 16 | 0xff000000u;
    RED1("paletted texture (glColorTable, %d entries): palette lookup at upload, the index shift is %d", w, S.index_shift);
}
GL(glGetError, GLenum, void) { GLenum e = g_gl_error; g_gl_error = GL_NO_ERROR; return e; }   // the flag above, read and cleared
// Everything recorded so far runs to its end (LÖVE when the window changes)
// glFlush: hand the commands encoded so far to the GPU without waiting. The layer commits at the frame's end, so a game that flushes in the middle of a frame
// (GameMaker's runner does, before a menu or a surface read) would otherwise see nothing but the pointer: eglGetProcAddress returned null for a name it only
// asks for, the guest called it and jumped to address 0 (Well Dweller's `CRASH sig=11 addr=0 pc=0 lr=main+0x3409a78`, at the pause menu).
GLB(glFlush, void, void) { if (g_pend_clear.bits) clears_flush(); dm_gfx_enter(); cb_commit(); dm_gfx_leave(); }
GLB(glFinish, void, void) { if (g_pend_clear.bits) clears_flush(); dm_gfx_enter(); id<MTLCommandBuffer> cb = cb_get(); cb_commit(); [cb waitUntilCompleted]; dm_gfx_leave(); }

// These three occlusion targets can share Metal's sample count. Closing a pass at a query boundary keeps each pass in exactly the queries that covered it.
static int query_target(GLenum target) {
    switch (target) {
        case GL_SAMPLES_PASSED: return 0;
        case GL_ANY_SAMPLES_PASSED: return 1;
        case GL_ANY_SAMPLES_PASSED_CONSERVATIVE: return 2;
    }
    if (target == 0x88bf || target == 0x8c87 || target == 0x8c88 || (target >= 0x82ec && target <= 0x82f7)) RED1("query target %#x: only occlusion queries are implemented", target);   /*r71: TIME_ELAPSED etc validos no impl.*/
    else gl_error(GL_INVALID_ENUM);   /*r71: target invalido en silencio*/
    return -1;
}
static gl_query_t *query_of(GLuint name) { return name && name < g_nqueries ? g_queries[name] : NULL; }
static int query_active(const gl_query_t *q) {
    return q == g_active_query[0] || q == g_active_query[1] || q == g_active_query[2];
}
static void query_free(gl_query_t *q) { q->passes = nil; q->timestamp = nil; free(q); }
GL(glGenQueries, void, GLsizei n, GLuint *ids) {
    if (!GEN_OK(n,ids)) return;
    for (GLsizei i = 0; i < n; i++) ids[i] = name_new(NAME_TAB(g_queries, g_nqueries, g_capqueries), sizeof(gl_query_t));
}
GL(glDeleteQueries, void, GLsizei n, const GLuint *ids) {
    if (!DEL_OK(n,ids)) return;
    for (GLsizei i = 0; i < n; i++) {
        gl_query_t *q = query_of(ids[i]);
        if (!q) continue;
        g_queries[ids[i]] = NULL; name_release(NAME_TAB(g_queries, g_nqueries, g_capqueries), ids[i]);
        if (query_active(q)) q->deleted = 1;
        else query_free(q);
    }
}
GLB(glBeginQuery, void, GLenum target, GLuint name) {
    int index = query_target(target);
    if (index < 0) return;
    gl_query_t *q = query_of(name);
    if (!q || g_active_query[index] || query_active(q) || q->target == GL_TIMESTAMP ||
        (q->target && (q->target == GL_SAMPLES_PASSED) != (target == GL_SAMPLES_PASSED))) {
        gl_error(GL_INVALID_OPERATION); return;
    }
    pass_end();
    q->target = target; q->serial = q->result = 0; q->name = name;   /* r65 */
    q->passes = [NSMutableArray new];
    g_active_query[index] = q;
}
GLB(glEndQuery, void, GLenum target) {
    int index = query_target(target);
    if (index < 0) return;
    gl_query_t *q = g_active_query[index];
    if (!q) { gl_error(GL_INVALID_OPERATION); return; }
    pass_end();
    g_active_query[index] = NULL;
    if (q->deleted) query_free(q);
}
GLB(glQueryCounter, void, GLuint name, GLenum target) {
    if (target != GL_TIMESTAMP) { gl_error(GL_INVALID_ENUM); return; }
    gl_query_t *q = query_of(name);
    if (!q || (q->target && q->target != GL_TIMESTAMP)) { gl_error(GL_INVALID_OPERATION); return; }
    // Place the timestamp after all work issued so far, including a deferred clear.
    // Metal reports GPU completion time for this command-buffer boundary.
    dm_gfx_enter();
    if (g_pend_clear.bits) clears_flush();
    q->target = target;
    q->timestamp = cb_get();
    q->serial = cb_commit();
    dm_gfx_leave();
}
static int query_result(GLuint name, GLenum p, uint64_t *v) {
    gl_query_t *q = query_of(name);
    if (!q || !q->target || query_active(q)) { gl_error(GL_INVALID_OPERATION); return 0; }
    if (p == GL_QUERY_RESULT_AVAILABLE) { *v = q->serial <= atomic_load(&g_done); return 1; }
    if (p != GL_QUERY_RESULT) { gl_error(GL_INVALID_ENUM); return 0; }
    if (q->target == GL_TIMESTAMP) {
        if (q->timestamp) {
            [q->timestamp waitUntilCompleted];
            q->result = (uint64_t)(q->timestamp.GPUEndTime * 1e9);
            q->timestamp = nil;
        }
        *v = q->result;
        return 1;
    }
    if (q->serial > atomic_load(&g_done)) {
        if (q->serial == g_serial) { dm_gfx_enter(); cb_commit(); dm_gfx_leave(); }
        dm_gl_drain();
    }
    @autoreleasepool {
        for (id<MTLBuffer> b in q->passes) q->result += *(const uint64_t *)b.contents;
        q->passes = nil;
    }
    *v = q->target == GL_SAMPLES_PASSED ? q->result : q->result != 0;
    return 1;
}
GLB(glGetQueryObjectuiv, void, GLuint name, GLenum p, GLuint *v) { if (!OUT_OK(v)) return;   /*r72*/
    uint64_t result;
    if (query_result(name, p, &result)) *v = result > UINT32_MAX ? UINT32_MAX : (GLuint)result;
}
GLB(glGetQueryObjecti64v, void, GLuint name, GLenum p, int64_t *v) { if (!OUT_OK(v)) return;   /*r72*/
    uint64_t result;
    if (query_result(name, p, &result)) *v = result > INT64_MAX ? INT64_MAX : (int64_t)result;
}
/* r65: gemelos 64/32 sin signo y queries indexadas (core 4.0/4.2)
 * ausentes; un timestamp de 64 bits se truncaba o saltaba a nulo. */
GLB(glGetQueryObjectui64v, void, GLuint name, GLenum p, uint64_t *v) { if (!OUT_OK(v)) return;   /*r72*/
    uint64_t result; if (query_result(name, p, &result)) *v = result;
}
GLB(glGetQueryObjectiv, void, GLuint name, GLenum p, GLint *v) { if (!OUT_OK(v)) return;   /*r72*/
    uint64_t result; if (query_result(name, p, &result)) *v = result > INT32_MAX ? INT32_MAX : (GLint)result;
}
GL(glGetQueryiv, void, GLenum target, GLenum p, GLint *v) { if (!OUT_OK(v)) return;   /*r72*/
    int index = query_target(target); if (index < 0) return;
    if (p == 0x8865) { *v = g_active_query[index] ? (GLint)g_active_query[index]->name : 0; return; }   // CURRENT_QUERY
    if (p == 0x8864) { *v = 64; return; }   // QUERY_COUNTER_BITS
    gl_error(GL_INVALID_ENUM);
}
GLB(glBeginQueryIndexed, void, GLenum target, GLuint index, GLuint name) {
    if (index) { gl_error(GL_INVALID_VALUE); return; } h_glBeginQuery(target, name);
}
GLB(glEndQueryIndexed, void, GLenum target, GLuint index) {
    if (index) { gl_error(GL_INVALID_VALUE); return; } h_glEndQuery(target);
}
GL(glGetQueryIndexediv, void, GLenum target, GLuint index, GLenum p, GLint *v) {
    if (index) { gl_error(GL_INVALID_VALUE); return; } h_glGetQueryiv(target, p, v);
}
// Debug output and labels (LÖVE's debug groups and its GL debug callback, used when the game asks for debug output): none here
GL(glDebugMessageCallback, void, void *cb, const void *user) { (void)cb; (void)user; }
GL(glDebugMessageControl, void, GLenum src, GLenum type, GLenum sev, GLsizei n, const GLuint *ids, uint32_t on) { (void)on; if (n < 0 || (n && !ids)) { gl_error(GL_INVALID_VALUE); return; } if ((src != 0x1100 && (src < 0x8246 || src > 0x824b)) || (type != 0x1100 && (type < 0x824c || type > 0x8251)) || (sev != 0x1100 && sev != 0x9146 && sev != 0x9147 && sev != 0x9148 && sev != 0x826b)) gl_error(GL_INVALID_ENUM); }   /*r72*/
static int sync_live(const void *); static int g_dbg_depth;   /*r73*/   /*r72*/
GL(glPushDebugGroup, void, GLenum src, GLuint id, GLsizei len, const GLchar *msg) { (void)id; if (src != 0x824a && src != 0x824b) { gl_error(GL_INVALID_ENUM); return; } if (len < -1 || (len && !msg)) { gl_error(GL_INVALID_VALUE); return; } if (g_dbg_depth >= 64) { gl_error(0x503); return; } g_dbg_depth++; }
GL(glPopDebugGroup, void, void) { if (!g_dbg_depth) gl_error(0x504); else g_dbg_depth--; }   /*r72: pop sin push en silencio*/
GL(glPushGroupMarkerEXT, void, GLsizei len, const GLchar *msg) { if (len < -1 || (len && !msg)) { gl_error(GL_INVALID_VALUE); return; } if (g_dbg_depth >= 64) { gl_error(0x503); return; } g_dbg_depth++; }   /*r73*/
GL(glPopGroupMarkerEXT, void, void) { if (!g_dbg_depth) gl_error(0x504); else g_dbg_depth--; }   /*r73*/
GL(glObjectLabel, void, GLenum id, GLuint name, GLsizei len, const GLchar *label) { (void)name; if (id < 0x82e0 || id > 0x82ea) { gl_error(GL_INVALID_ENUM); return; } if (len < -1 || (len && !label)) gl_error(GL_INVALID_VALUE); }   /*r72*/
/* r65: resto de KHR_debug core 4.3 ausente; sin etiquetas guardadas la
 * respuesta exacta es longitud 0 y ningún mensaje en la cola. */
GL(glGetObjectLabel, void, GLenum id, GLuint name, GLsizei buf, GLsizei *len, GLchar *label) {
    (void)name; if (id < 0x82e0 || id > 0x82ea) { gl_error(GL_INVALID_ENUM); return; }   /*r73*/
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (len) *len = 0;
    if (label && buf > 0) label[0] = 0;
}
GL(glObjectPtrLabel, void, const void *ptr, GLsizei len, const GLchar *label) { (void)ptr; if (len < -1 || (len && !label)) gl_error(GL_INVALID_VALUE); }   /*r72*/
GL(glGetObjectPtrLabel, void, const void *ptr, GLsizei buf, GLsizei *len, GLchar *label) {
    if (!sync_live(ptr)) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (len) *len = 0;
    if (label && buf > 0) label[0] = 0;
}
GL(glDebugMessageInsert, void, GLenum src, GLenum type, GLuint id, GLenum sev, GLsizei len, const GLchar *msg) {
    (void)id;
    if ((src != 0x824a && src != 0x824b) || type < 0x824c || type > 0x8251 || (sev != 0x9146 && sev != 0x9147 && sev != 0x9148 && sev != 0x826b)) { gl_error(GL_INVALID_ENUM); return; }   /*r72*/
    if (len < -1 || (len && !msg)) gl_error(GL_INVALID_VALUE);
}
GL(glGetDebugMessageLog, GLuint, GLuint n, GLsizei buf, GLenum *src, GLenum *type, GLuint *ids, GLenum *sev, GLsizei *lens, GLchar *log) {
    (void)n; (void)src; (void)type; (void)ids; (void)sev; (void)lens; (void)log;
    if (buf < 0) gl_error(GL_INVALID_VALUE);   /*r72*/
    return 0;
}

// ---------- Queries ----------
// Nintendo's GLEW loads the ES 2.0 compatibility entry points through this extension even in a desktop GL 4.5 context.
static const char *const g_exts[] = {"GL_ARB_ES3_2_compatibility", "GL_ARB_ES3_compatibility", "GL_ARB_ES2_compatibility", "GL_ARB_texture_compression_bptc", "GL_ARB_texture_compression_rgtc",
    "GL_EXT_texture_compression_s3tc", "GL_EXT_texture_filter_anisotropic", "GL_ARB_vertex_array_object", "GL_ARB_direct_state_access", "GL_ARB_half_float_vertex",
    "GL_ARB_framebuffer_object", "GL_ARB_texture_float", "GL_EXT_texture_sRGB", "GL_KHR_texture_compression_astc_ldr", "GL_NV_shadow_samplers_cube",
    // core in GL 4.5, named by a renderer that checks for them (DOOM 3 stops with "<name> not available" without the ones it needs); their functions are the core ones (gl_lookup)
    "GL_ARB_multitexture", "GL_ARB_texture_compression", "GL_ARB_vertex_buffer_object", "GL_ARB_map_buffer_range", "GL_ARB_draw_elements_base_vertex",
    "GL_ARB_uniform_buffer_object", "GL_ARB_buffer_storage", "GL_ARB_sync", "GL_ARB_seamless_cube_map", "GL_ARB_copy_image",
    "GL_ATI_separate_stencil", "GL_ARB_fragment_program"};
#define NEXTS (int)(sizeof g_exts / sizeof *g_exts)
GL(glGetString, const char *, GLenum n) {
    switch (n) {
        case GL_VENDOR: return "NVIDIA Corporation";
        case GL_RENDERER: return "NVIDIA Tegra X1 (nvgpu)/integrated (Metal)";
        case GL_VERSION: return g_ctx_es ? g_ctx_es->version : "4.5.0 NVIDIA 349.00";
        case GL_SHADING_LANGUAGE_VERSION:
            if (g_ctx_es && !g_ctx_es->glsl) { gl_error(GL_INVALID_ENUM); return NULL; }
            return g_ctx_es ? g_ctx_es->glsl : "4.50 NVIDIA";
        case GL_EXTENSIONS: {   // the compatibility profile's one string
            static char all[1024]; if (!all[0]) for (int i = 0; i < NEXTS; i++) { strlcat(all, g_exts[i], sizeof all); strlcat(all, " ", sizeof all); }
            return all;
        }
    }
    gl_error(GL_INVALID_ENUM); RED1("glGetString(%#x) not implemented", n); return NULL;   /* r70 */
}
GL(glGetStringi, const char *, GLenum n, GLuint i) {   /* r70 */
    if (n != GL_EXTENSIONS) { gl_error(GL_INVALID_ENUM); return NULL; }
    if (i >= (GLuint)NEXTS) { gl_error(GL_INVALID_VALUE); return NULL; }
    return g_exts[i];
}
GL(glMaxShaderCompilerThreadsARB, void, GLuint n) { (void)n; }   // ARB_parallel_shader_compile: shaders are built offline
GL(glIsEnabled, uint32_t, GLenum cap) {
    if (cap == GL_BLEND) return S.blend[0];   /* r63 */
    uint8_t *c = cap_of(cap);
    if (c) return *c;
    if (cap == GL_FRAMEBUFFER_SRGB) return S.srgb;
    if (cap == GL_COLOR_TABLE) return S.color_table != 0;
    if (cap == GL_TEXTURE_2D) return S.unit < 32 ? (F.tex2d >> S.unit & 1) : 0;
    if (cap == 0xde0) return S.unit < 32 ? (F.tex1d >> S.unit & 1) : 0;   /* r70 */
    if (cap == GL_ALPHA_TEST) return F.atest;
    { int b = ff_cap_bit(cap); if (b >= 0) return F.caps >> b & 1; }   /* r69 */
    { int b = cap_bit2(cap); if (b >= 0) return (uint32_t)(S.caps2 >> b & 1); }   /* r70 */
    gl_error(GL_INVALID_ENUM); RED1("glIsEnabled(%#x) not implemented (false)", cap);
    return 0;
}
static const uint8_t g_format_bits[F_N][6] = {
    [F_RGBA8] = {8, 8, 8, 8}, [F_BGRA8] = {8, 8, 8, 8}, [F_SRGBA8] = {8, 8, 8, 8}, [F_R8] = {8}, [F_RG8] = {8, 8},
    [F_RGBA16F] = {16, 16, 16, 16}, [F_RGBA32F] = {32, 32, 32, 32}, [F_R16F] = {16}, [F_RG16F] = {16, 16},
    [F_R32F] = {32}, [F_RG32F] = {32, 32}, [F_RG11B10F] = {11, 11, 10}, [F_RGB10A2] = {10, 10, 10, 2}, [F_RGBA16] = {16, 16, 16, 16}, [F_RG16] = {16, 16},
    [F_D16] = {0, 0, 0, 0, 16}, [F_D32F] = {0, 0, 0, 0, 32}, [F_D32FS8] = {0, 0, 0, 0, 32, 8}, [F_S8] = {0, 0, 0, 0, 0, 8},
    [F_R16UI] = {16}, [F_RG32UI] = {32, 32}, [F_RGBA32UI] = {32, 32, 32, 32},
};
static int attachment_format(const att_t *a) {
    if (a->kind == 1) {
        tex_t *t = a->tex;
        if (t && (t->w || t->made)) return t->fmt;
    } else if (a->kind == 2) {
        rb_t *r = a->rb;
        if (r && r->w) return r->fmt;
    }
    return -1;
}

static GLint framebuffer_component_bits(unsigned component) {
    static const uint8_t window_bits[] = {WIN_COLOR_BITS, WIN_COLOR_BITS, WIN_COLOR_BITS, WIN_COLOR_BITS, WIN_DEPTH_BITS, WIN_STENCIL_BITS};
    if (!S.fb) return window_bits[component];
    const fb_t *fb = fb_of(S.fb);
    if (!fb) return 0;
    const att_t *a = component < 4 ? &fb->col[0] : component == 4 ? &fb->depth : &fb->stencil;
    int format = attachment_format(a);
    return format >= 0 ? g_format_bits[format][component] : 0;
}
static int g_get_depth, g_get_miss, g_attrib_depth, g_client_depth;
static void h_glGetFloatv(GLenum, GLfloat *);   /*r70*/   /*r70*/
static const float *mat_of(GLenum p, int *tr) {   /*r70*/
    *tr = p >= 0x84e3 && p <= 0x84e6;
    switch (*tr ? p - 0x84e3 : p == 0xba6 ? 0 : p == 0xba7 ? 1 : p == 0xba8 ? 2 : p == 0x80b1 ? 3 : 9) {
        case 0: return F.modelview.m[F.modelview.top]; case 1: return F.projection.m[F.projection.top];
        case 2: return S.unit < FF_UNITS ? F.texture[S.unit].m[F.texture[S.unit].top] : F.modelview.m[0];
        case 3: return F.color.m[F.color.top];
    }
    return NULL;
}
static int get_count(GLenum p) {   /*r70*/
    int tr; if (mat_of(p, &tr)) return 16;
    switch (p) { case 0xc22: case 0xb80: case 0x8005: case 0xb00: case 0xb03: case 0xb07: case 0xb66: case 0xb53:
        case GL_VIEWPORT: case GL_SCISSOR_BOX: case 0xc23: return 4;
        case 0xb02: case 0x8459: case 0x8129: return 3;
        case 0xb70: case GL_MAX_VIEWPORT_DIMS: case 0xb12: case 0x846d: case 0xb22: case 0xb23: case 0x846e: case 0xb40: return 2; }
    return 1;
}
GL(glGetIntegerv, void, GLenum p, GLint *v) { if (!OUT_OK(v)) return;   /*r72*/
    { int tr; const float *m = mat_of(p, &tr); if (m) { for (int i = 0; i < 16; i++) v[i] = (GLint)m[tr ? (i % 4) * 4 + i / 4 : i]; return; } }   /* r70 */
    { int i = px_index(p); if (i >= 0) { *v = S.px[i]; return; } if (p == 0xcf0) { *v = S.unpack_swap; return; }
      if (p == GL_UNPACK_ROW_LENGTH) { *v = S.unpack_row; return; } i = hint_index(p); if (i >= 0) { *v = S.hint[i]; return; } }
    if (p == GL_BLEND || p == GL_TEXTURE_2D || p == 0xde0 || p == GL_ALPHA_TEST || p == GL_COLOR_TABLE || p == GL_FRAMEBUFFER_SRGB ||
        cap_of(p) || ff_cap_bit(p) >= 0 || cap_bit2(p) >= 0) { *v = (GLint)h_glIsEnabled(p); return; }   /*r70*/
    switch (p) {
        case GL_NUM_EXTENSIONS: *v = NEXTS; return;
        case GL_SHADER_COMPILER: *v = 1; return;   // GLSL sources are translated to Metal
        case GL_NUM_SHADER_BINARY_FORMATS: *v = 0; return;
        case GL_SHADER_BINARY_FORMATS: return;   // the list is empty
        case 0xd52: case 0xd53: case 0xd54: case 0xd55: case 0xd56: case 0xd57:
            *v = framebuffer_component_bits(p - 0xd52); return;   // RED_BITS through STENCIL_BITS
        case GL_MAJOR_VERSION: *v = g_ctx_es ? g_ctx_es->major : 4; return;
        case GL_MINOR_VERSION: *v = g_ctx_es ? g_ctx_es->minor : 5; return;
        case GL_CONTEXT_PROFILE_MASK: *v = g_ctx_profile; return;
        case GL_CONTEXT_FLAGS: *v = 0; return;
        case GL_MAX_CLIP_DISTANCES: *v = NCLIP; return;
        case 0x91b0: *v = 1; return;   // MAX_SHADER_COMPILER_THREADS_ARB
        case 0x8f9e /* PRIMITIVE_RESTART_INDEX */: *v = (GLint)S.restart_index; return;
        case GL_MAX_TEXTURE_SIZE: case GL_MAX_RENDERBUFFER_SIZE: case GL_MAX_CUBE_MAP_TEXTURE_SIZE: *v = 16384; return;
        case GL_MAX_3D_TEXTURE_SIZE: case GL_MAX_ARRAY_TEXTURE_LAYERS: *v = 2048; return;
        case GL_MAX_TEXTURE_BUFFER_SIZE: *v = (GLint)texture_buffer_limit(); return;
        case 0x9198: *v = 256; return;   /* r64: TEXTURE_BUFFER_OFFSET_ALIGNMENT, como el minTexelBufferOffsetAlignment VK */
        case GL_TEXTURE_BINDING_BUFFER: *v = (GLint)S.units[S.unit].tbuf.name; return;
        case GL_MAX_VIEWPORT_DIMS: v[0] = v[1] = 16384; return;
        case GL_MAX_ELEMENTS_VERTICES: case GL_MAX_ELEMENTS_INDICES: *v = 1048576; return;
        case GL_MAX_COLOR_ATTACHMENTS: case GL_MAX_DRAW_BUFFERS: *v = NGL_COLORS; return;
        case 0x0c01: case 0x8825: {   // GL_DRAW_BUFFER and GL_DRAW_BUFFER0
            const fb_t *f = fb_of(S.fb);
            *v = f ? (f->draw[0] ? GL_COLOR_ATTACHMENT0 + f->draw[0] - 1 : 0) : S.default_draw;
            return;
        }
        case GL_MAX_VERTEX_ATTRIBS: case 0x82da: *v = 16; return;   // and MAX_VERTEX_ATTRIB_BINDINGS (vao_t)
        case 0x82d9: *v = 2047; return;   // MAX_VERTEX_ATTRIB_RELATIVE_OFFSET, GL's minimum
        case GL_MAX_TEXTURE_IMAGE_UNITS: *v = 32; return;
        case 0x8b4c: *v = 16; return;   // MAX_VERTEX_TEXTURE_IMAGE_UNITS: the slots a translated shader's table can name (gl_shaders.py)
        case 0x8871: *v = 8; return;   // MAX_TEXTURE_COORDS: the compatibility profile's texture coordinate sets
        case 0x8a2f: *v = NUBO; return;   // MAX_UNIFORM_BUFFER_BINDINGS
        case 0x8a30: *v = 65536; return;   // MAX_UNIFORM_BLOCK_SIZE
        case 0x8a34: *v = 256; return;   // UNIFORM_BUFFER_OFFSET_ALIGNMENT, as NVIDIA's driver reports it
        case GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS: *v = NUNITS; return;
        // Desktop component limits correspond to the ES vector limits below.
        case 0x8b49: case 0x8b4a: *v = 4096; return;   // MAX_FRAGMENT / VERTEX_UNIFORM_COMPONENTS
        case 0x8b4b: *v = 124; return;   // MAX_VARYING_COMPONENTS
        case GL_MAX_VERTEX_UNIFORM_VECTORS: case GL_MAX_FRAGMENT_UNIFORM_VECTORS: *v = 1024; return;
        case GL_MAX_VARYING_VECTORS: *v = 31; return;
        case GL_MAX_SAMPLES: *v = gl_max_samples(); return;   /* r60 */
        case 0x825b: *v = 1; return;   /* r65: MAX_VIEWPORTS */
        case GL_MAX_SAMPLE_MASK_WORDS: *v = 1; return;
        case GL_SAMPLE_BUFFERS: case GL_SAMPLES: *v = 0; return;   // the window surface is not multisampled
        case GL_VIEWPORT: memcpy(v, S.vp, sizeof S.vp); return;
        case GL_SCISSOR_BOX: memcpy(v, S.sc, sizeof S.sc); return;
        case GL_CULL_FACE_MODE: *v = S.cull_face; return;
        case GL_FRONT_FACE: *v = S.front; return;
        // The blend, depth and stencil state the draws are built with; the BACK queries read the back faces' stencil state (S.st[1])
        case 0x8ca0: *v = F.porigin; return; case 0xb08: *v = 1; return;   /* r68 */
        case 0xd58: case 0xd59: case 0xd5a: case 0xd5b: *v = 0; return;
        case 0xb32: *v = F.list_base; return; case 0xb31: *v = 64; return; case 0xd30: *v = 8; return;
        case 0xd31: *v = 8; return; case 0xb54: *v = F.shade ? 0x1d01 : 0x1d00; return; case 0xbf0: *v = F.logic; return; case 0xc40: *v = F.rmode; return;   /* r69 */
        case 0xd70: *v = F.nname; return; case 0xd71: *v = 64; return; case 0xdf4: *v = F.sel_n; return; case 0xdf1: *v = F.fb_n; return; case 0xdf2: *v = F.fb_type; return;
        case 0xb25: *v = F.stip[1]; return; case 0xb26: *v = F.stip[0]; return; case 0xb55: *v = F.cm[0]; return; case 0xb56: *v = F.cm[1]; return;
        case 0xb65: *v = (GLint)F.fog[0]; return; case 0x8450: *v = (GLint)F.fog[9]; return; case 0x81f8: *v = (GLint)F.lm[6]; return;
        case 0x80c9: case 0x0be1: *v = (GLint)S.bsrc[0]; return;   // BLEND_SRC_RGB, and the compatibility profile's BLEND_SRC
        case 0x80c8: case 0x0be0: *v = (GLint)S.bdst[0]; return;   // BLEND_DST_RGB, BLEND_DST
        case 0x80cb: *v = (GLint)S.bsa[0]; return;   // BLEND_SRC_ALPHA
        case 0x80ca: *v = (GLint)S.bda[0]; return;   // BLEND_DST_ALPHA
        case 0x8009: *v = (GLint)S.eqc[0]; return;   // BLEND_EQUATION_RGB (BLEND_EQUATION)
        case 0x883d: *v = (GLint)S.eqa[0]; return;   // BLEND_EQUATION_ALPHA
        case 0x0b74: *v = (GLint)S.dfunc; return;   // DEPTH_FUNC
        case 0x0b92: case 0x8800: *v = (GLint)S.st[p != 0x0b92].func; return;    // STENCIL_FUNC, STENCIL_BACK_FUNC
        case 0x0b93: case 0x8ca4: *v = (GLint)S.st[p != 0x0b93].mask; return;    // STENCIL_VALUE_MASK, STENCIL_BACK_VALUE_MASK
        case 0x0b94: case 0x8801: *v = (GLint)S.st[p != 0x0b94].fail; return;    // STENCIL_FAIL, STENCIL_BACK_FAIL
        case 0x0b95: case 0x8802: *v = (GLint)S.st[p != 0x0b95].zfail; return;   // STENCIL_PASS_DEPTH_FAIL, STENCIL_BACK_PASS_DEPTH_FAIL
        case 0x0b96: case 0x8803: *v = (GLint)S.st[p != 0x0b96].pass; return;    // STENCIL_PASS_DEPTH_PASS, STENCIL_BACK_PASS_DEPTH_PASS
        case 0x0b97: case 0x8ca3: {   // STENCIL_REF, STENCIL_BACK_REF: clamped to the draw framebuffer's stencil bits, as GL reports it
            GLint ref = S.st[p != 0x0b97].ref, max = (1 << framebuffer_component_bits(5)) - 1;
            *v = ref < 0 ? 0 : ref > max ? max : ref; return;
        }
        case 0x0b98: case 0x8ca5: *v = (GLint)S.st[p != 0x0b98].wmask; return;   // STENCIL_WRITEMASK, STENCIL_BACK_WRITEMASK
        case GL_FRAMEBUFFER_BINDING: *v = S.fb; return;   // and DRAW_FRAMEBUFFER_BINDING
        case GL_READ_FRAMEBUFFER_BINDING: *v = S.read_fb; return;
        case GL_RENDERBUFFER_BINDING: *v = S.rb.name; return;
        case GL_CURRENT_PROGRAM: *v = S.prog; return;
        case 0x8894: *v = S.array_buf.name; return;   // ARRAY_BUFFER_BINDING
        case 0x8895: *v = cur_vao()->ebo.name; return;   // ELEMENT_ARRAY_BUFFER_BINDING
        case 0x8a28: *v = S.uniform_buf.name; return;   // UNIFORM_BUFFER_BINDING
        case GL_PIXEL_PACK_BUFFER_BINDING: *v = S.pack_buf.name; return;
        case GL_PIXEL_UNPACK_BUFFER_BINDING: *v = S.unpack_buf.name; return;
        case 0x85b5: *v = S.vao; return;   // VERTEX_ARRAY_BINDING
        case 0x8069: *v = S.units[S.unit].t2d.name; return;   // TEXTURE_BINDING_2D
        case GL_TEXTURE_BINDING_CUBE_MAP: *v = S.units[S.unit].tcube.name; return;
        case GL_TEXTURE_BINDING_3D: *v = S.units[S.unit].t3d.name; return;
        case GL_TEXTURE_BINDING_2D_ARRAY: *v = S.units[S.unit].t2da.name; return;
        case 0x84e0: *v = GL_TEXTURE0 + S.unit; return;   // ACTIVE_TEXTURE
        case GL_MAX_TEXTURE_MAX_ANISOTROPY: *v = 16; return;
        case GL_UNPACK_ALIGNMENT: *v = S.unpack_align; return;
        case GL_PACK_ALIGNMENT: *v = S.pack_align; return;
        /*r70*/
        case 0x9315: case 0x9316: *v = 16384; return; case 0x9317: *v = 2048; return;
        case 0x9318: case 0x910e: case 0x910f: *v = gl_max_samples(); return; case 0x9110: *v = 1; return;
        case 0x88fc: *v = 1; return; case 0x82e5: *v = 2048; return;   // MAX_DUAL_SOURCE_DRAW_BUFFERS, MAX_VERTEX_ATTRIB_STRIDE
        case 0x8905: *v = 7; return; case 0x8904: *v = -8; return; case 0x84fd: *v = 15; return; case 0x84f8: *v = 0; return;
        case 0x9143: *v = 1024; return; case 0x9144: *v = 0; return; case 0x826c: *v = 64; return; case 0x826d: *v = 0; return;
        case 0x82e8: *v = 256; return; case 0x87fe: *v = 0; return; case 0x87ff: return;   // label, program binary
        case 0x8a2b: case 0x8a2d: *v = 12; return; case 0x8a2e: *v = 36; return; case 0x826e: *v = 1024; return;
        case 0x9122: *v = 64; return; case 0x9125: *v = 128; return; case 0x8a31: case 0x8a33: *v = 35328; return;
        case 0x8de7: *v = 256; return; case 0x8de8: *v = 1024; return;
        case 0x8b9b: *v = GL_RGBA; return; case 0x8b9a: *v = GL_UNSIGNED_BYTE; return;
        case 0x86a2: *v = 28; return;
        case 0x86a3: { static const GLint cf[28] = {0x83f0,0x83f1,0x83f2,0x83f3,0x8c4c,0x8c4d,0x8c4e,0x8c4f,0x8dbb,0x8dbc,0x8dbd,0x8dbe,
            0x8e8c,0x8e8d,0x8e8e,0x8e8f,0x9270,0x9271,0x9272,0x9273,0x9274,0x9275,0x9276,0x9277,0x9278,0x9279,0x93b0,0x93d0};
            memcpy(v, cf, sizeof cf); return; }
        case 0xc02: { const fb_t *f = fb_of(S.read_fb);   // READ_BUFFER
            *v = f ? f->read ? GL_COLOR_ATTACHMENT0 + f->read - 1 : 0 : (GLint)S.default_read_e; return; }
        case 0x8826: case 0x8827: case 0x8828: case 0x8829: case 0x882a: case 0x882b: case 0x882c: {   // DRAW_BUFFER1..7
            const fb_t *f = fb_of(S.fb); int i = (int)(p - 0x8825);
            *v = f && f->draw[i] ? GL_COLOR_ATTACHMENT0 + f->draw[i] - 1 : 0; return; }
        case 0x8f36: *v = S.copy_buf[0].name; return; case 0x8f37: *v = S.copy_buf[1].name; return;
        case 0x8919: *v = S.units[S.unit].samp.name; return;   // SAMPLER_BINDING
        case 0x84e1: *v = GL_TEXTURE0 + F.client_unit; return;   // CLIENT_ACTIVE_TEXTURE
        case 0xba0: *v = (GLint)F.mode; return;
        case 0xba3: *v = F.modelview.top + 1; return; case 0xba4: *v = F.projection.top + 1; return;
        case 0xba5: *v = S.unit < FF_UNITS ? F.texture[S.unit].top + 1 : 1; return; case 0x80b2: *v = F.color.top + 1; return;
        case 0xd36: case 0xd38: case 0xd39: case 0x80b3: *v = FF_DEPTH; return; case 0xd35: case 0xd3b: *v = 16; return;
        case 0xbb0: *v = g_attrib_depth; return; case 0xbb1: *v = g_client_depth; return;
        case 0xb40: v[0] = 0x1b00 + S.pmode[0]; v[1] = 0x1b00 + S.pmode[1]; return;   // POLYGON_MODE
        case 0xbc1: *v = (GLint)F.afunc; return;   // ALPHA_TEST_FUNC
        case 0xc21: *v = (GLint)F.idx_mask; return; case 0xb91: *v = S.clear_s; return;   // INDEX_WRITEMASK, STENCIL_CLEAR_VALUE
        case 0x8068: case 0x8c1c: case 0x84f6: case 0x9104: case 0x9105: case 0x900a: *v = 0; return;   // TEXTURE_BINDING_1D/1D_ARRAY/RECTANGLE/2D_MS/2D_MS_ARRAY/CUBE_ARRAY
        case 0x8c8f: case 0x8e25: case 0x90d2: case 0x8f3f: case 0x90ee: case 0x9192: case 0x92c0: case 0x825a: *v = 0; return;   // TF/SSBO/indirect/query/atomic/pipeline bindings
    }
    if ((p >= 0x886c && p <= 0x886d) || p == 0x8a2c || p == 0x8a32 || p == 0x8c29 || (p >= 0x8c8a && p <= 0x8c8c) ||
        (p >= 0x8ddf && p <= 0x8de1) || (p >= 0x8e70 && p <= 0x8e71) || (p >= 0x8e7d && p <= 0x8e8a) ||
        (p >= 0x8f38 && p <= 0x8f39) || p == 0x906d || (p >= 0x90ca && p <= 0x90de) || p == 0x90eb ||
        (p >= 0x9123 && p <= 0x9124) || (p >= 0x91bb && p <= 0x91bf) || (p >= 0x8262 && p <= 0x8266) ||
        (p >= 0x92cc && p <= 0x92dc)) {   /*r70*/
        int n = p == 0x91be || p == 0x91bf ? 3 : 1; for (int i = 0; i < n; i++) v[i] = 0; return;
    }
    if (!g_get_depth) {   /*r70*/
        GLfloat f[4] = {0}; g_get_depth = 1; g_get_miss = 0; h_glGetFloatv(p, f); g_get_depth = 0;
        if (!g_get_miss) { int n = get_count(p); if (n > 4) n = 4; for (int i = 0; i < n; i++) v[i] = (GLint)f[i]; return; }
    }
    gl_error(GL_INVALID_ENUM);   /*r70*/
    static GLenum seen[32]; static int n;
    int known = 0; for (int i = 0; i < n; i++) known |= seen[i] == p;
    if (!known && n < 32) { seen[n++] = p; GLOG("[RED] glGetIntegerv(%#x) not implemented", p); }
}
GL(glGetIntegeri_v, void, GLenum target, GLuint index, GLint *v) { if (!OUT_OK(v)) return;   /*r72*/
    switch (target) {
        case 0x8a28:   // GL_UNIFORM_BUFFER_BINDING
            if (index >= NUBO) { gl_error(GL_INVALID_VALUE); return; }
            *v = (GLint)S.ubo[index].buf.name; return;
        case 0x8a29:   // GL_UNIFORM_BUFFER_START
            if (index >= NUBO) { gl_error(GL_INVALID_VALUE); return; }
            *v = (GLint)S.ubo[index].off; return;
        case 0x8a2a:   // GL_UNIFORM_BUFFER_SIZE
            if (index >= NUBO) { gl_error(GL_INVALID_VALUE); return; }
            *v = (GLint)S.ubo[index].size; return;
        case 0x8e52: if (index) { gl_error(GL_INVALID_VALUE); return; } *v = (GLint)S.sample_mask; return;   /*r70*/
        case GL_SCISSOR_BOX: if (index) { gl_error(GL_INVALID_VALUE); return; } memcpy(v, S.sc, sizeof S.sc); return;   /* r70 */
        case 0x8c8f: case 0x90d2: case 0x92c0: *v = 0; return;   /*r70*/
        /* r63: blend por attachment */
        case 0x80c9: case 0x80c8: case 0x80cb: case 0x80ca: case 0x8009: case 0x883d:
            if (index >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; }
            *v = (GLint)(target == 0x80c9 ? S.bsrc[index] : target == 0x80c8 ? S.bdst[index] : target == 0x80cb ? S.bsa[index] : target == 0x80ca ? S.bda[index] : target == 0x8009 ? S.eqc[index] : S.eqa[index]); return;
    }
    RED1("glGetIntegeri_v(%#x, %u) not implemented", target, index); gl_error(GL_INVALID_ENUM);
}
GL(glGetBooleanv, void, GLenum p, uint8_t *v) { if (!OUT_OK(v)) return;   /*r72*/
    switch (p) {
        case GL_SHADER_BINARY_FORMATS: return;
        case 0x0b72: *v = S.dmask; return;   // DEPTH_WRITEMASK
        case 0x0c23: for (int i = 0; i < 4; i++) v[i] = S.cmask[0] >> i & 1; return;   // COLOR_WRITEMASK
        case GL_FRAMEBUFFER_SRGB: *v = S.srgb; return;
        case 0xb43: *v = F.edge; return;   /* r68 */
    }
    if (p == 0x80ab) { *v = S.sample_cov_invert; return; }   /*r70*/
    if (p == GL_BLEND || p == GL_TEXTURE_2D || p == 0xde0 || p == GL_ALPHA_TEST || p == GL_COLOR_TABLE) { *v = (uint8_t)h_glIsEnabled(p); return; }   /* r70 */
    { int b = ff_cap_bit(p); if (b >= 0) { *v = F.caps >> b & 1; return; } }   /* r69 */
    { int b = cap_bit2(p); if (b >= 0) { *v = (uint8_t)(S.caps2 >> b & 1); return; } }   /* r70 */
    if (p == 0xb51 || p == 0xb52) { *v = F.lm[p - 0xb51 + 4] != 0; return; }
    uint8_t *c = cap_of(p); if (c) { *v = *c; return; }
    GLint iv[28] = {0}; h_glGetIntegerv(p, iv); *v = iv[0] != 0;   /*r70*/
}
GL(glGetBooleani_v, void, GLenum target, GLuint index, uint8_t *v) { if (!OUT_OK(v)) return;   /*r72*/   /* r63 */
    if (target == GL_SCISSOR_TEST) { if (index) { gl_error(GL_INVALID_VALUE); return; } *v = S.scissor; return; }   /* r70 */
    if (index >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; }
    if (target == GL_BLEND) { *v = S.blend[index]; return; }
    if (target == 0x0c23) { for (int i = 0; i < 4; i++) v[i] = S.cmask[index] >> i & 1; return; }   // COLOR_WRITEMASK
    RED1("glGetBooleani_v(%#x, %u) not implemented", target, index); gl_error(GL_INVALID_ENUM);
}
GL(glGetFloatv, void, GLenum p, GLfloat *v) { if (!OUT_OK(v)) return;   /*r72*/
    { int tr; const float *m = mat_of(p, &tr); if (m) { for (int i = 0; i < 16; i++) v[i] = m[tr ? (i % 4) * 4 + i / 4 : i]; return; } }   /* r70 */
    switch (p) {
        case GL_NUM_SHADER_BINARY_FORMATS: *v = 0; return;
        case GL_SHADER_BINARY_FORMATS: return;
        case 0x0b70: v[0] = S.dnear; v[1] = S.dfar; return;   // DEPTH_RANGE
        case GL_MAX_TEXTURE_LOD_BIAS: *v = 15; return;
        case GL_MAX_TEXTURE_MAX_ANISOTROPY: *v = 16; return;
        case GL_VIEWPORT: for (int i = 0; i < 4; i++) v[i] = (float)S.vp[i]; return;
        case GL_POINT_SIZE: *v = S.psize; return;
        case GL_BLEND_COLOR: memcpy(v, S.blend_c, sizeof S.blend_c); return;
        case GL_POINT_SIZE_RANGE: case GL_ALIASED_POINT_SIZE_RANGE: v[0] = 1; v[1] = 511; return;   // Metal's largest point
        case 0x8c37 /* MIN_SAMPLE_SHADING_VALUE */: *v = S.min_sample_shading; return;   /* r61 */
        case 0x80aa /* SAMPLE_COVERAGE_VALUE */: *v = S.sample_cov; return;   /* r61 */
        case 0xb00: memcpy(v, F.color, 16); return; case 0xb02: memcpy(v, F.norm, 12); return;   /* r68 CURRENT_* */
        case 0xb03: memcpy(v, S.va[8], 16); return; case 0xb07: memcpy(v, F.rast, 16); return;
        case 0x8459: memcpy(v, F.sec, 12); return; case 0x8453: *v = F.fogc; return; case 0xb01: *v = F.idx; return;
        case 0x8126: *v = F.ppar[0]; return; case 0x8127: *v = F.ppar[1]; return; case 0x8128: *v = F.ppar[2]; return;
        case 0x8129: memcpy(v, F.ppar + 3, 12); return;
        case 0xb62: *v = F.fog[1]; return; case 0xb63: *v = F.fog[2]; return; case 0xb64: *v = F.fog[3]; return; case 0xb66: memcpy(v, F.fog + 4, 16); return;   /* r69 */
        case 0xb53: memcpy(v, F.lm, 16); return; case 0xd16: *v = F.zoom[0]; return; case 0xd17: *v = F.zoom[1]; return;
        /*r70*/
        case 0xc22: memcpy(v, S.clear_c, 16); return; case 0xb73: *v = (GLfloat)S.clear_d; return;
        case 0xb80: memcpy(v, F.accum, 16); return; case 0xc20: *v = F.clear_idx; return;
        case 0xb21: *v = S.lwidth; return; case 0x8038: *v = S.pfactor; return; case 0x2a00: *v = S.punits; return; case 0x8e1b: *v = S.pclamp; return;
        case 0xbc2: *v = F.aref; return;   // ALPHA_TEST_REF
        case GL_SCISSOR_BOX: for (int i = 0; i < 4; i++) v[i] = (GLfloat)S.sc[i]; return;
        case 0xb22: case 0x846e: v[0] = v[1] = 1; return; case 0xb23: *v = 0; return;   // SMOOTH/ALIASED_LINE_WIDTH_RANGE, granularity
        case 0xb13: *v = 0; return;   // SMOOTH_POINT_SIZE_GRANULARITY
    }
    if (g_get_depth) { g_get_miss = 1; return; }   /* r70 */
    { GLint iv[28] = {0}; g_get_depth = 1; h_glGetIntegerv(p, iv); g_get_depth = 0;   /*r70*/
      int n = get_count(p); if (n > 4) n = 4; for (int i = 0; i < n; i++) v[i] = (GLfloat)iv[i]; }
}

// ---------- Buffers and vertex arrays ----------
static void buf_gen(GLsizei n, GLuint *out, int created) {
    if (!gen_count_ok(n, out, created ? "glCreateBuffers" : "glGenBuffers")) return;
    for (GLsizei i = 0; i < n; i++) {
        out[i] = name_new(NAME_TAB(g_bufs, g_nbufs, g_capbufs), sizeof(buf_t));
        if (out[i]) { g_bufs[out[i]]->refs = 1; g_bufs[out[i]]->created = (uint8_t)created; }
    }
}
GL(glGenBuffers, void, GLsizei n, GLuint *out) { buf_gen(n, out, 0); }
GL(glCreateBuffers, void, GLsizei n, GLuint *out) {
    if (n < 0) { gl_error(GL_INVALID_VALUE); return; }
    buf_gen(n, out, 1);
}
GL(glDeleteBuffers, void, GLsizei n, const GLuint *b) {
    if (!DEL_OK(n,b)) return;
    // GL unbinds a deleted buffer from the current context and current vertex array; other vertex arrays, shared contexts and buffer textures retain it until unbound (OpenGL §5.1.2–3)
    for (GLsizei i = 0; i < n; i++) {
        buf_t *x = buf_of(b[i]); if (!x) continue;
        g_bufs[b[i]] = NULL; name_release(NAME_TAB(g_bufs, g_nbufs, g_capbufs), b[i]);
        for (int j = 0; j < NUNITS; j++) {
            tex_t *t = S.units[j].tbuf.obj;
            if (t && t->buffer == x) texture_buffer_attach(t, NULL);
        }
        vao_t *v = cur_vao();
        if (S.array_buf.obj == x) buf_bind_set(&S.array_buf, 0, NULL);
        if (S.uniform_buf.obj == x) buf_bind_set(&S.uniform_buf, 0, NULL);
        if (v->ebo.obj == x) buf_bind_set(&v->ebo, 0, NULL);
        if (S.texture_buf.obj == x) buf_bind_set(&S.texture_buf, 0, NULL);
        if (S.pack_buf.obj == x) buf_bind_set(&S.pack_buf, 0, NULL);
        if (S.unpack_buf.obj == x) buf_bind_set(&S.unpack_buf, 0, NULL);
        for (int j = 0; j < 2; j++) if (S.copy_buf[j].obj == x) buf_bind_set(&S.copy_buf[j], 0, NULL);   /* r65 */
        for (int j = 0; j < NUBO; j++) if (S.ubo[j].buf.obj == x) {
            buf_bind_set(&S.ubo[j].buf, 0, NULL); S.ubo[j].off = 0; S.ubo[j].size = 0;
        }
        for (int j = 0; j < 16; j++) if (v->b[j].buf.obj == x) buf_bind_set(&v->b[j].buf, 0, NULL);
        buf_release(x);
    }
}
GL(glBindBuffer, void, GLenum target, GLuint b) {
    buf_t *obj = buf_of(b);
    if (target == GL_ARRAY_BUFFER) buf_bind_set(&S.array_buf, b, obj);
    else if (target == GL_ELEMENT_ARRAY_BUFFER) buf_bind_set(&cur_vao()->ebo, b, obj);
    else if (target == GL_UNIFORM_BUFFER) buf_bind_set(&S.uniform_buf, b, obj);
    else if (target == GL_TEXTURE_BUFFER) buf_bind_set(&S.texture_buf, b, obj);
    else if (target == GL_PIXEL_PACK_BUFFER) buf_bind_set(&S.pack_buf, b, obj);
    else if (target == GL_PIXEL_UNPACK_BUFFER) buf_bind_set(&S.unpack_buf, b, obj);
    else if (target == 0x8f36 || target == 0x8f37) buf_bind_set(&S.copy_buf[target - 0x8f36], b, obj);   /* r65: COPY_READ/WRITE */
    else { if (target != 0x8c8e && target != 0x90d2 && target != 0x92c0 && target != 0x8f3f && target != 0x90ee && target != 0x9192) gl_error(GL_INVALID_ENUM); RED1("glBindBuffer target %#x not implemented", target); return; }   /*r71: TF/SSBO/atomic/indirect/query validos no impl.*/
    if (obj) obj->created = 1;
}
// A uniform buffer binding point: the buffer and the range a named uniform block of a program bound to that point reads (bind_blocks); both calls also bind the generic target
static void ubo_bind(GLenum target, GLuint index, GLuint b, GLintptr off, GLsizeiptr size, const char *fn) {
    if (target != GL_UNIFORM_BUFFER) { if (target != 0x8c8e && target != 0x90d2 && target != 0x92c0) gl_error_at(GL_INVALID_ENUM, fn); RED1("%s target %#x not implemented", fn, target); return; }   /*r71: TF/SSBO/atomic validos no impl.*/
    if (index >= NUBO || off < 0 || size < 0 || (b && !size && strstr(fn, "Range"))) { gl_error_at(GL_INVALID_VALUE, fn); return; }   /*r71*/
    buf_t *obj = buf_of(b);
    if (obj) obj->created = 1;
    buf_bind_set(&S.uniform_buf, b, obj);
    buf_bind_set(&S.ubo[index].buf, b, obj);
    S.ubo[index].off = b ? off : 0; S.ubo[index].size = b ? size : 0;
}
GL(glBindBufferRange, void, GLenum target, GLuint index, GLuint b, GLintptr off, GLsizeiptr size) { ubo_bind(target, index, b, off, size, __func__); }
GL(glBindBufferBase, void, GLenum target, GLuint index, GLuint b) { ubo_bind(target, index, b, 0, 0, __func__); }
/* r64: multi-bind de buffers/samplers (core 4.4) ausente con glBindTextures servido; cada elemento es el singular. */
GL(glBindBuffersBase, void, GLenum target, GLuint first, GLsizei n, const GLuint *bufs) {
    if (!RANGE_OK(first, n, NUBO, GL_INVALID_VALUE)) return;   /*r72: parcial/envoltura; bufs NULL desliga*/
    for (GLsizei i = 0; i < n; i++) ubo_bind(target, first + (GLuint)i, bufs ? bufs[i] : 0, 0, 0, __func__);
}
GL(glBindBuffersRange, void, GLenum target, GLuint first, GLsizei n, const GLuint *bufs, const GLintptr *offs, const GLsizeiptr *sizes) {
    if (!RANGE_OK(first, n, NUBO, GL_INVALID_VALUE)) return;   /*r72*/
    if (bufs && n && (!offs || !sizes)) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    for (GLsizei i = 0; i < n; i++) ubo_bind(target, first + (GLuint)i, bufs ? bufs[i] : 0, bufs && offs ? offs[i] : 0, bufs && sizes ? sizes[i] : 0, __func__);
}
static buf_t *bound_buf(GLenum target) {
    if (!buf_tgt_ok(target) && !buf_tgt_unimpl(target)) gl_error(GL_INVALID_ENUM);   /*r73*/
    return target == GL_ARRAY_BUFFER ? S.array_buf.obj : target == GL_ELEMENT_ARRAY_BUFFER ? cur_vao()->ebo.obj :
           target == GL_UNIFORM_BUFFER ? S.uniform_buf.obj : target == GL_TEXTURE_BUFFER ? S.texture_buf.obj :
           target == GL_PIXEL_PACK_BUFFER ? S.pack_buf.obj : target == GL_PIXEL_UNPACK_BUFFER ? S.unpack_buf.obj :
           target == 0x8f36 || target == 0x8f37 ? S.copy_buf[target - 0x8f36].obj : NULL;   /* r65 */
}
GL(glIsBuffer, uint32_t, GLuint b) { buf_t *x = buf_of(b); return x && x->created; }
static int buf_param(buf_t *b, GLenum p, int64_t *v) { if (!v) return 0;   /*r72*/
    switch (p) {
        case 0x8764: *v = (int64_t)b->size; return 1;
        case 0x8765: *v = b->usage ? b->usage : 0x88e4; return 1;
        case 0x88bb: *v = !b->mapped ? 0 : (b->map_access & 3) == 3 ? GL_READ_WRITE : b->map_access & 1 ? GL_READ_ONLY : GL_WRITE_ONLY; return 1;
        case 0x88bc: *v = b->mapped; return 1;
        case 0x821f: *v = b->immutable != 0; return 1;
        case 0x8220: *v = b->storage_flags; return 1;
        case 0x911f: *v = b->mapped ? b->map_access : 0; return 1;
        case 0x9120: *v = b->mapped ? b->map_off : 0; return 1;
        case 0x9121: *v = b->mapped ? b->map_len : 0; return 1;
    }
    return 0;
}
GL(glGetBufferParameteriv, void, GLenum target, GLenum p, GLint *v) {
    if (!OUT_OK(v)) return;   /*r72*/
    buf_t *b = bound_buf(target);
    if (!b) { gl_error(target == GL_ARRAY_BUFFER || target == GL_ELEMENT_ARRAY_BUFFER || target == GL_UNIFORM_BUFFER || target == GL_TEXTURE_BUFFER || target == GL_PIXEL_PACK_BUFFER || target == GL_PIXEL_UNPACK_BUFFER || target == 0x8f36 || target == 0x8f37 ? GL_INVALID_OPERATION : GL_INVALID_ENUM); return; }
    int64_t x; if (buf_param(b, p, &x)) { *v = (GLint)x; return; }
    gl_error(GL_INVALID_ENUM); RED1("glGetBufferParameteriv(%#x) not implemented", p);
}
GL(glGetBufferPointerv, void, GLenum target, GLenum p, void **v) {
    if (!OUT_OK(v)) return;   /*r72*/
    buf_t *b = bound_buf(target);
    if (!b) { gl_error(GL_INVALID_OPERATION); return; }
    if (p != 0x88bd) { gl_error(GL_INVALID_ENUM); return; }   // GL_BUFFER_MAP_POINTER
    *v = b->mapped ? b->map_ptr : NULL;
}
static int buf_usage_valid(GLenum usage) {
    return (usage >= 0x88e0 && usage <= 0x88e2) || (usage >= 0x88e4 && usage <= 0x88e6) || (usage >= 0x88e8 && usage <= 0x88ea);   // STREAM/STATIC/DYNAMIC _DRAW/_READ/_COPY
}
// Orphaning: data for a buffer a pending command buffer may still read goes into a new MTLBuffer, so draws already encoded keep the old contents
static void buf_data(buf_t *b, GLsizeiptr size, const void *data, GLenum usage, const char *fn) {
    if (size < 0) { gl_error_at(GL_INVALID_VALUE, fn); return; }
    if (b->immutable) { gl_error_at(GL_INVALID_OPERATION, fn); return; }
    if (size == 0) { b->mb = nil; b->size = 0; b->use = 0; b->write_use = 0; b->usage = usage; b->mapped = 0; b->map_ptr = NULL; return; }
    @autoreleasepool {
        if (!b->mb || b->mb.length < (NSUInteger)size || b->use > atomic_load(&g_done) || b->mb.length > (NSUInteger)size * 2 + 4096) {
            id<MTLBuffer> nb = [g_dev newBufferWithLength:((NSUInteger)size + 15) & ~(NSUInteger)15 options:MTLResourceStorageModeShared];
            if (!nb) { gl_error_at(GL_OUT_OF_MEMORY, fn); return; }
            b->mb = nb;
        }
        b->size = size; b->use = 0; b->write_use = 0; b->usage = usage; b->mapped = 0; b->map_ptr = NULL; b->storage_flags = 0;
        if (data) memcpy(b->mb.contents, data, size); else memset(b->mb.contents, 0, size);
    }
}
GLB(glBufferData, void, GLenum target, GLsizeiptr size, const void *data, GLenum usage) {
    buf_t *b = bound_buf(target);
    if (!b) { gl_error(GL_INVALID_OPERATION); RED1("glBufferData with no buffer bound to %#x", target); return; }   /*r71*/
    if (!buf_usage_valid(usage)) { gl_error(GL_INVALID_ENUM); return; }   /*r71: gemelo Named si validaba*/
    buf_data(b, size, data, usage, __func__);
}
GLB(glNamedBufferData, void, GLuint name, GLsizeiptr size, const void *data, GLenum usage) {
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; }
    if (!buf_usage_valid(usage)) { gl_error(GL_INVALID_ENUM); return; }
    buf_data(b, size, data, usage, __func__);
}
// Immutable storage that stays mapped: the game writes into the MTLBuffer's own memory and fences what the GPU still reads (LÖVE's StreamBufferPersistentMapSync)
static void buf_storage(buf_t *b, GLsizeiptr size, const void *data, GLbitfield flags, const char *fn) {
    if (size <= 0 || (flags & ~0x3c3u) || (flags & 0x80 && !(flags & 0x40))) { gl_error_at(GL_INVALID_VALUE, fn); return; }   /*r71: flags invalidos/coherent sin persistent*/
    if (b->immutable) { gl_error_at(GL_INVALID_OPERATION, fn); return; }
    @autoreleasepool {
        id<MTLBuffer> nb = [g_dev newBufferWithLength:((NSUInteger)size + 15) & ~(NSUInteger)15 options:MTLResourceStorageModeShared];
        if (!nb) { gl_error_at(GL_OUT_OF_MEMORY, fn); return; }
        b->mb = nb;
    }
    b->size = size; b->use = 0; b->write_use = 0; b->mapped = 0; b->map_ptr = NULL;
    b->immutable = 1; b->dynamic_storage = (flags & GL_DYNAMIC_STORAGE_BIT) != 0; b->storage_flags = flags;   /* r70 */
    if (data) memcpy(b->mb.contents, data, size);
}
GLB(glBufferStorage, void, GLenum target, GLsizeiptr size, const void *data, GLbitfield flags) {
    buf_t *b = bound_buf(target);
    if (!b) { if (buf_tgt_ok(target)) gl_error(GL_INVALID_OPERATION); RED1("glBufferStorage(%#x, %ld) with no buffer bound", target, (long)size); return; }   /*r73*/
    buf_storage(b, size, data, flags, __func__);
}
GLB(glNamedBufferStorage, void, GLuint name, GLsizeiptr size, const void *data, GLbitfield flags) {
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; }
    buf_storage(b, size, data, flags, __func__);
}
static int sync_wait(id<MTLSharedEvent> event, uint64_t serial, uint64_t timeout_ns);
static uint64_t g_map_wait_ns = 10000000000ull;   // 10 s cap on synchronized buffer GPU waits
// Submit the recording command buffer only when it holds b's last use, then wait for that serial before modifying b's shared memory.
static int buf_wait_gpu(buf_t *b, const char *fn, GLenum target, GLintptr off, GLsizeiptr len) {
    uint64_t serial = b->use > b->write_use ? b->use : b->write_use;
    if (serial >= g_serial) {
        dm_gfx_enter();
        if (g_cb) cb_commit();
        dm_gfx_leave();
    }
    if (!sync_wait(g_ev, serial, g_map_wait_ns)) {
        RED1("%s(%#x, %ld, %ld) timed out waiting for GPU serial %llu", fn, target, (long)off, (long)len, (unsigned long long)serial);
        gl_error_at(GL_OUT_OF_MEMORY, fn);
        return 0;
    }
    b->use = 0; b->write_use = 0;
    return 1;
}
// In command order: mutable buffers in flight orphan into a copy; permitted immutable storage keeps its MTLBuffer stable and waits for its last-use serial
static void buf_subdata(buf_t *b, GLintptr off, GLsizeiptr size, const void *data, const char *fn, GLenum tag) {
    if (!b || !b->mb) { RED1("%s(%#x, %ld, %ld) with no buffer storage", fn, tag, (long)off, (long)size); gl_error_at(GL_INVALID_OPERATION, fn); return; }
    if (off < 0 || size < 0 || (size_t)off > b->size || (size_t)size > b->size - (size_t)off) { RED1("%s(%#x, %ld, %ld) outside the buffer", fn, tag, (long)off, (long)size); gl_error_at(GL_INVALID_VALUE, fn); return; }
    if (b->immutable && !b->dynamic_storage) { gl_error_at(GL_INVALID_OPERATION, fn); return; }   // OpenGL 4.6 Core §6.2: forbidden even when size == 0
    if (!size) return;
    if (!data) { gl_error_at(GL_INVALID_VALUE, fn); return; }   /*r71: memcpy desde NULL*/
    uint64_t done = atomic_load(&g_done);
    if (b->write_use > done) {
        if (!buf_wait_gpu(b, fn, tag, off, size)) return;
    } else if (b->use > done) {
        if (b->immutable) {
            if (!buf_wait_gpu(b, fn, tag, off, size)) return;
        } else {
            /* r59: el orphan no comprobaba nil (buf_data/arena sí): con OOM,
             * memcpy a nil.contents=NULL tumbaba el host en vez de GL OOM. */
            @autoreleasepool { id<MTLBuffer> nb = [g_dev newBufferWithLength:b->mb.length options:MTLResourceStorageModeShared];
                if (!nb) { gl_error_at(GL_OUT_OF_MEMORY, fn); return; }
                memcpy(nb.contents, b->mb.contents, b->size); b->mb = nb; }
            b->use = 0;
        }
    }
    memcpy((uint8_t *)b->mb.contents + off, data, size);
}
GLB(glBufferSubData, void, GLenum target, GLintptr off, GLsizeiptr size, const void *data) {
    buf_subdata(bound_buf(target), off, size, data, __func__, target);
}
GLB(glNamedBufferSubData, void, GLuint name, GLintptr off, GLsizeiptr size, const void *data) {
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; }
    buf_subdata(b, off, size, data, __func__, name);
}
// The mapping is the MTLBuffer's own memory: a persistent or unsynchronized mapping is the game's to fence; invalidating a whole mutable buffer in flight orphans it, as glBufferData does;
// an ordinary synchronized write map (or a read map after a GPU write such as a PIXEL_PACK_BUFFER readback) submits the recording command buffer when needed and waits for the buffer's last-use serial.
static void *buf_map(buf_t *b, GLintptr off, GLsizeiptr len, GLbitfield access, const char *fn, GLenum tag) {
    if (!b || !b->mb) { RED1("%s(%#x, %ld, %ld) with no buffer storage", fn, tag, (long)off, (long)len); gl_error_at(GL_INVALID_OPERATION, fn); return NULL; }
    if (off < 0 || len <= 0 || (size_t)off > b->size || (size_t)len > b->size - (size_t)off) { RED1("%s(%#x, %ld, %ld) outside the buffer", fn, tag, (long)off, (long)len); gl_error_at(GL_INVALID_VALUE, fn); return NULL; }
    if (b->mapped) { gl_error_at(GL_INVALID_OPERATION, fn); return NULL; }   /*r70*/
    if (!(access & 3) || (access & 0x10 && !(access & 2)) || (access & ~0xffu)) { gl_error_at(GL_INVALID_VALUE, fn); return NULL; }   /*r71: bits de acceso invalidos*/
    if (access & 0x40 && !(b->storage_flags & 0x40)) { gl_error_at(GL_INVALID_OPERATION, fn); return NULL; }   /*r71: PERSISTENT sin storage persistente*/
    if (access & 0x80 && !(access & 0x40)) { gl_error_at(GL_INVALID_VALUE, fn); return NULL; }   /*r71: COHERENT sin PERSISTENT*/
    uint64_t done = atomic_load(&g_done);
    if ((b->use > done && (access & GL_MAP_WRITE_BIT)) || (b->write_use > done && (access & GL_MAP_READ_BIT))) {
        if (!b->immutable && (access & GL_MAP_INVALIDATE_BUFFER_BIT) && !(access & GL_MAP_READ_BIT)) {
            /* r59: gemelo del orphan de buf_subdata; sin buffer nuevo el
             * map devolvía NULL+off para que el guest escribiera ahí. */
            @autoreleasepool { id<MTLBuffer> nb = [g_dev newBufferWithLength:b->mb.length options:MTLResourceStorageModeShared];
                if (!nb) { gl_error_at(GL_OUT_OF_MEMORY, fn); return NULL; }
                b->mb = nb; }
            b->use = 0; b->write_use = 0;
        } else if (!(access & (GL_MAP_PERSISTENT_BIT | GL_MAP_UNSYNCHRONIZED_BIT))) {
            if (!buf_wait_gpu(b, fn, tag, off, len)) return NULL;
        }
    }
    b->mapped = 1; b->map_off = off; b->map_len = len; b->map_access = access;   /* r70 */
    b->map_ptr = (uint8_t *)b->mb.contents + off;
    return b->map_ptr;
}
static GLbitfield map_access_bits(GLenum access, const char *fn) {
    if (access == GL_READ_ONLY) return GL_MAP_READ_BIT;
    if (access == GL_WRITE_ONLY) return GL_MAP_WRITE_BIT;
    if (access == GL_READ_WRITE) return GL_MAP_READ_BIT | GL_MAP_WRITE_BIT;
    gl_error_at(GL_INVALID_ENUM, fn); return 0;
}
GLB(glMapBuffer, void *, GLenum target, GLenum access) {
    GLbitfield bits = map_access_bits(access, __func__); if (!bits) return NULL;
    buf_t *b = bound_buf(target);
    return buf_map(b, 0, b ? (GLsizeiptr)b->size : 0, bits, __func__, target);
}
GLB(glMapNamedBuffer, void *, GLuint name, GLenum access) {
    GLbitfield bits = map_access_bits(access, __func__); if (!bits) return NULL;
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return NULL; }
    return buf_map(b, 0, (GLsizeiptr)b->size, bits, __func__, name);
}
GLB(glMapBufferRange, void *, GLenum target, GLintptr off, GLsizeiptr len, GLbitfield access) {
    return buf_map(bound_buf(target), off, len, access, __func__, target);
}
GLB(glMapNamedBufferRange, void *, GLuint name, GLintptr off, GLsizeiptr len, GLbitfield access) {
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return NULL; }
    return buf_map(b, off, len, access, __func__, name);
}
static uint32_t buf_unmap(buf_t *b) {   /*r70*/
    if (!b || !b->mapped) { gl_error(GL_INVALID_OPERATION); return 0; }
    b->mapped = 0; b->map_ptr = NULL; b->map_off = b->map_len = 0; b->map_access = 0; return 1;
}
GL(glUnmapBuffer, uint32_t, GLenum target) { return buf_unmap(bound_buf(target)); }
GL(glUnmapNamedBuffer, uint32_t, GLuint name) {
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return 0; }
    return buf_unmap(b);
}
GLB(glGetBufferSubData, void, GLenum target, GLintptr off, GLsizeiptr size, void *data) {
    buf_t *b = bound_buf(target);
    if (!b || !b->mb) { gl_error(GL_INVALID_OPERATION); return; }
    if (off < 0 || size < 0 || (size_t)off > b->size || (size_t)size > b->size - (size_t)off) {
        gl_error(GL_INVALID_VALUE); return;
    }
    if (size && b->write_use > atomic_load(&g_done) && !buf_wait_gpu(b, __func__, target, off, size)) return;
    if (size && !data) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (size) memcpy(data, (const uint8_t *)b->mb.contents + off, size);
}
static void buf_flush_range(buf_t *b, GLintptr off, GLsizeiptr len) {   /*r70*/
    if (!b || !b->mapped) { gl_error(GL_INVALID_OPERATION); return; }
    if (off < 0 || len < 0 || off > b->map_len || len > b->map_len - off) gl_error(GL_INVALID_VALUE);
}
GL(glFlushMappedBufferRange, void, GLenum target, GLintptr off, GLsizeiptr len) { buf_flush_range(bound_buf(target), off, len); }
GL(glFlushMappedNamedBufferRange, void, GLuint name, GLintptr off, GLsizeiptr len) {
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; }
    buf_flush_range(b, off, len);
}
/* r65: copia buffer->buffer (core 3.1, DSA 4.5) ausente y ni los
 * targets COPY_READ/WRITE se podían ligar; VK vkCmdCopyBuffer y NVN
 * ya servían. Espera a la GPU como GetBufferSubData y memmove: el
 * solape dentro del mismo buffer es legal en GL. */
static void buf_copy(buf_t *src, buf_t *dst, GLintptr soff, GLintptr doff, GLsizeiptr size, const char *fn) {
    if (!src || !dst || !src->mb || !dst->mb) { gl_error_at(GL_INVALID_OPERATION, fn); return; }
    if (soff < 0 || doff < 0 || size < 0 || (size_t)soff > src->size || (size_t)size > src->size - (size_t)soff ||
        (size_t)doff > dst->size || (size_t)size > dst->size - (size_t)doff) { gl_error_at(GL_INVALID_VALUE, fn); return; }
    if (dst->immutable && !dst->dynamic_storage) { gl_error_at(GL_INVALID_OPERATION, fn); return; }
    if (!size) return;
    uint64_t done = atomic_load(&g_done);
    if ((src->write_use > done || dst->use > done || dst->write_use > done) && !buf_wait_gpu(dst, fn, 0, doff, size)) return;
    if (src != dst && src->write_use > done && !buf_wait_gpu(src, fn, 0, soff, size)) return;
    memmove((uint8_t *)dst->mb.contents + doff, (const uint8_t *)src->mb.contents + soff, (size_t)size);
}
GLB(glCopyBufferSubData, void, GLenum rt, GLenum wt, GLintptr soff, GLintptr doff, GLsizeiptr size) {
    buf_copy(bound_buf(rt), bound_buf(wt), soff, doff, size, __func__);
}
GLB(glNamedCopyBufferSubData, void, GLuint rn, GLuint wn, GLintptr soff, GLintptr doff, GLsizeiptr size) {
    buf_t *src = buf_of(rn), *dst = buf_of(wn);
    if (!src || !src->created || !dst || !dst->created) { gl_error(GL_INVALID_OPERATION); return; }
    buf_copy(src, dst, soff, doff, size, __func__);
}
GL(glGetBufferParameteri64v, void, GLenum target, GLenum p, int64_t *v) {
    if (!OUT_OK(v)) return;   /*r73*/
    buf_t *b = bound_buf(target);
    if (!b) { gl_error(GL_INVALID_OPERATION); return; }
    if (!buf_param(b, p, v)) { gl_error(GL_INVALID_ENUM); RED1("glGetBufferParameteri64v(%#x) not implemented", p); }   /* r70 */
}
GL(glGetNamedBufferParameteri64v, void, GLuint name, GLenum p, int64_t *v) {
    if (!OUT_OK(v)) return;   /*r73*/
    buf_t *b = buf_of(name);
    if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; }
    if (!buf_param(b, p, v)) { gl_error(GL_INVALID_ENUM); RED1("glGetNamedBufferParameteri64v(%#x) not implemented", p); }
}
GL(glGetNamedBufferParameteriv, void, GLuint name, GLenum p, GLint *v) {
    if (!OUT_OK(v)) return;   /*r72*/
    int64_t v64 = 0; h_glGetNamedBufferParameteri64v(name, p, &v64); *v = (GLint)v64;
}

// ---------- Sync objects ----------
// A fence is the serial of the command buffer being recorded when it was made, signalled when that command buffer completes (g_ev). LÖVE fences each third of its stream
// buffers at the end of a frame and waits for the fence three frames later, before it writes that third again
// A sync is a name, as in GL: a value this layer handed out and has not deleted, which the set of live syncs answers without reading through the value (glIsSync; DOOM 3 asks before it
// waits on or deletes one). A value that never was a sync, or one deleted already, is GL_INVALID_VALUE and is neither written nor freed (OpenGL 4.6, section 4.1). Read through, a
// GLsync left unwritten by the old NVN export path was freed as if it were a block of ours (GitHub issue #2835).
typedef struct { uint64_t serial; int from_nvn; } sync_t;
static CFMutableSetRef g_syncs;   // the live syncs, by address (no retain callbacks)
static void sync_free(const void *s, void *ctx) { (void)ctx; free((void *)s); }
static int sync_live(const void *s) { return s && g_syncs && CFSetContainsValue(g_syncs, s); }
static void *sync_new(uint64_t serial, int from_nvn) {
    /* r43: glFenceSync repetido acumulaba syncs sin tope (CFSet + bloque por fence) hasta jetsam */
    if (g_syncs && CFSetGetCount(g_syncs) >= 65536) { RED1("65536 live GL syncs: no more fences"); return NULL; }
    sync_t *s = zalloc(sizeof *s);
    s->serial = serial; s->from_nvn = from_nvn;
    if (!g_syncs) g_syncs = CFSetCreateMutable(NULL, 0, NULL);
    CFSetAddValue(g_syncs, s);
    return s;
}
void *dm_gl_event(void) { return (__bridge void *)g_ev; }
void *dm_gl_sync_publish(uint64_t serial, int from_nvn) {
    gl_enter();
    void *s = g_ev ? sync_new(serial, from_nvn) : NULL;
    gl_leave();
    return s;
}
int dm_gl_sync_serial(const void *sync, uint64_t *serial, int *from_nvn) {
    gl_enter();
    int valid = sync_live(sync);
    if (valid) {
        const sync_t *s = sync;
        *serial = s->serial; *from_nvn = s->from_nvn;
        if (!*from_nvn && *serial == g_serial) {
            dm_gfx_enter(); cb_commit(); dm_gfx_leave();
        }
    }
    gl_leave();
    return valid;
}
static int sync_wait(id<MTLSharedEvent> event, uint64_t serial, uint64_t timeout_ns) {
    if (event.signaledValue >= serial) return 1;
    if (!timeout_ns || !event) return 0;
    uint64_t ms = timeout_ns / 1000000;
    return [event waitUntilSignaledValue:serial timeoutMS:ms ? ms : 1];
}
int dm_gl_wait_serial(uint64_t serial, uint64_t timeout_ns) { return sync_wait(g_ev, serial, timeout_ns); }
GLB(glFenceSync, void *, GLenum cond, GLbitfield flags) {
    if (cond != 0x9117) { gl_error(GL_INVALID_ENUM); return NULL; }   /*r71: SYNC_GPU_COMMANDS_COMPLETE*/
    if (flags) { gl_error(GL_INVALID_VALUE); return NULL; }   /*r71*/
    if (g_pend_clear.bits) clears_flush();
    if (g_q) cb_get();
    void *s = sync_new(g_serial, 0);
    if (!s) gl_error(GL_OUT_OF_MEMORY);
    return s;
}
GL(glDeleteSync, void, void *s) {   // frees the set's own entry, a block glFenceSync made, never what the caller passed
    const void *own = NULL; if (!s) return;
    if (!g_syncs || !CFSetGetValueIfPresent(g_syncs, s, &own)) { gl_error(GL_INVALID_VALUE); return; }
    CFSetRemoveValue(g_syncs, own); free((void *)own);
}
GL(glIsSync, uint32_t, void *s) { return sync_live(s); }
GL(glGetSynciv, void, void *sy, GLenum pname, GLsizei count, GLsizei *length, GLint *values) {
    if (!sync_live(sy) || count < 0) { gl_error(GL_INVALID_VALUE); return; }
    const sync_t *s = sy;
    GLint value;
    switch (pname) {
        case GL_OBJECT_TYPE: value = GL_SYNC_FENCE; break;
        case GL_SYNC_CONDITION: value = GL_SYNC_GPU_COMMANDS_COMPLETE; break;
        case GL_SYNC_FLAGS: value = 0; break;
        case GL_SYNC_STATUS: {
            id<MTLSharedEvent> event = s->from_nvn ? (__bridge id<MTLSharedEvent>)mtl_nvn_event() : g_ev;
            value = event.signaledValue >= s->serial ? GL_SIGNALED : GL_UNSIGNALED;
            break;
        }
        default: gl_error(GL_INVALID_ENUM); return;
    }
    if (count && !values) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (count) *values = value;
    if (length) *length = count ? 1 : 0;
}
GLB(glWaitSync, void, void *sy, GLbitfield flags, uint64_t timeout) {
    if (!sync_live(sy) || flags || timeout != UINT64_MAX) { gl_error(GL_INVALID_VALUE); return; }
    const sync_t *s = sy;
    // Native GL fences already order work on this queue. Imported NVN fences
    // use the NVN queue's timeline and must precede the next GL encoder.
    if (!s->from_nvn) return;
    id<MTLSharedEvent> event = (__bridge id<MTLSharedEvent>)mtl_nvn_event();
    if (event.signaledValue >= s->serial) return;
    if (g_pend_clear.bits) clears_flush();
    pass_end();
    [cb_get() encodeWaitForEvent:event value:s->serial];
}
// glMemoryBarrier orders shader writes (images, storage buffers, transform feedback) and the GPU's writes to persistently mapped buffers against what reads
// them next. Nothing here writes from a shader, the buffers are shared memory, and the command buffers run in order: there is nothing to wait for
GL(glMemoryBarrier, void, GLbitfield barriers) { if (barriers & ~0xffefu && barriers != 0xffffffffu) gl_error(GL_INVALID_VALUE); }   /*r72: bits invalidos en silencio*/
GLB(glClientWaitSync, GLenum, void *sy, GLbitfield flags, uint64_t timeout_ns) {
    if (flags & ~1u) { gl_error(GL_INVALID_VALUE); return 0x911d; }   /*r71: solo SYNC_FLUSH_COMMANDS_BIT*/
    sync_t *s = sy;
    if (!sync_live(s)) { gl_error(GL_INVALID_VALUE); return 0x911d; }   // WAIT_FAILED: no sync object
    id<MTLSharedEvent> event = s->from_nvn ? (__bridge id<MTLSharedEvent>)mtl_nvn_event() : g_ev;
    uint64_t serial = s->serial;
    if (event.signaledValue >= serial) return GL_ALREADY_SIGNALED;
    if (!s->from_nvn && serial >= g_serial) {   // its command buffer is still being recorded: commit it now (as GL_SYNC_FLUSH_COMMANDS_BIT asks; without it the wait could never end)
        if (!timeout_ns && !(flags & GL_SYNC_FLUSH_COMMANDS_BIT)) return GL_TIMEOUT_EXPIRED;
        dm_gfx_enter(); cb_commit(); dm_gfx_leave();
    }
    if (!timeout_ns) return GL_TIMEOUT_EXPIRED;
    gl_wait_begin();
    int ready = sync_wait(event, serial, timeout_ns);
    gl_wait_end();
    return ready ? GL_CONDITION_SATISFIED : GL_TIMEOUT_EXPIRED;
}
GL(glGenVertexArrays, void, GLsizei n, GLuint *out) { if (!GEN_OK(n,out)) return; for (GLsizei i = 0; i < n; i++) out[i] = name_new(NAME_TAB(g_vaos, g_nvaos, g_capvaos), sizeof(vao_t)); }
GL(glCreateVertexArrays, void, GLsizei n, GLuint *out) {   /* r64: DSA core 4.5 ausente con CreateTextures/Framebuffers servidos */
    if (!GEN_OK(n,out)) return;
    for (GLsizei i = 0; i < n; i++) { out[i] = name_new(NAME_TAB(g_vaos, g_nvaos, g_capvaos), sizeof(vao_t)); if (out[i]) g_vaos[out[i]]->bound = 1; }
}
GL(glDeleteVertexArrays, void, GLsizei n, const GLuint *v) {
    if (!DEL_OK(n,v)) return;
    for (GLsizei i = 0; i < n; i++) if (v[i] && v[i] < g_nvaos && g_vaos[v[i]]) {
        vao_release_buffers(g_vaos[v[i]]);
        free(g_vaos[v[i]]); g_vaos[v[i]] = NULL; name_release(NAME_TAB(g_vaos, g_nvaos, g_capvaos), v[i]);
        if (S.vao == v[i]) S.vao = 0;
    }
}
GL(glBindVertexArray, void, GLuint v) {   /*r70*/
    if (v && (v >= g_nvaos || !g_vaos[v])) { gl_error(GL_INVALID_OPERATION); return; }
    S.vao = v;
    if (v) g_vaos[v]->bound = 1;
}
GL(glIsVertexArray, uint32_t, GLuint v) { return v && v < g_nvaos && g_vaos[v] && g_vaos[v]->bound; }
GL(glEnableVertexAttribArray, void, GLuint i) { if (i < 16) cur_vao()->a[i].on = 1; else gl_error(GL_INVALID_VALUE); }   /* r70 */
GL(glDisableVertexAttribArray, void, GLuint i) { if (i < 16) cur_vao()->a[i].on = 0; else gl_error(GL_INVALID_VALUE); }
GL(glEnableVertexArrayAttrib, void, GLuint vao, GLuint i) { vao_t *v = vao && vao < g_nvaos && g_vaos[vao] && g_vaos[vao]->bound ? g_vaos[vao] : NULL; if (!v) { gl_error(GL_INVALID_OPERATION); return; } if (i >= 16) { gl_error(GL_INVALID_VALUE); return; } v->a[i].on = 1;   /*r73*/ }   /* r66: antes un nombre inválido mutaba el VAO por defecto */
static void va_format(vattr_t *a, GLint size, GLenum type, uint32_t norm, GLuint rel) { a->size = size == 0x80e1 ? 4 : (uint8_t)size; a->type = type; a->norm = (norm & 0xff) != 0; a->rel = rel; a->integer = 0; }
static int va_fmt_ok(GLint size, GLenum type) { return (size >= 1 && size <= 4 && ((type >= GL_BYTE && type <= GL_FLOAT) || type == GL_HALF_FLOAT || type == 0x140c || type == 0x8d9f || type == 0x8368 || type == 0x8c3b)) || (size == 0x80e1 && type == GL_UNSIGNED_BYTE); }   /*r71*/
static int va_pointer(GLuint i, GLint size, GLenum type, uint32_t norm, GLsizei stride, const void *ptr) {
    if (i >= 16 || stride < 0) { gl_error(GL_INVALID_VALUE); return 0; }   // GL_MAX_VERTEX_ATTRIBS
    if (!va_fmt_ok(size, type)) { gl_error(GL_INVALID_VALUE); return 0; }   /*r71: size/tipo invalidos corrompian el VAO*/
    vao_t *v = cur_vao(); vattr_t *a = &v->a[i]; vbind_t *b = &v->b[i];
    va_format(a, size, type, norm, 0); a->bind = 0;
    // Stride 0 is tightly packed: GL makes it the format's size here, on the binding (its effective stride), so another attribute on it keeps it
    buf_bind_set(&b->buf, S.array_buf.name, S.array_buf.obj); b->client = !S.array_buf.name; b->off = (uintptr_t)ptr; b->stride = stride ? stride : a->size * vtype_bytes(type);
    return 1;
}
GL(glVertexAttribPointer, void, GLuint i, GLint size, GLenum type, uint32_t norm, GLsizei stride, const void *ptr) {
    va_pointer(i, size, type, norm, stride, ptr);
}
GL(glVertexAttribIPointer, void, GLuint i, GLint size, GLenum type, GLsizei stride, const void *ptr) {
    if (size < 1 || size > 4) { gl_error(GL_INVALID_VALUE); return; }
    if (type < GL_BYTE || type > GL_UNSIGNED_INT) { gl_error(GL_INVALID_ENUM); return; }
    // An integer shader input uses the existing unnormalized Metal integer formats.
    if (va_pointer(i, size, type, 0, stride, ptr)) cur_vao()->a[i].integer = 1;   /*r71: i>=16 escribia fuera del VAO*/
}
GL(glVertexAttribDivisor, void, GLuint i, GLuint d) {
    if (i >= 16) { gl_error(GL_INVALID_VALUE); return; }
    vao_t *v = cur_vao(); v->a[i].bind = 0; v->b[i].div = d;
}
GL(glVertexAttribFormat, void, GLuint i, GLint size, GLenum type, uint32_t norm, GLuint rel) {
    if (i >= 16 || rel > 2047 || !va_fmt_ok(size, type)) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    va_format(&cur_vao()->a[i], size, type, norm, rel);
}
GL(glVertexAttribBinding, void, GLuint i, GLuint bi) {
    if (i >= 16 || bi >= 16) { gl_error(GL_INVALID_VALUE); return; }   // MAX_VERTEX_ATTRIB_BINDINGS
    cur_vao()->a[i].bind = (uint8_t)(bi + 1);
}
GL(glBindVertexBuffer, void, GLuint bi, GLuint buf, GLintptr off, GLsizei stride) {
    if (bi >= 16 || off < 0 || stride < 0 || stride > 2048) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    buf_t *obj = buf_of(buf);
    if (obj) obj->created = 1;
    vbind_t *b = &cur_vao()->b[bi]; buf_bind_set(&b->buf, buf, obj); b->client = 0; b->off = (uint64_t)off; b->stride = stride;   // stride 0 is literal (vbind_t)
}
GL(glVertexBindingDivisor, void, GLuint bi, GLuint d) {
    if (bi >= 16) { gl_error(GL_INVALID_VALUE); return; }
    cur_vao()->b[bi].div = d;
}
/* r64: glVertexAttribIFormat (core 4.3) y glBindVertexBuffers (core 4.4) no existían, con glVertexAttribFormat/Binding y
 * glBindVertexBuffer servidos: el guest 4.3 que los usa recibía nulo. IFormat es el gemelo entero de Format (norm=0, como
 * glVertexAttribIPointer); LFormat (double, core 4.1) se dice en RED como el resto de atributos double, pero existe. */
GL(glVertexAttribIFormat, void, GLuint i, GLint size, GLenum type, GLuint rel) {
    if (i >= 16 || size < 1 || size > 4 || rel > 2047) { gl_error(GL_INVALID_VALUE); return; }
    if (type < GL_BYTE || type > GL_UNSIGNED_INT) { gl_error(GL_INVALID_ENUM); return; }
    va_format(&cur_vao()->a[i], size, type, 0, rel); cur_vao()->a[i].integer = 1;   /* r66 */
}
GL(glVertexAttribLFormat, void, GLuint i, GLint size, GLenum type, GLuint rel) {
    if (i >= 16 || size < 1 || size > 4 || rel > 2047) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    if (type != GL_DOUBLE) { gl_error(GL_INVALID_ENUM); return; }   /*r73*/
    RED1("glVertexAttribLFormat: Metal reads no double vertex attribute");
}
GL(glBindVertexBuffers, void, GLuint first, GLsizei n, const GLuint *bufs, const GLintptr *offs, const GLsizei *strides) {
    if (n < 0 || (bufs && n && (!offs || !strides))) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    if (!RANGE_OK(first, n, 16, GL_INVALID_OPERATION)) return;   /*r72: bufs NULL desliga, offs/strides se ignoran*/
    for (GLsizei i = 0; i < n; i++) h_glBindVertexBuffer(first + (GLuint)i, bufs ? bufs[i] : 0, bufs && offs ? offs[i] : 0, bufs && strides ? strides[i] : 0);
}
GL(glDisableVertexArrayAttrib, void, GLuint vao, GLuint i) { vao_t *v = vao && vao < g_nvaos && g_vaos[vao] && g_vaos[vao]->bound ? g_vaos[vao] : NULL; if (!v) { gl_error(GL_INVALID_OPERATION); return; } if (i >= 16) { gl_error(GL_INVALID_VALUE); return; } v->a[i].on = 0;   /*r73*/ }   /* r66 */
GL(glVertexAttrib4f, void, GLuint i, GLfloat x, GLfloat y, GLfloat z, GLfloat w) { if (i >= 16) { gl_error(GL_INVALID_VALUE); return; } S.va[i][0] = x; S.va[i][1] = y; S.va[i][2] = z; S.va[i][3] = w; }   /*r71*/
GL(glVertexAttrib4fv, void, GLuint i, const GLfloat *v) { if (i >= 16 || !v) { gl_error(GL_INVALID_VALUE); return; } memcpy(S.va[i], v, sizeof S.va[i]); }   /*r71*/

// ---------- Fixed function: arrays, the current colour, matrices, the texture environment ----------
// An array of the fixed pipeline: the vertex array's attribute at its aliased number (Fixed function), set as glVertexAttribPointer sets one; norm: integer colours and normals
// are normalized, vertices and texture coordinates are not
static void ff_pointer(int i, GLint size, GLenum type, GLsizei stride, const void *ptr, int norm, const char *fn) {
    if (stride < 0 || size < 1 || (size > 4 && size != 0x80e1)) { gl_error_at(GL_INVALID_VALUE, fn); return; }
    if (size == 0x80e1) RED1("%s with GL_BGRA components: read as RGBA", fn);
    if (type == GL_DOUBLE) RED1("%s of doubles: Metal reads no double vertex attribute", fn);
    vao_t *v = cur_vao(); vattr_t *a = &v->a[i]; vbind_t *b = &v->b[i];
    va_format(a, size, type, (uint32_t)norm, 0); a->bind = 0;
    buf_bind_set(&b->buf, S.array_buf.name, S.array_buf.obj); b->client = !S.array_buf.name; b->off = (uintptr_t)ptr; b->stride = stride ? stride : a->size * vtype_bytes(type);
}
GL(glVertexPointer, void, GLint size, GLenum type, GLsizei stride, const void *ptr) { ff_pointer(0, size, type, stride, ptr, 0, __func__); }
GL(glColorPointer, void, GLint size, GLenum type, GLsizei stride, const void *ptr) { ff_pointer(3, size, type, stride, ptr, type != GL_FLOAT && type != GL_HALF_FLOAT && type != GL_DOUBLE, __func__); }
GL(glNormalPointer, void, GLenum type, GLsizei stride, const void *ptr) { ff_pointer(2, 3, type, stride, ptr, type != GL_FLOAT && type != GL_HALF_FLOAT && type != GL_DOUBLE, __func__); }
GL(glTexCoordPointer, void, GLint size, GLenum type, GLsizei stride, const void *ptr) {
    if (F.client_unit >= FF_UNITS) { RED1("glTexCoordPointer for texture unit %d", F.client_unit); return; }
    ff_pointer(8 + F.client_unit, size, type, stride, ptr, 0, __func__);
}
GL(glClientActiveTexture, void, GLenum u) { if (u >= GL_TEXTURE0 && u < GL_TEXTURE0 + FF_UNITS) F.client_unit = (int)(u - GL_TEXTURE0); else gl_error(GL_INVALID_ENUM); }
static void client_state(GLenum a, int on_) {
    if (a == GL_INDEX_ARRAY || a == 0x8079 || a == 0x8457 || a == 0x845e) {   /* r68 */
        uint8_t *on = a == GL_INDEX_ARRAY ? &F.idx_on : a == 0x8079 ? &F.edge_on : a == 0x8457 ? &F.fog_on : &F.sec_on; *on = (uint8_t)on_; return; }
    int i = a == GL_VERTEX_ARRAY ? 0 : a == GL_NORMAL_ARRAY ? 2 : a == GL_COLOR_ARRAY ? 3 : a == GL_TEXTURE_COORD_ARRAY ? 8 + F.client_unit : -1;
    if (i < 0 || i >= 16) { RED1("gl%sClientState(%#x) not implemented", on_ ? "Enable" : "Disable", a); return; }
    cur_vao()->a[i].on = (uint8_t)on_;
}
GL(glEnableClientState, void, GLenum a) { client_state(a, 1); }
GL(glDisableClientState, void, GLenum a) { client_state(a, 0); }
GL(glColor4f, void, GLfloat r, GLfloat g, GLfloat b, GLfloat a) { F.color[0] = r; F.color[1] = g; F.color[2] = b; F.color[3] = a; }
GL(glColor3f, void, GLfloat r, GLfloat g, GLfloat b) { F.color[0] = r; F.color[1] = g; F.color[2] = b; F.color[3] = 1; }
GL(glColor4fv, void, const GLfloat *v) { memcpy(F.color, v, sizeof F.color); }
GL(glColor4ub, void, uint32_t r, uint32_t g, uint32_t b, uint32_t a) { F.color[0] = (r & 0xff) / 255.f; F.color[1] = (g & 0xff) / 255.f; F.color[2] = (b & 0xff) / 255.f; F.color[3] = (a & 0xff) / 255.f; }
GL(glMatrixMode, void, GLenum m) { if ((m >= GL_MODELVIEW && m <= GL_TEXTURE) || m == 0x1800) F.mode = m; else gl_error(GL_INVALID_ENUM); }   /*r70*/
GL(glLoadIdentity, void, void) { ff_stack *s = ff_matrix(); if (s) m_ident(s->m[s->top]); }
GL(glLoadMatrixf, void, const GLfloat *m) { ff_stack *s = ff_matrix(); if (s) memcpy(s->m[s->top], m, sizeof s->m[0]); }
GL(glMultMatrixf, void, const GLfloat *m) { m_apply(m); }
GL(glPushMatrix, void, void) {
    ff_stack *s = ff_matrix();
    if (!s) return;
    if (s->top + 1 >= FF_DEPTH) { gl_error(0x503); return; }   // STACK_OVERFLOW
    memcpy(s->m[s->top + 1], s->m[s->top], sizeof s->m[0]); s->top++;
}
GL(glPopMatrix, void, void) { ff_stack *s = ff_matrix(); if (s) { if (s->top) s->top--; else gl_error(0x504); } }   // STACK_UNDERFLOW
static void m_rotate(float deg, float x, float y, float z) {   // glRotate: deg degrees about (x, y, z), counter-clockwise looking down the axis
    float l = sqrtf(x * x + y * y + z * z); if (l == 0) return;
    x /= l; y /= l; z /= l;
    float c = cosf(deg * (float)M_PI / 180), s = sinf(deg * (float)M_PI / 180), k = 1 - c;
    float r[16] = {x * x * k + c, y * x * k + z * s, x * z * k - y * s, 0,   x * y * k - z * s, y * y * k + c, y * z * k + x * s, 0,
                   x * z * k + y * s, y * z * k - x * s, z * z * k + c, 0,   0, 0, 0, 1};
    m_apply(r);
}
GL(glRotatef, void, GLfloat a, GLfloat x, GLfloat y, GLfloat z) { m_rotate(a, x, y, z); }
GL(glTranslatef, void, GLfloat x, GLfloat y, GLfloat z) { float t[16]; m_ident(t); t[12] = x; t[13] = y; t[14] = z; m_apply(t); }
GL(glScalef, void, GLfloat x, GLfloat y, GLfloat z) { float t[16]; m_ident(t); t[0] = x; t[5] = y; t[10] = z; m_apply(t); }
static void m_ortho(double l, double r, double b, double t, double n, double f) {
    if (l == r || b == t || n == f) { gl_error(GL_INVALID_VALUE); return; }
    float o[16]; m_ident(o);
    o[0] = (float)(2 / (r - l)); o[5] = (float)(2 / (t - b)); o[10] = (float)(-2 / (f - n));
    o[12] = (float)(-(r + l) / (r - l)); o[13] = (float)(-(t + b) / (t - b)); o[14] = (float)(-(f + n) / (f - n));
    m_apply(o);
}
GL(glOrtho, void, GLdouble l, GLdouble r, GLdouble b, GLdouble t, GLdouble n, GLdouble f) { m_ortho(l, r, b, t, n, f); }
GL(glOrthof, void, GLfloat l, GLfloat r, GLfloat b, GLfloat t, GLfloat n, GLfloat f) { m_ortho(l, r, b, t, n, f); }
GL(glFrustum, void, GLdouble l, GLdouble r, GLdouble b, GLdouble t, GLdouble n, GLdouble f) {
    if (n <= 0 || f <= 0 || l == r || b == t || n == f) { gl_error(GL_INVALID_VALUE); return; }
    float o[16]; memset(o, 0, sizeof o);
    o[0] = (float)(2 * n / (r - l)); o[5] = (float)(2 * n / (t - b)); o[8] = (float)((r + l) / (r - l)); o[9] = (float)((t + b) / (t - b));
    o[10] = (float)(-(f + n) / (f - n)); o[11] = -1; o[14] = (float)(-2 * f * n / (f - n));
    m_apply(o);
}
// glTexEnv: the active texture unit's GL_TEXTURE_ENV_MODE and GL_TEXTURE_ENV_COLOR (GL_COMBINE and point sprites are not implemented)
static int envx_off(GLenum p) {   /* r69: GL_COMBINE params */
    if (p == 0x8571) return 0; if (p == 0x8572) return 1;
    if (p >= 0x8580 && p <= 0x8582) return 2 + (int)(p - 0x8580);
    if (p >= 0x8588 && p <= 0x858a) return 5 + (int)(p - 0x8588);
    if (p >= 0x8590 && p <= 0x8592) return 8 + (int)(p - 0x8590);
    if (p >= 0x8598 && p <= 0x859a) return 11 + (int)(p - 0x8598);
    if (p == 0x8573) return 14; if (p == 0x8574) return 15; return -1;
}
static void envx_set(GLenum p, double v) {
    int o = envx_off(p); if (o < 0) return;
    int ok = o < 2 ? (v == GL_REPLACE || v == GL_MODULATE || v == GL_ADD || v == 0x8574 || v == 0x8575 || v == 0x84e7 || v == 0x86ae || v == 0x86af)
        : o < 8 ? (v == GL_TEXTURE || v == 0x8576 || v == 0x8577 || v == 0x8578)
        : o < 14 ? (v >= GL_SRC_COLOR && v <= GL_ONE_MINUS_SRC_ALPHA) : v > 0;
    if (!ok) { gl_error(o < 14 ? GL_INVALID_ENUM : GL_INVALID_VALUE); return; }
    F.envx[S.unit][o] = o < 14 ? (int)v : (int)(v * 1024); RED1("GL_COMBINE texture environment stored, not applied");
}
static int tex_env_params(GLenum target, GLenum pname, int vector) {
    if (target != GL_TEXTURE_ENV || (pname != GL_TEXTURE_ENV_MODE && envx_off(pname) < 0 && (!vector || pname != GL_TEXTURE_ENV_COLOR))) {
        gl_error(GL_INVALID_ENUM); return 0;
    }
    if (S.unit >= FF_UNITS) { RED1("glTexEnv on texture unit %d", S.unit); return 0; }
    return 1;
}
static void tex_env_mode(double mode) {
    if (mode == 0x8570) { F.env[S.unit] = 0x8570; RED1("GL_COMBINE is stored, not applied"); return; }   /* r69 */
    if (mode != GL_MODULATE && mode != GL_REPLACE && mode != GL_DECAL && mode != GL_BLEND && mode != GL_ADD) { gl_error(GL_INVALID_ENUM); return; }
    F.env[S.unit] = (GLenum)mode;
}
GL(glTexEnvf, void, GLenum t, GLenum p, GLfloat v) { if (tex_env_params(t, p, 0)) { if (envx_off(p) >= 0) envx_set(p, v); else tex_env_mode(v); } }
GL(glTexEnvi, void, GLenum t, GLenum p, GLint v) { if (tex_env_params(t, p, 0)) { if (envx_off(p) >= 0) envx_set(p, v); else tex_env_mode(v); } }
GL(glTexEnvfv, void, GLenum t, GLenum p, const GLfloat *v) {
    if (!tex_env_params(t, p, 1)) return;
    if (p == GL_TEXTURE_ENV_MODE) tex_env_mode(v[0]);
    else if (envx_off(p) >= 0) envx_set(p, v[0]);
    else for (int k = 0; k < 4; k++) F.envc[S.unit][k] = fminf(1, fmaxf(0, v[k]));
}
GL(glTexEnviv, void, GLenum t, GLenum p, const GLint *v) {
    if (!tex_env_params(t, p, 1)) return;
    if (p == GL_TEXTURE_ENV_MODE) tex_env_mode(v[0]);
    else if (envx_off(p) >= 0) envx_set(p, v[0]);
    else for (int k = 0; k < 4; k++) F.envc[S.unit][k] = (float)fmax(0, (2.0 * v[k] + 1) / UINT32_MAX);
}
GL(glAlphaFunc, void, GLenum f, GLfloat ref) { if (f >= GL_NEVER && f <= GL_NEVER + 7) { F.afunc = f; F.aref = ref < 0 ? 0 : ref > 1 ? 1 : ref; } else gl_error(GL_INVALID_ENUM); }
/*r68:compat 4.5 a nulo(inmediato/valores/punto/raster/listas/píxel);sirve o RED,nunca salto a 0.*/
static void ff_set(float *d,int n,const double*v){for(int k=0;k<n;k++)d[k]=(float)v[k];}
#define FF_ID(x)(double)(x)
#define FF_NB(x)fmax(-1,(x)/127.0)
#define FF_NS(x)fmax(-1,(x)/32767.0)
#define FF_NI(x)fmax(-1,(x)/2147483647.0)
#define FF_NUB(x)((x)/255.0)
#define FF_NUS(x)((x)/65535.0)
#define FF_NUI(x)((x)/4294967295.0)
#define FF3(name,T,c,dst)GL(name,void,T x,T y,T z){double v[3]={c(x),c(y),c(z)};ff_set(dst,3,v);}
#define FF3V(name,T,c,dst)GL(name,void,const T*p){if(p){double v[3]={c(p[0]),c(p[1]),c(p[2])};ff_set(dst,3,v);}}
#define FF4(name,T,c,dst)GL(name,void,T x,T y,T z,T w){double v[4]={c(x),c(y),c(z),c(w)};ff_set(dst,4,v);}
#define FF4V(name,T,c,dst)GL(name,void,const T*p){if(p){double v[4]={c(p[0]),c(p[1]),c(p[2]),c(p[3])};ff_set(dst,4,v);}}
static void ff_col3(const double*v){ff_set(F.color,3,v);F.color[3]=1;}
#define FC3(name,T,c)GL(name,void,T x,T y,T z){double v[3]={c(x),c(y),c(z)};ff_col3(v);}
#define FC3V(name,T,c)GL(name,void,const T*p){if(p){double v[3]={c(p[0]),c(p[1]),c(p[2])};ff_col3(v);}}
FC3(glColor3b,int8_t,FF_NB)FC3(glColor3d,GLdouble,FF_ID)FC3(glColor3i,GLint,FF_NI)FC3(glColor3s,int16_t,FF_NS)FC3(glColor3ub,uint8_t,FF_NUB)FC3(glColor3ui,GLuint,FF_NUI)FC3(glColor3us,uint16_t,FF_NUS)
FC3V(glColor3bv,int8_t,FF_NB)FC3V(glColor3dv,GLdouble,FF_ID)FC3V(glColor3fv,GLfloat,FF_ID)FC3V(glColor3iv,GLint,FF_NI)
FC3V(glColor3sv,int16_t,FF_NS)FC3V(glColor3ubv,uint8_t,FF_NUB)FC3V(glColor3uiv,GLuint,FF_NUI)FC3V(glColor3usv,uint16_t,FF_NUS)
FF4(glColor4b,int8_t,FF_NB,F.color)FF4(glColor4d,GLdouble,FF_ID,F.color)FF4(glColor4i,GLint,FF_NI,F.color)
FF4(glColor4s,int16_t,FF_NS,F.color)FF4(glColor4ui,GLuint,FF_NUI,F.color)FF4(glColor4us,uint16_t,FF_NUS,F.color)
FF4V(glColor4bv,int8_t,FF_NB,F.color)FF4V(glColor4dv,GLdouble,FF_ID,F.color)FF4V(glColor4iv,GLint,FF_NI,F.color)
FF4V(glColor4sv,int16_t,FF_NS,F.color)FF4V(glColor4ubv,uint8_t,FF_NUB,F.color)FF4V(glColor4uiv,GLuint,FF_NUI,F.color)FF4V(glColor4usv,uint16_t,FF_NUS,F.color)
FF3(glNormal3b,int8_t,FF_NB,F.norm)FF3(glNormal3d,GLdouble,FF_ID,F.norm)FF3(glNormal3f,GLfloat,FF_ID,F.norm)FF3(glNormal3i,GLint,FF_NI,F.norm)FF3(glNormal3s,int16_t,FF_NS,F.norm)
FF3V(glNormal3bv,int8_t,FF_NB,F.norm)FF3V(glNormal3dv,GLdouble,FF_ID,F.norm)FF3V(glNormal3fv,GLfloat,FF_ID,F.norm)FF3V(glNormal3iv,GLint,FF_NI,F.norm)FF3V(glNormal3sv,int16_t,FF_NS,F.norm)
FF3(glSecondaryColor3b,int8_t,FF_NB,F.sec)FF3(glSecondaryColor3d,GLdouble,FF_ID,F.sec)FF3(glSecondaryColor3f,GLfloat,FF_ID,F.sec)
FF3(glSecondaryColor3i,GLint,FF_NI,F.sec)FF3(glSecondaryColor3s,int16_t,FF_NS,F.sec)FF3(glSecondaryColor3ub,uint8_t,FF_NUB,F.sec)
FF3(glSecondaryColor3ui,GLuint,FF_NUI,F.sec)FF3(glSecondaryColor3us,uint16_t,FF_NUS,F.sec)
FF3V(glSecondaryColor3bv,int8_t,FF_NB,F.sec)FF3V(glSecondaryColor3dv,GLdouble,FF_ID,F.sec)FF3V(glSecondaryColor3fv,GLfloat,FF_ID,F.sec)
FF3V(glSecondaryColor3iv,GLint,FF_NI,F.sec)FF3V(glSecondaryColor3sv,int16_t,FF_NS,F.sec)FF3V(glSecondaryColor3ubv,uint8_t,FF_NUB,F.sec)
FF3V(glSecondaryColor3uiv,GLuint,FF_NUI,F.sec)FF3V(glSecondaryColor3usv,uint16_t,FF_NUS,F.sec)
GL(glFogCoordf,void,GLfloat c){F.fogc=c;}GL(glFogCoordd,void,GLdouble c){F.fogc=(float)c;}
GL(glFogCoordfv,void,const GLfloat *p){if(p)F.fogc=p[0];}GL(glFogCoorddv,void,const GLdouble*p){if(p)F.fogc=(float)p[0];}
GL(glEdgeFlag,void,uint32_t f){F.edge=f!=0;}GL(glEdgeFlagv,void,const uint8_t*p){if(p)F.edge=p[0]!=0;}
static void ff_tc(int n,const double*v){double d[4]={0,0,0,1};for(int k=0;k<n;k++)d[k]=v[k];ff_set(S.va[8],4,d);}
#define FT1(name,T)GL(name,void,T x){double v[1]={x};ff_tc(1,v);}
#define FT2(name,T)GL(name,void,T x,T y){double v[2]={x,y};ff_tc(2,v);}
#define FT3(name,T)GL(name,void,T x,T y,T z){double v[3]={x,y,z};ff_tc(3,v);}
#define FTV(name,T,n)GL(name,void,const T*p){if(p){double v[4];for(int k=0;k<n;k++)v[k]=p[k];ff_tc(n,v);}}
FT1(glTexCoord1d,GLdouble)FT1(glTexCoord1f,GLfloat)FT1(glTexCoord1i,GLint)FT1(glTexCoord1s,int16_t)FT2(glTexCoord2d,GLdouble)FT2(glTexCoord2f,GLfloat)FT2(glTexCoord2i,GLint)FT2(glTexCoord2s,int16_t)
FT3(glTexCoord3d,GLdouble)FT3(glTexCoord3f,GLfloat)FT3(glTexCoord3i,GLint)FT3(glTexCoord3s,int16_t)FF4(glTexCoord4d,GLdouble,FF_ID,S.va[8])FF4(glTexCoord4f,GLfloat,FF_ID,S.va[8])
FF4(glTexCoord4i,GLint,FF_ID,S.va[8])FF4(glTexCoord4s,int16_t,FF_ID,S.va[8])FTV(glTexCoord1dv,GLdouble,1)FTV(glTexCoord1fv,GLfloat,1)FTV(glTexCoord1iv,GLint,1)FTV(glTexCoord1sv,int16_t,1)
FTV(glTexCoord2dv,GLdouble,2)FTV(glTexCoord2fv,GLfloat,2)FTV(glTexCoord2iv,GLint,2)FTV(glTexCoord2sv,int16_t,2)
FTV(glTexCoord3dv,GLdouble,3)FTV(glTexCoord3fv,GLfloat,3)FTV(glTexCoord3iv,GLint,3)FTV(glTexCoord3sv,int16_t,3)FF4V(glTexCoord4dv,GLdouble,FF_ID,S.va[8])FF4V(glTexCoord4fv,GLfloat,FF_ID,S.va[8])
FF4V(glTexCoord4iv,GLint,FF_ID,S.va[8])FF4V(glTexCoord4sv,int16_t,FF_ID,S.va[8])
/*inmediato:vértices pos/color/tex0 recogidos y dibujados por draw_arrays restaurando el VAO*/
static float *g_im;static int g_im_n,g_im_cap,g_im_mode=-1;
typedef struct {int mode,n;float *v;} im_seg;
typedef struct {im_seg*seg;int n,cap;uint8_t used;} im_list;
static im_list*g_lists;static int g_nlists,g_list_next=1,g_list_rec,g_list_exec;
static im_list*list_of(GLuint id,int make){
if(!id||id>1048576)return NULL;
if((int)id>=g_nlists){if(!make)return NULL;int n=(int)id+64;
/* r84: realloc sin comprobar: en OOM memset escribia en NULL y se perdia la tabla */
im_list*nl=realloc(g_lists,(size_t)n*sizeof *g_lists);if(!nl){RED1("display list table out of memory");return NULL;}
g_lists=nl;memset(g_lists+g_nlists,0,(size_t)(n-g_nlists)*sizeof *g_lists);g_nlists=n;}
return&g_lists[id];
}
/* r84: grabar un segmento sin OOM silencioso (cap solo sube si realloc acierta) */
static void im_seg_push(im_list*l,int mode,const float*v,int n){
if(l->n==l->cap){int nc=l->cap?l->cap*2:8;im_seg*ns=realloc(l->seg,(size_t)nc*sizeof *l->seg);
if(!ns){RED1("display list segments out of memory: segment dropped");return;}l->seg=ns;l->cap=nc;}
float*copy=malloc((size_t)(n?n:1)*48);if(!copy){RED1("display list segment out of memory: dropped");return;}
if(n)memcpy(copy,v,(size_t)n*48);
l->seg[l->n++]=(im_seg){mode,n,copy};
}
static void im_draw(int mode,const float *v,int n){
if(n<=0)return;
vao_t*o=cur_vao();static const int at[3]={0,3,8};vattr_t sa[3];vbind_t sb[3];
for(int k=0;k<3;k++){int i=at[k];sa[k]=o->a[i];sb[k]=o->b[i];
o->a[i]=(vattr_t){1,4,0,0,0,GL_FLOAT,0};
buf_bind_set(&o->b[i].buf,0,NULL);o->b[i].client=1;o->b[i].stride=48;o->b[i].div=0;
o->b[i].off=(uintptr_t)(v+k*4);}
draw_arrays((GLenum)mode,0,n,1,0);
for(int k=0;k<3;k++){int i=at[k];o->a[i]=sa[k];
buf_bind_set(&o->b[i].buf,sb[k].buf.name,sb[k].buf.obj);
o->b[i].client=sb[k].client;o->b[i].stride=sb[k].stride;o->b[i].div=sb[k].div;o->b[i].off=sb[k].off;}
}
static void ff_vertex(double x,double y,double z,double w){
if(g_im_mode<0)return;
if(g_im_n>=(1<<20)){RED1("immediate mode over 1M vertices: dropped");return;}
if(g_im_n==g_im_cap){int nc=g_im_cap?g_im_cap*2:256;float*nv=realloc(g_im,(size_t)nc*48);
if(!nv){RED1("immediate mode out of memory: vertex dropped");return;}g_im=nv;g_im_cap=nc;}
float *d=g_im+(size_t)g_im_n++*12;
d[0]=(float)x;d[1]=(float)y;d[2]=(float)z;d[3]=(float)w;
memcpy(d+4,F.color,16);memcpy(d+8,S.va[8],16);
}
GL(glBegin,void,GLenum mode){
if(mode>9){gl_error(GL_INVALID_ENUM);return;}
if(g_im_mode>=0){gl_error(GL_INVALID_OPERATION);return;}
g_im_mode=(int)mode;g_im_n=0;
}
GL(glEnd,void,void){
if(g_im_mode<0){gl_error(GL_INVALID_OPERATION);return;}
int mode=g_im_mode;g_im_mode=-1;
if(g_list_rec){im_list*l=list_of((GLuint)g_list_rec,1);
if(l)im_seg_push(l,mode,g_im,g_im_n);
if(!g_list_exec)return;}
im_draw(mode,g_im,g_im_n);
}
#define FV2(name,T)GL(name,void,T x,T y){ff_vertex(x,y,0,1);}
#define FV3(name,T)GL(name,void,T x,T y,T z){ff_vertex(x,y,z,1);}
#define FV4(name,T)GL(name,void,T x,T y,T z,T w){ff_vertex(x,y,z,w);}
#define FVV(name,T,n)GL(name,void,const T*p){if(p)ff_vertex(p[0],n>1?p[1]:0,n>2?p[2]:0,n>3?p[3]:1);}
FV2(glVertex2d,GLdouble)FV2(glVertex2f,GLfloat)FV2(glVertex2i,GLint)FV2(glVertex2s,int16_t)FV3(glVertex3d,GLdouble)FV3(glVertex3f,GLfloat)FV3(glVertex3i,GLint)FV3(glVertex3s,int16_t)
FV4(glVertex4d,GLdouble)FV4(glVertex4f,GLfloat)FV4(glVertex4i,GLint)FV4(glVertex4s,int16_t)FVV(glVertex2dv,GLdouble,2)FVV(glVertex2fv,GLfloat,2)FVV(glVertex2iv,GLint,2)FVV(glVertex2sv,int16_t,2)
FVV(glVertex3dv,GLdouble,3)FVV(glVertex3fv,GLfloat,3)FVV(glVertex3iv,GLint,3)FVV(glVertex3sv,int16_t,3)
FVV(glVertex4dv,GLdouble,4)FVV(glVertex4fv,GLfloat,4)FVV(glVertex4iv,GLint,4)FVV(glVertex4sv,int16_t,4)
static void ff_rect(double x1,double y1,double x2,double y2){
int was=g_im_mode;if(was<0)h_glBegin(GL_QUADS);
ff_vertex(x1,y1,0,1);ff_vertex(x2,y1,0,1);ff_vertex(x2,y2,0,1);ff_vertex(x1,y2,0,1);
if(was<0)h_glEnd();
}
#define FR(name,T)GL(name,void,T a,T b,T c,T d){ff_rect(a,b,c,d);}
#define FRV(name,T)GL(name,void,const T*p,const T*q){if(p&&q)ff_rect(p[0],p[1],q[0],q[1]);}
FR(glRectd,GLdouble)FR(glRectf,GLfloat)FR(glRecti,GLint)FR(glRects,int16_t)FRV(glRectdv,GLdouble)FRV(glRectfv,GLfloat)FRV(glRectiv,GLint)FRV(glRectsv,int16_t)
/*listas:solo segmentos inmediato;otro comando dentro de la lista no se graba(RED al llamar)*/
GL(glGenLists,GLuint,GLsizei n){
/* r84: sin tope, g_list_next desbordaba y se devolvian ids que list_of rechaza */
if(n<=0||n>1048576||g_list_next>1048576-n+1){gl_error(GL_OUT_OF_MEMORY);return 0;}
GLuint base=(GLuint)g_list_next;g_list_next+=n;
for(GLsizei i=0;i<n;i++){im_list*l=list_of(base+(GLuint)i,1);if(l)l->used=1;}
return base;
}
GL(glIsList,uint32_t,GLuint id){im_list*l=list_of(id,0);return l&&l->used;}
GL(glNewList,void,GLuint id,GLenum mode){
if(g_list_rec||g_im_mode>=0){gl_error(GL_INVALID_OPERATION);return;}
im_list*l=list_of(id,1);if(!l){gl_error(GL_INVALID_VALUE);return;}
for(int i=0;i<l->n;i++)free(l->seg[i].v);
l->n=0;l->used=1;g_list_rec=(int)id;g_list_exec=mode==0x1301;
}
GL(glEndList,void,void){if(!g_list_rec)gl_error(GL_INVALID_OPERATION);g_list_rec=0;}
GL(glDeleteLists,void,GLuint base,GLsizei n){
for(GLsizei i=0;i<n;i++){im_list*l=list_of(base+(GLuint)i,0);if(!l)continue;
for(int j=0;j<l->n;j++)free(l->seg[j].v);
free(l->seg);memset(l,0,sizeof *l);}
}
GL(glCallList,void,GLuint id){
im_list*l=list_of(id,0);if(!l||!l->used)return;
int n0=l->n;/* r84: foto al entrar (auto-llamada grabando, abajo) */
if(g_list_rec){im_list*d=list_of((GLuint)g_list_rec,1);//anidada:copia segmentos
/* r84: auto-llamada grabando (d==l): l->n crecia al copiar y el bucle no acababa.
   list_of puede realojar g_lists, asi que l se re-resuelve tras obtener d. */
if(d){l=list_of(id,0);if(l)for(int i=0;i<n0;i++)im_seg_push(d,l->seg[i].mode,l->seg[i].v,l->seg[i].n);}
if(!g_list_exec||!l)return;}
for(int i=0;i<n0;i++)im_draw(l->seg[i].mode,l->seg[i].v,l->seg[i].n);
}
GL(glListBase,void,GLuint b){F.list_base=(int)b;}
GL(glCallLists,void,GLsizei n,GLenum type,const void *lists){
if(n<0||!lists){gl_error(GL_INVALID_VALUE);return;}
for(GLsizei i=0;i<n;i++){int64_t id;
switch(type){case GL_BYTE:id=((const int8_t*)lists)[i];break; case GL_UNSIGNED_BYTE:id=((const uint8_t*)lists)[i];break;
case GL_SHORT:id=((const int16_t*)lists)[i];break; case GL_UNSIGNED_SHORT:id=((const uint16_t*)lists)[i];break;
case GL_INT:id=((const int32_t*)lists)[i];break; case GL_UNSIGNED_INT:id=((const uint32_t*)lists)[i];break;
case GL_FLOAT:id=(int64_t)((const float *)lists)[i];break;
default: gl_error(GL_INVALID_ENUM);return;}
if(id+F.list_base>0)h_glCallList((GLuint)(id+F.list_base));}
}
/*punto/raster/píxel compat*/
static void point_param(GLenum p,const double*v,int n){
int i=p==0x8126?0:p==0x8127?1:p==0x8128?2:p==0x8129?3:-1;
if(p==0x8ca0){if(v[0]==0x8ca1||v[0]==0x8ca2)F.porigin=(int)v[0];else gl_error(GL_INVALID_ENUM);return;}
if(i<0){gl_error(GL_INVALID_ENUM);return;}
if(v[0]<0){gl_error(GL_INVALID_VALUE);return;}
for(int k=0;k<n&&i+k<6;k++)F.ppar[i+k]=(float)v[k];
if(F.ppar[3]!=1||F.ppar[4]||F.ppar[5])RED1("point distance attenuation unimpl");
}
GL(glPointParameterf,void,GLenum p,GLfloat v){double d=v;point_param(p,&d,1);}
GL(glPointParameteri,void,GLenum p,GLint v){double d=v;point_param(p,&d,1);}
GL(glPointParameterfv,void,GLenum p,const GLfloat *v){if(v){double d[3]={v[0],p==0x8129?v[1]:0,p==0x8129?v[2]:0};point_param(p,d,p==0x8129?3:1);}}
GL(glPointParameteriv,void,GLenum p,const GLint*v){if(v){double d[3]={v[0],p==0x8129?v[1]:0,p==0x8129?v[2]:0};point_param(p,d,p==0x8129?3:1);}}
#define FW2(name,T)GL(name,void,T x,T y){F.rast[0]=x;F.rast[1]=y;F.rast[2]=0;F.rast[3]=1;}
#define FW3(name,T)GL(name,void,T x,T y,T z){F.rast[0]=x;F.rast[1]=y;F.rast[2]=z;F.rast[3]=1;}
#define FWV(name,T,n)GL(name,void,const T*p){if(p){F.rast[0]=p[0];F.rast[1]=n>1?p[1]:0;F.rast[2]=n>2?p[2]:0;F.rast[3]=n>3?p[3]:1;}}
FW2(glWindowPos2d,GLdouble)FW2(glWindowPos2f,GLfloat)FW2(glWindowPos2i,GLint)FW2(glWindowPos2s,int16_t)
FW3(glWindowPos3d,GLdouble)FW3(glWindowPos3f,GLfloat)FW3(glWindowPos3i,GLint)FW3(glWindowPos3s,int16_t)
FWV(glWindowPos2dv,GLdouble,2)FWV(glWindowPos2fv,GLfloat,2)FWV(glWindowPos2iv,GLint,2)FWV(glWindowPos2sv,int16_t,2)
FWV(glWindowPos3dv,GLdouble,3)FWV(glWindowPos3fv,GLfloat,3)FWV(glWindowPos3iv,GLint,3)FWV(glWindowPos3sv,int16_t,3)
FW2(glRasterPos2d,GLdouble)FW2(glRasterPos2f,GLfloat)FW2(glRasterPos2i,GLint)FW2(glRasterPos2s,int16_t)
FW3(glRasterPos3d,GLdouble)FW3(glRasterPos3f,GLfloat)FW3(glRasterPos3i,GLint)FW3(glRasterPos3s,int16_t)FF4(glRasterPos4d,GLdouble,FF_ID,F.rast)FF4(glRasterPos4f,GLfloat,FF_ID,F.rast)
FF4(glRasterPos4i,GLint,FF_ID,F.rast)FF4(glRasterPos4s,int16_t,FF_ID,F.rast)FWV(glRasterPos2dv,GLdouble,2)FWV(glRasterPos2fv,GLfloat,2)FWV(glRasterPos2iv,GLint,2)FWV(glRasterPos2sv,int16_t,2)
FWV(glRasterPos3dv,GLdouble,3)FWV(glRasterPos3fv,GLfloat,3)FWV(glRasterPos3iv,GLint,3)FWV(glRasterPos3sv,int16_t,3)FF4V(glRasterPos4dv,GLdouble,FF_ID,F.rast)FF4V(glRasterPos4fv,GLfloat,FF_ID,F.rast)
FF4V(glRasterPos4iv,GLint,FF_ID,F.rast)FF4V(glRasterPos4sv,int16_t,FF_ID,F.rast)
GL(glBitmap,void,GLsizei w,GLsizei h,GLfloat xo,GLfloat yo,GLfloat xm,GLfloat ym,const uint8_t*b){
(void)w;(void)h;(void)xo;(void)yo;(void)b;
RED1("glBitmap unimpl");F.rast[0]+=xm;F.rast[1]+=ym;
}
GL(glDrawPixels,void,GLsizei w,GLsizei h,GLenum fmt,GLenum type,const void *p){
(void)w;(void)h;(void)fmt;(void)type;(void)p;RED1("glDrawPixels unimpl");
}
GL(glCopyPixels,void,GLint x,GLint y,GLsizei w,GLsizei h,GLenum type){
(void)x;(void)y;(void)w;(void)h;(void)type;RED1("glCopyPixels unimpl");
}
GL(glAccum,void,GLenum op,GLfloat v){(void)op;(void)v;RED1("glAccum: no accumulation buffer");}
GL(glClearAccum,void,GLfloat r,GLfloat g,GLfloat b,GLfloat a){F.accum[0]=r;F.accum[1]=g;F.accum[2]=b;F.accum[3]=a;}   /* r70 */
GL(glClearIndex,void,GLfloat c){F.clear_idx=c;if(c)RED1("glClearIndex: colour-index mode unimpl");}
GL(glIndexMask,void,GLuint m){F.idx_mask=m;}
#define FI(name,T)GL(name,void,T c){F.idx=(float)c;}
#define FIV(name,T)GL(name,void,const T*p){if(p)F.idx=(float)p[0];}
FI(glIndexd,GLdouble)FI(glIndexf,GLfloat)FI(glIndexi,GLint)FI(glIndexs,int16_t)FI(glIndexub,uint8_t)
FIV(glIndexdv,GLdouble)FIV(glIndexfv,GLfloat)FIV(glIndexiv,GLint)FIV(glIndexsv,int16_t)FIV(glIndexubv,uint8_t)
static float g_pmap[10][256];static int g_pmap_n[10];
static int pmap_i(GLenum m){return m>=0xc70&&m<=0xc79?(int)(m-0xc70):-1;}//PIXEL_MAP_*_TO_*
GL(glPixelMapfv,void,GLenum m,GLsizei n,const GLfloat *v){
int i=pmap_i(m);if(i<0||n<0||n>256||(n&&!v)){if(i<0)RED1("glPixelMapfv map %#x unimpl",m);else gl_error(GL_INVALID_VALUE);return;}
g_pmap_n[i]=n;for(int k=0;k<n;k++)g_pmap[i][k]=v[k];
RED1("pixel maps are stored but not applied");
}
GL(glPixelMapuiv,void,GLenum m,GLsizei n,const GLuint*v){
int i=pmap_i(m);if(i<0||n<0||n>256||(n&&!v)){if(i<0)RED1("glPixelMapuiv map %#x unimpl",m);else gl_error(GL_INVALID_VALUE);return;}
g_pmap_n[i]=n;for(int k=0;k<n;k++)g_pmap[i][k]=(float)v[k];
RED1("pixel maps are stored but not applied");
}
GL(glPixelMapusv,void,GLenum m,GLsizei n,const uint16_t*v){
int i=pmap_i(m);if(i<0||n<0||n>256||(n&&!v)){if(i<0)RED1("glPixelMapusv map %#x unimpl",m);else gl_error(GL_INVALID_VALUE);return;}
g_pmap_n[i]=n;for(int k=0;k<n;k++)g_pmap[i][k]=v[k];
RED1("pixel maps are stored but not applied");
}
GL(glGetPixelMapfv,void,GLenum m,GLfloat *v){int i=pmap_i(m);if(i<0||!v){if(i<0)gl_error(GL_INVALID_ENUM);return;}for(int k=0;k<g_pmap_n[i];k++)v[k]=g_pmap[i][k];}
GL(glGetPixelMapuiv,void,GLenum m,GLuint*v){int i=pmap_i(m);if(i<0||!v){if(i<0)gl_error(GL_INVALID_ENUM);return;}for(int k=0;k<g_pmap_n[i];k++)v[k]=(uint32_t)g_pmap[i][k];}
GL(glGetPixelMapusv,void,GLenum m,uint16_t*v){int i=pmap_i(m);if(i<0||!v){if(i<0)gl_error(GL_INVALID_ENUM);return;}for(int k=0;k<g_pmap_n[i];k++)v[k]=(uint16_t)g_pmap[i][k];}
GL(glPixelTransferf,void,GLenum p,GLfloat v){h_glPixelTransferi(p,(GLint)v);}
/*arrays cliente compat:punteros,ArrayElement,InterleavedArrays,attrib stack*/
GL(glSecondaryColorPointer,void,GLint size,GLenum type,GLsizei stride,const void *p){
(void)size;(void)type;(void)stride;F.sec_ptr=p;RED1("secondary colour array unread");
}
GL(glFogCoordPointer,void,GLenum type,GLsizei stride,const void *p){
(void)type;(void)stride;F.fog_ptr=p;RED1("fog coordinate array unread");
}
GL(glEdgeFlagPointer,void,GLsizei stride,const void *p){(void)stride;F.edge_ptr=p;}
GL(glIndexPointer,void,GLenum type,GLsizei stride,const void *p){(void)type;(void)stride;F.idx_ptr=p;}
static double arr_read(const uint8_t*p,GLenum type){
switch(type){case GL_FLOAT:{float v;memcpy(&v,p,4);return v;}case GL_DOUBLE:{double v;memcpy(&v,p,8);return v;}
case GL_INT:{int32_t v;memcpy(&v,p,4);return v;}case GL_UNSIGNED_INT:{uint32_t v;memcpy(&v,p,4);return v;}
case GL_SHORT:{int16_t v;memcpy(&v,p,2);return v;}case GL_UNSIGNED_SHORT:{uint16_t v;memcpy(&v,p,2);return v;}
case GL_BYTE:return(int8_t)*p;default:return*p;}
}
GL(glArrayElement,void,GLint i){
if(i<0){gl_error(GL_INVALID_VALUE);return;}
vao_t*o=cur_vao();double pos[4]={0,0,0,1};
static const int at[3]={0,3,8};
for(int k=0;k<3;k++){int a=at[k];if(!o->a[a].on)continue;
vbind_t*b=vb_of(o,a);
if(!b->client){RED1("glArrayElement with a buffer array unimpl");continue;}
const uint8_t*p=(const uint8_t*)(uintptr_t)b->off+(size_t)i*(size_t)b->stride+o->a[a].rel;
double v[4]={0,0,0,1};
for(int c=0;c<o->a[a].size&&c<4;c++)v[c]=arr_read(p+(size_t)c*(size_t)vtype_bytes(o->a[a].type),o->a[a].type);
if(a==0)memcpy(pos,v,sizeof pos);
else if(a==3){ff_set(F.color,4,v);if(o->a[a].size==3)F.color[3]=1;}
else ff_tc(o->a[a].size,v);}
if(g_im_mode>=0)ff_vertex(pos[0],pos[1],pos[2],pos[3]);
}
GL(glInterleavedArrays,void,GLenum fmt,GLsizei stride,const void *p){
/*formato:tex(0/2/4f)color(0/3f/4f/4ub)normal(0/3f)vertex(2/3/4f),offsets en bytes*/
static const struct {int t,c,n,v;}tab[16]={{0,0,0,2},{0,0,0,3},{0,4,0,2},{0,4,0,3},{0,3,0,3},{0,0,3,3},{0,4,3,3},{2,0,0,3},
{4,0,0,4},{2,4,0,3},{2,3,0,3},{2,0,3,3},{2,4,3,3},{4,4,3,4},{0,0,0,0},{0,0,0,0}};
if(fmt<0x2a20||fmt>0x2a2d){gl_error(GL_INVALID_ENUM);return;}
const int*f=(const int*)&tab[fmt-0x2a20];
int tc=f[0]*4,cc=f[1]==4&&(fmt==0x2a22||fmt==0x2a23||fmt==0x2a29)?4:f[1]*4,nc=f[2]*4;
int total=tc+cc+nc+f[3]*4;if(!stride)stride=total;
const uint8_t*b=p;
if(f[0]){ff_pointer(8,f[0],GL_FLOAT,stride,b,0,__func__);cur_vao()->a[8].on=1;}
if(f[1]){int ub=cc==4&&f[1]==4&&(fmt==0x2a22||fmt==0x2a23||fmt==0x2a29);
ff_pointer(3,f[1],ub?GL_UNSIGNED_BYTE:GL_FLOAT,stride,b+tc,ub,__func__);cur_vao()->a[3].on=1;}
if(f[2]){ff_pointer(2,3,GL_FLOAT,stride,b+tc+cc,0,__func__);cur_vao()->a[2].on=1;}
ff_pointer(0,f[3],GL_FLOAT,stride,b+tc+cc+nc,0,__func__);cur_vao()->a[0].on=1;
}
/* g_attrib_depth/g_client_depth: declarados junto a los getters r70 */
GL(glPushAttrib,void,GLbitfield mask){(void)mask;if(g_attrib_depth>=16)gl_error(0x503);else g_attrib_depth++;RED1("glPushAttrib state is not saved");}
GL(glPopAttrib,void,void){if(!g_attrib_depth)gl_error(0x504);else g_attrib_depth--;}
GL(glPushClientAttrib,void,GLbitfield mask){(void)mask;if(g_client_depth>=16)gl_error(0x503);else g_client_depth++;RED1("glPushClientAttrib state is not saved");}
GL(glPopClientAttrib,void,void){if(!g_client_depth)gl_error(0x504);else g_client_depth--;}
/*residencia de textura+evaluadores compat*/
GL(glPrioritizeTextures,void,GLsizei n,const GLuint*t,const GLfloat *p){(void)n;(void)t;(void)p;}
GL(glAreTexturesResident,uint32_t,GLsizei n,const GLuint*t,uint8_t*r){
if(n<0){gl_error(GL_INVALID_VALUE);return 0;}
uint32_t all=1;
for(GLsizei i=0;i<n;i++){tex_t*x=tex_of(t[i]);int res=x&&x->target!=0;if(r)r[i]=(uint8_t)res;all&=(uint32_t)res;}
return all;
}
#define FF_RED(name,...)GL(name,void,__VA_ARGS__){RED1(#name " unimpl");}
FF_RED(glMap1d,GLenum t,GLdouble a,GLdouble b,GLint s,GLint o,const GLdouble*p)FF_RED(glMap1f,GLenum t,GLfloat a,GLfloat b,GLint s,GLint o,const GLfloat *p)
FF_RED(glMap2d,GLenum t,GLdouble a,GLdouble b,GLint s,GLint o,GLdouble c,GLdouble d,GLint e,GLint f,const GLdouble*p)
FF_RED(glMap2f,GLenum t,GLfloat a,GLfloat b,GLint s,GLint o,GLfloat c,GLfloat d,GLint e,GLint f,const GLfloat *p)FF_RED(glEvalCoord1d,GLdouble u)FF_RED(glEvalCoord1f,GLfloat u)
FF_RED(glEvalCoord2d,GLdouble u,GLdouble v)FF_RED(glEvalCoord2f,GLfloat u,GLfloat v)FF_RED(glEvalCoord1dv,const GLdouble*p)FF_RED(glEvalCoord1fv,const GLfloat *p)
FF_RED(glEvalCoord2dv,const GLdouble*p)FF_RED(glEvalCoord2fv,const GLfloat *p)FF_RED(glEvalMesh1,GLenum m,GLint a,GLint b)FF_RED(glEvalMesh2,GLenum m,GLint a,GLint b,GLint c,GLint d)
FF_RED(glEvalPoint1,GLint i)FF_RED(glEvalPoint2,GLint i,GLint j)FF_RED(glMapGrid1d,GLint n,GLdouble a,GLdouble b)FF_RED(glMapGrid1f,GLint n,GLfloat a,GLfloat b)
FF_RED(glMapGrid2d,GLint n,GLdouble a,GLdouble b,GLint m,GLdouble c,GLdouble d)FF_RED(glMapGrid2f,GLint n,GLfloat a,GLfloat b,GLint m,GLfloat c,GLfloat d)
GL(glGetMapdv,void,GLenum t,GLenum q,GLdouble*v){(void)t;(void)q;if(v)*v=0;RED1("glGetMapdv unimpl");}
GL(glGetMapfv,void,GLenum t,GLenum q,GLfloat *v){(void)t;(void)q;if(v)*v=0;RED1("glGetMapfv unimpl");}
GL(glGetMapiv,void,GLenum t,GLenum q,GLint*v){(void)t;(void)q;if(v)*v=0;RED1("glGetMapiv unimpl");}
/*r69:compat 4.5 a nulo(luz/material/fog/clip/texgen/combine/stipple/selección/logic);estado exacto,RED si no se aplica,nunca salto a 0.*/
static int fface(GLenum f){return f==GL_FRONT?0:f==GL_BACK?1:f==GL_FRONT_AND_BACK?2:-1;}
static void fput(float*d,int n,const double*v){for(int k=0;k<n;k++)d[k]=(float)v[k];}
static int ptab(GLenum p,GLenum base,const uint8_t*t,int m,int*off,int*n){if(p<base||p>=base+(GLenum)m)return 0;*off=t[2*(p-base)];*n=t[2*(p-base)+1];return 1;}
static void fgeti(const float*s,int n,int norm,GLint*v){if(v)for(int k=0;k<n;k++){double x=norm?s[k]*2147483647.0:s[k];v[k]=(GLint)(x>2147483647.0?2147483647:x<-2147483647.0?-2147483647:x);}}
static const uint8_t ltab[]={0,4,4,4,8,4,12,4,16,3,19,1,20,1,21,1,22,1,23,1};
static void lset(GLenum li,GLenum p,const double*v,int isint){
int o,n;if(li<0x4000||li>0x4007||!ptab(p,0x1200,ltab,10,&o,&n)){gl_error(GL_INVALID_ENUM);return;}
double x[4];for(int k=0;k<n;k++)x[k]=isint&&n>1?v[k]/2147483647.0:v[k];
if(p==0x1205&&(x[0]<0||x[0]>128)){gl_error(GL_INVALID_VALUE);return;}
if(p==0x1206&&!((x[0]>=0&&x[0]<=90)||x[0]==180)){gl_error(GL_INVALID_VALUE);return;}
if(p>=0x1207&&x[0]<0){gl_error(GL_INVALID_VALUE);return;}
fput(F.light[li-0x4000]+o,n,x);}
#define LS(name,T)GL(name,void,GLenum li,GLenum p,T v){double d=v;lset(li,p,&d,0);}
#define LV(name,T,isint)GL(name,void,GLenum li,GLenum p,const T*v){double d[4]={0,0,0,0};int o,n;if(v&&ptab(p,0x1200,ltab,10,&o,&n))for(int k=0;k<n;k++)d[k]=v[k];lset(li,p,d,isint);}
LS(glLightf,GLfloat)LS(glLighti,GLint)LV(glLightfv,GLfloat,0)LV(glLightiv,GLint,1)
static void lget(GLenum li,GLenum p,void*v,int isint){int o,n;if(li<0x4000||li>0x4007||!ptab(p,0x1200,ltab,10,&o,&n)){gl_error(GL_INVALID_ENUM);return;}if(isint)fgeti(F.light[li-0x4000]+o,n,n>1,v);else if(v)memcpy(v,F.light[li-0x4000]+o,(size_t)n*4);}
GL(glGetLightfv,void,GLenum li,GLenum p,GLfloat*v){lget(li,p,v,0);}GL(glGetLightiv,void,GLenum li,GLenum p,GLint*v){lget(li,p,v,1);}
static const uint8_t lmt[]={4,1,5,1,0,4};
static void lmset(GLenum p,const double*v,int isint){int o,n;
if(p==0x81f8){if(v[0]!=0x81f9&&v[0]!=0x81fa){gl_error(GL_INVALID_ENUM);return;}F.lm[6]=(float)v[0];return;}
if(!ptab(p,0xb51,lmt,3,&o,&n)){gl_error(GL_INVALID_ENUM);return;}
double x[4];for(int k=0;k<n;k++)x[k]=isint&&n>1?v[k]/2147483647.0:v[k];
if(n==1)x[0]=x[0]!=0;fput(F.lm+o,n,x);}
#define LMS(name,T)GL(name,void,GLenum p,T v){double d=v;lmset(p,&d,0);}
#define LMV(name,T,isint)GL(name,void,GLenum p,const T*v){double d[4]={0,0,0,0};int o,n;if(v&&ptab(p,0xb51,lmt,3,&o,&n))for(int k=0;k<n;k++)d[k]=v[k];else if(v)d[0]=v[0];lmset(p,d,isint);}
LMS(glLightModelf,GLfloat)LMS(glLightModeli,GLint)LMV(glLightModelfv,GLfloat,0)LMV(glLightModeliv,GLint,1)
GL(glColorMaterial,void,GLenum face,GLenum mode){if(fface(face)<0||mode<0x1200||(mode>0x1202&&mode!=0x1600&&mode!=0x1602)){gl_error(GL_INVALID_ENUM);return;}F.cm[0]=(int)face;F.cm[1]=(int)mode;}
static int mpn(GLenum p,int*o,int*n){switch(p){case 0x1200:*o=0;*n=4;return 1;case 0x1201:*o=4;*n=4;return 1;case 0x1202:*o=8;*n=4;return 1;
case 0x1600:*o=12;*n=4;return 1;case 0x1601:*o=16;*n=1;return 1;case 0x1602:*o=-1;*n=4;return 1;case 0x1603:*o=17;*n=3;return 1;}return 0;}
static void mset(GLenum face,GLenum p,const double*v,int isint){
int f=fface(face),o,n;if(f<0||!mpn(p,&o,&n)){gl_error(GL_INVALID_ENUM);return;}
double x[4];for(int k=0;k<n;k++)x[k]=isint&&n>1&&p!=0x1603?v[k]/2147483647.0:v[k];
if(p==0x1601&&(x[0]<0||x[0]>128)){gl_error(GL_INVALID_VALUE);return;}
for(int i=0;i<2;i++)if(f==2||f==i){if(o<0){fput(F.mat[i],4,x);fput(F.mat[i]+4,4,x);}else  fput(F.mat[i]+o,n,x);}}
#define MS(name,T)GL(name,void,GLenum face,GLenum p,T v){double d=v;mset(face,p,&d,0);}
#define MV(name,T,isint)GL(name,void,GLenum face,GLenum p,const T*v){double d[4]={0,0,0,0};int o,n;if(v&&mpn(p,&o,&n))for(int k=0;k<n;k++)d[k]=v[k];mset(face,p,d,isint);}
MS(glMaterialf,GLfloat)MS(glMateriali,GLint)MV(glMaterialfv,GLfloat,0)MV(glMaterialiv,GLint,1)
static void mget(GLenum face,GLenum p,void*v,int isint){int f=fface(face),o,n;if(f<0||f==2||!mpn(p,&o,&n)||o<0){gl_error(GL_INVALID_ENUM);return;}if(isint)fgeti(F.mat[f]+o,n,n>1&&p!=0x1603,v);else if(v)memcpy(v,F.mat[f]+o,(size_t)n*4);}
GL(glGetMaterialfv,void,GLenum face,GLenum p,GLfloat*v){mget(face,p,v,0);}GL(glGetMaterialiv,void,GLenum face,GLenum p,GLint*v){mget(face,p,v,1);}
static const uint8_t ftab[]={8,1,1,1,2,1,3,1,0,1,4,4};
static void fset(GLenum p,const double*v,int isint){int o,n;
if(p==0x8450){if(v[0]!=0x8451&&v[0]!=0x8452){gl_error(GL_INVALID_ENUM);return;}F.fog[9]=(float)v[0];return;}
if(!ptab(p,0xb61,ftab,6,&o,&n)){gl_error(GL_INVALID_ENUM);return;}
double x[4];for(int k=0;k<n;k++)x[k]=isint&&n>1?v[k]/2147483647.0:v[k];
if(p==0xb65&&x[0]!=0x800&&x[0]!=0x801&&x[0]!=0x2601){gl_error(GL_INVALID_ENUM);return;}
if(p==0xb62&&x[0]<0){gl_error(GL_INVALID_VALUE);return;}
fput(F.fog+o,n,x);if(F.caps&2)RED1("fog stored,not applied");}
#define FS(name,T)GL(name,void,GLenum p,T v){double d=v;fset(p,&d,0);}
#define FV(name,T,isint)GL(name,void,GLenum p,const T*v){double d[4]={0,0,0,0};int o,n;if(v&&ptab(p,0xb61,ftab,6,&o,&n))for(int k=0;k<n;k++)d[k]=v[k];else if(v)d[0]=v[0];fset(p,d,isint);}
FS(glFogf,GLfloat)FS(glFogi,GLint)FV(glFogfv,GLfloat,0)FV(glFogiv,GLint,1)
GL(glClipPlane,void,GLenum pl,const GLdouble*eq){if(pl<0x3000||pl>0x3007||!eq){gl_error(GL_INVALID_ENUM);return;}
double a[4][8];float*m=F.modelview.m[F.modelview.top];
for(int i=0;i<4;i++)for(int j=0;j<4;j++){a[i][j]=m[j*4+i];a[i][4+j]=i==j;}
for(int c=0;c<4;c++){int piv=c;for(int r=c;r<4;r++)if(fabs(a[r][c])>fabs(a[piv][c]))piv=r;
if(fabs(a[piv][c])<1e-12){memcpy(F.clip[pl-0x3000],eq,32);return;}
if(piv!=c)for(int j=0;j<8;j++){double t=a[c][j];a[c][j]=a[piv][j];a[piv][j]=t;}
double d=a[c][c];for(int j=0;j<8;j++)a[c][j]/=d;
for(int r=0;r<4;r++)if(r!=c){double f=a[r][c];for(int j=0;j<8;j++)a[r][j]-=f*a[c][j];}}
for(int j=0;j<4;j++){double s=0;for(int i=0;i<4;i++)s+=eq[i]*a[i][4+j];F.clip[pl-0x3000][j]=s;}}
GL(glGetClipPlane,void,GLenum pl,GLdouble*eq){if(pl<0x3000||pl>0x3007){gl_error(GL_INVALID_ENUM);return;}if(eq)memcpy(eq,F.clip[pl-0x3000],32);}
static const uint8_t tgt[]={0,1,1,4,5,4};
static void tgset(GLenum coord,GLenum p,const double*v,int vec){
int o,n;if(coord<0x2000||coord>0x2003||!ptab(p,0x2500,tgt,3,&o,&n)||(n>1&&!vec)){gl_error(GL_INVALID_ENUM);return;}
if(S.unit>=FF_UNITS){RED1("glTexGen on texture unit%d",S.unit);return;}
if(p==0x2500&&v[0]!=0x2400&&v[0]!=0x2401&&v[0]!=0x2402&&v[0]!=0x8511&&v[0]!=0x8512){gl_error(GL_INVALID_ENUM);return;}
fput(F.tgen[S.unit][coord-0x2000]+o,n,v);if(F.caps>>11&15)RED1("texture coordinate generation stored,not applied");}
#define TGS(name,T)GL(name,void,GLenum c,GLenum p,T v){double d=v;tgset(c,p,&d,0);}
#define TGV(name,T)GL(name,void,GLenum c,GLenum p,const T*v){double d[4]={0,0,0,0};int o,n;if(v&&ptab(p,0x2500,tgt,3,&o,&n))for(int k=0;k<n;k++)d[k]=v[k];tgset(c,p,d,1);}
TGS(glTexGenf,GLfloat)TGS(glTexGeni,GLint)TGV(glTexGenfv,GLfloat)TGV(glTexGeniv,GLint)
static void tgget(GLenum c,GLenum p,void*v,int isint){int o,n;if(c<0x2000||c>0x2003||!ptab(p,0x2500,tgt,3,&o,&n)||S.unit>=FF_UNITS){gl_error(GL_INVALID_ENUM);return;}if(isint)fgeti(F.tgen[S.unit][c-0x2000]+o,n,0,v);else if(v)memcpy(v,F.tgen[S.unit][c-0x2000]+o,(size_t)n*4);}
GL(glGetTexGenfv,void,GLenum c,GLenum p,GLfloat*v){tgget(c,p,v,0);}GL(glGetTexGeniv,void,GLenum c,GLenum p,GLint*v){tgget(c,p,v,1);}
static void eget(GLenum t,GLenum p,void*v,int isint){if(t!=GL_TEXTURE_ENV||S.unit>=FF_UNITS||!v){gl_error(GL_INVALID_ENUM);return;}
float x[4];int n=1;if(p==GL_TEXTURE_ENV_MODE)x[0]=(float)F.env[S.unit];else if(p==GL_TEXTURE_ENV_COLOR){memcpy(x,F.envc[S.unit],16);n=4;}
else{int o=envx_off(p);if(o<0){gl_error(GL_INVALID_ENUM);return;}x[0]=o<14?(float)F.envx[S.unit][o]:F.envx[S.unit][o]/1024.0f;}
if(isint)fgeti(x,n,p==GL_TEXTURE_ENV_COLOR,v);else memcpy(v,x,(size_t)n*4);}
GL(glGetTexEnvfv,void,GLenum t,GLenum p,GLfloat*v){eget(t,p,v,0);}GL(glGetTexEnviv,void,GLenum t,GLenum p,GLint*v){eget(t,p,v,1);}
GL(glLineStipple,void,GLint f,uint16_t pat){F.stip[0]=f<1?1:f>256?256:f;F.stip[1]=pat;if(F.caps>>15&1)RED1("line stipple stored,not applied");}
GL(glPolygonStipple,void,const uint8_t*m){if(m)memcpy(F.pstip,m,128);if(F.caps>>16&1)RED1("polygon stipple stored,not applied");}
GL(glGetPolygonStipple,void,uint8_t*m){if(m)memcpy(m,F.pstip,128);}
GL(glLogicOp,void,GLenum op){if(op<0x1500||op>0x150f){gl_error(GL_INVALID_ENUM);return;}F.logic=(int)op;if(op!=0x1503&&(F.caps>>17&1))RED1("logic op stored,not applied");}
GL(glPixelZoom,void,GLfloat x,GLfloat y){F.zoom[0]=x;F.zoom[1]=y;if(x!=1||y!=1)RED1("pixel zoom stored,not applied");}
GL(glSelectBuffer,void,GLsizei n,GLuint*b){if(n<0){gl_error(GL_INVALID_VALUE);return;}F.sel=b;F.sel_n=n;}
GL(glFeedbackBuffer,void,GLsizei n,GLenum t,GLfloat*b){if(n<0){gl_error(GL_INVALID_VALUE);return;}if(t<0x600||t>0x604){gl_error(GL_INVALID_ENUM);return;}F.fb=b;F.fb_n=n;F.fb_type=(int)t;}
GL(glRenderMode,GLint,GLenum m){if(m<0x1c00||m>0x1c02){gl_error(GL_INVALID_ENUM);return 0;}
F.rmode=(int)m;if(m!=0x1c00)RED1("selection/feedback:draws still render,no hits recorded");return 0;}
GL(glInitNames,void,void){if(F.rmode!=0x1c02)gl_error(GL_INVALID_OPERATION);else F.nname=0;}
GL(glPushName,void,GLuint n){if(F.rmode!=0x1c02){gl_error(GL_INVALID_OPERATION);return;}if(F.nname>=64){gl_error(0x503);return;}F.names[F.nname++]=(int)n;}
GL(glPopName,void,void){if(F.rmode!=0x1c02){gl_error(GL_INVALID_OPERATION);return;}if(!F.nname){gl_error(0x504);return;}F.nname--;}
GL(glLoadName,void,GLuint n){if(F.rmode!=0x1c02||!F.nname){gl_error(GL_INVALID_OPERATION);return;}F.names[F.nname-1]=(int)n;}
GL(glPassThrough,void,GLfloat t){(void)t;}
/*r69end*/
// ---------- Textures ----------
GL(glGenTextures, void, GLsizei n, GLuint *out) { if (!GEN_OK(n,out)) return; for (GLsizei i = 0; i < n; i++) out[i] = tex_new(); }
GL(glIsTexture, uint32_t, GLuint t) { tex_t *x = tex_of(t); return x && x->target != 0; }
GL(glCreateTextures, void, GLenum target, GLsizei n, GLuint *out) {
    int supported = target == GL_TEXTURE_2D || target == GL_TEXTURE_CUBE_MAP || target == GL_TEXTURE_3D || target == GL_TEXTURE_2D_ARRAY || target == GL_TEXTURE_BUFFER;
    int unimpl = target == 0x0de0 /* 1D */ || target == 0x8c18 /* 1D_ARRAY */ || target == 0x84f5 /* RECTANGLE */ ||
                 target == 0x9009 /* CUBE_MAP_ARRAY */ || target == 0x9100 /* 2D_MULTISAMPLE */ || target == 0x9102 /* 2D_MULTISAMPLE_ARRAY */;
    if (!supported && !unimpl) { gl_error(GL_INVALID_ENUM); return; }
    if (!GEN_OK(n,out)) return;
    if (unimpl) { RED1("glCreateTextures target %#x not implemented", target); return; }
    for (GLsizei i = 0; i < n; i++) {
        out[i] = tex_new();
        if (out[i]) tex_init_params(tex_of(out[i]), target);
    }
}
GLB(glDeleteTextures, void, GLsizei n, const GLuint *t) {
    if (!DEL_OK(n,t)) return;
    // OpenGL §5.1.2–3 / §9.2.3: unbind from current context's texture units and detach from currently bound draw/read FBOs;
    // other shared contexts and unbound FBOs retain the texture until replaced or destroyed.
    for (GLsizei i = 0; i < n; i++) {
        tex_t *x = tex_of(t[i]); if (!x) continue;
        g_texs[t[i]] = NULL; name_release(NAME_TAB(g_texs, g_ntexs, g_captexs), t[i]);
        for (int u = 0; u < NUNITS; u++) {
            if (S.units[u].t2d.obj == x) tex_bind_set(&S.units[u].t2d, 0, NULL);
            if (S.units[u].tcube.obj == x) tex_bind_set(&S.units[u].tcube, 0, NULL);
            if (S.units[u].t3d.obj == x) tex_bind_set(&S.units[u].t3d, 0, NULL);
            if (S.units[u].t2da.obj == x) tex_bind_set(&S.units[u].t2da, 0, NULL);
            if (S.units[u].tbuf.obj == x) tex_bind_set(&S.units[u].tbuf, 0, NULL);
        }
        if (S.fb) fb_detach_obj(S.fb, 1, x);
        if (S.read_fb && S.read_fb != S.fb) fb_detach_obj(S.read_fb, 1, x);
        tex_release(x);
    }
}
GL(glActiveTexture, void, GLenum u) { if (u >= GL_TEXTURE0 && u < GL_TEXTURE0 + NUNITS) S.unit = u - GL_TEXTURE0; else gl_error(GL_INVALID_ENUM); }   /*r70*/
GL(glBindTexture, void, GLenum target, GLuint t) {
    tex_bind_t *slot = target == GL_TEXTURE_2D || target == GL_TEXTURE_CUBE_MAP || target == GL_TEXTURE_3D || target == GL_TEXTURE_2D_ARRAY || target == GL_TEXTURE_BUFFER ? unit_slot(S.unit, target) : NULL;
    if (!slot) { gl_error(GL_INVALID_ENUM); RED1("texture target %#x not implemented", target); return; }   /* r70 */
    tex_t *x = tex_of(t);
    if (t && !x) {   // a name glGenTextures never gave: GL makes the texture on its first bind
        if (t > 1u << 20) { RED1("glBindTexture of name %u", t); return; }
        x = tex_at(t);
    }
    if (x && !x->target) tex_init_params(x, target);
    else if (x && x->target != target) { gl_error(GL_INVALID_OPERATION); return; }   /*r70*/
    tex_bind_set(slot, t, x);
}
// OpenGL 4.4 multi-bind: bind textures[0..count-1] to units first..first+count-1 by each texture's own target; NULL or 0 unbinds every target on that unit
GL(glBindTextures, void, GLuint first, GLsizei count, const GLuint *textures) {
    if (count < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (!RANGE_OK(first, count, NUNITS, GL_INVALID_OPERATION)) return;   /*r72: count=0,first=NUNITS es valido*/
    for (GLsizei i = 0; i < count; i++) {
        GLuint u = first + (GLuint)i, name = textures ? textures[i] : 0;
        if (!name) {
            tex_bind_set(&S.units[u].t2d, 0, NULL); tex_bind_set(&S.units[u].tcube, 0, NULL);
            tex_bind_set(&S.units[u].t3d, 0, NULL); tex_bind_set(&S.units[u].t2da, 0, NULL);
            tex_bind_set(&S.units[u].tbuf, 0, NULL);
            continue;
        }
        tex_t *x = tex_of(name);
        if (!x || !x->target) { gl_error(GL_INVALID_OPERATION); continue; }
        tex_bind_t *slot = unit_slot((int)u, x->target);
        if (!slot) { RED1("glBindTextures: texture target %#x not implemented", x->target); continue; }
        tex_bind_set(slot, name, x);
    }
}
static void tex_buffer_set(tex_t *t, GLenum internal_format, GLuint name, GLintptr off, GLsizeiptr size) {
    buf_t *b = buf_of(name);
    if (!t || (name && !b) || off < 0 || size < 0) { gl_error(GL_INVALID_OPERATION); return; }
    int f;
    switch (internal_format) {
        case GL_R32F: f = F_R32F; break;
        case GL_RG32F: f = F_RG32F; break;
        case GL_RGBA32F: f = F_RGBA32F; break;
        default: gl_error(GL_INVALID_ENUM); return;
    }
    texture_buffer_attach(t, b); t->fmt = f; t->ifmt = (GLint)internal_format; t->buf_off = (uint64_t)off; t->buf_size = (uint64_t)size; t->tex = nil;
}
GL(glTexBuffer, void, GLenum target, GLenum internal_format, GLuint name) {
    if (target != GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_ENUM); return; }
    tex_buffer_set(bound_tex(target), internal_format, name, 0, 0);
}
GL(glTextureBuffer, void, GLuint texture, GLenum internal_format, GLuint buffer) {
    tex_t *t = tex_of(texture);
    if (!t || t->target != GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_OPERATION); return; }
    tex_buffer_set(t, internal_format, buffer, 0, 0);
}
/* r64: glTexBufferRange (core 4.3) y glTextureBufferRange (DSA 4.5) no existían; la vista Metal lleva el offset. */
GL(glTexBufferRange, void, GLenum target, GLenum internal_format, GLuint name, GLintptr off, GLsizeiptr size) {
    if (target != GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_ENUM); return; }
    if (off < 0 || size < 0 || off % 256) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    tex_buffer_set(bound_tex(target), internal_format, name, off, size);
}
GL(glTextureBufferRange, void, GLuint texture, GLenum internal_format, GLuint buffer, GLintptr off, GLsizeiptr size) {
    tex_t *t = tex_of(texture);
    if (!t || t->target != GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_OPERATION); return; }
    if (off < 0 || size < 0 || off % 256) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    tex_buffer_set(t, internal_format, buffer, off, size);
}
// A sampling parameter (samp_p) from glTexParameter* or glSamplerParameter*; v: the value as floats (four for the border colour). 0 for a parameter that is not one of them
static int samp_param(samp_p *s, GLenum p, const float *v) {
    float f = v[0]; GLint i = (GLint)f;
    /*r71: valores invalidos se guardaban y llegaban al sampler Metal/getter*/
    if ((p == GL_TEXTURE_MIN_FILTER && !(i == GL_NEAREST || i == GL_LINEAR || (i >= 0x2700 && i <= 0x2703))) ||
        (p == GL_TEXTURE_MAG_FILTER && i != GL_NEAREST && i != GL_LINEAR) ||
        ((p == GL_TEXTURE_WRAP_S || p == GL_TEXTURE_WRAP_T || p == GL_TEXTURE_WRAP_R) &&
         !(i == GL_REPEAT || i == GL_CLAMP_TO_EDGE || i == 0x812d || i == 0x8742 || i == GL_MIRRORED_REPEAT)) ||
        (p == GL_TEXTURE_COMPARE_MODE && i != 0 && i != 0x884e)) { gl_error_at(GL_INVALID_ENUM, "glTexParameter"); return 1; }
    if (p == GL_TEXTURE_MAX_ANISOTROPY && !(f >= 1)) { gl_error_at(GL_INVALID_VALUE, "glTexParameter"); return 1; }   /*r71*/
    switch (p) {
        case GL_TEXTURE_MIN_FILTER: s->minf = i; return 1; case GL_TEXTURE_MAG_FILTER: s->magf = i; return 1;
        case GL_TEXTURE_WRAP_S: s->ws = i; return 1; case GL_TEXTURE_WRAP_T: s->wt = i; return 1; case GL_TEXTURE_WRAP_R: s->wr = i; return 1;
        case GL_TEXTURE_MAX_ANISOTROPY: s->aniso = f; return 1;
        case GL_TEXTURE_COMPARE_MODE: s->cmode = i != 0; return 1;   // COMPARE_REF_TO_TEXTURE or NONE
        case GL_TEXTURE_COMPARE_FUNC:   /* r57: unchecked, cfunc-GL_NEVER reached MTLSamplerDescriptor raw (glDepthFunc/glStencilFunc already guard the same range) */
            if (i < GL_NEVER || i > GL_NEVER + 7) { gl_error_at(GL_INVALID_ENUM, "glTexParameter"); return 1; }
            s->cfunc = i; return 1;
        case GL_TEXTURE_LOD_BIAS: s->lodbias = f; return 1;   // LÖVE sets −(mipmap sharpness), 0 by default; DOOM 3 0.5 on some images
        case GL_TEXTURE_MIN_LOD: s->minlod = f; return 1; case GL_TEXTURE_MAX_LOD: s->maxlod = f; return 1;
        case GL_TEXTURE_BORDER_COLOR: memcpy(s->border, v, sizeof s->border); return 1;
    }
    return 0;
}
static int swz_ok(GLint s) { return s == GL_RED || s == GL_GREEN || s == GL_BLUE || s == GL_ALPHA || s == 0 || s == 1; }   /*r73*/
static void tex_set_swz(tex_t *t, int c, GLint s) {   // fixed once the texture is made (tex_make)
    if (t->made && t->swz[c] != s) RED1("texture swizzle changed after the texture was made: ignored");
    t->swz[c] = s;
}
// glTexParameter* / glTextureParameter*: v as floats, from an integer or a float call alike (GL converts between them the same way)
static void tex_param_obj(tex_t *t, GLenum p, const float *v) {
    if (!t) return;
    GLint i = (GLint)v[0];
    if (samp_param(&t->sp, p, v)) { t->smp_dirty = 1; return; }
    switch (p) {
        case GL_TEXTURE_MAX_LEVEL: if (i < 0) { gl_error(GL_INVALID_VALUE); break; } t->maxlv = i; t->smp_dirty = 1; break;   /*r71*/
        case 0x813c: if (i < 0) gl_error(GL_INVALID_VALUE); break;   /*r73*/
        case GL_GENERATE_MIPMAP: t->gen_mip = i != 0; break;
        case GL_TEXTURE_SWIZZLE_R: case GL_TEXTURE_SWIZZLE_R + 1: case GL_TEXTURE_SWIZZLE_R + 2: case GL_TEXTURE_SWIZZLE_A:
            if (!swz_ok(i)) { gl_error(GL_INVALID_ENUM); break; }   /*r71*/
            tex_set_swz(t, p - GL_TEXTURE_SWIZZLE_R, i); break;
        default: if (p != 0x884b && p != 0x8a48 && p != 0x912f && p != 0x82df) gl_error(GL_INVALID_ENUM); RED1("glTexParameter(%#x) not implemented", p); break;   /*r71: depth-mode/srgb-decode/immutable validos no impl.*/
    }
}
static void tex_param_fv_obj(tex_t *t, GLenum p, const GLfloat *v) {
    if (!t) return;
    if (p == GL_TEXTURE_SWIZZLE_RGBA) { for (int c = 0; c < 4; c++) if (!(v[c] >= 0 && v[c] <= 0x1908) || !swz_ok((GLint)v[c])) { gl_error(GL_INVALID_ENUM); return; } for (int c = 0; c < 4; c++) tex_set_swz(t, c, (GLint)v[c]); return; }   /*r73*/
    float f[4] = {v[0]}; if (p == GL_TEXTURE_BORDER_COLOR) memcpy(f, v, sizeof f); tex_param_obj(t, p, f);
}
GL(glTexParameteri, void, GLenum target, GLenum p, GLint v) { float f[4] = {(float)v}; tex_param_obj(bound_tex(target), p, f); }
GL(glTexParameterf, void, GLenum target, GLenum p, GLfloat v) { float f[4] = {v}; tex_param_obj(bound_tex(target), p, f); }
GL(glTexParameterfv, void, GLenum target, GLenum p, const GLfloat *v) { if (!v) { gl_error(GL_INVALID_VALUE); return; } tex_param_fv_obj(bound_tex(target), p, v); }   /*r71*/
GL(glTexParameteriv, void, GLenum target, GLenum p, const GLint *v) { if (!v) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (p == GL_TEXTURE_SWIZZLE_RGBA) { tex_t *t = bound_tex(target); for (int c = 0; c < 4; c++) if (!swz_ok(v[c])) { gl_error(GL_INVALID_ENUM); return; } if (t) for (int c = 0; c < 4; c++) tex_set_swz(t, c, v[c]); return; }   /*r73*/
    float f[4] = {(float)v[0]};
    if (p == GL_TEXTURE_BORDER_COLOR) for (int c = 0; c < 4; c++) f[c] = (float)((double)v[c] / 2147483647.0);
    tex_param_obj(bound_tex(target), p, f);
}
GL(glTextureParameteri, void, GLuint name, GLenum p, GLint v) {
    tex_t *t = tex_of(name);
    if (!t || !t->target || t->target == GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_OPERATION); return; }
    float f[4] = {(float)v}; tex_param_obj(t, p, f);
}
GL(glTextureParameterf, void, GLuint name, GLenum p, GLfloat v) {
    tex_t *t = tex_of(name);
    if (!t || !t->target || t->target == GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_OPERATION); return; }
    float f[4] = {v}; tex_param_obj(t, p, f);
}
GL(glTextureParameterfv, void, GLuint name, GLenum p, const GLfloat *v) {
    tex_t *t = tex_of(name);
    if (!t || !t->target || t->target == GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_OPERATION); return; }
    if (!OUT_OK(v)) return;   /*r73*/
    tex_param_fv_obj(t, p, v);
}

// ---------- Sampler objects ----------
GL(glGenSamplers, void, GLsizei n, GLuint *out) {
    if (!GEN_OK(n,out)) return;
    for (GLsizei i = 0; i < n; i++) out[i] = so_new();
}
GL(glCreateSamplers, void, GLsizei n, GLuint *out) { if (!GEN_OK(n,out)) return; for (GLsizei i = 0; i < n; i++) out[i] = so_new(); }   /* r64 */
GL(glDeleteSamplers, void, GLsizei n, const GLuint *s) {   // OpenGL §5.1.2–3: unbind from current context; other shared contexts retain the sampler until unbound
    if (!DEL_OK(n,s)) return;
    for (GLsizei i = 0; i < n; i++) {
        so_t *x = so_of(s[i]); if (!x) continue;
        g_sos[s[i]] = NULL; name_release(NAME_TAB(g_sos, g_nsos, g_capsos), s[i]);
        for (int u = 0; u < NUNITS; u++)
            if (S.units[u].samp.obj == x) so_bind_set(&S.units[u].samp, 0, NULL);
        so_release(x);
    }
}
GL(glIsSampler, uint32_t, GLuint s) { return so_of(s) != NULL; }
GL(glBindSampler, void, GLuint unit, GLuint s) {
    if (unit >= NUNITS) { gl_error(GL_INVALID_VALUE); RED1("glBindSampler on unit %u: the layer has %d", unit, NUNITS); return; }   /* r70 */
    so_t *o = so_of(s);
    if (s && !o) { gl_error(GL_INVALID_OPERATION); RED1("glBindSampler of sampler %u, which glGenSamplers did not give", s); return; }
    so_bind_set(&S.units[unit].samp, s, o);
}
GL(glBindSamplers, void, GLuint first, GLsizei n, const GLuint *samplers) {
    if (n < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (!RANGE_OK(first, n, NUNITS, GL_INVALID_OPERATION)) return;   /*r72*/
    for (GLsizei i = 0; i < n; i++) h_glBindSampler(first + (GLuint)i, samplers ? samplers[i] : 0);
}
static void so_param(GLuint s, GLenum p, const float *v) {
    so_t *o = so_of(s);
    if (!o) { gl_error(GL_INVALID_OPERATION); RED1("glSamplerParameter on sampler %u, which glGenSamplers did not give", s); return; }   /*r71*/
    if (!samp_param(&o->sp, p, v)) { gl_error(GL_INVALID_ENUM); RED1("glSamplerParameter(%#x) not implemented", p); }   /*r71*/
}
GL(glSamplerParameteri, void, GLuint s, GLenum p, GLint v) { float f[4] = {(float)v}; so_param(s, p, f); }
GL(glSamplerParameterf, void, GLuint s, GLenum p, GLfloat v) { float f[4] = {v}; so_param(s, p, f); }
GL(glSamplerParameterfv, void, GLuint s, GLenum p, const GLfloat *v) { if (!v) { gl_error(GL_INVALID_VALUE); return; } float f[4] = {v[0]};   /*r71*/ if (p == GL_TEXTURE_BORDER_COLOR) memcpy(f, v, sizeof f); so_param(s, p, f); }
GL(glSamplerParameteriv, void, GLuint s, GLenum p, const GLint *v) {
    if (!v) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    float f[4] = {(float)v[0]};
    if (p == GL_TEXTURE_BORDER_COLOR) for (int c = 0; c < 4; c++) f[c] = (float)((double)v[c] / 2147483647.0);
    so_param(s, p, f);
}
/* r65: parámetros enteros sin normalizar (core 3.0) y TODOS los
 * getters de textura/sampler ausentes con los setters servidos: el
 * guest que lee de vuelta su estado saltaba a nulo. El borde Iiv/Iuiv
 * es entero crudo (para texturas enteras), no normalizado. */
static void samp_param_i(samp_p *sp, GLenum p, const int32_t *v, int unsig) {
    if (p == GL_TEXTURE_BORDER_COLOR) {
        for (int c = 0; c < 4; c++) sp->border[c] = unsig ? (float)((double)(uint32_t)v[c] / 4294967295.0)
                                                          : (float)(((double)v[c] + 2147483648.0) / 4294967295.0);
        return;
    }
    float f[4] = {(float)v[0]};
    if (!samp_param(sp, p, f)) { if (p < 0x8e42 || p > 0x8e46) { if (p != 0x813c && p != 0x813d && p != 0x8191 && p != 0x884b && p != 0x8a48 && p != 0x912f && p != 0x82df) gl_error(GL_INVALID_ENUM); } RED1("glSampler/TexParameterI(%#x) not implemented", p); }   /*r73*/
}
GL(glTexParameterIiv, void, GLenum target, GLenum p, const GLint *v) {
    tex_t *t = bound_tex(target); if (!OUT_OK(v)) return; if (t) { samp_param_i(&t->sp, p, v, 0); t->smp_dirty = 1; }   /*r73*/
}
GL(glTexParameterIuiv, void, GLenum target, GLenum p, const GLuint *v) {
    tex_t *t = bound_tex(target); if (!OUT_OK(v)) return; if (t) { samp_param_i(&t->sp, p, (const int32_t *)v, 1); t->smp_dirty = 1; }   /*r73*/
}
GL(glTextureParameterIiv, void, GLuint name, GLenum p, const GLint *v) {
    tex_t *t = tex_of(name);
    if (!t || !t->target) { gl_error(GL_INVALID_OPERATION); return; }
    if (OUT_OK(v)) { samp_param_i(&t->sp, p, v, 0); t->smp_dirty = 1; }   /*r73*/
}
GL(glTextureParameterIuiv, void, GLuint name, GLenum p, const GLuint *v) {
    tex_t *t = tex_of(name);
    if (!t || !t->target) { gl_error(GL_INVALID_OPERATION); return; }
    if (OUT_OK(v)) { samp_param_i(&t->sp, p, (const int32_t *)v, 1); t->smp_dirty = 1; }   /*r73*/
}
GL(glSamplerParameterIiv, void, GLuint s, GLenum p, const GLint *v) {
    so_t *o = so_of(s); if (!o) { gl_error(GL_INVALID_OPERATION); return; }
    if (OUT_OK(v)) samp_param_i(&o->sp, p, v, 0);   /*r73*/
}
GL(glSamplerParameterIuiv, void, GLuint s, GLenum p, const GLuint *v) {
    so_t *o = so_of(s); if (!o) { gl_error(GL_INVALID_OPERATION); return; }
    if (OUT_OK(v)) samp_param_i(&o->sp, p, (const int32_t *)v, 1);   /*r73*/
}
GL(glTextureParameteriv, void, GLuint name, GLenum p, const GLint *v) {
    tex_t *t = tex_of(name);
    if (!t || !t->target) { gl_error(GL_INVALID_OPERATION); return; }
    if (!OUT_OK(v)) return;   /*r73*/
    if (p == GL_TEXTURE_SWIZZLE_RGBA) { for (int c = 0; c < 4; c++) if (!swz_ok(v[c])) { gl_error(GL_INVALID_ENUM); return; } for (int c = 0; c < 4; c++) tex_set_swz(t, c, v[c]); return; }   /*r73*/
    float f[4] = {(float)v[0]};
    if (p == GL_TEXTURE_BORDER_COLOR) for (int c = 0; c < 4; c++) f[c] = (float)((double)v[c] / 2147483647.0);
    tex_param_obj(t, p, f);
}
static int samp_get(const samp_p *sp, GLenum p, float *f) {
    switch (p) {
        case GL_TEXTURE_MIN_FILTER: *f = (float)sp->minf; return 1;
        case GL_TEXTURE_MAG_FILTER: *f = (float)sp->magf; return 1;
        case GL_TEXTURE_WRAP_S: *f = (float)sp->ws; return 1;
        case GL_TEXTURE_WRAP_T: *f = (float)sp->wt; return 1;
        case GL_TEXTURE_WRAP_R: *f = (float)sp->wr; return 1;
        case GL_TEXTURE_MAX_ANISOTROPY: *f = sp->aniso; return 1;
        case GL_TEXTURE_COMPARE_MODE: *f = sp->cmode ? (float)0x884e : (float)0; return 1;
        case GL_TEXTURE_COMPARE_FUNC: *f = (float)sp->cfunc; return 1;
        case GL_TEXTURE_LOD_BIAS: *f = sp->lodbias; return 1;
        case GL_TEXTURE_MIN_LOD: *f = sp->minlod; return 1;
        case GL_TEXTURE_MAX_LOD: *f = sp->maxlod; return 1;
        case GL_TEXTURE_BORDER_COLOR: memcpy(f, sp->border, 16); return 1;
    }
    return 0;
}
static void tex_get(tex_t *t, GLenum p, float *f, int *ok) {
    *ok = 0;
    if (!t) return;
    if (samp_get(&t->sp, p, f)) { *ok = 1; return; }
    switch (p) {
        case GL_TEXTURE_MAX_LEVEL: f[0] = (float)t->maxlv; *ok = 1; return;
        case 0x813c: f[0] = 0; *ok = 1; return;   // BASE_LEVEL
        case GL_TEXTURE_SWIZZLE_R: case GL_TEXTURE_SWIZZLE_R + 1: case GL_TEXTURE_SWIZZLE_R + 2: case GL_TEXTURE_SWIZZLE_A:
            f[0] = (float)t->swz[p - GL_TEXTURE_SWIZZLE_R]; *ok = 1; return;
        case GL_TEXTURE_SWIZZLE_RGBA:
            for (int c = 0; c < 4; c++) f[c] = (float)t->swz[c];
            *ok = 1; return;
    }
}
#define TEXGET(name, type, cast) GL(name, void, GLenum target, GLenum p, type *v) { \
    if (!OUT_OK(v)) return; float f[4] = {0}; int ok; tex_get(bound_tex(target), p, f, &ok); \
    if (!ok) { RED1(#name "(%#x) not implemented", p); gl_error(GL_INVALID_ENUM); return; } \
    int n = p == GL_TEXTURE_BORDER_COLOR || p == GL_TEXTURE_SWIZZLE_RGBA ? 4 : 1; \
    for (int c = 0; c < n; c++) v[c] = (cast)f[c]; }
TEXGET(glGetTexParameterfv, GLfloat, GLfloat)
TEXGET(glGetTexParameteriv, GLint, GLint)
TEXGET(glGetTexParameterIiv, GLint, GLint)
TEXGET(glGetTexParameterIuiv, GLuint, GLuint)
#define TGETN(name, type, cast) GL(name, void, GLuint tn, GLenum p, type *v) { \
    if (!OUT_OK(v)) return; float f[4] = {0}; int ok; tex_get(tex_of(tn), p, f, &ok); \
    if (!ok) { RED1(#name "(%#x) not implemented", p); gl_error(GL_INVALID_ENUM); return; } \
    int n = p == GL_TEXTURE_BORDER_COLOR || p == GL_TEXTURE_SWIZZLE_RGBA ? 4 : 1; \
    for (int c = 0; c < n; c++) v[c] = (cast)f[c]; }
TGETN(glGetTextureParameterfv, GLfloat, GLfloat)
TGETN(glGetTextureParameteriv, GLint, GLint)
TGETN(glGetTextureParameterIiv, GLint, GLint)
TGETN(glGetTextureParameterIuiv, GLuint, GLuint)
#define SGET(name, type, cast) GL(name, void, GLuint s, GLenum p, type *v) { \
    if (!OUT_OK(v)) return; so_t *o = so_of(s); float f[4] = {0}; \
    if (!o || !samp_get(&o->sp, p, f)) { gl_error(o ? GL_INVALID_ENUM : GL_INVALID_OPERATION); return; } \
    int n = p == GL_TEXTURE_BORDER_COLOR ? 4 : 1; \
    for (int c = 0; c < n; c++) v[c] = (cast)f[c]; }
SGET(glGetSamplerParameterfv, GLfloat, GLfloat)
SGET(glGetSamplerParameteriv, GLint, GLint)
SGET(glGetSamplerParameterIiv, GLint, GLint)
SGET(glGetSamplerParameterIuiv, GLuint, GLuint)
// The conversion of data given in format and type into a texture's own format f (glTexSubImage2D, glTextureSubImage2D, glTexSubImage3D)
static int sub_cv(int f, GLenum format, GLenum type) {
    if (type == GL_UNSIGNED_BYTE && (((f == F_RGBA8 || f == F_SRGBA8) && format == GL_BGRA) || (f == F_BGRA8 && format == GL_RGBA)))
        return CV_SWAP_RB;
    if (f != F_RGBA8) return CV_COPY;
    return type == GL_UNSIGNED_SHORT_5_6_5 ? CV_565 : type == GL_UNSIGNED_SHORT_4_4_4_4 ? CV_4444 : type == GL_UNSIGNED_SHORT_5_5_5_1 ? CV_5551 :
           format == GL_RGB ? CV_RGB8 : format == GL_COLOR_INDEX ? CV_INDEX : CV_COPY;
}
// With GL_PIXEL_UNPACK_BUFFER bound, an upload's pointer is a byte offset into it.
static int unpack_resolve(const void *p, size_t need, const void **out) {
    if (!S.unpack_buf.obj) { *out = p; return 1; }
    buf_t *b = S.unpack_buf.obj;
    uintptr_t off = (uintptr_t)p;
    if (!b->mb || off > b->size || need > b->size - off) {
        RED1("texture upload from pixel unpack buffer %u at %#lx (+%zu > %zu): outside it",
             S.unpack_buf.name, (unsigned long)off, need, b->size);
        gl_error(GL_INVALID_OPERATION);
        return 0;
    }
    *out = (const uint8_t *)b->mb.contents + off;
    return 1;
}
static void tex_generate_mipmap(tex_t *t);
// glTexImage2D, glTexSubImage2D and glTextureSubImage2D take nine arguments, the last on the stack, which the big-stack entry does not carry: they pack them here, on the game's stack, and enter there
typedef struct { GLenum target; GLint level, ifmt, x, y; GLsizei w, h; GLenum format, type; const void *pixels; GLsizei size; int sub, compressed, dsa; GLuint tex_name; } teximg_args;
static void teximg_impl(const teximg_args *a) __attribute__((used));
BIGSTUB(teximg_impl);
static void teximg_impl(const teximg_args *a) {
    @autoreleasepool {
        if (a->sub) {
            tex_t *t = a->dsa ? tex_of(a->tex_name) : bound_tex(a->target);
            int face = !a->dsa && a->target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && a->target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z ? (int)(a->target - GL_TEXTURE_CUBE_MAP_POSITIVE_X) : 0;
            if (a->dsa) {
                if (!t || (a->dims == 2 && t->target != GL_TEXTURE_2D) || (a->dims == 3 && t->target != GL_TEXTURE_2D_ARRAY)) { gl_error(GL_INVALID_OPERATION); return; }   /* r66: DSA comprimida 3D/array */
                if (a->level < 0 || a->level >= MAXLV || a->x < 0 || a->y < 0 || a->w < 0 || a->h < 0) { gl_error(GL_INVALID_VALUE); return; }
                level_t *l = &t->pend[0][a->level];
                int have = t->slevels ? a->level < t->slevels : (t->defined >> a->level & 1) || l->w || (t->made && a->level < t->levels);
                if (t->fmt < 0 || !have || g_fmt[t->fmt].kind == K_BLOCK) { gl_error(GL_INVALID_OPERATION); return; }
                uint32_t lw = umax(1, t->w >> a->level), lh = umax(1, t->h >> a->level);
                if ((uint64_t)a->x + (uint64_t)a->w > lw || (uint64_t)a->y + (uint64_t)a->h > lh) { gl_error(GL_INVALID_VALUE); return; }
                if (!a->w || !a->h) return;
            } else {
                /* r41: la entrada solo acotaba x/y >= 0 y w/h; un x cercano a
                 * INT_MAX desbordaba a->x + a->w en int en el parche pendiente
                 * (envolviendo a negativo, pasaba la comparación) y el memcpy
                 * escribía a un offset absurdo, o tex_write recibía un origen
                 * fuera de la textura (excepción Metal). Como la vía DSA:
                 * offset+tamaño en 64 bits contra el nivel. */
                if (!t || t->fmt < 0 || a->level < 0 || a->level >= MAXLV || a->x < 0 || a->y < 0 || a->w <= 0 || a->h <= 0) return;
                if ((uint64_t)a->x + (uint64_t)a->w > umax(1, t->w >> a->level) ||
                    (uint64_t)a->y + (uint64_t)a->h > umax(1, t->h >> a->level)) { gl_error(GL_INVALID_VALUE); return; }
            }
            int f = t->fmt, cv = sub_cv(f, a->format, a->type);   // the data is converted to the texture's format
            const void *src = a->pixels;
            size_t need = unpack_layout(a->w, a->h, a->format, a->type, f, cv, NULL, NULL, NULL);
            if (!unpack_resolve(a->pixels, need, &src)) return;
            size_t pitch; void *conv = pixels_convert(src, a->w, a->h, a->format, a->type, f, cv, &pitch);
            if (!t->made) {   // into a level not made yet: patch the pending copy
                level_t *l = &t->pend[face][a->level < MAXLV ? a->level : 0];
                if (l->data && a->x + a->w <= (GLint)l->w && a->y + a->h <= (GLint)l->h && g_fmt[f].kind != K_BLOCK)
                    for (GLsizei r = 0; r < a->h; r++) memcpy((uint8_t *)l->data + (a->y + r) * l->pitch + (size_t)a->x * g_fmt[f].bytes, (uint8_t *)conv + r * pitch, (size_t)a->w * g_fmt[f].bytes);
                else tex_make(t, 0);
            }
            if (t->made && t->tex && a->level < t->levels) tex_write(t, face, a->level, a->x, a->y, 0, a->w, a->h, conv, pitch);
            free(conv);
            if (t->gen_mip && a->level == 0 && g_fmt[f].kind == K_COL) tex_generate_mipmap(t);
            return;
        }
        int cv, f = fmt_pick(a->ifmt, a->format, a->type, &cv);
        if (f < 0) { static GLint seen[16]; static int n; int k = 0; for (int i = 0; i < n; i++) k |= seen[i] == a->ifmt; if (!k && n < 16) { seen[n++] = a->ifmt; GLOG("[RED] texture internal format %#x (format %#x, type %#x) not mapped", a->ifmt, a->format, a->type); } return; }
        const void *src = a->pixels;
        if (a->compressed) {
            size_t need = fmt_pitch(f, a->w) * fmt_rows(f, a->h);
            if (g_fmt[f].kind != K_BLOCK || (size_t)a->size < need) { RED1("glCompressedTexImage2D: %d bytes for %dx%d %s (%zu expected)", a->size, a->w, a->h, g_fmt[f].name, need); return; }
            if (!unpack_resolve(a->pixels, need, &src)) return;
        } else if (cv != CV_NONE) {
            size_t need = unpack_layout(a->w, a->h, a->format, a->type, f, cv, NULL, NULL, NULL);
            if (!unpack_resolve(a->pixels, need, &src)) return;
        }
        if (cv == CV_NONE && (src || S.unpack_buf.obj)) { RED1("texture data of format %#x type %#x into %s not converted (zeros)", a->format, a->type, g_fmt[f].name); }
        if (cv == CV_INDEX && !S.color_table) RED1("colour-index texture data with GL_COLOR_TABLE disabled");
        size_t pitch; void *conv;
        if (a->compressed) conv = pixels_convert(src, a->w, a->h, 0, 0, f, CV_COPY, &pitch);
        else conv = pixels_convert(cv == CV_NONE ? NULL : src, a->w, a->h, a->format, a->type, f, cv, &pitch);
        tex_t *t = a->dsa ? tex_of(a->tex_name) : tex_image_bound(a->target);
        tex_image(t, a->target, a->level, a->ifmt, f, a->w, a->h, 1, src || a->compressed ? conv : (free(conv), (void *)NULL), pitch);
        if (t && t->gen_mip && a->level == 0 && (src || a->compressed) && g_fmt[f].kind == K_COL) tex_generate_mipmap(t);
    }
}
GL_SPLIT_STACK(glTexImage2D, void, 8, GLenum target, GLint level, GLint ifmt, GLsizei w, GLsizei h, GLint border, GLenum format, GLenum type, const void *pixels) {
    // Reject invalid dimensions before converting pixels or reserving storage.
    if (level < 0 || level >= MAXLV || border || w < 0 || h < 0 || (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level) ||
        (target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z && w != h)) { gl_error(GL_INVALID_VALUE); return; }   /*r71: border/cubo no cuadrado se aceptaban*/
    teximg_args a = {target, level, ifmt, 0, 0, w, h, format, type, pixels, 0, 0, 0, 0, 0}; ((void (*)(const teximg_args *))(const void *)teximg_impl_bs)(&a);
}
// EXT direct state access initializes a texture name for the given target without changing any unit's binding.
// The guest passes type and pixels in separate eight-byte stack slots.
GL_SPLIT_STACK(glTextureImage2DEXT, void, 16, GLuint name, GLenum target, GLint level, GLint ifmt, GLsizei w, GLsizei h, GLint border, GLenum format, uint64_t type, const void *pixels) {
    GLenum object_target = tex_image_cube_face(target) ? GL_TEXTURE_CUBE_MAP : target;
    if (target != GL_TEXTURE_2D && !tex_image_cube_face(target)) { gl_error(GL_INVALID_ENUM); return; }
    if (!name || name > 1u << 20) { gl_error(GL_INVALID_OPERATION); return; }
    tex_t *t = tex_of(name);
    if (!t) t = tex_at(name);
    if (!t) return;   /* r43: tabla llena (name_at ya registró GL_OUT_OF_MEMORY) */
    if (!t->target) tex_init_params(t, object_target);
    if (t->target != object_target || t->slevels) { gl_error(GL_INVALID_OPERATION); return; }
    if (level < 0 || level >= MAXLV || border || w < 0 || h < 0 || (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level) ||
        (object_target == GL_TEXTURE_CUBE_MAP && w != h)) { gl_error(GL_INVALID_VALUE); return; }
    teximg_args a = {.target = target, .level = level, .ifmt = ifmt, .w = w, .h = h, .format = format, .type = (GLenum)type, .pixels = pixels, .dsa = 1, .tex_name = name};
    ((void (*)(const teximg_args *))(const void *)teximg_impl_bs)(&a);
}
GL_SPLIT_STACK(glTexSubImage2D, void, 8, GLenum target, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLenum type, const void *pixels) {
    /* Sin esta cota (glTexImage2D sí la tenía) pixels_convert asignaba dp·rows
     * con w/h guest hasta INT_MAX: el producto envolvía y la conversión
     * escribía fuera del buffer. x/y negativos llegaban a replaceRegion. */
    if (level < 0 || level >= MAXLV || x < 0 || y < 0 || w < 0 || h < 0 || (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level)) { gl_error(GL_INVALID_VALUE); return; }
    teximg_args a = {target, level, 0, x, y, w, h, format, type, pixels, 0, 1, 0, 0, 0}; ((void (*)(const teximg_args *))(const void *)teximg_impl_bs)(&a);
}
GL_SPLIT_STACK(glTextureSubImage2D, void, 8, GLuint name, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLenum type, const void *pixels) {
    /* La DSA no validaba nada (la no-DSA sí desde R3): dimensiones guest
     * absurdas llegaban a pixels_convert/tex_write. */
    if (level < 0 || level >= MAXLV || x < 0 || y < 0 || w < 0 || h < 0 || (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level)) { gl_error(GL_INVALID_VALUE); return; }
    teximg_args a = {.level = level, .x = x, .y = y, .w = w, .h = h, .format = format, .type = type, .pixels = pixels, .sub = 1, .dsa = 1, .tex_name = name};
    ((void (*)(const teximg_args *))(const void *)teximg_impl_bs)(&a);
}
GL(glCompressedTexImage2D, void, GLenum target, GLint level, GLenum ifmt, GLsizei w, GLsizei h, GLint border, GLsizei size, const void *data) {
    if (level < 0 || level >= MAXLV || border || w < 0 || h < 0 || size < 0 || (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level)) { gl_error(GL_INVALID_VALUE); return; }
    teximg_args a = {target, level, (GLint)ifmt, 0, 0, w, h, 0, 0, data, size, 0, 1, 0, 0}; ((void (*)(const teximg_args *))(const void *)teximg_impl_bs)(&a);
}
// glTexStorage2D / 3D and glTextureStorage2D: the format, the size and the level count, before any data (LÖVE makes every texture so, the mipmapped ones with all their levels,
// which glGenerateMipmap fills). The Metal texture is made at its first upload, attachment or sampling, as one glTexImage2D gives (tex_make: shared, or private for a render target)
static uint32_t tex_max_levels(uint32_t w, uint32_t h, uint32_t d) {
    uint32_t lv = 1;
    for (uint32_t m = umax(umax(w, h), d); m > 1; m >>= 1) lv++;
    return lv;
}
static int tex_unsized_ifmt(GLenum ifmt) {
    switch (ifmt) {
        case 1: case 2: case 3: case 4:
        case GL_RED: case GL_RG: case GL_RGB: case GL_RGBA: case GL_BGRA:
        case GL_LUMINANCE: case GL_ALPHA: case GL_LUMINANCE_ALPHA:
        case GL_DEPTH_COMPONENT: case GL_DEPTH_STENCIL: return 1;
    }
    return 0;
}
static void tex_storage_set(tex_t *t, GLsizei levels, GLenum ifmt, int f, GLsizei w, GLsizei h, GLsizei d) {
    if (t->made || t->defined) tex_drop(t);
    t->fmt = f; t->ifmt = ifmt; t->w = w; t->h = h; t->d = d; t->slevels = levels; t->smp_dirty = 1;
}
static void tex_storage(GLenum target, GLsizei levels, GLenum ifmt, GLsizei w, GLsizei h, GLsizei d) {
    tex_t *t = bound_tex(target);
    int cv, f = fmt_pick((GLint)ifmt, 0, 0, &cv);
    if (!t) { gl_error(GL_INVALID_OPERATION); return; }   /*r71*/
    if (t->slevels) { gl_error(GL_INVALID_OPERATION); return; }   /*r71: storage inmutable se redefinia*/
    if (tex_unsized_ifmt(ifmt)) { gl_error(GL_INVALID_ENUM); return; }   /*r71: gemelo DSA si*/
    if (levels <= 0 || w <= 0 || h <= 0 || d <= 0 || w > 16384 || h > 16384 || d > 2048 ||
        (target == GL_TEXTURE_CUBE_MAP && w != h) ||
        (uint32_t)levels > tex_max_levels((uint32_t)w, (uint32_t)h, (uint32_t)d)) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (f < 0) { RED1("glTexStorage(%#x, %d levels, %#x, %dx%dx%d) not implemented", target, levels, ifmt, w, h, d); return; }
    tex_storage_set(t, levels, ifmt, f, w, h, d);
}
GLB(glTextureStorage2D, void, GLuint name, GLsizei levels, GLenum ifmt, GLsizei w, GLsizei h) {
    tex_t *t = tex_of(name);
    if (!t || (t->target != GL_TEXTURE_2D && t->target != GL_TEXTURE_CUBE_MAP)) { gl_error(GL_INVALID_OPERATION); return; }
    if (levels < 1 || w < 1 || h < 1 || w > 16384 || h > 16384 || (t->target == GL_TEXTURE_CUBE_MAP && w != h)) { gl_error(GL_INVALID_VALUE); return; }
    if (t->slevels || (uint32_t)levels > tex_max_levels((uint32_t)w, (uint32_t)h, 1)) { gl_error(GL_INVALID_OPERATION); return; }
    if (tex_unsized_ifmt(ifmt)) { gl_error(GL_INVALID_ENUM); return; }
    int cv, f = fmt_pick((GLint)ifmt, 0, 0, &cv);
    if (f < 0) { RED1("glTextureStorage2D(%#x, %d levels, %#x, %dx%d) not implemented", t->target, levels, ifmt, w, h); return; }
    tex_storage_set(t, levels, ifmt, f, w, h, 1);
}
// One scalar of pixel-transfer data. Integer colour/depth components are normalized; stencil indices are integers. memcpy permits unaligned guest data.
static double pixel_scalar(const uint8_t *p, GLenum type, int normalized) {
    switch (type) {
        case GL_UNSIGNED_BYTE: return normalized ? *p / 255.0 : *p;
        case GL_BYTE: { int8_t v; memcpy(&v, p, 1); return normalized ? fmax(-1, v / 127.0) : v; }
        case GL_UNSIGNED_SHORT: { uint16_t v; memcpy(&v, p, 2); return normalized ? v / 65535.0 : v; }
        case GL_SHORT: { int16_t v; memcpy(&v, p, 2); return normalized ? fmax(-1, v / 32767.0) : v; }
        case GL_UNSIGNED_INT: { uint32_t v; memcpy(&v, p, 4); return normalized ? v / 4294967295.0 : v; }
        case GL_INT: { int32_t v; memcpy(&v, p, 4); return normalized ? fmax(-1, v / 2147483647.0) : v; }
        case GL_HALF_FLOAT: { _Float16 v; memcpy(&v, p, 2); return (double)v; }
        case GL_FLOAT: { float v; memcpy(&v, p, 4); return v; }
    }
    return 0;
}
static uint32_t pixel_unorm(double v, uint32_t max) { return (uint32_t)llround(fmax(0, fmin(1, v)) * max); }
// An unsigned floating component (R11F_G11F_B10F): five exponent bits, six or five fraction bits, including subnormal and non-finite values.
static uint32_t pixel_ufloat(double v, int bits) {
    if (isnan(v)) return (31u << bits) | 1;
    if (v <= 0) return 0;
    if (isinf(v)) return 31u << bits;
    int exp; double frac = frexp(v, &exp); exp += 14;
    if (exp <= 0) return (uint32_t)llrint(ldexp(v, bits + 14));
    uint32_t m = (uint32_t)llrint(ldexp(frac, bits + 1));
    if (m == 2u << bits) { m >>= 1; exp++; }
    return exp >= 31 ? 31u << bits : ((uint32_t)exp << bits) | (m - (1u << bits));
}
// Convert one pixel into the actual texture format. The caller handles any unpack state and provides room for a destination texel.
static GLenum convert_pixel(int f, GLenum format, GLenum type, const void *data, uint8_t *out) {
    int n;
    switch (format) {
        case GL_RED: case GL_GREEN: case GL_BLUE: case GL_ALPHA: case GL_DEPTH_COMPONENT: case GL_STENCIL_INDEX: n = 1; break;
        case GL_RG: case GL_DEPTH_STENCIL: n = 2; break;
        case GL_RGB: case 0x80e0 /* BGR */: n = 3; break;
        case GL_RGBA: case GL_BGRA: n = 4; break;
        default: return GL_INVALID_ENUM;
    }
    if ((g_fmt[f].kind == K_DEPTH) != (format == GL_DEPTH_COMPONENT) || (f == F_D32FS8) != (format == GL_DEPTH_STENCIL) ||
        (f == F_S8) != (format == GL_STENCIL_INDEX)) return GL_INVALID_OPERATION;
    int pk = packed_pixel_index(type), bytes = 0;
    if (pk >= 0) { if (n != packed_pixels[pk].n || format == GL_DEPTH_STENCIL) return GL_INVALID_OPERATION; }
    else {
        switch (type) {
            case GL_BYTE: case GL_UNSIGNED_BYTE: bytes = 1; break;
            case GL_SHORT: case GL_UNSIGNED_SHORT: case GL_HALF_FLOAT: bytes = 2; break;
            case GL_INT: case GL_UNSIGNED_INT: case GL_FLOAT: bytes = 4; break;
            case GL_UNSIGNED_INT_24_8: case 0x8dad /* FLOAT_32_UNSIGNED_INT_24_8_REV */: if (format != GL_DEPTH_STENCIL) return GL_INVALID_OPERATION; break;
            case GL_UNSIGNED_INT_10F_11F_11F_REV: case 0x8c3e /* UNSIGNED_INT_5_9_9_9_REV */: if (n != 3) return GL_INVALID_OPERATION; break;
            default: return GL_INVALID_ENUM;
        }
    }
    if (format == GL_DEPTH_STENCIL && type != GL_UNSIGNED_INT_24_8 && type != 0x8dad) return GL_INVALID_OPERATION;
    memset(out, 0, g_fmt[f].bytes); if (!data) return GL_NO_ERROR;
    double c[4] = {0, 0, 0, 1}; uint32_t stencil = 0;
    if (format == GL_DEPTH_STENCIL) {
        uint32_t v; memcpy(&v, data, 4);
        if (type == GL_UNSIGNED_INT_24_8) { c[0] = (v >> 8) / 16777215.0; stencil = v & 255; }
        else { float d; memcpy(&d, data, 4); c[0] = d; memcpy(&stencil, (const uint8_t *)data + 4, 4); stencil &= 255; }
    } else if (pk >= 0) {
        uint32_t v = 0; memcpy(&v, data, packed_pixels[pk].bytes); int off = packed_pixels[pk].rev ? 0 : packed_pixels[pk].bytes * 8;
        for (int i = 0; i < n; i++) { int b = packed_pixels[pk].bits[i]; if (!packed_pixels[pk].rev) off -= b; c[i] = (double)(v >> off & ((1u << b) - 1)) / ((1u << b) - 1); if (packed_pixels[pk].rev) off += b; }
    } else if (type == GL_UNSIGNED_INT_10F_11F_11F_REV || type == 0x8c3e) {
        uint32_t v; memcpy(&v, data, 4);
        if (type == 0x8c3e) for (int i = 0; i < 3; i++) c[i] = ldexp(v >> (i * 9) & 511, (int)(v >> 27) - 24);
        else for (int i = 0; i < 3; i++) { int b = i == 2 ? 10 : 11; uint16_t h = (uint16_t)((v >> (i * 11) & ((1u << b) - 1)) << (15 - b)); _Float16 a; memcpy(&a, &h, 2); c[i] = (double)a; }
    } else for (int i = 0; i < n; i++) c[i] = pixel_scalar((const uint8_t *)data + i * bytes, type, format != GL_STENCIL_INDEX);
    if (format == GL_STENCIL_INDEX) stencil = (uint32_t)(int64_t)c[0] & 255;
    if (format == GL_GREEN) { c[1] = c[0]; c[0] = 0; } else if (format == GL_BLUE) { c[2] = c[0]; c[0] = 0; }
    else if (format == GL_ALPHA) { c[3] = c[0]; c[0] = 0; }
    else if (format == GL_BGRA || format == 0x80e0) { double keep = c[0]; c[0] = c[2]; c[2] = keep; }
    if (f == F_BGRA8) { double keep = c[0]; c[0] = c[2]; c[2] = keep; }
    switch (f) {
        case F_RGBA8: case F_BGRA8: case F_SRGBA8: for (int i = 0; i < 4; i++) out[i] = (uint8_t)pixel_unorm(c[i], 255); break;
        case F_R8: case F_L8: out[0] = (uint8_t)pixel_unorm(c[0], 255); break;
        case F_A8: out[0] = (uint8_t)pixel_unorm(c[3], 255); break;
        case F_RG8: case F_LA8: out[0] = (uint8_t)pixel_unorm(c[0], 255); out[1] = (uint8_t)pixel_unorm(c[f == F_LA8 ? 3 : 1], 255); break;
        case F_RGBA16F: case F_R16F: case F_RG16F:
            for (int i = 0; i < g_fmt[f].bytes / 2; i++) { _Float16 v = (_Float16)c[i]; memcpy(out + 2 * i, &v, 2); } break;
        case F_RGBA32F: case F_R32F: case F_RG32F:
            for (int i = 0; i < g_fmt[f].bytes / 4; i++) { float v = (float)c[i]; memcpy(out + 4 * i, &v, 4); } break;
        case F_RG16: case F_RGBA16:
            for (int i = 0; i < g_fmt[f].bytes / 2; i++) { uint16_t v = (uint16_t)pixel_unorm(c[i], 65535); memcpy(out + 2 * i, &v, 2); } break;
        case F_RGB10A2: { uint32_t v = pixel_unorm(c[0], 1023) | pixel_unorm(c[1], 1023) << 10 | pixel_unorm(c[2], 1023) << 20 | pixel_unorm(c[3], 3) << 30; memcpy(out, &v, 4); break; }
        case F_RG11B10F: { uint32_t v = pixel_ufloat(c[0], 6) | pixel_ufloat(c[1], 6) << 11 | pixel_ufloat(c[2], 5) << 22; memcpy(out, &v, 4); break; }
        case F_D16: { uint16_t v = (uint16_t)pixel_unorm(c[0], 65535); memcpy(out, &v, 2); break; }
        case F_D32F: case F_D32FS8: { float v = (float)fmax(0, fmin(1, c[0])); memcpy(out, &v, 4); if (f == F_D32FS8) memcpy(out + 4, &stencil, 4); break; }
        case F_S8: out[0] = (uint8_t)stencil; break;
        default: return GL_INVALID_OPERATION;
    }
    return GL_NO_ERROR;
}
// glClearTexImage (GL 4.4): convert one value, then fill every face, layer and slice in command order. NULL data means storage zeroes, including alpha.
/* r65: glClearTexSubImage (misma core 4.4) no existía: la región se
 * valida contra el nivel y solo se escribe ella (x/y/z/w/h/d). */
static void clear_tex_region(tex_t *t, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d,
                             GLenum format, GLenum type, const void *data) {
    if (!t || level < 0 || level >= MAXLV) { gl_error(GL_INVALID_OPERATION); return; }
    if (t->fmt < 0 || g_fmt[t->fmt].kind == K_BLOCK) { gl_error(GL_INVALID_OPERATION); return; }
    if (x < 0 || y < 0 || z < 0 || w < 0 || h < 0 || d < 0) { gl_error(GL_INVALID_VALUE); return; }
    uint8_t one[16]; GLenum error = convert_pixel(t->fmt, format, type, data, one);
    if (error) { gl_error(error); return; }
    @autoreleasepool {
        if (g_pend_clear.bits) clears_flush();
        if (!t->made) tex_make(t, 0);
        if (!t->tex || level >= t->levels) { gl_error(GL_INVALID_OPERATION); return; }
        int f = t->fmt; size_t bytes = g_fmt[f].bytes;
        uint32_t lw = umax(1, t->w >> level), lh = umax(1, (t->target == GL_TEXTURE_CUBE_MAP ? t->w : t->h) >> level);
        uint32_t slices = t->target == GL_TEXTURE_3D ? umax(1, t->d >> level) : 1, layers = t->target == GL_TEXTURE_2D_ARRAY ? t->d : (uint32_t)tex_faces(t);
        uint32_t depth = t->target == GL_TEXTURE_3D ? slices : layers;
        if ((uint32_t)x > lw || (uint32_t)w > lw - (uint32_t)x || (uint32_t)y > lh || (uint32_t)h > lh - (uint32_t)y ||
            (uint32_t)z > depth || (uint32_t)d > depth - (uint32_t)z) { gl_error(GL_INVALID_VALUE); return; }
        if (!w || !h || !d) return;
        size_t lp = fmt_pitch(f, (uint32_t)w); uint8_t *img = zalloc(lp * (size_t)h);
        for (GLsizei yy = 0; yy < h; yy++) for (GLsizei xx = 0; xx < w; xx++) memcpy(img + yy * lp + xx * bytes, one, bytes);
        for (GLsizei k = 0; k < d; k++) {
            uint32_t zz = (uint32_t)z + (uint32_t)k;
            if (t->target == GL_TEXTURE_3D) tex_write(t, 0, level, (uint32_t)x, (uint32_t)y, zz, (uint32_t)w, (uint32_t)h, img, lp);
            else tex_write(t, (int)zz, level, (uint32_t)x, (uint32_t)y, 0, (uint32_t)w, (uint32_t)h, img, lp);
        }
        free(img);
    }
}
GLB(glClearTexImage, void, GLuint name, GLint level, GLenum format, GLenum type, const void *data) {
    tex_t *t = tex_of(name);
    if (!t || level < 0 || level >= MAXLV) { gl_error(GL_INVALID_OPERATION); return; }
    uint32_t depth = t->target == GL_TEXTURE_3D ? umax(1, t->d >> level)
                   : t->target == GL_TEXTURE_2D_ARRAY ? t->d : (uint32_t)tex_faces(t);
    clear_tex_region(t, level, 0, 0, 0, (GLsizei)umax(1, t->w >> level),
                     (GLsizei)umax(1, (t->target == GL_TEXTURE_CUBE_MAP ? t->w : t->h) >> level), (GLsizei)depth, format, type, data);
}
typedef struct { GLuint name; GLint level, x, y, z; GLsizei w, h, d; GLenum format, type; const void *data; } clear_sub_args;
static void clear_sub_impl(const clear_sub_args *a) __attribute__((used));
BIGSTUB(clear_sub_impl);
static void clear_sub_impl(const clear_sub_args *a) {
    clear_tex_region(tex_of(a->name), a->level, a->x, a->y, a->z, a->w, a->h, a->d, a->format, a->type, a->data);
}
GL_SPLIT_STACK(glClearTexSubImage, void, 24, GLuint name, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d, GLenum format, GLenum type, const void *data) {
    clear_sub_args a = {name, level, x, y, z, w, h, d, format, type, data};
    ((void (*)(const clear_sub_args *))(const void *)clear_sub_impl_bs)(&a);
}
GL(glTexStorage2D, void, GLenum target, GLsizei levels, GLenum ifmt, GLsizei w, GLsizei h) { tex_storage(target, levels, ifmt, w, h, 1); }
GL(glTexStorage3D, void, GLenum target, GLsizei levels, GLenum ifmt, GLsizei w, GLsizei h, GLsizei d) { tex_storage(target, levels, ifmt, w, h, d); }
// 3D and 2D-array textures: level-by-level specification via glTexImage3D (matching glTexImage2D / glCompressedTexImage3D, so mipmapped uncompressed arrays and volumes
// keep every level before the Metal texture is made on first use; Tomb Raider VI: The Angel of Darkness defines mipmapped 2D arrays this way) and partial uploads via glTexSubImage3D.
// Their trailing arguments are on the stack: 64-bit here, so the Apple and AAPCS64 stack layouts agree.
typedef struct { GLenum target; GLint level, ifmt, x, y, z; GLsizei w, h, d; GLenum format, type; const void *pixels; int sub; } tex3d_args;
static void tex3d_impl(const tex3d_args *a) __attribute__((used));
BIGSTUB(tex3d_impl);
static void tex3d_impl(const tex3d_args *a) {
    @autoreleasepool {
        if (!a->sub) {
            if (a->target != GL_TEXTURE_3D && a->target != GL_TEXTURE_2D_ARRAY) { gl_error(GL_INVALID_ENUM); return; }
            tex_t *t = bound_tex(a->target);
            if (!t || t->slevels) { gl_error(GL_INVALID_OPERATION); return; }
            int cv, f = fmt_pick(a->ifmt, a->format, a->type, &cv);
            if (f < 0) { RED1("glTexImage3D internal format %#x (format %#x, type %#x) not mapped", a->ifmt, a->format, a->type); return; }
            if (g_fmt[f].kind == K_BLOCK) { gl_error(GL_INVALID_OPERATION); return; }
            const void *src = a->pixels;
            if (cv != CV_NONE && (a->pixels || S.unpack_buf.obj)) {
                size_t need = unpack_layout(a->w, a->h * a->d, a->format, a->type, f, cv, NULL, NULL, NULL);
                if (!unpack_resolve(a->pixels, need, &src)) return;
            }
            if (cv == CV_NONE && (src || S.unpack_buf.obj)) RED1("texture data of format %#x type %#x into %s not converted (zeros)", a->format, a->type, g_fmt[f].name);
            size_t pitch = fmt_pitch(f, a->w);
            void *conv = NULL;
            if (src && a->w > 0 && a->h > 0 && a->d > 0)
                conv = pixels_convert(cv == CV_NONE ? NULL : src, a->w, a->h * a->d, a->format, a->type, f, cv, &pitch);
            tex_image(t, a->target, a->level, a->ifmt, f, (uint32_t)a->w, (uint32_t)a->h, (uint32_t)a->d, conv, pitch);
            return;
        }
        tex_t *t = bound_tex(a->target);
        if (!t || t->fmt < 0 || a->level < 0 || a->level >= MAXLV || a->x < 0 || a->y < 0 || a->z < 0 || a->w <= 0 || a->h <= 0 || a->d <= 0) return;
        /* r41: igual que la subimagen 2D: x/y/z sin cota superior llegaban a
         * tex_write (origen/slice absurdos, y a->z + k desbordaba en int en
         * arrays); el parche pendiente sí comparaba en 64 bits, la vía con la
         * textura hecha no. Offset+tamaño contra el nivel antes de convertir. */
        if ((uint64_t)a->x + (uint64_t)a->w > umax(1, t->w >> a->level) ||
            (uint64_t)a->y + (uint64_t)a->h > umax(1, t->h >> a->level) ||
            (uint64_t)a->z + (uint64_t)a->d > (t->target == GL_TEXTURE_3D ? umax(1, t->d >> a->level) : t->d)) { gl_error(GL_INVALID_VALUE); return; }
        int f = t->fmt, cv = sub_cv(f, a->format, a->type);
        const void *src = a->pixels;
        size_t need = unpack_layout(a->w, a->h * a->d, a->format, a->type, f, cv, NULL, NULL, NULL);
        if (!unpack_resolve(a->pixels, need, &src) || !src) return;
        size_t pitch; void *conv = pixels_convert(src, a->w, a->h * a->d, a->format, a->type, f, cv, &pitch);   // the layers one after the other
        size_t layer = pitch * fmt_rows(f, a->h);
        // Before the Metal texture is made, patch the pending level in place so levels defined afterwards (allocate + fill level 0, then level 1, ...) are kept
        if (!t->made && !t->slevels) {
            level_t *l = &t->pend[0][a->level];
            uint32_t lw = umax(1, t->w >> a->level), lh = umax(1, t->h >> a->level);
            uint32_t ld = t->target == GL_TEXTURE_3D ? umax(1, t->d >> a->level) : t->d;
            if (l->w == lw && l->h == lh && l->d == ld && g_fmt[f].kind != K_BLOCK &&
                (uint64_t)a->x + (uint64_t)a->w <= lw && (uint64_t)a->y + (uint64_t)a->h <= lh && (uint64_t)a->z + (uint64_t)a->d <= ld) {
                if (!l->data) l->data = zalloc(l->size);
                size_t ll = l->pitch * fmt_rows(f, lh), off = (size_t)a->y * l->pitch + (size_t)a->x * g_fmt[f].bytes;
                size_t row_bytes = (size_t)a->w * g_fmt[f].bytes;
                for (GLsizei k = 0; k < a->d; k++) for (GLsizei r = 0; r < a->h; r++)
                    memcpy((uint8_t *)l->data + (size_t)(a->z + k) * ll + off + (size_t)r * l->pitch,
                           (const uint8_t *)conv + (size_t)k * layer + (size_t)r * pitch, row_bytes);
                free(conv); return;
            }
        }
        if (!t->made) tex_make(t, 0);
        if (!t->tex || a->level >= t->levels) { free(conv); return; }
        for (GLsizei k = 0; k < a->d; k++) {
            if (t->target == GL_TEXTURE_3D) tex_write(t, 0, a->level, a->x, a->y, a->z + k, a->w, a->h, (uint8_t *)conv + k * layer, pitch);
            else tex_write(t, a->z + k, a->level, a->x, a->y, 0, a->w, a->h, (uint8_t *)conv + k * layer, pitch);
        }
        free(conv);
    }
}
GL_SPLIT_STACK(glTexSubImage3D, void, 24, GLenum target, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d, uint64_t format, uint64_t type, const void *pixels) {
    /* Como glTexSubImage2D, y h·d en int desbordaba antes de convertir. */
    if (level < 0 || level >= MAXLV || x < 0 || y < 0 || z < 0 || w < 0 || h < 0 || d < 0 ||
        (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level) || d > 2048) { gl_error(GL_INVALID_VALUE); return; }
    tex3d_args a = {target, level, 0, x, y, z, w, h, d, (GLenum)format, (GLenum)type, pixels, 1}; ((void (*)(const tex3d_args *))(const void *)tex3d_impl_bs)(&a);
}
GL_SPLIT_STACK(glTexImage3D, void, 16, GLenum target, GLint level, GLint ifmt, GLsizei w, GLsizei h, GLsizei d, GLint border, GLenum format, uint64_t type, const void *pixels) {
    if (level < 0 || level >= MAXLV || border || w < 0 || h < 0 || d < 0 ||
        (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level) || d > 2048) { gl_error(GL_INVALID_VALUE); return; }
    tex3d_args a = {target, level, ifmt, 0, 0, 0, w, h, d, format, (GLenum)type, pixels, 0}; ((void (*)(const tex3d_args *))(const void *)tex3d_impl_bs)(&a);
}
// glCompressedTexImage3D / glCompressedTexSubImage3D into 2D arrays, and glCompressedTexSubImage2D into a 2D texture or a cube face (its image calls go through teximg_impl):
// each layer has its own rounded block rows, even when a mip is smaller than one block. Their last argument(s) are on the stack (64-bit here, as glTexSubImage3D's), so they pack
// them before the big-stack entry. Other 3D targets (3D, cube-map arrays) and compressed formats the layer does not map are the host's gaps: a red line, no GL error (see g_gl_error)
typedef struct { GLenum target, format; GLint level, x, y, z, border; GLsizei w, h, d, size; const void *data; int sub, dims, dsa; GLuint tex_name; } compressed_args;
static void compressed_impl(const compressed_args *a) __attribute__((used));
BIGSTUB(compressed_impl);
static void compressed_impl(const compressed_args *a) {
    @autoreleasepool {
        const char *sub = a->sub ? "Sub" : "";
        tex_t *t = NULL;
        GLenum target = a->target;
        if (a->dsa) {
            t = tex_of(a->tex_name);
            if (!t || t->target != GL_TEXTURE_2D) { gl_error(GL_INVALID_OPERATION); return; }
            target = t->target;
        }
        int arr = target == GL_TEXTURE_2D_ARRAY, cube = target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z;
        if (a->dims == 3 && !arr) { RED1("glCompressedTex%sImage3D target %#x not implemented (2D arrays only)", sub, target); return; }
        if (a->dims == 2 && target != GL_TEXTURE_2D && !cube) { gl_error(GL_INVALID_ENUM); return; }
        int face = cube ? (int)(target - GL_TEXTURE_CUBE_MAP_POSITIVE_X) : 0;   // the pending level's face (an array keeps all its layers in face 0)
        if (a->level < 0 || a->level >= MAXLV || a->w < 0 || a->h < 0 || a->d < 0 || a->size < 0 || a->border ||
            (uint32_t)a->w > (16384u >> a->level) || (uint32_t)a->h > (16384u >> a->level) || a->d > 2048) { gl_error(GL_INVALID_VALUE); return; }
        int cv, f = fmt_pick(a->format, 0, 0, &cv);
        if (f < 0) { RED1("glCompressedTex%sImage%dD format %#x not mapped", sub, a->dims, a->format); return; }
        if (g_fmt[f].kind != K_BLOCK) { gl_error(GL_INVALID_ENUM); return; }   // not a compressed format
        size_t pitch = fmt_pitch(f, a->w), rows = fmt_rows(f, a->h);
        if (rows && pitch > SIZE_MAX / rows) { gl_error(GL_INVALID_VALUE); return; }
        size_t layer = pitch * rows;
        if (a->d && layer > SIZE_MAX / (uint32_t)a->d) { gl_error(GL_INVALID_VALUE); return; }
        // the byte count must match the data given; an allocation with no data has no bytes to count, whatever size it names
        if ((a->data || S.unpack_buf.obj) && layer * a->d != (size_t)a->size) { gl_error(GL_INVALID_VALUE); return; }
        const void *data = a->data;
        if (S.unpack_buf.obj && !unpack_resolve(a->data, (size_t)a->size, &data)) return;
        if (!a->dsa) t = bound_tex(target);
        if (!t) { gl_error(GL_INVALID_OPERATION); return; }
        if (!a->sub) {
            if (t->slevels) { gl_error(GL_INVALID_OPERATION); return; }
            // All levels in a complete array have the same layer count.
            if (a->level && (t->made || t->defined) && (t->d != (uint32_t)a->d || t->fmt != f ||
                umax(1, t->w >> a->level) != (uint32_t)a->w || umax(1, t->h >> a->level) != (uint32_t)a->h)) { gl_error(GL_INVALID_OPERATION); return; }
            void *copy = NULL;
            if (data && a->size) { copy = zalloc((size_t)a->size); memcpy(copy, data, (size_t)a->size); }
            tex_image(t, target, a->level, a->format, f, a->w, a->h, a->d, copy, pitch);
            return;
        }
        level_t *l = &t->pend[face][a->level];
        int have = t->slevels ? a->level < t->slevels : (t->defined >> a->level & 1) || l->w || (t->made && a->level < t->levels);   // a cube face may be given before the others
        if (t->fmt != f || !have) { gl_error(GL_INVALID_OPERATION); return; }
        uint32_t w = umax(1, t->w >> a->level), h = umax(1, t->h >> a->level);
        if (a->x < 0 || a->y < 0 || a->z < 0 || (uint64_t)a->x + a->w > w || (uint64_t)a->y + a->h > h || (uint64_t)a->z + a->d > (arr ? t->d : 1)) { gl_error(GL_INVALID_VALUE); return; }
        const fmt_t *m = &g_fmt[f];
        if (a->x % m->bw || a->y % m->bh || (a->w % m->bw && a->x + a->w != w) || (a->h % m->bh && a->y + a->h != h)) { gl_error(GL_INVALID_OPERATION); return; }
        if (!a->w || !a->h || !a->d) return;
        if (!data) { gl_error(GL_INVALID_VALUE); return; }
        // Before the Metal texture is made, the bytes go into the level's pending copy: making it here would fix its level count at the levels given so far, and a
        // level given afterwards (allocate and fill level 0, then level 1, ...) would be dropped. glTexStorage storage has all its levels: made now
        if (!t->made && !t->slevels && l->w == w && l->h == h) {
            if (!l->data) l->data = zalloc(l->size);
            size_t ll = l->pitch * fmt_rows(f, h), off = (size_t)(a->y / m->bh) * l->pitch + (size_t)(a->x / m->bw) * m->bytes;
            for (GLsizei k = 0; k < a->d; k++) for (size_t r = 0; r < rows; r++)
                memcpy((uint8_t *)l->data + (size_t)(a->z + k) * ll + off + r * l->pitch, (const uint8_t *)data + k * layer + r * pitch, pitch);
            return;
        }
        if (!t->made && !tex_make(t, 0)) return;
        if (!t->tex || a->level >= t->levels) { gl_error(GL_INVALID_OPERATION); return; }
        for (GLsizei k = 0; k < a->d; k++)
            tex_write(t, arr ? a->z + k : face, a->level, a->x, a->y, 0, a->w, a->h, (const uint8_t *)data + k * layer, pitch);
    }
}
static void compressed_call(compressed_args a) { ((void (*)(const compressed_args *))(const void *)compressed_impl_bs)(&a); }
GL_SPLIT_STACK(glCompressedTexImage3D, void, 8, GLenum target, GLint level, GLenum format, GLsizei w, GLsizei h, GLsizei d, GLint border, GLsizei size, const void *data) {
    compressed_call((compressed_args){target, format, level, 0, 0, 0, border, w, h, d, size, data, 0, 3, 0, 0});
}
GL_SPLIT_STACK(glCompressedTexSubImage3D, void, 24, GLenum target, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d, uint64_t format, uint64_t size, const void *data) {
    compressed_call((compressed_args){target, (GLenum)format, level, x, y, z, 0, w, h, d, (GLsizei)size, data, 1, 3, 0, 0});
}
// DOOM 3 streams its DXT images a part at a time (glCompressedTexSubImage2DARB)
GL_SPLIT_STACK(glCompressedTexSubImage2D, void, 8, GLenum target, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLsizei size, const void *data) {
    compressed_call((compressed_args){target, format, level, x, y, 0, 0, w, h, 1, size, data, 1, 2, 0, 0});
}
GL_SPLIT_STACK(glCompressedTextureSubImage2D, void, 8, GLuint name, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLsizei size, const void *data) {
    compressed_call((compressed_args){.format = format, .level = level, .x = x, .y = y, .w = w, .h = h, .d = 1, .size = size, .data = data, .sub = 1, .dims = 2, .dsa = 1, .tex_name = name});
}
// Mipmaps from level 0, in command order (after the draws that rendered level 0 this frame): a texture of one level gets its full chain first, level 0 copied over
static void tex_generate_mipmap(tex_t *t) {
    if (!t || (!t->made && !tex_make(t, 0)) || !t->tex) return;
    if (g_fmt[t->fmt].kind != K_COL) { RED1("glGenerateMipmap of a %s texture not implemented", g_fmt[t->fmt].name); return; }
    id<MTLCommandBuffer> cb;
    if (t->use >= g_serial) { pass_end(); cb = cb_get(); } else { cb = [g_q commandBuffer]; cb.label = @"gl mipmaps"; }
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
    if (t->levels == 1 && umax(t->w, t->h) > 1) {
        id<MTLTexture> old = t->tex; t->made = 0; t->tex = nil; t->defined = 0; t->slevels = MAXLV;
        tex_make(t, old.storageMode == MTLStorageModePrivate);
        if (!t->tex) { [b endEncoding]; return; }
        for (int f = 0; f < tex_faces(t); f++) [b copyFromTexture:old sourceSlice:f sourceLevel:0 toTexture:t->tex destinationSlice:f destinationLevel:0 sliceCount:1 levelCount:1];
        t->gen++;
    }
    if (t->levels > 1) [b generateMipmapsForTexture:t->tex];
    [b endEncoding]; g_n_blit++; t->use = g_serial;
    if (cb != g_cb) { dm_gfx_enter(); cb_commit_one(cb); dm_gfx_leave(); }
}
static void mip_impl(GLenum target) __attribute__((used));
BIGSTUB(mip_impl);
static void mip_impl(GLenum target) { @autoreleasepool { tex_generate_mipmap(bound_tex(target)); } }
static void mip_dsa_impl(GLuint name) __attribute__((used));
BIGSTUB(mip_dsa_impl);
static void mip_dsa_impl(GLuint name) {
    @autoreleasepool {
        tex_t *t = tex_of(name);
        if (!t || !t->target || t->target == GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_OPERATION); return; }
        tex_generate_mipmap(t);
    }
}
GL(glGenerateMipmap, void, GLenum target) { ((void (*)(GLenum))(const void *)mip_impl_bs)(target); }
GL(glGenerateTextureMipmap, void, GLuint name) { ((void (*)(GLuint))(const void *)mip_dsa_impl_bs)(name); }

// ---------- Framebuffers and renderbuffers ----------
static void fb_init(GLuint name) { fb_t *f = fb_of(name); f->draw[0] = f->read = 1; }
GL(glGenFramebuffers, void, GLsizei n, GLuint *out) {
    if (!GEN_OK(n,out)) return;
    for (GLsizei i = 0; i < n; i++) { out[i] = name_new(NAME_TAB(g_fbs, g_nfbs, g_capfbs), sizeof(fb_t)); if (out[i]) fb_init(out[i]); }
}
GL(glCreateFramebuffers, void, GLsizei n, GLuint *out) {
    if (!GEN_OK(n,out)) return;
    for (GLsizei i = 0; i < n; i++) {
        out[i] = name_new(NAME_TAB(g_fbs, g_nfbs, g_capfbs), sizeof(fb_t));
        if (out[i]) { fb_init(out[i]); fb_of(out[i])->bound = 1; }   // created: glIsFramebuffer and DSA calls accept it immediately
    }
}
GLB(glDeleteFramebuffers, void, GLsizei n, const GLuint *f) {
    if (!DEL_OK(n,f)) return;
    for (GLsizei i = 0; i < n; i++) {
        fb_t *x = fb_of(f[i]); if (!x) continue;
        if (g_pend_clear.bits && g_pend_clear.fb == f[i]) clears_flush();
        if (P.open && P.fb == f[i]) pass_end();
        fb_release_attachments(x);
        free(x); g_fbs[f[i]] = NULL; name_release(NAME_TAB(g_fbs, g_nfbs, g_capfbs), f[i]);
        if (S.fb == f[i]) S.fb = 0;
        if (S.read_fb == f[i]) S.read_fb = 0;
    }
}
static int fb_target_valid(GLenum target);   /*r71*/
GLB(glBindFramebuffer, void, GLenum target, GLuint f) {
    if (!fb_target_valid(target)) { gl_error(GL_INVALID_ENUM); return; }   /*r71: target invalido ligaba draw+read*/
    if (f && !fb_of(f)) {   // a name glGenFramebuffers never gave: made at its first bind, as GL ES and the compatibility profile do (EXT_framebuffer_object, OES_framebuffer_object)
        if (f > 1u << 20) { RED1("glBindFramebuffer of name %u", f); return; }
        if (name_at(NAME_TAB(g_fbs, g_nfbs, g_capfbs), f, sizeof(fb_t))) fb_init(f);
    }
    if (f && fb_of(f)) fb_of(f)->bound = 1;
    if (target != GL_DRAW_FRAMEBUFFER) S.read_fb = f;   // GL_FRAMEBUFFER binds both
    if (target == GL_READ_FRAMEBUFFER || f == S.fb) return;
    { static int on = -1; if (on < 0) on = getenv("DM_GL_FBLOG") != NULL; if (on) { uint32_t bw, bh; fb_size(f, &bw, &bh); GLOG("bind framebuffer %u %ux%u (was %u) after %llu draws", f, bw, bh, S.fb, (unsigned long long)g_n_draw); } }
    if (g_pend_clear.bits && g_pend_clear.fb == S.fb) clears_flush();
    S.fb = f;   // the pass ends at the next draw or clear into another framebuffer (pass_ensure)
}
GL(glIsFramebuffer, uint32_t, GLuint f) { fb_t *fb = fb_of(f); return fb && fb->bound; }
static int att_same(att_t a, att_t b);
static int fb_target_valid(GLenum target) {
    return target == GL_FRAMEBUFFER || target == GL_DRAW_FRAMEBUFFER || target == GL_READ_FRAMEBUFFER;
}
// Validate one framebuffer attachment purely from metadata (OpenGL 4.5 §9.4.1).
// role: 0 = color, 1 = depth, 2 = stencil. Returns 1 on complete attachment (filling *fmt_out and *samples_out), 0 on incomplete.
static int fb_check_att(const att_t *a, int role, int *fmt_out, uint32_t *samples_out) {
    int fmt = -1;
    uint32_t samples = 1;
    if (a->kind == 1) {
        const tex_t *t = a->tex;
        if (!t || t->fmt < 0 || !t->w || !t->h) return 0;
        if (t->made && !t->tex) return 0;
        if (a->level < 0 || a->level >= MAXLV || a->face < 0) return 0;
        int vol = t->target == GL_TEXTURE_3D, arr = t->target == GL_TEXTURE_2D_ARRAY, cube = t->target == GL_TEXTURE_CUBE_MAP;
        if (t->target != GL_TEXTURE_2D && !cube && !arr && !vol) return 0;
        if ((arr || vol) && !t->d) return 0;
        uint32_t h0 = cube ? t->w : t->h;
        uint32_t full = 1;
        for (uint32_t m = umax(umax(t->w, h0), vol ? t->d : 1); m > 1; m >>= 1) full++;
        if (t->slevels) {
            if ((uint32_t)a->level >= umin(umin((uint32_t)t->slevels, full), (uint32_t)MAXLV)) return 0;
        } else if (t->made) {
            if (a->level >= t->levels) return 0;
        } else {
            if ((uint32_t)a->level >= full) return 0;
            if (a->level == 0) {
                if (!(t->defined & 1) && (!cube || a->face >= 6 || !t->pend[a->face][0].w)) return 0;
            } else {
                uint32_t need = (1u << (a->level + 1)) - 1u;
                if ((t->defined & need) != need) return 0;
            }
        }
        if (t->target == GL_TEXTURE_2D && a->face != 0) return 0;
        if (cube && a->face >= 6) return 0;
        if (arr && (uint32_t)a->face >= t->d) return 0;
        if (vol && (uint32_t)a->face >= umax(1u, t->d >> a->level)) return 0;
        fmt = t->fmt;
        if (t->tex) samples = (uint32_t)t->tex.sampleCount;
    } else if (a->kind == 2) {
        const rb_t *r = a->rb;
        if (!r || !r->tex || !r->w || !r->h) return 0;
        fmt = r->fmt;
        samples = (uint32_t)r->tex.sampleCount;
    } else {
        return 0;
    }
    int ok = role == 0 ? (g_fmt[fmt].kind == K_COL && fmt != F_L8 && fmt != F_A8 && fmt != F_LA8)
           : role == 1 ? (fmt == F_D16 || fmt == F_D32F || fmt == F_D32FS8)
           : (fmt == F_D32FS8 || fmt == F_S8);
    if (!ok) return 0;
    if (fmt_out) *fmt_out = fmt;
    if (samples_out) *samples_out = samples;
    return 1;
}
static GLenum fb_check_status(GLuint fb) {
    if (!fb) return GL_FRAMEBUFFER_COMPLETE;
    const fb_t *f = fb_of(fb);
    if (!f) return GL_FRAMEBUFFER_INCOMPLETE_MISSING_ATTACHMENT;
    int any = 0, depth_fmt = -1, stencil_fmt = -1;
    uint32_t samples = 0;
    for (int i = 0; i < NGL_COLORS; i++) {
        if (!f->col[i].kind) continue;
        any = 1;
        uint32_t s = 0;
        if (!fb_check_att(&f->col[i], 0, NULL, &s)) return GL_FRAMEBUFFER_INCOMPLETE_ATTACHMENT;
        if (samples && s != samples) return GL_FRAMEBUFFER_INCOMPLETE_MULTISAMPLE;
        samples = s;
    }
    if (f->depth.kind) {
        any = 1;
        uint32_t s = 0;
        if (!fb_check_att(&f->depth, 1, &depth_fmt, &s)) return GL_FRAMEBUFFER_INCOMPLETE_ATTACHMENT;
        if (samples && s != samples) return GL_FRAMEBUFFER_INCOMPLETE_MULTISAMPLE;
        samples = s;
    }
    if (f->stencil.kind) {
        any = 1;
        uint32_t s = 0;
        if (!fb_check_att(&f->stencil, 2, &stencil_fmt, &s)) return GL_FRAMEBUFFER_INCOMPLETE_ATTACHMENT;
        if (samples && s != samples) return GL_FRAMEBUFFER_INCOMPLETE_MULTISAMPLE;
        samples = s;
    }
    if (!any) return GL_FRAMEBUFFER_INCOMPLETE_MISSING_ATTACHMENT;
    if (f->depth.kind && f->stencil.kind && (depth_fmt == F_D32FS8 || stencil_fmt == F_D32FS8) && !att_same(f->depth, f->stencil))
        return GL_FRAMEBUFFER_UNSUPPORTED;
    return GL_FRAMEBUFFER_COMPLETE;
}
GL(glCheckFramebufferStatus, GLenum, GLenum target) {
    if (!fb_target_valid(target)) { gl_error(GL_INVALID_ENUM); return 0; }
    return fb_check_status(target == GL_READ_FRAMEBUFFER ? S.read_fb : S.fb);
}
GL(glCheckNamedFramebufferStatus, GLenum, GLuint fb, GLenum target) {
    if (!fb_target_valid(target)) { gl_error(GL_INVALID_ENUM); return 0; }
    if (fb) {
        fb_t *f = fb_of(fb);
        if (!f || !f->bound) { gl_error(GL_INVALID_OPERATION); return 0; }
    }
    return fb_check_status(fb);
}
static int color_index(GLuint fb, GLenum buffer) {
    if (!buffer) return 0;   // GL_NONE
    if (fb) return buffer >= GL_COLOR_ATTACHMENT0 && buffer < GL_COLOR_ATTACHMENT0 + NGL_COLORS ? (int)(buffer - GL_COLOR_ATTACHMENT0 + 1) : -1;
    return buffer == GL_BACK || buffer == GL_FRONT || (buffer >= 0x400 && buffer <= 0x403) ? 1 : -1;   /*r70*/
}
GLB(glDrawBuffers, void, GLsizei n, const GLenum *b) {
    if (n < 0 || n > NGL_COLORS || (n && !b)) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    uint8_t draw[NGL_COLORS] = {0}; unsigned used = 0;
    for (GLsizei i = 0; i < n; i++) {
        GLenum buf = b[i] == 0x406 || b[i] == 0x407 ? GL_BACK : b[i];   /*r70*/
        int index = !S.fb && buf == GL_FRONT_AND_BACK ? 1 : color_index(S.fb, buf);
        if (index < 0 || (index && ((!S.fb && i) || (used & (1u << index))))) { gl_error(GL_INVALID_OPERATION); return; }
        draw[i] = (uint8_t)index; used |= 1u << index;
    }
    fb_t *f = fb_of(S.fb);
    GLenum window_draw = n ? b[0] : 0;
    if (f ? !memcmp(f->draw, draw, sizeof draw) : S.default_draw == window_draw) return;
    if (g_pend_clear.fb == S.fb) clears_flush();
    if (P.open && P.fb == S.fb) pass_end();
    if (f) { memcpy(f->draw, draw, sizeof draw); f->gen++; }
    else S.default_draw = window_draw;
}
GLB(glDrawBuffer, void, GLenum b) { h_glDrawBuffers(1, &b); }
GL(glReadBuffer, void, GLenum b) {
    if (b == 0x406) b = 0x400; else if (b == 0x407) b = 0x401;   /*r70*/
    int index = color_index(S.read_fb, b);
    if (index < 0) { gl_error(GL_INVALID_OPERATION); return; }
    fb_t *f = fb_of(S.read_fb);
    if (f) f->read = (uint8_t)index;
    else { S.default_read = (uint8_t)index; S.default_read_e = b; }   /* r70 */
}
static int inval_ok(GLenum target, GLsizei n, const GLenum *att) {   /*r71*/
    if (!fb_target_valid(target)) { gl_error(GL_INVALID_ENUM); return 0; }
    if (n < 0 || (n && !att)) { gl_error(GL_INVALID_VALUE); return 0; }
    GLuint fb = target == GL_READ_FRAMEBUFFER ? S.read_fb : S.fb;
    for (GLsizei i = 0; i < n; i++) if (color_index(fb, att[i]) <= 0 && att[i] != GL_DEPTH_ATTACHMENT && att[i] != GL_STENCIL_ATTACHMENT && att[i] != GL_DEPTH_STENCIL_ATTACHMENT && att[i] != GL_DEPTH && att[i] != GL_STENCIL) { gl_error(GL_INVALID_ENUM); return 0; }
    return 1;
}
GL(glInvalidateFramebuffer, void, GLenum target, GLsizei n, const GLenum *att) { (void)inval_ok(target, n, att); }   /*r71: contents kept*/
GL(glInvalidateSubFramebuffer, void, GLenum target, GLsizei n, const GLenum *att, GLint x, GLint y, GLsizei w, GLsizei h) { (void)x; (void)y; if (w < 0 || h < 0) { gl_error(GL_INVALID_VALUE); return; } (void)inval_ok(target, n, att); }   /*r71*/
GL(glInvalidateTexImage, void, GLuint texture, GLint level) { tex_t *t = tex_of(texture); if (!t || !t->target) { gl_error(GL_INVALID_OPERATION); return; } if (level < 0 || level >= MAXLV) gl_error(GL_INVALID_VALUE); }   /*r71*/
GL_SPLIT_STACK(glInvalidateTexSubImage, void, 8, GLuint texture, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d) { tex_t *t = tex_of(texture); if (!t || !t->target) { gl_error(GL_INVALID_OPERATION); return; } if (level < 0 || level >= MAXLV || x < 0 || y < 0 || z < 0 || w < 0 || h < 0 || d < 0) gl_error(GL_INVALID_VALUE); }   /*r73*/
GL(glInvalidateBufferData, void, GLuint buffer) { buf_t *b = buf_of(buffer); if (!b || !b->created) gl_error(GL_INVALID_OPERATION); }   /*r71*/
GL(glInvalidateBufferSubData, void, GLuint buffer, GLintptr off, GLsizeiptr len) { buf_t *b = buf_of(buffer); if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; } if (off < 0 || len < 0 || (size_t)off > b->size || (size_t)len > b->size - (size_t)off) gl_error(GL_INVALID_VALUE); }   /*r71*/
GL(glDiscardFramebufferEXT, void, GLenum target, GLsizei n, const GLenum *att) { (void)inval_ok(target, n, att); }   /*r73*/
GL(glGenRenderbuffers, void, GLsizei n, GLuint *out) { if (!GEN_OK(n,out)) return; for (GLsizei i = 0; i < n; i++) out[i] = rb_new(); }
GL(glCreateRenderbuffers, void, GLsizei n, GLuint *out) {   /* r64 */
    if (!GEN_OK(n,out)) return;
    for (GLsizei i = 0; i < n; i++) { out[i] = rb_new(); if (out[i]) rb_of(out[i])->bound = 1; }
}
GLB(glDeleteRenderbuffers, void, GLsizei n, const GLuint *r) {
    if (!DEL_OK(n,r)) return;
    // OpenGL §5.1.2–3 / §9.2.3–4: unbind from GL_RENDERBUFFER and detach from currently bound draw/read FBOs;
    // other shared contexts and unbound FBOs retain the renderbuffer until replaced or destroyed.
    for (GLsizei i = 0; i < n; i++) {
        rb_t *x = rb_of(r[i]); if (!x) continue;
        g_rbs[r[i]] = NULL; name_release(NAME_TAB(g_rbs, g_nrbs, g_caprbs), r[i]);
        if (S.rb.obj == x) rb_bind_set(&S.rb, 0, NULL);
        if (S.fb) fb_detach_obj(S.fb, 2, x);
        if (S.read_fb && S.read_fb != S.fb) fb_detach_obj(S.read_fb, 2, x);
        rb_release(x);
    }
}
GL(glBindRenderbuffer, void, GLenum target, GLuint r) {   // a name glGenRenderbuffers never gave is made at its first bind, as glBindFramebuffer's
    if (target != GL_RENDERBUFFER) { gl_error(GL_INVALID_ENUM); return; }   /* r70 */
    rb_t *x = rb_of(r);
    if (r && !x) { if (r > 1u << 20) { RED1("glBindRenderbuffer of name %u", r); return; } x = rb_at(r); }
    if (x) x->bound = 1;
    rb_bind_set(&S.rb, r, x);
}
GL(glIsRenderbuffer, uint32_t, GLuint r) { rb_t *rb = rb_of(r); return rb && rb->bound; }
static void rb_storage(GLenum ifmt, GLsizei w, GLsizei h, GLsizei samples);
GLB(glRenderbufferStorageMultisample, void, GLenum target, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h) {
    if (target != GL_RENDERBUFFER) { gl_error(GL_INVALID_ENUM); return; }   /*r71*/
    if (samples < 0) { gl_error(GL_INVALID_VALUE); return; }
    rb_storage(ifmt, w, h, samples);   /* r60: antes nacía con 1 muestra y MAX_SAMPLES decía 8 */
}
GL(glGetRenderbufferParameteriv, void, GLenum target, GLenum p, GLint *v) {
    if (!OUT_OK(v)) return;   /*r72*/
    if (target != GL_RENDERBUFFER) { gl_error(GL_INVALID_ENUM); return; }
    rb_t *r = S.rb.obj;
    if (!r) { gl_error(GL_INVALID_OPERATION); return; }
    switch (p) {
        case GL_RENDERBUFFER_SAMPLES: *v = r && r->tex && r->tex.sampleCount > 1 ? (GLint)r->tex.sampleCount : 0; return;   /* r60 */
        case GL_RENDERBUFFER_WIDTH: *v = r ? (GLint)r->w : 0; return;
        case GL_RENDERBUFFER_HEIGHT: *v = r ? (GLint)r->h : 0; return;
        case GL_RENDERBUFFER_INTERNAL_FORMAT: *v = r && r->ifmt ? r->ifmt : g_ctx_es ? GL_RGBA4 : GL_RGBA; return;
        case 0x8d50: case 0x8d51: case 0x8d52: case 0x8d53: case 0x8d54: case 0x8d55:
            *v = r && r->w ? g_format_bits[r->fmt][p - 0x8d50] : 0; return;   // RED_SIZE through STENCIL_SIZE
    }
    gl_error(GL_INVALID_ENUM); RED1("glGetRenderbufferParameteriv(%#x) not implemented", p); *v = 0;   /*r71*/
}
/* r60: glGetInternalformativ es core desde GL 4.2 y la versión anunciada
 * es 4.5, pero no existía: eglGetProcAddress devolvía nulo y el guest que
 * pregunta las muestras de un formato (sin comprobar nulo, es core)
 * saltaba a la dirección 0. Igual los demás core sin implementar de abajo:
 * RED y error en vez de un salto a 0. */
GL(glGetInternalformativ, void, GLenum target, GLenum ifmt, GLenum p, GLsizei buf_size, GLint *params) {
    if (buf_size < 0 || (buf_size && !params)) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    if (target != GL_RENDERBUFFER) { gl_error(GL_INVALID_ENUM); return; }   /*r73*/
    if (!buf_size) return;
    int cv, f = fmt_pick((GLint)ifmt, GL_RGBA, GL_UNSIGNED_BYTE, &cv);
    int supported = f >= 0 && g_fmt[f].kind != K_BLOCK;
    switch (p) {
        case 0x826f: case 0x8270:   // INTERNALFORMAT_SUPPORTED / _PREFERRED
            params[0] = supported; return;
        case 0x9380: {   // NUM_SAMPLE_COUNTS
            int n = 0; if (supported) for (int s = gl_max_samples(); s >= 1; s /= 2) n++;
            params[0] = n; return;
        }
        case 0x80a9: {   // SAMPLES, de mayor a menor
            int n = 0;
            if (supported) for (int s = gl_max_samples(); s >= 1 && n < buf_size; s /= 2) params[n++] = s == 1 ? 0 : s;
            return;
        }
    }
    RED1("glGetInternalformativ(%#x, %#x) not implemented", ifmt, p); gl_error(GL_INVALID_ENUM);
}
GL(glDispatchCompute, void, GLuint x, GLuint y, GLuint z) {
    if (x > 65535 || y > 65535 || z > 65535) { gl_error(GL_INVALID_VALUE); return; }   /*r72: MAX_COMPUTE_WORK_GROUP_COUNT*/
    RED1("glDispatchCompute(%u, %u, %u): compute shaders are not implemented", x, y, z); gl_error(GL_INVALID_OPERATION);
}
GL(glDispatchComputeIndirect, void, GLintptr off) {
    if (off < 0 || off % 4) { gl_error(GL_INVALID_VALUE); return; }   /*r72*/
    RED1("glDispatchComputeIndirect: compute shaders are not implemented"); gl_error(GL_INVALID_OPERATION);
}
GL(glBindImageTexture, void, GLuint unit, GLuint tex, GLint level, uint32_t layered, GLint layer, GLenum access, GLenum format) {
    (void)tex; (void)format;
    if (unit >= 8 || level < 0 || (!layered && layer < 0)) { gl_error(GL_INVALID_VALUE); return; }   /*r72: MAX_IMAGE_UNITS=8*/
    if (access != GL_READ_ONLY && access != GL_WRITE_ONLY && access != GL_READ_WRITE) { gl_error(GL_INVALID_ENUM); return; }
    RED1("glBindImageTexture: image load/store is not implemented"); gl_error(GL_INVALID_OPERATION);
}
/* r65: core ausentes de la clase 40: RED+error (o no-op exacto en
 * barreras que Metal ya ordena) en vez de salto a nulo. */
GL(glGetInternalformati64v, void, GLenum target, GLenum ifmt, GLenum p, GLsizei buf, int64_t *params) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (!buf || !params) return;
    GLint tmp[64] = {0};
    GLsizei n = buf > 64 ? 64 : buf;
    h_glGetInternalformativ(target, ifmt, p, n, tmp);
    for (GLsizei i = 0; i < n; i++) params[i] = tmp[i];
}
GL(glFramebufferParameteri, void, GLenum target, GLenum p, GLint v) {
    if (target != GL_FRAMEBUFFER && target != GL_DRAW_FRAMEBUFFER && target != GL_READ_FRAMEBUFFER) { gl_error(GL_INVALID_ENUM); return; }   /*r72: target ignorado*/
    if (p >= 0x9314 && p <= 0x9317 && v < 0) { gl_error(GL_INVALID_VALUE); return; }   /*r72: dims/samples negativas*/
    if (p >= 0x9314 && p <= 0x9318) return;   // defaults sin guardar: menor
    RED1("glFramebufferParameteri(%#x) not implemented", p); gl_error(GL_INVALID_ENUM);
}
GL(glGetFramebufferParameteriv, void, GLenum target, GLenum p, GLint *v) {
    if (!OUT_OK(v)) return;   /*r72*/
    if (target != GL_FRAMEBUFFER && target != GL_DRAW_FRAMEBUFFER && target != GL_READ_FRAMEBUFFER) { gl_error(GL_INVALID_ENUM); return; }
    if (p >= 0x9314 && p <= 0x9318) { *v = 0; return; }   // defaults no guardados: menor
    RED1("glGetFramebufferParameteriv(%#x) not implemented", p); gl_error(GL_INVALID_ENUM);
}
GL(glNamedFramebufferParameteri, void, GLuint fb, GLenum p, GLint v) {
    if (fb && (!fb_of(fb) || !fb_of(fb)->bound)) { gl_error(GL_INVALID_OPERATION); return; }   /*r73*/
    { GLuint sv = S.fb; S.fb = fb; h_glFramebufferParameteri(GL_FRAMEBUFFER, p, v); S.fb = sv; }   /*r72*/
}
GL(glGetNamedFramebufferParameteriv, void, GLuint fb, GLenum p, GLint *v) {
    if (fb && (!fb_of(fb) || !fb_of(fb)->bound)) { gl_error(GL_INVALID_OPERATION); return; }   /*r73*/
    { GLuint sv = S.fb; S.fb = fb; h_glGetFramebufferParameteriv(GL_FRAMEBUFFER, p, v); S.fb = sv; }   /*r72*/
}
GL(glTexImage3DMultisample, void, GLenum target, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h, GLsizei d, uint32_t fixed) {
    (void)ifmt; (void)fixed;
    if (target != 0x9102) { gl_error(GL_INVALID_ENUM); return; }   /*r72: TEXTURE_2D_MULTISAMPLE_ARRAY*/
    if (samples < 0 || w < 0 || h < 0 || d < 0 || w > 16384 || h > 16384) { gl_error(GL_INVALID_VALUE); return; }
    RED1("glTexImage3DMultisample: multisampled textures are not implemented (renderbuffers are)"); gl_error(GL_INVALID_OPERATION);
}
GL(glTexStorage3DMultisample, void, GLenum target, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h, GLsizei d, uint32_t fixed) {
    (void)ifmt; (void)fixed;
    if (target != 0x9102) { gl_error(GL_INVALID_ENUM); return; }   /*r72: TEXTURE_2D_MULTISAMPLE_ARRAY*/
    if (samples < 0 || w < 0 || h < 0 || d < 0 || w > 16384 || h > 16384) { gl_error(GL_INVALID_VALUE); return; }
    RED1("glTexStorage3DMultisample: multisampled textures are not implemented (renderbuffers are)"); gl_error(GL_INVALID_OPERATION);
}
GL(glPatchParameteri, void, GLenum p, GLint v) {
    if (p != 0x8e72) { gl_error(GL_INVALID_ENUM); return; }   /*r72: PATCH_VERTICES*/
    if (v < 1 || v > 32) { gl_error(GL_INVALID_VALUE); return; }
    RED1("glPatchParameteri(%#x): tessellation is not implemented", p); gl_error(GL_INVALID_OPERATION);
}
GL(glPatchParameterfv, void, GLenum p, const GLfloat *v) {
    if (p != 0x8e73 && p != 0x8e74) { gl_error(GL_INVALID_ENUM); return; }   /*r72*/
    if (!OUT_OK(v)) return;
    RED1("glPatchParameterfv(%#x): tessellation is not implemented", p); gl_error(GL_INVALID_OPERATION);
}
GL(glProvokingVertex, void, GLenum mode) {
    if (mode == 0x8e4d) return;   // FIRST_VERTEX_CONVENTION: el que Metal usa
    if (mode != 0x8e4e) { gl_error(GL_INVALID_ENUM); return; }   /*r72: invalido era INVALID_OPERATION*/
    RED1("glProvokingVertex(LAST): Metal uses the first vertex"); gl_error(GL_INVALID_OPERATION);
}
GL(glTextureBarrier, void, void) {}   // Metal ordena el pass siguiente tras el anterior
GL(glBlendBarrier, void, void) {}
GL(glPrimitiveBoundingBox, void, GLfloat x0, GLfloat y0, GLfloat z0, GLfloat w0, GLfloat x1, GLfloat y1, GLfloat z1, GLfloat w1) {
    (void)x0; (void)y0; (void)z0; (void)w0; (void)x1; (void)y1; (void)z1; (void)w1;   // solo culling de teselación
}
GL(glTexImage2DMultisample, void, GLenum target, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h, uint32_t fixed) {
    (void)ifmt; (void)fixed;
    if (target != 0x9100) { gl_error(GL_INVALID_ENUM); return; }   /*r72*/
    if (samples < 0 || w < 0 || h < 0 || w > 16384 || h > 16384) { gl_error(GL_INVALID_VALUE); return; }
    RED1("glTexImage2DMultisample: multisampled textures are not implemented (renderbuffers are)"); gl_error(GL_INVALID_OPERATION);
}
GL(glTexStorage2DMultisample, void, GLenum target, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h, uint32_t fixed) {
    (void)ifmt; (void)fixed;
    if (target != 0x9100) { gl_error(GL_INVALID_ENUM); return; }   /*r72*/
    if (samples < 0 || w < 0 || h < 0 || w > 16384 || h > 16384) { gl_error(GL_INVALID_VALUE); return; }
    RED1("glTexStorage2DMultisample: multisampled textures are not implemented (renderbuffers are)"); gl_error(GL_INVALID_OPERATION);
}
static void rb_storage(GLenum ifmt, GLsizei w, GLsizei h, GLsizei samples) {
    rb_t *r = S.rb.obj;
    int cv, f = fmt_pick((GLint)ifmt, GL_RGBA, GL_UNSIGNED_BYTE, &cv);
    if (!r) { gl_error(GL_INVALID_OPERATION); return; }   /*r71*/
    if (w <= 0 || h <= 0 || w > 16384 || h > 16384) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (f < 0) { RED1("glRenderbufferStorage(%#x, %dx%d) not implemented", ifmt, w, h); return; }   /* r47: dims sin cota al descriptor (tex_storage sí capaba a 16384) */
    /* r60: muestras pedidas, bajadas a lo que el device tiene (gemelo VK
     * r58); un formato bloque no puede ser multisample ni render target. */
    int ms = samples > 1 && g_fmt[f].kind != K_BLOCK ? samples : 1;
    if (ms > gl_max_samples()) ms = gl_max_samples();
    while (ms > 1 && ![g_dev supportsTextureSampleCount:(NSUInteger)ms]) ms--;
    @autoreleasepool {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:g_fmt[f].pf width:w height:h mipmapped:NO];
        td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
        if (ms > 1) { td.textureType = MTLTextureType2DMultisample; td.sampleCount = (NSUInteger)ms; }
        r->linear_rt = nil; r->tex = [g_dev newTextureWithDescriptor:td]; r->fmt = f; r->ifmt = (GLint)ifmt; r->w = w; r->h = h; r->gen++;
    }
    OLOG("renderbuffer %u: %dx%d %s samples %d", S.rb.name, w, h, g_fmt[f].name, ms);
}
GLB(glRenderbufferStorage, void, GLenum target, GLenum ifmt, GLsizei w, GLsizei h) {
    if (target != GL_RENDERBUFFER) { gl_error(GL_INVALID_ENUM); return; } rb_storage(ifmt, w, h, 0);   /*r71*/
}
static int att_same(att_t a, att_t b) { return a.kind == b.kind && a.name == b.name && a.level == b.level && a.face == b.face && a.tex == b.tex && a.rb == b.rb; }
static void fb_attach_obj(GLuint fb, GLenum attachment, int kind, GLuint name, int level, int face, int dsa) {
    fb_t *f = fb_of(fb);
    if (!f || (dsa && !f->bound)) {
        gl_error(GL_INVALID_OPERATION);   /*r73*/
        return;
    }
    int both = attachment == GL_DEPTH_STENCIL_ATTACHMENT;
    int col = color_index(fb, attachment);
    att_t *slot = col > 0 ? &f->col[col - 1] : attachment == GL_STENCIL_ATTACHMENT ? &f->stencil :
                  attachment == GL_DEPTH_ATTACHMENT || both ? &f->depth : NULL;
    if (!slot) {
        gl_error(GL_INVALID_ENUM);   /*r73*/
        return;
    }
    att_t a = {0};
    if (name) {
        tex_t *t = kind == 1 ? tex_of(name) : NULL;
        rb_t *r = kind == 2 ? rb_of(name) : NULL;
        if ((kind == 1 && !t) || (kind == 2 && !r)) {
            gl_error(GL_INVALID_OPERATION);
            return;
        }
        /* r44: las vías no-DSA guardaban nivel/cara sin validar (la DSA sí); shift UB / descriptor
         * Metal enorme al usarlos. GL: INVALID_VALUE y el attachment queda como estaba. */
        if (kind == 1 && (level < 0 || level >= MAXLV || face < 0 || face >= 2048)) {
            gl_error(GL_INVALID_VALUE);
            return;
        }
        a = (att_t){kind, name, level, face, t, r};
    }
    if (att_same(*slot, a) && (!both || att_same(f->stencil, a))) return;
    // A pending clear addresses the images that were attached at glClear, even when the framebuffer name stays bound.
    if (g_pend_clear.bits && g_pend_clear.fb == fb) clears_flush();
    att_set(slot, a);
    if (both) att_set(&f->stencil, a);
    f->gen++;
}
static void fb_attach(GLenum target, GLenum attachment, int kind, GLuint name, int level, int face) {
    if (!fb_target_valid(target)) { gl_error(GL_INVALID_ENUM); return; }   /*r71*/
    fb_attach_obj(target == GL_READ_FRAMEBUFFER ? S.read_fb : S.fb, attachment, kind, name, level, face, 0);
}
GLB(glFramebufferTexture1D, void, GLenum target, GLenum att, GLenum textarget, GLuint t, GLint level) {
    if (textarget != 0xde0) { gl_error(GL_INVALID_ENUM); return; }   /*r73*/
    if (t && level < 0) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    if (!t) { fb_attach(target, att, 1, 0, 0, 0); return; }
    RED1("glFramebufferTexture1D(%#x, %#x, %u, %d) not implemented", target, att, t, level);
    gl_error(GL_INVALID_OPERATION);
}
GLB(glFramebufferTexture2D, void, GLenum target, GLenum att, GLenum textarget, GLuint t, GLint level) {
    if (textarget != GL_TEXTURE_2D && !(textarget >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && textarget <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z)) { gl_error(GL_INVALID_ENUM); return; }   /*r71: textarget invalido = cubo*/
    int face = textarget >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && textarget <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z ? (int)(textarget - GL_TEXTURE_CUBE_MAP_POSITIVE_X) : 0;
    tex_t *x = tex_of(t); if (x && !x->target) tex_init_params(x, textarget == GL_TEXTURE_2D ? GL_TEXTURE_2D : GL_TEXTURE_CUBE_MAP);
    fb_attach(target, att, 1, t, level, face);
}
// A layer of an array texture or a slice of a 3D one
GLB(glFramebufferTextureLayer, void, GLenum target, GLenum att, GLuint t, GLint level, GLint layer) { fb_attach(target, att, 1, t, level, layer); }
GLB(glFramebufferTexture3D, void, GLenum target, GLenum att, GLenum textarget, GLuint t, GLint level, GLint z) { if (textarget != GL_TEXTURE_3D) { gl_error(GL_INVALID_ENUM); return; } fb_attach(target, att, 1, t, level, z); }   /*r73*/
GLB(glFramebufferRenderbuffer, void, GLenum target, GLenum att, GLenum rbt, GLuint r) { if (rbt != GL_RENDERBUFFER) { gl_error(GL_INVALID_ENUM); return; } fb_attach(target, att, 2, r, 0, 0); }   /*r71*/
GLB(glNamedFramebufferTexture, void, GLuint fb, GLenum att, GLuint t, GLint level) {
    fb_t *f = fb_of(fb);
    if (!f || !f->bound) { gl_error(GL_INVALID_OPERATION); return; }
    if (t) {
        tex_t *x = tex_of(t);
        if (!x || !x->target) { gl_error(GL_INVALID_VALUE); return; }
        if (x->target == GL_TEXTURE_BUFFER) { gl_error(GL_INVALID_OPERATION); return; }
        if (level < 0 || level >= MAXLV) { gl_error(GL_INVALID_VALUE); return; }
    }
    fb_attach_obj(fb, att, 1, t, t ? level : 0, 0, 1);
}

GL(glGetFramebufferAttachmentParameteriv, void, GLenum target, GLenum attachment, GLenum p, GLint *v) {
    if (!OUT_OK(v)) return;   /*r72*/
    if (target != GL_FRAMEBUFFER && target != GL_DRAW_FRAMEBUFFER && target != GL_READ_FRAMEBUFFER) { gl_error(GL_INVALID_ENUM); return; }
    GLuint fb = target == GL_READ_FRAMEBUFFER ? S.read_fb : S.fb;
    int format = -1, kind = 0, stencil = attachment == GL_STENCIL || attachment == GL_STENCIL_ATTACHMENT;
    const att_t *a = NULL;
    if (!fb) {
        kind = 0x8218;   // FRAMEBUFFER_DEFAULT
        if (attachment == GL_DEPTH || attachment == GL_STENCIL) format = F_D32FS8;
        else if (attachment == GL_FRONT || attachment == GL_BACK || attachment == 0x400 || attachment == 0x402) format = F_SRGBA8;
        else { gl_error(GL_INVALID_ENUM); return; }
    } else {
        fb_t *f = fb_of(fb);
        if (!f) { gl_error(GL_INVALID_OPERATION); return; }
        int col = color_index(fb, attachment);
        if (col > 0) a = &f->col[col - 1];
        else if (attachment == GL_DEPTH_ATTACHMENT) a = &f->depth;
        else if (attachment == GL_STENCIL_ATTACHMENT) a = &f->stencil;
        else if (attachment == GL_DEPTH_STENCIL_ATTACHMENT && att_same(f->depth, f->stencil)) a = &f->depth;
        else { gl_error(attachment == GL_DEPTH_STENCIL_ATTACHMENT ? GL_INVALID_OPERATION : GL_INVALID_ENUM); return; }
        if (a->kind == 1) { tex_t *t = a->tex; if (t) { kind = 0x1702; format = t->fmt; } }   // TEXTURE
        else if (a->kind == 2) { rb_t *r = a->rb; if (r) { kind = GL_RENDERBUFFER; format = r->fmt; } }
    }
    if (p == 0x8cd0) { *v = kind; return; }   // OBJECT_TYPE
    if (p == 0x8cd1 && a) { *v = kind ? (GLint)a->name : 0; return; }   // OBJECT_NAME
    if (p == 0x8cd2 && kind == 0x1702) { *v = a->level; return; }   // TEXTURE_LEVEL
    if (format < 0) { gl_error(GL_INVALID_OPERATION); return; }
    if (p >= 0x8212 && p <= 0x8217) {   // RED_SIZE through STENCIL_SIZE
        *v = !fb && p == 0x8216 && attachment == GL_DEPTH ? WIN_DEPTH_BITS : g_format_bits[format][p - 0x8212];
        return;
    }
    if (p == 0x8210) { *v = format == F_SRGBA8 ? 0x8c40 : GL_LINEAR; return; }   // COLOR_ENCODING, SRGB
    if (p == 0x8211) {   // COMPONENT_TYPE
        int floating = (format >= F_RGBA16F && format <= F_RG11B10F) || format == F_D32F || (fb && format == F_D32FS8);
        *v = stencil || color_is_uint(g_fmt[format].pf) ? GL_UNSIGNED_INT : floating ? GL_FLOAT : 0x8c17;   // UNSIGNED_NORMALIZED
        return;
    }
    gl_error(GL_INVALID_ENUM);
}
// A framebuffer's colour image: the texture, its level and its slice (a cube face or an array layer) or 3D slice
static id<MTLTexture> fb_color(GLuint fb, int draw, int *level, int *slice) {
    *level = *slice = 0;
    if (!fb) {
        if (draw < 0 ? !S.default_read : draw || !S.default_draw) return nil;
        if (!g_win.made) { int w, h; dm_vi_layer_size(&w, &h); win_make(w > 0 ? w : 1280, h > 0 ? h : 720); }
        return g_win.col[g_win.cur];
    }
    fb_t *f = fb_of(fb); uint64_t g = 0;
    if (!f) return nil;
    int index = draw < 0 ? f->read : f->draw[draw];
    if (!index) return nil;
    const att_t *a = &f->col[index - 1];
    *level = a->level; *slice = a->face;
    return att_tex(a, &g);
}
// glBlitFramebuffer of colour without scaling, flipping or a format change (LÖVE resolves multisampled canvases so); its last two arguments are on the stack, 64-bit here
typedef struct { GLint s[4], d[4]; GLbitfield mask; } blit_args;
static void blit_impl(const blit_args *a) __attribute__((used));
BIGSTUB(blit_impl);
static void blit_impl(const blit_args *a) {
    @autoreleasepool {
        if (a->mask & ~GL_COLOR_BUFFER_BIT) RED1("glBlitFramebuffer of depth or stencil not implemented");
        if (!(a->mask & GL_COLOR_BUFFER_BIT)) return;
        if (g_pend_clear.bits) clears_flush();
        int sl, ss; id<MTLTexture> src = fb_color(S.read_fb, -1, &sl, &ss);
        /* En 64 bits: s[2]-s[0] desbordaba en int; y sin clampar, un
         * rectángulo fuera de la imagen llegaba a copyFromTexture. */
        int64_t w = (int64_t)a->s[2] - a->s[0], h = (int64_t)a->s[3] - a->s[1];
        if (!src || w <= 0 || h <= 0 || w != (int64_t)a->d[2] - a->d[0] || h != (int64_t)a->d[3] - a->d[1]) {
            RED1("glBlitFramebuffer with scaling, flipping or a format change not implemented"); return;
        }
        id<MTLTexture> dst[NGL_COLORS]; int dl[NGL_COLORS], ds[NGL_COLORS];
        int64_t sx = a->s[0], sy = a->s[1], dx = a->d[0], dy = a->d[1];
        if (!att_tex_ok(src, sl, ss)) return;   /* r44: nivel/cara origen y destino sin revalidar */
        int64_t sw = umax(1, (uint32_t)src.width >> sl), sh = umax(1, (uint32_t)src.height >> sl);
        for (int i = 0; i < NGL_COLORS; i++) {
            dst[i] = fb_color(S.fb, i, &dl[i], &ds[i]);
            if (dst[i] && !att_tex_ok(dst[i], dl[i], ds[i])) return;
            /* r60: MSAA -> 1 muestra es el resolve que GL manda hacer con
             * este blit (antes el renderbuffer ni era MSAA); el resto de
             * cambios de muestras sigue sin implementarse. */
            if (dst[i] && (src.pixelFormat != dst[i].pixelFormat ||
                           (src.sampleCount != dst[i].sampleCount && !(src.sampleCount > 1 && dst[i].sampleCount == 1)))) {
                RED1("glBlitFramebuffer with a format or sample count change not implemented"); return;
            }
        }
        /* Clamp común a origen y a cada destino (GL recorta; Metal no). */
        int64_t ox = 0, oy = 0;
        if (sx < 0) ox = -sx; if (dx < 0 && -dx > ox) ox = -dx;
        if (sy < 0) oy = -sy; if (dy < 0 && -dy > oy) oy = -dy;
        sx += ox; dx += ox; w -= ox; sy += oy; dy += oy; h -= oy;
        if (w > sw - sx) w = sw - sx;
        if (h > sh - sy) h = sh - sy;
        for (int i = 0; i < NGL_COLORS; i++) if (dst[i]) {
            int64_t dw = umax(1, (uint32_t)dst[i].width >> dl[i]), dh = umax(1, (uint32_t)dst[i].height >> dl[i]);
            if (w > dw - dx) w = dw - dx;
            if (h > dh - dy) h = dh - dy;
        }
        if (w <= 0 || h <= 0) return;
        pass_end();
        if (src.sampleCount > 1) {   /* r60: resolve, como el gemelo VK (resolve_image) */
            for (int i = 0; i < NGL_COLORS; i++) if (dst[i]) {
                int64_t dw = umax(1, (uint32_t)dst[i].width >> dl[i]), dh = umax(1, (uint32_t)dst[i].height >> dl[i]);
                int full = !sx && !sy && !dx && !dy && w == sw && h == sh && sw == dw && sh == dh;
                id<MTLTexture> target = dst[i];
                if (!full) {   // Metal resuelve la imagen entera; el rectángulo pedido se copia después
                    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:src.pixelFormat width:(NSUInteger)sw height:(NSUInteger)sh mipmapped:NO];
                    td.storageMode = MTLStorageModePrivate; td.usage = MTLTextureUsageRenderTarget;
                    target = [g_dev newTextureWithDescriptor:td];
                    if (!target) { RED1("cannot allocate partial resolve texture"); continue; }
                }
                MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
                MTLRenderPassColorAttachmentDescriptor *ca = rp.colorAttachments[0];
                ca.texture = src; ca.level = sl; ca.slice = ss;
                ca.resolveTexture = target; ca.resolveLevel = full ? dl[i] : 0; ca.resolveSlice = full ? ds[i] : 0;
                ca.loadAction = MTLLoadActionLoad; ca.storeAction = MTLStoreActionStoreAndMultisampleResolve;
                [[cb_get() renderCommandEncoderWithDescriptor:rp] endEncoding];
                if (!full) {
                    id<MTLBlitCommandEncoder> b = [cb_get() blitCommandEncoder];
                    [b copyFromTexture:target sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake((NSUInteger)sx, (NSUInteger)sy, 0) sourceSize:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1)
                             toTexture:dst[i] destinationSlice:dst[i].textureType == MTLTextureType3D ? 0 : ds[i] destinationLevel:dl[i]
                     destinationOrigin:MTLOriginMake((NSUInteger)dx, (NSUInteger)dy, dst[i].textureType == MTLTextureType3D ? ds[i] : 0)];
                    [b endEncoding];
                }
                g_n_blit++;
            }
            return;
        }
        id<MTLBlitCommandEncoder> b = [cb_get() blitCommandEncoder];
        for (int i = 0; i < NGL_COLORS; i++) if (dst[i]) {
            /* r45: en 3D la cara guardada es el plano (origin.z, slice 0),
             * como ya hacía tex_copy; como slice era inválido/otra capa. */
            int svol = src.textureType == MTLTextureType3D, dvol = dst[i].textureType == MTLTextureType3D;
            [b copyFromTexture:src sourceSlice:svol ? 0 : ss sourceLevel:sl sourceOrigin:MTLOriginMake((NSUInteger)sx, (NSUInteger)sy, svol ? ss : 0) sourceSize:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1)
                     toTexture:dst[i] destinationSlice:dvol ? 0 : ds[i] destinationLevel:dl[i] destinationOrigin:MTLOriginMake((NSUInteger)dx, (NSUInteger)dy, dvol ? ds[i] : 0)];
        }
        [b endEncoding]; g_n_blit++;
    }
}
GL_SPLIT_STACK(glBlitFramebuffer, void, 16, GLint sx0, GLint sy0, GLint sx1, GLint sy1, GLint dx0, GLint dy0, GLint dx1, GLint dy1, uint64_t mask, uint64_t filter) {
    if (mask & ~0x4500u) { gl_error(GL_INVALID_VALUE); return; }   /*r71: bits fuera de COLOR|DEPTH|STENCIL*/
    if (filter != GL_NEAREST && filter != GL_LINEAR) { gl_error(GL_INVALID_ENUM); return; }   /*r71*/
    if ((mask & 0x500u) && filter == GL_LINEAR) { gl_error(GL_INVALID_OPERATION); return; }   /*r71: depth/stencil con LINEAR*/
    blit_args a = {{sx0, sy0, sx1, sy1}, {dx0, dy0, dx1, dy1}, (GLbitfield)mask}; ((void (*)(const blit_args *))(const void *)blit_impl_bs)(&a);
}
GL(glResolveMultisampleFramebufferAPPLE, void, void) { RED1("glResolveMultisampleFramebufferAPPLE not implemented"); }

// Image copies name the source and destination directly, with no framebuffer or texture binding.
typedef struct { GLuint name; GLenum target; GLint level, x, y, z; } copy_image_t;
typedef struct { copy_image_t src, dst; GLsizei w, h, d; } copy_image_args;
static id<MTLTexture> copy_image_tex(const copy_image_t *a, const fmt_t **fmt) {
    id<MTLTexture> image;
    if (a->target == GL_RENDERBUFFER) {
        rb_t *rb = rb_of(a->name);
        if (rb) *fmt = &g_fmt[rb->fmt];
        image = rb ? rb->tex : nil;
    } else {
        tex_t *t = tex_of(a->name);
        if (!t || t->target != a->target || (!t->made && !tex_make(t, 0))) return nil;
        t->use = g_serial;
        *fmt = &g_fmt[t->fmt];
        image = t->tex;
    }
    if (!image || a->level < 0 || (NSUInteger)a->level >= image.mipmapLevelCount ||
        a->x < 0 || a->y < 0 || a->z < 0) return nil;
    return image;
}
static MTLSize copy_image_extent(const copy_image_t *a, id<MTLTexture> t, uint64_t w, uint64_t h, unsigned d, const fmt_t *f) {
    uint32_t tw = umax(1, (uint32_t)t.width >> a->level), th = umax(1, (uint32_t)t.height >> a->level);
    uint64_t depth = a->target == GL_TEXTURE_3D ? umax(1, (uint32_t)t.depth >> a->level) :
                     a->target == GL_TEXTURE_CUBE_MAP ? 6 : t.arrayLength;
    if (a->x % f->bw || a->y % f->bh || a->x >= tw || a->y >= th || (uint64_t)a->z + d > depth) return MTLSizeMake(0, 0, 0);
    uint32_t rw = tw - (uint32_t)a->x, rh = th - (uint32_t)a->y;
    // The last compressed block can cover the edge padding outside the logical level.
    if (w > rw + (f->bw - rw % f->bw) % f->bw || h > rh + (f->bh - rh % f->bh) % f->bh) return MTLSizeMake(0, 0, 0);
    w = w > rw ? rw : w; h = h > rh ? rh : h;
    if ((w % f->bw && w != rw) || (h % f->bh && h != rh)) return MTLSizeMake(0, 0, 0);
    return MTLSizeMake(w, h, 1);
}
static void copy_image_impl(const copy_image_args *a) __attribute__((used));
BIGSTUB(copy_image_impl);
static void copy_image_impl(const copy_image_args *a) {
    @autoreleasepool {
        if (a->w < 0 || a->h < 0 || a->d < 0) { gl_error_at(GL_INVALID_VALUE, "glCopyImageSubData"); return; }
        if (!a->w || !a->h || !a->d) return;
        if (g_pend_clear.bits) clears_flush();
        const fmt_t *sf = NULL, *df = NULL;
        id<MTLTexture> src = copy_image_tex(&a->src, &sf), dst = copy_image_tex(&a->dst, &df);
        if (!src || !dst) { gl_error_at(GL_INVALID_VALUE, "glCopyImageSubData"); return; }
        int through_buffer = src.pixelFormat != dst.pixelFormat;
        int block_copy = (sf->kind == K_BLOCK && df->kind == K_COL) || (sf->kind == K_COL && df->kind == K_BLOCK);
        if ((through_buffer && (!block_copy || sf->bytes != df->bytes)) || src.sampleCount != dst.sampleCount) {
            RED1("glCopyImageSubData between Metal formats %lu and %lu not implemented", (unsigned long)src.pixelFormat, (unsigned long)dst.pixelFormat);
            gl_error_at(GL_INVALID_OPERATION, "glCopyImageSubData"); return;
        }
        uint64_t bw = ((uint64_t)a->w + sf->bw - 1) / sf->bw, bh = ((uint64_t)a->h + sf->bh - 1) / sf->bh;
        MTLSize ss = copy_image_extent(&a->src, src, a->w, a->h, a->d, sf);
        MTLSize ds = copy_image_extent(&a->dst, dst, block_copy ? bw * df->bw : a->w, block_copy ? bh * df->bh : a->h, a->d, df);
        if (!ss.width || !ds.width || (!through_buffer && (ss.width != ds.width || ss.height != ds.height))) {
            gl_error_at(GL_INVALID_VALUE, "glCopyImageSubData"); return;
        }
        int svol = a->src.target == GL_TEXTURE_3D, dvol = a->dst.target == GL_TEXTURE_3D;
        int layers = !through_buffer && svol && dvol ? 1 : a->d;
        ss.depth = a->d / layers;
        size_t pitch = bw * sf->bytes, image_bytes = pitch * bh, off = 0;
        id<MTLBuffer> staging = through_buffer ? arena_alloc(image_bytes, &off) : nil;
        if (through_buffer && !staging) { gl_error_at(GL_OUT_OF_MEMORY, "glCopyImageSubData"); return; }
        pass_end();
        id<MTLBlitCommandEncoder> b = [cb_get() blitCommandEncoder];
        for (int i = 0; i < layers; i++) {
            int sz = a->src.z + i, dz = a->dst.z + i;
            MTLOrigin so = MTLOriginMake(a->src.x, a->src.y, svol ? sz : 0), dest = MTLOriginMake(a->dst.x, a->dst.y, dvol ? dz : 0);
            if (staging) {
                // A GL texel in the uncompressed image stores the bytes of one compressed block.
                [b copyFromTexture:src sourceSlice:svol ? 0 : sz sourceLevel:a->src.level sourceOrigin:so sourceSize:ss
                          toBuffer:staging destinationOffset:off destinationBytesPerRow:pitch destinationBytesPerImage:image_bytes];
                [b copyFromBuffer:staging sourceOffset:off sourceBytesPerRow:pitch sourceBytesPerImage:image_bytes sourceSize:ds
                         toTexture:dst destinationSlice:dvol ? 0 : dz destinationLevel:a->dst.level destinationOrigin:dest];
            } else {
                [b copyFromTexture:src sourceSlice:svol ? 0 : sz sourceLevel:a->src.level sourceOrigin:so sourceSize:ss
                         toTexture:dst destinationSlice:dvol ? 0 : dz destinationLevel:a->dst.level destinationOrigin:dest];
            }
        }
        [b endEncoding]; g_n_blit++;
    }
}
GL_SPLIT_STACK(glCopyImageSubData, void, 56, GLuint sn, GLenum st, GLint sl, GLint sx, GLint sy, GLint sz, GLuint dn, GLenum dt,
   int64_t dl, int64_t dx, int64_t dy, int64_t dz, int64_t w, int64_t h, int64_t d) {
    // The guest ABI uses 8-byte slots for integer arguments on the stack.
    copy_image_args a = {{sn, st, sl, sx, sy, sz}, {dn, dt, (GLint)dl, (GLint)dx, (GLint)dy, (GLint)dz}, (GLsizei)w, (GLsizei)h, (GLsizei)d};
    ((void (*)(const copy_image_args *))(const void *)copy_image_impl_bs)(&a);
}
// glCopyTexSubImage2D: a rectangle of the read framebuffer's colour image into a texture level, in command order (a blit after the draws so far). Both are stored bottom row
// first, so the rows go across as they are; the part outside the framebuffer is left as it was (GL leaves it undefined). DOOM 3 copies each frame's lit picture into its
// _currentRender texture this way and draws it back for the post effects, which cover the screen in black without the copy
static void tex_copy(GLenum target, GLint level, GLint xo, GLint yo, GLint zo, GLint x, GLint y, GLsizei w, GLsizei h) {
    tex_t *t = bound_tex(target);
    int face = target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z ? (int)(target - GL_TEXTURE_CUBE_MAP_POSITIVE_X) :
               target == GL_TEXTURE_2D_ARRAY ? zo : 0;
    const char *name = target == GL_TEXTURE_3D || target == GL_TEXTURE_2D_ARRAY ? "glCopyTexSubImage3D" : "glCopyTexSubImage2D";
    if (!t || level < 0 || level >= MAXLV || xo < 0 || yo < 0 || zo < 0 || w < 0 || h < 0) { gl_error_at(GL_INVALID_VALUE, name); return; }
    if (g_pend_clear.bits) clears_flush();
    int sl, ss; id<MTLTexture> src = fb_color(S.read_fb, -1, &sl, &ss);
    if (!t->made && !tex_make(t, 0)) return;
    if (!src || !t->tex || level >= t->levels) { RED1("%s with no colour image to read or no texture level to write", name); return; }
    uint32_t d = target == GL_TEXTURE_3D ? umax(1, t->d >> level) : target == GL_TEXTURE_2D_ARRAY ? t->d : 1;
    if ((uint32_t)zo >= d) { gl_error_at(GL_INVALID_VALUE, name); return; }
    uint32_t sw = umax(1, (uint32_t)src.width >> sl), sh = umax(1, (uint32_t)src.height >> sl), tw = umax(1, t->w >> level), th = umax(1, t->h >> level);
    if (x < 0) { int64_t nxo = (int64_t)xo - x, nw = (int64_t)w + x; if (nw <= 0) return; xo = nxo > INT32_MAX ? INT32_MAX : (GLint)nxo; w = (GLsizei)nw; x = 0; }   /* xo-x desbordaba en int */
    if (y < 0) { int64_t nyo = (int64_t)yo - y, nh = (int64_t)h + y; if (nh <= 0) return; yo = nyo > INT32_MAX ? INT32_MAX : (GLint)nyo; h = (GLsizei)nh; y = 0; }
    if (w <= 0 || h <= 0) return;
    w = (GLsizei)umin((uint32_t)w, umin(sw - umin((uint32_t)x, sw), tw - umin((uint32_t)xo, tw))); h = (GLsizei)umin((uint32_t)h, umin(sh - umin((uint32_t)y, sh), th - umin((uint32_t)yo, th)));
    if (w <= 0 || h <= 0) return;
    if (src.pixelFormat != t->tex.pixelFormat || src.sampleCount != t->tex.sampleCount) {
        RED1("%s from a %lu image into a %lu texture: only the same format is copied", name, (unsigned long)src.pixelFormat, (unsigned long)t->tex.pixelFormat); return;
    }
    pass_end();
    id<MTLBlitCommandEncoder> b = [cb_get() blitCommandEncoder];
    int volume = src.textureType == MTLTextureType3D;
    [b copyFromTexture:src sourceSlice:volume ? 0 : ss sourceLevel:sl sourceOrigin:MTLOriginMake(x, y, volume ? ss : 0) sourceSize:MTLSizeMake(w, h, 1)
             toTexture:t->tex destinationSlice:face destinationLevel:level destinationOrigin:MTLOriginMake(xo, yo, target == GL_TEXTURE_3D ? zo : 0)];
    [b endEncoding]; g_n_blit++; t->use = g_serial;
}
GLB(glCopyTexSubImage2D, void, GLenum target, GLint level, GLint xo, GLint yo, GLint x, GLint y, GLsizei w, GLsizei h) {
    @autoreleasepool { tex_copy(target, level, xo, yo, 0, x, y, w, h); }
}
typedef struct { GLenum target; GLint lv, xo, yo, zo, x, y; GLsizei w, h; } copy_slice_args;
static void copy_slice_impl(const copy_slice_args *a) __attribute__((used));
BIGSTUB(copy_slice_impl);
static void copy_slice_impl(const copy_slice_args *a) {
    @autoreleasepool { tex_copy(a->target, a->lv, a->xo, a->yo, a->zo, a->x, a->y, a->w, a->h); }
}
GL_SPLIT_STACK(glCopyTexSubImage3D, void, 8, GLenum target, GLint lv, GLint xo, GLint yo, GLint zo, GLint x, GLint y, GLsizei w, GLsizei h) {
    if (target != GL_TEXTURE_3D && target != GL_TEXTURE_2D_ARRAY) { gl_error(GL_INVALID_ENUM); return; }
    copy_slice_args a = {target, lv, xo, yo, zo, x, y, w, h};
    ((void (*)(const copy_slice_args *))(const void *)copy_slice_impl_bs)(&a);
}
// glCopyTexImage2D: the level (re)defined at the copy's size, in the read image's format when the internal format names the same one (a texture the copy keeps
// remaking at one size keeps its Metal texture, tex_image), then filled as glCopyTexSubImage2D does
GLB(glCopyTexImage2D, void, GLenum target, GLint level, GLenum ifmt, GLint x, GLint y, GLsizei w, GLsizei h, GLint border) {
    @autoreleasepool {
        int cv, f = fmt_pick((GLint)ifmt, GL_RGBA, GL_UNSIGNED_BYTE, &cv);
        if (f < 0 || g_fmt[f].kind == K_BLOCK) { RED1("glCopyTexImage2D into internal format %#x not implemented", ifmt); return; }
        /* r38: sin la cota de sus hermanas, w/h guest enormes fijaban t->w/t->h y el descriptor Metal recibía un tamaño imposible (excepción) */
        if (level < 0 || level >= MAXLV || w <= 0 || h <= 0 || border || (uint32_t)w > (16384u >> level) || (uint32_t)h > (16384u >> level)) { gl_error(GL_INVALID_VALUE); return; }
        tex_image(tex_image_bound(target), target, level, ifmt, f, (uint32_t)w, (uint32_t)h, 1, NULL, fmt_pitch(f, (uint32_t)w));
        tex_copy(target, level, 0, 0, 0, x, y, w, h);
    }
}
// glReadPixels: everything recorded so far runs first (the frame's command buffer is committed and waited for), then the rows are copied out as GL lays them, bottom row first,
// which is how this layer stores them. RGBA / unsigned byte from an RGBA8 or BGRA8 image (LÖVE's Canvas:newImageData and screenshots)
typedef struct { GLint x, y; GLsizei w, h; GLenum format, type; void *data; GLenum target; GLint level; } readpix_args;
static void readpix_impl(const readpix_args *a) __attribute__((used));
BIGSTUB(readpix_impl);
static void readpix_impl(const readpix_args *a) {
    @autoreleasepool {
        buf_t *pb = S.pack_buf.obj;
        const char *fn = a->target ? "glGetTexImage" : "glReadPixels";
        if (!a->target && (a->w < 0 || a->h < 0)) { gl_error_at(GL_INVALID_VALUE, fn); return; }   /*r71*/
        if ((!pb && !a->data) || (!a->target && (!a->w || !a->h))) { if (!pb && !a->data && (a->target || (a->w && a->h))) gl_error_at(GL_INVALID_VALUE, fn); return; }   /*r73*/
        int lv, sl;
        id<MTLTexture> src;
        readpix_args tex = *a;
        if (!a->target) src = fb_color(S.read_fb, -1, &lv, &sl);
        else {
            int cube = a->target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && a->target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z;
            if (a->target != GL_TEXTURE_2D && !cube) { if (!tex_tgt_unimpl(a->target) && a->target != GL_TEXTURE_3D && a->target != GL_TEXTURE_2D_ARRAY && a->target != GL_TEXTURE_CUBE_MAP && a->target != GL_TEXTURE_BUFFER) gl_error(GL_INVALID_ENUM); RED1("glGetTexImage target %#x not implemented", a->target); return; }   /*r73*/
            if (g_pend_clear.bits) clears_flush();
            tex_t *t = bound_tex(a->target);
            if (!t || (!t->made && !tex_make(t, 0))) return;
            lv = a->level; sl = cube ? (int)(a->target - GL_TEXTURE_CUBE_MAP_POSITIVE_X) : 0;
            if (lv < 0 || lv >= t->levels) { gl_error(GL_INVALID_VALUE); return; }
            src = t->tex;
            tex.w = (GLsizei)umax(1, t->w >> lv); tex.h = (GLsizei)umax(1, t->h >> lv);
            a = &tex;
        }
        /* r60: leer píxeles de un framebuffer MSAA es INVALID_OPERATION en
         * GL (primero resolve con blit) y copyFromTexture sobre una textura
         * multisample aborta en Metal. */
        if (src && src.sampleCount > 1) { RED1("%s from a multisampled framebuffer: resolve it with glBlitFramebuffer first", fn); gl_error_at(GL_INVALID_OPERATION, fn); return; }
        MTLPixelFormat pf = src.pixelFormat;
        int bgra = pf == MTLPixelFormatBGRA8Unorm, bytes = 0;
        int decompress = src.textureType == MTLTextureType2D &&
            (pf == MTLPixelFormatBC1_RGBA || pf == MTLPixelFormatBC2_RGBA || pf == MTLPixelFormatBC3_RGBA || pf == MTLPixelFormatBC4_RUnorm);
        decompress &= a->format == GL_RGBA && a->type == GL_UNSIGNED_BYTE;
        if (a->format == GL_RGBA && a->type == GL_UNSIGNED_BYTE && (pf == MTLPixelFormatRGBA8Unorm || pf == MTLPixelFormatRGBA8Unorm_sRGB || bgra)) bytes = 4;
        if (a->format == GL_RGBA && a->type == GL_HALF_FLOAT && pf == MTLPixelFormatRGBA16Float) bytes = 8;
        if (a->format == GL_RGBA && a->type == GL_FLOAT && pf == MTLPixelFormatRGBA32Float) bytes = 16;
        if (decompress) bytes = 4;
        if (a->format == GL_RED_INTEGER && a->type == GL_UNSIGNED_SHORT && pf == MTLPixelFormatR16Uint) bytes = 2;
        if (a->type == GL_UNSIGNED_INT) {
            if (a->format == GL_RG_INTEGER && pf == MTLPixelFormatRG32Uint) bytes = 8;
            if (a->format == GL_RGBA_INTEGER && pf == MTLPixelFormatRGBA32Uint) bytes = 16;
        }
        if (!bytes) {
            { GLenum f = a->format, t = a->type; int fok = (f >= 0x1900 && f <= 0x1908) || f == 0x80e0 || f == 0x80e1 || (f >= 0x8d94 && f <= 0x8d9b) || f == GL_DEPTH_STENCIL;
              int tok = (t >= 0x1400 && t <= 0x1406) || t == GL_HALF_FLOAT || (t >= 0x8033 && t <= 0x8038) || (t >= 0x8363 && t <= 0x8368) || t == GL_UNSIGNED_INT_24_8 || t == 0x8c3b || t == 0x8dad;
              if (!fok || !tok) gl_error_at(GL_INVALID_ENUM, fn); }   /*r73*/
            RED1("%s(%#x, %#x) of a %lu image not implemented", fn,
                 a->format, a->type, src ? (unsigned long)src.pixelFormat : 0ul); return;
        }
        /* Clamp a la imagen: GL permite leer parcialmente fuera, Metal
         * no (excepción). Lo de fuera queda sin tocar en el destino.
         * r45: nivel/cara guardados del attachment sin revalidar contra
         * la textura real (redefinida tras el attach): copyFromTexture
         * recibía level/slice fuera de la textura. */
        if (!att_tex_ok(src, lv, sl)) return;
        int64_t iw = umax(1, (uint32_t)src.width >> lv), ih = umax(1, (uint32_t)src.height >> lv);
        int64_t cx = a->x < 0 ? 0 : a->x, cy = a->y < 0 ? 0 : a->y;
        int64_t cw = (int64_t)a->x + a->w > iw ? iw - cx : (int64_t)a->x + a->w - cx;
        int64_t ch = (int64_t)a->y + a->h > ih ? ih - cy : (int64_t)a->y + a->h - cy;
        if (cw <= 0 || ch <= 0) return;
        int clipped = cx != a->x || cy != a->y || cw != a->w || ch != a->h;
        size_t pitch = (size_t)a->w * bytes;
        size_t dp = (size_t)(S.px[2] ? S.px[2] : a->w) * bytes;   /*r70*/
        dp = (dp + S.pack_align - 1) / S.pack_align * S.pack_align;
        size_t cpitch = (size_t)cw * bytes;
        size_t pbo_off = pb ? (size_t)(uintptr_t)a->data : 0;
        if (pb) {
            /* r46: w/h guest sin clamp dimensionaban need: (h-1)*dp
             * envolvía size_t (p. ej. w=h=2^30, 16 B/px: need=0) y el
             * bucle de filas escribía a dst+r*dp fuera del PBO host. */
            size_t need = 0;
            if (__builtin_mul_overflow((size_t)(a->h - 1 + S.px[3]), dp, &need) ||   /*r70*/
                __builtin_add_overflow(need, pitch + (size_t)S.px[4] * bytes, &need) ||
                !pb->mb || pbo_off > pb->size || need > pb->size - pbo_off) { gl_error_at(GL_INVALID_OPERATION, fn); return; }
        }
        if (g_pend_clear.bits) clears_flush();
        // Direct GPU blit into GL_PIXEL_PACK_BUFFER avoids stalling the frame on double-buffered async readbacks (Barony's HDR exposure PBOs);
        // glMapBuffer / glMapBufferRange / glGetBufferSubData synchronize on pb->write_use when the CPU reads the buffer.
        if (pb && !bgra && !decompress && dp == pitch && !clipped && !S.px[3] && !S.px[4] && !S.px[9]) {   /* r70 */
            dm_gfx_enter();
            pass_end();
            id<MTLCommandBuffer> cb = cb_get();
            id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
            int vol = src.textureType == MTLTextureType3D;   /* r45: plano 3D en origin.z */
            [b copyFromTexture:src sourceSlice:vol ? 0 : sl sourceLevel:lv sourceOrigin:MTLOriginMake(a->x, a->y, vol ? sl : 0) sourceSize:MTLSizeMake(a->w, a->h, 1) toBuffer:pb->mb destinationOffset:pbo_off
                destinationBytesPerRow:pitch destinationBytesPerImage:pitch * a->h];
            [b endEncoding];
            pb->use = pb->write_use = g_serial;
            dm_gfx_leave();
            return;
        }
        id<MTLBuffer> out = [g_dev newBufferWithLength:cpitch * (size_t)ch options:MTLResourceStorageModeShared];
        if (!out) { gl_error_at(GL_OUT_OF_MEMORY, fn); return; }
        static id<MTLComputePipelineState> decode;
        if (decompress && !decode) {
            id<MTLFunction> fn_dec = [g_util newFunctionWithName:@"read_bc_rgba8"];
            if (!fn_dec) { RED1("compressed texture readback kernel is missing"); return; }
            NSError *error = nil;
            decode = [g_dev newComputePipelineStateWithFunction:fn_dec error:&error];
            if (!decode) { RED1("compressed texture readback: %s", error.localizedDescription.UTF8String); return; }
        }
        dm_gfx_enter();
        pass_end();
        id<MTLCommandBuffer> cb = cb_get();
        if (decompress) {
            id<MTLComputeCommandEncoder> c = [cb computeCommandEncoder];
            uint32_t region[] = {(uint32_t)cx, (uint32_t)cy, (uint32_t)cw, (uint32_t)ch}, level = (uint32_t)lv;
            [c setComputePipelineState:decode]; [c setTexture:src atIndex:0]; [c setBuffer:out offset:0 atIndex:0];
            [c setBytes:region length:sizeof region atIndex:1]; [c setBytes:&level length:sizeof level atIndex:2];
            [c dispatchThreads:MTLSizeMake((NSUInteger)cw, (NSUInteger)ch, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
            [c endEncoding];
        } else {
            id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
            int vol = src.textureType == MTLTextureType3D;   /* r45 */
            [b copyFromTexture:src sourceSlice:vol ? 0 : sl sourceLevel:lv sourceOrigin:MTLOriginMake((NSUInteger)cx, (NSUInteger)cy, vol ? sl : 0) sourceSize:MTLSizeMake((NSUInteger)cw, (NSUInteger)ch, 1) toBuffer:out destinationOffset:0
                destinationBytesPerRow:cpitch destinationBytesPerImage:cpitch * (size_t)ch];
            [b endEncoding];
        }
        cb_commit(); [cb waitUntilCompleted];
        dm_gfx_leave();
        if (cb.status != MTLCommandBufferStatusCompleted) return;
        uint8_t *dst = pb ? (uint8_t *)pb->mb.contents + pbo_off : (uint8_t *)a->data;
        if (pb) pb->write_use = 0;
        dst += (size_t)S.px[3] * dp + (size_t)S.px[4] * bytes;   /* r70 */
        for (int64_t r = 0; r < ch; r++) {
            uint8_t *d = dst + (cy - a->y + r) * (int64_t)dp + (cx - a->x) * bytes; const uint8_t *s = (const uint8_t *)out.contents + r * (int64_t)cpitch;
            if (!bgra) memcpy(d, s, cpitch);
            else for (int64_t x = 0; x < cw; x++) { d[4 * x] = s[4 * x + 2]; d[4 * x + 1] = s[4 * x + 1]; d[4 * x + 2] = s[4 * x]; d[4 * x + 3] = s[4 * x + 3]; }
            if (S.px[9]) { int tb = a->type == GL_UNSIGNED_BYTE ? 1 : a->type == GL_HALF_FLOAT || a->type == GL_UNSIGNED_SHORT ? 2 : 4;   /*r70*/
                for (size_t i = 0; i + tb <= cpitch; i += tb) for (int b = 0; b < tb / 2; b++) { uint8_t t = d[i + b]; d[i + b] = d[i + tb - 1 - b]; d[i + tb - 1 - b] = t; } }
        }
    }
}
GL(glReadPixels, void, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLenum type, void *data) {
    readpix_args a = {x, y, w, h, format, type, data, 0, 0}; ((void (*)(const readpix_args *))(const void *)readpix_impl_bs)(&a);
}
GL(glGetTexLevelParameteriv, void, GLenum target, GLint level, GLenum p, GLint *value) {
    if (!OUT_OK(value)) return;   /*r72*/
    tex_t *t = bound_tex(target);
    if (!t && !unit_slot(S.unit, target) && !tex_tgt_unimpl(target)) return;   /*r73*/
    if (level < 0 || level >= MAXLV) { gl_error(GL_INVALID_VALUE); return; }
    int defined = t && t->fmt >= 0 && (level < t->levels || level < t->slevels || (t->defined & (1u << level)));
    uint32_t w = defined ? umax(1, t->w >> level) : 0, h = defined ? umax(1, t->h >> level) : 0;
    uint32_t d = !defined ? 0 : target == GL_TEXTURE_3D ? umax(1, t->d >> level) : target == GL_TEXTURE_2D_ARRAY ? t->d : 1;
    int compressed = defined && g_fmt[t->fmt].kind == K_BLOCK;
    switch (p) {
        case 0x1000: *value = (GLint)w; return;   // TEXTURE_WIDTH
        case 0x1001: *value = (GLint)h; return;   // TEXTURE_HEIGHT
        case 0x8071: *value = (GLint)d; return;   // TEXTURE_DEPTH
        case 0x1003: *value = defined ? t->ifmt : GL_RGBA; return;   // TEXTURE_INTERNAL_FORMAT
        case 0x86a1: *value = compressed; return;   // TEXTURE_COMPRESSED
        case 0x86a0:   // TEXTURE_COMPRESSED_IMAGE_SIZE
            if (!compressed) { gl_error(GL_INVALID_OPERATION); return; }
            *value = (GLint)(fmt_pitch(t->fmt, w) * fmt_rows(t->fmt, h) * d); return;
    }
    gl_error(GL_INVALID_ENUM);
}
GLB(glGetCompressedTexImage, void, GLenum target, GLint level, void *data) {
    tex_t *t = bound_tex(target);
    if (!t || (!t->made && !tex_make(t, 0)) || !t->tex || g_fmt[t->fmt].kind != K_BLOCK) { gl_error(GL_INVALID_OPERATION); return; }
    if (level < 0 || level >= t->levels) { gl_error(GL_INVALID_VALUE); return; }
    buf_t *pb = S.pack_buf.obj;
    if (!pb && !data) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    @autoreleasepool {
        uint32_t w = umax(1, t->w >> level), h = umax(1, t->h >> level);
        size_t pitch = fmt_pitch(t->fmt, w), image = pitch * fmt_rows(t->fmt, h);
        int cube = target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z;
        NSUInteger face = cube ? target - GL_TEXTURE_CUBE_MAP_POSITIVE_X : 0;
        NSUInteger layers = target == GL_TEXTURE_2D_ARRAY ? t->d : 1;
        /* r47: con PIXEL_PACK_BUFFER ligado, data es un offset en el buffer,
         * no un puntero: el memcpy final escribía en esa dirección baja
         * (readpix_impl sí lo resolvía). */
        size_t pbo_off = pb ? (size_t)(uintptr_t)data : 0;
        if (pb && (!pb->mb || pbo_off > pb->size || image * layers > pb->size - pbo_off)) { gl_error(GL_INVALID_OPERATION); return; }
        id<MTLBuffer> out = [g_dev newBufferWithLength:image * layers options:MTLResourceStorageModeShared];
        if (!out) { gl_error(GL_OUT_OF_MEMORY); return; }
        if (g_pend_clear.bits) clears_flush();
        dm_gfx_enter();
        pass_end();
        id<MTLCommandBuffer> cb = cb_get();
        id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
        for (NSUInteger i = 0; i < layers; i++) {
            [b copyFromTexture:t->tex sourceSlice:face + i sourceLevel:level sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1)
                      toBuffer:out destinationOffset:i * image destinationBytesPerRow:pitch destinationBytesPerImage:image];
        }
        [b endEncoding];
        cb_commit(); [cb waitUntilCompleted];
        dm_gfx_leave();
        if (cb.status == MTLCommandBufferStatusCompleted) memcpy(pb ? (uint8_t *)pb->mb.contents + pbo_off : (uint8_t *)data, out.contents, image * layers);
    }
}
GLB(glGetTexImage, void, GLenum target, GLint level, GLenum format, GLenum type, void *data) {
    if (!target) { gl_error(GL_INVALID_ENUM); return; }
    readpix_args a = {.format = format, .type = type, .data = data, .target = target, .level = level};
    readpix_impl(&a);
}
/* r65: readback acotado (core 4.5, KHR_robustness) ausente: si el
 * destino declarado no cabe, INVALID_OPERATION sin escribir nada,
 * en vez de saltar a nulo o desbordar el buffer del guest. */
static size_t pix_need(GLsizei w, GLsizei h, GLenum format, GLenum type) {
    int comps = format == GL_RGBA || format == GL_BGRA || format == GL_RGBA_INTEGER ? 4
              : format == GL_RGB || format == GL_BGR ? 3
              : format == GL_RG || format == GL_RG_INTEGER ? 2 : 1;
    int tb = type == GL_UNSIGNED_BYTE || type == GL_BYTE ? 1
           : type == GL_UNSIGNED_SHORT || type == GL_SHORT || type == GL_HALF_FLOAT ? 2
           : type == GL_DOUBLE ? 8 : 4;
    if (w <= 0 || h <= 0) return 0;
    size_t row = (size_t)w * comps * tb;
    size_t dp = (size_t)(S.px[2] ? S.px[2] : w) * comps * tb;   /* r70 */
    dp = (dp + S.pack_align - 1) / S.pack_align * S.pack_align;
    size_t need;
    if (__builtin_mul_overflow((size_t)(h - 1 + S.px[3]), dp, &need) ||
        __builtin_add_overflow(need, row + (size_t)S.px[4] * comps * tb, &need)) return SIZE_MAX;
    return need;
}
GL(glReadnPixels, void, GLint x, GLint y, GLsizei w, GLsizei h, GLenum format, GLenum type, GLsizei buf, void *data) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (!S.pack_buf.obj && pix_need(w, h, format, type) > (size_t)buf) { gl_error(GL_INVALID_OPERATION); return; }
    h_glReadPixels(x, y, w, h, format, type, data);
}
GLB(glGetnTexImage, void, GLenum target, GLint level, GLenum format, GLenum type, GLsizei buf, void *data) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    tex_t *t = bound_tex(target);
    if (!S.pack_buf.obj && t && level >= 0 && level < MAXLV &&
        pix_need((GLsizei)umax(1, t->w >> level), (GLsizei)umax(1, t->h >> level), format, type) > (size_t)buf) {
        gl_error(GL_INVALID_OPERATION); return;
    }
    h_glGetTexImage(target, level, format, type, data);
}
GLB(glGetnCompressedTexImage, void, GLenum target, GLint level, GLsizei buf, void *data) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    GLint size = 0;
    h_glGetTexLevelParameteriv(target, level, 0x86a0, &size);   // TEXTURE_COMPRESSED_IMAGE_SIZE
    if (!S.pack_buf.obj && size > 0 && (size_t)size > (size_t)buf) { gl_error(GL_INVALID_OPERATION); return; }
    h_glGetCompressedTexImage(target, level, data);
}

// ---------- Shaders and programs ----------
static int g_compiles;   // glCompileShader calls so far (renderprogs_job runs after the game's first)
#if TARGET_OS_OSX
// A program holds its stage's reflection pointer after the shader is deleted or recompiled.
// Each captured stage has a stable address and is shared by every later use of the same key and stage.
typedef struct capture_stage {
    shinfo info;
    __strong id<MTLFunction> fn, no_depth;
    struct capture_stage *next;
} capture_stage;
static capture_stage *g_capture_stages;

static int sh_run_compiler(const char *stage, const char *src, const char *out) {
    const char *python = getenv("DM_GL_CAPTURE_PYTHON");
    if (!python) python = "python3";
    char *argv[] = {(char *)python, (char *)g_capture_compiler, "--capture-shader", (char *)stage, (char *)src, (char *)out, NULL};
    // The host handles SIGTERM through GCD and ignores its ordinary disposition. The compiler needs the default to stop with the capture.
    sigset_t defaults;
    sigemptyset(&defaults); sigaddset(&defaults, SIGTERM);
    posix_spawnattr_t attr;
    int error = posix_spawnattr_init(&attr);
    pid_t child;
    if (!error) {
        error = posix_spawnattr_setsigdefault(&attr, &defaults);
        if (!error) error = posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGDEF);
        if (!error) error = posix_spawnp(&child, argv[0], NULL, &attr, argv, *_NSGetEnviron());
        posix_spawnattr_destroy(&attr);
    }
    if (error) { GLOG("[RED] cannot start the GL capture compiler: %s", strerror(error)); return 0; }
    int status;
    pid_t waited;
    do { waited = waitpid(child, &status, 0); } while (waited < 0 && errno == EINTR);
    return waited == child && WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

static void sh_compile_capture(shader_t *s, const char *stage, const char *source) {
    int frag = s->type == GL_FRAGMENT_SHADER;
    for (capture_stage *c = g_capture_stages; c; c = c->next) {
        if (c->info.frag == frag && !strcmp(c->info.key, s->key)) { s->si = &c->info; s->fn = c->fn; s->no_depth = c->no_depth; return; }
    }
    const char *tmp = getenv("DM_TEMP");
    if (!tmp || !tmp[0]) tmp = NSTemporaryDirectory().fileSystemRepresentation;
    char work[PATH_MAX];
    if (snprintf(work, sizeof work, "%s/gl-shader.XXXXXX", tmp) >= (int)sizeof work || !mkdtemp(work)) {
        GLOG("[RED] cannot create GL capture compiler directory in %s", tmp);
        return;
    }
    char table[sizeof work + 32], library[sizeof work + 32];
    snprintf(table, sizeof table, "%s/gl_shaders.tsv", work);
    snprintf(library, sizeof library, "%s/gl_shaders.metallib", work);
    if (sh_run_compiler(stage, source, work)) {
        FILE *f = fopen(table, "r");
        static char line[65536];
        shinfo info;
        if (f && sh_read_abi(f) && fgets(line, sizeof line, f) && sh_read_row(line, &info)) {
            id<MTLFunction> no_depth = nil;
            id<MTLFunction> fn = info.frag == frag && !strcmp(info.key, s->key) ? sh_function(sh_library(library), &info, &no_depth) : nil;
            if (fn) {
                capture_stage *c = zalloc(sizeof *c);
                c->info = info; c->fn = fn; c->no_depth = no_depth; c->next = g_capture_stages; g_capture_stages = c;
                s->si = &c->info; s->fn = c->fn; s->no_depth = c->no_depth;
                GLOG("compiled capture shader %s.%s", s->key, stage);
            } else sh_free(&info);
        }
        if (f) fclose(f);
    }
    if (!s->fn) GLOG("[RED] failed to compile capture shader %s.%s", s->key, stage);
    unlink(table); unlink(library); rmdir(work);
}
#endif

static void sh_capture(shader_t *s) {
    const char *stage = s->type == GL_VERTEX_SHADER ? "vert" : "frag";
    char path[PATH_MAX], temp[sizeof path + 32];
    if (snprintf(path, sizeof path, "%s/%s.%s", g_capture_dir, s->key, stage) >= (int)sizeof path) {
        RED1("shader capture path too long: %s", g_capture_dir);
        return;
    }
    int fresh = access(path, F_OK) != 0;
    if (fresh) {
        snprintf(temp, sizeof temp, "%s.%d.tmp", path, getpid());
        FILE *f = fopen(temp, "wb");
        if (!f) { RED1("shader capture cannot write to %s", g_capture_dir); return; }
        int ok = fwrite(s->src, 1, s->len, f) == s->len;
        if (fclose(f) != 0 || !ok) { unlink(temp); RED1("shader capture cannot write to %s", g_capture_dir); return; }
    }
#if TARGET_OS_OSX
    if (!s->fn && g_capture_compiler) sh_compile_capture(s, stage, fresh ? temp : path);
#endif
    // The packer can stop the run once it sees the last complete file.
    if (fresh && rename(temp, path) != 0) { unlink(temp); RED1("shader capture cannot rename %s", path); }
}
GL(glCreateShader, GLuint, GLenum type) {
    if (type != GL_VERTEX_SHADER && type != GL_FRAGMENT_SHADER && type != 0x8dd9 && type != 0x8e88 && type != 0x8e89 && type != 0x91b9) { gl_error(GL_INVALID_ENUM); return 0; }   /*r71: tipo invalido creaba shader*/
    GLuint n = name_new(NAME_TAB(g_sps, g_nsps, g_capsps), sizeof(sp_t)); if (n) g_sps[n]->s.type = type; return n;
}
GL(glCreateProgram, GLuint, void) {
    GLuint n = name_new(NAME_TAB(g_sps, g_nsps, g_capsps), sizeof(sp_t)); if (n) g_sps[n]->is_prog = 1; return n;
}
GL(glIsProgram, uint32_t, GLuint pr) { return prog_of(pr) != NULL; }
GL(glShaderSource, void, GLuint sh, GLsizei count, const GLchar *const *str, const GLint *len) {
    if (!SP_CHECK(sh, 0)) return;
    if (!ARR_OK(count) || (count && !str)) { if (count && !str) gl_error(GL_INVALID_VALUE); return; }  /* r42: count de piezas sin cota */
    shader_t *s = shader_of(sh);
    /* r40: a null piece (or a count/len sum no allocation can hold) reached
     * strlen/memcpy, and zalloc dies on the sum: a lying guest killed the
     * host instead of getting GL_INVALID_VALUE with its old source kept.
     * Validate and total first; 64 MiB is far past any real shader. */
    size_t n = 0;
    for (GLsizei i = 0; i < count; i++) {
        if (!str[i]) { gl_error(GL_INVALID_VALUE); return; }
        size_t k = len && len[i] >= 0 ? (size_t)len[i] : strlen(str[i]);
        if (k > (64u << 20) - n) { gl_error(GL_INVALID_VALUE); return; }
        n += k;
    }
    free(s->src); s->src = zalloc(n + 1); s->len = 0;
    for (GLsizei i = 0; i < count; i++) { size_t k = len && len[i] >= 0 ? (size_t)len[i] : strlen(str[i]); memcpy(s->src + s->len, str[i], k); s->len += k; }
    s->len = strnlen(s->src, s->len);   // the source ends at its first NUL (gl_shaders.py hashes the same text)
    s->compiled = 0;
}
// OpenGL ES 2.0 §2.10.2: the entry point exists even with no supported binary formats.
GL(glShaderBinary, void, GLsizei count, const GLuint *shaders, GLenum format, const void *binary, GLsizei length) {
    (void)format;
    if (count < 0 || length < 0 || (count && !shaders) || (length && !binary)) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
    for (GLsizei i = 0; i < count; i++) if (!SP_CHECK(shaders[i], 0)) return;   /*r73*/
    gl_error(GL_INVALID_ENUM);
}
// The game can release the GL compiler after linking. The host owns no persistent GLSL compiler.
GL(glReleaseShaderCompiler, void, void) {}
GLB(glCompileShader, void, GLuint sh) {
    if (!SP_CHECK(sh, 0)) return;
    shader_t *s = shader_of(sh); if (!s->src) return;
    g_compiles++;
    uint8_t h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(s->src, (CC_LONG)s->len, h);
    for (int i = 0; i < 8; i++) snprintf(s->key + 2 * i, 3, "%02x", h[i]);
    if (s->type != GL_VERTEX_SHADER && s->type != GL_FRAGMENT_SHADER) {
        s->si = NULL; s->fn = nil; s->no_depth = nil; s->compiled = 0;
        RED1("shader stage %#x (%s) is not implemented", s->type, s->key);
        return;
    }
    int frag = s->type == GL_FRAGMENT_SHADER;
    s->si = sh_find(s->key, frag);
    @autoreleasepool {
        s->no_depth = nil;
        s->fn = s->si && g_lib ? sh_function(g_lib, s->si, &s->no_depth) : nil;
        if (g_capture_dir) sh_capture(s);
    }
    s->compiled = s->fn != nil;
    if (s->fn) OLOG("CompileShader %s", s->key);
    else if (!g_capture_compiler) { static int n; if (n++ < 50) GLOG("[RED] %s shader %s (%zu bytes of GLSL) is not in the library (DM_GL_CAPTURE collects it)", s->type == GL_VERTEX_SHADER ? "vertex" : "fragment", s->key, s->len); }
}
GL(glGetShaderiv, void, GLuint sh, GLenum p, GLint *v) {
    if (!OUT_OK(v)) return;   /*r72: *v=0 sobre NULL en el error*/
    if (!SP_CHECK(sh, 0)) { *v = 0; return; }
    shader_t *s = shader_of(sh);
    switch (p) {
        case GL_COMPILE_STATUS: *v = g_capture_compiler ? s->compiled : 1; return;   // normal runs report missing library entries without aborting the game
        case GL_INFO_LOG_LENGTH: *v = 0; return;
        case GL_SHADER_TYPE: *v = s->type; return;
        case GL_SHADER_SOURCE_LENGTH: *v = s->len ? (GLint)s->len + 1 : 0; return;
        case GL_DELETE_STATUS: *v = s->deleted; return;
    }
    gl_error(GL_INVALID_ENUM); RED1("glGetShaderiv(%#x) not implemented", p); *v = 0;   /*r71*/
}
GL(glGetShaderInfoLog, void, GLuint sh, GLsizei size, GLsizei *len, GLchar *log) { if (!SP_CHECK(sh, 0)) return; if (size < 0) { gl_error(GL_INVALID_VALUE); return; } if (len) *len = 0; if (log && size > 0) log[0] = 0; }   /*r71*/
GL(glGetShaderSource, void, GLuint sh, GLsizei size, GLsizei *len, GLchar *src) {   // the source glShaderSource kept (Fate/hollow ataraxia REMASTERED reads it back after compiling)
    if (!SP_CHECK(sh, 0)) return;
    if (size < 0) { gl_error(GL_INVALID_VALUE); return; }
    shader_t *s = shader_of(sh);
    if (len) *len = 0;
    if (!src || size == 0) return;
    if (!s->src) { src[0] = 0; return; }
    size_t c = s->len < (size_t)size - 1 ? s->len : (size_t)size - 1;
    memcpy(src, s->src, c); src[c] = 0;
    if (len) *len = (GLsizei)c;
}
static void shader_free(GLuint sh) { shader_t *s = &g_sps[sh]->s; free(s->src); s->fn = nil; s->no_depth = nil; free(g_sps[sh]); g_sps[sh] = NULL; name_release(NAME_TAB(g_sps, g_nsps, g_capsps), sh); }
static void shader_release(GLuint *slot) {   // a program lets go of the shader in one of its stages
    GLuint sh = *slot; shader_t *s = shader_of(sh); *slot = 0;
    if (s && --s->refs <= 0 && s->deleted) shader_free(sh);
}
GL(glDeleteShader, void, GLuint sh) {
    if (!sh || !SP_CHECK(sh, 0)) return;   // 0 is silently ignored
    shader_t *s = shader_of(sh);
    OLOG("DeleteShader %u%s", sh, s->refs ? " (attached: flagged)" : "");
    if (s->refs) s->deleted = 1; else shader_free(sh);
}
// One shader per stage: attaching another replaces it (GLES refuses a second one; the shader tables have one stage each), said once: desktop GL would link both. The same
// shader again is GL_INVALID_OPERATION, and nothing changes, its count included
GL(glAttachShader, void, GLuint pr, GLuint sh) {
    if (!SP_CHECK(pr, 1) || !SP_CHECK(sh, 0)) return;
    prog_t *p = prog_of(pr); shader_t *s = shader_of(sh);
    GLuint *slot = s->type == GL_VERTEX_SHADER ? &p->vs : s->type == GL_FRAGMENT_SHADER ? &p->fs : &p->other;
    if (*slot == sh) { gl_error(GL_INVALID_OPERATION); return; }
    if (*slot && (slot == &p->vs || slot == &p->fs)) RED1("program %u: a second %s shader (%u) replaces the first (%u): desktop GL links both, the shader tables have one per stage", pr, s->type == GL_VERTEX_SHADER ? "vertex" : "fragment", sh, *slot);
    shader_release(slot); *slot = sh; s->refs++;
}
GL(glDetachShader, void, GLuint pr, GLuint sh) {
    if (!SP_CHECK(pr, 1) || !SP_CHECK(sh, 0)) return;
    prog_t *p = prog_of(pr);
    OLOG("DetachShader %u from %u", sh, pr);
    if (p->vs == sh) shader_release(&p->vs); else if (p->fs == sh) shader_release(&p->fs); else if (p->other == sh) shader_release(&p->other); else gl_error(GL_INVALID_OPERATION);   // not attached to it
}
static void prog_clear(prog_t *p) {
    for (int i = 0; i < p->nu; i++) free(p->u[i].array_units);
    p->validated = 0; p->validation_log[0] = 0;
    for (int i = 0; i < p->npc; i++) if (p->pc[i].pso) CFRelease(p->pc[i].pso);
    free(p->pc); p->pc = NULL; p->npc = p->cappc = 0;
    free(p->u); p->u = NULL; p->nu = 0; free(p->blk); p->blk = NULL; p->nblk = 0; free(p->bm); p->bm = NULL; p->nbm = 0;
    free(p->ub[0]); free(p->ub[1]); p->ub[0] = p->ub[1] = NULL; p->fn[0] = p->fn[1] = p->no_depth = nil; p->linked = 0;
    for (int st = 0; st < 2; st++) { p->ae[st] = nil; p->ub_buf[st] = nil; p->ub_serial[st] = p->ub_written_gen[st] = 0; }
}
// Uniforms are merged by name over both stages, as GL links them; locations are consecutive integers starting at 1 (uni_loc, uni_of)
GLB(glLinkProgram, void, GLuint pr) {
    static uint32_t serials;
    if (!SP_CHECK(pr, 1)) return;
    prog_t *p = prog_of(pr);
    prog_clear(p);
    if (p->other) {
        shader_t *os = shader_of(p->other);
        RED1("program %u: unsupported shader stage %#x attached, its draws are skipped", pr, os ? os->type : 0u);
        return;
    }
    shader_t *vs = shader_of(p->vs), *fs = shader_of(p->fs);
    // A program with a vertex shader alone links in desktop GL: its draws rasterize and write depth and stencil, their colour is undefined (DOOM 3's shadow volumes,
    // drawn with colour writes off). Its fragment stage is the empty one here, and its pipelines have no fragment function and write no colour (pso_get)
    if (!vs || !vs->fn || (fs && !fs->fn)) {
        RED1("program %u: a shader is missing from the library, its draws are skipped", pr);
        return;
    }
    static const shinfo nofrag = {.key = "none", .frag = 1, .ub_slot = -1, .arg_slot = -1};
    p->si[0] = vs->si; p->si[1] = fs ? fs->si : &nofrag; p->fn[0] = vs->fn; p->fn[1] = fs ? fs->fn : nil;
    p->no_depth = fs ? fs->no_depth : nil;
    int cap = p->si[0]->nu + p->si[0]->nt + p->si[1]->nu + p->si[1]->nt; p->u = zalloc((cap + 1) * sizeof *p->u);
    for (int st = 0; st < 2; st++) {
        const shinfo *si = p->si[st];
        if (si->nargs) {
            p->ae[st] = [p->fn[st] newArgumentEncoderWithBufferIndex:si->arg_slot];
            if (!p->ae[st].encodedLength || p->ae[st].alignment > 256) { RED1("shader %s: invalid argument buffer layout", si->key); return; }
        }
        p->ub[st] = zalloc(si->ub_size + 16);
        for (int i = 0; i < si->nu + si->nt; i++) {
            const char *nm = i < si->nu ? si->u[i].name : si->t[i - si->nu].name;
            puni_t *u = NULL;
            for (int j = 0; j < p->nu; j++) if (!strcmp(p->u[j].name, nm)) u = &p->u[j];
            if (!u) { u = &p->u[p->nu++]; strlcpy(u->name, nm, sizeof u->name); u->off[0] = u->off[1] = -1; u->slot[0] = u->slot[1] = -1; u->sampler[0] = u->sampler[1] = -1; u->unit = -1; }
            if (i < si->nu) { const shuni *m = &si->u[i]; u->type = m->type; u->count = m->count; u->off[st] = m->off; u->stride[st] = m->stride; }
            else {
                const shsamp *m = &si->t[i - si->nu];
                u->type = m->type; u->slot[st] = m->slot; u->sampler[st] = m->sampler;
                u->samp_count[st] = m->count ? m->count : 1;
                if (m->count > u->count) u->count = m->count;
                if (m->unit >= 0) u->unit = m->unit;
            }
        }
    }
    GLint next_loc = 1;
    for (int i = 0; i < p->nu; i++) {
        puni_t *u = &p->u[i];
        u->loc = next_loc;
        next_loc += u->count ? u->count : 1;
        if (!is_samp(u->type)) continue;
        if (u->count) {
            u->array_units = zalloc(u->count * sizeof *u->array_units);
            if (u->unit >= 0) for (int k = 0; k < u->count; k++) u->array_units[k] = u->unit + k;
        }
        if (u->unit < 0) u->unit = 0;
    }
    // the game's attribute indices: glBindAttribLocation's for the inputs it names, the input's own number for the others (or the lowest index no binding took)
    const shinfo *vi = p->si[0]; uint32_t taken = 0;
    for (int s = 0; s < 16; s++) p->amap[s] = (int8_t)s;
    for (int i = 0; i < vi->na; i++) for (int j = 0; j < p->nbind; j++)
        if (!strcmp(p->bind[j].name, vi->a[i].name)) { p->amap[vi->a[i].slot] = (int8_t)p->bind[j].index; taken |= 1u << p->bind[j].index; }
    for (int i = 0; i < vi->na; i++) {
        int bound = 0; for (int j = 0; j < p->nbind; j++) bound |= !strcmp(p->bind[j].name, vi->a[i].name);
        if (bound) continue;
        int g = vi->a[i].slot; for (int n = 0; n < 16 && (taken >> g & 1); n++) g = (g + 1) % 16;
        p->amap[vi->a[i].slot] = (int8_t)g; taken |= 1u << g;
    }
    // A GLSL layout(binding=...) defines the linked block's initial binding across stages. Unqualified blocks start at zero.
    p->blk = zalloc((size_t)(p->si[0]->nb + p->si[1]->nb + 1) * sizeof *p->blk);
    for (int st = 0; st < 2; st++) for (int i = 0; i < p->si[st]->nb; i++) {
        const shblk *b = &p->si[st]->b[i]; pblk_t *x = NULL;
        for (int j = 0; j < p->nblk; j++) if (!strcmp(p->blk[j].name, b->name)) x = &p->blk[j];
        if (!x) { x = &p->blk[p->nblk++]; strlcpy(x->name, b->name, sizeof x->name); x->slot[0] = x->slot[1] = x->binding = -1; }
        if (b->binding >= 0) {
            if (x->binding >= 0 && x->binding != b->binding) { RED1("uniform block %s: conflicting bindings across stages", b->name); return; }
            x->binding = b->binding;
        }
        x->slot[st] = b->slot; x->size = umax(x->size, b->size);
    }
    for (int i = 0; i < p->nblk; i++) if (p->blk[i].binding < 0) p->blk[i].binding = 0;
    // their members, merged per block by (block, name): a member's block is the one whose argument ID it names in that stage
    p->bm = zalloc((size_t)(p->si[0]->nm + p->si[1]->nm + 1) * sizeof *p->bm);
    for (int st = 0; st < 2; st++) for (int i = 0; i < p->si[st]->nm; i++) {
        const shbm *m = &p->si[st]->m[i]; int blk = -1;
        for (int j = 0; j < p->nblk; j++) if (p->blk[j].slot[st] == m->slot) blk = j;
        if (blk < 0) continue;
        int dup = 0; for (int j = 0; j < p->nbm; j++) dup |= p->bm[j].blk == blk && !strcmp(p->bm[j].name, m->name);
        if (dup) continue;
        pbm_t *x = &p->bm[p->nbm++]; strlcpy(x->name, m->name, sizeof x->name);
        x->blk = blk; x->off = m->off; x->count = m->count; x->stride = m->stride; x->mstride = m->mstride; x->type = m->type; x->row_major = m->row_major;
    }
    p->serial = ++serials; p->ub_gen[0]++; p->ub_gen[1]++; p->linked = 1;
    OLOG("LinkProgram %u: vs %s fs %s, %d uniforms", pr, vs->key, fs ? fs->key : "none", p->nu);
}
GL(glBindAttribLocation, void, GLuint pr, GLuint index, const GLchar *name) {   // takes effect at the next link
    if (!SP_CHECK(pr, 1)) return;
    if (index >= 16) { gl_error(GL_INVALID_VALUE); return; }   // GL_MAX_VERTEX_ATTRIBS
    prog_t *p = prog_of(pr); if (!OUT_OK(name)) return;   /*r72: NULL en silencio*/
    int j = 0; while (j < p->nbind && strcmp(p->bind[j].name, name)) j++;
    // GL_MAX_VERTEX_ATTRIBS limits locations. Any number of names can share them before link selects the active inputs.
    if (j == p->nbind) {
        if (j == p->capbind) {
            int cap = j ? 2 * j : 8;
            abind_t *bindings = realloc(p->bind, cap * sizeof *bindings);
            if (!bindings) { gl_error(GL_OUT_OF_MEMORY); return; }
            p->bind = bindings; p->capbind = cap;
        }
        p->bind[j].name = strdup(name);
        if (!p->bind[j].name) { gl_error(GL_OUT_OF_MEMORY); return; }
        p->nbind++;
    }
    p->bind[j].index = (int)index;
}
// Validation is a snapshot of the linked executable and its active samplers' current units. Different sampler types cannot share a unit, and each stage must fit its limits.
GL(glValidateProgram, void, GLuint pr) {
    if (!SP_CHECK(pr, 1)) return;
    prog_t *p = prog_of(pr); p->validated = 0; p->validation_log[0] = 0;
    const char *why = p->linked ? NULL : "program has no linked executable";
    uint8_t types[NUNITS] = {0}; int counts[2] = {0};
    for (int i = 0; !why && i < p->nu; i++) {
        const puni_t *u = &p->u[i]; if (!is_samp(u->type)) continue;
        for (int k = 0; !why && k < (u->count ? u->count : 1); k++) {
            int unit = u->count ? u->array_units[k] : u->unit;
            if (unit < 0 || unit >= NUNITS) why = "sampler unit is outside GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS";
            else if (types[unit] && types[unit] != u->type) why = "samplers of different types use the same texture unit";
            else types[unit] = u->type;
        }
        for (int st = 0; st < 2; st++) counts[st] += u->samp_count[st];
    }
    if (!why && (counts[0] > 16 || counts[1] > 32 || counts[0] + counts[1] > NUNITS)) why = "active samplers exceed the texture image unit limits";
    if (why) strlcpy(p->validation_log, why, sizeof p->validation_log); else p->validated = 1;
}
GL(glGetProgramiv, void, GLuint pr, GLenum p, GLint *v) {
    if (!OUT_OK(v)) return;   /*r72*/
    if (!SP_CHECK(pr, 1)) { *v = 0; return; }
    prog_t *x = prog_of(pr);
    switch (p) {
        case GL_LINK_STATUS: *v = g_capture_compiler ? x->linked : 1; return;
        case GL_VALIDATE_STATUS: *v = x->validated; return;
        case GL_INFO_LOG_LENGTH: *v = x->validation_log[0] ? (GLint)strlen(x->validation_log) + 1 : 0; return;
        case GL_ACTIVE_UNIFORMS: *v = x->nu + x->nbm; return;
        case GL_ACTIVE_UNIFORM_MAX_LENGTH: {
            int m = 0;
            for (int i = 0; i < x->nu; i++) m = (int)umax(m, (uint32_t)strlen(x->u[i].name) + (x->u[i].count ? 3 : 0) + 1);
            for (int i = 0; i < x->nbm; i++) m = (int)umax(m, (uint32_t)strlen(x->bm[i].name) + (x->bm[i].count ? 3 : 0) + 1);
            *v = m; return;
        }
        case 0x8a35: { int m = 0; for (int i = 0; i < x->nblk; i++) m = (int)umax(m, (uint32_t)strlen(x->blk[i].name) + 1); *v = m; return; }   // ACTIVE_UNIFORM_BLOCK_MAX_NAME_LENGTH
        case 0x8a36: *v = x->nblk; return;   // ACTIVE_UNIFORM_BLOCKS
        case GL_ATTACHED_SHADERS: *v = (x->vs != 0) + (x->fs != 0) + (x->other != 0); return;
        case GL_ACTIVE_ATTRIBUTES:
        case GL_ACTIVE_ATTRIBUTE_MAX_LENGTH: {
            const shinfo *vs = x->linked ? x->si[0] : NULL;
            int n = vs ? vs->na : 0;
            if (p == GL_ACTIVE_ATTRIBUTES) { *v = n; return; }
            *v = 0;
            for (int i = 0; i < n; i++) *v = (GLint)umax((uint32_t)*v, (uint32_t)strlen(vs->a[i].name) + 1);
            return;
        }
        case GL_DELETE_STATUS: *v = x->deleted; return;
        case 0x8258: *v = x->separable; return;   /* r66: PROGRAM_SEPARABLE */
        case 0x8741: *v = 0; return;   /* r66: PROGRAM_BINARY_LENGTH, sin formatos binarios */
        case 0x8257: *v = x->bin_retr; return;   /* r66: PROGRAM_BINARY_RETRIEVABLE_HINT */
    }
    gl_error(GL_INVALID_ENUM); RED1("glGetProgramiv(%#x) not implemented", p); *v = 0;   /*r71*/
}
static void prog_free(GLuint pr) {   // the program goes, and its attachments with it
    prog_t *p = &g_sps[pr]->p;
    for (int i = 0; i < p->nbind; i++) free(p->bind[i].name);
    free(p->bind);
    for (int i = 0; i < p->nfbind; i++) free(p->fbind[i].name);   /* r66 */
    free(p->fbind);
    prog_clear(p); shader_release(&p->vs); shader_release(&p->fs); shader_release(&p->other); free(g_sps[pr]); g_sps[pr] = NULL; name_release(NAME_TAB(g_sps, g_nsps, g_capsps), pr);
}
static int program_current(GLuint name);
// As in GL, the current program deleted stays in use, its draws going on, until another is made current
GL(glDeleteProgram, void, GLuint pr) {
    if (!pr || !SP_CHECK(pr, 1)) return;   // 0 is silently ignored
    prog_t *p = prog_of(pr);
    int in_use = program_current(pr);
    OLOG("DeleteProgram %u%s", pr, in_use ? " (current: flagged)" : "");
    if (in_use) p->deleted = 1; else prog_free(pr);
}
GL(glUseProgram, void, GLuint pr) {
    if (pr && !SP_CHECK(pr, 1)) return;   // an error leaves the current program as it is
    GLuint old = S.prog; S.prog = pr;
    prog_t *o = prog_of(old); if (old != pr && o && o->deleted && !program_current(old)) prog_free(old);
}
GL(glGetAttribLocation, GLint, GLuint pr, const GLchar *name) {
    if (!SP_CHECK(pr, 1) || !name) return -1;   // r40: strcmp on a null guest name
    prog_t *p = prog_of(pr); if (!p->linked) return -1;
    for (int i = 0; i < p->si[0]->na; i++) if (!strcmp(p->si[0]->a[i].name, name)) return p->amap[p->si[0]->a[i].slot];
    return -1;
}
// The enumeration index is the attribute's row in the linked vertex table, independent of its bound location.
GL(glGetActiveAttrib, void, GLuint pr, GLuint index, GLsizei size, GLsizei *len, GLint *count, GLenum *type, GLchar *name) {
    if (!SP_CHECK(pr, 1)) return;
    prog_t *p = prog_of(pr);
    const shinfo *vs = p->linked ? p->si[0] : NULL;
    if (size < 0 || !vs || index >= (GLuint)vs->na) { gl_error(GL_INVALID_VALUE); return; }
    const shattr *a = &vs->a[index];
    size_t copied = 0;
    if (name && size > 0) copied = umin((uint32_t)strlcpy(name, a->name, (size_t)size), (uint32_t)size - 1);
    if (len) *len = (GLsizei)copied;
    if (count) *count = 1;
    if (type) *type = g_tenums[a->type];
}
GL(glGetProgramInfoLog, void, GLuint pr, GLsizei size, GLsizei *len, GLchar *log) {
    if (len) *len = 0;
    prog_t *p = prog_of(pr); if (!p) { (void)SP_CHECK(pr, 1); return; }
    if (size < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (log && size > 0) { strlcpy(log, p->validation_log, (size_t)size); if (len) *len = (GLsizei)strlen(log); }
}
// The uniforms in the order of the program's table (both stages merged, samplers among them): an array's name ends in [0], as GL reports it (LÖVE's mapActiveUniforms)
// then the members of the named blocks (pbm_t)
static int active_uniform(const prog_t *p, GLuint index, const char **nm, int *count, int *type) {
    if (!p || !p->linked || index >= (GLuint)(p->nu + p->nbm)) return 0;
    if (index < (GLuint)p->nu) { *nm = p->u[index].name; *count = p->u[index].count; *type = p->u[index].type; }
    else { const pbm_t *m = &p->bm[index - p->nu]; *nm = m->name; *count = m->count; *type = m->type; }
    return 1;
}
GL(glGetActiveUniform, void, GLuint pr, GLuint index, GLsizei size, GLsizei *len, GLint *count, GLenum *type, GLchar *name) {
    const char *un; int ucount, utype;
    if (!SP_CHECK(pr, 1)) return;   /*r72: gemelo Name si validaba; invalido en silencio*/
    if (size < 0) { gl_error(GL_INVALID_VALUE); return; }
    if (!active_uniform(prog_of(pr), index, &un, &ucount, &utype)) { gl_error(GL_INVALID_VALUE); if (len) *len = 0; if (name && size > 0) name[0] = 0; return; }
    char nm[128];
    snprintf(nm, sizeof nm, "%s%s", un, ucount ? "[0]" : "");
    if (name && size > 0) strlcpy(name, nm, (size_t)size);
    if (len) *len = name && size > 0 ? (GLsizei)umin((uint32_t)strlen(nm), (uint32_t)size - 1) : 0;
    if (count) *count = ucount ? ucount : 1;
    if (type) *type = g_tenums[utype];
}
GL(glGetActiveUniformName, void, GLuint pr, GLuint index, GLsizei size, GLsizei *len, GLchar *name) {
    if (!SP_CHECK(pr, 1)) return;
    if (size < 0) { gl_error(GL_INVALID_VALUE); return; }
    const char *un; int ucount, utype;
    if (!active_uniform(prog_of(pr), index, &un, &ucount, &utype)) { gl_error(GL_INVALID_VALUE); return; }
    char nm[128];
    snprintf(nm, sizeof nm, "%s%s", un, ucount ? "[0]" : "");
    if (name && size > 0) strlcpy(name, nm, (size_t)size);
    if (len) *len = name && size > 0 ? (GLsizei)umin((uint32_t)strlen(nm), (uint32_t)size - 1) : 0;
}
GL(glGetUniformIndices, void, GLuint pr, GLsizei count, const GLchar *const *names, GLuint *indices) {
    if (!SP_CHECK(pr, 1)) return;
    if (!ARR_OK(count) || (count && (!OUT_OK(names) || !OUT_OK(indices)))) return;   /*r72: leia/escribia NULL*/
    prog_t *p = prog_of(pr);
    for (GLsizei k = 0; k < count; k++) {
        indices[k] = 0xffffffffu;
        if (!p->linked || !names || !names[k]) continue;
        char want[128]; strlcpy(want, names[k], sizeof want);
        size_t wl = strlen(want);
        int want_arr = wl >= 3 && !strcmp(want + wl - 3, "[0]");
        if (want_arr) want[wl - 3] = 0;
        for (GLuint i = 0; i < (GLuint)(p->nu + p->nbm); i++) {
            const char *un; int ucount, utype;
            if (!active_uniform(p, i, &un, &ucount, &utype)) continue;
            if (!strcmp(un, want) && (!want_arr || ucount)) { indices[k] = i; break; }
        }
    }
}
// A property of each of n active uniforms: a default uniform has no block (index, offset and strides -1); a block member has its block index and reflected layout
GL(glGetActiveUniformsiv, void, GLuint pr, GLsizei n, const GLuint *idx, GLenum pname, GLint *v) {
    if (!SP_CHECK(pr, 1)) return;
    prog_t *p = prog_of(pr);
    if (!ARR_OK(n) || (n && (!OUT_OK(idx) || !OUT_OK(v)))) return;   /*r72*/
    if (pname < 0x8a37 || pname > 0x8a3e) {
        RED1("glGetActiveUniformsiv(%#x) not implemented", pname);
        if (pname != 0x92da) gl_error(GL_INVALID_ENUM);   // 0x92da is GL_UNIFORM_ATOMIC_COUNTER_BUFFER_INDEX (host gap, not caller misuse)
        return;
    }
    for (GLsizei i = 0; i < n; i++) {
        const char *nm; int count, type;
        if (!active_uniform(p, idx[i], &nm, &count, &type)) { gl_error(GL_INVALID_VALUE); return; }
    }
    for (GLsizei i = 0; i < n; i++) {
        const char *nm; int count, type; active_uniform(p, idx[i], &nm, &count, &type);
        const pbm_t *m = idx[i] >= (GLuint)p->nu ? &p->bm[idx[i] - p->nu] : NULL;
        switch (pname) {
            case 0x8a37: v[i] = (GLint)g_tenums[type]; break;                                       // UNIFORM_TYPE
            case 0x8a38: v[i] = count ? count : 1; break;                                           // UNIFORM_SIZE
            case 0x8a39: v[i] = (GLint)strlen(nm) + (count ? 3 : 0) + 1; break;                     // UNIFORM_NAME_LENGTH (with [0] and the NUL)
            case 0x8a3a: v[i] = m ? m->blk : -1; break;                                             // UNIFORM_BLOCK_INDEX
            case 0x8a3b: v[i] = m ? (GLint)m->off : -1; break;                                      // UNIFORM_OFFSET
            case 0x8a3c: v[i] = m ? (count ? (GLint)m->stride : 0) : -1; break;                     // UNIFORM_ARRAY_STRIDE
            case 0x8a3d: v[i] = m ? (GLint)m->mstride : -1; break;                                  // UNIFORM_MATRIX_STRIDE
            case 0x8a3e: v[i] = m ? (GLint)m->row_major : 0; break;                                 // UNIFORM_IS_ROW_MAJOR
        }
    }
}
GL(glGetShaderPrecisionFormat, void, GLenum stage, GLenum prec, GLint *range, GLint *precision) {
    if ((stage != GL_VERTEX_SHADER && stage != GL_FRAGMENT_SHADER) || prec < 0x8df0 || prec > 0x8df5) { gl_error(GL_INVALID_ENUM); return; }   /*r71*/
    int fl = prec <= 0x8df2;
    if (range) { range[0] = fl ? 127 : 31; range[1] = fl ? 127 : 30; }
    if (precision) *precision = fl ? 23 : 0;
}
// Consecutive 1-based locations (OpenGL §7.6: array elements take consecutive locations, and skipping 0 avoids games like Mega Man Legacy Collection that treat 0 as
// "not found", while keeping locations small enough for engines like Eigengrau's Core Engine that store locations in int8_t).
static GLint uni_loc(const prog_t *p, int i, int el) { return p->u[i].loc + el; }
static int uni_of(const prog_t *p, GLint loc, int *el) {   // the uniform index of loc in p, or -1; el: its array element
    if (!p || !p->linked || loc < 1) return -1;
    for (int i = 0; i < p->nu; i++) {
        int n = p->u[i].count ? p->u[i].count : 1;
        if (loc >= p->u[i].loc && loc < p->u[i].loc + n) {
            if (el) *el = loc - p->u[i].loc;
            return i;
        }
    }
    return -1;
}
GL(glGetUniformLocation, GLint, GLuint pr, const GLchar *name) {
    if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return -1;   /*r72*/
    prog_t *p = prog_of(pr); if (!p->linked) return -1;   // r40: strlcpy on a null guest name
    char nm[64]; strlcpy(nm, name, sizeof nm); int elem = 0;
    // Only a trailing index selects a leaf array element. Keep lights[1].color intact.
    char *br = strrchr(nm, '[');
    if (br && nm[strlen(nm) - 1] == ']') { elem = atoi(br + 1); *br = 0; }
    for (int i = 0; i < p->nu; i++) if (!strcmp(p->u[i].name, nm)) return (elem < 0 || elem >= (p->u[i].count ? p->u[i].count : 1)) ? -1 : uni_loc(p, i, elem);
    return -1;
}
// Named uniform blocks: an index is the block's place in the program's list (prog_t.blk), GL_INVALID_INDEX for a name it has not
GL(glGetUniformBlockIndex, GLuint, GLuint pr, const GLchar *name) {
    if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return 0xffffffffu;   /*r73*/
    prog_t *p = prog_of(pr);
    if (p->linked && name) for (int i = 0; i < p->nblk; i++) if (!strcmp(p->blk[i].name, name)) return (GLuint)i;
    return 0xffffffffu;
}
GL(glUniformBlockBinding, void, GLuint pr, GLuint index, GLuint binding) {
    if (!SP_CHECK(pr, 1)) return;
    prog_t *p = prog_of(pr);
    if (index >= (GLuint)p->nblk || binding >= NUBO) { gl_error(GL_INVALID_VALUE); return; }
    p->blk[index].binding = binding;
}
GL(glGetActiveUniformBlockName, void, GLuint pr, GLuint index, GLsizei size, GLsizei *len, GLchar *name) {
    if (!SP_CHECK(pr, 1)) return;
    prog_t *p = prog_of(pr);
    if (size < 0 || index >= (GLuint)p->nblk) { gl_error(GL_INVALID_VALUE); return; }
    const char *bn = p->blk[index].name;
    if (name && size > 0) strlcpy(name, bn, (size_t)size);
    if (len) *len = name && size > 0 ? (GLsizei)umin((uint32_t)strlen(bn), (uint32_t)size - 1) : 0;
}
GL(glGetActiveUniformBlockiv, void, GLuint pr, GLuint index, GLenum pname, GLint *v) {
    if (!OUT_OK(v) || !SP_CHECK(pr, 1)) return;   /*r72*/
    prog_t *p = prog_of(pr);
    if (index >= (GLuint)p->nblk) { gl_error(GL_INVALID_VALUE); return; }
    switch (pname) {
        case 0x8a3f: *v = (GLint)p->blk[index].binding; return;                                     // UNIFORM_BLOCK_BINDING
        case 0x8a40: *v = (GLint)p->blk[index].size; return;                                        // UNIFORM_BLOCK_DATA_SIZE
        case 0x8a41: *v = (GLint)strlen(p->blk[index].name) + 1; return;                            // UNIFORM_BLOCK_NAME_LENGTH
        case 0x8a42: { int n = 0; for (int j = 0; j < p->nbm; j++) n += p->bm[j].blk == (int)index; *v = n; return; }   // UNIFORM_BLOCK_ACTIVE_UNIFORMS
        case 0x8a43: { int k = 0; for (int j = 0; j < p->nbm; j++) if (p->bm[j].blk == (int)index) v[k++] = p->nu + j; return; }   // UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES
        case 0x8a44: *v = p->blk[index].slot[0] >= 0; return;                                       // UNIFORM_BLOCK_REFERENCED_BY_VERTEX_SHADER
        case 0x8a46: *v = p->blk[index].slot[1] >= 0; return;                                       // UNIFORM_BLOCK_REFERENCED_BY_FRAGMENT_SHADER
    }
    RED1("glGetActiveUniformBlockiv(%#x) not implemented", pname);
}
/* r64: introspección por recurso (core 4.3) ausente con glGetActiveUniform/Attrib/Block servidos: el guest moderno que
 * enumera así recibía nulo. Se sirve de las mismas tablas (uniforms, bloques, entradas de vértice); PROGRAM_OUTPUT y
 * SSBO/atómicos no están en la tabla de shaders: RED y 0 recursos, menor declarado. */
enum { RI_UNIFORM = 0x92e1, RI_UNIFORM_BLOCK = 0x92e2, RI_PROGRAM_INPUT = 0x92e3 };
static int ri_count(const prog_t *p, GLenum iface) {
    if (!p || !p->linked) return 0;
    return iface == RI_UNIFORM ? p->nu + p->nbm : iface == RI_UNIFORM_BLOCK ? p->nblk : iface == RI_PROGRAM_INPUT ? p->si[0]->na : -1;
}
static const char *ri_name(const prog_t *p, GLenum iface, GLuint i, int *count) {
    *count = 0;
    if (iface == RI_UNIFORM) { const char *nm; int type; return active_uniform(p, i, &nm, count, &type) ? nm : NULL; }
    if (iface == RI_UNIFORM_BLOCK) return i < (GLuint)p->nblk ? p->blk[i].name : NULL;
    if (iface == RI_PROGRAM_INPUT) return i < (GLuint)p->si[0]->na ? p->si[0]->a[i].name : NULL;
    return NULL;
}
GL(glGetProgramInterfaceiv, void, GLuint pr, GLenum iface, GLenum pname, GLint *v) {
    if (!SP_CHECK(pr, 1) || !v) return;
    prog_t *p = prog_of(pr); int n = ri_count(p, iface);
    if (n < 0) { RED1("glGetProgramInterfaceiv interface %#x not implemented (0 resources)", iface); *v = 0; return; }
    if (pname == 0x92f5) { *v = n; return; }   // ACTIVE_RESOURCES
    if (pname == 0x92f6) {   // MAX_NAME_LENGTH
        int m = 0; for (int i = 0; i < n; i++) { int c; const char *nm = ri_name(p, iface, (GLuint)i, &c); if (nm) m = (int)umax((uint32_t)m, (uint32_t)strlen(nm) + (c ? 3 : 0) + 1); }
        *v = m; return;
    }
    if (pname == 0x92f7) {   // MAX_NUM_ACTIVE_VARIABLES
        int m = 0;
        if (iface == RI_UNIFORM_BLOCK) for (int b = 0; b < p->nblk; b++) { int k = 0; for (int j = 0; j < p->nbm; j++) k += p->bm[j].blk == b; m = k > m ? k : m; }
        *v = m; return;
    }
    RED1("glGetProgramInterfaceiv(%#x) not implemented", pname); *v = 0;
}
GL(glGetProgramResourceIndex, GLuint, GLuint pr, GLenum iface, const GLchar *name) {
    if (!SP_CHECK(pr, 1) || !name) return 0xffffffffu;
    prog_t *p = prog_of(pr); int n = ri_count(p, iface);
    if (n < 0) { RED1("glGetProgramResourceIndex interface %#x not implemented", iface); return 0xffffffffu; }
    char want[128]; strlcpy(want, name, sizeof want);
    size_t wl = strlen(want); int want_arr = wl >= 3 && !strcmp(want + wl - 3, "[0]");
    if (want_arr) want[wl - 3] = 0;
    for (int i = 0; i < n; i++) { int c; const char *nm = ri_name(p, iface, (GLuint)i, &c); if (nm && !strcmp(nm, want) && (!want_arr || c)) return (GLuint)i; }
    return 0xffffffffu;
}
GL(glGetProgramResourceName, void, GLuint pr, GLenum iface, GLuint index, GLsizei size, GLsizei *len, GLchar *name) {
    if (!SP_CHECK(pr, 1)) return;
    if (size < 0) { gl_error(GL_INVALID_VALUE); return; }
    prog_t *p = prog_of(pr); int c = 0; const char *nm = p->linked ? ri_name(p, iface, index, &c) : NULL;
    if (!nm) { gl_error(GL_INVALID_VALUE); return; }
    char full[160]; snprintf(full, sizeof full, "%s%s", nm, c ? "[0]" : "");
    if (name && size > 0) strlcpy(name, full, (size_t)size);
    if (len) *len = name && size > 0 ? (GLsizei)umin((uint32_t)strlen(full), (uint32_t)size - 1) : 0;
}
GL(glGetProgramResourceiv, void, GLuint pr, GLenum iface, GLuint index, GLsizei nprops, const GLenum *props, GLsizei size, GLsizei *len, GLint *v) {
    if (!SP_CHECK(pr, 1)) return;
    if (nprops < 0 || size < 0 || (nprops && (!props || !v))) { gl_error(GL_INVALID_VALUE); return; }
    prog_t *p = prog_of(pr); int cnt = 0; const char *nm = p->linked ? ri_name(p, iface, index, &cnt) : NULL;
    if (!nm) { gl_error(GL_INVALID_VALUE); return; }
    GLsizei written = 0;
    for (GLsizei i = 0; i < nprops && written < size; i++) {
        GLint val = 0; int nvals = 1;
        switch (props[i]) {
            case 0x92f9: val = (GLint)strlen(nm) + (cnt ? 3 : 0) + 1; break;   // NAME_LENGTH
            case 0x92fa:   // TYPE
                if (iface == RI_UNIFORM) { const char *u; int c, t; active_uniform(p, index, &u, &c, &t); val = (GLint)g_tenums[t]; }
                else if (iface == RI_PROGRAM_INPUT) val = (GLint)g_tenums[p->si[0]->a[index].type];
                else { gl_error(GL_INVALID_OPERATION); return; }
                break;
            case 0x92fb: val = cnt ? cnt : 1; break;   // ARRAY_SIZE
            case 0x930e:   // LOCATION
                if (iface == RI_PROGRAM_INPUT) val = p->amap[p->si[0]->a[index].slot];
                else if (iface == RI_UNIFORM && index < (GLuint)p->nu) val = p->u[index].loc;
                else val = -1;
                break;
            case 0x930f: val = 0; break;   // LOCATION_INDEX
            case 0x92fc: case 0x92fd: case 0x92fe: case 0x92ff: case 0x9300: {   // OFFSET/BLOCK_INDEX/strides/ROW_MAJOR (uniform)
                const pbm_t *m = iface == RI_UNIFORM && index >= (GLuint)p->nu ? &p->bm[index - p->nu] : NULL;
                if (iface != RI_UNIFORM) { gl_error(GL_INVALID_OPERATION); return; }
                val = props[i] == 0x92fc ? (m ? (GLint)m->off : -1) : props[i] == 0x92fd ? (m ? m->blk : -1) :
                      props[i] == 0x92fe ? (m ? (cnt ? (GLint)m->stride : 0) : -1) : props[i] == 0x92ff ? (m ? (GLint)m->mstride : -1) : (m ? m->row_major : 0);
                break;
            }
            case 0x9302: if (iface != RI_UNIFORM_BLOCK) { gl_error(GL_INVALID_OPERATION); return; } val = (GLint)p->blk[index].binding; break;   // BUFFER_BINDING
            case 0x9303: if (iface != RI_UNIFORM_BLOCK) { gl_error(GL_INVALID_OPERATION); return; } val = (GLint)p->blk[index].size; break;   // BUFFER_DATA_SIZE
            case 0x9304: case 0x9305: {   // NUM_ACTIVE_VARIABLES / ACTIVE_VARIABLES
                if (iface != RI_UNIFORM_BLOCK) { gl_error(GL_INVALID_OPERATION); return; }
                int k = 0; for (int j = 0; j < p->nbm; j++) if (p->bm[j].blk == (int)index) { if (props[i] == 0x9305 && written + k < size) v[written + k] = p->nu + j; k++; }
                if (props[i] == 0x9304) val = k; else nvals = k;
                break;
            }
            case 0x9306: val = iface == RI_PROGRAM_INPUT || (iface == RI_UNIFORM_BLOCK && p->blk[index].slot[0] >= 0) ||
                               (iface == RI_UNIFORM && index < (GLuint)p->nu && (p->u[index].off[0] >= 0 || p->u[index].slot[0] >= 0)); break;
            case 0x930a: val = (iface == RI_UNIFORM_BLOCK && p->blk[index].slot[1] >= 0) ||
                               (iface == RI_UNIFORM && index < (GLuint)p->nu && (p->u[index].off[1] >= 0 || p->u[index].slot[1] >= 0)); break;
            case 0x9307: case 0x9308: case 0x9309: case 0x930b: val = 0; break;   // tess/geom/compute: no such stage here
            default: RED1("glGetProgramResourceiv property %#x not implemented", props[i]); val = 0; break;
        }
        if (nvals == 1) v[written++] = val; else written += nvals < size - written ? nvals : size - written;
    }
    if (len) *len = written;
}
// ARB assembly programs (GL_ARB_fragment_program, reported because DOOM 3 stops without it): DOOM 3 draws with GLSL and never calls these; a game that does is told in a red line,
// its programs get names but no code, and its draws go on with the current GLSL program
static float g_arb_par[2][2][64][4];static GLuint g_arb_next=1,g_arb_bound[2];static uint8_t*g_arb_live;static char*g_arb_str[2];static int g_arb_len[2];/*r69*/
static int arb_t(GLenum t){return t==0x8620?0:t==0x8804?1:-1;}
GL(glGenProgramsARB,void,GLsizei n,GLuint*out){if(!GEN_OK(n,out))return;uint8_t*nl=realloc(g_arb_live,g_arb_next+(size_t)n);if(n&&!nl){gl_error(GL_OUT_OF_MEMORY);return;}g_arb_live=nl;for(GLsizei i=0;i<n;i++){out[i]=g_arb_next;g_arb_live[g_arb_next++]=1;}}   /*r72: realloc sin comprobar*/
GL(glDeleteProgramsARB,void,GLsizei n,const GLuint*v){if(n<0||(n&&!v)){gl_error(GL_INVALID_VALUE);return;}   /*r71*/for(GLsizei i=0;i<n;i++){if(g_arb_live&&v[i]&&v[i]<g_arb_next)g_arb_live[v[i]]=0;   /*r72: Delete{0} antes de Gen escribia en NULL*/for(int t=0;t<2;t++)if(v&&g_arb_bound[t]==v[i])g_arb_bound[t]=0;}}
GL(glIsProgramARB,uint32_t,GLuint pr){return pr&&pr<g_arb_next&&g_arb_live&&g_arb_live[pr];}   /*r72*/
GL(glBindProgramARB,void,GLenum target,GLuint pr){int t=arb_t(target);if(t<0){gl_error(GL_INVALID_ENUM);return;}if(pr&&!h_glIsProgramARB(pr)){gl_error(GL_INVALID_OPERATION);return;}g_arb_bound[t]=pr;   /*r72: ligaba nombres inexistentes*/if(pr)RED1("glBindProgramARB(%#x,%u):ARB assembly programs are not implemented",target,pr);}
GL(glProgramStringARB,void,GLenum target,GLenum format,GLsizei len,const void*str){int t=arb_t(target);(void)format;if(t<0){gl_error(GL_INVALID_ENUM);return;}
if(format!=0x8875){gl_error(GL_INVALID_ENUM);return;}if(!g_arb_bound[t]){gl_error(GL_INVALID_OPERATION);return;}   /*r72: format/sin programa ignorados*/
if(len<0)len=str?(GLsizei)strlen(str):0;if(len>1<<20)len=1<<20;char*ns=malloc((size_t)len+1);if(!ns){gl_error(GL_OUT_OF_MEMORY);return;}free(g_arb_str[t]);g_arb_str[t]=ns;if(str)memcpy(g_arb_str[t],str,(size_t)len);g_arb_str[t][len]=0;g_arb_len[t]=len;
RED1("glProgramStringARB(%#x,%d bytes):ARB assembly programs are not implemented",target,len);}
GL(glGetProgramStringARB,void,GLenum target,GLenum pname,void*str){int t=arb_t(target);if(t<0||pname!=0x8628){gl_error(GL_INVALID_ENUM);return;}if(str){if(g_arb_str[t])memcpy(str,g_arb_str[t],(size_t)g_arb_len[t]+1);else *(char*)str=0;}}   /*r72: sin cadena no escribia el NUL*/
#define ARBP(name,arr,T,...)GL(name,void,GLenum target,GLuint index,__VA_ARGS__){int t=arb_t(target);if(t<0){gl_error(GL_INVALID_ENUM);return;}if(index>=64){gl_error(GL_INVALID_VALUE);return;}for(int k=0;k<4;k++)g_arb_par[t][arr][index][k]=(float)(T);}   /*r72: fv/dv NULL abajo*/
ARBP(glProgramEnvParameter4fARB,0,(k==0?x:k==1?y:k==2?z:w),GLfloat x,GLfloat y,GLfloat z,GLfloat w)
ARBP(glProgramEnvParameter4dARB,0,(k==0?x:k==1?y:k==2?z:w),GLdouble x,GLdouble y,GLdouble z,GLdouble w)
ARBP(glProgramEnvParameter4fvARB,0,(v?v[k]:0),const GLfloat*v)ARBP(glProgramEnvParameter4dvARB,0,(v?v[k]:0),const GLdouble*v)
ARBP(glProgramLocalParameter4fARB,1,(k==0?x:k==1?y:k==2?z:w),GLfloat x,GLfloat y,GLfloat z,GLfloat w)
ARBP(glProgramLocalParameter4dARB,1,(k==0?x:k==1?y:k==2?z:w),GLdouble x,GLdouble y,GLdouble z,GLdouble w)
ARBP(glProgramLocalParameter4fvARB,1,(v?v[k]:0),const GLfloat*v)ARBP(glProgramLocalParameter4dvARB,1,(v?v[k]:0),const GLdouble*v)
#define ARBG(name,arr,T)GL(name,void,GLenum target,GLuint index,T*v){int t=arb_t(target);if(t<0){gl_error(GL_INVALID_ENUM);return;}if(index>=64){gl_error(GL_INVALID_VALUE);return;}if(v)for(int k=0;k<4;k++)v[k]=(T)g_arb_par[t][arr][index][k];}
ARBG(glGetProgramEnvParameterfvARB,0,GLfloat)ARBG(glGetProgramEnvParameterdvARB,0,GLdouble)
ARBG(glGetProgramLocalParameterfvARB,1,GLfloat)ARBG(glGetProgramLocalParameterdvARB,1,GLdouble)
GL(glGetProgramivARB,void,GLenum target,GLenum pname,GLint*v){int t=arb_t(target);if(t<0){gl_error(GL_INVALID_ENUM);return;}if(!v)return;
*v=pname==0x88b6?1:pname==0x8627?g_arb_len[t]:pname==0x8677?(GLint)g_arb_bound[t]:pname==0x864b?-1:pname==0x88b4||pname==0x88b5?64:0;}
// Write count elements from location loc of the given program: comps values each (a matrix: cols columns of comps / cols), into every stage that has the uniform.
// The default block is laid out as std140: a matrix column takes 16 bytes
static void uni_write(prog_t *p, GLint loc, GLsizei count, const void *v, int comps, int is_int, int transpose, int cols) {
    int el, i = uni_of(p, loc, &el);
    if (loc == -1) return;
    if (!p || (p->linked && i < 0)) { gl_error(GL_INVALID_OPERATION); return; }   /*r71: sin programa/loc invalida en silencio; !linked= hueco host, sin error*/
    if (i < 0) return;
    if (count < 0 || (count && !v)) { gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    if (!count) return;
    puni_t *u = &p->u[i];
    int n = u->count ? u->count : 1, rows = cols ? comps / cols : comps, size = cols ? cols * 16 : 16;
    if (el >= n) return;
    if (count > n - el) count = n - el;
    if (is_samp(u->type)) {
        if (is_int && comps == 1) {
            for (GLsizei k = 0; k < count; k++) if (((const GLint *)v)[k] < 0 || ((const GLint *)v)[k] >= NUNITS) { gl_error(GL_INVALID_VALUE); return; }   /*r71: unidad sampler fuera de rango se guardaba*/
            GLint *units = u->count ? u->array_units : &u->unit;
            memcpy(units + el, v, count * sizeof *units);
        }
        return;
    }
    for (int st = 0; st < 2; st++) {
        if (u->off[st] < 0) continue;
        int stride = u->stride[st] ? u->stride[st] : size;
        for (GLsizei k = 0; k < count; k++) {
            uint8_t *d = p->ub[st] + u->off[st] + (size_t)(el + k) * stride;
            if (d + size > p->ub[st] + p->si[st]->ub_size + 16) break;
            const float *s = (const float *)v + (size_t)k * comps;
            if (cols) { for (int c = 0; c < cols; c++) for (int r = 0; r < rows; r++) ((float *)(d + c * 16))[r] = transpose ? s[r * cols + c] : s[c * rows + r]; }
            // Conversion callers initialize the number of elements passed in count. The uniform's array bound can only reduce it.
            else memcpy(d, s, (size_t)umin(comps, tcomps(u->type)) * 4);   // NOLINT(clang-analyzer-unix.cstring.UninitializedRead)
        }
        p->ub_gen[st]++;
    }
}
// Integer values for a float uniform are converted (GL would reject them; NVIDIA's driver converts), as are float values for an integer one
static void uni_ints(prog_t *p, GLint loc, GLsizei n, const GLint *v, int comps) {
    if (n < 0 || (n && !v)) { if (loc != -1) gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    int i = uni_of(p, loc, NULL);
    if (i >= 0 && !is_samp(p->u[i].type) && !is_intt(p->u[i].type)) {
        GLsizei len = n > 64 / comps ? 64 / comps : n;
        float f[64]; for (GLsizei k = 0; k < len; k++) for (int c = 0; c < comps; c++) f[k * comps + c] = (float)v[k * comps + c];
        uni_write(p, loc, len, f, comps, 0, 0, 0); return;
    }
    uni_write(p, loc, n, v, comps, 1, 0, 0);
}
static void uni_floats(prog_t *p, GLint loc, GLsizei n, const GLfloat *v, int comps) {
    if (n < 0 || (n && !v)) { if (loc != -1) gl_error(GL_INVALID_VALUE); return; }   /*r71*/
    int i = uni_of(p, loc, NULL);
    if (i >= 0 && is_intt(p->u[i].type)) {
        GLsizei len = n > 64 / comps ? 64 / comps : n;
        GLint iv[64]; for (GLsizei k = 0; k < len; k++) for (int c = 0; c < comps; c++) iv[k * comps + c] = (GLint)v[k * comps + c];
        uni_write(p, loc, len, iv, comps, 1, 0, 0); return;
    }
    uni_write(p, loc, n, v, comps, 0, 0, 0);
}
GL(glUniform1fv, void, GLint loc, GLsizei n, const GLfloat *v) { uni_floats(prog_of(S.prog), loc, n, v, 1); }
GL(glUniform2fv, void, GLint loc, GLsizei n, const GLfloat *v) { uni_floats(prog_of(S.prog), loc, n, v, 2); }
GL(glUniform3fv, void, GLint loc, GLsizei n, const GLfloat *v) { uni_floats(prog_of(S.prog), loc, n, v, 3); }
GL(glUniform4fv, void, GLint loc, GLsizei n, const GLfloat *v) { uni_floats(prog_of(S.prog), loc, n, v, 4); }
GL(glUniform1f, void, GLint loc, GLfloat x) { uni_floats(prog_of(S.prog), loc, 1, &x, 1); }
GL(glUniform2f, void, GLint loc, GLfloat x, GLfloat y) { const GLfloat v[] = {x, y}; uni_floats(prog_of(S.prog), loc, 1, v, 2); }
GL(glUniform3f, void, GLint loc, GLfloat x, GLfloat y, GLfloat z) { const GLfloat v[] = {x, y, z}; uni_floats(prog_of(S.prog), loc, 1, v, 3); }
GL(glUniform4f, void, GLint loc, GLfloat x, GLfloat y, GLfloat z, GLfloat w) { const GLfloat v[] = {x, y, z, w}; uni_floats(prog_of(S.prog), loc, 1, v, 4); }
GL(glUniform1i, void, GLint loc, GLint v) { uni_ints(prog_of(S.prog), loc, 1, &v, 1); }
GL(glUniform1iv, void, GLint loc, GLsizei n, const GLint *v) { uni_ints(prog_of(S.prog), loc, n, v, 1); }
GL(glUniform2iv, void, GLint loc, GLsizei n, const GLint *v) { uni_ints(prog_of(S.prog), loc, n, v, 2); }
GL(glUniform3iv, void, GLint loc, GLsizei n, const GLint *v) { uni_ints(prog_of(S.prog), loc, n, v, 3); }
GL(glUniform4iv, void, GLint loc, GLsizei n, const GLint *v) { uni_ints(prog_of(S.prog), loc, n, v, 4); }
GL(glUniform1uiv, void, GLint loc, GLsizei n, const GLuint *v) { uni_write(prog_of(S.prog), loc, n, v, 1, 1, 0, 0); }
GL(glUniform2uiv, void, GLint loc, GLsizei n, const GLuint *v) { uni_write(prog_of(S.prog), loc, n, v, 2, 1, 0, 0); }
GL(glUniform3uiv, void, GLint loc, GLsizei n, const GLuint *v) { uni_write(prog_of(S.prog), loc, n, v, 3, 1, 0, 0); }
GL(glUniform4uiv, void, GLint loc, GLsizei n, const GLuint *v) { uni_write(prog_of(S.prog), loc, n, v, 4, 1, 0, 0); }
#define UMAT(name, c, r) GL(name, void, GLint loc, GLsizei n, uint32_t transpose, const GLfloat *v) { uni_write(prog_of(S.prog), loc, n, v, (c) * (r), 0, (transpose & 0xff) != 0, c); }
UMAT(glUniformMatrix2fv, 2, 2) UMAT(glUniformMatrix3fv, 3, 3) UMAT(glUniformMatrix4fv, 4, 4) UMAT(glUniformMatrix2x3fv, 2, 3) UMAT(glUniformMatrix2x4fv, 2, 4)
UMAT(glUniformMatrix3x2fv, 3, 2) UMAT(glUniformMatrix3x4fv, 3, 4) UMAT(glUniformMatrix4x2fv, 4, 2) UMAT(glUniformMatrix4x3fv, 4, 3)
static prog_t *program_uniform_target(GLuint name, GLint loc, GLsizei count) {
    if (!SP_CHECK(name, 1)) return NULL;
    prog_t *p = prog_of(name);
    if (!p->linked) { gl_error(GL_INVALID_OPERATION); return NULL; }
    if (count < 0) { gl_error(GL_INVALID_VALUE); return NULL; }
    if (loc == -1) return NULL;
    int el, i = uni_of(p, loc, &el);
    if (i < 0 || el >= (p->u[i].count ? p->u[i].count : 1)) { gl_error(GL_INVALID_OPERATION); return NULL; }
    return p;
}
/* r65: escalares glUniform2i/3i/4i y 1-4ui ausentes con los *iv/*uiv
 * servidos, y glProgramUniform solo tenía 1i/4f/4fv de la familia
 * core 4.1/DSA: el resto saltaba a nulo. */
GL(glUniform2i, void, GLint loc, GLint x, GLint y) { const GLint v[] = {x, y}; uni_ints(prog_of(S.prog), loc, 1, v, 2); }
GL(glUniform3i, void, GLint loc, GLint x, GLint y, GLint z) { const GLint v[] = {x, y, z}; uni_ints(prog_of(S.prog), loc, 1, v, 3); }
GL(glUniform4i, void, GLint loc, GLint x, GLint y, GLint z, GLint w) { const GLint v[] = {x, y, z, w}; uni_ints(prog_of(S.prog), loc, 1, v, 4); }
GL(glUniform1ui, void, GLint loc, GLuint x) { uni_write(prog_of(S.prog), loc, 1, &x, 1, 1, 0, 0); }
GL(glUniform2ui, void, GLint loc, GLuint x, GLuint y) { const GLuint v[] = {x, y}; uni_write(prog_of(S.prog), loc, 1, v, 2, 1, 0, 0); }
GL(glUniform3ui, void, GLint loc, GLuint x, GLuint y, GLuint z) { const GLuint v[] = {x, y, z}; uni_write(prog_of(S.prog), loc, 1, v, 3, 1, 0, 0); }
GL(glUniform4ui, void, GLint loc, GLuint x, GLuint y, GLuint z, GLuint w) { const GLuint v[] = {x, y, z, w}; uni_write(prog_of(S.prog), loc, 1, v, 4, 1, 0, 0); }
#define PUNI_V(name, type, fn, comps) GL(name, void, GLuint pr, GLint loc, GLsizei n, const type *v) { \
    prog_t *p = program_uniform_target(pr, loc, n); if (p) fn(p, loc, n, v, comps); }
#define PUNI_U(name, comps) GL(name, void, GLuint pr, GLint loc, GLsizei n, const GLuint *v) { \
    prog_t *p = program_uniform_target(pr, loc, n); if (p) uni_write(p, loc, n, v, comps, 1, 0, 0); }
PUNI_V(glProgramUniform1fv, GLfloat, uni_floats, 1) PUNI_V(glProgramUniform2fv, GLfloat, uni_floats, 2)
PUNI_V(glProgramUniform3fv, GLfloat, uni_floats, 3)
PUNI_V(glProgramUniform1iv, GLint, uni_ints, 1) PUNI_V(glProgramUniform2iv, GLint, uni_ints, 2)
PUNI_V(glProgramUniform3iv, GLint, uni_ints, 3) PUNI_V(glProgramUniform4iv, GLint, uni_ints, 4)
PUNI_U(glProgramUniform1uiv, 1) PUNI_U(glProgramUniform2uiv, 2) PUNI_U(glProgramUniform3uiv, 3) PUNI_U(glProgramUniform4uiv, 4)
GL(glProgramUniform1f, void, GLuint pr, GLint loc, GLfloat x) { h_glProgramUniform1fv(pr, loc, 1, &x); }
GL(glProgramUniform2f, void, GLuint pr, GLint loc, GLfloat x, GLfloat y) { const GLfloat v[] = {x, y}; h_glProgramUniform2fv(pr, loc, 1, v); }
GL(glProgramUniform3f, void, GLuint pr, GLint loc, GLfloat x, GLfloat y, GLfloat z) { const GLfloat v[] = {x, y, z}; h_glProgramUniform3fv(pr, loc, 1, v); }
GL(glProgramUniform2i, void, GLuint pr, GLint loc, GLint x, GLint y) { const GLint v[] = {x, y}; h_glProgramUniform2iv(pr, loc, 1, v); }
GL(glProgramUniform3i, void, GLuint pr, GLint loc, GLint x, GLint y, GLint z) { const GLint v[] = {x, y, z}; h_glProgramUniform3iv(pr, loc, 1, v); }
GL(glProgramUniform4i, void, GLuint pr, GLint loc, GLint x, GLint y, GLint z, GLint w) { const GLint v[] = {x, y, z, w}; h_glProgramUniform4iv(pr, loc, 1, v); }
GL(glProgramUniform1ui, void, GLuint pr, GLint loc, GLuint x) { h_glProgramUniform1uiv(pr, loc, 1, &x); }
GL(glProgramUniform2ui, void, GLuint pr, GLint loc, GLuint x, GLuint y) { const GLuint v[] = {x, y}; h_glProgramUniform2uiv(pr, loc, 1, v); }
GL(glProgramUniform3ui, void, GLuint pr, GLint loc, GLuint x, GLuint y, GLuint z) { const GLuint v[] = {x, y, z}; h_glProgramUniform3uiv(pr, loc, 1, v); }
GL(glProgramUniform4ui, void, GLuint pr, GLint loc, GLuint x, GLuint y, GLuint z, GLuint w) { const GLuint v[] = {x, y, z, w}; h_glProgramUniform4uiv(pr, loc, 1, v); }
#define PMAT(name, c, r) GL(name, void, GLuint pr, GLint loc, GLsizei n, uint32_t tr, const GLfloat *v) { \
    prog_t *p = program_uniform_target(pr, loc, n); if (p) uni_write(p, loc, n, v, (c) * (r), 0, (tr & 0xff) != 0, c); }
PMAT(glProgramUniformMatrix2fv, 2, 2) PMAT(glProgramUniformMatrix3fv, 3, 3) PMAT(glProgramUniformMatrix4fv, 4, 4)
PMAT(glProgramUniformMatrix2x3fv, 2, 3) PMAT(glProgramUniformMatrix2x4fv, 2, 4) PMAT(glProgramUniformMatrix3x2fv, 3, 2)
PMAT(glProgramUniformMatrix3x4fv, 3, 4) PMAT(glProgramUniformMatrix4x2fv, 4, 2) PMAT(glProgramUniformMatrix4x3fv, 4, 3)
GL(glProgramUniform1i, void, GLuint name, GLint loc, GLint v) {
    prog_t *p = program_uniform_target(name, loc, 1);
    if (p) uni_ints(p, loc, 1, &v, 1);
}
GL(glProgramUniform4fv, void, GLuint name, GLint loc, GLsizei n, const GLfloat *v) {
    prog_t *p = program_uniform_target(name, loc, n);
    if (p) uni_floats(p, loc, n, v, 4);
}
GL(glProgramUniform4f, void, GLuint name, GLint loc, GLfloat x, GLfloat y, GLfloat z, GLfloat w) {
    const GLfloat v[] = {x, y, z, w};
    h_glProgramUniform4fv(name, loc, 1, v);
}
// Values read back from the program's own copy (LÖVE keeps the values a shader initialises its uniforms with): the first stage that has the uniform
static void uni_read(GLuint pr, GLint loc, void *out, int as_int) {
    prog_t *p = prog_of(pr);
    int el, i = uni_of(p, loc, &el);
    if (!p || (p->linked && i < 0) || !out) { gl_error(GL_INVALID_OPERATION); return; }   /*r71*/
    if (i < 0) return;
    const puni_t *u = &p->u[i];
    if (el >= (u->count ? u->count : 1)) return;
    if (is_samp(u->type)) {
        GLint unit = u->count ? u->array_units[el] : u->unit;
        if (as_int) *(GLint *)out = unit; else *(GLfloat *)out = (GLfloat)unit;
        return;
    }
    int st = u->off[0] >= 0 ? 0 : 1; if (u->off[st] < 0) return;
    int cols = tcols(u->type), rows = cols ? tcomps(u->type) / cols : tcomps(u->type);
    const uint8_t *d = p->ub[st] + u->off[st] + (size_t)el * (u->stride[st] ? u->stride[st] : cols ? cols * 16 : 16);
    for (int c = 0; c < (cols ? cols : 1); c++) for (int r = 0; r < rows; r++) {
        const uint8_t *s = d + c * 16 + r * 4; int k = c * rows + r;
        if (as_int == is_intt(u->type)) memcpy((uint8_t *)out + k * 4, s, 4);
        else if (as_int) { float f; memcpy(&f, s, 4); ((GLint *)out)[k] = (GLint)f; }
        else { GLint i; memcpy(&i, s, 4); ((GLfloat *)out)[k] = (GLfloat)i; }
    }
}
GL(glGetUniformfv, void, GLuint pr, GLint loc, GLfloat *v) { uni_read(pr, loc, v, 0); }
GL(glGetUniformiv, void, GLuint pr, GLint loc, GLint *v) { uni_read(pr, loc, v, 1); }
GL(glGetUniformuiv, void, GLuint pr, GLint loc, GLuint *v) { uni_read(pr, loc, v, 1); }
/* r65: glGetnUniform* (core 4.5): no escribir más allá de bufSize. */
static int uni_comps(GLuint pr, GLint loc) {
    prog_t *p = prog_of(pr); int el, i = uni_of(p, loc, &el);
    return i < 0 ? 0 : tcomps(p->u[i].type);
}
GL(glGetnUniformfv, void, GLuint pr, GLint loc, GLsizei buf, GLfloat *v) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    if ((size_t)uni_comps(pr, loc) * 4 > (size_t)buf) { gl_error(GL_INVALID_OPERATION); return; }
    uni_read(pr, loc, v, 0);
}
GL(glGetnUniformiv, void, GLuint pr, GLint loc, GLsizei buf, GLint *v) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    if ((size_t)uni_comps(pr, loc) * 4 > (size_t)buf) { gl_error(GL_INVALID_OPERATION); return; }
    uni_read(pr, loc, v, 1);
}
GL(glGetnUniformuiv, void, GLuint pr, GLint loc, GLsizei buf, GLuint *v) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    if ((size_t)uni_comps(pr, loc) * 4 > (size_t)buf) { gl_error(GL_INVALID_OPERATION); return; }
    uni_read(pr, loc, v, 1);
}
GL(glGetnUniformdv, void, GLuint pr, GLint loc, GLsizei buf, GLdouble *v) {
    if (buf < 0) { gl_error(GL_INVALID_VALUE); return; }
    int n = uni_comps(pr, loc);
    if ((size_t)n * 8 > (size_t)buf) { gl_error(GL_INVALID_OPERATION); return; }
    GLfloat f[16] = {0}; uni_read(pr, loc, f, 0);
    for (int i = 0; i < n && i < 16; i++) v[i] = f[i];
}

/* r66: core 4.5/DSA a nulo pese a anunciarse; delega al singular servido. */
static void va_set(GLuint i, int n, const double *v, int kind) {
if (i >= 16) { gl_error(GL_INVALID_VALUE); return; }
double d[4] = {0, 0, 0, 1};
for (int k = 0; k < n; k++) d[k] = v[k];
for (int k = 0; k < 4; k++) {
    S.va[i][k] = (float)d[k];
    S.va_i[i][k] = kind == 2 ? (int32_t)(uint32_t)(d[k] <= 0 ? 0 : d[k] >= 4294967295.0 ? 4294967295u : (uint32_t)d[k])
                              : d[k] <= -2147483648.0 ? INT32_MIN : d[k] >= 2147483647.0 ? INT32_MAX : (int32_t)d[k];
}
S.va_kind[i] = (uint8_t)kind;
}
#define VA_S(name, T, n, k, c) GL(name, void, GLuint i, T x) { double v[1] = {c}; va_set(i, n, v, k); }
#define VA_2(name, T, k, c) GL(name, void, GLuint i, T x, T y) { double v[2] = {c(x), c(y)}; va_set(i, 2, v, k); }
#define VA_3(name, T, k, c) GL(name, void, GLuint i, T x, T y, T z) { double v[3] = {c(x), c(y), c(z)}; va_set(i, 3, v, k); }
#define VA_4(name, T, k, c) GL(name, void, GLuint i, T x, T y, T z, T w) { double v[4] = {c(x), c(y), c(z), c(w)}; va_set(i, 4, v, k); }
#define VA_V(name, T, n, k, c) GL(name, void, GLuint i, const T *v) { if (!v) { gl_error(GL_INVALID_VALUE); return; } double d[4]; for (int j = 0; j < n; j++) d[j] = c(v[j]); va_set(i, n, d, k); }
#define VA_ID(x) (double)(x)
#define VA_NB(x) fmax(-1, (x) / 127.0)
#define VA_NUB(x) ((x) / 255.0)
#define VA_NS(x) fmax(-1, (x) / 32767.0)
#define VA_NUS(x) ((x) / 65535.0)
#define VA_NI(x) fmax(-1, (x) / 2147483647.0)
#define VA_NUI(x) ((x) / 4294967295.0)
VA_S(glVertexAttrib1f, GLfloat, 1, 0, x) VA_2(glVertexAttrib2f, GLfloat, 0, VA_ID) VA_3(glVertexAttrib3f, GLfloat, 0, VA_ID)
VA_V(glVertexAttrib1fv, GLfloat, 1, 0, VA_ID) VA_V(glVertexAttrib2fv, GLfloat, 2, 0, VA_ID) VA_V(glVertexAttrib3fv, GLfloat, 3, 0, VA_ID)
VA_S(glVertexAttrib1s, int16_t, 1, 0, x) VA_2(glVertexAttrib2s, int16_t, 0, VA_ID) VA_3(glVertexAttrib3s, int16_t, 0, VA_ID) VA_4(glVertexAttrib4s, int16_t, 0, VA_ID)
VA_V(glVertexAttrib1sv, int16_t, 1, 0, VA_ID) VA_V(glVertexAttrib2sv, int16_t, 2, 0, VA_ID) VA_V(glVertexAttrib3sv, int16_t, 3, 0, VA_ID) VA_V(glVertexAttrib4sv, int16_t, 4, 0, VA_ID)
VA_S(glVertexAttrib1d, GLdouble, 1, 0, x) VA_2(glVertexAttrib2d, GLdouble, 0, VA_ID) VA_3(glVertexAttrib3d, GLdouble, 0, VA_ID) VA_4(glVertexAttrib4d, GLdouble, 0, VA_ID)
VA_V(glVertexAttrib1dv, GLdouble, 1, 0, VA_ID) VA_V(glVertexAttrib2dv, GLdouble, 2, 0, VA_ID) VA_V(glVertexAttrib3dv, GLdouble, 3, 0, VA_ID) VA_V(glVertexAttrib4dv, GLdouble, 4, 0, VA_ID)
VA_V(glVertexAttrib4bv, int8_t, 4, 0, VA_ID) VA_V(glVertexAttrib4iv, GLint, 4, 0, VA_ID)
VA_V(glVertexAttrib4ubv, uint8_t, 4, 0, VA_ID) VA_V(glVertexAttrib4usv, uint16_t, 4, 0, VA_ID) VA_V(glVertexAttrib4uiv, GLuint, 4, 0, VA_ID)
VA_V(glVertexAttrib4Nbv, int8_t, 4, 0, VA_NB) VA_V(glVertexAttrib4Nsv, int16_t, 4, 0, VA_NS) VA_V(glVertexAttrib4Niv, GLint, 4, 0, VA_NI)
GL(glVertexAttrib4Nub, void, GLuint i, uint8_t x, uint8_t y, uint8_t z, uint8_t w) { double v[4] = {x/255.0, y/255.0, z/255.0, w/255.0}; va_set(i, 4, v, 0); }
VA_V(glVertexAttrib4Nubv, uint8_t, 4, 0, VA_NUB)
VA_V(glVertexAttrib4Nusv, uint16_t, 4, 0, VA_NUS) VA_V(glVertexAttrib4Nuiv, GLuint, 4, 0, VA_NUI)
VA_S(glVertexAttribI1i, GLint, 1, 1, x) VA_2(glVertexAttribI2i, GLint, 1, VA_ID) VA_3(glVertexAttribI3i, GLint, 1, VA_ID) VA_4(glVertexAttribI4i, GLint, 1, VA_ID)
VA_V(glVertexAttribI1iv, GLint, 1, 1, VA_ID) VA_V(glVertexAttribI2iv, GLint, 2, 1, VA_ID) VA_V(glVertexAttribI3iv, GLint, 3, 1, VA_ID) VA_V(glVertexAttribI4iv, GLint, 4, 1, VA_ID)
VA_S(glVertexAttribI1ui, GLuint, 1, 2, x) VA_2(glVertexAttribI2ui, GLuint, 2, VA_ID) VA_3(glVertexAttribI3ui, GLuint, 2, VA_ID) VA_4(glVertexAttribI4ui, GLuint, 2, VA_ID)
VA_V(glVertexAttribI1uiv, GLuint, 1, 2, VA_ID) VA_V(glVertexAttribI2uiv, GLuint, 2, 2, VA_ID) VA_V(glVertexAttribI3uiv, GLuint, 3, 2, VA_ID) VA_V(glVertexAttribI4uiv, GLuint, 4, 2, VA_ID)
VA_V(glVertexAttribI4bv, int8_t, 4, 1, VA_ID) VA_V(glVertexAttribI4ubv, uint8_t, 4, 2, VA_ID)
VA_V(glVertexAttribI4sv, int16_t, 4, 1, VA_ID) VA_V(glVertexAttribI4usv, uint16_t, 4, 2, VA_ID)
VA_S(glVertexAttribL1d, GLdouble, 1, 0, x) VA_2(glVertexAttribL2d, GLdouble, 0, VA_ID) VA_3(glVertexAttribL3d, GLdouble, 0, VA_ID) VA_4(glVertexAttribL4d, GLdouble, 0, VA_ID)
VA_V(glVertexAttribL1dv, GLdouble, 1, 0, VA_ID) VA_V(glVertexAttribL2dv, GLdouble, 2, 0, VA_ID) VA_V(glVertexAttribL3dv, GLdouble, 3, 0, VA_ID) VA_V(glVertexAttribL4dv, GLdouble, 4, 0, VA_ID)
static void va_packed(GLuint i, GLenum type, uint32_t norm, uint32_t v, int n) {   
if (type != 0x8d9f && type != 0x8368) { RED1("glVertexAttribP type %#x not implemented", type); gl_error(GL_INVALID_ENUM); return; }
int sgn = type == 0x8d9f; double d[4] = {0, 0, 0, 1};
for (int k = 0; k < n && k < 3; k++) { uint32_t x = v >> (10 * k) & 1023; d[k] = !norm ? (sgn ? ((int)x >= 512 ? (int)x - 1024 : (int)x) : (double)x) : sgn ? fmax(-1, ((int)x >= 512 ? (int)x - 1024 : (int)x) / 511.0) : x / 1023.0; }
if (n == 4) { uint32_t x = v >> 30 & 3; d[3] = !norm ? (sgn ? ((int)x >= 2 ? (int)x - 4 : (int)x) : (double)x) : sgn ? fmax(-1, (double)((int)x >= 2 ? (int)x - 4 : (int)x)) : x / 3.0; }
va_set(i, n, d, 0);
}
GL(glVertexAttribP1ui, void, GLuint i, GLenum t, uint32_t norm, GLuint v) { va_packed(i, t, norm, v, 1); }
GL(glVertexAttribP2ui, void, GLuint i, GLenum t, uint32_t norm, GLuint v) { va_packed(i, t, norm, v, 2); }
GL(glVertexAttribP3ui, void, GLuint i, GLenum t, uint32_t norm, GLuint v) { va_packed(i, t, norm, v, 3); }
GL(glVertexAttribP4ui, void, GLuint i, GLenum t, uint32_t norm, GLuint v) { va_packed(i, t, norm, v, 4); }
GL(glVertexAttribP1uiv, void, GLuint i, GLenum t, uint32_t norm, const GLuint *v) { if (OUT_OK(v)) va_packed(i, t, norm, v[0], 1); }   /*r73*/
GL(glVertexAttribP2uiv, void, GLuint i, GLenum t, uint32_t norm, const GLuint *v) { if (OUT_OK(v)) va_packed(i, t, norm, v[0], 2); }   /*r73*/
GL(glVertexAttribP3uiv, void, GLuint i, GLenum t, uint32_t norm, const GLuint *v) { if (OUT_OK(v)) va_packed(i, t, norm, v[0], 3); }   /*r73*/
GL(glVertexAttribP4uiv, void, GLuint i, GLenum t, uint32_t norm, const GLuint *v) { if (OUT_OK(v)) va_packed(i, t, norm, v[0], 4); }   /*r73*/
static int va_get(GLuint i, GLenum p, GLint *v) {
if (!v) { gl_error(GL_INVALID_VALUE); return 1; }   /*r72*/
if (i >= 16) { gl_error(GL_INVALID_VALUE); return 1; }
vao_t *o = cur_vao(); vattr_t *a = &o->a[i]; vbind_t *b = vb_of(o, (int)i);
switch (p) {
    case 0x8622: *v = a->on; return 1; case 0x8623: *v = a->size; return 1;
    case 0x8624: *v = b->stride; return 1; case 0x8625: *v = (GLint)(a->type ? a->type : GL_FLOAT); return 1;
    case 0x886a: *v = a->norm; return 1; case 0x88fd: *v = a->integer; return 1; case 0x874e: *v = 0; return 1;
    case 0x88fe: *v = b->div; return 1; case 0x82d4: *v = a->bind ? a->bind - 1 : (GLint)i; return 1;
    case 0x82d5: *v = (GLint)a->rel; return 1;
}
return 0;
}
GL(glGetVertexAttribfv, void, GLuint i, GLenum p, GLfloat *v) {
if (!OUT_OK(v)) return;   /*r73*/
if (p == 0x8626) { if (!OUT_OK(v)) return; if (i < 16) memcpy(v, S.va[i], sizeof S.va[i]); else gl_error(GL_INVALID_VALUE); return; }   /*r72*/
GLint iv; if (va_get(i, p, &iv)) *v = (GLfloat)iv; else gl_error(GL_INVALID_ENUM);
}
GL(glGetVertexAttribiv, void, GLuint i, GLenum p, GLint *v) {
if (p == 0x8626) { if (!OUT_OK(v) || i >= 16) { if (v) gl_error(GL_INVALID_VALUE); return; } for (int k = 0; k < 4; k++) v[k] = S.va_kind[i] ? S.va_i[i][k] : (GLint)S.va[i][k]; return; }   /*r72*/
if (!va_get(i, p, v)) gl_error(GL_INVALID_ENUM);
}
GL(glGetVertexAttribIiv, void, GLuint i, GLenum p, GLint *v) { h_glGetVertexAttribiv(i, p, v); }
GL(glGetVertexAttribIuiv, void, GLuint i, GLenum p, GLuint *v) {
if (!OUT_OK(v)) return;   /*r73*/
if (p == 0x8626 && i < 16) { if (!OUT_OK(v)) return; for (int k = 0; k < 4; k++) v[k] = (GLuint)S.va_i[i][k]; return; }   /*r72*/
GLint iv; if (va_get(i, p, &iv)) *v = (GLuint)iv; else gl_error(GL_INVALID_ENUM);
}
GL(glGetVertexAttribLdv, void, GLuint i, GLenum p, GLdouble *v) {
if (!OUT_OK(v)) return;   /*r73*/
if (p == 0x8626 && i < 16) { if (!OUT_OK(v)) return; for (int k = 0; k < 4; k++) v[k] = S.va[i][k]; return; }   /*r72*/
GLint iv; if (va_get(i, p, &iv)) *v = iv; else gl_error(GL_INVALID_ENUM);
}
GL(glGetVertexAttribPointerv, void, GLuint i, GLenum p, void **v) {
if (!OUT_OK(v) || p != 0x8645 || i >= 16) { if (v) gl_error(p != 0x8645 ? GL_INVALID_ENUM : GL_INVALID_VALUE); return; }   /*r72*/
vao_t *o = cur_vao(); *v = (void *)(uintptr_t)(vb_of(o, (int)i)->off + o->a[i].rel);
}
static int vao_dsa(GLuint name, GLuint *save) {
if (!name || name >= g_nvaos || !g_vaos[name] || !g_vaos[name]->bound) { gl_error(GL_INVALID_OPERATION); return 0; }   /*r73*/
*save = S.vao; S.vao = name; return 1;
}
#define VAO_DSA(name, call) GLuint sv; if (vao_dsa(name, &sv)) { call; S.vao = sv; }
GL(glVertexArrayVertexBuffer, void, GLuint vao, GLuint bi, GLuint buf, GLintptr off, GLsizei stride) { VAO_DSA(vao, h_glBindVertexBuffer(bi, buf, off, stride)) }
GL(glVertexArrayVertexBuffers, void, GLuint vao, GLuint first, GLsizei n, const GLuint *bufs, const GLintptr *offs, const GLsizei *strides) { VAO_DSA(vao, h_glBindVertexBuffers(first, n, bufs, offs, strides)) }
GL(glVertexArrayElementBuffer, void, GLuint vao, GLuint buf) { VAO_DSA(vao, h_glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, buf)) }
GL(glVertexArrayAttribFormat, void, GLuint vao, GLuint i, GLint size, GLenum type, uint32_t norm, GLuint rel) { VAO_DSA(vao, h_glVertexAttribFormat(i, size, type, norm, rel)) }
GL(glVertexArrayAttribIFormat, void, GLuint vao, GLuint i, GLint size, GLenum type, GLuint rel) { VAO_DSA(vao, h_glVertexAttribIFormat(i, size, type, rel)) }
GL(glVertexArrayAttribLFormat, void, GLuint vao, GLuint i, GLint size, GLenum type, GLuint rel) { VAO_DSA(vao, h_glVertexAttribLFormat(i, size, type, rel)) }
GL(glVertexArrayAttribBinding, void, GLuint vao, GLuint i, GLuint bi) { VAO_DSA(vao, h_glVertexAttribBinding(i, bi)) }
GL(glVertexArrayBindingDivisor, void, GLuint vao, GLuint bi, GLuint d) { VAO_DSA(vao, h_glVertexBindingDivisor(bi, d)) }
GL(glGetVertexArrayiv, void, GLuint vao, GLenum p, GLint *v) { VAO_DSA(vao, h_glGetIntegerv(p, v)) }
GL(glGetVertexArrayIndexediv, void, GLuint vao, GLuint i, GLenum p, GLint *v) {
if (!OUT_OK(v)) return;   /*r72*/
if (!vao || vao >= g_nvaos || !g_vaos[vao] || !g_vaos[vao]->bound) { gl_error(GL_INVALID_OPERATION); return; } if (i >= 16) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
vao_t *o = g_vaos[vao]; vbind_t *b = &o->b[i];
switch (p) {
    case 0x82d6: *v = b->div; return; case 0x82d7: *v = (GLint)b->off; return;
    case 0x8f4f: *v = (GLint)b->buf.name; return; case 0x8624: *v = b->stride; return;
    default: { GLuint sv; if (vao_dsa(vao, &sv)) { if (!va_get(i, p, v)) gl_error(GL_INVALID_ENUM); S.vao = sv; } return; }
}
}
GL(glGetVertexArrayIndexed64iv, void, GLuint vao, GLuint i, GLenum p, int64_t *v) {
if (!OUT_OK(v)) return;   /*r72*/
if (!vao || vao >= g_nvaos || !g_vaos[vao] || !g_vaos[vao]->bound) { gl_error(GL_INVALID_OPERATION); return; } if (i >= 16) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
if (p == 0x82d7) { *v = (int64_t)g_vaos[vao]->b[i].off; return; }
GLint iv = 0; h_glGetVertexArrayIndexediv(vao, i, p, &iv); *v = iv;   /*r73*/
}
static int fb_dsa(GLuint fb) { if (fb && (!fb_of(fb) || !fb_of(fb)->bound)) { gl_error(GL_INVALID_OPERATION); return 0; } return 1; }
GLB(glNamedFramebufferTextureLayer, void, GLuint fb, GLenum att, GLuint t, GLint level, GLint layer) {
if (!fb_dsa(fb)) return;
if (t && (!tex_of(t) || !tex_of(t)->target)) { gl_error(GL_INVALID_VALUE); return; }
fb_attach_obj(fb, att, 1, t, t ? level : 0, t ? layer : 0, 1);
}
GLB(glNamedFramebufferRenderbuffer, void, GLuint fb, GLenum att, GLenum rbt, GLuint r) { if (rbt != GL_RENDERBUFFER) { gl_error(GL_INVALID_ENUM); return; } if (fb_dsa(fb)) fb_attach_obj(fb, att, 2, r, 0, 0, 1); }   /*r73*/
GLB(glNamedFramebufferDrawBuffer, void, GLuint fb, GLenum b) { if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; h_glDrawBuffers(1, &b); S.fb = sv; } }
GLB(glNamedFramebufferDrawBuffers, void, GLuint fb, GLsizei n, const GLenum *b) { if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; h_glDrawBuffers(n, b); S.fb = sv; } }
GL(glNamedFramebufferReadBuffer, void, GLuint fb, GLenum b) { if (fb_dsa(fb)) { GLuint sv = S.read_fb; S.read_fb = fb; h_glReadBuffer(b); S.read_fb = sv; } }
GLB(glClearNamedFramebufferfv, void, GLuint fb, GLenum buf, GLint db, const GLfloat *v) { if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; h_glClearBufferfv(buf, db, v); S.fb = sv; } }
GLB(glClearNamedFramebufferiv, void, GLuint fb, GLenum buf, GLint db, const GLint *v) { if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; h_glClearBufferiv(buf, db, v); S.fb = sv; } }
GLB(glClearNamedFramebufferuiv, void, GLuint fb, GLenum buf, GLint db, const GLuint *v) { if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; h_glClearBufferuiv(buf, db, v); S.fb = sv; } }
GLB(glClearNamedFramebufferfi, void, GLuint fb, GLenum buf, GLint db, GLfloat d, GLint s) { if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; h_glClearBufferfi(buf, db, d, s); S.fb = sv; } }
GL_SPLIT_STACK(glBlitNamedFramebuffer, void, 24, GLuint rf, GLuint df, GLint sx0, GLint sy0, GLint sx1, GLint sy1, GLint dx0, GLint dy0, GLint dx1, int64_t dy1, int64_t mask, int64_t filter) {
if ((mask & ~0x4500) || ((mask & 0x500) && filter == GL_LINEAR)) { gl_error(mask & ~0x4500 ? GL_INVALID_VALUE : GL_INVALID_OPERATION); return; } if (filter != GL_NEAREST && filter != GL_LINEAR) { gl_error(GL_INVALID_ENUM); return; } if (!fb_dsa(rf) || !fb_dsa(df)) return;   /*r73*/
GLuint sr = S.read_fb, sd = S.fb; S.read_fb = rf; S.fb = df;
blit_args a = {{sx0, sy0, sx1, sy1}, {dx0, dy0, dx1, (GLint)dy1}, (GLbitfield)mask};
((void (*)(const blit_args *))(const void *)blit_impl_bs)(&a);
S.read_fb = sr; S.fb = sd;
}
GL(glInvalidateNamedFramebufferData, void, GLuint fb, GLsizei n, const GLenum *att) { if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; (void)inval_ok(GL_FRAMEBUFFER, n, att); S.fb = sv; } }   /*r73*/
GL_SPLIT_STACK(glInvalidateNamedFramebufferSubData, void, 8, GLuint fb, GLsizei n, const GLenum *att, GLint x, GLint y, GLsizei w, GLsizei h) {
(void)x; (void)y; if (w < 0 || h < 0) { gl_error(GL_INVALID_VALUE); return; } if (fb_dsa(fb)) { GLuint sv = S.fb; S.fb = fb; (void)inval_ok(GL_FRAMEBUFFER, n, att); S.fb = sv; }   /*r73*/
}
GL(glGetNamedFramebufferAttachmentParameteriv, void, GLuint fb, GLenum att, GLenum p, GLint *v) {
if (!fb_dsa(fb)) return; GLuint sv = S.fb; S.fb = fb; h_glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER, att, p, v); S.fb = sv;
}
static int rb_dsa(GLuint name, rb_bind_t *save) {
rb_t *r = rb_of(name);
if (!r || !r->bound) { gl_error(GL_INVALID_OPERATION); return 0; }
*save = S.rb; S.rb = (rb_bind_t){name, r}; return 1;
}
GLB(glNamedRenderbufferStorage, void, GLuint name, GLenum ifmt, GLsizei w, GLsizei h) {
rb_bind_t sv; if (rb_dsa(name, &sv)) { h_glRenderbufferStorage(GL_RENDERBUFFER, ifmt, w, h); S.rb = sv; }
}
GLB(glNamedRenderbufferStorageMultisample, void, GLuint name, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h) {
rb_bind_t sv; if (rb_dsa(name, &sv)) { h_glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, ifmt, w, h); S.rb = sv; }
}
GL(glGetNamedRenderbufferParameteriv, void, GLuint name, GLenum p, GLint *v) {
rb_bind_t sv; if (rb_dsa(name, &sv)) { h_glGetRenderbufferParameteriv(GL_RENDERBUFFER, p, v); S.rb = sv; }
}
static tex_bind_t *tex_dsa(GLuint name, tex_bind_t *save) {
tex_t *t = tex_of(name);
if (!t || !t->target) { gl_error(GL_INVALID_OPERATION); return NULL; }
tex_bind_t *slot = unit_slot(S.unit, t->target);
if (!slot) { RED1("DSA texture target %#x not implemented", t->target); return NULL; }
*save = *slot; tex_bind_set(slot, name, t); return slot;
}
#define TEX_DSA(name, call) tex_bind_t sv; tex_bind_t *slot = tex_dsa(name, &sv); if (slot) { GLenum tgt = tex_of(name)->target; (void)tgt; call; tex_bind_set(slot, sv.name, sv.obj); }
GL(glBindTextureUnit, void, GLuint unit, GLuint tex) {
if (unit >= NUNITS) { gl_error(GL_INVALID_VALUE); return; }
if (!tex) { h_glBindTextures(unit, 1, NULL); return; }
tex_t *t = tex_of(tex);
if (!t || !t->target) { gl_error(GL_INVALID_OPERATION); return; }
tex_bind_t *slot = unit_slot((int)unit, t->target);
if (!slot) { RED1("glBindTextureUnit target %#x not implemented", t->target); return; }
tex_bind_set(slot, tex, t);
}
GLB(glTextureStorage3D, void, GLuint name, GLsizei levels, GLenum ifmt, GLsizei w, GLsizei h, GLsizei d) {
tex_t *t = tex_of(name);
if (!t || (t->target != GL_TEXTURE_3D && t->target != GL_TEXTURE_2D_ARRAY)) { gl_error(GL_INVALID_OPERATION); return; }
if (levels < 1 || w < 1 || h < 1 || d < 1 || w > 16384 || h > 16384 || d > 2048) { gl_error(GL_INVALID_VALUE); return; }
if (t->slevels || (uint32_t)levels > tex_max_levels((uint32_t)w, (uint32_t)h, t->target == GL_TEXTURE_3D ? (uint32_t)d : 1)) { gl_error(GL_INVALID_OPERATION); return; }
if (tex_unsized_ifmt(ifmt)) { gl_error(GL_INVALID_ENUM); return; }
int cv, f = fmt_pick((GLint)ifmt, 0, 0, &cv);
if (f < 0) { RED1("glTextureStorage3D(%#x, %#x) not implemented", t->target, ifmt); return; }
tex_storage_set(t, levels, ifmt, f, w, h, d);
}
GL(glTextureStorage1D, void, GLuint name, GLsizei levels, GLenum ifmt, GLsizei w) {
(void)name; (void)levels; (void)ifmt; (void)w; RED1("glTextureStorage1D: 1D not implemented"); gl_error(GL_INVALID_OPERATION);
}
GL(glTextureStorage2DMultisample, void, GLuint name, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h, uint32_t fixed) {
(void)name; (void)samples; (void)ifmt; (void)w; (void)h; (void)fixed;
RED1("glTextureStorage2DMultisample: MS textures not implemented"); gl_error(GL_INVALID_OPERATION);
}
GL_SPLIT_STACK(glTextureStorage3DMultisample, void, 8, GLuint name, GLsizei samples, GLenum ifmt, GLsizei w, GLsizei h, GLsizei d, uint32_t fixed) {
(void)name; (void)samples; (void)ifmt; (void)w; (void)h; (void)d; (void)fixed;
RED1("glTextureStorage3DMultisample: MS textures not implemented"); gl_error(GL_INVALID_OPERATION);
}
GL_SPLIT_STACK(glTextureSubImage3D, void, 24, GLuint name, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, int64_t d, int64_t format, int64_t type, const void *pixels) {
TEX_DSA(name, h_glTexSubImage3D(tgt, level, x, y, z, w, h, (GLsizei)d, (GLenum)format, (GLenum)type, pixels))
}
GL(glCompressedTextureImage2D, void, GLuint name, GLint level, GLenum ifmt, GLsizei w, GLsizei h, GLint border, GLsizei size, const void *data) {
compressed_call((compressed_args){.format = ifmt, .level = level, .w = w, .h = h, .d = 1, .border = border, .size = size, .data = data, .dims = 2, .dsa = 1, .tex_name = name});
}
GL_SPLIT_STACK(glCompressedTextureImage3D, void, 8, GLuint name, GLint level, GLenum ifmt, GLsizei w, GLsizei h, GLsizei d, GLint border, GLsizei size, const void *data) {
compressed_call((compressed_args){.format = ifmt, .level = level, .w = w, .h = h, .d = d, .border = border, .size = size, .data = data, .dims = 3, .dsa = 1, .tex_name = name});
}
GL_SPLIT_STACK(glCompressedTextureSubImage3D, void, 24, GLuint name, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, int64_t d, int64_t format, int64_t size, const void *data) {
compressed_call((compressed_args){.format = (GLenum)format, .level = level, .x = x, .y = y, .z = z, .w = w, .h = h, .d = (GLsizei)d, .size = (GLsizei)size, .data = data, .sub = 1, .dims = 3, .dsa = 1, .tex_name = name});
}
GL_SPLIT_STACK(glCopyTextureSubImage2D, void, 16, GLuint name, GLint level, GLint xo, GLint yo, GLint x, GLint y, GLsizei w, GLsizei h) {
TEX_DSA(name, h_glCopyTexSubImage2D(tgt, level, xo, yo, x, y, w, h))
}
GL_SPLIT_STACK(glCopyTextureSubImage3D, void, 24, GLuint name, GLint level, GLint xo, GLint yo, int64_t zo, int64_t x, int64_t y, int64_t w, int64_t h) {
TEX_DSA(name, h_glCopyTexSubImage3D(tgt, level, xo, yo, (GLint)zo, (GLint)x, (GLint)y, (GLsizei)w, (GLsizei)h))
}
GLB(glGetTextureImage, void, GLuint name, GLint level, GLenum format, GLenum type, void *data) { TEX_DSA(name, h_glGetTexImage(tgt, level, format, type, data)) }
GLB(glGetCompressedTextureImage, void, GLuint name, GLint level, void *data) { TEX_DSA(name, h_glGetCompressedTexImage(tgt, level, data)) }
GL(glGetTextureLevelParameteriv, void, GLuint name, GLint level, GLenum p, GLint *v) { TEX_DSA(name, h_glGetTexLevelParameteriv(tgt, level, p, v)) }
GL(glGetTextureLevelParameterfv, void, GLuint name, GLint level, GLenum p, GLfloat *v) {
if (!OUT_OK(v)) return;   /*r72*/
GLint iv = 0; h_glGetTextureLevelParameteriv(name, level, p, &iv); *v = (GLfloat)iv;
}
GL(glGetTexLevelParameterfv, void, GLenum target, GLint level, GLenum p, GLfloat *v) {
if (!OUT_OK(v)) return;   /*r72*/
GLint iv = 0; h_glGetTexLevelParameteriv(target, level, p, &iv); *v = (GLfloat)iv;
}
GL_SPLIT_STACK(glGetTextureSubImage, void, 24, GLuint name, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, int64_t d, int64_t format, int64_t type, int64_t buf, void *data) {
tex_t *t = tex_of(name);
if (!t || !t->target || level < 0 || level >= MAXLV || buf < 0 || x < 0 || y < 0 || z < 0 || w < 0 || h < 0 || d < 0) { gl_error(GL_INVALID_VALUE); return; }
size_t need = pix_need(w, h, (GLenum)format, (GLenum)type);
if (need && d > 0 && !data && !S.pack_buf.obj) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
if (need == SIZE_MAX || (d > 1 && need > SIZE_MAX / (size_t)d) || need * (size_t)(d > 0 ? d : 1) > (size_t)buf) { gl_error(GL_INVALID_OPERATION); return; }
if (!x && !y && !z && w == (GLsizei)umax(1, t->w >> level) && h == (GLsizei)umax(1, t->h >> level) && d <= 1) { h_glGetTextureImage(name, level, (GLenum)format, (GLenum)type, data); return; }
RED1("glGetTextureSubImage partial region not implemented"); gl_error(GL_INVALID_OPERATION);
}
GL_SPLIT_STACK(glGetCompressedTextureSubImage, void, 24, GLuint name, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, int64_t d, int64_t buf, void *data) {
tex_t *t = tex_of(name);
if (!t || !t->target || level < 0 || level >= MAXLV || buf < 0 || x < 0 || y < 0 || z < 0 || w < 0 || h < 0 || d < 0) { gl_error(GL_INVALID_VALUE); return; }
if (!x && !y && !z && w == (GLsizei)umax(1, t->w >> level) && h == (GLsizei)umax(1, t->h >> level) && d <= 1) {
    GLint sz = 0; h_glGetTextureLevelParameteriv(name, level, 0x86a0, &sz);
    if (sz > buf) { gl_error(GL_INVALID_OPERATION); return; }
    h_glGetCompressedTextureImage(name, level, data); return;
}
RED1("glGetCompressedTextureSubImage partial region not implemented"); gl_error(GL_INVALID_OPERATION);
}
GL_SPLIT_STACK(glTextureView, void, 16, GLuint name, GLenum target, GLuint orig, GLenum ifmt, GLuint minlev, GLuint nlev, GLuint minlay, GLuint nlay) {
{ tex_t *o = tex_of(orig); if (!o || !o->target || !name || tex_of(name)) { gl_error(GL_INVALID_OPERATION); return; }   /*r73*/
  if (target != GL_TEXTURE_2D && target != GL_TEXTURE_CUBE_MAP && target != GL_TEXTURE_3D && target != GL_TEXTURE_2D_ARRAY && !tex_tgt_unimpl(target)) { gl_error(GL_INVALID_ENUM); return; }
  if (!nlev || !nlay) { gl_error(GL_INVALID_VALUE); return; } (void)ifmt; (void)minlev; (void)minlay; }
RED1("glTextureView not implemented"); gl_error(GL_INVALID_OPERATION);
}
static void fbind_set(prog_t *p, const GLchar *name, GLint loc, GLint idx) {
int j = 0; while (j < p->nfbind && strcmp(p->fbind[j].name, name)) j++;
if (j == p->nfbind) {
    if (j == p->capfbind) { int cap = j ? 2 * j : 8; abind_t *g = realloc(p->fbind, cap * sizeof *g); if (!g) { gl_error(GL_OUT_OF_MEMORY); return; } p->fbind = g; p->capfbind = cap; }
    p->fbind[j].name = strdup(name); if (!p->fbind[j].name) { gl_error(GL_OUT_OF_MEMORY); return; } p->nfbind++;
}
p->fbind[j].index = loc | idx << 16;
}
GL(glBindFragDataLocation, void, GLuint pr, GLuint loc, const GLchar *name) {
if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return;   /*r73*/
if (loc >= NGL_COLORS) { gl_error(GL_INVALID_VALUE); return; }
fbind_set(prog_of(pr), name, (GLint)loc, 0);
}
GL(glBindFragDataLocationIndexed, void, GLuint pr, GLuint loc, GLuint idx, const GLchar *name) {
if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return;   /*r73*/
if (loc >= NGL_COLORS || idx > 1) { gl_error(GL_INVALID_VALUE); return; }
fbind_set(prog_of(pr), name, (GLint)loc, (GLint)idx);
}
static int fbind_of(prog_t *p, const GLchar *name) {
if (!p || !name) return -1;
for (int j = 0; j < p->nfbind; j++) if (!strcmp(p->fbind[j].name, name)) return p->fbind[j].index;
return -1;
}
GL(glGetFragDataLocation, GLint, GLuint pr, const GLchar *name) {
if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return -1;   /*r73*/
prog_t *p = prog_of(pr); int b = fbind_of(p, name);
if (b >= 0) return b & 0xffff;
return p->linked && p->fs ? 0 : -1;   
}
GL(glGetFragDataIndex, GLint, GLuint pr, const GLchar *name) {
if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return -1;   /*r73*/
int b = fbind_of(prog_of(pr), name);
return b >= 0 ? b >> 16 : 0;
}
GL(glGetProgramResourceLocation, GLint, GLuint pr, GLenum iface, const GLchar *name) {
if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return -1;   /*r73*/
if (iface != RI_UNIFORM && iface != 0x92e4 && iface != RI_PROGRAM_INPUT) { gl_error(GL_INVALID_ENUM); return -1; }   /*r73*/
prog_t *p = prog_of(pr);
if (iface == RI_UNIFORM) return h_glGetUniformLocation(pr, name);
if (iface == 0x92e4) return h_glGetFragDataLocation(pr, name);   
if (iface == RI_PROGRAM_INPUT && p->linked)
    for (int i = 0; i < p->si[0]->na; i++) if (!strcmp(p->si[0]->a[i].name, name)) return p->amap[p->si[0]->a[i].slot];
return -1;
}
GL(glGetProgramResourceLocationIndex, GLint, GLuint pr, GLenum iface, const GLchar *name) {
if (iface == 0x92e4) return h_glGetFragDataIndex(pr, name);
return h_glGetProgramResourceLocation(pr, iface, name) >= 0 ? 0 : -1;
}
GL(glShaderStorageBlockBinding, void, GLuint pr, GLuint index, GLuint binding) {
if (!SP_CHECK(pr, 1)) return;
(void)index; (void)binding; RED1("glShaderStorageBlockBinding: SSBO not served"); gl_error(GL_INVALID_OPERATION);
}
GL(glGetActiveAtomicCounterBufferiv, void, GLuint pr, GLuint index, GLenum p, GLint *v) {
if (!OUT_OK(v) || !SP_CHECK(pr, 1)) return;   /*r72*/
(void)index; (void)p; RED1("glGetActiveAtomicCounterBufferiv: atomics not served"); *v = 0;
}
static int stage_ok(GLenum st) { return st == GL_VERTEX_SHADER || st == GL_FRAGMENT_SHADER || st == 0x8dd9 || st == 0x8e88 || st == 0x8e89 || st == 0x91b9; }   /*r73*/
GL(glGetSubroutineIndex, GLuint, GLuint pr, GLenum stage, const GLchar *name) {
if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return 0xffffffffu; if (!stage_ok(stage)) gl_error(GL_INVALID_ENUM); return 0xffffffffu;   /*r73*/
}
GL(glGetSubroutineUniformLocation, GLint, GLuint pr, GLenum stage, const GLchar *name) {
if (!SP_CHECK(pr, 1) || !OUT_OK(name)) return -1; if (!stage_ok(stage)) gl_error(GL_INVALID_ENUM); return -1;   /*r73*/
}
GL(glGetActiveSubroutineUniformiv, void, GLuint pr, GLenum stage, GLuint index, GLenum p, GLint *v) {
(void)stage; (void)index; (void)p; if (OUT_OK(v) && SP_CHECK(pr, 1)) { gl_error(GL_INVALID_VALUE); *v = 0; }   /*r72*/
}
GL(glGetActiveSubroutineUniformName, void, GLuint pr, GLenum stage, GLuint index, GLsizei size, GLsizei *len, GLchar *name) {
(void)stage; (void)index; if (size < 0) { gl_error(GL_INVALID_VALUE); return; } if (!SP_CHECK(pr, 1)) return;   /*r72*/
gl_error(GL_INVALID_VALUE); if (len) *len = 0; if (name && size > 0) name[0] = 0;
}
GL(glGetActiveSubroutineName, void, GLuint pr, GLenum stage, GLuint index, GLsizei size, GLsizei *len, GLchar *name) {
h_glGetActiveSubroutineUniformName(pr, stage, index, size, len, name);
}
GL(glUniformSubroutinesuiv, void, GLenum stage, GLsizei count, const GLuint *indices) {
if (!stage_ok(stage)) { gl_error(GL_INVALID_ENUM); return; } if (count < 0 || (count && !indices)) { gl_error(GL_INVALID_VALUE); return; } if (count) gl_error(GL_INVALID_VALUE);   /*r73*/
}
GL(glGetUniformSubroutineuiv, void, GLenum stage, GLint loc, GLuint *v) {
(void)stage; (void)loc; gl_error(GL_INVALID_VALUE); if (v) *v = 0;   /*r72*/
}
GL(glGetProgramStageiv, void, GLuint pr, GLenum stage, GLenum p, GLint *v) {
(void)stage; if (!OUT_OK(v)) return; if (!SP_CHECK(pr, 1)) { *v = 0; return; }   /*r72*/
if (p >= 0x8de5 && p <= 0x8de9) { *v = 0; return; }   
gl_error(GL_INVALID_ENUM); *v = 0;
}
GL(glProgramParameteri, void, GLuint pr, GLenum p, GLint v) {
if (!SP_CHECK(pr, 1)) return;
prog_t *x = prog_of(pr);
if (p == 0x8258) x->separable = v != 0;
else if (p == 0x8257) x->bin_retr = v != 0;
else gl_error(GL_INVALID_ENUM);
}
GL(glGetProgramBinary, void, GLuint pr, GLsizei buf, GLsizei *len, GLenum *format, void *binary) {
(void)binary; if (buf < 0) { gl_error(GL_INVALID_VALUE); return; } if (!SP_CHECK(pr, 1)) return;   /*r72*/
if (len) *len = 0; if (format) *format = 0;   
}
GL(glProgramBinary, void, GLuint pr, GLenum format, const void *binary, GLsizei len) {
(void)format; (void)binary; if (SP_CHECK(pr, 1)) gl_error(len < 0 ? GL_INVALID_VALUE : GL_INVALID_ENUM);   /*r72*/
}
GL(glCreateShaderProgramv, GLuint, GLenum type, GLsizei count, const GLchar *const *strings) {
GLuint sh = h_glCreateShader(type);
if (!sh) return 0;
h_glShaderSource(sh, count, strings, NULL);
h_glCompileShader(sh);
GLuint pr = h_glCreateProgram();
if (pr) {
    prog_of(pr)->separable = 1;
    h_glAttachShader(pr, sh);
    h_glLinkProgram(pr);
    h_glDetachShader(pr, sh);
}
h_glDeleteShader(sh);
return pr;
}
GL(glCreateQueries, void, GLenum target, GLsizei n, GLuint *ids) {
if (target != GL_TIMESTAMP && target != GL_SAMPLES_PASSED && target != GL_ANY_SAMPLES_PASSED && target != GL_ANY_SAMPLES_PASSED_CONSERVATIVE &&
    target != 0x88bf && target != 0x8c87 && target != 0x8c88 && (target < 0x82ec || target > 0x82f7)) { gl_error(GL_INVALID_ENUM); return; }   /*r73*/
if (!GEN_OK(n,ids)) return;
for (GLsizei i = 0; i < n; i++) {
    ids[i] = name_new(NAME_TAB(g_queries, g_nqueries, g_capqueries), sizeof(gl_query_t));
    if (ids[i]) g_queries[ids[i]]->target = target;
}
}
GL(glIsQuery, uint32_t, GLuint name) { gl_query_t *q = query_of(name); return q && q->target != 0; }
static void query_buffer_write(GLuint name, GLuint buffer, GLenum p, GLintptr off, int bytes) {
buf_t *b = buf_of(buffer);
if (!b || !b->created || !b->mb || off < 0 || off % bytes || (size_t)off > b->size || (size_t)bytes > b->size - (size_t)off) { gl_error(GL_INVALID_VALUE); return; }
uint64_t r; if (!query_result(name, p, &r)) return;
uint64_t v = bytes == 4 ? (r > UINT32_MAX ? UINT32_MAX : r) : r;
memcpy((uint8_t *)b->mb.contents + off, &v, (size_t)bytes);
}
GLB(glGetQueryBufferObjectiv, void, GLuint name, GLuint buffer, GLenum p, GLintptr off) { query_buffer_write(name, buffer, p, off, 4); }
GLB(glGetQueryBufferObjectuiv, void, GLuint name, GLuint buffer, GLenum p, GLintptr off) { query_buffer_write(name, buffer, p, off, 4); }
GLB(glGetQueryBufferObjecti64v, void, GLuint name, GLuint buffer, GLenum p, GLintptr off) { query_buffer_write(name, buffer, p, off, 8); }
GLB(glGetQueryBufferObjectui64v, void, GLuint name, GLuint buffer, GLenum p, GLintptr off) { query_buffer_write(name, buffer, p, off, 8); }
GL(glGetDoublev, void, GLenum p, GLdouble *v) { if (!OUT_OK(v)) return;   /*r72*/
GLfloat f[16] = {0}; h_glGetFloatv(p, f); int n = get_count(p); for (int k = 0; k < n; k++) v[k] = f[k];
}
GL(glGetInteger64v, void, GLenum p, int64_t *v) { if (!OUT_OK(v)) return;   /*r72*/
if (p == 0x8e28) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); *v = ts.tv_sec * 1000000000ll + ts.tv_nsec; return; }   
if (p == 0x9111) { *v = 10000000000ll; return; }
if (p == 0x8d6b) { *v = 0xffffffffll; return; }   /*r70*/
GLint iv[28] = {0}; h_glGetIntegerv(p, iv); int n = get_count(p); for (int k = 0; k < n; k++) v[k] = iv[k];
}
GL(glGetFloati_v, void, GLenum target, GLuint index, GLfloat *v) { if (!OUT_OK(v)) return;   /*r72*/
if (index) { gl_error(GL_INVALID_VALUE); return; }
if (target == GL_VIEWPORT) { for (int k = 0; k < 4; k++) v[k] = (GLfloat)S.vp[k]; return; }
if (target == 0x0b70) { v[0] = S.dnear; v[1] = S.dfar; return; }
gl_error(GL_INVALID_ENUM);
}
GL(glGetDoublei_v, void, GLenum target, GLuint index, GLdouble *v) { if (!OUT_OK(v)) return;   /*r72*/
GLfloat f[4] = {0}; h_glGetFloati_v(target, index, f); int n = target == GL_VIEWPORT ? 4 : 2; for (int k = 0; k < n; k++) v[k] = f[k];
}
GL(glGetInteger64i_v, void, GLenum target, GLuint index, int64_t *v) { if (!OUT_OK(v)) return;   /*r72*/
if ((target == 0x8a29 || target == 0x8a2a) && index < NUBO) { *v = target == 0x8a29 ? S.ubo[index].off : S.ubo[index].size; return; }
GLint iv[4] = {0}; h_glGetIntegeri_v(target, index, iv); int n = target == GL_SCISSOR_BOX ? 4 : 1; for (int k = 0; k < n; k++) v[k] = iv[k];   /* r70 */
}
GL(glGetPointerv, void, GLenum p, void **v) { if (!OUT_OK(v)) return;   /*r72*/
int i = p == 0x808e ? 0 : p == 0x808f ? 2 : p == 0x8090 ? 3 : p == 0x8092 ? 8 + F.client_unit : -1;
if (i < 0) { *v = (void *)(p == 0x8091 ? F.idx_ptr : p == 0x8093 ? F.edge_ptr : p == 0x8456 ? F.fog_ptr : p == 0x845d ? F.sec_ptr : NULL);
if (!*v && p != 0x8091 && p != 0x8093 && p != 0x8456 && p != 0x845d) gl_error(GL_INVALID_ENUM); return; }   /* r68 */
vao_t *o = cur_vao(); *v = (void *)(uintptr_t)(vb_of(o, i)->off + o->a[i].rel);
}
GL(glPixelStoref, void, GLenum p, GLfloat v) { if (!(v >= -2147483648.0f && v <= 2147483647.0f)) { gl_error(GL_INVALID_VALUE); return; } h_glPixelStorei(p, (GLint)v); }   /*r73*/
GLB(glGetNamedBufferSubData, void, GLuint name, GLintptr off, GLsizeiptr size, void *data) {
buf_t *b = buf_of(name);
if (!b || !b->created || !b->mb) { gl_error(GL_INVALID_OPERATION); return; }
if (off < 0 || size < 0 || (size_t)off > b->size || (size_t)size > b->size - (size_t)off) { gl_error(GL_INVALID_VALUE); return; }
if (size && b->write_use > atomic_load(&g_done) && !buf_wait_gpu(b, __func__, 0, off, size)) return;
if (size && !data) { gl_error(GL_INVALID_VALUE); return; }   /*r72: memcpy a NULL*/
    if (size) memcpy(data, (const uint8_t *)b->mb.contents + off, (size_t)size);
}
GL(glGetNamedBufferPointerv, void, GLuint name, GLenum p, void **v) {
if (!OUT_OK(v)) return;   /*r72*/
buf_t *b = buf_of(name);
if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; }
if (p != 0x88bd) { gl_error(GL_INVALID_ENUM); return; }
*v = b->mapped ? b->map_ptr : NULL;
}
GLB(glFramebufferTexture, void, GLenum target, GLenum att, GLuint t, GLint level) { fb_attach(target, att, 1, t, t ? level : 0, 0); }
GL(glMemoryBarrierByRegion, void, GLbitfield barriers) { if (barriers & ~0x342cu) gl_error(GL_INVALID_VALUE); }   /*r72: subconjunto por region*/   
GL(glClampColor, void, GLenum target, GLenum clamp) {
if (target != 0x891c || (clamp != 0x891a && clamp != 1 && clamp != 0)) { gl_error(GL_INVALID_ENUM); return; }
if (clamp != 0x891a) RED1("glClampColor(%#x): readback is not clamped", clamp);   
}
GL(glPolygonOffsetClamp, void, GLfloat factor, GLfloat units, GLfloat clamp) {   /*r70*/
h_glPolygonOffset(factor, units); S.pclamp = fin_f(clamp);   /*r72*/
}
GL(glSpecializeShader, void, GLuint sh, const GLchar *entry, GLuint n, const GLuint *idx, const GLuint *vals) {
if (!OUT_OK(entry) || (n && (!idx || !vals))) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
if (SP_CHECK(sh, 0)) { RED1("glSpecializeShader not implemented"); gl_error(GL_INVALID_OPERATION); }
}
#define GL_1D(name) RED1(#name ": 1D not implemented"); gl_error(GL_INVALID_OPERATION)
GL(glTexImage1D, void, GLenum t, GLint l, GLint f, GLsizei w, GLint b, GLenum fmt, GLenum ty, const void *p) { (void)t;(void)l;(void)f;(void)w;(void)b;(void)fmt;(void)ty;(void)p; GL_1D(glTexImage1D); }
GL(glTexSubImage1D, void, GLenum t, GLint l, GLint x, GLsizei w, GLenum fmt, GLenum ty, const void *p) { (void)t;(void)l;(void)x;(void)w;(void)fmt;(void)ty;(void)p; GL_1D(glTexSubImage1D); }
GL(glTexStorage1D, void, GLenum t, GLsizei l, GLenum f, GLsizei w) { (void)t;(void)l;(void)f;(void)w; GL_1D(glTexStorage1D); }
GL(glCompressedTexImage1D, void, GLenum t, GLint l, GLenum f, GLsizei w, GLint b, GLsizei s, const void *d) { (void)t;(void)l;(void)f;(void)w;(void)b;(void)s;(void)d; GL_1D(glCompressedTexImage1D); }
GL(glCompressedTexSubImage1D, void, GLenum t, GLint l, GLint x, GLsizei w, GLenum f, GLsizei s, const void *d) { (void)t;(void)l;(void)x;(void)w;(void)f;(void)s;(void)d; GL_1D(glCompressedTexSubImage1D); }
GL(glCopyTexSubImage1D, void, GLenum t, GLint l, GLint xo, GLint x, GLint y, GLsizei w) { (void)t;(void)l;(void)xo;(void)x;(void)y;(void)w; GL_1D(glCopyTexSubImage1D); }
GL(glCopyTexImage1D, void, GLenum t, GLint l, GLenum f, GLint x, GLint y, GLsizei w, GLint b) { (void)t;(void)l;(void)f;(void)x;(void)y;(void)w;(void)b; GL_1D(glCopyTexImage1D); }   /* r68 */
GL(glCompressedTextureImage1D, void, GLuint n, GLint l, GLenum f, GLsizei w, GLsizei s, const void *d) { (void)n;(void)l;(void)f;(void)w;(void)s;(void)d; GL_1D(glCompressedTextureImage1D); }
GL(glCompressedTextureSubImage1D, void, GLuint n, GLint l, GLint x, GLsizei w, GLenum f, GLsizei s, const void *d) { (void)n;(void)l;(void)x;(void)w;(void)f;(void)s;(void)d; GL_1D(glCompressedTextureSubImage1D); }
GL(glCopyTextureSubImage1D, void, GLuint n, GLint l, GLint xo, GLint x, GLint y, GLsizei w) { (void)n;(void)l;(void)xo;(void)x;(void)y;(void)w; GL_1D(glCopyTextureSubImage1D); }
GL(glTextureSubImage1D, void, GLuint n, GLint l, GLint x, GLsizei w, GLenum fmt, GLenum ty, const void *p) { (void)n;(void)l;(void)x;(void)w;(void)fmt;(void)ty;(void)p; GL_1D(glTextureSubImage1D); }
/* r67: core/anunciado a nulo (clases nuevas); delega o sirve exacto. */
static void buf_clear(buf_t *b, GLintptr off, GLsizeiptr size, GLenum ifmt, GLenum format, GLenum type, const void *data, const char *fn) {
if (!b || !b->mb) { gl_error_at(GL_INVALID_OPERATION, fn); return; }
if (off < 0 || size < 0 || (size_t)off > b->size || (size_t)size > b->size - (size_t)off) { gl_error_at(GL_INVALID_VALUE, fn); return; }
if (b->immutable && !b->dynamic_storage) { gl_error_at(GL_INVALID_OPERATION, fn); return; }
uint8_t one[16] = {0}; int tb;
if (format == GL_RED_INTEGER || format == GL_RG_INTEGER || format == GL_RGBA_INTEGER) {
tb = ifmt == 0x8231 || ifmt == 0x8232 ? 1 : ifmt == 0x8233 || ifmt == GL_R16UI || ifmt == 0x8237 || ifmt == 0x8238 ? 2
: ifmt == 0x8235 || ifmt == 0x8236 || ifmt == 0x8239 || ifmt == 0x823a || ifmt == 0x8d8e || ifmt == 0x8d7c ? 4
: ifmt == 0x823b || ifmt == GL_RG32UI || ifmt == 0x8d88 || ifmt == 0x8d76 ? 8 : ifmt == 0x8d82 || ifmt == GL_RGBA32UI ? 16 : 0;
int comps = format == GL_RED_INTEGER ? 1 : format == GL_RG_INTEGER ? 2 : 4;
int sb = type == GL_BYTE || type == GL_UNSIGNED_BYTE ? 1 : type == GL_SHORT || type == GL_UNSIGNED_SHORT ? 2 : type == GL_INT || type == GL_UNSIGNED_INT ? 4 : 0;
if (!tb || !sb || comps * sb != tb) { RED1("%s ifmt %#x format %#x type %#x not implemented", fn, ifmt, format, type); gl_error_at(GL_INVALID_OPERATION, fn); return; }
if (data) memcpy(one, data, (size_t)tb);
} else {
int cv, f = fmt_pick((GLint)ifmt, 0, 0, &cv);
if (f < 0 || g_fmt[f].kind == K_BLOCK) { RED1("%s ifmt %#x not implemented", fn, ifmt); gl_error_at(GL_INVALID_ENUM, fn); return; }
tb = g_fmt[f].bytes; GLenum e = convert_pixel(f, format, type, data, one);
if (e) { gl_error_at(e, fn); return; }
}
if (off % tb || size % tb) { gl_error_at(GL_INVALID_VALUE, fn); return; }
if (!size) return;
if ((b->use > atomic_load(&g_done) || b->write_use > atomic_load(&g_done)) && !buf_wait_gpu(b, fn, 0, off, size)) return;
uint8_t *dst = (uint8_t *)b->mb.contents + off; memcpy(dst, one, (size_t)tb);
for (GLsizeiptr done = tb; done < size; done *= 2) memcpy(dst + done, dst, (size_t)(size - done < done ? size - done : done));
}
GLB(glClearBufferData, void, GLenum t, GLenum ifmt, GLenum fmt, GLenum ty, const void *d) { buf_t *b = bound_buf(t); buf_clear(b, 0, b ? (GLsizeiptr)b->size : 0, ifmt, fmt, ty, d, __func__); }
GLB(glClearBufferSubData, void, GLenum t, GLenum ifmt, GLintptr off, GLsizeiptr size, GLenum fmt, GLenum ty, const void *d) { buf_clear(bound_buf(t), off, size, ifmt, fmt, ty, d, __func__); }
GLB(glClearNamedBufferData, void, GLuint n, GLenum ifmt, GLenum fmt, GLenum ty, const void *d) { buf_t *b = buf_of(n); if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; } buf_clear(b, 0, (GLsizeiptr)b->size, ifmt, fmt, ty, d, __func__); }
GLB(glClearNamedBufferSubData, void, GLuint n, GLenum ifmt, GLintptr off, GLsizeiptr size, GLenum fmt, GLenum ty, const void *d) { buf_t *b = buf_of(n); if (!b || !b->created) { gl_error(GL_INVALID_OPERATION); return; } buf_clear(b, off, size, ifmt, fmt, ty, d, __func__); }
GL(glIsShader, uint32_t, GLuint sh) { return shader_of(sh) != NULL; }
GL(glGetAttachedShaders, void, GLuint pr, GLsizei max, GLsizei *count, GLuint *out) {
if (!SP_CHECK(pr, 1)) return;
if (max < 0 || (max && !out)) { gl_error(GL_INVALID_VALUE); return; }   /*r73*/
prog_t *p = prog_of(pr); GLuint all[3] = {p->vs, p->fs, p->other}; GLsizei n = 0;
for (int i = 0; i < 3; i++) if (all[i]) { if (out && n < max) out[n] = all[i]; n++; }
if (count) *count = out && n > max ? max : n;
}
GL(glGetGraphicsResetStatus, GLenum, void) { return GL_NO_ERROR; }   /* ES3.2-compat anunciado: sin reset */
static int palette_ok(GLenum t, GLenum fmt, GLenum ty) {
if (t != GL_COLOR_TABLE || ty != GL_UNSIGNED_BYTE || (fmt != GL_RGBA && fmt != GL_RGB)) { RED1("color table %#x/%#x/%#x not implemented", t, fmt, ty); gl_error(GL_INVALID_ENUM); return 0; }
return 1;
}
GL(glColorSubTable, void, GLenum t, GLsizei start, GLsizei count, GLenum fmt, GLenum ty, const void *data) {
if (!palette_ok(t, fmt, ty)) return; if (!OUT_OK(data)) return;   /*r73*/
if (start < 0 || count < 0 || start > 256 || count > 256 - start) { gl_error(GL_INVALID_VALUE); return; }
const uint8_t *s = data; int comps = fmt == GL_RGBA ? 4 : 3;
for (GLsizei i = 0; i < count; i++) { const uint8_t *e = s + comps * i; S.palette[start + i] = e[0] | e[1] << 8 | e[2] << 16 | (uint32_t)(comps == 4 ? e[3] : 255) << 24; }
if (start + count > S.npalette) S.npalette = start + count;
}
GL(glGetColorTable, void, GLenum t, GLenum fmt, GLenum ty, void *data) {
if (!palette_ok(t, fmt, ty)) return; if (!OUT_OK(data)) return;   /*r73*/
uint8_t *s = data; int comps = fmt == GL_RGBA ? 4 : 3;
for (int i = 0; i < S.npalette; i++) for (int k = 0; k < comps; k++) s[comps * i + k] = (uint8_t)(S.palette[i] >> (8 * k));
}
#define CT_PARAM(name, T, one) GL(name, void, GLenum t, GLenum p, const T *v) { \
if (t != GL_COLOR_TABLE) { gl_error(GL_INVALID_ENUM); return; } if (!OUT_OK(v)) return; \
if (p == 0x80d6 || p == 0x80d7) { if (*v != (p == 0x80d6 ? one : 0)) RED1("color table scale/bias not implemented"); } \
else gl_error(GL_INVALID_ENUM); }
CT_PARAM(glColorTableParameteriv, GLint, 1) CT_PARAM(glColorTableParameterfv, GLfloat, 1)
#define CT_GET(name, T) GL(name, void, GLenum t, GLenum p, T *v) { \
if (t != GL_COLOR_TABLE) { gl_error(GL_INVALID_ENUM); return; } if (!OUT_OK(v)) return; \
switch (p) { case 0x80d6: *v = 1; return; case 0x80d7: *v = 0; return; case 0x80d8: *v = GL_RGBA; return; \
case 0x80d9: *v = S.npalette; return; case 0x80da: case 0x80db: case 0x80dc: case 0x80dd: *v = 8; return; \
case 0x80df: *v = 0; return; default: gl_error(GL_INVALID_ENUM); } }
CT_GET(glGetColorTableParameteriv, GLint) CT_GET(glGetColorTableParameterfv, GLfloat)
GL(glCopyColorTable, void, GLenum t, GLenum ifmt, GLint x, GLint y, GLsizei w) { (void)t; (void)ifmt; (void)x; (void)y; (void)w; RED1("glCopyColorTable not implemented"); gl_error(GL_INVALID_OPERATION); }
GL(glCopyColorSubTable, void, GLenum t, GLsizei start, GLint x, GLint y, GLsizei w) { (void)t; (void)start; (void)x; (void)y; (void)w; RED1("glCopyColorSubTable not implemented"); gl_error(GL_INVALID_OPERATION); }
static void mt_set(GLenum u, int n, const double *v) {
if (u < GL_TEXTURE0 || u >= GL_TEXTURE0 + FF_UNITS) { gl_error(GL_INVALID_ENUM); return; }
va_set(8 + (u - GL_TEXTURE0), n, v, 0);
}
#define MT1(name, T) GL(name, void, GLenum u, T s) { double v[1] = {s}; mt_set(u, 1, v); }
#define MT2(name, T) GL(name, void, GLenum u, T s, T t) { double v[2] = {s, t}; mt_set(u, 2, v); }
#define MT3(name, T) GL(name, void, GLenum u, T s, T t, T r) { double v[3] = {s, t, r}; mt_set(u, 3, v); }
#define MT4(name, T) GL(name, void, GLenum u, T s, T t, T r, T q) { double v[4] = {s, t, r, q}; mt_set(u, 4, v); }
#define MTV(name, T, n) GL(name, void, GLenum u, const T *p) { if (!p) { gl_error(GL_INVALID_VALUE); return; } double v[4]; for (int i = 0; i < n; i++) v[i] = p[i]; mt_set(u, n, v); }
MT1(glMultiTexCoord1s, int16_t) MT2(glMultiTexCoord2s, int16_t) MT3(glMultiTexCoord3s, int16_t) MT4(glMultiTexCoord4s, int16_t)
MT1(glMultiTexCoord1i, GLint) MT2(glMultiTexCoord2i, GLint) MT3(glMultiTexCoord3i, GLint) MT4(glMultiTexCoord4i, GLint)
MT1(glMultiTexCoord1f, GLfloat) MT2(glMultiTexCoord2f, GLfloat) MT3(glMultiTexCoord3f, GLfloat) MT4(glMultiTexCoord4f, GLfloat)
MT1(glMultiTexCoord1d, GLdouble) MT2(glMultiTexCoord2d, GLdouble) MT3(glMultiTexCoord3d, GLdouble) MT4(glMultiTexCoord4d, GLdouble)
MTV(glMultiTexCoord1sv, int16_t, 1) MTV(glMultiTexCoord2sv, int16_t, 2) MTV(glMultiTexCoord3sv, int16_t, 3) MTV(glMultiTexCoord4sv, int16_t, 4)
MTV(glMultiTexCoord1iv, GLint, 1) MTV(glMultiTexCoord2iv, GLint, 2) MTV(glMultiTexCoord3iv, GLint, 3) MTV(glMultiTexCoord4iv, GLint, 4)
MTV(glMultiTexCoord1fv, GLfloat, 1) MTV(glMultiTexCoord2fv, GLfloat, 2) MTV(glMultiTexCoord3fv, GLfloat, 3) MTV(glMultiTexCoord4fv, GLfloat, 4)
MTV(glMultiTexCoord1dv, GLdouble, 1) MTV(glMultiTexCoord2dv, GLdouble, 2) MTV(glMultiTexCoord3dv, GLdouble, 3) MTV(glMultiTexCoord4dv, GLdouble, 4)
static void m_transpose(float *o, const float *m) { for (int c = 0; c < 4; c++) for (int k = 0; k < 4; k++) o[c * 4 + k] = m[k * 4 + c]; }
GL(glLoadTransposeMatrixf, void, const GLfloat *m) { float t[16]; m_transpose(t, m); h_glLoadMatrixf(t); }
GL(glMultTransposeMatrixf, void, const GLfloat *m) { float t[16]; m_transpose(t, m); h_glMultMatrixf(t); }
GL(glLoadMatrixd, void, const GLdouble *m) { float t[16]; for (int i = 0; i < 16; i++) t[i] = (float)m[i]; h_glLoadMatrixf(t); }
GL(glMultMatrixd, void, const GLdouble *m) { float t[16]; for (int i = 0; i < 16; i++) t[i] = (float)m[i]; h_glMultMatrixf(t); }
GL(glLoadTransposeMatrixd, void, const GLdouble *m) { float t[16], u[16]; for (int i = 0; i < 16; i++) t[i] = (float)m[i]; m_transpose(u, t); h_glLoadMatrixf(u); }
GL(glMultTransposeMatrixd, void, const GLdouble *m) { float t[16], u[16]; for (int i = 0; i < 16; i++) t[i] = (float)m[i]; m_transpose(u, t); h_glMultMatrixf(u); }
GL(glRotated, void, GLdouble a, GLdouble x, GLdouble y, GLdouble z) { h_glRotatef((GLfloat)a, (GLfloat)x, (GLfloat)y, (GLfloat)z); }
GL(glTranslated, void, GLdouble x, GLdouble y, GLdouble z) { h_glTranslatef((GLfloat)x, (GLfloat)y, (GLfloat)z); }
GL(glScaled, void, GLdouble x, GLdouble y, GLdouble z) { h_glScalef((GLfloat)x, (GLfloat)y, (GLfloat)z); }
GL(glVertexAttribLPointer, void, GLuint i, GLint size, GLenum type, GLsizei stride, const void *ptr) {
if (type != GL_DOUBLE) { gl_error(GL_INVALID_ENUM); return; }
if (size < 1 || size > 4) { gl_error(GL_INVALID_VALUE); return; }
RED1("glVertexAttribLPointer: Metal reads no double vertex attribute");
va_pointer(i, size, type, 0, stride, ptr);
}
GL(glGetVertexAttribdv, void, GLuint i, GLenum p, GLdouble *v) { h_glGetVertexAttribLdv(i, p, v); }
// ---------- EGL ----------
#define EGL_TRUE 1
#define EGL_FALSE 0
static struct { int init; int surface; uint32_t w, h; } g_egl;
static uint64_t g_frames;
// Every 300 frames: draws, passes, uploads; every 1800: memory (the process footprint, Metal's allocations, the GL objects alive), as the NVN layer's memory report
static void frame_end(void) {
    static uint64_t pd, pp, pu, pb, pc;
    uint64_t f = ++g_frames, dr = g_n_draw, pa = g_n_pass, up = g_n_up, bl = g_n_blit, cb = g_n_cb;
    uint64_t sp = g_sk_prog, sq = g_sk_pass, sa = g_sk_attr, so = g_sk_pso;
    static uint64_t pd2, pq, pa2, po;
    if (f <= 3 || f % 300 == 0) {
        GLOG("frame %llu: draws %llu, passes %llu, uploads %llu (%llu by blit), command buffers %llu (since the last record, %llu frames); pipelines so far %llu",
             (unsigned long long)f, (unsigned long long)(dr - pd), (unsigned long long)(pa - pp), (unsigned long long)(up - pu), (unsigned long long)(bl - pb),
             (unsigned long long)(cb - pc), (unsigned long long)(f <= 3 ? 1 : 300), (unsigned long long)g_n_pso);
        pd = dr; pp = pa; pu = up; pb = bl; pc = cb;
        if (sp || sq || sa || so) { GLOG("frame %llu: dropped draws since the last record: %llu no program, %llu no pass, %llu no attribute buffer, %llu no pipeline",
             (unsigned long long)f, (unsigned long long)(sp - pd2), (unsigned long long)(sq - pq), (unsigned long long)(sa - pa2), (unsigned long long)(so - po));
            pd2 = sp; pq = sq; pa2 = sa; po = so; }
    }
    if (f % 1800 == 0) {
        task_vm_info_data_t vi; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
        uint64_t foot = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vi, &n) == KERN_SUCCESS ? vi.phys_footprint : 0;
        uint32_t nt = 0, nb = 0; uint64_t bb = 0;
        for (uint32_t i = 1; i < g_ntexs; i++) nt += g_texs[i] && g_texs[i]->tex != nil;
        for (uint32_t i = 1; i < g_nbufs; i++) if (g_bufs[i] && g_bufs[i]->mb) { nb++; bb += g_bufs[i]->mb.length; }
        GLOG("memory at frame %llu: footprint %.0f MB, Metal allocated %.0f MB; %u textures, %u buffers (%.0f MB), %d transient blocks",
             (unsigned long long)f, foot / 1048576.0, g_dev.currentAllocatedSize / 1048576.0, nt, nb, bb / 1048576.0, g_narena);
    }
    dm_guest_frame_tick();
}
EGL(eglGetDisplay, EGLDisplay, void *native) { (void)native; dev_init(); return (EGLDisplay)&g_egl; }
EGL(eglInitialize, EGLBoolean, EGLDisplay d, EGLint *major, EGLint *minor) { (void)d; dev_init(); g_egl.init = 1; if (major) *major = 1; if (minor) *minor = 5; return EGL_TRUE; }
EGL(eglTerminate, EGLBoolean, EGLDisplay d) { (void)d; return EGL_TRUE; }
enum { EGL_OPENGL_ES_API = 0x30a0, EGL_OPENGL_API = 0x30a2, EGL_RENDERABLE_TYPE = 0x3040,
       EGL_GL_BIT = 0x8, EGL_ES_BITS = 0x45 };
static __thread EGLint t_egl_error = 0x3000;
static __thread EGLenum t_egl_api;
static void *const gl_config = (EGLConfig)(uintptr_t)1, *const es_config = (EGLConfig)(uintptr_t)2;
static int egl_cfg_ok(EGLConfig c) { return !c || c == gl_config || c == es_config; }   /*r73*/
EGL(eglBindAPI, EGLBoolean, EGLenum api) {
    if (api == 0) return EGL_TRUE;   // SDL can rebind before choosing its API
    if (api != EGL_OPENGL_API && api != EGL_OPENGL_ES_API) { t_egl_error = 0x300c; return EGL_FALSE; }
    t_egl_api = api;
    return EGL_TRUE;
}
// Both client APIs use the same colour and depth/stencil formats. Keep the
// requested API with the config for loaders that do not call eglBindAPI.
EGL(eglChooseConfig, EGLBoolean, EGLDisplay d, const EGLint *attr, EGLConfig *cfg, EGLint n, EGLint *num) {
    (void)d;
    if (!num || n < 0) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r72: num NULL/n<0*/
    EGLint renderable = 0;
    for (int i = 0; attr && i < 128 && attr[i] != 0x3038; i += 2)   /*r72: sin cota leia fuera del array guest*/
        if (attr[i] == EGL_RENDERABLE_TYPE && attr[i + 1] != -1) renderable = attr[i + 1];
    EGLConfig chosen = es_config;
    if ((renderable & EGL_GL_BIT) || (!(renderable & EGL_ES_BITS) && t_egl_api != EGL_OPENGL_ES_API)) chosen = gl_config;
    if (cfg && n > 0) cfg[0] = chosen;
    if (num) *num = 1;
    return EGL_TRUE;
}
// Both configurations (desktop GL and OpenGL ES) per EGL 1.5 §3.4.1.
EGL(eglGetConfigs, EGLBoolean, EGLDisplay d, EGLConfig *cfg, EGLint n, EGLint *num) {
    (void)d;
    if (!num || n < 0) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r72: n<0 devolvia TRUE/0*/
    const EGLConfig all[] = {gl_config, es_config};
    if (!cfg) { *num = 2; return EGL_TRUE; }
    EGLint count = n > 2 ? 2 : n;
    for (EGLint i = 0; i < count; i++) cfg[i] = all[i];
    *num = count;
    return EGL_TRUE;
}
// The one configuration's attributes (SDL reads them back after eglChooseConfig): what eglChooseConfig says it is
EGL(eglGetConfigAttrib, EGLBoolean, EGLDisplay d, EGLConfig cfg, EGLint attr, EGLint *v) {
    (void)d;
    if (!v || (cfg != gl_config && cfg != es_config)) { t_egl_error = !v ? 0x300c : 0x3005; return EGL_FALSE; }   /*r72: v NULL/config inventada*/
    switch (attr) {
        case 0x3020: *v = 4 * WIN_COLOR_BITS; break;   // BUFFER_SIZE
        case 0x3021: case 0x3022: case 0x3023: case 0x3024: *v = WIN_COLOR_BITS; break;   // ALPHA / BLUE / GREEN / RED_SIZE
        case 0x3025: *v = WIN_DEPTH_BITS; break;   // DEPTH_SIZE
        case 0x3026: *v = WIN_STENCIL_BITS; break;   // STENCIL_SIZE
        case 0x3028: *v = cfg == es_config ? 2 : 1; break;   // CONFIG_ID
        case 0x3031: case 0x3032: *v = 0; break;   // SAMPLES, SAMPLE_BUFFERS
        case 0x302e: *v = 0; break;   // NATIVE_VISUAL_ID
        case 0x3033: *v = 0x5; break;   // SURFACE_TYPE: PBUFFER | WINDOW
        case EGL_RENDERABLE_TYPE: case 0x3042: *v = cfg == es_config ? EGL_ES_BITS : EGL_GL_BIT; break;
        case 0x3027: *v = 0x3038; break;   // CONFIG_CAVEAT: NONE
        default: RED1("eglGetConfigAttrib(%#x) not implemented", attr); t_egl_error = 0x3004; return EGL_FALSE;   /*r72: TRUE/0 en vez de BAD_ATTRIBUTE*/
    }
    return EGL_TRUE;
}
EGL(eglQueryString, const char *, EGLDisplay d, EGLint name) {
    (void)d;
    switch (name) { case 0x3053: return "NVIDIA"; case 0x3054: return "1.5"; case 0x3055: return "EGL_KHR_create_context"; case 0x308d: return "OpenGL OpenGL_ES"; }   // VENDOR, VERSION, EXTENSIONS, CLIENT_APIS
    t_egl_error = 0x300c; return NULL;   /*r72: nombre invalido sin error*/
}
EGL(eglGetError, EGLint, void) { EGLint e = t_egl_error; t_egl_error = 0x3000; return e; }
EGL(eglQueryAPI, EGLenum, void) { return t_egl_api ? t_egl_api : EGL_OPENGL_ES_API; }
EGL(eglWaitNative, EGLBoolean, EGLint engine) { if (engine != 0x305b) { t_egl_error = 0x300c; return EGL_FALSE; } return EGL_TRUE; }   /*r72: solo CORE_NATIVE_ENGINE*/
EGL(eglWaitGL, EGLBoolean, void) { h_glFinish(); return EGL_TRUE; }   /* r68: antes no esperaba */
// Context-local container names and bindings. Textures, renderbuffers,
// buffers, programs, samplers and syncs live in the share group.
#define GL_LOCAL_TABLES(X) \
    X(g_fbs) X(g_nfbs) X(g_capfbs) X(g_fbs_live) X(g_fbs_nfree) X(g_fbs_capfree) X(g_fbs_free) \
    X(g_vaos) X(g_nvaos) X(g_capvaos) X(g_vaos_live) X(g_vaos_nfree) X(g_vaos_capfree) X(g_vaos_free) \
    X(g_queries) X(g_nqueries) X(g_capqueries) X(g_queries_live) X(g_queries_nfree) X(g_queries_capfree) X(g_queries_free)
#define GL_SHARED_TABLES(X) \
    X(g_texs) X(g_ntexs) X(g_captexs) X(g_texs_live) X(g_texs_nfree) X(g_texs_capfree) X(g_texs_free) \
    X(g_bufs) X(g_nbufs) X(g_capbufs) X(g_bufs_live) X(g_bufs_nfree) X(g_bufs_capfree) X(g_bufs_free) \
    X(g_sos) X(g_nsos) X(g_capsos) X(g_sos_live) X(g_sos_nfree) X(g_sos_capfree) X(g_sos_free) \
    X(g_rbs) X(g_nrbs) X(g_caprbs) X(g_rbs_live) X(g_rbs_nfree) X(g_rbs_capfree) X(g_rbs_free) \
    X(g_sps) X(g_nsps) X(g_capsps) X(g_sps_live) X(g_sps_nfree) X(g_sps_capfree) X(g_sps_free) X(g_syncs)
#define GL_FIELD(name) __typeof__(name) name;
enum { EGL_SURF_WINDOW = 1, EGL_SURF_PBUFFER = 2 };
typedef struct egl_surface {
    EGLSurface handle;
    int kind, destroyed;
    EGLint config_id;
    uint32_t w, h;
    struct egl_surface *next;
} egl_surface;
typedef struct {
    GL_SHARED_TABLES(GL_FIELD)
    unsigned users;
} gl_share;
typedef struct gl_context {
    GL_LOCAL_TABLES(GL_FIELD)
    gl_state state;
    __typeof__(F) fixed;
    vao_t vao0;
    gl_query_t *active_query[3];
    GLenum error;
    int use_fixed, profile, sized, destroyed;
    const gl_es_version *es;
    EGLContext handle;
    egl_surface *draw, *read;
    pthread_t owner;
    gl_share *share;
    struct gl_context *next;
} gl_context;
#undef GL_FIELD

static gl_share g_default_share;
static gl_context g_default_context = {
    .state = GL_STATE_DEFAULT, .profile = 1, .share = &g_default_share,
};
static gl_context *g_contexts, *g_loaded_context = &g_default_context;
static egl_surface *g_surfaces;
static __thread struct { EGLDisplay dpy; gl_context *ctx; EGLSurface draw, read; } t_cur;
static pthread_mutex_t g_gl_mu = PTHREAD_MUTEX_INITIALIZER;
static __thread unsigned t_gl_depth;
static __thread void *t_gl_pool;   /* r81: pool por llamada GL exterior (ver gl_enter) */
void *objc_autoreleasePoolPush(void); void objc_autoreleasePoolPop(void *);
static pthread_key_t g_cur_key;
static pthread_once_t g_cur_once = PTHREAD_ONCE_INIT;
static int g_cur_key_ok;
static int program_current(GLuint name) {
    if (S.prog == name) return 1;
    for (gl_context *c = g_contexts; c; c = c->next)
        if (c != g_loaded_context && c->share == g_loaded_context->share && c->state.prog == name) return 1;
    return 0;
}

static void context_flush_impl(void) __attribute__((used));
BIGSTUB(context_flush_impl);
static void context_flush_impl(void) {
    if (g_pend_clear.bits) clears_flush();
    dm_gfx_enter(); cb_commit(); dm_gfx_leave();
}
static void context_flush(void) {
    // Even a state-only GL call can switch contexts with work still pending.
    if (g_pend_clear.bits || g_cb) ((void (*)(void))(const void *)context_flush_impl_bs)();
}
static void context_activate(gl_context *next) {
    gl_context *old = g_loaded_context;
    if (old == next) return;
    context_flush();
    old->state = S; S = next->state;
    old->fixed = F; F = next->fixed;
    old->vao0 = g_vao0; g_vao0 = next->vao0;
    old->error = g_gl_error; g_gl_error = next->error;
    memcpy(old->active_query, g_active_query, sizeof g_active_query);
    memcpy(g_active_query, next->active_query, sizeof g_active_query);
#define GL_SWAP_LOCAL(name) old->name = name; name = next->name;
    GL_LOCAL_TABLES(GL_SWAP_LOCAL)
#undef GL_SWAP_LOCAL
    if (old->share != next->share) {
#define GL_SWAP_SHARED(name) old->share->name = name; name = next->share->name;
        GL_SHARED_TABLES(GL_SWAP_SHARED)
#undef GL_SWAP_SHARED
    }
    g_ctx_fixed = next->use_fixed;
    g_ctx_profile = next->profile;
    g_ctx_es = next->es;
    g_loaded_context = next;
}
static void gl_enter(void) {
    if (t_gl_depth++ != 0) return;
    /* r81: el hilo guest no tiene runloop que drene pools; sin pool por llamada los
       temporales autoreleased de Metal/ObjC se acumulaban toda la sesión */
    t_gl_pool = objc_autoreleasePoolPush();
    pthread_mutex_lock(&g_gl_mu);
    context_activate(t_cur.ctx ? t_cur.ctx : &g_default_context);
}
static void gl_leave(void) {
    if (--t_gl_depth == 0) { pthread_mutex_unlock(&g_gl_mu); objc_autoreleasePoolPop(t_gl_pool); t_gl_pool = NULL; }
}
// A client wait may depend on another context submitting work. It has
// already taken a snapshot of the event and value it needs.
static void gl_wait_begin(void) {
    if (t_gl_depth == 1) pthread_mutex_unlock(&g_gl_mu);
}
static void gl_wait_end(void) {
    if (t_gl_depth != 1) return;
    pthread_mutex_lock(&g_gl_mu);
    context_activate(t_cur.ctx ? t_cur.ctx : &g_default_context);
}
static gl_context *context_find(EGLContext handle) {
    for (gl_context *c = g_contexts; c; c = c->next)
        if (c->handle == handle && !c->destroyed) return c;
    return NULL;
}
static egl_surface *surface_find(EGLSurface handle) {
    for (egl_surface *s = g_surfaces; s; s = s->next)
        if (s->handle == handle && !s->destroyed) return s;
    return NULL;
}
static egl_surface *surface_new(int kind, EGLConfig cfg, uint32_t w, uint32_t h) {
    /* r43: crear superficies/contextos en bucle acumulaba la lista sin tope (y context_find/surface_find la barren) */
    int live = 0; for (egl_surface *p = g_surfaces; p && live < 1024; p = p->next) live++;
    if (live >= 1024) { RED1("1024 live EGL surfaces: no more"); return NULL; }
    static uintptr_t next_surface = 3;
    egl_surface *s = zalloc(sizeof *s);
    s->handle = (EGLSurface)next_surface++;
    s->kind = kind;
    s->config_id = cfg == es_config ? 2 : 1;
    s->w = w; s->h = h;
    s->next = g_surfaces; g_surfaces = s;
    return s;
}
static int surface_in_use(const egl_surface *s) {
    for (gl_context *c = g_contexts; c; c = c->next)
        if (c->owner && (c->draw == s || c->read == s)) return 1;
    return 0;
}
static void surface_free_if_unused(egl_surface *s) {
    if (!s || !s->destroyed || surface_in_use(s)) return;
    egl_surface **link = &g_surfaces;
    while (*link && *link != s) link = &(*link)->next;
    if (*link == s) *link = s->next;
    free(s);
}
static void context_free(gl_context *c) {
    gl_context *keep = g_loaded_context == c ? &g_default_context : g_loaded_context;
    context_activate(c);
    h_glUseProgram(0);
    state_release_objects(&S);
    vao_release_buffers(&g_vao0);
    for (uint32_t i = 1; i < g_nfbs; i++) if (g_fbs[i]) { fb_release_attachments(g_fbs[i]); free(g_fbs[i]); }
    for (uint32_t i = 1; i < g_nvaos; i++) if (g_vaos[i]) { vao_release_buffers(g_vaos[i]); free(g_vaos[i]); }
    for (uint32_t i = 1; i < g_nqueries; i++) if (g_queries[i]) query_free(g_queries[i]);
    free(g_fbs); free(g_vaos); free(g_queries);
    free(g_fbs_free); free(g_vaos_free); free(g_queries_free);   /* r43: free-lists y contadores viajan con la tabla */
    g_fbs = NULL; g_vaos = NULL; g_queries = NULL;
    g_fbs_free = NULL; g_vaos_free = NULL; g_queries_free = NULL;
    g_nfbs = g_capfbs = g_fbs_live = g_fbs_nfree = g_fbs_capfree = 0;
    g_nvaos = g_capvaos = g_vaos_live = g_vaos_nfree = g_vaos_capfree = 0;
    g_nqueries = g_capqueries = g_queries_live = g_queries_nfree = g_queries_capfree = 0;
    gl_share *share = c->share;
    int last = --share->users == 0;
    if (last) {
        for (GLuint i = 1; i < g_nsps; i++) if (prog_of(i)) prog_free(i);
        for (GLuint i = 1; i < g_nsps; i++) if (shader_of(i)) shader_free(i);
        for (GLuint i = 1; i < g_ntexs; i++) h_glDeleteTextures(1, &i);
        for (GLuint i = 1; i < g_nrbs; i++) h_glDeleteRenderbuffers(1, &i);
        for (GLuint i = 1; i < g_nbufs; i++) h_glDeleteBuffers(1, &i);
        for (GLuint i = 1; i < g_nsos; i++) h_glDeleteSamplers(1, &i);
        free(g_sps); free(g_texs); free(g_rbs); free(g_bufs); free(g_sos);
        free(g_sps_free); free(g_texs_free); free(g_rbs_free); free(g_bufs_free); free(g_sos_free);
        g_sps = NULL; g_texs = NULL; g_rbs = NULL; g_bufs = NULL; g_sos = NULL;
        g_sps_free = NULL; g_texs_free = NULL; g_rbs_free = NULL; g_bufs_free = NULL; g_sos_free = NULL;
        g_nsps = g_capsps = g_sps_live = g_sps_nfree = g_sps_capfree = 0;
        g_ntexs = g_captexs = g_texs_live = g_texs_nfree = g_texs_capfree = 0;
        g_nrbs = g_caprbs = g_rbs_live = g_rbs_nfree = g_rbs_capfree = 0;
        g_nbufs = g_capbufs = g_bufs_live = g_bufs_nfree = g_bufs_capfree = 0;
        g_nsos = g_capsos = g_sos_live = g_sos_nfree = g_sos_capfree = 0;
        if (g_syncs) {
            CFSetApplyFunction(g_syncs, sync_free, NULL);
            CFRelease(g_syncs);
            g_syncs = NULL;
        }
    }
    context_activate(keep);
    gl_context **link = &g_contexts;
    while (*link != c) link = &(*link)->next;
    *link = c->next;
    if (last) free(share);
    free(c);
}
static void context_release(gl_context *c) {
    if (!c) return;
    egl_surface *old_draw = c->draw, *old_read = c->read;
    c->owner = NULL;
    c->draw = c->read = NULL;
    if (g_loaded_context == c) context_flush();
    surface_free_if_unused(old_draw);
    if (old_read != old_draw) surface_free_if_unused(old_read);
    if (c->destroyed) context_free(c);
}
static void cur_release(void *binding) {
    pthread_mutex_lock(&g_gl_mu);
    context_release(binding);
    pthread_mutex_unlock(&g_gl_mu);
}
static void cur_key_init(void) { g_cur_key_ok = pthread_key_create(&g_cur_key, cur_release) == 0; }
EGL(eglDestroyContext, EGLBoolean, EGLDisplay d, EGLContext handle) {
    (void)d;
    gl_context *c = context_find(handle);
    if (!c) { t_egl_error = 0x3006; return EGL_FALSE; }
    c->destroyed = 1;
    if (!c->owner) context_free(c);
    return EGL_TRUE;
}
EGL(eglCreatePbufferSurface, EGLSurface, EGLDisplay d, EGLConfig cfg, const EGLint *attr) {
    (void)d;
    if (!egl_cfg_ok(cfg)) { t_egl_error = 0x3005; return NULL; }   /*r73*/
    EGLint w = 0, h = 0;
    for (int i = 0; attr && i < 64 && attr[i] != 0x3038; i += 2) {
        if (attr[i] == 0x3057) w = attr[i + 1];        // EGL_WIDTH
        else if (attr[i] == 0x3056) h = attr[i + 1];   // EGL_HEIGHT
        else if (attr[i] != 0x3058 && attr[i] != 0x3080 && attr[i] != 0x3081 && attr[i] != 0x3082 && attr[i] != 0x3087 && attr[i] != 0x3088 && attr[i] != 0x309d) { t_egl_error = 0x3004; return NULL; }   /*r73*/
    }
    if (w < 0 || h < 0 || w > 16384 || h > 16384) { t_egl_error = 0x300c; return NULL; }   /*r73*/
    RED1("eglCreatePbufferSurface: drawing into it is not implemented");
    egl_surface *s = surface_new(EGL_SURF_PBUFFER, cfg, (uint32_t)w, (uint32_t)h);
    if (!s) { t_egl_error = 0x3003; return NULL; }   // BAD_ALLOC
    return s->handle;
}
EGL(eglCreateContext, EGLContext, EGLDisplay d, EGLConfig cfg, EGLContext share, const EGLint *attr) {
    (void)d;
    if (!egl_cfg_ok(cfg)) { t_egl_error = 0x3005; return NULL; }   /*r73*/
    int major = 1, minor = 0, profile = 1, flags = 0;
    for (int i = 0; attr && i < 32 && attr[i] != 0x3038; i += 2) {
        if (attr[i] == 0x3098) major = attr[i + 1];
        else if (attr[i] == 0x30fb) minor = attr[i + 1];
        else if (attr[i] == 0x30fc) flags = attr[i + 1];
        else if (attr[i] == 0x30fd) profile = attr[i + 1];
        else if (attr[i] != 0x31bd && attr[i] != 0x31b2 && attr[i] != 0x31b3) { t_egl_error = 0x3004; return NULL; }   /*r73*/
    }
    if ((profile & ~3) || (flags & ~7)) { t_egl_error = 0x3004; return NULL; }   /*r73*/
    // 3.1 removed fixed function. A forward-compatible 3.0 context also omits it; profile selection starts at 3.2.
    int compat = (major > 3 || (major == 3 && minor >= 2)) && profile == 2;
    gl_context *parent = share ? context_find(share) : NULL;
    if (share && !parent) { t_egl_error = 0x3006; return NULL; }
    int use_es = t_egl_api ? t_egl_api == EGL_OPENGL_ES_API : cfg ? cfg == es_config : parent && parent->es;
    if (!use_es && (major < 1 || major > 4 || minor < 0 || minor > (major == 4 ? 6 : major == 3 ? 3 : major == 2 ? 1 : 5))) { t_egl_error = 0x3009; return NULL; }   /*r73*/
    if (parent && !!parent->es != use_es) { t_egl_error = 0x3009; return NULL; }
    const gl_es_version *es = NULL;
    if (use_es) {
        for (unsigned i = 0; i < sizeof g_es_versions / sizeof *g_es_versions; i++)
            if (g_es_versions[i].major == major && g_es_versions[i].minor == minor) { es = &g_es_versions[i]; break; }
        if (!es) { t_egl_error = 0x3009; return NULL; }
    }
    int live = 0; for (gl_context *p = g_contexts; p && live < 1024; p = p->next) live++;
    if (live >= 1024) { t_egl_error = 0x3003; return NULL; }   // BAD_ALLOC, r43 como las superficies
    gl_context *c = zalloc(sizeof *c);
    c->share = parent ? parent->share : zalloc(sizeof *c->share);
    c->share->users++;
    c->state = (gl_state)GL_STATE_DEFAULT;
    c->es = es;
    c->use_fixed = es ? major == 1 : major < 3 || (major == 3 && minor == 0 && !(flags & 2)) || compat;
    c->profile = c->use_fixed ? 2 : 1;
    // Initialize the compatibility matrices and current values in the new context.
    if (c->use_fixed) ff_init(&c->fixed);
    static uintptr_t next_handle = 2;
    c->handle = (EGLContext)next_handle++;
    c->next = g_contexts; g_contexts = c;
    GLOG("EGL context: OpenGL%s %d.%d%s%s", es ? " ES" : "", major, minor, c->use_fixed ? " (with fixed function)" : "", parent ? ", shared" : "");
    return c->handle;
}
EGL(eglCreateWindowSurface, EGLSurface, EGLDisplay d, EGLConfig cfg, void *win, const EGLint *attr) {
    (void)d; (void)win;
    if (!egl_cfg_ok(cfg)) { t_egl_error = 0x3005; return NULL; }   /*r73*/
    for (int i = 0; attr && i < 64 && attr[i] != 0x3038; i += 2)
        if (attr[i] != 0x3086 && attr[i] != 0x3087 && attr[i] != 0x3088 && attr[i] != 0x3093 && attr[i] != 0x3099 && attr[i] != 0x309d) { t_egl_error = 0x3004; return NULL; }   /*r73*/
    dev_init();
    int w, h; dm_vi_layer_size(&w, &h); if (w <= 0 || h <= 0) { w = 1280; h = 720; }
    if (P.open) pass_end();
    if (g_win.made && (g_win.w != (uint32_t)w || g_win.h != (uint32_t)h)) g_win.made = 0;
    if (!g_win.made) win_make(w, h);
    g_egl.surface = 1;
    egl_surface *s = surface_new(EGL_SURF_WINDOW, cfg, (uint32_t)w, (uint32_t)h);
    if (!s) { t_egl_error = 0x3003; return NULL; }   // BAD_ALLOC
    return s->handle;
}
// Query tracked EGL surface attributes (EGL 1.5 §3.5.6): window dimensions follow g_win, pbuffers report their own.
EGL(eglQuerySurface, EGLBoolean, EGLDisplay d, EGLSurface handle, EGLint attr, EGLint *v) {
    (void)d;
    egl_surface *s = surface_find(handle);
    if (!s) { t_egl_error = 0x300d; return EGL_FALSE; }   // BAD_SURFACE
    if (!v) { t_egl_error = 0x300c; return EGL_FALSE; }   // BAD_PARAMETER
    uint32_t w = s->kind == EGL_SURF_WINDOW && g_win.made ? g_win.w : s->w;
    uint32_t h = s->kind == EGL_SURF_WINDOW && g_win.made ? g_win.h : s->h;
    switch (attr) {
        case 0x3057: *v = (EGLint)w; return EGL_TRUE;   // WIDTH
        case 0x3056: *v = (EGLint)h; return EGL_TRUE;   // HEIGHT
        case 0x3028: *v = s->config_id; return EGL_TRUE;   // CONFIG_ID
        case 0x3086: *v = 0x3084; return EGL_TRUE;   // RENDER_BUFFER: BACK_BUFFER
        case 0x3093: *v = 0x3095; return EGL_TRUE;   // SWAP_BEHAVIOR: BUFFER_DESTROYED
        case 0x3099: *v = 0x309a; return EGL_TRUE;   // MULTISAMPLE_RESOLVE: DEFAULT
        case 0x3090: case 0x3091: case 0x3092: *v = -1; return EGL_TRUE;   // HORIZONTAL/VERTICAL_RESOLUTION, PIXEL_ASPECT_RATIO: UNKNOWN
        case 0x3058: *v = EGL_FALSE; return EGL_TRUE;   /*r73: en ventana devolvia TRUE sin escribir *v*/
        case 0x3080: case 0x3081: *v = 0x305c; return EGL_TRUE;   // TEXTURE_FORMAT, TEXTURE_TARGET: NO_TEXTURE
        case 0x3082: *v = EGL_FALSE; return EGL_TRUE;   // MIPMAP_TEXTURE
        case 0x3083: *v = 0; return EGL_TRUE;   // MIPMAP_LEVEL
        case 0x3087: case 0x309d: *v = 0x308a; return EGL_TRUE;   // VG_COLORSPACE, GL_COLORSPACE: LINEAR
        case 0x3088: *v = 0x308b; return EGL_TRUE;   // VG_ALPHA_FORMAT: NONPRE
        default:
            RED1("eglQuerySurface(%#x) not implemented", attr);
            t_egl_error = 0x3004;   // BAD_ATTRIBUTE
            return EGL_FALSE;
    }
}
EGL(eglDestroySurface, EGLBoolean, EGLDisplay d, EGLSurface handle) {
    (void)d;
    egl_surface *s = surface_find(handle);
    if (!s) { t_egl_error = 0x300d; return EGL_FALSE; }   // BAD_SURFACE
    s->destroyed = 1;
    surface_free_if_unused(s);
    return EGL_TRUE;
}
EGL(eglMakeCurrent, EGLBoolean, EGLDisplay d, EGLSurface dr, EGLSurface rd, EGLContext handle) {
    pthread_once(&g_cur_once, cur_key_init);
    if (!g_cur_key_ok) { t_egl_error = 0x3003; return EGL_FALSE; }   // BAD_ALLOC
    gl_context *c = handle ? context_find(handle) : NULL;
    if (handle && !c) { t_egl_error = 0x3006; return EGL_FALSE; }    // BAD_CONTEXT
    if (!c && (dr || rd)) { t_egl_error = 0x3009; return EGL_FALSE; }   // BAD_MATCH
    egl_surface *draw = dr ? surface_find(dr) : NULL;
    egl_surface *read = rd ? surface_find(rd) : NULL;
    if ((dr && !draw) || (rd && !read)) { t_egl_error = 0x300d; return EGL_FALSE; }   // BAD_SURFACE
    if (c && !!draw != !!read) { t_egl_error = 0x3009; return EGL_FALSE; }   // BAD_MATCH
    if (c && c->owner && c != t_cur.ctx) { t_egl_error = 0x3002; return EGL_FALSE; }   // BAD_ACCESS
    if (c && (draw || read)) {
        for (gl_context *other = g_contexts; other; other = other->next) {
            if (!other->owner || other == c || other == t_cur.ctx) continue;
            if ((draw && (draw == other->draw || draw == other->read)) ||
                (read && (read == other->draw || read == other->read))) {
                t_egl_error = 0x3002; return EGL_FALSE;
            }
        }
    }
    if (pthread_setspecific(g_cur_key, c)) { t_egl_error = 0x3003; return EGL_FALSE; }
    egl_surface *old_draw = NULL, *old_read = NULL;
    if (t_cur.ctx != c) context_release(t_cur.ctx);
    else if (c) { old_draw = c->draw; old_read = c->read; }
    t_cur.ctx = c;
    t_cur.dpy = c ? d : NULL; t_cur.draw = c ? dr : NULL; t_cur.read = c ? rd : NULL;
    context_activate(c ? c : &g_default_context);
    if (c) {
        c->owner = pthread_self();
        c->draw = draw; c->read = read;
        if (draw && !c->sized && (draw->kind == EGL_SURF_PBUFFER || g_win.made)) {
            c->sized = 1;
            S.vp[2] = S.sc[2] = (GLint)(draw->kind == EGL_SURF_WINDOW ? g_win.w : draw->w);
            S.vp[3] = S.sc[3] = (GLint)(draw->kind == EGL_SURF_WINDOW ? g_win.h : draw->h);
        }
    }
    surface_free_if_unused(old_draw);
    if (old_read != old_draw) surface_free_if_unused(old_read);
    return EGL_TRUE;
}
EGL(eglReleaseThread, EGLBoolean, void) { if (t_cur.ctx) h_eglMakeCurrent(NULL, NULL, NULL, NULL); t_egl_api = 0; t_egl_error = 0x3000; return EGL_TRUE; }
EGL(eglGetCurrentContext, EGLContext, void) { return t_cur.ctx ? t_cur.ctx->handle : NULL; }
EGL(eglGetCurrentDisplay, EGLDisplay, void) { return t_cur.dpy; }
EGL(eglGetCurrentSurface, EGLSurface, EGLint which) { if (which != 0x3059 && which != 0x305a) t_egl_error = 0x300c; return which == 0x3059 ? t_cur.draw : which == 0x305a ? t_cur.read : NULL; }   /*r72*/   // DRAW, READ
EGL(eglSwapInterval, EGLBoolean, EGLDisplay d, EGLint n) { (void)d; if (!t_cur.ctx) { t_egl_error = 0x3006; return EGL_FALSE; } n = n < 0 ? 0 : n > 4 ? 4 : n; if (n != S.swap_interval) { GLOG("swap interval %d", n); S.swap_interval = n; } return EGL_TRUE; }   /*r73*/
// DM_GL_RENDERPROGS=<job file> (the NSP script's shader capture, dm/gfx/tools/idtech4_programs.py): id Tech 4's BFG renderer converts a render program to GLSL only when it first uses
// it, so a capture run that only plays the game gets the ones it drew with. The job names the renderer's own FindVertexShader / FindFragmentShader (this, name) in main, the slot
// of its manager, and every render program of the game's containers; each is called once per program at the first swap after the game has compiled shaders of its own (its
// manager compiles its built-in programs while the renderer starts, before the first frame), at that frame boundary on the thread that renders, and the game converts and
// compiles them all as it would on first use: the capture gets its own text. The calls come back into this layer (glCreateShader …), which a big-stack entry takes on the host
// stack it already runs on
static void renderprogs_job(void) {
    static int done; const char *path = getenv("DM_GL_RENDERPROGS");
    if (done || !path || !g_compiles) return;
    done = 1;
    const module_t *m = NULL; for (int i = 0; i < g_nmod; i++) if (!strcmp(g_mod[i].name, "main")) m = &g_mod[i];
    FILE *f = fopen(path, "r"); char line[512]; unsigned long long fv = 0, ff = 0, slot = 0;
    if (!m || !f || !fgets(line, sizeof line, f) || sscanf(line, "renderprogs %llx %llx %llx", &fv, &ff, &slot) != 3 || slot + 8 > m->size) {
        GLOG("[RED] DM_GL_RENDERPROGS %s: no job (main %s)", path, m ? "found" : "missing"); if (f) fclose(f); return;
    }
    void *mgr = *(void **)(m->base + slot);
    int (*find_v)(void *, const char *) = (int (*)(void *, const char *))(void *)(m->base + fv), (*find_f)(void *, const char *) = (int (*)(void *, const char *))(void *)(m->base + ff);
    int nv = 0, nf = 0;
    while (mgr && fgets(line, sizeof line, f)) {
        line[strcspn(line, "\r\n")] = 0;
        if (!strncmp(line, "v ", 2)) { find_v(mgr, line + 2); nv++; } else if (!strncmp(line, "f ", 2)) { find_f(mgr, line + 2); nf++; }
    }
    fclose(f);
    GLOG("render programs: the game converted %d vertex and %d fragment programs (DM_GL_RENDERPROGS, manager %p)", nv, nf, mgr);
}
static uint64_t g_next_swap;   // pacing without the display link: the earliest time of the next swap
EGL(eglSwapBuffers, EGLBoolean, EGLDisplay d, EGLSurface s) {
    (void)d;
    if (!surface_find(s)) { t_egl_error = 0x300d; return EGL_FALSE; }   /*r73*/
    if (!t_cur.ctx) { t_egl_error = 0x3006; return EGL_FALSE; }   /*r73*/
    dm_gfx_enter();
    @autoreleasepool {
        if (!g_win.made) { int w, h; dm_vi_layer_size(&w, &h); win_make(w > 0 ? w : 1280, h > 0 ? h : 720); }
        if (g_pend_clear.bits) clears_flush();
        uint64_t v = cb_commit();
        int vs = S.swap_interval < 1 ? 1 : S.swap_interval > 4 ? 4 : S.swap_interval;
        int k = g_win.cur;
        g_win.ticket[k] = mtl_present_ext(g_win.serial[k], vs / 60.0, (__bridge void *)g_ev, v, NULL, 1);   // bottom row first
        g_win.cur = (k + 1) % NWIN;
        if (g_win.ticket[g_win.cur]) mtl_present_wait(g_win.ticket[g_win.cur]);   // its previous present has been shown, so drawing into it again is safe
        // Paced by the display link when it runs, as the Vulkan layer's acquire: the swap interval in vsyncs
        uint64_t period = 1000000000ull * vs / 60, now = now_ns();
        if (S.swap_interval > 0 && mtl_link_active() && mtl_link_wait_tick(vs, 2 * period)) g_next_swap = now_ns() + period;
        else if (S.swap_interval > 0) {
            if (g_next_swap > now) { uint64_t w = g_next_swap - now; struct timespec ts = {(time_t)(w / 1000000000ull), (long)(w % 1000000000ull)}; nanosleep(&ts, NULL); }
            now = now_ns(); g_next_swap = g_next_swap && now < g_next_swap + period ? g_next_swap + period : now + period;
        }
    }
    dm_gfx_leave();
    frame_end();
    renderprogs_job();
    return EGL_TRUE;
}
/* r67: EGL 1.5 anunciado (1.5 en eglQueryString) sin sync/platform/image. */
EGL(eglCreateSync, void *, EGLDisplay d, EGLenum type, const EGLint *attr) {
(void)d; if (attr && attr[0] != 0x3038) { t_egl_error = 0x3004; return NULL; }   /*r72: fence sin atributos*/
if (type != 0x30f9) { t_egl_error = 0x3004; return NULL; }   // solo EGL_SYNC_FENCE
if (g_pend_clear.bits) clears_flush();
if (g_q) cb_get();
void *sy = sync_new(g_serial, 0);
if (!sy) t_egl_error = 0x3003;
return sy;
}
EGL(eglDestroySync, EGLBoolean, EGLDisplay d, void *sy) {
(void)d; if (!sync_live(sy)) { t_egl_error = 0x300c; return EGL_FALSE; }
h_glDeleteSync(sy); return EGL_TRUE;
}
EGL(eglClientWaitSync, EGLint, EGLDisplay d, void *sy, EGLint flags, uint64_t timeout) {
(void)d;
if (flags & ~1) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r72: solo SYNC_FLUSH_COMMANDS_BIT*/
if (!sync_live(sy)) { t_egl_error = 0x300c; return EGL_FALSE; }
GLenum r = h_glClientWaitSync(sy, (flags & 1) ? GL_SYNC_FLUSH_COMMANDS_BIT : 0, timeout);
return r == GL_TIMEOUT_EXPIRED ? 0x30f5 : 0x30f6;   // TIMEOUT_EXPIRED / CONDITION_SATISFIED
}
EGL(eglWaitSync, EGLBoolean, EGLDisplay d, void *sy, EGLint flags) {
(void)d; if (flags) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r72*/
if (!sync_live(sy)) { t_egl_error = 0x300c; return EGL_FALSE; }
h_glWaitSync(sy, 0, UINT64_MAX); return EGL_TRUE;
}
EGL(eglGetSyncAttrib, EGLBoolean, EGLDisplay d, void *sy, EGLint attr, EGLint *v) {
(void)d;
if (!sync_live(sy) || !v) { t_egl_error = 0x300c; return EGL_FALSE; }
if (attr == 0x30f7) { *v = 0x30f9; return EGL_TRUE; }          // SYNC_TYPE = SYNC_FENCE
if (attr == 0x30f8) { *v = 0x30f0; return EGL_TRUE; }          // CONDITION = PRIOR_COMMANDS_COMPLETE
if (attr == 0x30f1) { GLint st = 0; h_glGetSynciv(sy, GL_SYNC_STATUS, 1, NULL, &st); *v = st == GL_SIGNALED ? 0x30f2 : 0x30f3; return EGL_TRUE; }
t_egl_error = 0x3004; return EGL_FALSE;
}
EGL(eglGetPlatformDisplay, EGLDisplay, EGLenum platform, void *native, const EGLint *attr) { (void)attr; if (platform != 0x313f && platform != 0x3141 && platform != 0x31d5 && platform != 0x31d7 && platform != 0x31d8 && platform != 0x31dd) { t_egl_error = 0x300c; return NULL; } return h_eglGetDisplay(native); }   /*r73*/
EGL(eglCreatePlatformWindowSurface, EGLSurface, EGLDisplay d, EGLConfig cfg, void *win, const EGLint *attr) { return h_eglCreateWindowSurface(d, cfg, win, attr); }
EGL(eglCreatePlatformPixmapSurface, EGLSurface, EGLDisplay d, EGLConfig cfg, void *pix, const EGLint *attr) {
(void)pix; RED1("eglCreatePlatformPixmapSurface: pixmap drawing not implemented, pbuffer instead");
return h_eglCreatePbufferSurface(d, cfg, attr);
}
EGL(eglCreatePixmapSurface, EGLSurface, EGLDisplay d, EGLConfig cfg, void *pix, const EGLint *attr) { return h_eglCreatePlatformPixmapSurface(d, cfg, pix, attr); }
static CFMutableSetRef g_egl_images_set;   /*r72: DestroyImage liberaba cualquier puntero guest*/
EGL(eglCreateImage, void *, EGLDisplay d, EGLContext ctx, EGLenum target, void *buffer, const EGLint *attr) {
(void)d; (void)ctx; (void)buffer; (void)attr;
if ((target < 0x30b0 || target > 0x30b9) && target != 0x3270) { t_egl_error = 0x300c; return NULL; }   /*r73*/
if (g_egl_images_set && CFSetGetCount(g_egl_images_set) >= 65536) { t_egl_error = 0x3003; return NULL; }
RED1("eglCreateImage(target %#x): image binding not implemented", target);
void *im = zalloc(16);
if (im) { if (!g_egl_images_set) g_egl_images_set = CFSetCreateMutable(NULL, 0, NULL); CFSetAddValue(g_egl_images_set, im); }
return im;
}
EGL(eglDestroyImage, EGLBoolean, EGLDisplay d, void *im) {
(void)d; const void *own = NULL;
if (!im || !g_egl_images_set || !CFSetGetValueIfPresent(g_egl_images_set, im, &own)) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r72*/
CFSetRemoveValue(g_egl_images_set, own); free((void *)own); return EGL_TRUE;
}
EGL(eglSurfaceAttrib, EGLBoolean, EGLDisplay d, EGLSurface handle, EGLint attr, EGLint v) {
(void)d;
if (!surface_find(handle)) { t_egl_error = 0x300d; return EGL_FALSE; }
if (attr == 0x3083 || attr == 0x3093 || attr == 0x3099) {   // MIPMAP_LEVEL / SWAP_BEHAVIOR / MULTISAMPLE_RESOLVE
if ((attr == 0x3083 && v < 0) || (attr == 0x3093 && v != 0x3094 && v != 0x3095) || (attr == 0x3099 && v != 0x309a && v != 0x309b)) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r73*/
if (v) RED1("eglSurfaceAttrib(%#x, %d) not implemented", attr, v);
return EGL_TRUE;
}
t_egl_error = 0x3004; return EGL_FALSE;
}
EGL(eglBindTexImage, EGLBoolean, EGLDisplay d, EGLSurface handle, EGLint buffer) {
(void)d;
if (!surface_find(handle)) { t_egl_error = 0x300d; return EGL_FALSE; }
if (buffer != 0x3084) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r73*/
RED1("eglBindTexImage not implemented"); t_egl_error = 0x3009; return EGL_FALSE;
}
EGL(eglReleaseTexImage, EGLBoolean, EGLDisplay d, EGLSurface handle, EGLint buffer) {
(void)d;
if (!surface_find(handle)) { t_egl_error = 0x300d; return EGL_FALSE; }
if (buffer != 0x3084) { t_egl_error = 0x300c; return EGL_FALSE; }   /*r73*/
return EGL_TRUE;
}
EGL(eglQueryContext, EGLBoolean, EGLDisplay d, EGLContext handle, EGLint attr, EGLint *v) {
(void)d; gl_context *c = context_find(handle);
if (!c) { t_egl_error = 0x3006; return EGL_FALSE; }
if (!v) { t_egl_error = 0x300c; return EGL_FALSE; }
switch (attr) {
case 0x3028: *v = c->es ? 2 : 1; return EGL_TRUE;                    // CONFIG_ID
case 0x3097: *v = c->es ? EGL_OPENGL_ES_API : EGL_OPENGL_API; return EGL_TRUE;
case 0x3098: *v = c->es ? c->es->major : 4; return EGL_TRUE;         // CLIENT_VERSION
case 0x3086: *v = 0x3084; return EGL_TRUE;                           // RENDER_BUFFER = BACK_BUFFER
default: t_egl_error = 0x3004; return EGL_FALSE;
}
}
EGL(eglCopyBuffers, EGLBoolean, EGLDisplay d, EGLSurface handle, void *target) {
(void)d; (void)target;
if (!surface_find(handle)) { t_egl_error = 0x300d; return EGL_FALSE; }
RED1("eglCopyBuffers not implemented"); t_egl_error = 0x3009; return EGL_FALSE;
}
EGL(eglWaitClient, EGLBoolean, void) { return h_eglWaitGL(); }   /* r68 */
EGL(eglCreatePbufferFromClientBuffer, EGLSurface, EGLDisplay d, EGLenum t, void *b, EGLConfig cfg, const EGLint *attr) {
(void)b; RED1("eglCreatePbufferFromClientBuffer type %#x: pbuffer instead", t); return h_eglCreatePbufferSurface(d, cfg, attr); }
// eglGetProcAddress: GL and EGL names from the same table as direct imports; anything else is null (the game's loader asks for every name it knows).
// An extension's name of a function GL already has gets that function's entry when the registry says the two are the same (gl_aliases.h, written by
// dm/gfx/tools/gl_aliases.py from Khronos gl.xml and a reviewed GL ES list): DOOM 3's renderer asks for its buffer, multitexture and vertex attribute functions only by their
// ARB names (glBindBufferARB), Fate/hollow ataraxia REMASTERED for its framebuffer functions by their EXT names (glGenFramebuffersEXT). A suffix is not stripped on its own:
// glVertexAttribPointerNV takes other arguments than glVertexAttribPointer, glGetProgramivARB asks about an ARB assembly program
static void *gl_entry(const char *name) {
    static const hle_ent *sec; static unsigned long sz;
    if (!sec) sec = (const hle_ent *)getsectiondata(DM_HOST_IMAGE, "__DATA", "swhle", &sz);
    for (unsigned long i = 0; i < sz / sizeof *sec; i++) if (!strcmp(sec[i].name, name)) return sec[i].fn;
    return NULL;
}
static void *gl_lookup(const char *name) {
    void *fn = gl_entry(name);
    for (size_t lo = 0, hi = sizeof gl_aliases / sizeof *gl_aliases; !fn && lo < hi;) {
        size_t mid = (lo + hi) / 2; int c = strcmp(name, gl_aliases[mid].name);
        if (!c) { fn = gl_entry(gl_aliases[mid].same); break; }
        if (c < 0) hi = mid; else lo = mid + 1;
    }
    return fn;
}
// DM_GL_STUBS=1 (bring-up): a GL name the layer does not implement gets a stub of its own instead of a null pointer, which reports its first call and returns 0; a game that calls
// such a function then says which one instead of jumping to address 0. Off by default: a loader may take a name's null pointer to mean "not there"
#define NSTUB 4096
static const char *g_stub_name[NSTUB]; static uint8_t g_stub_seen[NSTUB]; static int g_nstub;
uint64_t gl_stub_c(uint64_t k, uint64_t x0, uint64_t x1, uint64_t x2) {
    if (k < NSTUB && !g_stub_seen[k]++) GLOG("[RED] %s called: not implemented, returns 0 (x0=%#llx x1=%#llx x2=%#llx)", g_stub_name[k], x0, x1, x2);
    return 0;
}
__asm__(".text\n.p2align 2\ngl_stub_entry:\n    mov x3, x2\n    mov x2, x1\n    mov x1, x0\n    mov x0, x9\n    b _gl_stub_c\n"
        ".p2align 3\n.globl _gl_stubs\n.private_extern _gl_stubs\n_gl_stubs:\n.set gl_stub_k, 0\n.rept 4096\n    mov x9, #gl_stub_k\n    b gl_stub_entry\n.set gl_stub_k, gl_stub_k + 1\n.endr\n");
extern const char gl_stubs[];   // 8 bytes a stub
static void *gl_stub(const char *name) {
    static int on = -1; if (on < 0) on = getenv("DM_GL_STUBS") && atoi(getenv("DM_GL_STUBS"));
    if (!on || g_nstub == NSTUB) return NULL;
    const char *copy = strdup(name); g_stub_name[g_nstub] = copy ? copy : "(sin memoria)";   /* r37: strdup NULL en el log */ // a copy: a loader may put each name together in one buffer (Fate/hollow ataraxia REMASTERED), which the next name overwrites
    return (void *)(gl_stubs + 8 * g_nstub++);
}
// A name the loader asks for and the layer does not implement gets a null pointer, which is the documented meaning of "not there" (many loaders ask for the
// whole GL 4.6 list and only call a few). The cost is that calling one jumps to address 0 with nothing in the log to say which: `[RED] CRASH sig=11 addr=0
// pc=0 lr=<the blr's return address>` is that mistake. DM_GL_MISSES=1 prints every missing name once, and DM_GL_STUBS=1 replaces them with stubs that report
// their first call, which names the one the game actually calls (GameMaker's runner asks for 215 names it does not implement and calls glFlush).
static const char *g_miss_name[512]; static int g_nmiss;
static void note_miss(const char *name) {
    for (int i = 0; i < g_nmiss; i++) if (!strcmp(g_miss_name[i], name)) return;   // by text: a loader may put every name together in one buffer
    if (g_nmiss < 512) { const char *copy = strdup(name); if (copy) g_miss_name[g_nmiss++] = copy; }   /* r37: un NULL en la tabla rompía el strcmp siguiente */
    if (getenv("DM_GL_MISSES")) GLOG("[RED] eglGetProcAddress(%s): not implemented, the game gets a null pointer", name);
}
EGL(eglGetProcAddress, void *, const char *name) {
    static int asked, found; static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    int ours = name && (!strncmp(name, "gl", 2) || !strncmp(name, "egl", 3));   // EGL 1.5 answers its own functions too (a glad loader asks for eglGetCurrentDisplay)
    void *fn = ours ? gl_lookup(name) : NULL;
    pthread_mutex_lock(&mu);
    asked++; if (fn) found++;
    if (!fn && ours) note_miss(name);
    if (asked % 500 == 0 || (fn && g_log)) GLOG("eglGetProcAddress: %d names asked, %d implemented, %d not implemented (last %s)", asked, found, g_nmiss, name);
    if (!fn && ours) fn = gl_stub(name);
    pthread_mutex_unlock(&mu);
    return fn;
}
