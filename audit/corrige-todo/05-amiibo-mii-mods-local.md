# Corrige todo 6 — amiibo DB, Mii firmware, Get mods/mod kits, layouts, companion, Local

Frente: solo amiibo/Mii/mods/companion/Local. Sin tocar packer,
vpool/shim, DM_*, workflow ni barrido general. No se subió nada ni
se regeneró `ci-repo/`.

## Qué hace el original y qué se implementó

### 1. amiibo DB offline — hecho

- Original: `amiibo/AmiiboDb.java` lee `res/raw/amiibo_db.tsv`
  (AmiiboAPI, MIT, Copyright (c) 2017 Nevin Vu, commit
  `6115745c…`), 932 amiibo con nombre/serie/tipo y qué hace cada
  uno en qué juego (filas A/S/G/T/N/W/U). `app/NOTICE.md` lo
  declara redistribuible con atribución; no trae datos ni claves.
- iOS: la misma tabla va en el bundle
  (`ios/PeanutsIOS/amiibo_db.tsv`, copia exacta) con atribución en
  `NOTICE`; `AmiiboBase.swift` la analiza como `AmiiboDb.parse`
  (todos, para este juego, usos, guarda datos, serie/tipo,
  «Link (Archer)», apodo ≤10). La colección enseña la lista
  offline con buscador (para el juego si la tabla lo lista) y
  tocar uno lo hace tuyo con UID nuevo 0x04… reusando el tuyo si
  ya lo tenías (`AmiiboStore.fromList`).
- Import `.bin` real (`AmiiboBin.java`): 532/540/572 bytes, ID en
  0x54, UID de las primeras páginas; volcado descifrado (bytes
  fijos en 4 y 0x28) trae además access ID (0xB6) y área 0xD8
  (0xDC). Lo cifrado no se lee, ninguna clave se pide, el archivo
  del jugador no se toca y reimportar no reemplaza el área de
  Peanuts.
- Colocar: descripción `clave=valor` exacta de
  `engine/peanuts/peanuts_amiibo.c` (key/id/uid/name/mii/dir/
  title/today/area=access:hex, áreas leídas de
  `amiibo/own/<ID>-<UID>/`) a `nxhost_peanuts_amiibo_place` por
  dlsym; estado y quitar igual (`_status`, `_remove`). Menú
  rápido: estado del soporte (buscando/vacío/con amiibo),
  colocar el asignado y quitar. Sin símbolo en la compilación se
  dice; no se finge colocado.
- Fotos (`AmiiboPictures.java`): apagadas por defecto; encendidas
  y con amiibo encendido en algún sitio, baja
  `icon_<id8>-<id8>.png` de AmiiboAPI, caché, tope 4 MiB, sin
  foto anotado 24 h, sin red pausa 5 min. Sin encender, tarjeta
  propia y cero descargas.
- Declarado: la tarjeta que desliza sola a los 0,4 s de búsqueda
  con A/B y la animación de 2,3 s del original no están; el
  estado «buscando» y colocar a mano sí. Los símbolos
  `nxhost_peanuts_amiibo_*` no están en la lista `-Wl,-u` del
  generador de proyecto (sí panel/rt/local): si el dead-strip los
  tira, dlsym devuelve «no está en esta compilación» y hay que
  añadirlos a `tools/generar_proyecto_motor.py` (fuera de este
  frente). Bug ajeno detectado: PN_AMIIBO exige global **y** juego
  (`PaginaJuego`/`Vistas` + `Interruptores.fusionando`, frente
  DM_*); el original es tri-estado, el interruptor del juego
  manda y si no el global (`AmiiboSwitch.on`).

### 2. Mii firmware — CharInfo real; render 3D declarado

- Original: cada Mii es un CharInfo 0x58 (create ID, apodo, 46
  campos con rangos de `MiiStore.FIELDS`), base `database.bin`
  PNMII1 para el host (DM_MII_DB), import NFDB/StoreData/CharInfo
  (`MiiImport.java`, tope 100, create ID repetido se salta), y el
  dibujo sale de las piezas MiiModel (0100000000000802) que
  nximport extrae del firmware del jugador a
  `files/firmware/miimodel` y dibuja `MiiGl` (OpenGL, 45 KB);
  fotos de perfil del firmware AvatarImage `chara/*.szs` Yaz0
  256×256 RGBA.
