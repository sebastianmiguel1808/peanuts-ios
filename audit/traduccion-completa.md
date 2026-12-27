# Traducción completa de Peanuts Native v0.2.3-1 a iOS — checklist y orden de piezas

Fecha: 2026-12-27. Orden de Sebastián: **«Traduce todo, quiero que sea exactamente el
original pero para iOS»** — con la última versión (v0.2.3-1, release del 2026-12-25;
los vídeos de ejemplo son de 0.2.0/0.1.11 y solo sirven como referencia de uso).
UI en español; solo adaptaciones forzadas por plataforma. Sin recortar funciones:
lo que no pueda ser idéntico se declara en §4 con su equivalente fiel, nunca se
finge ni se omite en silencio.

Fuentes: `audit/menu-inventario.md` (app Java, 638 archivos / 152.736 líneas en
`dev.peanuts.*`), `audit/motor-ios.md` (motor C y mitad Apple borrada el
2026-12-09), `audit/kits-packer.md` (kits `.pnk`, packer en el teléfono),
`audit/video-treppex.md` (flujo real en uso, 0.2.0), `README.md` y el estado
actual de `ios/PeanutsIOS/`. No se ha compilado ni ejecutado código upstream;
esto es el plan de traducción, no una promesa de fechas ni de fps.

## 0. Principio de traducción

- **Exactamente el original** = misma superficie (pantallas, áreas, filas,
  diálogos), mismo comportamiento (herencia de ajustes juego > recomendación
  del perfil > global; «Predeterminado (…)» primero en los diálogos; nada se
  descarga sin permiso; kits solo datos, nunca código) y mismos formatos
  (perfiles `game.tsv`, kits `.pnk`/zip, `.nup`, packs, `.pnc`, cheats
  Atmosphère, `env.txt` con switches `DM_*`, claves internas de preferencias
  en inglés).
- **Textos en español desde el código**: el original trae casi todo el texto
  hardcodeado en inglés en el Java (solo ~17 strings XML); no hay un
  `strings.xml` que traducir. La UI iOS se escribe en español
  (`Localizable.xcstrings`, `es` base) conservando claves internas.
- **Calidad original/máxima por defecto**, todo cambiable en el launcher
  (regla DmIOS de Sebastián). Instalación en **LiveContainer**, JIT por
  SideInstaller, memoria ampliada; prueba decisiva en su iPhone 17 Pro.
- **Solo archivos propios**: dumps, `prod.keys` y firmware de su consola; la
  app no contiene ni descarga claves, firmware ni juegos. CI compila solo la
  app; los juegos se construyen en el iPhone y nunca salen de él.
- **Licencia**: Peanuts y pnk-crates son GPL-3.0; el resultado iOS que enlace
  ese código es GPL-3.0 como un todo (nxnative es MIT). LSFG queda fuera
  (sin equivalente iOS), lo que además simplifica.

### Estado actual (2026-12-27, `ios/PeanutsIOS/`)

| Hecho | En curso | Pendiente |
|---|---|---|
| Catálogo de 282 juegos generado desde los perfiles (`catalogo.json`, `tools/generar_catalogo.py`); en la app vive en Acerca de › Juegos con buscador y contador | Fase 0 motor: puente Swift<->motor con stub veraz, target motor separado y CI con `engine/` hechos; motor copiado a `engine/` en tanda 5 con autorización expresa (879 archivos), capa plat Apple + shim gpb hechos; núcleo entero enlazado en PeanutsMotor en tanda 6 (487 fuentes), pendiente CI macOS real; tanda 7: repo ligero ci-repo/ (80 archivos, 2,28 MiB) + workflow que clona upstream fijado y reconstruye engine/ por manifiesto con hashes (check local y simulación diff idéntico OK), pendiente crear repo privado y subir | Motor real reunido/compilando, construcción, kits y paridad completa |
| Setup en 4 pasos + biblioteca fiel con escaneo real de la carpeta (NSP/XCI/NSZ/XCZ, subcarpetas por title ID, carátulas reales, contadores reales, 5 vistas, Continuar/Nuevos, salto por letra) | | |
| Página de juego completa: Jugar amarillo + 12 áreas en orden, diálogos «Predeterminado (…)» primero, ajustes por juego persistidos en JSON propio | | |
| Revisión en 4 pasadas con errores corregidos (`audit/revision-4-pasadas.md`) | | |
| Temas completos con colores exactos (12 paletas + Personalizado fondo/acento) |
| Ajustes globales: 10 secciones con barra lateral, buscador global, filas del inventario, persistencia JSON |
| Catálogo de interruptores avanzados: 662 filas generadas de los TSV del original, editor global y por juego con env.txt, Auto por defecto |
| Superficie tanda 3: editor táctil completo (global/por juego, .pnc), usuarios/Miis con «¿Quién juega?», amiibo virtual asignable, partidas con fecha por usuario, mods con orden y trucos parseados/exportables, vista previa en el juego (sesión+ rápido+panel companion+overlay veraz), Peanuts Local superficie |
| Pellizco para columnas en Cuadrícula/Carátulas, recordado en ajustes | | |
| Proyecto xcodegen (iOS 26, `dev.peanuts.ios`, memoria ampliada) y workflow CI macOS → IPA sin firmar para LiveContainer; tanda 7 lista para subir (ci-repo/ + reunir motor en CI), sin ejecutar aún en GitHub | | |
| Cuatro auditorías (menú, motor, kits/packer, vídeo) | | |

