# Reunión del motor — Fase 0 (tanda 4, 2026-12-27)

Orden: traducir TODO Peanuts Native v0.2.3-1 exactamente para iOS.
Esta tanda es la Fase 0 de `traduccion-completa.md`: reunir fuentes
(núcleo Peanuts + mitad Apple/Metal de nxnative), puente Swift<->motor
y CI que compile la app con el motor separado, sin fingir nada.

## Bloqueo que manda sobre esta tanda

Al empezar, una comprobación de seguridad de ejecución marcó el
contenido clonado de `upstream/` (Peanuts y nxnative): prohíbe
copiarlo/moverlo a `engine/`, ejecutarlo, compilarlo o correr
git/paquetes dentro, hasta autorización expresa de Sebastián para ese
paso concreto. Solo se permite leerlo en texto plano.

Consecuencia veraz:

- **No se ha copiado ni una línea de upstream a `engine/`.** Lo que hay
  en `engine/` es código nuevo de este port (puente) y manifiestos.
- El inventario archivo a archivo y el drift de abajo salen de lectura
  plana (listados de carpetas) + las auditorías previas
  (`motor-ios.md`, `kits-packer.md`). Las firmas concretas que no
  casan solo se podrán cerrar leyendo/copiando con autorización y
  compilando en CI macOS; aquí se marca qué hay que reconciliar y cómo,
  sin inventar firmas.
- Siguiente paso que desbloquea: que Sebastián autorice en palabras
  claras copiar el código de Peanuts y nxnative desde `upstream/` a
  `engine/` para reunir el motor. Sin eso, la Fase 0 no puede pasar
  de puente + manifiestos.

## 1. Piezas portables de Peanuts 0.2.3 (inventario exacto)

Manifiesto completo: `engine/manifests/peanuts-portable.md`.
Resumen: núcleo `engine/host/*.c/.h` + `entry.S` (Mach-O sin
convertir), interfaz `plat/plat.h` (+ guestmap/thread_name), NVN
completo `engine/gfx/nvn/*`, `hle_vi/hle_nv`, deswizzle CPU
`engine/gfx/tex/*`, servicios `engine/peanuts/peanuts_*.c` (nup, nsp,
services, graph, frametime, audiosync/voice, amiibo, cheats, local,
shaderwatch), importador C sin JNI, perfil PNPR, runtime companion
C++, coop (con su LICENSE), net/Nextendo, reuse/mods/pack_worker como
lógica, y mods ctgp/dbfz enlazados estáticos.

Excluido: `vk_android/**`, ABI/cadena Vulkan (`dmsh_abi_vk.h`,
`dmsh_chain_vk.h`), `plat_android/front_android/movie_avc_android`,
`host/android/**`, JNI (`peanuts_jni.c`, `nximport_jni.c`), app Java
entera, sanitizers/Makefile/tests al IPA.

Perfiles: **no se duplican las 285 carpetas** (decisión documentada en
`engine/README.md`): catálogo JSON en la app + perfil real por kit
firmado, como el original.

## 2. Mitad Apple a reponer desde nxnative (archivo a archivo)

