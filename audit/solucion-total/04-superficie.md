# Frente 4/5 · Superficie completa — integrado (2026-12-27)

Orden: tablas `pnamiibo`/`pnforce`, toggles mudos, temas en Forms,
setup fiel de 5 pasos, `.pnc` zip v2, feed de kits con permiso, y
(hallazgo del frente 5) botón «Sonda JIT y memoria» en Ajustes→Ayuda.
Primera mitad en archivos nuevos; tras CI #97 verde, integración real
en archivos existentes. **No se regeneró `ci-repo/` ni se subió nada**
(lo hace el coordinador al final). UI en español, textos del original
traducidos.

## Hecho por pieza

### 1. Tablas pnamiibo / pnforce — INTEGRADO en C
El original no guarda datos: son tablas de punteros a función
(`hle_force_ent`) en secciones propias, para que amiibo (33 registros
`nn::nfc`/`nn::nfp`) y online (125 hooks) puedan tener los mismos
nombres que `swforce` sin duplicar. En Apple `PLAT_TABLE` ya emitía
`__DATA,pnamiibo`/`__DATA,pnforce`, pero los lectores usaban los
símbolos ELF `__start_`/`__stop_`, que en Mach-O no existen: el weak
quedaba a NULL y ambas tablas se perdían en silencio. Además el
loader solo consultaba online con `#if PLAT_ANDROID`.
- `engine/peanuts/peanuts/peanuts_amiibo.c`: lee con
  `plat_table("pnamiibo")`, como `swhle`/`swforce`/`swnvn`.
- `engine/peanuts/peanuts/net/pn_net.c`: `pn_table()` con
  `plat_table("pnforce")`.
- `engine/peanuts/host/loader.c`: gate a `PLAT_ANDROID || PLAT_APPLE`.
  `pn_online()` sigue exigiendo `PN_ONLINE=1` **y** cuenta Nextendo
  (PID+token): una partida normal no cambia.
- Swift: `PN_AMIIBO` entra en el env.txt de cada juego solo si el
  interruptor global **y** el del juego están encendidos
  (`CatalogoInterruptores.fusionando(..., amiibo:)`, escrito al final
  para que ningún «entorno extra» lo fuerce), en los 5 sitios que
  generan env (página de juego y biblioteca).
- Pendiente del coordinador: regenerar manifiesto
  (`tools/motor-origenes.tsv`): `loader.c` pasa de origen
  peanuts-native a propio; `peanuts_amiibo.c` y `pn_net.c` ya eran
  propios y cambia su hash.

### 2. Sonda JIT y memoria — INTEGRADO (prioritario)
Ajustes → Ayuda → sección «Sonda JIT y memoria»: botón que llama a
`PuenteMotor.sonda()`, resultado visible (JIT ejecutable sí/no, alias
escribible vm_remap, memoria disponible, huella física, detalle del
puente) y «Compartir resultado de la sonda» con el mismo texto.
También está en el buscador de ajustes.

### 3. Setup fiel 5 pasos — INTEGRADO
Original (`setup/SetupSteps.java` + `ui/SetupPage.java`): bienvenida,
5 pasos contados (acceso, claves, firmware, juegos, kits) y final;
«Más tarde» solo en claves/firmware; sin carpeta de juegos no se
termina (`canFinish`); el paso 5 pregunta si buscar kits, encendido
hasta que el jugador lo apaga, y la respuesta se guarda con
«Continuar» (`feedAnswered`).
- Vista: bienvenida («Configurar», «Las claves, el firmware y las
  carpetas se quedan en este dispositivo»), «Paso N de 5», 5
  indicadores, paso 4 «¿Dónde están tus juegos?», paso 5 «¿Mantener
  tus juegos al día?» con interruptor «Buscar kits nuevos — Una vez
  al día en Wi-Fi, desde peanuts-kits en GitHub» y las dos frases del
  original según esté encendido o apagado. Fuera «Saltar la
  configuración» y el «Más tarde» de la carpeta.
- Flujo (`Tienda`): carpeta → paso 5 (ya no termina), terminar exige
  carpeta elegida, avanzar llega hasta el 5.
- Validación como el original: un archivo que no parece `prod.keys`
  (sin `master_key`/`titlekek`/`key_area_key`) se rechaza con «No es
  un prod.keys. Nada ha cambiado.»; firmware debe ser .zip o carpeta
  con .nca, si no «No se ha leído…». Leer las fuentes del firmware de
  verdad sigue siendo del importador con las claves.
- Adaptación iOS declarada en la propia pantalla: no hay acceso a
  todos los archivos; cada elección entra por el selector y queda
  como bookmark. No se portó el cacahuete que se agrieta
  (`SetupPeanut`) ni la pantalla final automática con espera de
  escaneo: al terminar se entra a la biblioteca.