## 1. Checklist exhaustiva por módulos

Leyenda de estado: **[hecho]** · **[en curso]** · **[pendiente]** ·
**[esqueleto]** = pantalla/modelo existe pero sin la función real detrás.

### 1.1 App Java por paquetes (`dev.peanuts.*`, 638 archivos) → destino iOS

| Paquete original | Archivos/líneas | Destino iOS exacto | Estado |
|---|---:|---|---|
| (raíz) `Bridge`, `PeanutsPrefs`, `GameHold/Return`, `InternalBroadcast` | 5 / 951 | Swift↔C directo (sin JNI); almacén propio JSON con las mismas claves; estado de sesión en `Tienda` | [esqueleto] `Tienda` + modelos |
| `ui` — Home, página de juego, Ajustes, temas, kits, acerca de | 148 / 42.343 | SwiftUI en español: `LibraryView`, `GamePageView`, `SettingsView`, temas, kits, About | [esqueleto] parcial; temas [hecho] 12+Personalizado; ajustes 10 secciones+buscador [hecho] |
| `app` — núcleo Banana: biblioteca base, ajustes por juego, saves, packs, drivers, overlay, mandos | 164 / 39.019 | Núcleo Swift compartido + vistas; drivers → fila informativa Metal | [pendiente] |
| `build` — pipeline en el dispositivo, cola, kits `.pnk`, logs, reuse | 64 / 19.381 | `BuildEngine` Swift reanudable por etapas + Rust C ABI + packer en proceso | [pendiente] |
| `mods` — mods/cheats, catálogo, `.mncf`, orden, mod kits | 31 / 8.845 | `ModsJuegoView` + importador + orden por arrastre + construcción propia | [hecho superficie: importar/orden/interruptores/trucos; pendiente aplicar/construir con motor, catálogo y mod kits] |
| `ingame` — menú de juego + rápido + pantalla inferior | 29 / 5.691 | Capas SwiftUI sobre la vista Metal, una pantalla | [hecho vista previa fiel sesión+rápido; pendiente sobre host real] |
| `online` — Peanuts Online (Nextendo) | 26 / 4.537 | Superficie apagada igual que Android (servidores cerrados) | [pendiente] fila informativa |
| `local` — Peanuts Local Wi-Fi | 18 / 3.716 | `LocalView` misma Wi-Fi, protocolo compatible si es viable | [hecho superficie crear/unirse/jugadores; pendiente red real con motor] |
| `companion` — segunda pantalla Eden Duo | 17 / 3.059 | Runtime portable + panel deslizable en el juego | [hecho panel e instalar desde archivo; pendiente runtime/checksum] |
| `touch` — mando táctil, editor, layouts, skins, `.pnc` | 16 / 3.301 | `EditorTactilView` SwiftUI, `.pnc` | [hecho editor completo; pendiente layouts del kit y RetroArch/ARMSX2] |
| `users` — usuarios, fotos, «¿Quién juega?» | 15 / 2.136 | `UsuariosView` + foto por selector | [hecho] |
| `ctl` — control en vivo + enlace PC | 14 / 2.971 | Enlace por red local (sin ADB) | [pendiente] |
| `amiibo` — virtual, importar, tarjeta en juego | 13 / 2.308 | `AmiiboColeccionView` por software, sin NFC | [hecho colección/asignar/foto; pendiente BD offline y lectura con motor] |
| `mii` — lista, editor, dibujo desde firmware | 12 / 3.180 | `MiiEditorView` SwiftUI + render portable | [hecho lista/editor/vista previa declarada; pendiente render desde firmware] |
| `controllers` — mandos, unir jugadores, dibujo en vivo | 10 / 3.415 | GameController + CoreMotion + CoreHaptics | [pendiente] |
| `overlay` — HUD fps/frametime/temperatura | 10 / 1.419 | Píldora con contadores Metal + estado térmico | [hecho superficie con «—» sin motor; pendiente contadores reales] |
| `update` — actualización APK, beta, notas | 9 / 1.205 | Comprobar versión + notas + descargar IPA (sin autoupdate) | [esqueleto] botón |
| `launch` — accesos directos, recientes, frontends | 7 / 1.013 | App Intents/widgets (limitado en LiveContainer, fase tardía) | [pendiente] |
| `pack` — importar/actualizar packs | 5 / 1.098 | Import/export pack por selector + compartir | [pendiente] |
| `folders` — tipos de carpeta, medios frontend | 4 / 509 | Carpetas con bookmarks persistidos | [pendiente] |
| `display` — rotación, modo de pantalla | 4 / 330 | Rotación iOS + mantener pantalla encendida | [pendiente] |
| `screens` — roles de pantalla, imagen TV | 3 / 379 | Panel companion; AirPlay espejo fase tardía | [pendiente] |
| `settings` — secciones Companion/Mods | 3 / 1.185 | Dentro de `SettingsView` | [pendiente] |
| `shaders` — vigilancia de shaders del host | 3 / 199 | Equivalente sobre cadena Metal | [pendiente] |
| `play` — modos online/local | 2 / 199 | Tarjetas Local/Online como el original | [pendiente] |
| `smooth` — Smooth Experience | 4 / 215 | Arranque con carátula sin logs; tester solo en Developer | [pendiente] |
| `setup` — pasos de configuración inicial | 1 / 114 | Asistente 4 pasos SwiftUI | [en curso] |
| `importer` — puente nativo del importador | 1 / 18 | Cabecera C que Swift llama (sin JNI) | [pendiente] |
| Recursos `res/` — 227 drawables `pn_*`, 22 animaciones, temas | — | Iconos propios redibujados/SF Symbols donde equivalga; paletas exactas | temas [hecho] |

