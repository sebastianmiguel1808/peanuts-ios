// Mod libraries (dm_mod.h): a library of its own beside the host serves observation gates no part of the host serves and may take part in the host decisions
// of dm_mod_hooks_t. After the modules are loaded, dm_mod_load looks for gates that the loaded modules name and nothing serves; only then does it open the
// mod libraries this build ships (DM_MOD_LIBS, the names the build passes in: app/host/CMakeLists.txt makes one per engine/mods/<name>) that list one of
// those gates, and calls their init. In every other run nothing is opened, and each dm_mod_* hook below gives the host's own answer (no file redirected,
// none hidden, nothing added to a commit).
// No host header but dm_mod.h and dm_input.h (dm.h brings the platform's): what it needs of the host is declared below, so its test builds on any desktop.
#include "dm_input.h"
#include "dm_mod.h"
#include <dlfcn.h>
#include <pthread.h>   // r93
#include <stdatomic.h>   // r93
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef DM_MOD_LIBS
#define DM_MOD_LIBS ""   // a build with no mod library (the Mac host); a build off Android may name some with the variable DM_MOD_LIBS
#endif
enum { MOD_MAX = 4 };

int dm_aoc_usable(int index);   // hle_fs.c
uint64_t dm_guest_x18(void);    // hle.c, as the next ones (dm.h)
uint8_t *dm_module_base(const char *name, uint64_t *size);
const char *dm_main_build_id(void);
uint64_t vka_frame(void);   // engine/gfx/vk_android: the frame (vka_exec.c), the vertex hook and this thread's viewport request (vka_draw.c)
extern dm_mod_vertex_hook_t vka_vertex_hook;
dm_mod_vp_adjust_t *vka_vp_adjust_get(void);
int gate_obs_present(int id), gate_obs_attached(int id), gate_obs_max(void);
void gate_obs_set(int id, void (*fn)(uint64_t *regs, int param));
#define LOG(fmt, ...) ((void)fprintf(stderr, "[dm] " fmt "\n", ##__VA_ARGS__))   // as dm.h's: one fprintf call, its arguments evaluated before stderr's lock is taken (#2314)
enum { GATES = 256 };   // more than any gate number (OBS_MAX, a gate's low 8 bits)

static const dm_mod_hooks_t *g_hooks[MOD_MAX];
static _Atomic int g_nhooks;
static const char *g_loading = "";   // the library whose init runs (its log lines)

const char *dm_mod_rom_redirect(const char *rest) {
    if (!rest) return NULL;
    for (int i = 0; i < g_nhooks && i < MOD_MAX; i++) {
        const char *alt = g_hooks[i] && g_hooks[i]->rom_redirect ? g_hooks[i]->rom_redirect(rest) : NULL;   // r80: a NULL slot crashed the walk
        if (alt && *alt) return alt;   // r80: an empty redirect named no path
    }
    return NULL;
}
void dm_mod_save_commit_extra(const char *name, const char *work_dir) {
    if (!name || !work_dir) return;
    for (int i = 0; i < g_nhooks && i < MOD_MAX; i++) if (g_hooks[i] && g_hooks[i]->save_commit_extra) g_hooks[i]->save_commit_extra(name, work_dir);
}
int dm_mod_save_hidden(const char *file) {
    if (!file) return 0;
    for (int i = 0; i < g_nhooks && i < MOD_MAX; i++) if (g_hooks[i] && g_hooks[i]->save_hidden && g_hooks[i]->save_hidden(file) == 1) return 1;   // r80: 2 hid the file too
    return 0;
}

