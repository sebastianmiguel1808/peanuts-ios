# Peanuts Native Android — inventario de menú y funcionalidad, y mapeo a iOS

Auditoría del clon en `upstream/peanuts-native`, versión **0.2.3** (`VERSION`), hecha el 2026-12-27.
Alcance: `app/src/main/java/dev/peanuts/**` y `app/src/main/res/**`, contrastado con `README.md` y
`peanuts-docs/players/**`. No se ha modificado código upstream.

Objetivo de Sebastián: port a iOS con **el menú todo y la funcionalidad**, launcher **en español**,
en su iPhone 17 Pro dentro de **LiveContainer**, JIT con SideInstaller y memoria ampliada.
Calidad original/máxima por defecto y todo cambiable desde el launcher (regla DmIOS ya establecida).

---

## 0. Magnitud real (para planificar, no para asustar)

| Paquete `dev.peanuts.*` | Archivos | Líneas | Qué es |
|---|---:|---:|---|
| (raíz) | 5 | 951 | `Bridge` (puente launcher↔host), `PeanutsPrefs`, `GameHold`, `GameReturn`, `InternalBroadcast` |
| `amiibo` | 13 | 2.308 | Soporte virtual, importar, tarjeta/pestaña en juego |
| `app` | 164 | 39.019 | Núcleo heredado de Banana/nxnative-Android: biblioteca base, página de juego base, ajustes por juego, saves, packs, drivers, overlay, mandos |
| `build` | 64 | 19.381 | Pipeline de construcción en el dispositivo, cola, kits `.pnk`, logs, reutilización incremental |
| `companion` | 17 | 3.059 | Companion de segunda pantalla (formato Eden Duo) |
| `controllers` | 10 | 3.415 | Página de mandos, unir jugadores, dibujo en vivo del mando |
| `ctl` | 14 | 2.971 | Control en vivo del juego en marcha + enlace con el PC (builder) |
| `display` | 4 | 330 | Rotación, modo de pantalla en marcha |
| `folders` | 4 | 509 | Tipos de carpeta de la biblioteca y medios de frontends |
| `importer` | 1 | 18 | Puente nativo del importador |
| `ingame` | 29 | 5.691 | Menú de juego + menú rápido + pantalla inferior en juego |
| `launch` | 7 | 1.013 | Accesos directos, recientes, tiempo jugado, entrada de frontends |
| `local` | 18 | 3.716 | Peanuts Local: juego local por Wi-Fi (salas) |
| `mii` | 12 | 3.180 | Miis: lista, editor, dibujo desde el firmware, importar |
| `mods` | 31 | 8.845 | Mods y cheats: importar, catálogo, `.mncf`, orden, kits de mods |
| `online` | 26 | 4.537 | Peanuts Online (Nextendo): cuenta, amigos, historial — **apagado, ver §12** |
| `overlay` | 10 | 1.419 | HUD de rendimiento (fps, frametime, temperatura) |
| `pack` | 5 | 1.098 | Importar/actualizar packs hechos en PC u otro teléfono |
| `play` | 2 | 199 | Modos de juego (online/local) |
| `screens` | 3 | 379 | Roles de pantalla, imagen de TV |
| `settings` | 3 | 1.185 | Secciones Companion/Mods dentro de Ajustes |
| `setup` | 1 | 114 | Pasos de la configuración inicial |
| `shaders` | 3 | 199 | Vigilancia de shaders del host |
| `smooth` | 4 | 215 | Smooth Experience (arranque limpio sin logs) |
| `touch` | 16 | 3.301 | Mando táctil en pantalla: editor, layouts, skins, `.pnc` |
| `ui` | 148 | 42.343 | Toda la interfaz Peanuts: Home, página de juego, Ajustes, temas, kits, acerca de… |
| `update` | 9 | 1.205 | Actualización de la app (APK, beta, notas) |
| `users` | 15 | 2.136 | Usuarios, fotos, «¿Quién juega?» |
| **Total launcher** | **638** | **152.736** | Java, sin contar el host C (`engine/`, `dm/`) ni el packer |

Recursos (`res/`): 227 drawables (iconos propios `pn_*`), 22 animaciones, temas en
`values/peanuts_themes.xml` + `peanuts_parts.xml` + `peanuts_classic_colors.xml`, y apenas
**17 strings en XML** (`strings.xml` 16 + `peanuts_ingame.xml` 1): **casi todo el texto está
hardcodeado en inglés dentro del Java**. En iOS eso significa: no hay un `strings.xml` que traducir;
hay que escribir la UI en español desde el principio (`Localizable.xcstrings` con `es` como base),
conservando las claves internas en inglés para compatibilidad de ajustes/perfiles.