### 1.2 Pantallas y comportamiento (superficie exacta a traducir)

- [ ] **Setup** (una pregunta por pantalla, cacahuete que se abre): acceso a
  archivos → `prod.keys` → firmware → carpeta de juegos, «Más tarde», salida
  alternativa si el selector no muestra nada, Readiness check con veredicto,
  «¿Quién juega?», Smooth Experience, aviso «Preparando gráficos».
  iOS: selectores de documentos + bookmarks; comprobación chip/iOS/RAM libre/
  memoria ampliada/JIT con semáforo. [en curso: 4 pasos]
- [ ] **Biblioteca/Home**: 5 vistas (Grid, Row, Compact, Carousel, Covers),
  pellizco para columnas, filtros por estado con contadores, orden (último
  jugado, nombre, añadidos, tiempo jugado; agrupado o no), Find, salto por
  letra, secciones Continue/New, cabecera Find/Sort/View/Build all/FAQ/
  Settings, tarjeta con carátula/estado/tiempo jugado, toque = jugar o
  construir, mantener pulsado = página del juego, carátula que crece hasta el
  arranque, varias carpetas tipadas (juegos, updates/DLC, builds, saves,
  frontend, imágenes), escaneo con progreso. [hecho: escaneo real, 5 vistas, filtros con contadores reales, Continuar/Nuevos, salto por letra, toque/pulsación larga; pendiente: carpetas tipadas múltiples, carátula que crece al arrancar]
- [ ] **Página de juego**: carátula + Play amarillo + rejilla de las 12 áreas
  en el orden del original, con subtítulo de estado en cada tarjeta:
  Gráficos (driver→Metal informativo, resolución, ventana, escena 3D, modo
  consola, escala 0,5×–2×, reescalador, motion clarity, sharpness, pantalla,
  aspecto; velocidad: límite fps, Hold 60, velocidad completa, resolución
  dinámica, generación de fotogramas), Mods y trucos, Partidas, Opciones del
  juego (Switch 2 Edition, vegetación, capas ocultas, cheats on/off, archivos
  de cheats, Link Play, idioma, amiibo on/off, interruptores del perfil, hora
  del día), Controles, amiibo, Companion, Construir (base/update/DLC como
  tarjetas), Archivos (export/import pack, carpetas, carátula/banner propios),
  Ayuda (tiempo jugado, reintentar, compartir logs, informar, title ID),
  Peanuts Online (solo si aplica) + Local, Avanzado. Sin perfil: solo
  Partidas y Almacenamiento con aviso. Herencia juego > perfil > global.
  [hecho: 12 áreas con pantallas y ajustes persistidos, sin perfil solo Partidas/Almacenamiento, «Construir igualmente»; pendiente: interruptores propios del perfil y valores que solo el motor aplica]
- [ ] **Ajustes globales**: hub de 10 secciones (Biblioteca, Consola, Gráficos,
  Controles, Pantallas, Usuarios, App, Ayuda, Desarrollador, Acerca de) con
  **buscador global** y explicación bajo cada fila; filas exactas del
  inventario §4, incluidas carpetas, «solo mientras carga», nocturno, espacio
  y modo directo NSP/XCI, claves/firmware, idioma y reloj de consola,
  valores gráficos por defecto, mandos y táctil, pantallas, usuarios/Miis/
  amiibo, kits y companions, vista de inicio, tema, háptica, movimiento
  reducido, sonidos de menú, pop-ups (posición/tiempo/tamaño/cuántos/sonido),
  pestaña Mods del panel, actualizaciones y beta, cuenta e informes (apagado
  por defecto), Smooth Experience, pantalla de arranque, avisos, mezclar
  audio, readiness y autotest gráfico, preguntas y logs, vista desarrollador,
  lista de juegos con buscador y contadores, créditos y licencias.
  [hecho: 10 secciones con barra lateral, buscador global, filas del inventario §4, GPU informativa Metal, MetalFX, Online apagado, actualización comprobar+IPA; pendiente: funciones tras filas que esperan motor/editor (usuarios/Miis, companions, cuenta)]
- [ ] **Advanced / switches**: catálogo ~665 filas con nombre llano, «Prueba
  esto si…», valor Auto por defecto, chips, buscador por nombre o `DM_`,
  grupos Experimental/Desarrollador, restablecer todo; lo fijado se escribe
  en el log y `env.txt`/entorno extra gana. [hecho: catálogo 662 filas en interruptores.json, editor global (Desarrollador) y por juego (Avanzado), Auto, chips, buscador, restablecer, env.txt compartible; pendiente: aplicarlo al motor y log [adv]]
