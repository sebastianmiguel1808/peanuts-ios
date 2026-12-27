# Corrige todo 02 — Coherencia sparse `vpool` + shim `gpb`

Fecha: 2026-12-27. Frente: (2) coherencia sparse y (3) shim. No se tocó
Swift, packer, workflow ni `DM_*`; no se subió nada ni se regeneró
`ci-repo/`.

## Veredicto

- **Sparse: implementado** con el mecanismo de nxnative (`vm_remap` +
  runs + shadow), no con una invención. Harness Linux ASan/UBSan verde:
  83 comprobaciones, 0 fallos, 20/20 ejecuciones.
- **Shim: implementado**: `exec_rest`/`sub_index` reales,
  `mdi_n`/`mdi_stride` recomponiendo `OP_MULTI_DRAW`, y
  `tex_write_region` con staging directo antes de escribir el guest.
  Harness Linux ASan/UBSan verde: 24 comprobaciones (esperas on) y 20
  (esperas off), 0 fallos.
- **No probado en CI ni en dispositivo.** `vm_remap`, Metal y
  LiveContainer no existen en Linux; abajo va el test exacto pendiente.
  Nada de esto se presenta como verificado en iPhone.

## Diagnóstico (contra upstream/original)

### Sparse

El `nvn_vpool.c` anterior reservaba un rango inaccesible y guardaba
mappings en una tabla de páginas de 4 KiB, sin aliasing: un buffer GPU
ligado a una dirección virtual sparse no resolvía a memoria física, y
`nvn_shadow_*` respondía verazmente que no había copias shadow
(auditoría 100 pasadas, pasada 70). La reserva podía llegar a 64 GiB,
riesgo en LiveContainer. El backend Metal ya esperaba la API real de
nxnative (`nvn_shadow_sync/arm/arm_gml/writeback/trim/active/gen/
stats/pending`, `nvn_sparse_shadow_gen/notes/since`, runs por
`mtl_pool_replace`, `mtl_sparse_alias_delta`, fences), y `nvn_dirty.h`
ya traía el dirty tracking necesario. Faltaba solo el mecanismo.

### Shim

- `gpb_exec_rest`/`gpb_sub_index` eran no-op: el replay Metal no recibía
  lookahead entre handles (en nxnative su cola llama
  `mtl_exec_rest(NULL,0)` y en Peanuts/Vulkan también eran no-op, así
  que aquí se implementa mejor que en ambos originales sin cambiar
  semántica).
- `p_draw`/`p_draw_idx` de Peanuts llevan `mdi_n`/`mdi_stride` en los
  últimos 4 bytes, donde nxnative tiene `pad`: la copia verbatim los
  perdía. El recorder de Peanuts expande el multi-draw
  indirect-count en `mdi_n` records (tope 1024); nxnative, con
  `max > 1024`, emite un `OP_MULTI_DRAW` y su `draw_multi` enmascara
  el rango entero en GPU.
- `gpb_tex_write_region` solo marcaba CPU-written tras escribir el
  guest: re-subida completa. `mtl_tex_write_subregion` existía sin
  usar; nxnative intenta staging **antes** de escribir el guest,
  porque escribirlo antes ensucia las páginas que el staging chequea.

## Implementación sparse

`engine/peanuts/gfx/nvn/nvn_vpool.c` se sustituyó por una adaptación
del mecanismo de `upstream/nxnative/dm/gfx/nvn/hle_nvn.c` (tramos
4503–5434 y 5956–6344), ~1529 líneas:

- Mapping alineado a página host: `vm_remap` de las páginas físicas
  sobre la reserva; CPU y GPU ven los mismos bytes (zero-copy); run
  registrado en Metal con `mtl_pool_replace`; un buffer ligado a la
  dirección virtual resuelve a memoria física.
- Mapping de 4 KiB con fuente física desalineada bajo página host de
  16 KiB: copia shadow por run dentro de la reserva, también
  registrada como run. `nvn_shadow_sync` sincroniza CPU→shadow al
  reproducir la sumisión (dirty tracking por faults);
  `nvn_shadow_arm`/`arm_gml` arman snapshots perezosos por página
  host; `nvn_shadow_writeback` escribe GPU→físico al completar por un
  alias RW `vm_remap`; los snapshots evitan pisar escrituras CPU/GPU
  concurrentes en la misma página host; `nvn_shadow_trim` reclama
  snapshots completados. Estadísticas, generaciones y notas shadow
  reales (invalidación de texturas).
