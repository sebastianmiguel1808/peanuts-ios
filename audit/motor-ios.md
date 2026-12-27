# Portabilidad del motor de Peanuts Native a iOS

Auditoría del 2026-12-27 sobre `upstream/peanuts-native` (versión 0.2.3, 285 perfiles en
`games/`). El clon de `upstream/nxnative` aún no había terminado al auditar, así que la parte
de «qué reponer» se apoya en la tabla de dependencias Apple de
`peanuts-docs/development/android/PORTING.md`, que enumera archivo a archivo lo que el port
a Android sustituyó, y en el dato ya verificado por el agente principal: Peanuts borró el
host Metal/Mac/iOS el 2026-12-09 (~43.800 líneas, decisión Android-only).

## Veredicto

El motor es portable a iOS y el camino no es reescribirlo: es **reunir las dos mitades**.
Peanuts conserva el núcleo C del host y la capa NVN de interfaz, que nacieron en Apple
(nxnative) y siguen siendo POSIX/C plano; lo que borró fue exactamente la mitad Apple
(backend Metal, `plat_apple.h`, front UIKit, audio/vídeo de frameworks). Esa mitad sigue
viva en nxnative upstream. El trabajo es: host C de Peanuts + capa de plataforma y backend
Metal de nxnative + perfiles de Peanuts (285) leídos en tiempo de ejecución, dentro de una
app iOS propia (menú en español) que corre en LiveContainer en el iPhone 17 Pro.

La fricción real no está en el núcleo, sino en tres sitios: (1) desde el borrado, Peanuts
ha seguido añadiendo funcionalidad solo en la ruta Vulkan (`vk_android/`, ~150 archivos) y
en el launcher Android, que en iOS hay que reimplementar sobre Metal o dejar fuera;
(2) la cadena de shaders de Peanuts produce SPIR-V para Vulkan, y en iOS hace falta la
cadena Metal (`.metallib`) de nxnative; (3) las restricciones de iOS: W^X, memoria en
LiveContainer y compilación de shaders sin Mac.

## 1. Portable tal cual (C plano / POSIX)

Esto compila para `arm64-apple-ios` con cambios mínimos o nulos, porque nunca dejó de ser
el código que corría en Mac/iPhone antes del borrado:

- **`engine/host/*.c`** — el núcleo: `loader.c`, `main.c`, `thread.c`, `crash.c`,
  `probe.c`, `hle.c`/`hle_table.c` y los ~50 `hle_*.c` (SVC de Horizon, fs, hid, audren,
  time, net, fpslock, cheats, mods, lifecycle…). El propio README lo dice: «everything
  else in engine/host is plain POSIX and C». Solo hay que excluir los archivos con
  framework Apple que se repongan (ver §3) y darles su implementación.
  - Excepción: `hle_movie_avc.c` (VideoToolbox) hoy se excluye del build Android; en iOS
    vuelve a entrar tal cual.
  - Los `PLAT_*` ya existen como macros (`PLAT_APPLE/MAC/IOS/ANDROID`): el código común
    ya está escrito contra la capa de plataforma, no contra Bionic.
- **Ensamblador Mach-O original**: `engine/host/entry.S`, `engine/gfx/nvn/nvn_entry.S` y
  `nvn_thunks.S` son fuentes Apple que Android convierte a ELF en tiempo de build
  (`app/host/macho_asm_to_elf.py`). En iOS se usan sin convertir. Las tablas HLE
  (`PLAT_TABLE`) vuelven a ser secciones Mach-O `__DATA` leídas con `getsectiondata`.
- **`engine/gfx/nvn/*.c`** — la capa de interfaz NVN completa: takeover de
  `nvnBootstrapLoader`, objetos, pools, texturas, programas, sync, grabación de comandos
  (`nvn_record.c`), present/pacing (`nvn_present.c`), `nvn_dirty.c`, captura de frames.
  Es independiente del backend: habla con él por la interfaz `gpb_*` de `nvn_gpu.h`.
  Ojo: esa interfaz hoy está descrita en términos Vulkan (fences, timeline semaphore,
  memoria colocada); el backend Metal de nxnative implementaba la misma idea con otro
  nombre (`mtl_*`), así que hay que reconciliar firmas, no la semántica.