- [ ] **Menú en el juego** (izquierda, sesión): carátula/nombre/versión/
  tiempo, volver, pausa real, menú rápido, copia de partida en caliente con
  fecha, mapeo de botones, compartir log, parar con confirmación («Seguir
  jugando» primero). [esqueleto]
- [ ] **Menú rápido** (derecha, raíl de pestañas): Rendimiento (fps,
  frametimes, objetivo de batería, límite, modo consola, resolución,
  reescalador+sharpness, resolución dinámica, generación de fotogramas,
  interruptores del juego), Pantalla (overlay Off/Minimal/Normal/Full/Custom
  con líneas elegibles, forma/tamaño/posición, filtro CRT/scanlines/dot
  matrix con vista previa), Trucos en vivo, Mods, Jugadores (sala Local,
  expulsar), Controles, Peanuts (tarjetas Online/Local), Ajustes del menú.
  Disposición dos menús / uno a la derecha; apertura por bordes, botón
  táctil, Home del mando, −+ mantenidos, botón propio; navegación completa
  con mando y foco amarillo. [esqueleto: 5 pestañas]
- [ ] **Overlay/HUD y pop-ups** sobre el juego con los mismos campos y
  configuración. [pendiente]
- [ ] **Diálogos** de opción única con radio y «Predeterminado (…)» primero;
  diálogo «Construir igualmente» con el aviso exacto traducido cuando la
  versión no es la probada. [hecho en biblioteca y página de juego]
- [ ] **Temas**: Classic (sigue modo oscuro), Aurora, Black, Contours, Frost,
  GameArt, Glass, Horizon, Iridescent, Monochrome, Paper, Winter y Custom
  (fondo + acento); 15 colores `pn_*`; el juego, overlay, menús en juego y
  táctil no cambian con el tema. [hecho: 8 paletas exactas; pendiente:
  Frost, Glass, Iridescent, Monochrome, Custom, Classic oscuro, componentes]
- [ ] **Ayuda/logs/informes**: readiness, autotest, preguntas y respuestas,
  compartir/enviar log, informar de cómo corre un juego, logs con ID y causa
  en palabras, cuenta peanuts-native.dev (mis informes, novedades) solo con
  permiso. [pendiente]
- [ ] **Actualizaciones**: página con notas, changelog, canal beta, aviso en
  Home; en iOS comprobar + descargar IPA sin perder datos. [pendiente]

### 1.3 Motor C (`engine/`) → destino iOS

- [ ] **`engine/host/*.c`** (loader, main, thread, crash, probe, HLE Horizon
  ~50 `hle_*.c`): el mismo C para `arm64-apple-ios`; macros `PLAT_*` ya
  existen. `hle_movie_avc.c` (VideoToolbox) vuelve a entrar. [pendiente]
- [ ] **Ensamblador Mach-O original** (`entry.S`, `nvn_entry.S`,
  `nvn_thunks.S`): sin convertir a ELF; tablas HLE en secciones `__DATA` con
  `getsectiondata`. [pendiente]
- [ ] **`engine/gfx/nvn/*.c`** (interfaz NVN, grabación de comandos,
  present/pacing, captura): tal cual; reconciliar la interfaz `gpb_*` (hoy
  descrita en términos Vulkan) con el backend Metal (`mtl_*`). [pendiente]
- [ ] **`engine/gfx/tex/`** deswizzle CPU, `hle_vi.c`, `hle_nv.c`: C puro,
  tal cual. [pendiente]
- [ ] **`engine/peanuts/`**: importador C NSP/XCI/NCZ → `.nup` como librería
  estática; perfil en tiempo de ejecución (`profile.bin` PNPR, `profile_rt.c`,
  campos Metal ya previstos); runtime companion C++; `coop/` y `net/`
  (sockets POSIX, mbedTLS); servicios, graph, frametime, audiosync/voice,
  amiibo, shaderwatch, local. Fuera el bridge JNI (`peanuts_jni.c`) →
  Swift↔C. [pendiente]
- [ ] **`engine/mods/`** (ctgp, dbfz): portables pero enlazadas **estáticas**
  y registradas en tabla, sin `dlopen` de `.so` sueltas. [pendiente]
- [ ] **Terceros vendored** libvpx, dav1d, zstd, mbedTLS: ruta Apple conocida.
  [pendiente]
- [ ] **Descartar** `engine/gfx/vk_android/` entero (~150 archivos: replay
  Vulkan, memoria colocada, Turnip, FSR/DLSS-fake, LSFG/ZeroFG, EGL/GLES,
  Vulkan guest), `plat_android.c`, `front_android.c`, `movie_avc_android.c`,
  `engine/host/android/` (AAudio/MediaCodec/input Android) y todo JNI/Java.
  Cada mejora solo-Vulkan desde diciembre se decide caso a caso para Metal.
