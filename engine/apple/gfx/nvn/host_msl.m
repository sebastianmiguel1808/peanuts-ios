#import "host_msl.h"
#include "host_msl_gen.h"
#include <os/lock.h>
#include <string.h>
#include <time.h>

#define HLOG(...) do { fprintf(stderr, "[dm] [msl] " __VA_ARGS__); fputc('\n', stderr); } while (0)

id<MTLLibrary> host_msl_lib(id<MTLDevice> dev, id<MTL4Compiler> comp, const char *name, NSError **e) {
    static os_unfair_lock lk = OS_UNFAIR_LOCK_INIT; static NSMutableDictionary<NSString *, id<MTLLibrary>> *libs; static int said;
    /* r83: todo nil salía con *e intacto (nil del llamante): quien
     * loguea e.localizedDescription.UTF8String con %s recibía NULL.
     * Error propio en los fallos que no son del compilador. */
    if (e) *e = nil;
    if (!dev || !name) {
        if (e) *e = [NSError errorWithDomain:@"host_msl" code:1 userInfo:@{NSLocalizedDescriptionKey: @"host shader library asked without device or name"}];
        return nil;
    }
    /* registryID, no el puntero: un MTLDevice liberado y otro nuevo en la
     * misma dirección heredaba las librerías del anterior (ABA). */
    NSString *key = [NSString stringWithFormat:@"%llu/%s", (unsigned long long)dev.registryID, name];
    os_unfair_lock_lock(&lk);
    if (!libs) libs = [NSMutableDictionary dictionary];
    id<MTLLibrary> lib = libs[key];
    if (!said) { said = 1; HLOG("host shader libraries: %lu, compiled for %s by %s", sizeof k_host_msl / sizeof *k_host_msl, HOST_MSL_SDK, HOST_MSL_COMPILER); }
    os_unfair_lock_unlock(&lk);
    if (lib) return lib;
    int i = 0, n = (int)(sizeof k_host_msl / sizeof *k_host_msl);
    while (i < n && strcmp(k_host_msl[i].name, name)) i++;
    if (i == n) {
        HLOG("[RED] no host shader library %s (dm/gfx/msl/%s.metal)", name, name);
        if (e) *e = [NSError errorWithDomain:@"host_msl" code:2 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"no host shader library %s", name]}];
        return nil;
    }
    NSError *le = nil;
    if (k_host_msl[i].lib_len) {
        dispatch_data_t d = dispatch_data_create(k_host_msl[i].lib, k_host_msl[i].lib_len, NULL, ^{});   // static bytes: nothing to free
        lib = [dev newLibraryWithData:d error:&le];
    }
    if (!lib) {   // the build had no Metal compiler, or this system does not take the library: compile its source (through the MTLDevice, also from MTL4Compiler)
        uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        NSString *src = k_host_msl[i].src ? @(k_host_msl[i].src) : nil;
        if (!src) {
            if (e) *e = le ?: [NSError errorWithDomain:@"host_msl" code:3 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"host shader library %s has no source", name]}];
            return nil;
        }
        if (comp) { MTL4LibraryDescriptor *ld = [MTL4LibraryDescriptor new]; ld.source = src; lib = [comp newLibraryWithDescriptor:ld error:e]; }
        else lib = [dev newLibraryWithSource:src options:nil error:e];
        HLOG("[RED] host shader library %s %s: compiled from its source in %.1f ms%s", name,
             k_host_msl[i].lib_len ? [NSString stringWithFormat:@"did not load (%@)", le.localizedDescription].UTF8String : "was not compiled when the host was built (no Metal toolchain)",
             (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1e6, lib ? "" : " and failed");
        if (!lib) return nil;
    }
    lib.label = @(name);
    os_unfair_lock_lock(&lk);
    id<MTLLibrary> had = libs[key]; if (had) lib = had; else libs[key] = lib;   // another thread made it meanwhile: one library per name
    os_unfair_lock_unlock(&lk);
    return lib;
}

const void *host_msl_bytes(const char *name, size_t *len) {
    if (!name) return NULL;
    int i = 0, n = (int)(sizeof k_host_msl / sizeof *k_host_msl);
    while (i < n && strcmp(k_host_msl[i].name, name)) i++;
    if (i == n) return NULL;
    if (k_host_msl[i].lib_len) { if (len) *len = k_host_msl[i].lib_len; return k_host_msl[i].lib; }
    if (len) *len = k_host_msl[i].src ? strlen(k_host_msl[i].src) : 0;
    return k_host_msl[i].src;
}