- **`engine/gfx/tex/`** — deswizzle block-linear en CPU (portado de deko3d), C puro.
- **`engine/gfx/hle_vi.c`, `hle_nv.c`** — pegamento de display/nvdrv, trivial.
- **`engine/peanuts/` (casi todo)**: 
  - `import/` — importador NSP/XCI/NCZ → `.nup` (claves, NCA, AES, LZ4): C con tests,
    portable; en iOS sería `libnximport` estática dentro de la app.
  - `profile/` — perfil en tiempo de ejecución: `gen_runtime_profile.py` genera
    `<titleID>.profile.bin` (magic `PNPR`, esquema versionado) y `profile_rt.c` lo lee;
    `game_profile_generic.h` expone `DM_GAME_*` como campos de `g_profile`. Esto es
    justo lo que iOS necesita para un solo host genérico en vez de un IPA por juego.
  - `rt/` — runtime del companion (C++, venido de Eden Duo): portable como código; en
    iPhone de una pantalla se presenta como panel superpuesto, no segunda pantalla.
  - `coop/` y `net/` — local wireless sobre IP y online (Nextendo, mbedTLS vendored):
    sockets POSIX, portables. (El online sigue sujeto a que el perfil lo permita.)
  - `peanuts.c`, `peanuts_nup.c`, `peanuts_nsp.c`, `peanuts_services.c`,
    `peanuts_graph.c`, `peanuts_frametime.c`, `peanuts_audiosync.c`,
    `peanuts_audiovoice.c`, `peanuts_amiibo.c`, `peanuts_shaderwatch.c`,
    `peanuts_local.c` — features del host en C; portables salvo lo que toque JNI/bridge
    con la app (ver §2).
  - `reuse/`, `mods/`, `nsp_romfs.py`, `pack_worker/` — lógica de rebuild/packer en
    Python y helpers nativos pequeños; portables como lógica, pero en iOS no hay
    intérprete Python del sistema: o se empaqueta uno (como hace el APK con `tools.zip`
    y su Python) o se porta la parte caliente a C/Swift.
- **`engine/mods/`** — librerías mod (`ctgp`, `dbfz`) contra `dm_mod.h`/`dm_input.h`,
  solo libc/libm: portables, pero en iOS no se pueden cargar `.so`/`.dylib` sueltas
  firmadas por otro; hay que enlazarlas estáticas en el host y registrarlas en la tabla
  en vez de `dlopen`.
- **Terceros vendored**: libvpx, dav1d (con asm arm64), zstd, mbedTLS — todos con ruta
  Apple conocida.

## 2. Solo Android (no portable, se sustituye o se deja fuera)

- **`engine/gfx/vk_android/` entero** (~150 `vka_*.c/.h`): el replay NVN→Vulkan —
  memoria colocada (`VK_EXT_map_memory_placed`), texturas/descriptores update-after-bind,
  PSO cache y prewarm (`vk_prewarm.bin`), present sobre `ANativeWindow`, FSR/DLSS-fake/
  frame generation (LSFG GPL, ZeroFG), drivers Turnip vía libadrenotools
  (`DM_VK_DRIVER`), `vka_gl.c` (EGL/GLES) y `vka_guest.c` (Vulkan del propio juego).
  Nada de esto corre en iOS (no hay Vulkan nativo; MoltenVK no da memoria colocada ni
  el rendimiento que este diseño asume). Su equivalente es el backend Metal de §3.
  Consecuencia: toda mejora de render hecha solo en `vka_*` desde diciembre (upscalers,
  framegen, gates de PSO, etc.) **no** llega a iOS automáticamente; hay que decidir
  caso a caso qué se reimplementa en Metal (MetalFX sustituye a FSR/DLSS-fake; el frame
  generation no tiene equivalente directo).
- **`engine/host/plat/plat_android.c`, `front_android.c`, `movie_avc_android.c`** —
  implementación Bionic de la capa de plataforma, front sin ventana y H.264 por
  `AMediaCodec`. Se descartan; entra `plat_apple.h` + front iOS.
- **`engine/host/android/`** — AAudio, AAC/H.264 MediaCodec, `input_android.c`
  (InputDevice/MotionEvent/KeyEvent, sensores, vibración por callback JNI). Se descarta;
  entra GameController/CoreMotion/CoreHaptics.