### 4. Temas en Forms — INTEGRADO
`ios/PeanutsIOS/TemaFormulario.swift`: fondo del tema sin fondo del
sistema, filas con color de tarjeta, texto y acento del tema, y
esquema claro/oscuro según la luminancia del fondo (para lo que
SwiftUI pinta por su cuenta: texto secundario, separadores,
interruptores, barras). Aplicado en la raíz y en los 20 `Form`/`List` (21 sitios)
de la app (Ajustes y su buscador, amiibo, menú en el juego,
interruptores y su editor, Local, página de juego, partidas/mods,
usuarios/Mii, ayuda, importar, catálogo). Los 12 temas +
personalizado ya existían con colores exactos.

### 5. Toggles mudos — CABLEADOS los que pueden, DECLARADOS el resto
Inventario contado: de 30 Bool de `AjustesApp`, 17 no los leía nadie
fuera de su fila. Ahora:
- **Vivos**: vibración de la app (manda sobre la háptica del mando),
  movimiento reducido (sin animaciones, en la raíz), pantalla de
  inicio (pestaña al abrir; «Continuar» abre Biblioteca), pestaña de
  mods (el raíl del menú rápido la oculta), panel en el juego (no se
  abre), empezar en pausa, vista de desarrollador (enciende las
  opciones de desarrollador), amiibo global (con el del juego,
  PN_AMIIBO), buscar kits nuevos (feed, abajo). Ya vivían: mostrar
  fps, resolución dinámica global, mostrar opciones de desarrollador,
  vista de inicio.
- **Declarados en su sección** (se guardan; se aplicarán con la
  pieza que falta, dicho en la pantalla): solo mientras carga /
  construir de noche (construcción), ignorar PC, carpeta propia de
  partidas (selector con el motor), filtro CRT y CRT companion
  (presentación Metal), generación de fotogramas (ya declarado),
  núcleos rápidos / aprender shaders (motor/construcción), companion
  junto al juego (panel; nota ya existía), rotación y pantalla
  encendida preparando (ventana de juego), sonidos de menú (aún no
  hay sonidos), avisos emergentes y su sonido/tiempo/tamaño/cantidad
  (avisos sobre el juego), actualizaciones beta (sin
  autoactualización en LiveContainer), experiencia suave / aviso de
  gráficos / aviso del driver / sonido de otras apps
  (construcción/audio).
- Por juego (mantener 60, velocidad completa, trucos, link play,
  vibración, etiquetas Xbox, ahorro RAM, etc.) se guardan y viajan
  con los ajustes del juego; los aplica el motor al arrancar, que es
  de otro frente. No se fingió efecto en la vista previa salvo los
  de arriba.

### 6. .pnc zip v2 — INTEGRADO
`ios/PeanutsIOS/FormatoPncV2.swift` (Foundation, sin dependencias),
fiel a `touch/Pnc.java` + `ControlsDoc.java`:
- Lee v2 (zip con `controls.json` format/version 2/revision 4,
  layout, settings tipados, games con layout/presets/settings,
  source, pictures, designs, skins bajo `skins/<carpeta>/`,
  `editor/backdrop.jpg`) y v1 (texto JSON). Versión mayor rechazada
  con las palabras del original; revisión mayor se lee y lo
  desconocido se conserva en `keep` (≤ 64 KiB) y se reexporta sin
  pisar nada propio. Límites del original: archivo 64 MiB,
  desempaquetado 96 MiB, texto 4 MiB, imagen 8 MiB, 1024 entradas,
  16 skins, 32 preajustes por juego, 24 controles al anfitrión.
