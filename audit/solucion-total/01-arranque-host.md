# Frente 1/5 — Arranque real del host (ventana, hilo, env, pausa, thermal, 120 Hz)

## Veredicto

El arranque está **integrado de verdad** en la app y el puente: botón Jugar →
preparación con env/rutas reales → ventana del front original a pantalla
completa → `front_ios_boot()` → hilo de pila grande → `peanuts_host_main`.
Lo que sigue sin existir no es el arranque: es un pack construido en el
iPhone (frente 2) y la prueba en el dispositivo. Sin pack/perfil/RomFS el
botón Jugar ahora dice en español exactamente qué falta, en vez de
«arranque aún no cableado». No se regeneró `ci-repo/` ni se subió nada.

## Cómo arrancan los originales (evidencia)

### nxnative iOS (una app por juego)
- `upstream/nxnative/dm/ios/Sources/main.m`: `boot_env()` fija
  DM_ROMFS/DM_SAVE/DM_TEMP/DM_ALBUM_DIR/DM_SDCARD/DM_SYSTEM_DIR/
  DM_GUEST_FILE_DIR/DM_FONT_DIR/DM_AOC_DIR/DM_NVN_SHMAP/DM_MSL_DIR,
  redirige stderr a Documents/log.txt (con log.prev.txt), aplica
  env.txt, hace `chdir(doc)` y `dm_host_preload_start(g_argc, g_argv)`
  (main.m:254) con argv `{"dmhost", <carpeta dm>}`.
- `front_ios_boot()` (main.m, tras la ventana): sesión de audio y
  `dm_main` en hilo de **64 MiB** de pila (main.m:344) con sigaltstack.
- `engine/apple/front/front_ios.m` ya estaba compilado entero:
  DmRootVC crea DmGameView (CAMetalLayer), guarda `g_layer`
  (front_ios.m:203), pone el mando táctil y llama `front_ios_boot()`
  (front_ios.m:217). `front_run` corre el guest en el hilo llamante
  (front_ios.m:594). Foco/segundo plano en `front_ios_focus_event`
  (front_ios.m:1033): dm_focus_set, audio suspendido, reloj guest
  congelado, `dm_gfx_suspend`, guardado en la nube. Thermal en
  `dm_thermal_now` (front_ios.m:405) y Hz de pantalla desde
  `maximumFramesPerSecond`, 60 en Low Power Mode (front_ios.m:487).
- Lo único que faltaba era el equivalente a main.m: nadie llamaba a
  `front_ios_root()`, y `front_ios_boot/boot_ok/boot_message` eran los
  débiles de `front_adaptador.m` con `boot_ok = 0` («ningún juego
  montado aún»), así que DmRootVC ni siquiera intentaba arrancar.

### Peanuts Android (proceso `:game` por juego)
- `GameActivity.start()`: `args = {"nxhost", packDir}` y
  `Native.start(args, env, log, cwd)` (GameActivity.java:1212-1213).
  Env base: DM_ROMFS (carpeta o spec `<nup>:base/romfs`), DM_SAVE,
  DM_TEMP, DM_ROOT, DM_AOC_DIR, HOME, TMPDIR, DM_CTL, más
  DM_PROFILE_PATH/DM_PROFILE_SEED/PAIRS/PROGRAMS/MANIFEST del host
  genérico (GenericProfile.envLines) y DM_NX_KEYS solo en arranque
  directo NSP/XCI. Encima, ajustes del perfil (fps: DM_PRESENT_HZ y
  DM_VSYNC_HZ juntos, 120 solo con plan 120 — Profile.fpsModeEnv),
  mods, y al final las líneas del jugador (Advanced, env.txt, entorno
  extra): **la última gana**, salvo PROTECTED = {DM_SAVE, DM_ROMFS,
  DM_TEMP, DM_ROOT, DM_AOC_DIR, DM_GUEST_VULKAN, HOME}
  (GameActivity.java:1518).
- `nxlaunch.c`: tira las claves PN_ONLINE/PN_NEXTENDO_ previas
  (nxlaunch.c:375,401), `setenv(…,1)` en orden logueando cada línea
  (online ocultas), dup2 de stdout/stderr al log, chdir, hilo host de
  8 MiB (nxlaunch.c:25,425) y al volver `nxhost_main`, `_exit(rc)`:
  «the host cannot be started twice in one process» (nxlaunch.c:209).