Conclusión de magnitud: no es «una pantalla de menú», es un launcher completo de ~153k líneas.
El port iOS debe replicar **superficie y comportamiento**, no traducir archivo a archivo:
SwiftUI + un núcleo Swift compartido, reutilizando host/perfiles/kits del upstream.

---

## 1. Arranque y configuración inicial (Setup)

**Android** (`ui/SetupPage`, `ui/SetupPeanut`, `setup/SetupSteps`, `app/ReadinessActivity`):
- Primera vez: una pregunta por pantalla, el cacahuete se va abriendo («cracking») según avanzas.
- Pide, en orden: acceso a todos los archivos, **claves** (`prod.keys`), **carpeta de juegos**,
  **firmware** (carpeta o `.zip`). Claves y firmware son obligatorios antes de la primera construcción.
- «Más tarde» para claves/firmware; salida alternativa si el selector de carpetas del teléfono no muestra nada.
- Tras actualizar la app, el Setup sigue funcionando y los juegos construidos se quedan.
- **Readiness check**: comprobación del dispositivo (Android, GPU/Vulkan, RAM, drivers) con veredicto.
- «¿Quién juega?» al abrir (si hay varios usuarios) — ver §10.
- Smooth Experience: los juegos arrancan con su carátula, sin logs ni avisos; los mensajes de
  tester solo en Developer view. Pantalla de arranque configurable, aviso «Preparing graphics».

