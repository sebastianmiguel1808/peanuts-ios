/*
 * Prueba Linux de la coherencia sparse vpool (corrige-todo 02):
 * compila engine/peanuts/gfx/nvn/nvn_vpool.c tal cual, con la página
 * host simulada a 16 KiB (VPOOL_HOST_PAGE), el alias vm_remap sustituido
 * por mmap MAP_SHARED del mismo memfd que respalda la memoria física
 * (VPOOL_TEST_ALIAS: escribir por una dirección se ve en la otra, la
 * misma coherencia que vm_remap), el dirty tracker por fault real
 * (mprotect RO + SIGSEGV) y dobles de mtl_* que registran runs/fences.
 * Lo que NO prueba: vm_remap/Metal en el iPhone (test exacto en el .md).
 *
 *   cc -Wall -Wextra -Werror -Wno-address -Wno-misleading-indentation \
 *      -Wno-missing-field-initializers -g -fsanitize=address,undefined \
 *      audit/corrige-todo/prueba-sparse.c -o /tmp/prueba-sparse
 * (-Wno-address: los dobles mtl_* fuertes viven en esta TU y GCC ve que
 *  el chequeo weak nunca es NULL; en el build real mtl_* es otra TU.
 *  Los otros dos: estilo upstream, sin tocar.)
 *   ASAN_OPTIONS=handle_segv=0 /tmp/prueba-sparse
 * (handle_segv=0: el handler de faults del dirty tracker es el nuestro)
 */
#define _GNU_SOURCE
#define TARGET_OS_IPHONE 1
#define VPOOL_TEST_ALIAS 1
#define VPOOL_HOST_PAGE 16384
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include <pthread.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#include <sys/mman.h>

/* ---- entorno mínimo que nvn_vpool.c espera de nvn_internal.h ---- */
#define NVN_INTERNAL_H   /* el include de nvn_vpool.c queda vacío */
typedef int NVNboolean;
typedef struct NVNmemoryPool NVNmemoryPool;
typedef struct NVNmappingRequest NVNmappingRequest;
struct vpool;
typedef struct { uint32_t magic, flags; uint8_t *mem; uint64_t size; struct vpool *vp; int vmode; uint8_t asked, addr_whole, has_buf; } pool_t;
#define NVN(name, ret, ...) ret h_##name(__VA_ARGS__)
#define LOG(...) do { fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } while (0)
#define DM_GAME_APP_POOL (256ull << 20)
enum { NVN_MEMORY_POOL_FLAGS_CPU_NO_ACCESS = 0x1, NVN_MEMORY_POOL_FLAGS_PHYSICAL = 0x100,
       NVN_MEMORY_POOL_FLAGS_VIRTUAL = 0x200 };
enum { SHK_MAP };
static void die(const char *fmt, ...) __attribute__((noreturn, format(printf, 1, 2)));
static void die(const char *fmt, ...) { (void)fmt; fprintf(stderr, "die\n"); abort(); }
static void pc_use(const pool_t *p, int kind, int64_t off, uint64_t n) { (void)p; (void)kind; (void)off; (void)n; }
static void shp_bind(int k, uint64_t a, uint64_t n) { (void)k; (void)a; (void)n; }

