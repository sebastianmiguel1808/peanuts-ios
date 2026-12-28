# Análisis 100 pasadas — paridad (2026-12-28)

Orden de Sebastián: «analiza todo 100 veces» + «A fondo y busca
cualquier errores y soluciónalo». Tras paridad-original.md y
paridad-original-2.md, sin repetir. Cruces con las 100 pasadas de
Claude (JIT/TXM, ABI/CPU, sparse, señales, Metal, packer,
servicios, CI/dispositivo) y las 100 de ChatGPT
(compilación/enlace/ABI, almacenamiento/packer, sparse/JIT,
Metal/controles/audio, ciclo de vida). Cada error corregido en
el árbol; nada subido a GitHub en esta tanda.

Detalle por frente, 20 pasadas numeradas cada uno:
100p-01-20.md (UI), 100p-21-40.md (packer/kits),
100p-41-60.md (partidas/mods/companion/Local/controles),
100p-61-80.md (motor/host/Metal/sparse/JIT),
100p-81-100.md (CI/IPA/env/persistencia).

## Hallazgos graves corregidos

- **x18/TPIDRRO (P0, pasada 64):** los slots guest vivían en heap
  tras clave pthread, pero el código reescrito accede directo a
  `tpidrro_el0 + clave*8`: el guest pisaba TSD[0..3] de pthread.
  Ahora 4 claves pthread reales y plat_slot_check de verdad.
- **.pnk nunca construía:** se abría como zip de build kit; ahora
  colocación PnkStore.placeForPack con tier real. Kit fijado
  eterno entre builds corregido. Etapa de shader salía de la
  columna equivocada: ningún job traducía bien. profile.bin
  ausente en perfil incluido: pack «listo» que no arrancaba.
  Cancelar envenenaba importaciones y no cancelaba Python
  (deadlock); subprocesos tapados en dispositivo.
- **IPA sin firmar:** entitlements no viajaban; firma ad-hoc del
  ejecutable con Increased Memory Limit en el workflow, con
  asserts de firma, secciones de registro (~1.584 entradas),
  débiles -U y contenido IPA.
- **Local:** huella de mods incompleta (dispositivos con mods
  distintos se veían compatibles) → ModsFingerprint completa.
- **Partidas:** device save del primer usuario, restauración
  escenificada con vuelta atrás, zip-slip estricto, importar
  validado. Amiibo/companion: rutas e inyección de claves
  cerradas, homónimos que se pisaban, bajar de versión rechazado.
- **UI:** pasos exactos del original en vez de deslizadores
  libres, botones muertos declarados o retirados, errores en
  español, píldora overlay veraz, buscador de ajustes como el
  original. DM_FONT_DIR fuera de protegidas y etiquetas Xbox
  guardadas ya no se emiten (cierre entre frentes).
- **Arranque:** DM_SDCARD/DM_ALBUM_DIR emitidos, fuente compartida
  standard.ttf+OFL en bundle, sonda JIT con función generada
  comprobada (mov w0,#42) y veredicto cacheado, mprotect de alias
  vm_remap comprobados, weak vka_rb_* y raíz nxhost_cheat_set.

## Verificación

- Manifiesto regenerado: 3.571 archivos, 99 propios.
- ci-repo regenerado: 197 archivos, 9,08 MiB (standard.ttf
  binario: sube por navegador como el PNG, no por conector).
- Simulación desde ci-repo: reunir 3.472 upstream + 99 propios,
  --check OK, diff -qr engine vacío (SIM_OK).
- Swift/ObjC sin compilar en esta VM: la CI decide, 10 análisis
  por fallo. Nada subido a GitHub en esta tanda.

## Pendiente declarado (no fingido)

- CI y prueba en iPhone de todo: JIT/TXM con arena real,
  BC/D24S8/geometry, jetsam/LiveContainer conserva Increased
  Memory Limit, Python/capstone/lz4 tras refirma, señales
  NativeAOT/CPython, capstone en LiveContainer.
- Primer usuario sin UID fijo del motor: arreglo coordinado
  VentanaJuego/RutasJuego/migración, no tocado a un solo lado.
- [builds] multi-conjunto .pnk, ANSWERS Metal del traductor,
  selección shader_seen, estimación fina de espacio, stale .py,
  errores Rust de kits en inglés en UI.
- Fijar SHA-256 del tarball CPython iOS y actions por SHA;
  escena TV de Info.plist a probar.
- Pendientes de paridad-original-2.md que siguen: skins .pnc,
  CRT/pop-ups/Smooth sin lector Metal, render Mii 3D, recetas
  mod kit, 453 DM_* sin lector iOS declarados en fila.