### El host reunido aquí
- `peanuts_host_main` es `engine/peanuts/host/main.c` con
  `-Dmain=peanuts_host_main` (tools/generar_proyecto_motor.py:100).
  `argv[1]` = carpeta del pack (`main.patched.bin`, `pack.tsv`,
  tablas); sin DM_PROFILE_PATH hace `die()` (main.c:82); la precarga
  exige argumentos idénticos a los del main posterior (main.c:160-177).
- El puente anterior exponía estado «enlazado sin arranque» y
  lanzar/parar devolvían SIN_ARRANQUE; Swift pasaba directorio_pack=nil.

## Qué se hizo (integrado)

### Nuevos
- `engine/puente/ArranqueHost.h/.c` — el main.m+nxlaunch fundidos:
  - `pn_arranque_preparar(params)`: valida antes de comprometer el
    proceso (pack con main.patched.bin o pack.tsv, perfil no vacío,
    RomFS existente si es ruta, claves si se pasan) con motivos en
    español; crea save/temp/root/aoc/msl; abre el log (con `.prev`,
    dup2 a 1 y 2, line-buffered); tira claves online previas; fija
    rutas protegidas del launcher; aplica el env.txt del jugador al
    final (última gana, protegidas y online saltadas con nota en el
    log); chdir; `dm_host_preload_start(2, {"peanuts", pack})`.
  - Definiciones **fuertes** de `front_ios_boot/boot_ok/boot_message`
    que desplazan a las débiles del adaptador: boot_ok solo tras
    preparar; boot llama `front_ios_audio_session()` y lanza el hilo
    host de 64 MiB con sigaltstack → `peanuts_host_main(2, argv)`;
    al volver, estado TERMINADO, margen al log y `_exit(rc)`, como
    nxlaunch. Un juego por proceso: el segundo preparar se rechaza
    en español.
  - `pn_arranque_vista_raiz()` = `front_ios_root()` (NULL sin
    preparar, para no enseñar el aviso en inglés del front vacío).
  - `pn_arranque_evento_foco(0..3)` → `front_ios_focus_event` (pausa
    real de segundo plano ya implementada en el front).
  - `pn_arranque_parar()` → `dm_host_shutdown` (salida limpia del
    host, no vuelve); sin juego devuelve NO_PREPARADO sin matar nada.
  - Estado veraz + texto en español + código de salida + nota al log
    + Hz leídos por el front.
- `ios/PeanutsIOS/VentanaJuego.swift`:
  - **No un MTKView nuevo**: el backend presenta en la CAMetalLayer
    que front_ios guarda en `g_layer`; una capa SwiftUI propia nunca
    recibiría frames. Se presenta DmRootVC tal cual con
    UIViewControllerRepresentable (layout, mando táctil, teclado,
    HDR y drawableSize del original).
  - `RutasJuego`: layout canónico en ApplicationSupport/peanuts/
    {packs,saves,temp,aoc,logs}/<titleID>, root/, home/; DM_ROMFS
    desde `packs/<id>/romfs.txt` si el constructor lo escribe, si no
    `<nup construido>:base/romfs`, si no `packs/<id>/romfs/`.
  - `ArranqueJuego.preparar`: sonda JIT antes de comprometer el
    proceso (sin JIT, mensaje en español y no se arranca), Hz de la
    pantalla de la escena, parámetros completos a ArranqueHost.
  - scenePhase → eventos 0/1/2/3 como el SceneDelegate de main.m
    (fondo→inactive es el 2); thermal y Low Power Mode quedan en el
    log del host (el recorte térmico real es DM_THERMAL_CAP opt-in
    del perfil, ya en nvn_present.c; no se inventa otro).
  - `front_ios_device_check` fuerte vía @_cdecl: chequeo BC real
    como main.m, en español (desplaza al débil NULL del adaptador).

### Editados (existentes)
- `ios/PeanutsIOS/PaginaJuego.swift`: Jugar con juego listo prepara el
  arranque y presenta `VentanaJuegoView` en fullScreenCover; si falta
  algo, el aviso es el motivo exacto.
- `ios/PeanutsIOS/PeanutsIOSApp.swift`: `Tienda.urlCarpetaJuegosParaJugar()`
  resuelve el bookmark y deja el acceso de seguridad abierto (el host
  lee el .nup todo el proceso).
- `ios/PeanutsIOS/PeanutsIOS-Bridging-Header.h`: importa ArranqueHost.h.
- `engine/puente/PeanutsMotor.c`: estado/texto delegan en ArranqueHost
  (ya no «sin arranque» fijo), parar delega en la parada real, lanzar
  sin rutas explica la vía real sin fingir. Construir/aplicar env
  siguen como estaban (frente 2 / env ya viaja al preparar).