- [ ] **Reponer desde nxnative** (lo borrado el 2026-12-09):
  `plat_apple.h` completo; backend Metal NVN (`nvn_mtl.m`, `nvn_refl.m`,
  `host_msl.m`, `nvn_deswizzle_gpu.m`, `memstat.m`) adaptado a `gpb_*` y a
  los campos nuevos del perfil; `hle_gl.m`/`hle_vk.m` (juegos GL/Vulkan
  guest, si no esos perfiles quedan fuera también en iOS); front iOS DmIOS
  (`CAMetalLayer`, progreso, teclado software, táctil, GameController,
  CoreMotion, CoreHaptics, ciclo de vida) fundido como vista dentro de la
  app biblioteca; audio CoreAudio/AudioUnit + AAC AudioToolbox; cadena de
  shaders Metal; rewriter `--target apple` (ya soportado).
- [ ] **Deshacer supuestos Bionic** localizados: slots TLS → claves pthread
  sobre `tpidrro_el0`; `process_vm_*` → `vm_read_overwrite/vm_write`;
  `/proc/self/*` → `vm_region_64`/`task_threads`/`fcntl(F_GETPATH)`;
  `memfd` → `mach_vm_remap` (da el alias escribible que Android no tiene:
  cheats de código y pools NVN completos); sin tagging Scudo; handlers
  directos conviviendo con LiveContainer/debugger JIT.
- [ ] **Detección JIT/memoria**: sin JIT activo el loader no sella el texto y
  no arranca ningún juego; la app lo detecta y lo dice en español antes de
  cargar, no cae. Memoria ampliada comprobada en Ayuda. [pendiente]

### 1.4 Perfiles y switches

- [ ] **285 perfiles `games/<titleID>/`** tal cual (datos `game.tsv` con
  campos de la era iOS incluidos); host genérico único que los consume vía
  `profile.bin`, sin un binario por juego. [hecho: catálogo 282 en JSON;
  pendiente: consumo real por el host]
- [ ] Tablas grandes de kits (`kits/tables/<id>.tsv`) empaquetadas en el kit
  iOS; `vk_prewarm.bin` ignorado o con equivalente Metal de prewarm;
  `cheats/*.txt` viaja (Atmosphère). Perfiles validados solo en Android =
  no probados en iOS hasta correrlos; los heredados de nxnative parten con
  ventaja.
- [ ] **Switches `DM_*`** (~660) como contrato `env.txt` por juego generado
  por el menú: portables tal cual; `DM_VK_*`/`DMSH_VK_*` ignorados o
  mapeados a Metal y no mostrados; nuevos iOS de nxnative
  (`DM_GAME_PSO_MTL4`, defaults `<ios>|<mac>`) y de LiveContainer/JIT;
  «env.txt avanzado» editable como en Android. [pendiente]

### 1.5 Kits (dos sistemas, ambos viajan como datos)

- [ ] **Build kits zip**: manifiesto `kits-<versión>.tsv` firmado ECDSA
  P-256; lógica de `Kits.java` reimplementada en Swift (descarga solo con
  permiso, caché, pin durante el build, fixes, `min_app`/`baseline`);
  verificación con CryptoKit o el mismo Rust. [pendiente]
- [ ] **Kits `.pnk`**: ZIP estricto, `kit.toml` con digests y `[abi] needs`,
  `kit.sig` Ed25519, `kit.cert` de delegación, tres niveles de confianza,
  capacidades por nivel (un kit sin firmar no cambia filas que tocan código
  ni trae otro `patches.tsv`). Crates Rust puros a `aarch64-apple-ios`;
  sustituir JNI por **C ABI** con los mismos JSON; declarar nuestras
  `FEATURES` para que los kits compatibles entren y los demás se rechacen
  explicando por qué. Feed firmado + importar desde archivo; página de kits
  con versiones, qué trajo cada una y quién lo hizo; tests por familia GPU
  adaptados a Metal. [pendiente]
- [ ] Reglas de seguridad intactas: kit = solo datos (un `.py` dentro =
  rechazo), `patches.tsv` solo lo cambia un kit firmado, nada se descarga
  sin permiso, un kit puede dar de alta un juego solo-datos.
- [ ] **Mod kits y companions** con el mismo sistema de versiones/firma.
  [pendiente]

### 1.6 Packer: construir en el propio iPhone

Flujo idéntico al original, en proceso y sin ejecutar código del juego
(no necesita JIT; el JIT es para jugar):

- [ ] **Antes**: `prod.keys` propio validado (`header_key`,
  `key_area_key_application_00`, máx. 1 MB, error claro si faltan claves de
  la generación del juego); del firmware solo fuentes compartidas
  (`standard.ttf`, `nintendo_ext.ttf`) y lo mínimo.
- [ ] **Kit primero y fijado** durante todo el build; sin kit ni permiso, el
  build para antes de escribir nada y ofrece permitir descargas o usar kit
  desde archivo. Un kit por programa en juegos multiprograma.
- [ ] **Importar**: NSP/XCI/NSZ/XCZ → `.nup` con el importador C; carpeta
  dump o `.nup` tal cual; **modo directo NSP/XCI por defecto en iOS** (solo
  ExeFS, RomFS leído donde está: sandbox y espacio); archivos dañados
  nombrados; base/update/DLC como tarjetas; aviso si hay update/DLC más
  nuevo junto a un juego construido.
- [ ] **Reescribir código**: `patch_nso.py --target apple` + `sdk_patches` +
  `patches.tsv`, módulos `main/sdk/subsdk*` y NROs en runtime; rewrite key
  por módulo. Pack Android e iOS no intercambiables (el loader rechaza el
  target contrario).