- iOS: `MiiCharInfo.swift` con los 46 campos (etiquetas en
  español, mismos desplazamientos/rangos), los 6 Miis por
  defecto, editor por secciones con Steppers, import real
  (NFDB, zip con MiiDatabase.dat prefiriendo 8000000000000030,
  StoreData con su desempaquetado de bits, CharInfo),
  `miis.tsv` + `database.bin` reescritos al crear/importar/
  borrar/editar, línea `DM_MII_DB=` preparada para quien arranca
  (ponerla es del arranque, antes de las líneas del jugador).
  Foto de firmware `.szs` decodificada Yaz0 y puesta como foto
  del usuario. Carpeta miimodel ya extraída comprobable
  (NFTR/NFSR, tamaños mínimos y cuentas de partes de
  `MiiParts.java`: 327 texturas, 857 formas).
- Declarado con evidencia: en iOS no hay extracción de firmware
  (ningún `miimodel`/`0100000000000802` en `ios/` ni
  `engine/apple/`; el setup solo registra el firmware) ni
  renderer MiiGl en Metal. La vista previa se declara dibujada
  por la app. Cuando el frente de firmware extraiga
  miimodel/avatar, `comprobarPiezas` y `fotoFirmware` ya leen
  ese formato.

### 3. Get mods / mod kits — hecho, sin descargar mods nunca

- Original: «Get mods» es el catálogo de la lista firmada
  `modkits.tsv` (filas entry de `ModCatalog.java`); **Get** abre
  la página del mod en el navegador, la app nunca descarga un
  mod ni un truco (`faq/mods-and-cheats.md`). Lo único que baja
  es el mod kit: lista + kits de
  `github.com/igawa6/peanuts-native/releases/download/kits-0.2/`,
  solo tras el sí del jugador (`Kits.allowed`), lista firmada
  ECDSA P-256/SHA-256 DER con `kits/signing-key.pub`, kit ≤1 MiB
  con SHA-256 y solo `kit.tsv` + su receta dentro
  (`ModKits.recipe`), anti-rollback por cobertura de versiones.
- iOS: `ModKits.swift` entero (permiso apagado por defecto,
  «Comprobar ahora» deshabilitado sin permiso, verificación de
  firma con CryptoKit, anfitriones GitHub solo y HTTPS en
  redirecciones, importación de archivo de kit solo si la lista
  nombra su huella, catálogo con estados works/broken/port/
  build/untested en español y «Obtener» como Link a la página).
  Sin lista horneada en el bundle (el APK la trae; aquí no hay
  `modkits.tsv` generado en el repo): sin comprobar una vez con
  permiso, Get mods lo dice en vez de inventar un catálogo.
- Declarado: aplicar la receta sobre los archivos del juego
  (filas text/texture/pane/member/… de `ModPort.java`, que editan
  SARC/MSBT/BNTX/BFLYT del juego) necesita la RomFS y la
  instalación de mods del motor; aquí la receta se valida y se
  planifica (`plan`: move/drop con glob `*`/`**`, ediciones
  contadas). Al añadir un mod que un kit conoce se marca su
  puerto/versión y se avisa de que sin kit no entra convertido.

### 4. Layouts de kits/mods — detector hecho

- Original (`ModImporter.java`, faq): Atmosphère
  `atmosphere/contents/<title ID>/` (+ `exefs_patches`), Ryujinx
  `mods/contents/<title ID>/<mod>/`, Yuzu/Eden una carpeta
  envoltorio, carpeta propia romfs/exefs/cheats, DLC por title
  ID, carpetas SD (engage/…), `.nro` = código; mod de otro juego
  se rechaza nombrando su title ID.
- iOS: `ModKits.disposicion` detecta todo eso por nombres (zip
  por directorio central sin descomprimir, carpeta enumerada),
  rechaza otro juego con su title ID, marca disposición/código/
  kit en la fila del mod. La instalación física (copiar a la
  carpeta de mods del pack) sigue siendo del motor/constructor;
  el registro guarda bookmark + disposición.

### 5. Companion runtime sobre el panel — hecho con límite declarado

- Original: paquete `.dsmod.zip` de Eden Duo validado entero
  (`CompanionFile.java`: CRC, title ID package/manifiesto,
  SHA-256 de la librería `android-arm64-v8a`, min_runtime ≤25),
  catálogo de releases de eden-duo-companions, runtime DSMod en
  el motor dibujando páginas en la segunda pantalla
  (`nxhost_peanuts_frame/touch/panel/present/rt_state/haptic`).
- iOS: `CompanionRuntime.swift` valida igual (rechazos en
  español: no es companion/dañado/otro juego/app nueva),
  catálogo solo tras toque explícito del jugador, descarga con
  huella publicada comprobada y guardado en
  `companion/<title ID>/`. Panel en la vista previa **y** en la
  vista real en juego: frame RGBA del runtime, toque escalado a
  píxeles del panel, háptico, estado rt exacto (cargando/sin
  paquete/no cargó).