/* ---- dirty tracker doble: protección RO real, fault = escritura CPU ---- */
static _Atomic uint64_t d_now = 1, d_shadow_writes, d_sparse_writes, d_adds, d_protect_calls;
static struct { uintptr_t lo, hi; } d_ranges[256]; static int d_nranges;
static struct { uintptr_t page; uint64_t gen; } d_written[65536]; static int d_nwritten;
static void d_record(uintptr_t addr, uint64_t len) {
    uint64_t gen = atomic_fetch_add(&d_now, 1) + 1;
    for (uintptr_t p = addr & ~0xfffull; p < addr + len; p += 0x1000) {
        int i; for (i = 0; i < d_nwritten; i++) if (d_written[i].page == p) break;
        if (i == d_nwritten && d_nwritten < 65536) d_nwritten++;
        if (i < 65536) d_written[i] = (typeof(d_written[0])){p, gen};
    }
}
static void d_fault(int sig, siginfo_t *si, void *uc) {
    (void)sig; (void)uc;
    uintptr_t a = (uintptr_t)si->si_addr;
    for (int i = 0; i < d_nranges; i++)
        if (a >= d_ranges[i].lo && a < d_ranges[i].hi) {
            d_record(a, 1);
            atomic_fetch_add(&d_shadow_writes, 1);
            atomic_fetch_add(&d_sparse_writes, 1);
            mprotect((void *)(a & ~0xfffull), 0x1000, PROT_READ | PROT_WRITE);
            return;
        }
    signal(SIGSEGV, SIG_DFL); raise(SIGSEGV);
}
static void nvn_dirty_add_range(const void *mem, size_t size) {
    d_ranges[d_nranges++] = (typeof(d_ranges[0])){(uintptr_t)mem, (uintptr_t)mem + size};
    atomic_fetch_add(&d_adds, 1);
}
static const void *nvn_dirty_span(const void *addr, size_t len) {
    for (int i = 0; i < d_nranges; i++)
        if ((uintptr_t)addr >= d_ranges[i].lo && (uintptr_t)addr + len <= d_ranges[i].hi) return &d_ranges[i];
    return NULL;
}
static int nvn_dirty_tracked(const void *addr, size_t len) { return nvn_dirty_span(addr, len) != NULL; }
static int d_since(const void *addr, size_t len, uint64_t stamp) {
    uintptr_t lo = (uintptr_t)addr, hi = lo + len;
    for (int i = 0; i < d_nwritten; i++)
        if (d_written[i].gen > stamp && d_written[i].page < hi && d_written[i].page + 0x1000 > lo) return 1;
    return 0;
}
static int nvn_dirty_since(const void *addr, size_t len, uint64_t stamp) { return d_since(addr, len, stamp); }
static int nvn_dirty_since_span(const void *span, const void *addr, size_t len, uint64_t stamp) {
    (void)span; return d_since(addr, len, stamp);
}
static int nvn_dirty_since_cached(const void **span, const void *addr, size_t len, uint64_t stamp) {
    if (!*span) *span = nvn_dirty_span(addr, len);
    return d_since(addr, len, stamp);
}
static void d_protect(const void *addr, size_t len) {
    atomic_fetch_add(&d_protect_calls, 1);
    uintptr_t lo = (uintptr_t)addr & ~0xfffull, hi = ((uintptr_t)addr + len + 0xfff) & ~0xfffull;
    /* solo páginas dentro de un rango registrado (las hermanas ajenas no se tocan) */
    for (uintptr_t p = lo; p < hi; p += 0x1000)
        for (int i = 0; i < d_nranges; i++)
            if (p >= d_ranges[i].lo && p < d_ranges[i].hi) mprotect((void *)p, 0x1000, PROT_READ);
}
__attribute__((unused)) static void nvn_dirty_protect(const void *a, size_t n) { d_protect(a, n); }
static void nvn_dirty_protect_sparse(const void *a, size_t n) { d_protect(a, n); }
static void nvn_dirty_protect_shadow(const void *a, size_t n) { d_protect(a, n); }
static uint64_t nvn_dirty_now(void) { return atomic_load(&d_now); }
static void nvn_dirty_touch(void) { atomic_fetch_add(&d_now, 1); }
static void nvn_dirty_note_sparse_write(void) { atomic_fetch_add(&d_sparse_writes, 1); atomic_fetch_add(&d_now, 1); }
static uint64_t nvn_dirty_shadow_writes(void) { return atomic_load(&d_shadow_writes); }
__attribute__((unused)) static uint64_t nvn_dirty_sparse_writes(void) { return atomic_load(&d_sparse_writes); }
static uint64_t nvn_dirty_adds(void) { return atomic_load(&d_adds); }
static void nvn_dirty_gpu_written(uintptr_t addr, size_t len) { d_record(addr, len); }