- [ ] **Encontrar shaders**: `shader_split.py` + lectores de formato
  (RomFS, UE pak, CPK, UnityFS, ARC…), casado con `shader_map/pairs/facts`;
  el perfil manda o el build para.
- [ ] **Hacer shaders para este teléfono**: traductor C# Ryujinx NVN→SPIR-V
  (NativeAOT `ios-arm64`: **incógnita técnica nº 1**, a probar en CI) →
  cadena Apple de nxnative SPIRV-Cross → MSL con reescrituras → Metal.
  Reconciliar `DMSH_CHAIN` Peanuts↔nxnative para que las tablas del perfil
  sigan valiendo. Decisión: MSL compilado en el dispositivo con caché PSO
  (recomendado: sin Mac, sin subir datos) frente a metallib prehecho
  (exige Mac/CI por juego). `vk_delta.tsv`/`vk_prewarm.bin` se ignoran o se
  regeneran equivalentes.
- [ ] **Terminar**: gemelo `pack_ios.py` del orquestador (pack sin librería
  Vulkan, con librería Metal, rewrite apple, claves de pack iOS; RomFS
  fuera del pack; un pack nunca se comparte ni se sube).
- [ ] **CPython embebido + tools** como en Android: XCFramework iOS,
  capstone/lz4/zbic como extensiones arm64, todo en proceso sin fork/exec;
  helpers C (`dm_pack`, zbic, cra, spvn, rwspin, Yaz0) recompilados;
  degradar sin ellos, no romperse. SPIRV-Tools opcional.
- [ ] **Reuse incremental** tal cual (shaders con muestra de verificación,
  rewrite, split; topes de espacio 4 GB / 2 GB libres): es lo que hace
  viable construir en el iPhone y reanudar tras interrupción.
- [ ] **Cola e historial**: un build a la vez, etapas con nombre llano,
  progreso único, log compartible en zip, historial y tiempos, espera por
  calor/batería/juego en marcha, un fallo no bloquea al siguiente, kits por
  adelantado, fallos con causa en palabras e ID y Retry solo donde ayuda.
  En iOS: primer plano reanudable, pantalla encendida, aviso de mantener la
  app abierta y cargando si se puede.

### 1.7 Companion, local/coop, cheats/mods, saves, usuarios/Mii, amiibo, controles

- [ ] **Companion**: paquetes Eden Duo (`.dsmod.zip`) con el mismo runtime;
  mapa/equipo/objetos/misiones en vivo, táctil con háptica; gestión
  instalar/actualizar/quitar/volver de versión con checksum e instalar
  desde archivo sin internet; sin companion: stats en vivo en el panel.
  Presentación: **panel deslizable** sobre/junto al juego, tamaño y
  transparencia ajustables, gesto y mando. [esqueleto: interruptor]
- [ ] **Peanuts Local**: salas en la misma Wi-Fi desde el propio juego, IDs
  de jugador, pestaña Jugadores con expulsar (host), paquetes grandes por
  el enlace, reloj del host; mismo protocolo que Android si es viable para
  jugar contra Thor/Retroid. **Online**: superficie apagada como Android
  hasta que Nextendo reviva; sin TLS `nn::ssl` no hay online de consola
  real hoy y Local no depende de eso. [pendiente]
- [ ] **Mods y cheats**: añadir desde archivo/zip/carpeta (Atmosphère,
  Ryujinx, `.pchtxt`, IPS, cheats de código, `.mncf`), interruptor por mod
  en página y en menú rápido, orden (cuál gana), mods de DLC, hooks
  (exlaunch/Cobalt con SD virtual, enlazados estáticos), construcción
  propia para mods de código y Play espera a que esté, shaders del mod
  traducidos una vez, cheats en vivo con recarga y campos numéricos,
  reencuentro tras actualizar el juego verificado antes de escribir,
  exportar cheats en formato Atmosphère, catálogo «Get mods» desde las webs
  de los autores y mod kits firmados (CTGP Deluxe: conversión en el
  dispositivo si el conversor es portable; si no, marcado pendiente).
  [esqueleto: botón]
- [ ] **Saves**: por juego y por usuario — copia, restaurar, importar
  (también de emuladores, con comparación/migración), copiar a otro usuario,
  borrar; carpeta de partidas con bookmark (Archivos/iCloud) una subcarpeta
  por title ID para sincronizar, copia primero sin borrar y pregunta si
  difieren, archivos de trabajo documentados; copia en caliente con
  guardián y línea de tiempo. [esqueleto: botones]
- [ ] **Usuarios**: foto de galería o dibujada, «¿Quién juega?» al abrir y
  antes de lanzar por acceso directo, partidas separadas. **Miis**: lista
  dibujada desde el firmware propio, editor completo, importar de otros
  emuladores, foto del Mii como imagen de usuario. [pendiente]
- [ ] **amiibo**: apagado por defecto, interruptor global y por juego,
  soporte virtual sin claves (importado con datos descifrados o de la lista
  con BD offline `amiibo_db.tsv`), área de aplicación por juego, tarjeta/
  pestaña en juego cuando el juego busca uno, fotos configurables. Sin NFC
  real: se coloca por software, que es el modelo del original. [pendiente]