static void host_log(const char *fmt, ...) {
    if (!fmt) return;
    va_list a; va_start(a, fmt);
    flockfile(stderr); fputs("[dm] ", stderr); vfprintf(stderr, fmt, a); fputc('\n', stderr); funlockfile(stderr);
    va_end(a);
}
static int host_gate(const char *name, int number, void (*fn)(uint64_t *, int)) {
    if (number <= 0 || number >= gate_obs_max() || !fn || gate_obs_attached(number)) { LOG("[RED] mod %s: gate %s = %d refused (out of range or already served)", g_loading, name ? name : "(unnamed)", number); return -1; }
    gate_obs_set(number, fn);
    LOG("mod %s: gate %s = %d", g_loading, name ? name : "(unnamed)", number);
    return 0;
}
static int host_hooks(const dm_mod_hooks_t *h) {
    if (!h || g_nhooks >= MOD_MAX) return -1;
    for (int i = 0; i < g_nhooks && i < MOD_MAX; i++) if (g_hooks[i] == h) return -1;   // r80: the same hooks twice ran twice
    g_hooks[g_nhooks] = h; g_nhooks++;
    return 0;
}
static int host_vertex_hook(dm_mod_vertex_hook_t fn) {   // one library's: a second is refused (the draw path calls one hook)
    if (!fn || (vka_vertex_hook && vka_vertex_hook != fn)) { LOG("[RED] mod %s: vertex hook refused (%s)", *g_loading ? g_loading : "library", fn ? "another library's is set" : "none given"); return -1; }
    vka_vertex_hook = fn;
    return 0;
}
int nxhost_env_str(const char *key, char *out, size_t n) __attribute__((weak));   // the live control's switches (vka_ctl.c); NULL on a host without it
static const dm_mod_host_t g_host = {
    .abi = DM_MOD_ABI, .size = sizeof(dm_mod_host_t), .log = host_log, .module_base = dm_module_base, .guest_x18 = dm_guest_x18, .pad_raw = dm_pad_raw,
    .aoc_usable = dm_aoc_usable, .gate = host_gate, .hooks = host_hooks,
    .main_build = dm_main_build_id, .frame = vka_frame, .vertex_hook = host_vertex_hook, .vp_adjust = vka_vp_adjust_get, .env_str = nxhost_env_str,
};

// The gates the loaded modules name that nothing serves: 1 for each in need[]
static int unserved(char need[GATES]) {
    int n = 0;
    for (int id = 1; id < gate_obs_max() && id < GATES; id++) n += need[id] = gate_obs_present(id) && !gate_obs_attached(id);
    return n;
}

#ifdef __APPLE__
// r82 (peso IPA): en el original ctgp/dbfz son .so aparte que el host abre con
// dlopen; en iOS no viajan (no están en las 494 fuentes y DM_MOD_LIBS va vacío),
// así que sus gates 35-37 quedaban sin servir y ese código no iba en el binario.
// Van estáticos, como promete engine/manifests/peanuts-portable.md: las fuentes
// se incluyen al final de esta TU (ya en el manifiesto; no se regenera en esta
// ronda) y se registran aquí con la misma forma gates+init de dm_mod.h. Solo
// se inicializa el mod cuyos gates nombra el pack, igual que con dlopen.
const dm_mod_host_t *ctgp_host, *dbfz_host;   // los mod_ctgp.c/mod_dbfz.c del original
void mk8_cups_attach(void), mk8_hud_attach(void);   // engine/peanuts/mods/ctgp/
int dbfz_aspect_attach(void);   // engine/peanuts/mods/dbfz/
static int ctgp_init(const dm_mod_host_t *host) {
    if (!host || host->abi != DM_MOD_ABI || host->size < sizeof(dm_mod_host_t)) return -1;
    ctgp_host = host; mk8_cups_attach(); mk8_hud_attach(); return 0;
}
static int dbfz_init(const dm_mod_host_t *host) {
    if (!host || host->abi != DM_MOD_ABI || host->size < offsetof(dm_mod_host_t, env_str)) return -1;
    dbfz_host = host; return dbfz_aspect_attach();
}
// Gates fijados en release/obs-gates.tsv (ctgp.h/dbfz.h: OBS_MK8_CUPS/HUD, OBS_DBFZ_RES)
static const struct { const char *name; const int gates[4]; dm_mod_init_t init; } g_static_mods[] = {
    {"ctgp", {35, 36, 0}, ctgp_init}, {"dbfz", {37, 0}, dbfz_init},
};
#endif