- `engine/apple/front/front_adaptador.m`: `nvn_vsync_hz()` deja de ser
  60 fijo: 120 si DM_VSYNC_HZ=120 (el par que el launcher pone con
  DM_PRESENT_HZ=120), como el tick de hle_sdk16.c.
- `ios/project.yml` + `engine/manifests/fuentes-motor.txt` regenerados
  con la herramienta (493 fuentes, --check OK; sin diff neto: el glob
  `engine/puente/*.c` ya recogía ArranqueHost.c y ConstructorJuego.c,
  y la carpeta Swift recoge VentanaJuego.swift). `ci-repo/` intacto.

### 120 Hz, en concreto
CADisableMinimumFrameDurationOnPhone ya estaba (Info.plist:56);
front_ios lee maximumFramesPerSecond (120 en el 17 Pro, 60 en Low
Power Mode); nvn_mtl pone `preferredFrameRateRange` (60,120,120) solo
en modo 120 (nvn_mtl.m:42729,42793) y lo repone si la pantalla cambia
de Hz (nvn_mtl.m:42868). El modo 120 lo pide el perfil/ajuste vía
DM_PRESENT_HZ=120 + DM_VSYNC_HZ=120 en el env.txt; el arranque lo
registra y avisa si supera la pantalla, pero no lo fuerza: forzar 120
en un juego de 60 rompería su ritmo, como en Android.

## Verificación hecha
- `cc -fsyntax-only -Wall -Wextra` limpio en ArranqueHost.c y
  PeanutsMotor.c.
- Prueba local con stubs de peanuts_host_main/preload/front: rechazo
  sin pack en español; preparación OK con env protegido no pisado
  (DM_ROMFS del env.txt ignorado), clave online tirada,
  DM_PRESENT_HZ/DM_VSYNC_HZ=120 aplicados, segundo juego rechazado,
  foco 1/3 forwarded, boot_ok=1, vista raíz no NULL. PRUEBA_OK.
- Swift sin toolchain local: revisión de tipos contra la app
  (ArchivoJuego.tipo/.rutaRelativa, PuenteMotor.sonda, campos del
  struct C, @_cdecl como Launcher.swift/GameMenu.swift de nxnative,
  Unmanaged como Launcher.swift:320). Pendiente: que CI compile.

## Pendiente / riesgos
1. **CI tiene que compilarlo**: al referenciar ArranqueHost desde
   Swift, el dead-strip deja de tirar main.o/front_ios.o y el resto
   del motor (pasada 8/81 de la auditoría): pueden salir indefinidos
   o duplicados hoy escondidos. Es el riesgo nº 1 y se ve en el
   primer CI tras sincronizar ci-repo.
2. **Sin pack no hay juego**: hace falta que el frente 2 deje en
   `packs/<titleID>/` main.patched.bin (rewriter --target apple; un
   pack Android no vale), profile.bin, shader_map.tsv y, si el RomFS
   no es el .nup base, `romfs.txt` con la spec exacta. Hasta
   entonces Jugar dice qué falta, con verdad.
3. **Un juego por proceso**: parar/terminar cierra la app (salida
   limpia). Volver a la biblioteca y lanzar otro sin reabrir exigiría
   reiniciar el host en proceso, que ningún original hace. La UI de
   sesión (EnJuego.swift, vista previa) aún no está sobre la ventana
   real: el menú en el juego es el del front (DmGamepad/GameMenu
   débil = sin menú); conectar EnJuego como overlay es trabajo
   posterior, no de arranque.
4. **JIT/memoria**: la sonda gatea el arranque, pero el veredicto en
   el iPhone sigue pendiente; reserva guest y pool ya tratados en la
   tanda 35 (alias 5,5 GiB). La precarga carga módulos antes de
   presentar: si el pack está corrupto, die() en la precarga cierra
   la app con la línea en logs/<titleID>-log.txt (compartible).
5. DM_FONT_DIR y DM_NX_KEYS quedan a NULL desde Swift (sin fuentes de
   reserva empaquetadas ni arranque directo aún): el host usa sus
   fallbacks; cuando el frente 2/importador los deje en el
   contenedor, se pasan en ArranqueJuego.preparar sin tocar C.
6. front_ios_hud_enabled_from_saved_choice sigue débil en false
   (correcto: no hay elección guardada; DM_METAL_HUD manda).