- [ ] **Mando físico**: dibujo en vivo como es de verdad, test de botones,
  ventana de jugadores (consola = jugador 1, unirse con L+R), Bluetooth
  (USB no prometer en iPhone), mapeo por intercambio, rumble donde exista,
  sensibilidad de movimiento, etiquetas Xbox, Back como −, orden de
  mandos. [pendiente]
- [ ] **Mando táctil completo**: cada botón/stick/cruceta por separado
  (arrastrar, 0,5×–4×, ocultar, resetear), editor a pantalla completa sobre
  rejilla con fondo (último juego/foto/oscuro), modo probar, botones
  mostrados, Home/Capture opcionales, botones combinados, sticks que nacen
  bajo el pulgar o giran la cámara, invertir stick derecho, sensibilidad,
  opacidad/color por botón, cruceta en cruz o separada, háptica con fuerza,
  ocultar tras no tocar, botón mostrar/ocultar, ajustar a pantalla,
  espaciado/desplazamiento, rejilla y snap; layout por juego o global,
  layouts del kit, compartir `.pnc`, importar RetroArch/ARMSX2, skins;
  herencia global → juego. [esqueleto: opacidad/vibración]

## 2. Orden de piezas (fases, sin recortar funciones)

Cada fase termina verificada antes de darla por hecha; nada a medias se
presenta como terminado. Verificación común: **CI macOS** compila la app y
empaqueta **IPA sin firmar para LiveContainer**; la **prueba en el iPhone
17 Pro de Sebastián es la decisiva** (instalar en LiveContainer, JIT por
SideInstaller, memoria ampliada; si cae, log + `.ips` desde la propia app).
Sin Mac local: todo build iOS pasa por CI.

### Fase 0 — Reunión de fuentes y compilación vacía
- [tanda 4] Puente Swift<->motor (`engine/puente/PeanutsMotor.h/.c`, stub
  veraz), target motor separado en xcodegen y CI con `engine/**`: hechos.
  Inventario exacto y drift en `audit/motor-reunion.md` +
  `engine/manifests/`. **Copia de upstream a `engine/` bloqueada** por
  comprobación de seguridad de ejecución hasta autorización expresa de
  Sebastián para ese paso; sin copiar ni una línea a medias.
- Fork de trabajo fijando versiones: núcleo Peanuts 0.2.3 + implementación
  Apple de `plat.h` (en el nxnative actual no hay `plat_apple.h` único),
  backend Metal y front de nxnative de fecha cercana; no perseguir upstream
  durante el port.
- Reconciliar interfaz `gpb_*`, campos del perfil y `DMSH_CHAIN`.
- Dependencias: ninguna previa. Verifica: compila y enlaza un host genérico
  vacío para `arm64-apple-ios26` en CI; IPA instala y abre en LiveContainer.
  Aquí se mide la deriva Peanuts↔nxnative.

### Fase 1 — Launcher completo en español (menú y funcionalidad)
- Setup 4 pasos + readiness, biblioteca 5 vistas con filtros/orden/Find/
  Continue/New, página de juego 12 áreas, ajustes 10 secciones + buscador,
  Advanced/switches, temas completos, usuarios, diálogos «Predeterminado»,
  almacén de ajustes con claves originales, carpetas con bookmarks,
  catálogo y lista de juegos.
- Dependencias: fase 0 solo para el IPA; la UI no espera al motor.
- Verifica: CI verde + recorrido completo en el iPhone comparando pantalla
  a pantalla con el original (vídeo y auditoría); un área que aún no
  ejecute existe y dice la verdad.

### Fase 2 — Kits `.pnk` e importador (datos, bajo riesgo)
- Rust `.pnk` a iOS con C ABI y `FEATURES` propias; build kits zip en Swift;
  importador C sin JNI (keys/probe/iconos/fuentes, modo directo).
- Dependencias: fase 1 (páginas de kits/importar). Verifica: tests Rust en
  CI macOS + `aarch64-apple-ios`; probe/install/diff con un `.pnk` real;
  importar claves/firmware/dump propio en el iPhone sin que salgan de él.

### Fase 3 — Primer juego en pantalla
- Host genérico + backend Metal + front DmIOS dentro de la app; un perfil
  heredado y ligero con shaders preparados; controles táctiles y mando,
  audio CoreAudio, menús en el juego (sesión + rápido), overlay, saves por
  usuario, pausa real y copia en caliente.
- Dependencias: fases 0–2. Verifica: frame loop y partida jugable en
  LiveContainer en el 17 Pro, con log y `.ips` si cae; detección JIT/
  memoria en español antes de cargar. Sin prometer fps: se mide en el
  dispositivo.

### Fase 4 — Construcción completa en el iPhone
- CPython embebido + tools, `patch_nso --target apple`, split, traductor C#
  NativeAOT iOS (si no sale, plan B antes de seguir), cadena Metal
  SPIRV-Cross→MSL→Metal con compilación en dispositivo y caché PSO,
  `pack_ios.py`, reuse, cola reanudable e historial en español.
- Dependencias: fases 2–3. Verifica: importar → construir → jugar un juego
  propio sin ordenador; rebuild con reuse; interrupción y reanudación;
  memoria/calor vigilados en LiveContainer.