/* ---- dobles mtl_*: runs registrados y fences controlables ---- */
static struct { const void *base; uint64_t size; } m_runs[512]; static int m_nruns;
static int m_finish_calls, m_alias_delta, m_drop_range_calls, m_addressed_calls, m_unaddress_calls;
static uint64_t m_completed, m_last, m_active;
void mtl_pool_del(const void *mem) {
    for (int i = 0; i < m_nruns; i++) if (m_runs[i].base == mem) { m_runs[i] = m_runs[--m_nruns]; return; }
}
void mtl_pool_replace(const void *const *del, int ndel, const void *const *add, const uint64_t *size, int nadd) {
    for (int i = 0; i < ndel; i++) mtl_pool_del(del[i]);
    for (int i = 0; i < nadd; i++) m_runs[m_nruns++] = (typeof(m_runs[0])){add[i], size[i]};
}
void mtl_pool_unaddress(const void *p, uint64_t n) { (void)p; (void)n; m_unaddress_calls++; }
void mtl_pool_addressed(const void *p, uint64_t n) { (void)p; (void)n; m_addressed_calls++; }
void mtl_vbuf_drop_range(const void *p, uint64_t n) { (void)p; (void)n; m_drop_range_calls++; }
void mtl_sparse_alias_delta(int d) { m_alias_delta += d; }
void mtl_alias_drop_range(const void *p, const void *b, uint64_t o, uint64_t n) { (void)p; (void)b; (void)o; (void)n; }
void mtl_finish(void) { m_finish_calls++; m_completed = m_last; }
void mtl_gpu_write_wait_fence(uint64_t f) { if (f > m_completed) m_completed = f; }
uint64_t mtl_completed_fence(void) { return m_completed; }
uint64_t mtl_last_fence(void) { return m_last; }
uint64_t mtl_active_fence(void) { return m_active; }
uint64_t mtl_gpu_write_fence_since(uint64_t lo, uint64_t n, uint64_t s) { (void)lo; (void)n; (void)s; return 0; }
static int m_run_has(const void *base, uint64_t size) {
    for (int i = 0; i < m_nruns; i++) if (m_runs[i].base == base && m_runs[i].size == size) return 1;
    return 0;
}

#include "../../engine/peanuts/gfx/nvn/nvn_vpool.c"

