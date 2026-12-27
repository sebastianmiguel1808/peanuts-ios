# Corrige todo 03 — DM_* aplicados de verdad + overlay sobre ventana real

Fecha: 2026-12-27. Frente 4 + 5a. Archivos tocados (solo los permitidos):
`ios/PeanutsIOS/Interruptores.swift`, `EnJuego.swift`, `VentanaJuego.swift`,
`PuenteMotor.swift`. Sin subir nada, sin regenerar ci-repo.

## Cadena verificada (antes)

1. UI catálogo → `interruptoresGlobales` / `juego.ajustes.interruptores`
   → `CatalogoInterruptores.envTxt(global:juego:)` → `fusionando(entornoExtra:)`
   (+ `PN_AMIIBO` último) en `PaginaJuego.accionPrincipal`.
2. → `ArranqueJuego.preparar(envTxt:)` → `pn_arranque_preparar`
   (`engine/puente/ArranqueHost.c`): rutas del launcher primero, luego
   `aplicar_env_txt` con `setenv(...,1)` en orden (la última gana),
   saltando protegidas (17 claves) y online (`PN_ONLINE*`, `PN_NEXTENDO_*`)
   con nota en el log, antes de `dm_host_preload_start`.
3. Motor: `getenv` / `vka_env_str` / `nxhost_env_str` (tabla de control
   de `front_adaptador.m`, tanda 39) al arrancar o al primer uso.

Esa cadena ya era real para el catálogo. Los eslabones rotos eran otros:

## Eslabones rotos corregidos

### 1. Los ajustes amables nunca llegaban al motor (el gordo)
Límite de fps, escala, modo consola, reescalador, idioma, vibración…
se guardaban en la UI y **ninguna línea env salía de ellos**: en el
original eso es `GameActivity.settingsEnv` (antes del env.txt del
jugador, que gana). Ahora `CatalogoInterruptores.lineasAjustes(juego:
global:hzPantalla:)` lo traduce y `ArranqueJuego.preparar` lo antepone
al envTxt del llamador. Emitido, solo con lector iOS real:

| Ajuste UI | Línea | Lector |
|---|---|---|
| Modo consola (elección expresa o global Portátil) | `DM_OPMODE=1/0` | `hle_oe.c`, front |
| Escala <1× | `DM_RENDER_SCALE=0,50–1` | `loader.c` |
| Reescalador MetalFX | `DM_PRESENT_UPSCALE=metalfx`, `DM_UPSCALER=metalfx` | `nvn_mtl.m` |
| Reescalador Nativo/Bilineal/Vecino | `…=off`, `DM_UPSCALER=game` | `nvn_mtl.m` |
| Relación de aspecto | `DM_VK_PICTURE_ASPECT` | `loader.c` (solo juegos con aspect_plan) |
| Límite fps >0 | `DM_FPS_LIMIT`; 90/120 además `DM_PRESENT_HZ`/`DM_VSYNC_HZ` capados a la pantalla | `hle_fpslock.c`, present |
| Mantener 60 | `DM_FPS_HOLD60=1` | `hle_fpslock.c` |
| Velocidad completa off | `DM_FPS_DECOUPLE=0` | `hle_fpslock.c` |
| Resolución dinámica | `DM_DYNAMIC_RESOLUTION=1/0` | `hle_fpslock.c` (solo filas drs_floor) |
| Generación fotogramas | `DM_FRAMEGEN=1` | `nvn_fg.inc` (30 fps, Metal 4) |
| Temporización GPU | `DM_NVN_GPU_TS=segment` | `nvn_mtl.m` |
| Vibración / sensibilidad | `DM_RUMBLE`, `DM_MOTION_SENS` | `haptics_apple.m`, `hle_hid.c` |
| Idioma juego/consola | `DM_LANG=es/en-US/fr/ja` (sin él el host da en-US) | `hle_oe.c` |
| Hora del día | `DM_TIME=hoyT09/13/18/22:00` | `hle_time.c` |
| Overlay / contador front | `DM_OVERLAY=1/0`, `DM_SHOW_FPS=0` (no duplicar píldora) | esta app / `front_ios.m` |
| Tamaño/posición imagen | `DM_VIEWPORT_CUSTOM/SCALE/Y` | `front_ios.m`/`DmLayout.h` |