- Runs ordenados, disjuntos, partidos por segmentos de 4 MiB;
  `mtl_sparse_alias_delta` mantiene la visibilidad de alias.
- Unmap: la tabla dice «sin mapear» al instante (texturas leen cero);
  las páginas reales se conservan hasta que completa el trabajo que
  puede usarlas (`vunmap_defer`) y luego pasan a `PROT_NONE`.
  Remapear sobre páginas vivas espera primero a la GPU (`mtl_finish`),
  como upstream.
- Reserva en iPhone: máximo 1 GiB (como upstream), no 64 GiB. Un pool
  virtual mayor mapea dentro de la reserva con alias/shadow; mappings
  más allá quedan solo en tabla de páginas (se leen por
  `nvn_sparse_copy/pages`, la GPU no los direcciona directo) y se
  registra una vez. Es la limitación declarada de upstream, conservada.
- Primer mapping: si mapea todo el pool desde 0 y ninguna dirección de
  la reserva salió del host, alias directo (`vmode=1`); si una
  textura/buffer/evento/command memory/dirección ya tomó la reserva
  (`vpool_taken`), el pool queda sparse y la base no se mueve.
- Requests desalineados adyacentes del mismo pool físico se agrupan
  (batch shadow). Pool `PHYSICAL | CPU_NO_ACCESS` desalineado se
  respalda en almacenamiento alineado a página host para permitir
  `vm_remap` zero-copy sin shadow.

Adaptaciones deliberadas respecto a upstream, y solo estas:

1. `os_unfair_lock` → `pthread_mutex_t` (condición de `trylock`
   invertida donde tocaba).
2. `getpagesize()` → `vp_host_page()`; el harness define
   `VPOOL_HOST_PAGE=16384` para simular página host de 16 KiB.
3. Los dos sitios `vm_remap` abstraídos (`vp_alias_fixed/anywhere`):
   en Apple, `vm_remap(..., copy=FALSE, VM_INHERIT_NONE)` clásico vía
   `plat.h` (en iOS no hay `mach_vm_*`); en el harness Linux, memoria
   física respaldada por `memfd` y alias `mmap(MAP_SHARED)` del mismo
   archivo — escribir por una dirección se ve en la otra. Sin Apple
   ni harness, el alias devuelve fallo veraz.
4. Funciones `mtl_*` weak y protegidas: sin backend Metal no se
   registra nada y los fences leen 0. No se finge finalización GPU.
5. Se mantuvo el censo Peanuts en `MapVirtual` (`pc_use`, `shp_bind`)
   y el `vpool_at` seguro de Peanuts (busca por dirección entre pools
   vivos; no confía en `pool->vp` de un pool que el juego pudo
   finalizar y reutilizar).
6. APIs solo-Peanuts conservadas (`nvn_sparse_has/run/runs/any`),
   devolviendo la memoria efectiva shadow donde aplica.
7. La reserva se alinea a página host también en pools pequeños
   (`mmap` no lo garantiza en todas partes; en iOS es inocuo). Esto
   salió de una flakiness real del harness: base de reserva a 4 KiB
   hacía que un mapping alineado cayera a «solo tabla» y la lectura
   directa segfaultara.
8. `vpool_reserve`/`vpool_release` sin `static` (declaradas en
   `nvn_internal.h`; lo cazó el syntax-check con stubs Darwin).

Cableado `vpool_taken`/`vshadow_drop_phys`/reback:
`nvn_internal.h` (declaraciones), `nvn_pool.c` (reback de pools
físicos CPU-no-access desalineados, `vshadow_drop_phys` al finalizar,
`taken` en `GetBufferAddress`/`BufferInitialize`/`BufferGetAddress`),
`nvn_texture.c` (`TextureInitialize`/`GetTextureAddress`),
`nvn_sync.c` (`EventInitialize`), `nvn_cmdmem.c`
(`AddCommandMemory`).

## Implementación shim

`engine/apple/gpb/gpb_metal_shim.c`:

- **`mdi_n`/`mdi_stride`**: si un `OP_DRAW`/`OP_DRAW_IDX` abre una
  serie contigua completa y exacta de multi-draw expandido (mismo
  op/tamaño/prim/itype/ibuf/cnt, `mdi_i` secuencial,
  `ind = base + i*stride`), se emite un único `OP_MULTI_DRAW` (55) de
  nxnative con `ind/cnt/ibuf/stride/max/prim/itype` (`itype=-1` en
  arrays) y se saltan los records expandidos. Si no colapsa (serie
  partida, `stride=0`, record suelto), viaja suelto con los últimos
  4 bytes a cero — el `pad` de nxnative — en vez de filtrar
  `mdi_n|stride<<16`.
- **`sub_index`/`exec_rest`**: `gpb_sub_index` traduce todos los
  handles de la sumisión por adelantado, en orden, a piezas (seguro:
  entre `sub_index` y los `gpb_exec` no corre código del juego).
  `gpb_exec_rest` valida que el sufijo anunciado casa con el índice;
  `gpb_exec` valida la posición. Al reproducir, antes de cada pieza
  se llama `mtl_exec_rest` con los buffers **traducidos** que la
  siguen en esa misma reproducción, y `NULL,0` al final. No se entrega
  lookahead a trabajo aparcado tras una espera: no es lo que sigue en
  orden de reproducción. Con esperas desactivadas (interruptor
  existente, solo leído) la reproducción inmediata usa el mismo
  lookahead entre piezas/handles. Discrepancias de índice se registran
  con `hueco(...)` y no rompen la sumisión.
- **`tex_write_region` con staging**: firma `int` en `nvn_obj.h`
  (1 = staged, 0 = el llamante escribe guest). El shim obtiene
  `bw/bh/bpb` de `nvn_fmt_bpb`, llama `mtl_tex_write_subregion`
  (weak) y, si staged, marca solo `mtl_tex_storage_cpu_written`
  (marcar cpu_written re-subiría entero), como upstream.
  `nvn_texture.c:write_texels` intenta staging **antes** de
  `write_region_bl`, también en 3D (el staging rechaza lo no
  soportado); si devuelve 0 sigue el camino guest y marca
  `gpb_tex_cpu_written`. El camino lineal no usa staging.

## Verificación

### Harness sparse — `audit/corrige-todo/prueba-sparse.c`

Incluye el `nvn_vpool.c` real con `TARGET_OS_IPHONE=1`,
`VPOOL_TEST_ALIAS=1`, `VPOOL_HOST_PAGE=16384`, memoria física por
`memfd`, dirty tracker doble con faults reales (`mprotect` +
`SIGSEGV`) y dobles `mtl_*` que registran runs/fences. Comprueba,
entre otras: alias alineado CPU↔virtual, run registrado, map entero
con/sin `taken`, shadow desalineado (sync por fault, arm, escritura
GPU + CPU concurrente en la misma página, writeback sin pisar CPU ni
GPU, palabra de evento, notas, tile state, trim), batch adyacente,
unmap diferido (tabla en cero, páginas vivas hasta completar el
fence, luego `---` en `/proc/self/maps`), remap sobre páginas vivas
llamando `mtl_finish`, pool de 64 GiB con map a 32 GiB solo-tabla,
request con `voff` de 4 KiB solo-tabla, `nvn_buffer_write_ranges`,
`vshadow_drop_phys`, `vpool_release` dejando cero pools/shadow.

```sh
cc -Wall -Wextra -Werror -Wno-address -Wno-misleading-indentation \
   -Wno-missing-field-initializers -g -fsanitize=address,undefined \
   audit/corrige-todo/prueba-sparse.c -o /tmp/prueba-sparse
ASAN_OPTIONS=handle_segv=0 /tmp/prueba-sparse
# prueba-sparse: 83 comprobaciones, 0 fallos  (20/20 ejecuciones)
```

`-Wno-address`: los dobles `mtl_*` fuertes viven en la misma TU y GCC
ve que el chequeo weak nunca es NULL; en el build real están en otra
TU. `handle_segv=0`: el handler del dirty tracker doble debe ser el
nuestro.

### Harness shim — `audit/corrige-todo/prueba-shim.c` (+ `mock/nvn_obj.h`)