**iOS**: `SetupView` SwiftUI paso a paso en español: bienvenida → importar `prod.keys` con
`UIDocumentPicker` → importar firmware → elegir carpeta de juegos (bookmark con alcance de
seguridad, persistido) → comprobación del dispositivo (chip A19 Pro, iOS, RAM libre, memoria
ampliada activada en LiveContainer, JIT disponible vía SideInstaller) con semáforo claro.
Sin «acceso a todos los archivos»: en iOS todo entra por selector de documentos o por la carpeta
de la app en Archivos (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`), que en
LiveContainer es la vía práctica para meter dumps grandes.

## 2. Biblioteca / Home

**Android** (`ui/Library` 4.078 líneas, `HomeViews`, `HomeFilters`, `HomeShelf`, `HomeDock`,
`HomeOrder`, `HomePinch`, `GameSearch`, `LetterRail`, `LibraryScanner/Walk/Sort/Settings`,
`folders/*`, `launch/*`):
- **5 vistas**: Grid (carátulas con nombre), Row (tira, elegido grande a la izquierda),
  Compact (lista: carátula pequeña, nombre, estado en palabras, tiempo jugado),
  Carousel (elegido grande en el centro), Covers (muchas carátulas pequeñas sin nombre).
  Botón View rota entre ellas; pellizco cambia columnas en Grid/Covers; en tablet/plegable
  se parte en dos (carátula y datos a la izquierda, rejilla a la derecha).
- **Filtros** por estado (chips solo si hay juegos en ese estado; L/R del mando los recorre),
  **orden** (último jugado, nombre, añadidos recientemente, tiempo jugado; agrupado o no),
  **Find** (buscador), salto por letra, secciones **Continue** y **New**.
- Botones Find / Sort / View / **Build all** en cabecera o en dock inferior (móvil vertical).
- Cada tarjeta: carátula (propia o de frontend ES-DE/Cocoon), estado (listo, por construir,
  actualización nueva disponible junto al juego construido, etc.), tiempo jugado.
  Toque = jugar (o construir si falta); **mantener pulsada la carátula = página del juego**.
  La carátula «se levanta» y crece hasta la pantalla de arranque del juego.
- Varias carpetas de juegos/actualizaciones/DLC (teléfono + microSD) en una sola biblioteca;
  carpetas tipadas: juegos, updates/DLC, builds, saves, frontend, imágenes de frontend.
- Accesos directos en el escritorio por juego (con su carátula), dinámicos con los 3 últimos
  jugados, carpeta Frontend con archivos `.nutshell` para ES-DE/Daijisho/etc.
- En la segunda pantalla: el juego enfocado, su construcción o el logo, con los botones del mando.

**iOS**: `LibraryView` SwiftUI con las mismas 5 vistas (Grid = `LazyVGrid`, Compact = `List`,
Row/Carousel = `ScrollView` horizontal con snap, Covers = rejilla densa), buscador
(`.searchable`), chips de filtro, menú de orden, secciones Continue/New, gesto de pellizco
para columnas. Mantener pulsado → página del juego; toque → jugar/construir. Carpetas con
bookmarks persistidos (juegos, updates/DLC, builds, saves); escaneo en segundo plano con
`Task` y progreso. Accesos directos: App Intents / widgets de iOS (limitado en LiveContainer:
dejarlo como fase posterior, no bloqueante). Sin segunda pantalla: la «tarjeta del juego
enfocado» es la propia cabecera de la página del juego.

## 3. Página de un juego

**Android** (`ui/GamePage` 1.461 líneas, `ui/GameAreas`, `ui/GameSheet`, `app/GameSettings`,
`app/GamePagePort`): juego a la izquierda, áreas a la derecha (en móvil, tiles); se abre
manteniendo la carátula o con Y rápido. Áreas (`GameAreas.ALL`, en este orden):

| Área | Filas / contenido |
|---|---|
| **Graphics** | Driver: GPU driver. Picture: Resolution, Window, 3D scene, Console mode (Docked/Handheld), Resolution scale 0,5×–2×, Upscaler (Nearest/Bilinear/FSR 1/SGSR 1/Native/GSR 2/FSR 3.1 según juego), Motion clarity, Sharpness, FSR sharpness, Display, Aspect ratio. Speed: Frame rate cap, Hold 60 fps, Full game speed, Dynamic resolution, Frame generation |
| **Mods & Cheats** | Ver §8 |
| **Saves** | Back up saves, Restore saves, Import save, Copy to another user, Delete save data; por usuario |
| **Game options** | Switch 2 Edition, Full vegetation, Hidden layers off, Cheats on/off, Cheat files, Link Play, Game language, amiibo on/off, interruptores propios del perfil, hora del día en juegos con ciclo día/noche |
| **Controls** | Rumble, Button mapping, On-screen controller (de este juego), Controller layout (Standard/Yours/del kit), Motion sensitivity, etiquetas Xbox |
| **amiibo** | Ver §10 |
| **Companion** | Companion instalado/versión, Show the companion, qué muestra la segunda pantalla |
| **Build** | Base, update y DLC como tarjetas; Build/Rebuild/Prepare again, dónde va, cuánto tarda, log |
| **Files** | Export pack…, Import pack…, Folders, Add to home screen, carátula/banner propios |
| **Help** | Played (tiempo), Try again, Share log, Share build log, Report how it runs…, title ID, detalles |
| **Peanuts Online** | Solo si Nextendo conoce el juego (apagado, §12); junto a la tarjeta de Peanuts Local |
| **Advanced** | GPU timing, Instanced draws, Classic render passes, Background pipelines, RAM saver, Use fast cores, Pause on return, Advanced switches, Extra environment |

Sin perfil para el juego: la página muestra solo Saves y Storage, con aviso de que el juego
no está en esta build. Lo no fijado por juego sigue a Ajustes globales; la recomendación del
perfil va antes que el defecto global.

**iOS**: `GamePageView` con las mismas 12 áreas como secciones/tarjetas en español
(Gráficos, Mods y trucos, Partidas, Opciones del juego, Controles, amiibo, Companion,
Construir, Archivos, Ayuda, Online, Avanzado), mismos valores y mismas reglas de herencia
(juego > recomendación del perfil > global). Por defecto: calidad original/máxima
(resolución original, sin recortes) y todo cambiable aquí, como manda la regla DmIOS.

## 4. Ajustes globales — 10 secciones

**Android** (`ui/SettingsPage` 1.302 líneas, `ui/SettingsSections`, `ui/SettingsSearch`,
`ui/SettingsHelp`, `app/LibrarySettings`): hub de secciones, **un buscador para todo**,
la segunda pantalla explica cada fila (en móvil, la explicación va bajo el título).
Secciones y filas exactas (`SettingsSections.ALL`):

1. **Library** (`library`) — Folders: Game folder, Update and DLC folder, Build folder,
   Saves folder, Frontend pictures, Frontend folder, Add folder, Folders, Rescan.
   Builds: Only while charging, Overnight. PC: Ignore PCs.
   Space: Load NSP/XCI directly, Free up space, Storage. Play time: Played.
2. **Console** (`console`) — Keys and firmware: Keys, Firmware.
   Language: Console language. Clock: Time of day.
3. **Graphics** (`graphics`, valores por defecto para todo juego) — Driver: GPU driver.
   Picture: Console mode, Resolution, Resolution scale, Upscaler, FSR sharpness, CRT filter,
   CRT filter on the bottom screen, Dynamic resolution.
   Speed: Frame rate cap, Frame generation, Frame generation options, Use fast cores,
   Learn shaders while playing, Overlay.
4. **Controls** (`controls`) — Controllers: Controllers. Touch: On-screen controller.
   In game: Controller: in-game panel, Quick menu button.
5. **Screens** (`screens`) — Second screen: Bottom screen, Games without a companion,
   Swap screens, Match main screen brightness. Companion: Companion beside the game,
   Companion on a TV. TV: TV and monitors. Display: Screen rotation, Arrange screens,
   Keep the screen on while preparing.
6. **Users** (`users`) — Users, Miis, amiibo + amiibo pictures.
7. **App** (`app`) — For your games: Build kits, Companions. Look: Home view, Theme.
   Feel: Haptics, Motion (reducido), Sounds (sonidos de menú).
   Pop-ups: Pop-ups, Place in games, Pop-up time, Pop-up size, Pop-ups at once, Pop-up sound.
   In-game panel: Mods tab. Updates: App update, Check for updates, Changelog, Beta updates,
   Mod kits. Account: peanuts-native.dev, My reports, Report updates.
   Extras: Smooth Experience, Start screen, Preparing graphics notice, Graphics driver notice,
   Play with other apps' sound.
8. **Help** (`help`) — Checks: Readiness check, Graphics self-test.
   Questions and logs: Questions and answers, Share log, Send log.
9. **Developer** (`developer`) — Testing: Advanced, Tester settings, ADB control (debug),
   Developer view.
10. **About** (`about`) — La app, lista de juegos incluidos (con buscador y página por juego),
    créditos, licencias, «Peanuts cracked» (contador/logro interno), versión.

**Advanced** (dentro de Developer y por juego): interruptores del host con nombre llano,
«Try this if…», valor **Auto** por defecto (nada escrito; decide app/perfil), chips de valores,
buscador por nombre o por nombre `DM_`, grupos Experimental y Developer, Reset all.
El catálogo es enorme: `peanuts-docs/reference/advanced_settings.tsv` 665 líneas y
`env_switches.tsv` 663 líneas. Lo fijado se escribe en el log (`[adv]`) y `env.txt` /
Extra environment gana sobre esta página.

**Claves de preferencias** (muestra de `app/Prefs.java` + `PeanutsPrefs.java`, se conservan
tal cual en iOS para compatibilidad): `home_view`, `library_sort`, `console_mode`, `fps_cap`,
`gpu_driver`, `keys`, `firmware_dir`, `game_dir`, `build_dir`, `dlc_dir`, `frontend_dir`,
`build_only_charging`, `build_overnight`, `direct_nsp`, `kits_ahead`, `kits_mobile`,
`companion`, `companion_beside`, `companion_brightness`, `bottom_screen`, `amiibo_when`,
`menu_layout`, `panel_size`, `panel_text`, `panel_pad`, `mods_tab`, `cheats_on`, `lsfg`,
`fg_choice`, `dlss_mode`, `dlss_sharp`, `drs2`, `gfx_quality`, `overlay`, `beta_updates`,
`haptics_off`, `motion_reduced`, `mix_audio`, `learn_shaders`, `developer_readout`, etc.

**iOS**: `SettingsView` SwiftUI con las 10 secciones en español (Biblioteca, Consola, Gráficos,
Controles, Pantallas, Usuarios, App, Ayuda, Desarrollador, Acerca de), buscador global de
ajustes, explicación bajo cada fila, y las mismas claves internas guardadas en un almacén
propio (JSON/plist en la carpeta de la app, no `UserDefaults` a secas: en LiveContainer el
contenedor puede cambiar y los ajustes deben viajar con los datos del juego).
Adaptaciones obligadas:
- **GPU driver → Metal**: no hay Turnip ni drivers descargables; la fila pasa a informar del
  backend Metal, versión de iOS/Metal y estado de memoria ampliada/JIT. Nada de fingir drivers.
- **Screens** sin segunda pantalla: Companion junto al juego (panel), rotación, mantener
  pantalla encendida preparando; fuera Swap screens/TV como tal (AirPlay = espejo, fase posterior).
- **ADB control** → control por red local / enlace con el PC (§13), sin adb.
- **App update**: en LiveContainer no se autoactualiza un IPA; la página comprueba versión,
  muestra notas y enlaza/descarga el IPA nuevo para reinstalar sin perder datos.

## 5. Menú en el juego (dos menús)

**Android** (`ingame/*` 29 archivos, `app/InGamePanel`, `app/InGamePeanuts`, `app/SidePanel`,
`overlay/*`): el juego sigue corriendo detrás de ambos.
- **Menú de juego** (izquierda, la sesión): carátula, nombre, versión, tiempo jugado;
  Back to the game, Pause the game (congela reloj/gráficos/hilos/audio hasta tocar),
  Quick menu, Back up the save (copia en caliente, con fecha de la última), Button mapping,
  Share log, Stop the game (confirma, «Keep playing» primero; se pierde lo no guardado).
- **Menú rápido** (derecha, pestañas en raíl): **Performance** (fps actual, frametimes, potencia,
  temperatura; Limit con slider, Let the game decide, Full speed below 60, Hold 60,
  Console mode, Resolution, Upscaler+Sharpness, Dynamic resolution 30%–Off,
  Frame generation Off/ZeroFG/LSFG + objetivo, interruptores del juego),
  **Display** (overlay Off/Minimal/Normal/Full/Custom con líneas elegibles —1% low, frametime,
  frame gen, memoria—, estilo/posición/tamaño; Shape Fit/Stretch/Fill, Size 50–100%,
  Position, Arrange screens; Screen filter CRT/scanlines/dot matrix con vista previa en vivo),
  **Cheats** (un interruptor por cheat, en vivo, All off), **Mods**, **Players** (solo en sala
  Local: host marcado, expulsar), **Controls** (Player 1, Button mapping dibujado, Rumble,
  Motion sensitivity, On-screen controls Auto/On/Off + opacidad/tamaño/Edit layout, Log over
  the game), **Peanuts** (tarjeta Online/Local), **Menu settings** (tamaño/texto del menú,
  Opens as, vibración/sonidos/movimiento reducido, Start paused).
  Casi todo aplica al instante y se guarda para el próximo arranque; lo que no, dice «next start».
- **Disposición**: Two menus (defecto), One menu at the right, o Bottom screen (segunda pantalla).
  Apertura: Home del mando, − y + mantenidos, deslizar desde bordes, pulsación larga del botón
  mostrar/ocultar táctil, botón propio configurable. Navegación completa con mando (foco amarillo).
- **Overlay/HUD** aparte: píldora con fps, frametime, 1% low, temperatura del SoC, frame gen;
  pop-ups que entran sobre el juego (posición, tiempo, tamaño, cuántos a la vez, sonido).
- Tarjetas en vivo en la pantalla inferior: stats, sesión, guardados (línea de tiempo),
  jugadores, Online, «Doctor» (diagnóstico), filtros.

**iOS**: misma pareja de menús como capas SwiftUI/UIKit sobre la vista Metal del host, en una
sola pantalla: menú de juego desde la izquierda, menú rápido desde la derecha, o un solo menú
(configurable igual que Android). Apertura: deslizar desde bordes, botón táctil flotante,
Home del mando / −+ mantenidos (GameController), botón propio. Pausa real del host,
copia de partida en caliente, compartir log con la hoja de compartir de iOS.
Frame generation: ZeroFG es portable en concepto; LSFG (lsfg-vk) no — en iOS toca MetalFX
o un generador propio sobre Metal; la fila se mantiene con los métodos que existan de verdad.
Overlay con `CADisplayLink`/contadores Metal; temperatura vía `ProcessInfo.thermalState`
(iOS no da grados del SoC: se muestra estado térmico, sin inventar cifras).

## 6. Companion (segunda pantalla)

**Android** (`companion/*`, `settings/CompanionSection`, `ui/KitsPage`): paquete formato
Eden Duo (`.dsmod.zip`); mapa/equipo/objetos/misiones leídos en vivo del juego, táctil,
con háptica. Ajustes › App › Companions: instalar/actualizar/quitar/volver a una versión,
descarga verificada por checksum, Install from file sin internet. Juego sin companion:
stats en vivo, carátula, o dejar la pantalla a Android. También: junto al juego en la misma
pantalla, en TV, intercambiar pantallas, brillo de la segunda pantalla, filtro CRT también ahí.

**iOS (una pantalla)**: el companion se convierte en **panel deslizable** sobre/junto al juego
(desde el menú rápido o deslizando), con el mismo runtime de paquetes si es portable, y la
misma gestión (instalar desde archivo, versiones, checksum). Stats en vivo como tarjeta del
panel cuando no hay companion. Es la adaptación con más trabajo de diseño: en el iPhone no
hay «abajo», así que el panel no debe tapar el juego más de lo necesario (transparencia,
tamaño ajustable, abrir/cerrar con gesto y con mando).

## 7. Importar y construir

**Android** (`build/*` 64 archivos, `pack/*`, `app/Nsp/Nup/Pack*`, `ui/BuildsPage`,
`ui/Kit*`, `ui/PackImportUi`):
- Entradas: NSP, XCI, NSZ/XCZ comprimidos, carpeta dump; base + update + DLC como tarjetas.
  NSP/XCI directos sin segunda copia si se activa. Archivos dañados nombrados al importar.
- **Build** en el dispositivo: importa, reescribe el código ARM64, traduce shaders, instala
  companion. 5–40 min en la Thor según juego. Barra de progreso única con porcentaje que
  sigue al tiempo, etapas con nombre llano, log compartible en un zip, historial de builds.
- **Build kits `.pnk`** firmados (Ed25519, feed verificado, revocación): tablas del juego sin
  código; se descargan solo con permiso; cada kit dice qué trajo cada versión y quién lo hizo;
  tests del kit por familia de GPU. Página Build kits and companions con versiones.
- **Cola de builds**: uno tras otro, espera por calor/batería/juego en marcha, un fallo no
  bloquea al siguiente; Only while charging y Overnight; kits por adelantado (`KitsAhead`).
- **Incremental**: cada etapa conserva lo hecho por entradas exactas; tras actualizar la app,
  solo se preparan los shaders cambiados (delta). Rebuild recomendado tras actualizar.
- **Import pack**: pack hecho en PC u otro teléfono antes de la primera construcción;
  exportar pack. Enlace con el PC: el builder de escritorio construye y copia por USB/red.
- Fallos con causa en palabras, ID propio y Retry solo donde reintentar ayuda; aviso si hay
  update/DLC más nuevo junto a un juego construido (un toque lo integra).

**iOS**: mismo flujo en español (Importar → Construir → Jugar), con las restricciones reales:
sin procesos en segundo plano largos en LiveContainer → la construcción es en primer plano,
reanudable por etapas (el diseño incremental de Peanuts ayuda justo aquí), con aviso de
mantener la app abierta, pantalla encendida y, si se puede, cargando. Kits `.pnk`: verificar
firma Ed25519 en Swift (CryptoKit) igual que Android; descarga solo con permiso.
Shaders: la traducción NVN→Metal es la del host nxnative/DmIOS, no la cadena Vulkan/Turnip.
Import pack y enlace con PC por red local (Wi-Fi) en vez de USB.

## 8. Mods y cheats

**Android** (`mods/*` 31 archivos, `app/Cheats*`, `app/ModsPanel`, `settings/ModsSection`):
- Añadir mods/cheats desde archivo, zip o carpeta, en los formatos comunes (Atmosphère,
  Ryujinx, `.pchtxt` tal cual, IPS, cheats de código, `.mncf` de Mistel); cada uno con su
  interruptor, también en la pestaña Mods/Cheats del menú rápido.
- Un mod que toca código tiene su propia construcción y Play espera a que esté: una partida
  con mod nunca se abre sin su mod. Shaders propios del mod traducidos una vez.
- Orden de mods (cuál gana), mods de DLC, hooks de código (exlaunch/Cobalt con SD virtual).
- Cheats en vivo con estado y recarga, campos numéricos; un cheat sigue funcionando tras
  actualizar el juego (se reencuentra por el código que lo rodea y se verifica antes de escribir).
- Guardar los cheats como ZIP en el formato que lee una Switch con Atmosphère.
- **Get mods**: catálogo de mods probados en Peanuts desde las webs de sus autores;
  **mod kits** firmados con versiones (CTGP Deluxe primero: convierte la descarga original
  en el dispositivo, 64 circuitos, etc.). Añadir mod desde el navegador.

**iOS**: misma página Mods y trucos por juego, importar con selector de documentos
(archivo/zip/carpeta), interruptores en página y en menú rápido, orden por arrastre,
construcción propia para mods de código. Catálogo Get mods y mod kits igual (descarga con
permiso y verificación). CTGP y similares: conversión en el dispositivo si el conversor es
portable; si no, queda marcado como pendiente, no como hecho.

## 9. Partidas guardadas (Saves)

**Android** (`app/Save*`, `app/UserSaves`, `app/EmulatorSave`, `ingame/SaveTimeline`):
- Por juego y **por usuario**: Back up, Restore, Import save, Copy to another user,
  Delete save data; importar saves de emuladores; comparación y migración entre formatos.
- **Saves folder**: todas las partidas en una carpeta elegida, una subcarpeta por title ID,
  para sincronizar (Syncthing); copia primero sin borrar, si difieren pregunta cuál quedarse;
  archivos de trabajo (`*.lock`, `*.work`, …) documentados para ignorarlos al sincronizar.
- Copia en caliente desde el menú de juego; guardián que protege la partida si el juego
  guarda durante la copia; línea de tiempo de copias en la pantalla inferior.

**iOS**: mismas acciones por juego/usuario; carpeta de partidas con bookmark (p. ej. en
iCloud Drive o en Archivos) para sincronizar; exportar/importar zip por la hoja de compartir
y el selector de documentos. Sin Syncthing nativo: la carpeta compartida hace el mismo papel.

## 10. Usuarios, Miis y amiibo

**Android** (`users/*`, `mii/*`, `amiibo/*`):
- **Usuarios** con foto (de la galería o dibujada), «Who's playing?» al abrir y antes de un
  juego lanzado por acceso directo/frontend; partidas separadas por usuario.
- **Miis**: lista dibujada desde tu propio firmware, editor completo sin callejones,
  importar de otros emuladores, foto del Mii como imagen del usuario.
- **amiibo**: apagado por defecto; interruptor global (Ajustes › Usuarios › amiibo) y por
  juego. Soporte virtual sin claves: colocas uno tuyo (importado, con sus datos de juego
  descifrados) o uno de la lista (base de datos offline de AmiiboAPI en `res/raw/amiibo_db.tsv`);
  el juego lo lee como en el lector NFC de la consola, con área de aplicación por juego.
  Tarjeta/pestaña en juego cuando el juego busca uno; fotos de amiibo configurables.

**iOS**: usuarios y «¿Quién juega?» igual (fotos con `PhotosPicker`). Miis: editor SwiftUI +
dibujo desde el firmware importado (el render es código propio, portable; es de las piezas
más grandes: 3.180 líneas). amiibo: mismo soporte virtual por software — **sin NFC real**
(iOS no deja leer amiibo como lector de consola en este contexto; se coloca desde la lista/
importados, que es justo el modelo de Peanuts). Base de datos offline incluida igual.

## 11. Controles: mando físico y táctil

**Android** (`controllers/*`, `touch/*`, `app/Pad*`, `app/Touch*`, `app/UsbPad`):
- **Controllers**: cada mando dibujado como es de verdad y en vivo, Test every button,
  ventana de jugadores (la consola es el jugador 1, un amigo se une con L+R), emparejar
  por Bluetooth/USB, mapeo de botones (tocas el botón Switch, pulsas el tuyo, se intercambian),
  rumble, sensibilidad de movimiento (giro), etiquetas Xbox, Back como −, orden de mandos.
- **Mando táctil**: cada botón/stick/cruceta por separado — arrastrar, tamaño 0,5×–4×,
  ocultar, resetear; editor a pantalla completa sobre rejilla con fondo (último juego,
  foto propia o oscuro), modo Try, botones mostrados (15 de 17…), Home y Capture opcionales,
  botones que pulsan varios a la vez, sticks que nacen bajo el pulgar o giran la cámara al
  deslizar, invertir stick derecho, sensibilidad de deslizar, opacidad/color por botón,
  cruceta en cruz o separada, háptica al pulsar (fuerza), ocultar tras no tocar, botón
  mostrar/ocultar, Fit to screen, espaciado/desplazamiento, rejilla y snap.
  Layout por juego o global; layouts del kit; compartir como `.pnc`; importar de RetroArch/ARMSX2;
  **skins** (colores y aspecto plano/negrita). Ajustes por juego que heredan del global.

**iOS**: mandos con GameController (Bluetooth; USB limitado en iPhone: no prometerlo),
dibujo en vivo del mando, test de botones, unir jugadores con L+R, mapeo, rumble
(`GCDeviceHaptics` donde exista), movimiento con CoreMotion. Mando táctil: editor SwiftUI
equivalente con las mismas opciones y formato `.pnc` compatible para importar/exportar
layouts (incluidos los del kit y los de RetroArch/ARMSX2). Es una de las superficies que
Sebastián más va a tocar: debe quedar completa, no recortada.

## 12. Juego local y online

**Android**:
- **Peanuts Local** (`local/*`, `ingame/PlayersTab`, `ui/PlayTogetherCard`): juego local
  inalámbrico en la misma Wi-Fi — crear/unirse a sala desde el propio juego, IDs de jugador,
  pestaña Players con expulsar (host), paquetes grandes por el enlace de la sala, todos en
  el reloj del host para ir en paso entre pantallas distintas. Solo pulsar Play y hacer sala.
- **Peanuts Online** (`online/*`): cuenta Nextendo propia, amigos, historial, qué ven tus
  amigos, tarjeta Online en página del juego y menú rápido; Mario Kart 8 Deluxe primero.
  **Apagado ahora mismo**: Nextendo cerró sus servidores y el proveedor viene desactivado
  desde 0.2.0; el código se queda.

**iOS**: Local es portable en concepto (misma Wi-Fi, Bonjour/UDP) y es la parte que importa;
debe hablar el mismo protocolo que Android para jugar contra una Thor/Retroid si se puede.
Online: replicar la superficie (cuenta/amigos/historial) solo si Nextendo revive; mientras
tanto, fila informativa «apagado» como en Android, sin inventar un online que no existe.
Recordatorio de contexto: nxnative-online sigue sin TLS (nn::ssl), así que el online de
consola real no es viable hoy; Local no depende de eso.

## 13. Actualizaciones, ayuda, cuenta y extras

**Android** (`update/*`, `ui/UpdatePage`, `ui/AboutPage`, `app/Site*`, `ctl/*`):
- **Update**: página con notas completas, descarga que continúa donde se quedó, fallos en
  palabras, Changelog en Ajustes, canal **Beta**, versiones hotfix; instalar encima sin
  desinstalar (desinstalar borra juegos y partidas). Aviso en Home si hay actualización.
- **Ayuda**: Readiness check, Graphics self-test, preguntas y respuestas, Share log / Send log,
  informe de cómo corre un juego, logs con ID y causa en palabras.
- **Cuenta peanuts-native.dev**: My reports, Report updates (comprobación diaria opcional),
  envío de informes solo si el jugador lo enciende (apagado por defecto).
- **Enlace con PC** (`ctl/PcLink`): el builder de escritorio construye y copia al dispositivo;
  control por ADB en depuración.
- **Temas** (`ui/Themes`, `ThemePage`, `CustomTheme`): Classic (sigue el modo oscuro) +
  Aurora, Black, Contours, Frost, GameArt, Glass, Horizon, Iridescent, Monochrome, Paper,
  Winter y Custom (fondo + acento); 15 colores `pn_*`, fondo sobre ambas pantallas,
  componentes con look propio (tarjetas, botones, píldoras, filas, pestañas, carátulas),
  interruptor Glass y look Lens. El juego, el overlay, los menús en juego y el táctil
  **no cambian** con el tema. Carátula y banner propios por juego.
- **Sonidos de menú**, háptica, movimiento reducido, pop-ups configurables, «Peanuts cracked».

**iOS**: temas como paletas SwiftUI con los mismos nombres y el mismo contrato (la UI cambia,
el juego y los menús en juego no); actualización = comprobar + notas + descargar IPA para
LiveContainer sin perder datos; ayuda con las mismas comprobaciones adaptadas
(chip/iOS/memoria/JIT en vez de Vulkan/driver); informes solo con permiso, apagado por defecto;
enlace con PC por Wi-Fi local.

## 14. Mapeo a iOS — estructura propuesta

Una sola app SwiftUI (español) + host Metal (nxnative/DmIOS) en el mismo proceso, pensada
para LiveContainer. Nada de procesos `:game`/`:readiness` separados como en Android:
en iOS todo vive en un proceso, y la pausa/menús se hacen sobre el host en marcha.

| Pieza Android | Pieza iOS |
|---|---|
| `ui/Library`, `Home*` | `LibraryView` + vistas Grid/Row/Compact/Carousel/Covers |
| `ui/GamePage`, `GameAreas` | `GamePageView` con las 12 áreas |
| `ui/SettingsPage/Sections/Search` | `SettingsView` 10 secciones + buscador |
| `ingame/*`, `overlay/*` | `InGameMenus` (juego + rápido) + `HudView` sobre la vista Metal |
| `companion/*` | `CompanionPanel` deslizable en la misma pantalla |
| `build/*`, kits `.pnk` | `BuildEngine` reanudable por etapas + verificador Ed25519 (CryptoKit) |
| `mods/*` | `ModsView` + importador zip/carpeta + orden por arrastre |
| `app/Save*` | `SavesStore` por usuario + carpeta sincronizable con bookmark |
| `users/*`, `mii/*`, `amiibo/*` | `UsersView`, `MiiEditorView`, `AmiiboStandView` (sin NFC) |
| `controllers/*`, `touch/*` | GameController + `TouchControlsEditor` con `.pnc` compatible |
| `local/*` | `LocalPlay` misma Wi-Fi, protocolo compatible si es viable |
| `online/*` | Superficie apagada hasta que Nextendo reviva |
| `update/*`, `ui/Theme*` | Comprobación de versión + IPA; temas SwiftUI con los mismos nombres |
| `app/Prefs`, `PeanutsPrefs` | Almacén propio JSON con las mismas claves |
| Driver Turnip/Vulkan | Backend Metal; fila informativa, sin drivers falsos |
| Frame gen LSFG | MetalFX / generador propio; ZeroFG si se porta |
| Acceso a todos los archivos | Selectores de documentos + bookmarks + carpeta en Archivos |
| Build en segundo plano/cola nocturna | Primer plano reanudable; cola visible, pantalla encendida |
| JIT / memoria | SideInstaller para el host; memoria ampliada activada en LiveContainer, comprobada en Ayuda |

Fases sugeridas (paridad por capas, sin entregar nada a medias como «terminado»):
1. **Launcher completo en español**: Setup, Biblioteca (5 vistas), página de juego (12 áreas),
   Ajustes (10 secciones + buscador), temas, usuarios. Aunque un área aún no ejecute, su
   pantalla existe y dice la verdad.
2. **Jugar**: host Metal dentro, menús en juego (juego + rápido), overlay, mando táctil y físico,
   saves por usuario.
3. **Construir en el iPhone**: importar NSP/XCI/NSZ/XCZ/carpeta, kits `.pnk` verificados,
   pipeline reanudable, mods/cheats con su construcción.
4. **Companion en panel, Miis, amiibo, Local** y enlace con PC.

## 15. Lo que no se debe fingir en iOS

- No hay segunda pantalla, ni Turnip/drivers, ni NFC de consola, ni acceso total a archivos,
  ni builds largos en segundo plano, ni autoactualización del IPA dentro de LiveContainer.
- Peanuts Online está apagado también en Android (Nextendo cerró); no prometer online.
- La temperatura del SoC en grados no la da iOS: estado térmico, sin cifras inventadas.
- Todo texto en español desde el código; las claves internas (`home_view`, `fps_cap`, …)
  se quedan en inglés para que ajustes, perfiles y kits sigan siendo compatibles.