// Init de un mod (estático o dlopen) si sirve algún gate que falta; 1 si se intentó
static int try_mod(const char *name, const int *gates, dm_mod_init_t init, char need[GATES]) {
    int wanted = 0;
    for (int i = 0; gates && i < GATES && gates[i]; i++) wanted |= gates[i] > 0 && gates[i] < GATES && need[gates[i]];
    if (!wanted || !init) return 0;
    g_loading = name;
    int nh = g_nhooks; dm_mod_vertex_hook_t vh = vka_vertex_hook;
    /* r93: snapshot the served gates too. A refused init that had already
     * registered a gate kept it serving (the r80 rollback covered hooks
     * and the vertex hook only), so a mod that said "no" still ran its
     * gate handler on the game's threads. */
    char served[GATES] = {0};
    for (int id = 1; id < gate_obs_max() && id < GATES; id++) served[id] = gate_obs_attached(id) != 0;
    int r = init(&g_host);
    g_loading = "";
    if (r) {   // r80: a refused init (dm_mod.h: it registered nothing) kept its hooks/vertex hook serving
        while (g_nhooks > nh) g_hooks[--g_nhooks] = NULL;
        vka_vertex_hook = vh;
        for (int id = 1; id < gate_obs_max() && id < GATES; id++) if (!served[id] && gate_obs_attached(id)) gate_obs_set(id, NULL);   // r93
        LOG("[RED] mod %s: its init refused this host (%d)", name, r);
    }
    else LOG("mod %s: loaded", name);
    unserved(need);
    return 1;
}

void dm_mod_load(void) {
    /* r93: loaded was a plain static: two threads reaching the load at
     * once both ran every init (gates refused the second time, hooks
     * duplicated, g_loading raced). One load at a time; the rest wait
     * and then see loaded. */
    static pthread_mutex_t load_mu = PTHREAD_MUTEX_INITIALIZER;
    static int loaded;
    pthread_mutex_lock(&load_mu);
    if (loaded) { pthread_mutex_unlock(&load_mu); return; }   // r80: a second load duplicated hooks and re-refused every gate
    char need[GATES] = {0};
    if (!unserved(need)) { pthread_mutex_unlock(&load_mu); return; }   // the usual run: no mod library is opened
    loaded = 1;
#ifdef __APPLE__
    for (unsigned i = 0; i < sizeof g_static_mods / sizeof *g_static_mods; i++)
        try_mod(g_static_mods[i].name, g_static_mods[i].gates, g_static_mods[i].init, need);
#endif
    const char *names = DM_MOD_LIBS;
#ifndef __ANDROID__
    if (getenv("DM_MOD_LIBS")) names = getenv("DM_MOD_LIBS");   // a desktop build or a test: the libraries' paths
#endif
    char *list = strdup(names), *save = NULL;
    if (!list) { LOG("[RED] mod libraries: no memory for their list"); pthread_mutex_unlock(&load_mu); return; }   // r93
    for (char *name = strtok_r(list, ":", &save); name; name = strtok_r(NULL, ":", &save)) {
        void *lib = dlopen(name, RTLD_NOW | RTLD_LOCAL);
        if (!lib) { const char *e = dlerror(); LOG("[RED] mod %s: not opened (%s)", name, e ? e : "no reason given"); continue; }
        const int *gates = dlsym(lib, DM_MOD_GATES); dm_mod_init_t init = (dm_mod_init_t)dlsym(lib, DM_MOD_INIT);
        if (!try_mod(name, gates, init, need)) { if (!init) LOG("[RED] mod %s: no %s", name, DM_MOD_INIT); dlclose(lib); }   // serves none of this run's gates
    }
    free(list);
    for (int id = 1; id < GATES; id++) if (need[id]) LOG("[RED] observation gate %d: the loaded modules name it and no part of the host or a mod library serves it (the code it stands for does not run)", id);
    pthread_mutex_unlock(&load_mu);   // r93
}

#ifdef __APPLE__
// r82: fuentes de los mods estáticos (ver g_static_mods). LOG pasa a ser el de
// cada mod (ctgp_host/dbfz_host->log, en sus cabeceras); mk8_hud.c redefine
// NZCV/GATE_SP/main_base de mk8_cups.c, renombrados solo para esta TU.
#undef LOG
#include "../mods/ctgp/mk8_cups.c"
#define NZCV mk8_hud_NZCV
#define GATE_SP mk8_hud_GATE_SP
#define main_base mk8_hud_main_base
#include "../mods/ctgp/mk8_hud.c"
#undef NZCV
#undef GATE_SP
#undef main_base
#undef LOG
#include "../mods/dbfz/dbfz_aspect.c"
#undef LOG
#endif
