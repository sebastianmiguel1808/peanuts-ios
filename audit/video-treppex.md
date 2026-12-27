# Vídeo de Treppex: Peanuts Native en Android, en uso real

Análisis para el port a iOS, a petición de Sebastián (2026-12-27): ver cómo es
la app de verdad, porque le gustan los menús y todo lo que hace, y el port debe
**traducir el original y hacer exactamente lo que hace el original, pero en
iOS** (adaptaciones solo donde la plataforma obliga: Metal en vez de
Vulkan/Turnip, companion como panel en una pantalla, selectores de archivos de
iOS). Mismos menús, ajustes y comportamiento; textos en español.

## Metadatos

- Vídeo: «✅Cómo INSTALAR y CONFIGURAR Peanuts Native en Android (PASO a PASO)»,
  canal TreppeX, https://youtu.be/c6gHa9G9sP4
- Publicado el 2026-12-13, duración 8:31 (511 s), 2560×1440 a 60 fps en origen;
  ~31.900 visitas y 681 me gusta al analizarlo.
- Sin capítulos y sin subtítulos manuales; se usaron los automáticos en español
  (con errores típicos: «Piano Native» por Peanuts Native, «llaves de nuestra
  casa», «modo Hansel» por handheld, «.noop» por `.nup`).
- Dispositivos declarados en la descripción: Poco F3 (8 GB, Snapdragon 870) y
  Poco F7 Pro (12 GB, Snapdragon 8 Gen 3). El vídeo **no etiqueta qué clip es de
  qué teléfono**; se deduce por el overlay de RAM (ver rendimiento).
- Versión de Peanuts que se ve en la interfaz: **0.2.0**
  (`peanuts-native-0.2.0` bajo el título en la biblioteca, 1:40 y 6:00). Los
  clips de Demon Slayer llevan marca `peanuts-native-0.1.11` arriba a la
  izquierda: son grabaciones anteriores reutilizadas.
- No se siguieron enlaces de descarga de claves, firmware ni juegos; solo se
  describe que el tutorial los presupone.

## Qué muestra, paso a paso

### 0:00–0:40 · Presentación y avisos

- Promete instalar y «recompilar tu juego favorito» con buen rendimiento.
- Avisa de dos cosas reales: funciona mejor en Snapdragon y hace falta espacio,
  porque al construir se crea una segunda copia del juego y durante el proceso
  conviven las dos (la original se puede borrar después).

### 0:40–1:35 · Setup en 4 pasos (la pantalla que más hay que copiar)

La app ya está instalada; la instalación del APK no se muestra. El asistente:

1. **Step 1 of 4 · Allow file access** — fondo marrón oscuro con cacahuetes
   difuminados, logo grande en círculo a la izquierda, texto a la derecha:
   «The app reads your games and your firmware where you keep them, on this
   device or an SD card. Android asks for this once.» Pastilla verde
   «✓ File access allowed» y botón amarillo **Continue** abajo a la derecha.
2. **Step 2 of 4 · Add your keys** — «The prod.keys of your own console. The app
   opens NSP and XCI files with them; they never leave this device.» Botones
   **Later** (texto) y **Choose prod.keys** (amarillo, con icono de llave).
   El autor dice que busques «la versión más actualizada» y que claves y
   firmware coincidan, como en los emuladores de Switch.
3. **Step 3 of 4 · Add your firmware** — «Games take their fonts from it, Miis
   their parts. The same version as your keys.» Pastilla verde
   «✓ Firmware added», **Choose another** y **Continue**. El autor dice que el
   firmware «siempre viene comprimido en rar o en zip».
4. **Carpeta de juegos** — selector de archivos de Android sobre la carpeta
   `POCO F7 Pro > Download > SMW EXTRAC > Zelda`, con subcarpetas por title ID
   (`0100187003A36000`, `01004A4010FEA000`) y botón **USAR ESTA CARPETA**.

### 1:35–2:55 · Biblioteca y construir (Bayonetta 3)

- Biblioteca en horizontal, tema oscuro marrón/amarillo: logo y «Peanuts
  Native / peanuts-native-0.2.0» arriba a la izquierda; iconos con etiqueta
  **Find, Sort, View, Build all, FAQ, Settings** arriba a la derecha.