Globales: `preparar` acepta `ajustesGlobales:` opcional; sin él lee el
estado guardado (`peanuts-estado.json`, solo campo `ajustes`). La
Tienda escribe con 400 ms de pausa, así que la vía exacta es que
`PaginaJuego` (otro frente, no tocado) pase `tienda.ajustes`:
`ArranqueJuego.preparar(juego:carpetaJuegos:envTxt:ajustesGlobales: tienda.ajustes)`.
También existe `CatalogoInterruptores.envArranque(juego:global:hzPantalla:)`
(env completo en un sitio) para cuando el llamador quiera usarlo; hoy
`preparar` antepone las líneas y el resultado es el mismo.

No emitido por no tener lector en iOS (declarado en pantalla, menú
rápido): escala >1× (`DM_RES_SCALE` es Android), nitidez
(`DM_VK_NDSR_SHARP`), vecino más cercano, ahorro de RAM
(`DM_MEM_FILEBACK`: stub vacío en iOS), núcleos rápidos (el host ya
pone QoS interactivo, `hle_thread.c`), dibujos instanciados / pasadas
clásicas / pipelines (`DM_VK_*`), filtro CRT (`DM_VK_CRT`), forma
Estirar/Rellenar, mando en pantalla de la ventana real (lo manda el
menú del front, no `controlesTactiles`, que solo gobierna la vista
previa).

### 2. Catálogo: qué se honra y qué no, dicho en pantalla
Medido buscando el literal `"CLAVE"` en las 493 fuentes compiladas
(`engine/manifests/fuentes-motor.txt`) + cabeceras: **229/662 con
lector**, de las que 13 protegidas del launcher y 7 online no se toman
de un archivo → **209 honradas, 453 sin efecto en iPhone**
(336 Vulkan/Android/Turnip `DM_VK_*`/`DMSH_VK_*`, 9 LSFG, resto
packer/mods/otros). De las 18 friendly/advanced solo se honran 6
(`DM_FPS_LIMIT`, `DM_FPS_TARGET`, `DM_LANG`, `DM_MOTION_SENS`,
`DM_NVN_GPU_TS`, `DM_RUMBLE`); las 10 `DM_VK_*` advanced, `DM_LSFG_MIN_FPS`
y `DM_MEM_FILEBACK` no. La lista medida vive en
`CatalogoInterruptores.conLector`; `motivoNoHonrado(_:)` da el motivo
exacto por categoría y la UI marca «Sin efecto en iOS» en la fila y
explica en el editor (con ámbito global/solo-juego). `DM_OVERLAY` es
especial: lo lee esta app (0 esconde la píldora). Texto caduco
«todavía no cambia el juego» corregido. Valores con saltos de línea ya
no cuelan claves extra por el editor (se aplanan; el entorno extra
sigue filtrado por protegidas/online en el arranque).

### 3. Control en vivo real (menú rápido sobre el juego)
`PuenteMotor.aplicarEnVivo(clave:valor:)`: `dm_gfx_ctl_env` (tabla
tanda 39 + setenv + `vka_env_gen`) + `dm_setting_live` del front
(`DM_OPMODE`, `DM_VIEWPORT_*`, `DM_SHOW_FPS`, `DM_RUMBLE`…) + setters
`nxhost_fps_limit_set/hold60/decouple`, `dm_motion_sens`, vía
`@_silgen_name` (símbolos ya enlazados, sin tocar la cabecera puente).
El menú rápido en marcha aplica al instante: límite fps, mantener 60,
velocidad completa, modo consola, vibración, sensibilidad, tamaño/
posición de imagen y overlay. Escala/reescalador/dinámica/framegen:
próximo arranque (lectores cacheados al primer uso, verificado en
`loader.c`, `nvn_mtl.m`, `hle_fpslock.c`, `nvn_fg.inc`); 90/120 en vivo
cambia el límite pero el ritmo present/vsync necesita reiniciar. Todo
declarado en las secciones del menú.