/* ---- utilidades de la prueba ---- */
static int checks, failed;
#define CHECK(label, c) do { checks++; if (!(c)) { failed++; fprintf(stderr, "FAIL: %s (línea %d)\n", label, __LINE__); } } while (0)
#define PG 16384ull
static uint8_t *phys_new(pool_t *p, uint64_t size, uint32_t flags) {
    int fd = memfd_create("phys", 0);
    if (fd < 0 || ftruncate(fd, (off_t)(size + PG)))   /* +PG: la base alineada puede desplazar hasta PG */ { perror("memfd"); exit(2); }
    /* en iOS mmap devuelve base alineada a la página host (16 KiB); en Linux a 4 KiB: se alinea a mano */
    uint8_t *raw = mmap(NULL, size + PG, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (raw == MAP_FAILED) { perror("mmap phys"); exit(2); }
    uint8_t *mem = (uint8_t *)(((uintptr_t)raw + PG - 1) & ~(uintptr_t)(PG - 1));
    if (!vp_test_alias_register(mem, size, fd, (uint64_t)(mem - raw))) { fprintf(stderr, "alias register\n"); exit(2); }
    memset(p, 0, sizeof *p); p->flags = flags; p->mem = mem; p->size = size;
    nvn_dirty_add_range(mem, size);
    return mem;
}
static uint8_t *virt_new(pool_t *p, uint64_t size) {
    memset(p, 0, sizeof *p); p->flags = NVN_MEMORY_POOL_FLAGS_VIRTUAL; p->size = size;
    uint8_t *base = vpool_reserve(p);
    if (!base) { fprintf(stderr, "vpool_reserve falló\n"); exit(2); }
    p->mem = base;
    return base;
}
static int map1(pool_t *v, pool_t *ph, int64_t poff, int64_t voff, uint64_t size) {
    map_req r = {(NVNmemoryPool *)ph, poff, voff, size, 0, 0};
    return h_nvnMemoryPoolMapVirtual((NVNmemoryPool *)v, 1, (const NVNmappingRequest *)&r);
}
static int maps_perms(const void *addr, char out[5]) {   /* permisos de /proc/self/maps para addr */
    FILE *f = fopen("/proc/self/maps", "r"); char line[512]; uintptr_t a = (uintptr_t)addr; int found = 0;
    while (fgets(line, sizeof line, f)) {
        unsigned long lo, hi; char perms[5] = {0};
        if (sscanf(line, "%lx-%lx %4s", &lo, &hi, perms) == 3 && a >= lo && a < hi) { memcpy(out, perms, 5); found = 1; break; }
    }
    fclose(f); return found;
}

static uint64_t noted[8][2]; static int nnoted;
static void note_fn(uint64_t a, uint64_t n) { noted[nnoted][0] = a; noted[nnoted][1] = n; nnoted++; }
int main(void) {
    struct sigaction sa = {0}; sa.sa_sigaction = d_fault; sa.sa_flags = SA_SIGINFO;
    sigaction(SIGSEGV, &sa, NULL);
    m_completed = m_last = m_active = 0;

    /* 1. Alias alineado: coherencia CPU<->GPU y run registrado */
    pool_t phys1, virt1;
    uint8_t *pm1 = phys_new(&phys1, 4 * PG, NVN_MEMORY_POOL_FLAGS_PHYSICAL);
    memset(pm1, 0x11, 4 * PG);
    uint8_t *vb1 = virt_new(&virt1, 16u << 20);
    CHECK("virt pequeño empieza en modo 0", virt1.vmode == 0);
    CHECK("map parcial alineado", map1(&virt1, &phys1, 0, PG, 2 * PG));
    CHECK("primer map parcial -> sparse", virt1.vmode == 2);
    CHECK("virt lee lo físico", vb1[PG] == 0x11 && vb1[PG + 2 * PG - 1] == 0x11);
    pm1[5] = 0x22; CHECK("escritura CPU física visible en virt", vb1[PG + 5] == 0x22);
    vb1[PG + 9] = 0x33; CHECK("escritura GPU (virt) visible en físico", pm1[9] == 0x33);
    CHECK("run registrado en Metal", m_run_has(vb1 + PG, 2 * PG));
    CHECK("alias_delta=1", m_alias_delta == 1);
    CHECK("host_readable mapeado", nvn_host_readable((uint64_t)(uintptr_t)(vb1 + PG), PG));
    CHECK("host_readable sin mapear = 0", !nvn_host_readable((uint64_t)(uintptr_t)vb1, PG));
    CHECK("vpool_unmapped sin mapear", nvn_vpool_unmapped((uint64_t)(uintptr_t)vb1));
    CHECK("vpool_unmapped mapeado = 0", !nvn_vpool_unmapped((uint64_t)(uintptr_t)(vb1 + PG)));
    uint8_t buf[8192]; memset(buf, 0xee, sizeof buf);
    CHECK("sparse_copy mapeado sin miss", nvn_sparse_copy(&virt1, buf, (uint64_t)(uintptr_t)(vb1 + PG), sizeof buf) == 0 && buf[5] == 0x22);
    CHECK("sparse_copy sin mapear = ceros+miss", nvn_sparse_copy(&virt1, buf, (uint64_t)(uintptr_t)vb1, 4096) == 4096 && buf[0] == 0);
    uint64_t run_phys = 0;
    CHECK("sparse_run contiguo", nvn_sparse_run((uint64_t)(uintptr_t)(vb1 + PG + 100), PG, &run_phys) == PG && run_phys == (uint64_t)(uintptr_t)(pm1 + 100));
    uint64_t vlo[8], vhi[8], plo[8];
    int nr = nvn_sparse_runs(vlo, vhi, plo, 8);
    CHECK("sparse_runs", nr >= 1 && vlo[0] == (uint64_t)(uintptr_t)(vb1 + PG) && plo[0] == (uint64_t)(uintptr_t)pm1);
    CHECK("backing_span alineado = físico", nvn_sparse_backing_span((uint64_t)(uintptr_t)(vb1 + PG), PG) == (uint64_t)(uintptr_t)pm1);
    CHECK("sparse_alias solapa", nvn_sparse_alias((uint64_t)(uintptr_t)vb1, (uint64_t)(uintptr_t)vb1 + PG));
    CHECK("sparse_read_alias físico", nvn_sparse_read_alias((uint64_t)(uintptr_t)pm1, (uint64_t)(uintptr_t)pm1 + PG));
    CHECK("sparse_any mapeado", nvn_sparse_any(&virt1, (uint64_t)(uintptr_t)(vb1 + PG), PG));
    CHECK("sparse_any sin mapear = 0", !nvn_sparse_any(&virt1, (uint64_t)(uintptr_t)vb1, PG));
    uint64_t seen = 0; uint64_t notes[16][2];
    CHECK("sparse_notes tras map", nvn_sparse_notes(&seen, notes, 16) >= 1);

    /* 2. Pool entero: alias sin taken; sparse con taken */
    pool_t phys2, virt2;
    uint8_t *pm2 = phys_new(&phys2, 2 * PG, NVN_MEMORY_POOL_FLAGS_PHYSICAL);
    memset(pm2, 0x44, 2 * PG);
    virt_new(&virt2, 2 * PG);
    CHECK("map entero", map1(&virt2, &phys2, 0, 0, 2 * PG));
    CHECK("map entero sin taken -> alias (vmode 1, mem=físico)", virt2.vmode == 1 && virt2.mem == pm2 && !virt2.vp);
    pool_t virt3; uint8_t *vb3 = virt_new(&virt3, 2 * PG);
    vpool_taken(&virt3);
    CHECK("map entero con taken", map1(&virt3, &phys2, 0, 0, 2 * PG));
    CHECK("map entero con taken -> sparse, base no se mueve", virt3.vmode == 2 && virt3.mem == vb3 && vb3[0] == 0x44);
    vb3[7] = 0x55; CHECK("taken: escritura virt llega a físico", pm2[7] == 0x55);
    vpool_release(&virt3);

    /* 3. Shadow: físico desalineado 4 KiB bajo página host 16 KiB */
    pool_t phys4, virt4;
    uint8_t *raw4 = phys_new(&phys4, 8 * PG, NVN_MEMORY_POOL_FLAGS_PHYSICAL);
    phys4.mem = raw4 + 0x1000; phys4.size = 3 * PG;
    memset(phys4.mem, 0x66, 3 * PG);
    uint8_t *vb4 = virt_new(&virt4, 16u << 20);
    uint64_t shb = 0, shs = 0;
    CHECK("map desalineado", map1(&virt4, &phys4, 0, 4 * PG, 3 * PG));
    nvn_shadow_stats(&shb, &shs);
    CHECK("shadow activo con bytes exactos", nvn_shadow_active() && shb == 3 * PG && shs == 0);
    CHECK("shadow inicializado desde físico", vb4[4 * PG] == 0x66 && vb4[4 * PG + 3 * PG - 1] == 0x66);
    CHECK("run shadow registrado", m_run_has(vb4 + 4 * PG, 3 * PG));
    CHECK("backing_span shadow = 0", nvn_sparse_backing_span((uint64_t)(uintptr_t)(vb4 + 4 * PG), PG) == 0);
    uint64_t stamp0 = nvn_dirty_now(), gen0 = nvn_sparse_gen();
    phys4.mem[128] = 0x77;   /* fault: dirty tracker lo registra */
    CHECK("shadow_pending tras escritura CPU", nvn_shadow_pending());
    uint64_t prot_before = atomic_load(&d_protect_calls);
    nvn_shadow_sync();
    CHECK("sync CPU->shadow", vb4[4 * PG + 128] == 0x77);
    CHECK("sync re-protege la fuente", atomic_load(&d_protect_calls) > prot_before);
    nvn_shadow_stats(&shb, &shs);
    CHECK("sync solo-CPU no asigna snapshots", shs == 0);
    CHECK("sparse_since ve la escritura", nvn_sparse_since(&virt4, (uint64_t)(uintptr_t)(vb4 + 4 * PG), 3 * PG, gen0, stamp0));
    /* GPU escribe el shadow; CPU escribe otro offset de la misma página */
    uint64_t sh_va = (uint64_t)(uintptr_t)(vb4 + 4 * PG);
    nvn_shadow_sub_begin(100, 1);
    CHECK("arm sobre shadow", nvn_shadow_arm(sh_va, 64));
    memset(vb4 + 4 * PG, 0xde, 64);
    phys4.mem[256] = 0x99;
    nvn_shadow_writeback(sh_va, 64);
    CHECK("writeback GPU->físico", phys4.mem[0] == 0xde && phys4.mem[63] == 0xde && phys4.mem[64] == 0x66);
    CHECK("escritura CPU concurrente preservada", phys4.mem[256] == 0x99);
    nvn_shadow_sync();
    CHECK("sync no pisa lo GPU", vb4[4 * PG] == 0xde);
    CHECK("sync trae lo CPU concurrente", vb4[4 * PG + 256] == 0x99);
    /* palabra de evento en shadow */
    CHECK("arm evento", nvn_shadow_arm(sh_va + 512, 4));
    uint32_t word = 0x12345678u; memcpy(vb4 + 4 * PG + 512, &word, 4);
    nvn_shadow_writeback(sh_va + 512, 4);
    uint32_t back = 0; memcpy(&back, phys4.mem + 512, 4);
    CHECK("writeback de palabra de evento", back == word);
    uint64_t shseen = 0; uint64_t shnotes[16][2];
    CHECK("shadow_notes", nvn_sparse_shadow_notes(&shseen, shnotes, 16) >= 1);
    CHECK("shadow_since", nvn_sparse_shadow_since(&virt4, sh_va, 3 * PG, 0));
    CHECK("tile_state mapeado+cambiado", nvn_sparse_tile_state(&virt4, sh_va, 3 * PG, gen0, stamp0) == 3);
    /* trim de snapshots tras completar */
    nvn_shadow_stats(&shb, &shs); CHECK("snapshots asignados tras arm", shs > 0);
    CHECK("trim libera snapshots completados", nvn_shadow_trim(100, 1000, 0) > 0);
    nvn_shadow_stats(&shb, &shs); CHECK("snapshots a cero tras trim", shs == 0);
    nvn_shadow_sub_end();

    /* 4. Batch: dos requests adyacentes desalineados, coherencia en la costura */
    pool_t phys5, virt5;
    uint8_t *raw5 = phys_new(&phys5, 8 * PG, NVN_MEMORY_POOL_FLAGS_PHYSICAL);
    phys5.mem = raw5 + 0x3000; phys5.size = 4 * PG;
    memset(phys5.mem, 0x77, 4 * PG);
    uint8_t *vb5 = virt_new(&virt5, 16u << 20);
    map_req batch[2] = {
        {(NVNmemoryPool *)&phys5, 0, (int64_t)(2 * PG), PG, 0, 0},
        {(NVNmemoryPool *)&phys5, (int64_t)PG, (int64_t)(3 * PG), PG, 0, 0},
    };
    uint64_t shb_before; nvn_shadow_stats(&shb_before, NULL);
    CHECK("map batch desalineado", h_nvnMemoryPoolMapVirtual((NVNmemoryPool *)&virt5, 2, (const NVNmappingRequest *)batch));
    nvn_shadow_stats(&shb, NULL);
    CHECK("batch shadow bytes", shb - shb_before == 2 * PG);
    phys5.mem[PG + 3] = 0x88; nvn_shadow_sync();
    CHECK("batch sync tras la costura", vb5[3 * PG + 3] == 0x88);
    CHECK("arm batch", nvn_shadow_arm((uint64_t)(uintptr_t)(vb5 + 2 * PG), 2 * PG));
    vb5[3 * PG + 10] = 0x99;
    nvn_shadow_writeback((uint64_t)(uintptr_t)(vb5 + 2 * PG), 2 * PG);
    CHECK("batch writeback tras la costura", phys5.mem[PG + 10] == 0x99);

    /* 5. Unmap diferido y remap sobre páginas vivas */
    m_last = 10; m_completed = 0;
    CHECK("unmap alineado", map1(&virt1, NULL, 0, PG, 2 * PG));
    CHECK("tras unmap la tabla dice sin mapear", nvn_vpool_unmapped((uint64_t)(uintptr_t)(vb1 + PG)));
    CHECK("tras unmap sparse_copy = ceros", nvn_sparse_copy(&virt1, buf, (uint64_t)(uintptr_t)(vb1 + PG), 4096) == 4096 && buf[0] == 0);
    CHECK("páginas retenidas hasta completar (aún legibles)", vb1[PG + 5] == 0x22);
    char perms[5] = {0};
    CHECK("perms antes de completar rw", maps_perms(vb1 + PG, perms) && perms[0] == 'r' && perms[1] == 'w');
    m_completed = 11;
    CHECK("map en otro sitio dispara vunmap_run", map1(&virt1, &phys1, 0, 8 * PG, PG));
    memset(perms, 0, sizeof perms);
    CHECK("páginas liberadas = PROT_NONE", maps_perms(vb1 + PG, perms) && perms[0] == '-' && perms[1] == '-');
    /* remap sobre vivo espera a la GPU (mtl_finish) */
    m_last = 20; m_completed = 0; int fin_before = m_finish_calls;
    pool_t phys6; uint8_t *pm6 = phys_new(&phys6, 2 * PG, NVN_MEMORY_POOL_FLAGS_PHYSICAL);
    memset(pm6, 0xaa, 2 * PG);
    CHECK("remap sobre páginas vivas", map1(&virt1, &phys6, 0, 8 * PG, PG));
    CHECK("remap esperó a la GPU", m_finish_calls > fin_before);
    CHECK("remap ve el nuevo físico", vb1[8 * PG] == 0xaa);
    vb1[8 * PG + 1] = 0xbb; CHECK("remap coherente", pm6[1] == 0xbb);

    /* 6. Pool de 64 GiB: reserva 1 GiB, mapeo lejano solo en tabla de páginas */
    pool_t phys7, virt7;
    uint8_t *pm7 = phys_new(&phys7, 2 * PG, NVN_MEMORY_POOL_FLAGS_PHYSICAL);
    memset(pm7, 0xcc, 2 * PG);
    uint8_t *vb7 = virt_new(&virt7, 64ull << 30);
    CHECK("pool gigante sparse desde el inicio", virt7.vmode == 2);
    CHECK("map lejano 32 GiB", map1(&virt7, &phys7, 0, (int64_t)(32ull << 30), PG));
    CHECK("map lejano no crea shadow", (nvn_shadow_stats(&shb, NULL), shb == shb_before + 2 * PG));
    memset(buf, 0, sizeof buf);
    CHECK("sparse_copy lejano lee físico", nvn_sparse_copy(&virt7, buf, (uint64_t)(uintptr_t)vb7 + (32ull << 30), 4096) == 0 && buf[0] == 0xcc);
    CHECK("host_readable más allá de la reserva = 1 (semántica upstream: fuera de toda reserva)", nvn_host_readable((uint64_t)(uintptr_t)vb7 + (32ull << 30), PG));
    const uint8_t *pages[4] = {0};
    CHECK("sparse_pages lejano", nvn_sparse_pages(&virt7, (uint64_t)(uintptr_t)vb7 + (32ull << 30), PG, pages) && pages[0] == pm7);
    CHECK("map bajo en pool gigante aliasa", map1(&virt7, &phys7, (int64_t)PG, 0, PG) && vb7[0] == 0xcc);
    vb7[2] = 0xdd; CHECK("alias bajo coherente", pm7[PG + 2] == 0xdd);
    vpool_release(&virt7);

    /* 7. Request desalineado en voff (4 KiB): solo tabla de páginas, declarado */
    CHECK("map voff 4 KiB", map1(&virt1, &phys1, 0, 0x1000, 0x1000));
    memset(buf, 0, 4096);
    CHECK("voff 4 KiB se lee por tabla", nvn_sparse_copy(&virt1, buf, (uint64_t)(uintptr_t)vb1 + 0x1000, 4096) == 0 && buf[5] == 0x22);
    CHECK("voff 4 KiB no host_readable", !nvn_host_readable((uint64_t)(uintptr_t)vb1 + 0x1000, 4096));

    /* 8. buffer_write_ranges: atribución física y shadow */
    nnoted = 0;
    nvn_buffer_write_ranges((uint64_t)(uintptr_t)(vb1 + 8 * PG), PG, note_fn);
    CHECK("write_ranges alias -> físico", nnoted == 1 && noted[0][0] == (uint64_t)(uintptr_t)pm6 && noted[0][1] == PG);
    nnoted = 0;
    nvn_buffer_write_ranges(sh_va, PG, note_fn);
    CHECK("write_ranges shadow -> VA virtual", nnoted >= 1 && noted[0][0] == sh_va);

    /* 9. Finalize físico suelta shadows; release suelta runs/alias */
    vshadow_drop_phys(phys4.mem, phys4.size);
    nvn_shadow_stats(&shb, NULL);
    CHECK("drop_phys suelta el shadow de phys4", shb == 2 * PG);
    int delta_before = m_alias_delta;
    vpool_release(&virt4); vpool_release(&virt5); vpool_release(&virt1);
    CHECK("release baja alias_delta", m_alias_delta < delta_before);
    CHECK("sin pools sparse al final", !nvn_sparse_has());
    CHECK("shadow a cero al final", !nvn_shadow_active());

    printf("prueba-sparse: %d comprobaciones, %d fallos\n", checks, failed);
    return failed ? 1 : 0;
}