- **`engine/peanuts/peanuts_jni.c`** y todo el bridge `Bridge.*` hacia Java/Kotlin
  (graph, frameTimes, shaderWatch, localRoom…): en iOS ese bridge es Swift↔C directo.
- **`app/` entero** (launcher Java, Gradle, CMake Android con `libnxhost.so`): el menú y
  la funcionalidad se reescriben en SwiftUI en español; el CMake sirve como inventario
  exacto de qué fuentes componen el host.
- **Supuestos Bionic que hay que deshacer en el núcleo** (pocos y localizados, porque la
  capa `plat` los aisló): slots de hilo en `TLS_SLOT_APP` (en Apple: claves pthread sobre
  `tpidrro_el0`), `process_vm_readv/writev` (Apple: `vm_read_overwrite/vm_write`),
  `/proc/self/maps|task|fd` (Apple: `vm_region_64`, `task_threads`, `fcntl(F_GETPATH)`),
  `memfd` para alias escribibles (Apple: `mach_vm_remap`, que además **sí** da el alias
  que en Android es stub: cheats escribiendo código y pools virtuales NVN completos),
  heap pointer tagging de Scudo (no existe en Darwin), `libsigchain` de ART (en iOS los
  handlers van directos, con el problema contrario: LiveContainer y el debugger de JIT).

## 3. Qué hay que reponer desde nxnative

Lo borrado el 2026-12-09, que upstream conserva. Inventario según PORTING.md:

1. **`engine/host/plat/plat_apple.h`** — la implementación Apple de toda la interfaz de
   `plat.h`: tiempo Mach, memoria VM, slots pthread, suspensión de hilos
   (`thread_suspend/get_state/resume`), QoS, semáforos/colas GCD, `clonefile`,
   `renamex_np(RENAME_SWAP)`, xattrs, CommonCrypto SHA-256, zonas malloc, `CFDictionary`.
   Es la pieza que desbloquea compilar el núcleo de Peanuts para iOS.
2. **Backend Metal de NVN** — `nvn_mtl.m` y compañía (`nvn_refl.m`, `host_msl.m`,
   `nvn_deswizzle_gpu.m`, `memstat.m`): implementa el replay sobre Metal (pools como
   buffers Metal sobre la memoria guest, texturas BC, PSO, present en `CAMetalLayer`,
   MetalFX). Hay que adaptarlo a la interfaz `gpb_*` actual y a los campos nuevos del
   perfil (`pso_mtl4`, `enc_thread` ya existen en `profile_rt.h`: buena señal, el perfil
   genérico ya prevé Metal).
3. **`hle_gl.m` / `hle_vk.m`** — juegos OpenGL (Balatro, Digimon…) y Vulkan guest: en
   Android están sin construir (stub); en iOS nxnative los tenía vía GL→Metal. Sin
   reponerlos, esos perfiles quedan fuera en iOS también.
4. **Front iOS (DmIOS)** — ventana/`CAMetalLayer`, pantalla de progreso, caja de texto
   del teclado software (`front_text_input`), controles táctiles en pantalla, entrada de
   mando (GameController), movimiento (CoreMotion), hápticos (CoreHaptics), ciclo de
   vida. En Peanuts iOS esto se funde con el menú SwiftUI nuevo: el front deja de ser
   «una app por juego» y pasa a ser una vista dentro de la app biblioteca.
5. **Audio** — salida CoreAudio/AudioUnit (el `pull_device` de `hle_audio.c` ya es
   común; falta el sumidero Apple) y AAC por AudioToolbox. H.264 ya está:
   `hle_movie_avc.c` sigue en el árbol.
6. **Cadena de shaders Metal** — el packer de nxnative que produce `.metallib`
   (Ryujinx → SPIR-V → SPIRV-Cross → MSL → compilador Metal) frente a la cadena
   `vk_android_build.py` → `dmsh_vk.lib` de Peanuts. La mitad delantera es común
   (`shader_split.py`, `dmsh_xlate`, tablas del perfil, clave por hash del control+code);
   cambia solo el back-end y el formato de librería. En el dispositivo, compilar MSL a
   PSO lo hace Metal en runtime; el problema es generar el MSL sin Mac (ver riesgos).