### 4. Overlay sobre la ventana real (DmRootVC)
`VentanaJuegoView` ahora es `ZStack { ControladorJuego (DmRootVC);
EnJuegoRealView }`: píldora (sin captura de toques), botones de borde,
menú de sesión y menú rápido encima del juego real, ya no solo en la
vista previa SwiftUI desconectada. `ArranqueJuego.juegoEnMarchaID` y
`overlayPermitido` (DM_OVERLAY efectivo, última línea gana) los fija
`preparar`. Datos reales: `MedidorFotogramas` muestrea
`mtl_present_count` (presents que llegaron a pantalla) en cada tick
del display link → fps (último segundo), frametime (último intervalo),
1% low (percentil 99, como `FrameStats` del original) y barras;
si el anillo del host `pn_ft_read` trae datos, manda él. Hoy nadie
llama a `peanuts_tick`/`pn_ft_note` en el present de Metal (eso es del
frente shim/present, no tocado): el anillo va vacío y el muestreo es
la vía, con resolución de tick de pantalla (8,3 ms a 120 Hz),
declarado en el código. Presets como `HudSettings`: Mínimo fps;
Normal +térmico; Completo +gráfico/frametime/1% low/batería/RAM
(huella física cacheada 5 s). Personalizado sin interruptores por
línea aún = Completo, declarado. Sin fuente iOS y no fingido: grados
SoC (solo estado térmico), carga/reloj GPU-CPU, driver. En pausa o
carga sin presents: «—», como el original.
Pausa real en sesión: secuencia `suspend_apply` del original
(`nxhost_lifecycle` 4/5) con piezas iOS enlazadas — `dm_focus_set`
2→3, `dm_audio_suspend`, `guest_clock_freeze_for` motivo 5 (propio,
no choca con segundo plano=1), `dm_gfx_suspend`, `dm_guest_suspend`,
`crash_watch_hold`, `peanuts_lifecycle` — y la inversa al reanudar.
«Empezar en pausa» la usa al presentar. Parar = `PuenteMotor.parar()`
(salida limpia del host, cierra la app, un juego por proceso).
Panel companion en la ventana real: no incluido (contenido en vivo de
otro frente); sigue en vista previa, sin fingirlo sobre el juego.

## Verificación local (sin dispositivo, sin swiftc en esta máquina)

- Harness C compilando el `ArranqueHost.c` real con stubs de símbolos
  del host: ajustes primero + catálogo después (gana el catálogo),
  `DM_SAVE` protegida no pisada, `PN_ONLINE`/`PN_NEXTENDO_TOKEN`
  tiradas, `DM_OVERLAY=0`/`PN_AMIIBO=1` aplicados, línea sin `=` y
  comentario saltados, espacios/CR tolerados → `HARNESS OK`.
- Harness Python: `conLector` en Swift = medición (229, diferencia
  vacía); conteos por categoría 209/453; las 20 claves del traductor
  presentes como `pon(...)`.
- Grep de cadena: símbolos `@_silgen_name` existen y están en fuentes
  compiladas (`front_adaptador.m`, `front_ios.m`, `hle_fpslock.c`,
  `hle_hid.c`, `nvn_mtl.m`, `hle_os.c`, `peanuts_frametime.c`,
  `crash.c`, `peanuts.c`, `nvn_present.c`, `hle_audio.c` Apple).
- Balance de llaves/paréntesis de los 4 archivos: 0. Sin compilación
  Swift local posible: la primera compilación es CI/dispositivo.

## Pendiente fuera de mi frente (lista exacta)

1. `PaginaJuego.swift`: pasar `ajustesGlobales: tienda.ajustes` a
   `preparar` (vía exacta; hoy respaldo = estado guardado).
2. `Vistas.swift` `accionPrincipal`: jugar desde la biblioteca usa
   `PuenteMotor.lanzar` (stub que devuelve motivo) en vez de
   `ArranqueJuego.preparar` + ventana; desde la página del juego sí
   arranca. DM_* por esa vía no llegan a ningún sitio porque no hay
   arranque.
3. `PeanutsMotor.c` `pn_motor_aplicar_env`: sigue diciendo «aún no
   llega al núcleo» y solo guarda; el arranque real sí aplica. Texto
   caduco (puente C, no tocado por alcance).
4. Present Metal: llamar a `peanuts_tick()`/`pn_ft_note()` por present
   para alimentar el anillo frametime/gráfico del host (frente shim).
5. Front: mando en pantalla/opacidad de la ventana real no siguen
   `controlesTactiles`/`opacidadControles` (menú propio del front).
6. Dispositivo (LiveContainer): píldora con fps reales, pausa/reanudar,
   límite fps en vivo, DM_OVERLAY=0, y que la Tienda llegue por el
   entorno a la pantalla completa (si no, crash al presentar: es el
   primer sitio donde mirar).