### Fase 5 — Paridad completa de funciones
- Companion en panel con gestión de paquetes; mods/cheats completos con su
  construcción y catálogo/mod kits; Miis y editor; amiibo virtual; mando
  táctil editor completo y `.pnc`; Peanuts Local con protocolo compatible;
  enlace con PC por Wi-Fi; ayuda/logs/informes; actualizaciones con notas y
  beta; accesos directos/widgets si LiveContainer lo permite; MetalFX como
  reescalador; frame generation solo si existe método real en Metal.
- Dependencias: fases 3–4. Verifica: cada función Android portada o
  declarada en §4 con motivo; prueba en el iPhone función a función.

### Fase 6 — Catálogo
- Los 285 perfiles por humo en iOS (arranca / frame loop / jugable), estado
  por juego visible en la biblioteca, prioridad a los que Sebastián juega
  (FC 27 incluido). Perfiles GL/Vulkan guest solo si `hle_gl/hle_vk` se
  repusieron. Verifica: estado marcado por juego, sin heredar el «funciona»
  de Android.

## 3. Riesgos e incógnitas que el orden anterior respeta

1. NativeAOT `ios-arm64` del traductor C# de shaders (fase 4).
2. Reconciliación de la cadena de shaders Peanuts↔nxnative y validez de las
   tablas de perfil contra ella (fases 0/4).
3. JIT/W^X en LiveContainer + SideInstaller y memoria compartida (perfiles
   con reservas de ~4 GB; juegos pesados justos aun con memoria ampliada).
4. Compilación MSL en el dispositivo: tiempo/memoria del primer arranque.
5. CPython iOS + extensiones nativas empaquetados sin fricción en la IPA.
6. Deriva de APIs Peanuts↔nxnative desde el borrado de diciembre (fase 0).
7. Depurar crashes del host sin Mac local: logs ricos en la app y exportar
   log + `.ips` desde el menú.

## 4. Lo que NO puede ser idéntico por iOS y su equivalente fiel

| En el original Android | En iOS (equivalente, sin fingir) |
|---|---|
| Segunda pantalla física (companion, stats, menús abajo, intercambiar pantallas, brillo y CRT de la inferior) | Panel deslizable en la misma pantalla con el mismo runtime y gestión; stats como tarjeta del panel; sin «abajo» que fingir |
| Drivers GPU Turnip descargables por familia Adreno | No hay drivers: fila informativa Metal (backend, iOS/Metal, memoria ampliada/JIT); ningún selector falso |
| Replay Vulkan y mejoras solo `vk_android` (FSR/DLSS-fake, gates PSO Vulkan) | Backend Metal de nxnative; MetalFX como reescalador; cada mejora se reimplementa o se declara fuera |
| Frame generation LSFG con `Lossless.dll` propio | Sin DLL de Windows: solo si hay método real en Metal (MetalFX/generador propio), con la misma interfaz de ajustes; si no, fila honesta |
| Acceso a todos los archivos, rutas `/storage/…`, microSD | Selectores de documentos, bookmarks con alcance de seguridad y carpeta de la app en Archivos; modo directo NSP/XCI por defecto |
| Builds en segundo plano, servicio `:pack`, «solo mientras carga»/nocturno con la app cerrada | Primer plano reanudable por etapas (reuse), pantalla encendida, cola visible; el diseño ya tolera interrupciones |
| Autoactualización del APK instalando encima | Comprobar versión + notas + descargar IPA nuevo para LiveContainer sin perder datos |
| Temperatura del SoC en °C y potencia en W | Estado térmico de iOS y lo medible (fps, frametime, memoria, batería); ninguna cifra inventada |
| NFC de consola para amiibo | Colocación virtual por software desde lista/importados, como ya hace el original; sin lector NFC |
| Procesos separados `:game`/`:readiness` | Un solo proceso: pausa y menús sobre el host en marcha |
| ADB en depuración, enlace PC por USB | Enlace con el PC por red local Wi-Fi |
| Mandos USB, orden de mandos del sistema | Bluetooth con GameController; USB no se promete en iPhone |
| Accesos directos de escritorio y `.nutshell` para frontends | App Intents/widgets según permita LiveContainer, fase tardía y no bloqueante |
| Syncthing para la carpeta de partidas | Carpeta con bookmark en Archivos/iCloud Drive con el mismo papel |
| TV/monitor como segunda pantalla | AirPlay como espejo, fase tardía; no es companion |
| Peanuts Online (Nextendo) | Apagado también en Android: superficie informativa hasta que reviva; no se inventa un online |

## 5. Criterio de «exactamente el original»

La traducción está completa cuando, pantalla a pantalla y función a función,
la app iOS en español hace lo mismo que Peanuts Native v0.2.3-1 en Android
—setup, biblioteca, página de juego, ajustes, construir en el teléfono con
kits firmados, jugar con menús en el juego, companion en panel, mods/cheats,
saves, usuarios/Miis, amiibo, controles, Local, temas, ayuda/logs y
actualizaciones— con las únicas diferencias de la tabla §4, verificada en CI
macOS (IPA sin firmar) y, decisivamente, en el iPhone 17 Pro de Sebastián en
LiveContainer. Hasta entonces cada pieza se marca hecho/en curso/pendiente
en esta checklist, sin recortar funciones ni prometer fechas o fps.