- `DocumentoControles` valida como el original (ids, tipos,
  pulsaciones, turbo/macro/interruptor, modos de stick, cruceta en
  cruz y su forma, colores #RRGGBB, rangos) y conserva campos
  desconocidos en documento/look/pantalla/control/paso de macro.
- Zip propio: escribe «stored» (lo lee cualquier lector, incluido el
  `ZipInputStream` del original) y lee «stored» y «deflate» (lo que
  escribe el original) con inflate RFC 1951 en Swift y CRC por
  entrada; descriptor de datos resuelto vía directorio central.
- Conversión con `DisposicionTactil`: pantalla apaisada más ancha,
  ids del original ↔ iOS, extras ↔ botones combinados, ajustes que
  la disposición tiene (opacidad, háptica y fuerza, botón
  mostrar/ocultar, ocultar tras, rejilla, invertir Y, sensibilidad,
  modos de stick, fondo del editor). Lo que esta traducción aún no
  tiene (turbo, macros, diseños, skins, otras pantallas, ajustes sin
  sitio) vuelve **nombrado** en el aviso de importación, no se pierde
  en silencio; el paquete entero queda disponible para reexportar.
- Editor táctil: «Compartir como .pnc» comparte el zip v2 de verdad
  (archivo temporal «Mi disposición.pnc», rehecho al cambiar la
  disposición); importar acepta v2/v1 y, como legado, el JSON propio
  anterior. Texto de la sección actualizado a la verdad.
- No portado, declarado: conversión RetroArch/ARMSX2 y skins como
  aspecto aplicable (se leen y se nombran; instalarlas es otra pieza).

### 7. Feed de kits con permiso — INTEGRADO
`ios/PeanutsIOS/FeedKits.swift`, fiel a `PnkFeedClient`/`KitsAhead`:
- **Nada descarga sin el sí del jugador**: apagado hasta responder en
  el paso 5 del setup o en Ajustes › App; un «ahora no» cuenta como
  no. (El original no-release lo trae encendido hasta responder;
  aquí nace apagado y está declarado en el código.)
- Solo HTTPS también en redirecciones y sin userinfo; topes del
  original (feed 16 MiB, firma 4 KiB, delegaciones/revocaciones
  4 MiB, kit 64 MiB), 2 reintentos, firma normalizada como el
  original (128 hex o 64 bytes crudos), verificación Ed25519 del
  verificador Rust ya enlazado contra claves raíz del bundle +
  delegaciones/revocaciones bajadas (solo un 404 es «no hay»),
  anti-rollback por serial (con fallback a `version`) y fecha,
  caché atómica en ApplicationSupport/kits-feed.
- Ajustes › App › Para tus juegos: interruptor «Buscar kits nuevos»,
  modo por adelantado (para mis juegos / para todos / solo al
  construir), «Usar datos móviles», «Buscar kits ahora» (petición
  expresa, como `syncFeedManual`) y la lista del feed con versión o
  «necesita una app más nueva». Al abrir la app, comprobación diaria
  solo con permiso, una vez al día y en Wi-Fi salvo datos móviles.
- `descargarKit` baja a preparación y comprueba SHA-256; **no
  instala**: instalar sigue pidiendo el sí en la ficha del kit.
- Pendiente declarado: BGTask en segundo plano (exige declarar en
  Info.plist; hoy la comprobación diaria es al abrir), bajar kits por
  adelantado según el modo y aplicar delegaciones/revocaciones con
  seriales mínimos persistidos (hoy se cargan al sincronizar).

## Verificación
- `audit/solucion-total/harness_superficie.py`: 14/14 OK — zip
  deflate como el original, zip stored como escribe `ZipPnc` leído
  por `zipfile` con CRC, vector CRC32, forma/límites de
  controls.json, lógica de pasos de `SetupSteps`, y con clang la
  lectura de tablas por sección estilo `plat_table`
  (pnamiibo=2, pnforce=1).
- No hay Swift en esta máquina: el Swift nuevo no se compiló aquí.
  Balance de llaves/paréntesis comprobado en los 16 archivos Swift
  tocados; la compilación real la dice CI tras regenerar ci-repo.
  Los archivos nuevos entran solos: el target de la app recoge el
  directorio `ios/PeanutsIOS/` (project.yml generado).
- Otros frentes editaban en paralelo (PaginaJuego, PeanutsIOSApp,
  ConstructorJuego, VentanaJuego): se releyó cada archivo antes de
  tocarlo y los cambios son puntuales.

## Riesgos
1. **Swift sin compilar localmente** (FormatoPncV2 1715 líneas,
   FeedKits 547, TemaFormulario 58 + integraciones): el primer CI
   puede destapar errores de tipos; están escritos en Swift llano de
   Foundation/SwiftUI, sin APIs exóticas. Puntos a vigilar:
   `listRowBackground` sobre Form, `@EnvironmentObject` en el
   modificador de tema (orden en raíz ya corregido), continuación de
   `NWPathMonitor`, patrones `if case ... ? =` sobre opcionales.
2. **Online en Apple**: el gate nuevo solo se ejerce con
   `PN_ONLINE=1` + cuenta; sin eso es código muerto como hoy. Cuando
   se encienda, `pn_net.c` trae supuestos de Android (numeración de
   errores guest, DNS) que habrá que probar en dispositivo; el
   frente de motor debe re-auditar red al cablear el arranque
   (pasada 56).
3. **Setup sin salida**: sin carpeta de juegos ya no se puede saltar,
   como el original. Quien ya completó el setup no lo vuelve a ver;
   quien lo reabra desde Ajustes con carpeta elegida puede terminar.
   Si el selector de carpeta fallara en LiveContainer, el usuario
   quedaría en el paso 4: es el comportamiento fiel, pero conviene
   probarlo en el iPhone.
4. **Validación de claves por forma**: un prod.keys con otro formato
   de nombres podría rechazarse; se aceptan tres claves maestras
   conocidas y el aviso dice qué pasó. La validación de verdad es
   del importador.
5. **Feed**: la URL por defecto es la del original
   (davdxpx/peanuts-kits); los kits de ese feed piden FEATURES de
   Android y el verificador los filtrará como no usables en iOS
   hasta que haya kits iOS — la UI lo dice («necesita una app más
   nueva» / sin kits para esta app), no finge que sirven.
6. **Manifiesto**: sin regenerar `motor-origenes.tsv`/`ci-repo`, el
   CI del coordinador debe regenerar antes de subir o el --check
   fallará por los 3 archivos C tocados.