Compila `gpb_metal_shim.c` + `gpb_esperas.c` reales con dobles `mtl_*`
que registran buffers reproducidos y cada `mtl_exec_rest` (snapshot
del primer op de cada buffer de lookahead en el momento de la
llamada). El doble `mtl_exec` escribe la palabra de
`OP_SIGNAL_EVENT` como el replay real. Comprueba: colapso mdi arrays
e indexed con campos exactos, serie incompleta y `stride=0` sin
colapsar y pad a cero, `BIND_TEX1` sin doble base, DLSS/PATCH
renumerados, lookahead traducido cruzando handles, consumidor
aparcado por WAIT sin lookahead a otra sumisión y liberado por la
señal del productor, `tex_write_region` staged/no-staged/formato
desconocido con `bw/bh/bpb` y marcas correctas.

```sh
cc -Wall -Wextra -Werror -Wno-address -g \
   -fsanitize=address,undefined -Iaudit/corrige-todo/mock \
   -Iengine/apple/gpb audit/corrige-todo/prueba-shim.c \
   -o /tmp/prueba-shim -lpthread
/tmp/prueba-shim on                  # 24 comprobaciones, 0 fallos
DM_GPB_ESPERAS=0 /tmp/prueba-shim off  # 20 comprobaciones, 0 fallos
```

### Syntax-check de TU reales

Con stubs Darwin mínimos en `/tmp` (`TargetConditionals`, `mach/mach.h`,
`ucontext`) y `-D__APPLE__ -D__aarch64__`, clang
`-fsyntax-only -Wall` limpio en `nvn_pool.c`, `nvn_texture.c`,
`nvn_sync.c`, `nvn_vpool.c` y `gpb_metal_shim.c` (este último también
con headers reales sin stubs). `nvn_cmdmem.c` solo falla en el stub de
`ucontext` (código preexistente, no la línea `vpool_taken` añadida).
Esto no sustituye la compilación con SDK Apple en CI.

## Limitaciones declaradas (sin fingir)

- Mapping más allá de la reserva de 1 GiB: solo tabla de páginas;
  legible por copia, la GPU no lo direcciona directo (upstream igual).
- Request con `voff`/tamaño no alineado a página host y no
  shadowable: solo tabla de páginas.
- `nvn_host_readable` más allá de toda reserva devuelve 1 (semántica
  upstream exacta, documentada en el harness).
- Sin backend Metal, los runs no se registran y los fences leen 0;
  las páginas diferidas se conservan más tiempo, no se finge GPU.
- `vm_remap` en iOS/LiveContainer, el blit de staging y el
  enmascarado `draw_multi` no se han ejecutado: exigen CI/dispositivo.

## Test exacto pendiente (CI + LiveContainer)

1. CI macOS/iOS compila y enlaza el motor entero con el nuevo
   `nvn_vpool.c`, el shim y el caller de textura.
2. En iPhone, siempre en LiveContainer:
   - Juego con sparse virtual pool alineado (p. ej. Monster Hunter
     Rise u Octopath Traveler si están): logs de sparse/runs, sin
     `[RED] virtual pool remap... failed`, texturas/buffers sparse
     coherentes tras escritura GPU y lectura CPU.
   - Caso con mapping físico desalineado de 4 KiB: log
     `kept as a per-run shadow copy`, sync/writeback sin corrupción
     visual, escritura GPU a rango shadow visible luego en memoria
     física/evento.
   - Multi-draw indirect-count: escena completa, sin draws de más ni
     de menos.
   - `WriteTexels` por regiones repetido: sin re-subida completa
     observable si el parche se stagea; contenido correcto tras el
     blit y tras un re-upload.
   - Sumisión con varios handles y WAIT entre colas: el lookahead no
     cambia resultado visual ni orden productor/consumidor.

## Archivos exactos

Modificados:

- `engine/peanuts/gfx/nvn/nvn_vpool.c` (sustituido)
- `engine/peanuts/gfx/nvn/nvn_internal.h`
- `engine/peanuts/gfx/nvn/nvn_pool.c`
- `engine/peanuts/gfx/nvn/nvn_texture.c`
- `engine/peanuts/gfx/nvn/nvn_sync.c`
- `engine/peanuts/gfx/nvn/nvn_cmdmem.c`
- `engine/peanuts/gfx/nvn/nvn_obj.h` (firma/comentarios
  `gpb_tex_write_region`, `gpb_sub_index`)
- `engine/apple/gpb/gpb_metal_shim.c`

Creados:

- `audit/corrige-todo/02-sparse-shim.md` (este documento)
- `audit/corrige-todo/prueba-sparse.c`
- `audit/corrige-todo/prueba-shim.c`
- `audit/corrige-todo/mock/nvn_obj.h`