- Límite con evidencia: el módulo nativo del paquete es
  `android-arm64-v8a`; `Platform()` en
  `engine/peanuts/peanuts/rt/mods/mod_module.cpp` devuelve vacío
  fuera de Android/Linux, así que un companion que necesita su
  módulo no carga en iOS y el panel lo dice. Instalar el paquete
  junto a la construcción (donde `rt_find_package` lo busca) es
  del constructor; sin eso, estadísticas como el original.

### 6. Local red real — hecho (Bonjour + motor coop)

- Original: DNS-SD `_peanuts-local._tcp`, TXT v1
  v/t/b/m/n/c/p/d (`RoomTxt.java` CONTRACT C3), código de sala
  Crockford base32 de la IPv4 (`RoomCode.java`), DM_UID propio
  32 hex nunca el fijo (`PlayerId.java`), compatibilidad
  protocolo/juego/versión/mods/construido (`RoomCompat.java`),
  huella de mods FNV-1a de líneas canónicas
  (`ModsFingerprint.java`), arranque DM_COOP=auto|join:ip:puerto
  + DM_UID + DM_COOP_MODS + DM_COOP_DISCOVERY=0
  (`LocalStart.java`), transporte TCP control 47600 + UDP en el
  módulo coop del motor (nn::ldn sobre IP, ya en
  `engine/peanuts/peanuts/coop/` y `hle_coop.c`).
- iOS: `LocalRed.swift` con todo eso exacto; anuncio y búsqueda
  Bonjour reales con `NetService`/`NetServiceBrowser` (publicar
  no liga el puerto, como NsdManager; el 47600 lo escucha el
  motor), `_peanuts-local._tcp` añadido a `NSBonjourServices`
  (faltaba: solo estaba `_http._tcp`), salas cercanas con
  motivo de compatibilidad, unirse por sala/código/dirección,
  anfitriones pasados al motor (`_local_hosts`), sala y
  jugadores leídos del motor (`_local_room`) y expulsar del
  anfitrión (`_local_kick`), también en la pestaña Jugadores del
  menú rápido. ID de jugador migrado a DM_UID válido (el
  `PN-xxxxxxxx` anterior no servía).
- Declarado: poner las líneas DM_COOP… en el entorno del
  arranque es de quien arranca (frente arranque/DM_*);
  `lineasEntorno` las prepara exactas. La huella aquí cubre
  trucos activos; las líneas r/a/x/v necesitan los archivos que
  el arranque lee (instalación de mods del motor). El build del
  juego para el TXT/compatibilidad llega con el pack
  (constructor); sin él la sala se anuncia con `b=-`, que el
  original también admite.

## Verificación local

`python3 audit/corrige-todo/harness_05.py` — todo OK: tabla
amiibo real (932, usos MK8D), .bin cifrado/descifrado, 46 campos
Mii, NFDB, Yaz0 ida/vuelta y referencia, RoomCode en los 4
rangos con puerto, huella FNV, lista/kit/catálogo sintéticos,
layouts (Atmosphère/otro juego/Ryujinx/Yuzu-Eden/SD), .dsmod
sintético y constantes/símbolos en el Swift. Sin Swift en esta
máquina: la compilación la prueba CI.

## Archivos

Nuevos:
- `ios/PeanutsIOS/amiibo_db.tsv` (copia exacta del original)
- `ios/PeanutsIOS/AmiiboBase.swift`
- `ios/PeanutsIOS/MiiCharInfo.swift`
- `ios/PeanutsIOS/ModKits.swift`
- `ios/PeanutsIOS/CompanionRuntime.swift`
- `ios/PeanutsIOS/LocalRed.swift`
- `audit/corrige-todo/05-amiibo-mii-mods-local.md`
- `audit/corrige-todo/harness_05.py`

Editados:
- `ios/PeanutsIOS/Amiibo.swift` (lista offline, import .bin, fotos, colocar)
- `ios/PeanutsIOS/UsuariosMii.swift` (import real, editor CharInfo, foto firmware, piezas)
- `ios/PeanutsIOS/PartidasMods.swift` (Get mods, mod kits, layouts al añadir)
- `ios/PeanutsIOS/EnJuego.swift` (panel companion real + en vista real, amiibo en menú rápido, jugadores de la sala)
- `ios/PeanutsIOS/Local.swift` (red real completa)
- `ios/PeanutsIOS/ModelosSuperficie.swift` (campos amiiboID/uid/área, createID/campos Mii, disposición/kit de mod, rol/endpoint Local; decode tolerante)
- `ios/PeanutsIOS/Info.plist` (`_peanuts-local._tcp` en NSBonjourServices)
- `ios/PeanutsIOS/NOTICE` (atribución AmiiboAPI MIT)
