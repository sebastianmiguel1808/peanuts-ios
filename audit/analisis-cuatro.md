# Análisis cuatro — 100 pasadas de Nora (2026-12-28)

Orden de Sebastián: repetir análisis con Nora + ChatGPT + Claude
+ Gemini; después «Osea 400 pasadas» (100 de cada uno) y Gemini
fuera por su orden. Esta es la parte de Nora: 100 pasadas
numeradas tras analisis-100-paridad.md, sin repetir, errores
corregidos en el árbol, nada subido a GitHub. Cruces de la 2ª
vuelta de Claude (TXM, x18/TLS, 4K/16K, firma/rutas, memoria
LiveContainer, afinidad, alias GPU, GC/unwind, fast-math Metal,
FD, trampolines JIT, FPCR, locale, saves) y de ChatGPT
(-U ocultos, registros Mach-O LiveContainer, CPython+NativeAOT
juntos, vm_remap/shadow/materialización, shim GPU; orden
CI→arranque instrumentado→ABI→runtimes→memoria→packer
sintético→Metal serial/concurrente→segunda sesión).

Detalle: cuatro-ui.md (1-20), cuatro-packer.md (21-40),
cuatro-datos.md (41-60), cuatro-motor.md (61-80),
cuatro-ci.md (81-100).

## Graves corregidos

- **UI (1-20):** decode tolerante en 237 sitios (un tipo cambiado
  o enum desconocido tumbaba todo el estado a .bak/cero), force
  unwraps e índices amiibo que crasheaban/colgaban, botón
  companion muerto con global apagado, persistencia que fingía
  guardado, escritura fuera de carpeta con id `../`, 8
  fileImporter tragando errores, inglés visible traducido,
  localizedDescription crudo en 15 sitios, ForEach duplicados,
  memoria comprobada antes de cargar.
- **Packer/kits (21-40):** PATCHES.TSV pisaba en APFS el
  patches.tsv comprobado; colocación .pnk aplanada reescrita
  espejo de placeForPack; reuse aceptaba .nup solo-base y el
  segundo build perdía actualización/DLC; descarga seguía
  redirecciones a cualquier host; FD por paquete de shaders
  solo cerrado en camino feliz; zip bundle sin CRC/offsets
  32 bits/stale .py; cancelación mataba la etapa siguiente;
  instalar kit por ruta con ventana de cambio; shell movía
  .part viejo sobre caché buena. Locale coma decimal: sin
  hallazgo con evidencia.
- **Datos (41-60):** traversal `../` en borrado de partidas,
  copias atómicas, restauración vacía ya no sustituye la viva,
  migración saves con marca solo al completar, firma mods por
  archivo+manifiesto, trucos etiquetas/dedup, CharInfo sin
  partir UTF-16, amiibo/companion validación e inyección,
  Local TXT paridad RoomTxt y unión finita ≤120 s.
- **Motor (61-80):** sonda JIT: fallo de otro hilo saltaba a su
  sigjmp_buf y el fallo se cacheaba para siempre; FD a 4096
  antes de precarga; UAF argv al reintentar; vm_write/SHA
  truncados a 32 bits; ptrmap giro infinito; queue_drain
  deadlock; espera GL sin fence; tabla señales sin desalojo
  (tras 256 palabras todo aparcaba 200 ms); weak pelado →
  weak_import en shim; HDR antes de capa nunca aplicado;
  caché librerías por puntero ABA. Sin hallazgo con evidencia:
  dirty/alias GPU, formatos Metal, fast-math, present/fences,
  unwind/GC, SSL/LAN.
- **CI/IPA (81-100):** actions y .NET fijados por SHA/versión,
  caché cargo/rustup, re-runs overwrite+attempt, SHA upstream
  coherente en 3 sitios, standard.ttf rompía preparar_ci_repo,
  secretos/prohibidos ampliados, generador exclusión exacta y
  suelo 400, entitlements explícitos y firma con el generado,
  barrido -U completo (9 débiles+57 mtl_*+8 nximport_* todos
  definidos, ningún -U falta), asserts débiles solo definidos,
  5 secciones registro Mach-O con suelos, rpath/embebidos/
  Info.plist/IPA zipfile completa + .sha256.

## Verificación

- Manifiesto regenerado: 3.571 archivos, 102 propios (host_msl.m
  y nvn_deswizzle.c pasan a propios por corrección).
- ci-repo regenerado: 206 archivos, 9,31 MiB.
- Simulación desde ci-repo: reunir 3.469 upstream + 102 propios,
  --check OK, diff -qr engine vacío (SIM_OK).
- Local: py_compile, cargo test kits 24/24, sintéticos
  packer/FD, harness motor HARNESS_OK, YAML/bash -n workflow.
- Swift/ObjC sin compilar en esta VM: CI y iPhone deciden.

## Pendiente declarado (no fingido)

- CI + prueba iPhone/LiveContainer: JIT/TXM arena real,
  coherencia GPU por alias, jetsam/entitlements tras refirma,
  BC/D24S8/geometry, segunda sesión sin _exit.
- SHA-256 tarball CPython y versión xcodegen brew sin fijar
  (no inventados); caché NuGet dmsh; escena TV Info.plist.
- UID fijo primer usuario coordinado; ZipPnc.leer en memoria
  (restauración >512 MiB limitada); anuncio Local sin
  reanuncio periódico; errores vendor pnk en inglés a UI.
- Pendientes anteriores: skins .pnc, CRT/pop-ups sin lector
  Metal, Mii 3D, recetas mod kit, 453 DM_* declarados.