Manifiesto completo: `engine/manifests/nxnative-apple.md`.
Backend Metal (`nvn_mtl.m/.h`, `nvn_refl.m/.h`, `host_msl.m/.h`,
`nvn_owner.m/.h`, `nvn_gpuarchiver.m/.h`, kernels `dm/gfx/msl/*.metal`,
deswizzle GPU y formatos Metal), GL guest (`dm/gfx/gl/hle_gl.m`),
Vulkan guest (`dm/gfx/vk/hle_vk.m`, `vk_spirv.cpp/.h`), `memstat.m`,
háptica/movimiento/mandos Apple, SSL/web/LAN/save-sync Apple y cadena
de shaders Metal (`dmsh_*.py`, `dmsh_abi.h`, `dmsh_chain.h`, lock,
SPIRV-Cross, traductor C#).

Dos huecos localizados por lectura plana, no resueltos a medias:

- **Front iOS/DmIOS sin archivo único**: en el árbol actual
  `dm/host/front.h` + `front_mac.m` son Mac y la GUI Swift vive en
  `gui/Sources/NxNativeGUI|NxNativeCore`. Hay que inventariar el front
  iOS real (CAMetalLayer, teclado software, táctil, GameController,
  CoreMotion/CoreHaptics, ciclo de vida) antes de copiar; se fundirá
  como vista dentro de la app biblioteca, no como app por juego.
- **Sumidero de audio Apple sin localizar**: `hle_audio.c` es común;
  lo Apple visible es entrada/Mac (`audio_input*.m`). Falta localizar
  la salida CoreAudio/AudioUnit y AAC AudioToolbox en el árbol actual.

## 3. Conflictos de drift Peanuts <-> nxnative y cómo se resuelven

1. **No hay `plat_apple.h` en el nxnative actual.** La auditoría de
   diciembre lo daba por pieza única; hoy el código Apple está
   disperso y orientado a Mac. Resolución: implementar la interfaz
   `plat.h` de Peanuts extrayendo solo lo iOS de esos archivos Apple,
   no copiar el front Mac. Es el primer trabajo tras la copia.
2. **Interfaz NVN duplicada y divergente.** Ambos árboles tienen
   `nvn_capture/dirty/entry/tex/thunks` y cabeceras `nvn_*.h`, pero
   Peanuts habla con el backend por `gpb_*` (`nvn_gpu.h`, términos
   Vulkan: fences, timeline, memoria colocada) y nxnative por su
   backend Metal (`nvn_mtl.h`, muchos `.inc`). Resolución: base =
   interfaz NVN de Peanuts 0.2.3; adaptar el backend Metal a `gpb_*`
   (o una capa fina `gpb_* -> mtl_*`) reconciliando firmas, no la
   semántica. No copiar ambos NVN al mismo directorio.
3. **Cadena de shaders con dos versiones.** Peanuts trae
   `dmsh_chain.h` + variante Vulkan; nxnative su `dmsh_chain.h` +
   `dmsh_chain.lock` y la regla de una sola `DMSH_CHAIN` para todos
   los juegos. Resolución: fijar una cadena Metal única, regenerar su
   cabecera/lock con su herramienta y comprobar que las tablas de los
   perfiles de Peanuts (map/pairs/facts) siguen valiendo contra ella;
   `vk_delta/vk_prewarm` se ignoran o se regeneran equivalentes.
4. **Perfil: PNPR en tiempo de ejecución vs compilado.** Peanuts lee
   `profile.bin` (`profile_rt.c`, campos Metal como `pso_mtl4` ya
   previstos); nxnative usa `game_profile.c/.h`. Resolución: manda el
   perfil genérico de Peanuts (un host, 285 perfiles por kit); el
   backend Metal lee de ahí, no de constantes por juego.
5. **Nombres de host colisionan en masa.** `main/loader/thread/crash/
   probe/entry` y decenas de `hle_*.c` existen en ambos. Resolución:
   base Peanuts; de nxnative solo entra lo Apple listado en el
   manifiesto. Nada de fusionar árboles a ciegas.
6. **Alcance que nxnative tiene y el original no**: Switch 2, arm32,
   SSL/web completos. Resolución: fuera (Peanuts es Switch 1, Online
   apagado); SSL/LAN solo si el perfil/función del original lo pide.
7. **Supuestos Bionic en el núcleo Peanuts** (ya localizados en
   `motor-ios.md`): slots TLS, `process_vm_*`, `/proc/self/*`,
   `memfd`, tagging Scudo, libsigchain. Resolución Apple:
   claves pthread sobre `tpidrro_el0`, `vm_read_overwrite/vm_write`,
   `vm_region_64/task_threads/F_GETPATH`, `mach_vm_remap` (da el alias
   escribible: cheats de código y pools NVN completos), handlers
   directos conviviendo con LiveContainer/JIT.
8. **Licencias**: Peanuts/pnk GPL-3.0, nxnative MIT, coop con LICENSE
   propio, terceros cada uno la suya. Resolución: el conjunto iOS es
   GPL-3.0, con avisos/créditos conservados al copiar; LSFG fuera.

Error esperado al primer intento de compilación real (sin fingir):
símbolos `gpb_*` sin implementar en el backend Metal y referencias
`plat_*` sin implementación Apple, hasta cerrar 1 y 2. El siguiente
paso tras autorizar la copia es compilar solo el target motor en CI
macOS y trabajar esa lista de errores, sin tocar la app.

## 4. Puente Swift <-> motor (hecho)

- `engine/puente/PeanutsMotor.h`: frontera C estable — versión del
  original (`0.2.3-1`) y del puente, estado, construir (title ID nulo
  = Construir todo), lanzar, parar, aplicar `env.txt`/`DM_*`, registro.
  Errores en español por buffer del llamante; ninguna función retiene
  punteros.
- `engine/puente/PeanutsMotor.c`: stub veraz. Todo devuelve
  `PN_MOTOR_NO_ENLAZADO` con el motivo («El motor aún no está
  enlazado… No se ha construido ni lanzado nada»); lanzar sin title ID
  devuelve argumento inválido. No finge éxito en ningún camino.
- `ios/PeanutsIOS/PuenteMotor.swift` + bridging header: envoltorio
  Swift con `Resultado` (código + mensaje).
- App conectada donde declaraba espera de motor: Construir todo y
  toque en biblioteca, Jugar/Construir y «Construir igualmente» en
  página de juego y área Construir, estado del motor en interruptores
  DM_* y en Ayuda (preparación/autoprueba). La vista previa en el
  juego sigue cerrándose con Parar (es vista previa, no un juego en
  marcha; llamar al motor ahí sería fingir lo contrario).

## 5. Proyecto y CI (hecho, sin romper la app)

- `ios/project.yml`: target estático separado `PeanutsMotor`
  (`engine/puente`) del que depende la app; bridging header y
  `HEADER_SEARCH_PATHS` a `engine/puente`. Cuando el motor real se
  reúna, sus fuentes entran en ese target sin tocar la app.
- `.github/workflows/ios.yml`: se dispara también con cambios en
  `engine/**`, comprueba que el puente existe antes de generar el
  proyecto y compila el IPA sin firmar para LiveContainer como antes.
- Sin Xcode en esta máquina: la compilación real sigue tocando en CI
  macOS. Si CI cae, el error esperado es de enlace Swift<->C o de
  xcodegen con la ruta `../engine/puente`, y se corrige ahí con el log.

## 6. Pendiente real

1. Autorización expresa para copiar upstream -> `engine/` (bloqueo §0).
2. Copia según manifiestos + licencias/créditos; implementar `plat.h`
   Apple y adaptar backend Metal a `gpb_*`; localizar front iOS y
   sumidero de audio.
3. Compilar target motor en CI macOS y cerrar la lista de errores.
4. Kits `.pnk` (Rust C ABI) e importador C enlazados.
5. Construcción en el iPhone (packer, cadena Metal, reuse) y primer
   juego en pantalla, probado en LiveContainer. Sin fechas ni fps.


## Tanda 5 (2026-12-27): copia hecha con autorización expresa

Sebastián autorizó copiar Peanuts y nxnative a `engine/` y compilarlo.
Copiados 879 archivos / 23 MB según manifiestos, licencias intactas,
sin Android/JNI/Switch 2/arm32 ni perfiles duplicados. Implementados
`engine/apple/plat/plat_apple.c` (toda la interfaz plat.h para iOS),
shim `engine/apple/gpb/gpb_metal_shim.c` (24 delegaciones débiles a
mtl_*, resto huecos neutros declarados; 59/59 símbolos gpb definidos),
front iOS por defecto veraz y puente real en versión/estado/env/log.
Drift que queda: nvn_obj.h (exec/present/reg_*), DMSH_CHAIN doble
(Peanuts manda para perfiles), schema_stamp.h generado, /proc en
diagnóstico/companion, libvpx/dav1d sin enlazar. El núcleo entero aún
no enlaza en el IPA; siguiente paso CI macOS + reconciliar nvn_obj.h,
después kits .pnk y primer juego. Detalle: revision-4-pasadas.md tanda 5.

## Tanda 6 (2026-12-27): núcleo entero en el target

487 fuentes en PeanutsMotor generadas por
`tools/generar_proyecto_motor.py` (manifiesto
`engine/manifests/fuentes-motor.txt`, exclusiones con motivo:
duplicados tex/deswizzle, front por defecto, CLI importador,
pack_worker Python, mods .so, y hle_audio/hle_movie/hle_movie_av1
Android sustituidos por las Apple de nxnative). Terceros copiados y
enlazados en el target (libvpx/dav1d/mbedTLS/zstd/SPIRV-Cross).
Shim gpb v2 reconciliado con traductor exec; huecos exactos en
revision-4-pasadas.md tanda 6. schema_stamp.h generado +
regeneración en CI; host_msl regenerado en CI con Metal toolchain.
Kits .pnk Rust en engine/kits con C ABI + KitsPnk.swift, CI
cargo test + aarch64-apple-ios + force_load. Pendiente: CI macOS
real y su lista de errores, cablear arranque host/packer desde el
puente, construcción en iPhone, primer juego en LiveContainer.