- Filtros **All 4 · Ready 1 · Build needed 3**. Cuatro carátulas en fila con
  insignia amarilla **New**: Bayonetta 3, Demon Slayer -Kimetsu no Yaiba- The
  Hinokami Chronicles 2, Pokémon: Let's Go, Eevee! y The Legend of Zelda:
  Breath of the Wild. Nombre bajo cada carátula; las no construidas llevan
  símbolo rojo/ámbar en la esquina.
- El autor explica que cada juego exige una versión concreta (base o update
  hasta cierta versión) porque es donde la recompilación funciona mejor.
- Entra en Bayonetta 3 (1.0.0, versión no probada) y baja a **Build anyway**.
  Diálogo exacto: «Build anyway? Version v0 is untested. This app version
  supports 1.2.0 (recommended). The build goes on without that check, so the
  game may not start, may crash or may draw parts wrongly. Its first build is
  slower because it looks at every shader. Your game files and saves do not
  change.» Botones **Cancel / Build anyway**.
- La pantalla de construcción dice: «The last build stopped. Building
  Bayonetta 3 needs its build kit (170 KB) from Peanuts Native's releases on
  GitHub. Nothing is downloaded until you allow it, so nothing was started.
  Tap Allow build kit downloads, or use a kit file…» con botones **Allow build
  kit downloads**, **Use a kit file…** y **Share build log**; abajo, tarjetas
  **Base / Update / DLC** («None found» en update y DLC). También se ven
  **Time: About 6 minutes, a first guess**, **Import again…** («Makes the .nup
  again from your game files…») e **Import pack…**.
- El autor dice que construir tarda «entre 10 o 15 minutos, a veces menos»,
  que cierres otras apps porque consume mucha RAM, y que al terminar aparece
  un check verde en la carátula (se ve en la biblioteca a las 6:00: Bayonetta 3
  con check verde, el resto aún por construir). **El progreso real de la
  construcción no se muestra**: durante esa explicación hay montaje de gameplay
  de otros juegos.

### 2:55–5:50 · Página de juego y ajustes por juego

Mantener pulsada la carátula abre la página del juego. A la izquierda: carátula,
nombre, chips «1.0.0 · Nintendo», tarjeta **What's new** («1.0.3, 10
December: Its s…») y botón amarillo grande **▶ Play**. A la derecha, rejilla de
tarjetas con icono, título y subtítulo:

- **Graphics** («SGSR 1, 30 fps») · **Mods & Cheats** · **Saves** («Back up,
  restore and import») · **Game options** («Phone's language») · **Controls**
  («Rumble on, buttons as in Settin…») · **Companion** («No dual-screen
  companion fo…») · **Build** («Not built yet») · **Files** («Pack, folders
  and shortcut») · **Help** («Share log, title ID and folders») ·
  **Advanced** («For testing. Every switch at Auto»).

Dentro de **Graphics**:

- **GPU driver: System** (sección DRIVER).
- **Console mode: Docked (default)** — «The picture size the game draws at, as
  on a Switch. Handheld also turns on the game's touch screen. From the next
  start; while the game runs, its in-game panel changes it at once.»
- **Resolution scale: 1x (default)** — diálogo con Default (Settings: 1x),
  0.5x, 0.75x, 1x (the game's own).
- **Upscaler** — diálogo: Default (Settings: SGSR 1 (sharp, fast, one pass)),
  Nearest neighbor, Bilinear, FSR 1 («too bright on Qualcomm's driver in some
  games»). El autor lo llama «filtros CTR o reescaladores».
- **Frame rate cap** — diálogo: Default (this game's: 30 fps), Game owned,
  120 fps y 90 fps experimentales no disponibles para este juego.
- **Driver**: lista de drivers Turnip descargables dentro de la app; se ve la
  página **Mr. Purple Turnip** (`github.com/MrPurple666/purple-turnip`),
  «turnip mrpurple T31v2-toasted, 11 Dec 2026, 3.3 MB, for Adreno 6xx, 7xx and
  8xx», con barra de descarga 1.8 MB de 3.3 MB y botones Notes/Install; también
  se puede añadir un driver propio guardado en el teléfono.
- **Companion**: «Dual-screen companion: No dual-screen companion for this game
  yet», **Install from file** («A .dsmod.zip on this device. No internet
  needed.») y **Second screen** («On: Companion in the in-game menu opens
  it»). El autor aclara que en un móvil normal no sirve, y que la propia app
  lo dice.
- **Advanced**: interruptores con descripción — GPU timing, Instanced draws
  (off), Classic render passes (off), Background pipelines (on), **RAM saver**
  (on, «Texture data in a file: needs GBs free») y **Use fast cores** (on,
  «Busy threads off the small cores»). El autor recomienda activar justo esos
  dos últimos.

### 5:50–6:30 · Ajustes generales: resolución dinámica y frame generation

- Engranaje → **Settings**, con barra lateral: Library, Console, Graphics,
  Controls, Screens, Users, App, Help, Developer (y About más abajo).
- **Library**: Game folder (`/storage/emulated/0/Download/SMW EXTRAC/Zelda`),
  Add folder, Folders, Rescan.
- **Graphics**: Upscaler SGSR 1, CRT filter Off, CRT filter on the bottom
  screen, **Dynamic resolution: Off** (el autor lo mueve «todo a la derecha»
  para desactivarla), y en SPEED: **Frame rate cap 60 fps**, **Frame
  generation Off**, Use fast cores y **Overlay: On · 11 of 11 items**.
- **Frame generation**: diálogo «Frame generation (Lossless Scaling, your own
  Lossless.dll)», ruta `/storage/emulated/0/Download/Lossless.dll`, Target
  frame rate **Fixed / 60 / 90 / 120**, Frames per game frame **2x / 3x /
  4x**, botón **Pick Lossless.dll**; al añadirlo salta el aviso «Lossless.dll
  installed». Es decir: en 0.2.0 la generación de fotogramas exige el DLL de
  Lossless Scaling del propio usuario (en 0.2.3 ya no hace falta archivo
  extra, según las notas de esa versión).
- **Users**: tarjeta del usuario «Player, No saves yet» con inicial P, **Add a
  user**, Change picture, Rename y **Who's playing?**

### 6:30–7:10 · Menú rápido dentro del juego (Bayonetta 3)

- Deslizar desde un lateral abre primero el menú de sesión a la izquierda:
  carátula, «Bayonetta 3, 1.0.0, Playing for 1 min», **Back to the game**,
  **Pause the game**, **Quick menu ›**, **Back up the save**, **Controllers ›**
  y **Stop the game** abajo. Detrás se ven los controles táctiles (sticks,
  cruceta, +/−, botones) y el overlay de rendimiento.
- El panel rápido a la derecha, con raíl de iconos vertical: pestaña
  **Peanuts** con tarjeta de sesión «1m», **FPS 30–31 (1% low 28), POWER
  6.3–6.4 W, BATTERY 100 %, SOC 68–69 °C (peak 95)**, **BATTERY TARGET:
  Battery / Balanced / Max** (elige Max) y **Play for: No goal**, con texto
  explicando que el objetivo de batería mueve el límite de fps cada 30 s.
- Pestaña **Performance** (rayo): **Frame generation (LSFG)** activada, «Now:
  generating», Target frame rate Fixed/60/90/120, Frames per game frame
  2x/3x/4x (elige 2x), **Motion estimation resolution 25 % / 50 % / 75 % /
  100 %** (prueba 50 % y luego 100 %), aviso «Mode: performance (the only
  shader set Eden's LSFG uses)» y, al tocar el límite, «Switching to or from
  Game owned applies on the next start. Experimental for this game. Changing
  the frame rate may change game speed or cause bugs.»

### 7:10–8:31 · Dos consejos finales

- **About › Games**: lista de juegos compatibles con buscador «Name, short
  name or title ID», filtros **All 197 · New in 0.2.0 44 · With a dual-screen
  companion 41**, y filas alfabéticas con inicial, nombre y versión exigida
  (13 Sentinels: Aegis Rim 1.10, Advance Wars 1+2 1.0.0, AI: The Somnium
  Files 1.0.2, Animal Crossing: New Horizons 3.0.3 Companion, AO Tennis 2
  1.7.0 New in 0.2.0, Astral Chain 1.0.1, BALL x PIT 1.308/1.293…).
- Consejo de espacio: tras construir, borrar el NSP/XCI original; el `.nup`
  creado se puede pasar a otro dispositivo y reconstruir encima sin segunda
  copia.

## Rendimiento que se ve en pantalla (overlay)

El overlay (arriba a la derecha) muestra FPS, 1% low, FT (ms), GPU (ms), CPU %,
TEMP, BAT (temperatura y %), GAME (GB), RAM usada/total y DRV (driver). Los
clips de gameplay son montaje intercalado, no una prueba continua:

| Clip | fps en overlay | Datos del overlay | Lectura |
|---|---|---|---|
| Zelda BOTW, santuario (0:20, 8:00) | 60 | 1% low 52, FT 16.7 ms, GPU 5.7 ms, CPU 100 %, 69 °C, GAME 2.0 GB, RAM 5.5/7.0 GB, Turnip T30 | Interior ligero; RAM total 7.0 GB ⇒ teléfono de 8 GB (Poco F3) |
| Zelda BOTW, exterior (1:10) | 60 | similar, 30°/79 % batería | Cinematica/mirador, poca carga |
| Zelda BOTW, exterior (2:45) | 54 | 1% low 35, FT 18.7 ms, GPU 13.5 ms, GAME 2.4 GB, RAM 5.5/7.0 GB | Jugando de verdad ya no sostiene 60 |
| Zelda BOTW, campo (3:50) | 44 | — | Caídas claras en mundo abierto |
| Bayonetta 3, cinematica (1:55) | 30 | límite del juego 30 fps | Coincide con su cap por defecto |
| Bayonetta 3, combate (4:30, 5:52) | 54–59 | 1% low 26, FT 18.5 ms, GAME 2.5 GB, RAM 5.2/7.0 GB, 72 °C | Por encima de 30 ⇒ frame generation o límite cambiado; no es fps nativo demostrado |
| Bayonetta 3, menú rápido (6:40) | 30–31 | 1% low 28, 6.3 W, SoC 69 °C (pico 95) | La sesión real del tutorial va a 30 |
| Pokémon Let's Go Eevee (2:10, 5:58) | 30–60 según momento | overlay pequeño | Sin lectura fiable fotograma a fotograma |
| Demon Slayer (2:30, 7:40) | 53–58 | 1% low 41, FT 17.5 ms, GAME 3.0 GB, RAM 8.9/10.8 GB, TEMP 86 °C, batería 44°/88 %, Turnip T30 | RAM total 10.8 GB ⇒ teléfono de 12 GB (Poco F7 Pro); grabación de 0.1.11, muy caliente |

Conclusión honesta: en un Snapdragon 870 con 8 GB, BOTW va a 60 en interiores
y 44–54 fuera; Bayonetta 3 va a su límite de 30 y los 54–59 son con generación
de fotogramas. Nada de esto es una medición controlada: son clips cortos, sin
etiquetar dispositivo ni ajustes por clip.

## Qué copiar tal cual en iOS (en español)

Sebastián: «Me gustan los menús y todo lo que hace… traducir y hacer exactamente
lo que hace el original, pero para iOS». Del vídeo, la superficie a replicar
con la misma estructura y comportamiento, textos traducidos:

1. **Setup en 4 pasos** con la misma composición: logo grande a la izquierda,
   título y explicación a la derecha, pastilla verde de estado, botón amarillo
   Continuar, «Más tarde» como texto. Pasos: acceso a archivos → claves →
   firmware → carpeta de juegos.
2. **Biblioteca**: cabecera con logo, nombre y versión; acciones Find / Sort /
   View / Build all / FAQ / Settings con icono y etiqueta; filtros
   Todos / Listos / Por construir con contadores; carátulas con insignia
   «Nuevo», check verde si está listo y aviso si la versión no es la probada.
3. **Página de juego**: carátula y Play amarillo a la izquierda; rejilla de
   tarjetas (Gráficos, Mods y trucos, Partidas, Opciones del juego, Controles,
   Companion, Construir, Archivos, Ayuda, Avanzado) con subtítulo de estado.
4. **Diálogos de opción única** con radio y «Default (… )» primero: escala de
   resolución, reescalador, límite de fps, generación de fotogramas.
5. **Pantalla de construcción** que explica antes de descargar nada: kit
   necesario con su tamaño, «nada se descarga hasta que lo permitas», usar kit
   desde archivo, compartir registro, tarjetas Base/Update/DLC y estimación de
   tiempo.
6. **Ajustes con barra lateral** (Biblioteca, Consola, Gráficos, Controles,
   Pantallas, Usuarios, App, Ayuda, Desarrollador, Acerca de) y buscador.
7. **Menú de sesión en el juego** (volver, pausa, menú rápido, copia de
   partida, mandos, parar) y **panel rápido** con raíl de iconos, tarjeta de
   sesión (tiempo, fps, 1% low, potencia, batería, temperatura), objetivo de
   batería y pestaña de rendimiento en vivo.
8. **Overlay de rendimiento** configurable con los mismos campos (fps, 1% low,
   FT, GPU, CPU, temperatura, batería, memoria del juego y total, driver).
9. **Acerca de › Juegos**: buscador por nombre o title ID, filtros con
   contadores (todos / nuevos en esta versión / con companion) y lista
   alfabética con la versión exigida de cada juego.
10. **Tema visual**: fondo marrón muy oscuro con cacahuetes difuminados,
    tarjetas marrón oscuro, amarillo como acento (botones principales,
    selección en la barra lateral, insignias), verde menta para estados
    correctos, texto blanco/crema. En iOS, los mismos colores y jerarquía,
    no un diseño nuevo.

## Afirmaciones dudosas o sin demostrar

- **«El símbolo rojo no tiene nada que ver, se puede recompilar igual»**: la
  propia app avisa de lo contrario en el diálogo Build anyway (puede no
  arrancar, crashear o dibujar mal, y la primera construcción es más lenta).
  Construir Bayonetta 3 v0 cuando la versión soportada es 1.2.0 es justo el
  caso que la app desaconseja.
- **Tiempo de construcción «10 o 15 minutos»**: no se muestra ninguna
  construcción real ni su progreso; la app estimaba «about 6 minutes» para ese
  juego. Sin demostración.
- **Rendimiento**: clips de montaje de dos teléfonos y dos versiones (0.2.0 y
  0.1.11) sin etiquetar; los fps por encima del límite del juego (Bayonetta
  54–59 con cap 30) no se explican como frame generation en ese momento.
- **«RAM saver para que la RAM no se sature» y «Use fast cores para usar todos
  los cores»**: descripciones simplificadas del autor; la app dice «Texture
  data in a file: needs GBs free» y «Busy threads off the small cores», que no
  es lo mismo.
- **Desactivar la resolución dinámica moviéndola «todo a la derecha»**: en
  pantalla ya figura Off; el gesto no demuestra el rango ni el efecto.
- **Origen de claves, firmware y juegos**: el tutorial presupone archivos ya
  descargados (carpeta Download, «SMW EXTRAC») y recomienda «las últimas
  versiones»; no muestra volcado de una consola propia, que es el uso que el
  proyecto declara. En nuestro port: solo archivos propios, sin enlaces.
- **Borrar el original tras construir**: válido para ahorrar espacio, pero
  deja al usuario sin su copia fuente para reconstruir o verificar; conviene
  avisar en iOS en vez de recomendarlo sin más.

## Qué NO nos sirve para iOS

- **Acceso total a archivos y rutas `/storage/emulated/0/…`**: en iOS serán
  selectores de documentos y carpetas con bookmark dentro de LiveContainer.
- **Drivers GPU Turnip descargables** (Mr. Purple y demás, por familia Adreno):
  en iOS no hay drivers; la fila «GPU driver» pasa a ser informativa (Metal) o
  desaparece, sin fingir un selector.
- **Lossless.dll de Lossless Scaling** para frame generation: es un DLL de
  Windows; en iOS la generación de fotogramas, si se hace, será MetalFX u otra
  vía nativa, con la misma interfaz de ajustes (objetivo, 2x/3x/4x, resolución
  de estimación de movimiento).
- **Segunda pantalla física** del companion: en el iPhone va como panel dentro
  del juego, con la misma pantalla de gestión (instalar desde archivo, etc.).
- **Temperatura del SoC en grados y potencia en W** tal cual: iOS no da esos
  números a una app; se muestra estado térmico y lo que sí se pueda medir, sin
  inventar cifras.
- **Instalar/actualizar el APK y descargas en segundo plano largas**: en iOS,
  IPA en LiveContainer y construcciones en primer plano reanudables por etapas.
- **Consejos de «busca en internet el mejor driver para tu procesador»**: en
  iOS no hay nada que buscar; el rendimiento dependerá del perfil y de Metal.