7. **Rewriter `--target apple`** — `packer/patch_nso.py` ya soporta ambos targets (el
   android es una instrucción más larga por secuencia de slot); en iOS se usa el apple,
   byte-idéntico al histórico. Los módulos reescritos para Android **no** sirven en iOS
   y viceversa (el loader rechaza el target contrario): cada pack es por plataforma.

## 4. Perfiles `games/<titleID>` y switches `DM_*` en iOS

- **Los 285 perfiles encajan tal cual.** `game.tsv` es datos (identidad, builds por build
  ID, módulos, memoria `mem_reserve/alias/stack/app_pool`, `pad_layout`, `screen_mode`,
  claves `shader_*`/`nvn_*`…), y ya trae campos de la era iOS (`ipa`, `app_category`,
  `zip_store` con `.metallib`, `shader_seen.tsv` de runs en Mac). El host genérico los
  consume vía `<titleID>.profile.bin` (`engine/peanuts/profile/`), así que en iOS no
  hace falta un binario por juego: una app, 285 perfiles, kit por juego.
  - Lo que **no** viaja: `vk_prewarm.bin` (semilla PSO Vulkan; en Metal hace falta su
    equivalente o prewarm en runtime), `cheats/*.txt` sí viaja (formato Atmosphère,
    y en iOS el alias escribible permite cheats de código), tablas grandes fuera del
    repo (`kits/tables/<id>.tsv` → store) hay que empaquetarlas en el kit iOS.
  - Perfiles «Peanuts-only» / provisionales marcados en la tabla de `games/README.md`
    están validados solo en Android: en iOS cuentan como no probados hasta correrlos.
    Los perfiles heredados de nxnative parten con ventaja (ya corrieron en Mac/iPhone).
- **Switches `DM_*`**: el catálogo (`peanuts-docs/reference/env_switches.tsv`, 660+
  filas) es el contrato de configuración del host: variables de entorno que el launcher
  escribe en el `env.txt` del juego o pasa al arrancar. En iOS se mantiene el mecanismo
  (el menú SwiftUI genera el mismo `env.txt` por juego) y se clasifica cada switch:
  - **Portables**: la mayoría `DM_*` del host y de la capa NVN (`DM_FPS`,
    `DM_PRESENT_HZ`, `DM_NVN_*`, `DM_COOP*`, `DM_CHEATS*`, `DM_AUDIO*` en su parte
    común, `DM_ROMFS*`, `DM_AOC*`…).
  - **Solo Vulkan/Android**: todo `DM_VK_*` y `DMSH_VK_*` (driver, placed, FSR, shlib…).
    En iOS se ignoran o se mapean a su equivalente Metal cuando exista; el menú no debe
    mostrarlos.
  - **Nuevos iOS**: los que nxnative ya tenía para Metal (p. ej. `DM_GAME_PSO_MTL4` y
    defaults `<ios>|<mac>` que el propio `games/README.md` aún documenta) más los de
    LiveContainer/JIT y memoria.
  - Regla práctica: el menú expone ajustes con nombre humano en español y escribe los
    `DM_*` por debajo; los diagnósticos quedan en un «env.txt avanzado» editable, como
    en Android.

## 5. Orden de trabajo por fases

1. **Fase 0 — Reunión de fuentes.** Fork de trabajo: núcleo Peanuts 0.2.3 + `plat_apple.h`,
   backend Metal y front de nxnative. Reconciliar la interfaz `gpb_*` y los campos del
   perfil. Meta: que compile para `arm64-apple-ios26` en CI macOS (sin Mac local: GitHub
   Actions) y enlace un host genérico vacío. Riesgo: deriva de APIs entre ambos árboles
   desde diciembre; se mide aquí, en días, no en meses.
2. **Fase 1 — App biblioteca (menú).** SwiftUI en español: biblioteca, importar dump
   (importador C de `engine/peanuts/import`), kits `.pnk`/perfiles, ajustes por juego
   que escriben `env.txt`, saves, logs. Sin jugar aún: importar y «preparar» un juego
   hasta dejar su pack listo. Esto es lo que Sebastián pidió ver primero: menú y
   funcionalidad.
3. **Fase 2 — Primer juego en pantalla.** Host genérico + backend Metal + un perfil
   heredado y ligero (p. ej. un 2D o Mario Wonder) con shaders precompilados fuera del
   dispositivo (CI/PC) en el kit. Controles táctiles + mando, audio CoreAudio. Meta:
   frame loop y partida jugable en LiveContainer en el 17 Pro, con log y `.ips` si cae.
4. **Fase 3 — Preparación en el dispositivo.** Rewriter apple + cadena de shaders en el
   iPhone (o híbrido: el kit trae MSL y Metal compila PSO en runtime). Importar →
   preparar → jugar sin ordenador, como en Android. Es la fase más incierta (ver riesgos).
5. **Fase 4 — Paridad de funciones.** Companion como panel superpuesto, cheats, mods
   estáticos, Peanuts Local/coop, online si el perfil lo permite, frame pacing/fpslock,
   MetalFX, saves en la nube. Cada función Android se porta o se declara fuera con motivo.
6. **Fase 5 — Catálogo.** Pasar los 285 perfiles por humo en iOS (arranca / frame loop /
   jugable), marcar estado por juego en la biblioteca y priorizar los que Sebastián
   juega (FC 27 incluido: su perfil ya rinde 60 fps en Android/Mac).

## 6. Riesgos

- **JIT / W^X.** El código guest reescrito se mapea RW, se copia y se protege RX
  (`mprotect`): en iOS eso exige entitlement JIT o el truco de LiveContainer +
  SideInstaller que Sebastián ya usa. Sin JIT activo el loader no puede sellar el texto
  y no arranca ningún juego; la app debe detectarlo y decirlo en español antes de
  intentar cargar, no caer. Los cheats que escriben código y el probe necesitan el alias
  `mach_vm_remap` (disponible, a diferencia de Android).
- **Memoria en LiveContainer.** El perfil pide reservas grandes (`mem_reserve` de 4 GB
  típico, `app_pool` ~3,4 GB) y el host + Metal + texturas BC comparten el límite del
  proceso anfitrión; hace falta Increased Memory Limit y aun así los juegos pesados
  (FC 27: ~3,5 GB residentes en Mac) van justos. Mitigación: pools Metal sin copia sobre
  memoria guest, deswizzle en GPU, y perfiles con `app_pool` recortado para iOS cuando
  el de Android asume 12–16 GB.
- **Shaders Metal sin Mac.** Generar `.metallib` exige el compilador Metal de Xcode; en
  el iPhone no existe. Opciones: (a) kits con shaders ya compilados (CI/PC) — simple,
  pero «preparar en el dispositivo» queda a medias; (b) kit con MSL y compilación PSO en
  runtime por Metal — viable y es lo que hace nxnative en parte, a costa de primer
  arranque lento y caché PSO en disco; (c) empaquetar SPIRV-Cross + traductor en la app
  para generar MSL en el dispositivo. La fase 3 decide con datos de la fase 2.
- **Deriva Peanuts↔nxnative.** Cada mes separados, más superficie `vka_*` sin equivalente
  Metal y más campos de perfil que el backend Metal no lee. Fijar versiones (Peanuts
  0.2.3 + nxnative de la misma fecha) y no perseguir upstream durante el port.
- **Licencias.** Peanuts es GPL-3.0 (con LSFG GPL dentro); nxnative es MIT. El resultado
  iOS que distribuya código Peanuts es GPL-3.0 como un todo: publicar fuentes del fork.
  Dejar LSFG fuera (sin equivalente iOS) simplifica.
- **Sin Mac local.** Todo build iOS pasa por CI macOS; depurar un crash de host sin
  dispositivo en el bucle es lento. Mitigación: logs ricos en la app (el host ya loguea
  `[dm]`/`[RED]`), exportar log + `.ips` desde el menú, y tests C del host corriendo en
  Linux/CI como ya hacen (`engine/host/tests`, `engine/gfx/tests`).

## Resumen en una frase

No hay que portar un emulador: hay que **volver a pegar la mitad Apple que Peanuts borró**
(plat + Metal + front de nxnative) **al núcleo y los perfiles actuales de Peanuts**, y
escribir el menú iOS en español encima; lo demás es clasificación de switches, shaders
Metal y las restricciones de LiveContainer.
