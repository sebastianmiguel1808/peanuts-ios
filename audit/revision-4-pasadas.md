# Revisión en 4 pasadas — escaneo, vistas y página de juego

Orden de Sebastián (2026-12-27): seguir trabajando con la última versión
(v0.2.3-1), traducir todo exactamente para iOS y, una vez terminado,
analizarlo 4 veces a fondo en busca de errores y solucionarlos. Esta revisión
cubre TODO el código iOS resultante (`ios/PeanutsIOS/*.swift`, 7 archivos),
no solo lo nuevo. Cada pasada corrige antes de la siguiente.

Piezas de esta entrega: escaneo real de la carpeta de juegos
(`Escaneo.swift`), vistas Fila y Carrusel + Continuar/Nuevos + salto por
letra (las 5 vistas del original), página de juego completa con las 12 áreas
(`PaginaJuego.swift`) y persistencia real (biblioteca encontrada, ajustes por
juego y de la app en JSON propio; carátulas propias en el contenedor).

## Pasada 1 — Sintaxis, APIs SwiftUI iOS 26 y compilabilidad probable en CI

Método: balance de llaves/paréntesis/corchetes por archivo (sin strings ni
comentarios), búsqueda de botones muertos, `try!`, `hashValue` como id y
APIs dudosas. Sin `swiftc` ni Xcode en esta máquina: la compilación real
sigue tocando en CI macOS.

Errores encontrados y corregidos:

1. `ForEach(opciones, id: \.valor)` sobre tuplas etiquetadas en
   `SelectorPredeterminado`: key path a elemento de tupla, compilación
   dudosa → `ForEach(Array(opciones.enumerated()), id: \.offset)`.
2. Carátula real con `scaledToFill` + `aspectRatio` sin recorte firme:
   podía desbordar la tarjeta según el tamaño propuesto → base cuadrada con
   la imagen en `overlay` y `clipShape` sobre el conjunto.
3. Identificador con tilde (`raílLetras`): válido en Swift, pero frágil
   para herramientas → `railLetras`.
4. Ya corregido en esta entrega antes de la pasada: `Selector.id` era
   `hashValue` (inestable entre ejecuciones) → `rawValue`.
5. Botones muertos `{}` heredados del esqueleto (página de juego, Importar,
   Ajustes, menú en el juego): todos cableados a selectores, avisos veraces
   o estado real. Los únicos `{}` restantes son botones de cancelar/cerrar
   de alertas, que es su comportamiento correcto.

Sin errores: balance 0/0/0 en los 7 archivos; APIs usadas existen en
iOS 26 (`navigationDestination(item:)`, `scrollTargetBehavior(.viewAligned)`,
`refreshable`, `ShareLink`, `fileImporter`, bookmarks `.minimalBookmark` /
resolución `.withoutUI`, `Binding` por dynamic member sobre ajustes).

## Pasada 2 — Lógica, estado, persistencia, bookmarks y casos borde

Casos revisados: sin claves, sin firmware, sin carpeta, carpeta vacía,
versión no probada, saltar el setup, actualización/DLC sin base, juego sin
perfil, juego sin title ID en el nombre, reescaneo con la página abierta,
mover sliders, elegir carátula propia y reescanear.

Errores encontrados y corregidos:

1. **Base + actualización + DLC del mismo juego salían como entradas
   duplicadas** (title ID distinto por archivo, mismo perfil): ids repetidos
   en la biblioteca → fusión por juego al aplicar el escaneo (archivos,
   carátula, versión y estado combinados).
2. **Binding de ajustes por índice guardado**: un reescaneo que reordenara
   la biblioteca con la página abierta escribiría en otro juego → acceso
   por id en cada lectura/escritura.
3. `Dictionary(uniqueKeysWithValues:)` podía caer con ids duplicados →
   `uniquingKeysWith` conservando el primero.
4. **Carátula dentro de la carpeta volcada** (cover.jpg junto a romfs/) no
   se detectaba, solo la de la carpeta padre → búsqueda también en la raíz
   del juego, con ruta relativa (nunca absoluta).
5. **Toque + pulsación larga disparaban ambos** (`Button` +
   `simultaneousGesture`): abriría el aviso de construir y la página a la
   vez → `onTapGesture` + `onLongPressGesture` en tarjetas, filas,
   carátulas y carrusel, con menú contextual como vía accesible.
6. Guardar el JSON de estado en cada tick de un slider → pausa de 400 ms
   con cancelación; el último valor es el que se escribe.
7. Heredado y corregido en esta entrega: registrar claves/firmware/carpeta
   daba el paso por hecho aunque el bookmark fallara (pastilla verde sin
   acceso real) → sin bookmark no se registra y sale aviso; ajustes por
   juego y de la app no se persistían → JSON propio con decodificación
   tolerante a campos nuevos; la biblioteca mostraba los 282 del catálogo
   como si estuvieran en el iPhone → solo juegos encontrados, catálogo
   completo en Acerca de › Juegos con buscador y contador.
8. Verificado por simulación de las expresiones: title ID y versión se
   extraen bien de `Juego [0100C49025D3E000][v1.8.0].nsp`, actualización
   `…800` se cruza con su base, un hash sin `01` inicial no se confunde
   con title ID, y sin versión en el nombre el estado es «Falta construir»
   con la versión del perfil, sin inventar la de la copia.

Sin errores tras corregir: saltar el setup deja biblioteca vacía con acceso
a elegir carpeta; sin claves/firmware construir avisa antes, como el
original; versión detectada fuera del perfil → «Versión no probada» y
diálogo «Construir igualmente» con el aviso traducido; listo solo si hay un
`.nup` construido en la carpeta.

## Pasada 3 — Fidelidad al original 0.2.3

Contra `menu-inventario.md`, `video-treppex.md` y `traduccion-completa.md`:

1. **Chips de filtro siempre visibles** → como el original, un chip solo
   aparece si hay juegos en ese estado (Todos siempre; el activo no
   desaparece). Contadores reales del escaneo.
2. Confirmado sin cambios: cabecera en orden Buscar/Ordenar/Vista/
   Construir todo/Ayuda/Ajustes; 5 vistas (Cuadrícula, Fila con elegido
   grande, Compacta con estado en palabras y tiempo jugado, Carrusel con
   snap, Carátulas sin nombre); Continuar y Nuevos; salto por letra;
   toque = jugar/construir, mantener pulsado = página del juego.
3. Confirmado: página de juego con Jugar amarillo y las **12 áreas en el
   orden del original** (Gráficos, Mods y trucos, Partidas, Opciones del
   juego, Controles, amiibo, Companion, Construir, Archivos, Ayuda,
   Peanuts Online, Avanzado), subtítulo de estado en cada tarjeta, sin
   perfil solo Partidas y Almacenamiento con aviso, diálogos con
   «Predeterminado (…)» primero, escala 0,5×–2×, modo Sobremesa/Portátil,
   límite de fps con 90/120 experimentales, MetalFX donde el original usa
   SGSR/FSR, Ahorro de RAM y Usar núcleos rápidos en Avanzado.
4. Textos en español; quedan en inglés solo nombres propios del original
   (Companion, Link Play, MetalFX) y el término original entre paréntesis
   en explicaciones (RAM saver, Use fast cores).
5. Huecos de fidelidad conocidos, no errores de esta entrega y marcados en
   el mapa: pellizco para columnas en Cuadrícula/Carátulas, ajustes
   globales completos (10 secciones + buscador; hoy 6 secciones parciales),
   catálogo de ~665 interruptores avanzados, editor táctil y de Miis,
   temas que faltan (Frost, Glass, Iridescent, Monochrome, Custom).

## Pasada 4 — Seguridad, privacidad y verdad de estados

1. **Carátula propia se perdía** al reescanear o reiniciar (solo vivía en
   memoria y el escaneo la pisaba) → se guarda en el contenedor con nombre
   reversible (id en base64 seguro, también para juegos sin title ID) y
   gana a la de la carpeta.
2. Sin red: no hay `URLSession` ni URLs en el código; nada se descarga sin
   permiso, y el kit `.pnk` importado solo se registra por nombre diciendo
   que su verificación de firma llega con el motor de kits.
3. Solo rutas relativas en el estado guardado y en pantalla; el registro
   compartible (acción del jugador) lleva nombre, title ID, estado y
   nombres de archivo, sin rutas absolutas ni claves. Claves y firmware no
   se abren en el escaneo; solo se leen nombres de la carpeta de juegos y
   la carátula si la trae (máx. 5 MB).
4. Nada fingido: sin motor no se construye ni se juega y los avisos lo
   dicen; fps del menú en el juego es «—», sin temperatura ni potencia
   inventadas; Turnip es fila informativa Metal; generación de fotogramas
   sin Lossless.dll se declara pendiente del método Metal; Peanuts Online
   apagado como en Android; amiibo virtual sin NFC fingido.

## Qué solo puede verificarse fuera de aquí

- Compilación real en CI macOS (IPA sin firmar) y, si cae, el log de CI.
- En el iPhone 17 Pro en LiveContainer: selectores y bookmarks reales,
  escaneo de su carpeta con sus juegos, carátulas reales, gestos
  toque/pulsación larga, persistencia tras cerrar y reabrir, y el aspecto
  con cada tema. Sin fechas ni fps prometidos.


## Tanda 2 — Ajustes globales, temas, interruptores DM_*, pellizco (2026-12-27)

Piezas: Ajustes globales completos (`AjustesGlobales.swift`: 10 secciones con
barra lateral en el orden del original, buscador global con índice fila→
sección, filas del inventario §4, explicación bajo filas, persistencia JSON
existente con decodificación tolerante), temas que faltaban (Monocromo,
Escarcha, Iridiscente, Cristal con colores exactos de `peanuts_themes.xml`,
más Personalizado fondo+acento con las paletas Ground/Accent exactas y
selector), catálogo de interruptores (`interruptores.json`: 662 filas
generadas de `advanced_settings.tsv` + significados de `env_switches.tsv`;
editor global en Desarrollador y por juego en Avanzado, Auto por defecto,
chips/opciones, buscador por nombre o `DM_`, grupos Experimental/
Desarrollador, internos nunca mostrados, restablecer todo, env.txt
compartible) y pellizco para columnas en Cuadrícula/Carátulas recordado en
ajustes.

### Pasada 1 — Sintaxis/APIs
- `List(resultados, id: \.0)` sobre tuplas: key path a elemento de tupla,
  compilación dudosa → `enumerated()` con `\.offset`.
- Balance 0/0/0 en los 9 archivos Swift; sin `try!`; únicos botones `{}`
  son cancelar/cerrar de alertas. APIs: NavigationSplitView, searchable,
  ShareLink, MagnificationGesture, Binding por dynamic member — existen en
  iOS 26. Compilación real sigue tocando en CI macOS (sin Xcode aquí).

### Pasada 2 — Lógica/estado/persistencia
- Vista de inicio elegida en Ajustes no se aplicaba ni la vista actual se
  recordaba → la biblioteca arranca en `vistaInicio` y la guarda al cambiar
  (home_view del original).
- Pellizco con `.gesture` podía robar toque/scroll → `simultaneousGesture`
  en Cuadrícula y Carátulas; columnas acotadas 2–6 y persistidas.
- Interruptores: Auto = ausente (no se escribe en env.txt); fijados de
  desarrollador siguen visibles aunque se apague su interruptor, para no
  esconder valores activos; decodificación tolerante de campos nuevos.

### Pasada 3 — Fidelidad 0.2.3
- 10 secciones y orden exactos; GPU fila informativa Metal sin Turnip;
  MetalFX donde el original usa SGSR/FSR; Online apagado como Android;
  actualización = comprobar + descargar IPA, sin autoupdate fingido;
  temas con hex exactos del repo, Personalizado fondo+acento como el
  original; interruptores con claves internas en inglés y Auto/chips/
  grupos como Advanced. Etiquetas y significados de interruptores son los
  del original (inglés) donde no hay traducción; la interfaz va en español.

### Pasada 4 — Seguridad/verdad
- Sin red en el código (sin URLSession ni URLs): comprobar actualizaciones
  no finge una comprobación hecha. Nada se descarga sin permiso.
- Interruptores guardados y env.txt generado, pero la pantalla dice que
  aún no se aplican al motor. Filas que esperan motor/editor (usuarios/
  Miis, companions, autoprueba) lo declaran en vez de fingir función.
- env.txt compartible solo lleva claves/valores que fijó el jugador.

### Solo verificable fuera de aquí
- Compilación en CI macOS (IPA sin firmar) y en el iPhone en LiveContainer:
  barra lateral en pantalla pequeña, buscador, pellizco real, temas
  nuevos/personalizado, editor de interruptores y persistencia tras
  reiniciar. Sin fechas ni fps prometidos.

## Tanda 3 — Editor táctil, usuarios/Miis, amiibo, partidas/mods/trucos, companion/menús/overlay, Local (2026-12-27)

Piezas: modelos de superficie persistidos en el JSON propio
(`ModelosSuperficie.swift`: disposición táctil global/por juego, usuarios,
Miis, amiibo, copias de partida, mods, trucos con código, ajustes Local;
decodificación tolerante y `EstadoGuardado` tolerante para no perder la
biblioteca de tandas anteriores). Editor táctil completo
(`ControlesTactiles.swift`: arrastrar con snap sobre rejilla, fondo
oscuro/último juego/foto propia persistida, probar con háptica, tamaño
0,5×–4×, ocultar, resetear, color/opacidad por botón, botones mostrados,
Home/Capture opcionales, combinados, sticks bajo el pulgar/cámara/invertir,
sensibilidad, cruceta separada, háptica con fuerza, ocultar tras no tocar,
botón mostrar/ocultar, ajustar a pantalla, espaciado/desplazamiento,
skins, herencia global→juego, compartir/importar `.pnc`; RetroArch/ARMSX2
declarado pendiente de verificar formato). Usuarios/Miis
(`UsuariosMii.swift`: crear/editar/borrar, foto propia en el contenedor,
Mii como imagen, activo global y por juego, «¿Quién juega?» al abrir si
hay varios, editor Mii con vista previa dibujada declarada —sin fingir el
render del firmware—, importar/compartir Mii). amiibo (`Amiibo.swift`:
colección por nombre o importada con bookmark, foto configurable, asignar
por juego, global apagado por defecto, sin NFC; BD offline declarada
pendiente). Partidas/mods/trucos (`PartidasMods.swift`: copias con fecha
por juego/usuario, importar con bookmark y tamaño, restaurar registrada
—aplicarla es del motor—, copiar a otro usuario, borrar registro sin tocar
el archivo; mods romfs/exefs/.pchtxt/IPS/.mncf/zip/carpeta con interruptor
y orden por arrastre, toca-código declarado; trucos parseados de secciones
[Nombre] con su código guardado, interruptor, valor numérico, apagar
todos y exportar en formato Atmosphère). En el juego (`EnJuego.swift`:
vista previa fiel desde Companion —sesión izquierda con carátula/versión/
tiempo, volver, pausa, menú rápido, copia con fecha de la última, botones,
compartir registro, parar con «Seguir jugando» primero; rápido derecha con
raíl Rendimiento/Pantalla/Trucos/Mods/Jugadores/Controles/Peanuts/Ajustes
del menú; panel companion deslizable con tamaño/transparencia persistidos
y estadísticas sin companion; overlay con fps/frametime/1% low «—» y
estado térmico sin cifras—). Local (`Local.swift`: crear/unirse, ID de
jugador persistido, jugadores/anfitrión, reloj del anfitrión, paquetes
grandes; sala preparada sin fingir conexión, red real pendiente del motor;
Online apagado). Cableado en página de juego (Controles, amiibo,
Companion, Online/Local, Mods, Partidas) y Ajustes (Controles, Usuarios);
menú en el juego esqueleto anterior retirado de `Vistas.swift`.

### Pasada 1 — Sintaxis/APIs
- Enlaces `$…usuarios[indice].nombre` y `$…miis[indice].*`: subíndice sobre
  `Binding` de compilación dudosa → enlaces por id con key path
  (`campoUsuario`/`campoMii`/`campoMiiDoble`).
- `Form` de ajustes del editor anidado en `ScrollView` con altura fija:
  recortaba secciones → pila de secciones en la misma página.
- Toque en el contenedor del menú de sesión cerraba también al pulsar sus
  botones → retirado; se cierra con Volver al juego.
- Fila amiibo atenuada por `disabled` fuera de un juego → botón plano.
- Balance 0/0/0 en los 16 archivos Swift tras corregir dos llaves de más
  introducidas al unificar selectores (pasada 4); sin `try!`, sin tipos
  duplicados ni vistas referenciadas sin definir. Sin Xcode aquí: la
  compilación real sigue tocando en CI macOS.

### Pasada 2 — Lógica/estado/persistencia
- El ID de jugador Local se generaba antes de activar el guardado y no se
  persistía → se genera tras cargar, con guardado activo.
- Mods legados (nombres en ajustes) resucitaban tras borrarlos →
  migración única que limpia el legado.
- Exportar trucos perdía su código → el parser guarda las líneas bajo cada
  [Nombre] (campo opcional, JSON anterior sigue decodificando) y la
  exportación las incluye; verificado por simulación del parser.
- Foto de fondo del editor no persistía (quedaba «Foto propia» en negro)
  → archivo en el contenedor como las fotos de usuario.
- Borrar usuario dejaba copias huérfanas → se van sus registros (el
  archivo del jugador no se toca); borrar amiibo dejaba su nombre en los
  ajustes del juego → se limpia al borrar.
- Tamaño/transparencia del panel companion no persistían → ajustes por
  juego con decodificación tolerante.

### Pasada 3 — Fidelidad 0.2.3
- Añadido lo que faltaba de superficie: «¿Quién juega?» al abrir, foto de
  amiibo configurable, instalar companion desde archivo (.dsmod.zip con
  bookmark; checksum/runtime declarados), filas Forma/Tamaño/Posición en
  Pantalla y Tamaño/Texto/Se abre como/Empezar en pausa en Ajustes del
  menú, buscador de ajustes con editor táctil/Local/¿Quién juega?
- Confirmado: orden de áreas y herencia sin cambios; Online apagado;
  companion en panel, no segunda pantalla; Turnip sigue fila Metal.

### Pasada 4 — Seguridad/verdad
- Tres vistas tenían dos `fileImporter` (en SwiftUI solo responde uno):
  editor táctil, amiibo y mods/trucos unificados con selector único como
  Importar. Al unificar entraron dos llaves de más: detectadas por el
  balance y retiradas.
- Companion importado solo guardaba el nombre → ahora también bookmark.
- Sin red en el código (sin `URLSession` ni URLs): nada se descarga sin
  permiso; Local no anuncia salas ni finge conexión; fps «—» sin motor;
  temperatura = estado térmico sin grados; Mii dibujado declarado, no
  render de firmware; BD amiibo y Get mods declarados pendientes, no
  inventados. Archivos del jugador por selector+bookmark, lecturas con
  tope (trucos/Mii/.pnc 1 MB, imágenes 5 MB), exportaciones sin rutas.

### Solo verificable fuera de aquí
- Compilación en CI macOS (IPA sin firmar) y en el iPhone en LiveContainer:
  arrastrar botones con el dedo, háptica, selectores/bookmarks nuevos,
  «¿Quién juega?», panel companion sobre la carátula, persistencia tras
  reiniciar de toda la superficie. Sin fechas ni fps prometidos.

## Tanda 4 — Fase 0 motor: reunión de fuentes, puente y CI (2026-12-27)

Piezas: manifiestos exactos de reunión (`engine/manifests/
peanuts-portable.md`, `nxnative-apple.md`), auditoría de drift
(`audit/motor-reunion.md`), puente Swift<->motor
(`engine/puente/PeanutsMotor.h/.c` con stub veraz,
`ios/PeanutsIOS/PuenteMotor.swift` + bridging header), app conectada al
puente (Construir todo, toque/Jugar/Construir y «Construir igualmente»
en biblioteca y página de juego, estado en interruptores DM_* y en
Ayuda), target motor separado en `ios/project.yml` y CI con `engine/**`.

Bloqueo declarado: una comprobación de seguridad de ejecución sobre
`upstream/` prohíbe copiar/mover/ejecutar ese código hasta autorización
expresa de Sebastián para ese paso. No se copió ni una línea de
upstream a `engine/`; inventario y drift salen de lectura plana y de
las auditorías previas. Perfiles: no se duplican las 285 carpetas
(catálogo JSON + perfil por kit firmado, como el original).

### Pasada 1 — Sintaxis/APIs
- Balance 0/0/0 en los 17 archivos Swift; sin tipos duplicados, sin
  `try!`; YAML de proyecto y workflow parsea.
- Stub C compilado y probado en esta máquina con `cc -Wall -Wextra
  -Werror` y un arnés propio: versión/estado, construir todo y por
  juego, lanzar sin title ID (argumento inválido), parar, aplicar
  env, buffers pequeños y registro con tamaño previo. Todo devuelve
  «no enlazado» con motivo; ningún camino finge éxito.
- Sin Xcode/swiftc aquí: enlace Swift<->C y xcodegen con
  `../engine/puente` se verifican en CI macOS; error esperado si cae:
  enlace o ruta del target motor, corregible con el log sin tocar la app.

### Pasada 2 — Lógica/estado/persistencia
- Error encontrado y corregido al cablear: la alerta «Construir
  igualmente» de la página de juego llamaba a `avisoConstruccion()` sin
  juego tras cambiar su firma → pasa el juego actual; en el área
  Construir se guarda `juegoPendiente` antes de abrir la alerta para
  no construir «todo» por error.
- Error encontrado y corregido: construir/lanzar no pasaban el
  env.txt al puente → ahora pasa el efectivo (global heredado, el
  juego gana) y Construir todo el global, como la herencia del original.
- La vista previa en el juego sigue cerrándose con Parar sin llamar al
  motor: es vista previa, no un juego en marcha.

### Pasada 3 — Fidelidad 0.2.3
- La auditoría anterior daba por hecho `plat_apple.h` como pieza única
  de nxnative; en el árbol actual no existe y el código Apple está
  disperso/orientado a Mac → manifiesto corregido archivo a archivo y
  drift documentado (gpb_* vs Metal, DMSH_CHAIN, PNPR vs perfil
  compilado, colisiones de nombres, alcance Switch 2/arm32 fuera).
- Front iOS/DmIOS y sumidero de audio Apple sin archivo único
  localizado: marcados como huecos a inventariar, no copiados a medias.
- Mensajes en español desde el puente; claves DM_*/env.txt y title ID
  tal cual el original; ningún botón nuevo que el original no tenga.

### Pasada 4 — Seguridad/verdad/licencias
- `engine/` contiene solo código nuevo del port y manifiestos:
  verificado por listado (README, 2 manifiestos, puente .h/.c). Nada de
  upstream copiado, ejecutado ni compilado en esta máquina.
- Sin red en el código Swift (sin URLSession ni URLs); nada se descarga
  sin permiso; el stub no construye, no lanza y no aplica env, y lo dice.
- Licencias declaradas sin sustituir textos: Peanuts/pnk GPL-3.0
  (conjunto GPL-3.0), nxnative MIT, coop con su LICENSE, terceros cada
  uno la suya; los textos se copian con el código cuando se autorice.

### Solo verificable fuera de aquí
- Autorización expresa para copiar upstream -> `engine/` y, tras ella,
  compilación del target motor en CI macOS cerrando símbolos `gpb_*`/
  `plat_*`, IPA sin firmar en LiveContainer y prueba en el iPhone.
  Kits `.pnk`, construcción en el iPhone y primer juego siguen
  pendientes reales. Sin fechas ni fps prometidos.

## Tanda 5 — Copia del motor, capa Apple y shim gpb (2026-12-27)

Autorización expresa de Sebastián: «Sí, autorizo copiar el código de
Peanuts y nxnative a engine/ y compilarlo». Copiados 879 archivos
(23 MB) según manifiestos: núcleo Peanuts 0.2.3 portable + mitad
Apple/Metal de nxnative (incl. front iOS real `front_ios.m`, localizado
en `dm/ios/Sources`), licencias intactas (GPL-3.0/NOTICE, MIT, coop),
sin vk_android/Android/JNI/Java, sin Switch 2/arm32 (retirado
`pad_switch2_apple.*` tras copiarlo por manifiesto) y sin duplicar los
285 perfiles. Terceros copiados: mbedTLS y zstd; libvpx/dav1d quedan
pendientes de enlazar (declarado).

### Pasada 1 — Sintaxis/compilación
- Puente + shim compilados aquí con `cc -Wall -Wextra -Werror` y arnés
  propio (versión, env guardado, lanzar sin title ID, registro real).
  Errores encontrados y corregidos: parámetro sin usar en construir,
  indentación engañosa en dos funciones de stats del shim.
- C portable que compila en sintaxis aquí: deswizzle CPU, nx_lz4,
  nx_zip, nx_crypto, peanuts_frametime. `profile_rt.c` no: falta
  `schema_stamp.h` generado por `gen_runtime_profile.py` (paso de
  build documentado, no inventado).
- `plat_apple.c`/`front_peanuts.m` no compilan aquí (sin SDK Apple):
  revisión manual contra plat.h; compilación real en CI macOS.

### Pasada 2 — Lógica/enlace/drift
- `plat.h` copiado parcheado para Apple: PLAT_APPLE/IOS, PLAT_TABLE
  Mach-O `__DATA`, símbolos asm con `_`/`@PAGE`, slots por clave
  pthread, macros UC de Darwin, PLAT_ENOATTR=ENOATTR.
- `plat_apple.c` implementa toda la interfaz: tiempo Mach, memoria
  vm_read_overwrite/vm_write/mach_vm_remap, footprint, zonas malloc,
  ptrmap propio, slots, hilos Mach (suspend/regs/QoS), semáforos y
  colas dispatch, señales, F_GETPATH, clonefile, RENAME_SWAP, xattr,
  hw.machine, CommonCrypto SHA-256, mergesort. Huecos declarados:
  qos_override NULL, JIT depende de LiveContainer/SideInstaller.
- Shim `gpb_*->mtl_*`: 24 funciones delegan con símbolos débiles
  (NULL si Metal no enlaza, resultado seguro + aviso una vez);
  exec/present/reg_*/tex/prog quedan huecos neutros declarados porque
  `tex_t/prog_t` difieren entre árboles. Los 59 símbolos gpb_* usados
  tienen definición en el shim (comprobado por comm).
- Bionic real guardado con `#if __APPLE__`: android/log -> stderr en
  peanuts.c, process_vm_readv -> plat_mem_read en hle_svc.c,
  memfd_create -> mkstemp+unlink en hle_fs.c. Quedan menciones en
  comentarios y `/proc/self/maps` en rutas de diagnóstico/companion
  (en iOS fopen falla y el fallback corre; pendiente sustituir por
  vm_region en la fase de companion).
- Colisiones de nombre entre árboles: solo `nvn_deswizzle.c` y
  `nvn_tex.c` (directorios separados; no entran ambos al target hasta
  reconciliar nvn_obj.h).

### Pasada 3 — Fidelidad 0.2.3
- DMSH_CHAIN difiere (Peanuts 077302b21a05, nxnative a0c0ae340c91) y
  dmsh_abi.h también (94 vs 258 líneas): se conserva la cadena de
  Peanuts para sus perfiles/kits y la de nxnative queda en
  engine/apple como referencia; unificar exige regenerar con
  dmsh_chain.py y revalidar tablas de perfil, no un renombre.
- PNPR manda: perfil genérico de Peanuts en tiempo de ejecución; el
  backend Metal leerá de ahí. Sin perfiles duplicados.
- Puente ya real en versión/estado/env.txt/registro; construir/lanzar
  rechazan con el motivo exacto (exec/present/reg_* + CI macOS).

### Pasada 4 — Seguridad/licencias/verdad
- Licencias verificadas presentes; conjunto GPL-3.0 declarado.
- Sin red nueva; el shim no finge GPU (símbolos débiles + huecos
  neutros con aviso); front por defecto no finge ventana ni teclado.
- project.yml/CI incluyen puente+plat+shim+front en PeanutsMotor y
  comprueban piezas del motor antes de compilar el IPA sin firmar.
  El núcleo entero aún NO enlaza en el IPA: declararlo así hasta que
  CI macOS compile el target motor completo.

### Solo verificable fuera de aquí
Compilación CI macOS (plat_apple, front, shim contra Metal real),
enlace del núcleo tras reconciliar nvn_obj.h, kits .pnk, construcción
en el iPhone y primer juego en LiveContainer. Sin fechas ni fps.

## Tanda 6 — Motor entero enlazado, shim reconciliado, kits .pnk (2026-12-27)

1. **Compilación/enlace**: `schema_stamp.h` generado real (byte a byte
   igual al generador original; `tools/regenerar_schema_stamp.py`,
   profile_rt.c sintaxis limpia). Shim gpb v2: tex_t/view_t/samp_par
   idénticos entre árboles, prog_t compatible (sd@8, depth=0); exec
   con traductor de records (ops 54-57 remapeadas, BIND_TEX1 con
   bases aplicadas, CALL inline, arnés con mtl_exec falso: ops
   25 47 58 54 0 TEST_OK); present/reg_*/tex/prog delegan a mtl_*.
   Huecos exactos: WAIT_EVENT/WAIT_SYNC caen con log (espera CPU
   podría bloquear la misma submission), exec_rest/sub_index no-op,
   mdi_n/mdi_stride se pierden, tex_write_region marca sin staging
   directo, estadísticas sin equivalente neutras. Target PeanutsMotor
   con 487 fuentes (`tools/generar_proyecto_motor.py` genera
   project.yml + manifiesto; `--check` en CI), terceros copiados
   (libvpx, dav1d, mbedTLS, zstd, SPIRV-Cross, ankerl/astc/bc/
   nlohmann/stb/vulkan-headers), frameworks Apple y `-force_load`
   de libpeanuts_kits.a. Sintaxis aquí (Linux, stub
   TargetConditionals): 388 OK / 25 FAIL / 34 NEON saltados / 40
   .m+.S solo CI. Fallos reales corregidos: hle_audio/hle_movie/
   hle_movie_av1 de Peanuts son Android (AAudio/AMediaCodec) → entran
   las Apple de nxnative; pack_worker Python excluido declarado;
   spirv_msl.hpp y vka_readback.h copiados; bool sin stdbool en
   hle_hid.c; front_user_select colisión ABI → adaptador
   front_adaptador.m; comentarios `reg_*/` que rompían el shim.
   Resto de FAIL = SDK Apple ausente aquí (mach, VideoToolbox,
   sysctl, mcontext, ENOATTR): solo CI macOS.
2. **Lógica/drift**: DMSH_CHAIN de Peanuts manda (perfiles/kits);
   duplicados nvn_tex/nvn_deswizzle excluidos con motivo; main.c
   renombrado peanuts_host_main (no choca con Swift); host_msl_gen.h
   solo fuentes hasta que CI regenere con Metal toolchain (log
   [RED] en runtime, no fingido); puente actualizado a la verdad
   (motor enlazado, arranque aún no cableado).
3. **Fidelidad**: mismos defines del CMake original, modo directo
   NSP/XCI, kits solo datos y nada descarga sin permiso; FEATURES
   iOS gfx.metal/companion.panel sin Vulkan/Turnip/LSFG/segunda
   pantalla (kit que los pida sale en missing y no se instala).
4. **Seguridad/licencias/verdad**: licencias intactas (GPL-3.0,
   MIT, BSD libvpx/dav1d, SPIRV-Cross); kits Ed25519/delegación con
   niveles de confianza, tier 2 solo con sí del jugador; CI sube
   build.log si falla; ningún resultado fingido (puente y KitsPnk
   dicen no_enlazado hasta CI/dispositivo).

## Tanda 7 — CI macOS real: repo ligero y motor reconstruido (2026-12-27)

Restricción verificada: la subida por conector GitHub admite máx. 2000
archivos / 16 MiB UTF-8 y `engine/` pesa 66 MB (3548 archivos). Solución:
el repo lleva solo código nuestro y el workflow clona Peanuts v0.2.3-1
(commit 075173975b2d06fda1cf72c465c8d3d70d5a3538, posterior a la release
solo de catálogo, VERSION 0.2.3) y nxnative
(67b5e6d21c2100f9362bf4fde9692e05b6276059) y reconstruye `engine/` con
`tools/ci_reunir_motor.py` según `tools/motor-origenes.tsv`
(destino/repo/origen/sha256; casado por hash contra upstream: 3508
archivos de upstream, 40 propios/modificados).

1. **Script/CI**: `--check` local sin red OK (3548 archivos, hashes
   exactos, `fuentes-motor.txt` cubierto) y con `--upstream-dir` también;
   simulación completa desde `ci-repo/` en /tmp: reunir + check +
   `diff -qr` contra `engine/` actual idéntico. Workflow: checkout →
   clonar fijado (fetch --depth 1 por SHA) → reunir + check → piezas →
   schema_stamp → host_msl → cargo test + kits iOS → xcodegen →
   xcodebuild sin firmar → IPA; artefactos IPA y build.log siempre
   (`if: always()`), log desde el primer paso. YAML válido, py_compile OK.
   Errores corregidos: `build.log` solo se subía si fallaba y se
   sobrescribía (ahora append y siempre); faltaba `engine/apple/LICENSE`
   en la comprobación de piezas.
2. **Lógica/manifiestos**: el casado por hash prefería repo por prefijo y
   sufijo de ruta más largo (determinista); check negativo probado
   (archivo tocado → 1 diferencia exacta, exit 1). Error encontrado y
   corregido: el symlink propio `rt/include/core/mods -> ../../mods` no
   estaba en el manifiesto ni se recreaba en CI (los `#include
   <core/mods/...>` habrían fallado); reunir lo crea y `--check` lo exige.
   `__pycache__` de py_compile podía colarse en ci-repo: excluido.
3. **Fidelidad**: CI reconstruye el mismo `engine/` byte a byte (diff
   idéntico), mismos commits de los que se copió en tanda 5, sin perseguir
   upstream; schema_stamp/host_msl se regeneran como antes; kits vendor
   viajan por manifiesto desde Peanuts (sin descargar crates en CI:
   `.cargo/config.toml` offline propio se sube con el repo).
4. **Seguridad/licencias/verdad**: `ci-repo/` verificado por
   `tools/preparar_ci_repo.py`: 80 archivos, 2,28 MiB, todo UTF-8, sin
   binarios, sin secretos (patrones de clave privada/token), sin
   juegos/claves/firmware (solo menciones en auditorías); LICENSE GPL-3.0
   íntegra en raíz, MIT de nxnative y licencias de terceros llegan con la
   copia en CI y se comprueban; `.gitignore` ignora upstream y el motor
   reunido salvo los 40 propios (probado con git check-ignore). Nada se
   ha subido aún: siguiente paso, crear repo privado y subir `ci-repo/`.

## Tanda 8 — Arreglo CI #1: ruta de root_keys.toml en trust.rs (2026-12-27)

Fallo CI #1: `cargo test` en `engine/kits`,
`ios-pack-ffi/src/trust.rs:636` hacía
`include_bytes!("../../../app/src/main/assets/pnk-trust/root_keys.toml")`,
ruta del árbol Android que no existe en el árbol reunido (el archivo real
viaja a `engine/kits/trust/root_keys.toml` por manifiesto). Arreglo:
la ruta local ya era `../../trust/root_keys.toml`, pero `trust.rs` se
copiaba de upstream en CI, así que el arreglo no sobrevivía a la reunión.
Vía elegida, la del diseño actual (archivo modificado = «propio», como
`ffi.rs`/`lib.rs`): manifiesto regenerado por hash
(`--generar-manifiesto`), única línea cambiada —
`engine/kits/ios-pack-ffi/src/trust.rs` pasa de `peanuts-native` a
`propio` con el hash nuevo (41 propios, 3507 de upstream, 3548 total) —,
`ci-repo/` regenerado con `tools/preparar_ci_repo.py` (81 archivos,
2,31 MiB) incluyendo `trust.rs` y su des-ignorado en `.gitignore`
(`!engine/kits/ios-pack-ffi/src/trust.rs`), y conteo 40→41 en el
docstring de `tools/ci_reunir_motor.py`. Sin parche en
`ci_reunir_motor.py`: no hace falta y sería una segunda vía.

1. **Compilación**: simulación completa desde `ci-repo/` en /tmp
   (reunir desde upstream local + `--check`): OK, 3507 copiados + 41
   propios verificados, `diff -qr` contra `engine/` idéntico, grep de la
   ruta mala en `ios-pack-ffi/` = 0. `cargo test --locked --offline` en
   el árbol simulado: **24 passed, 0 failed**, incluido
   `trust::tests::the_bundled_root_key_file_loads`. Sin errores nuevos.
2. **Lógica/manifiestos**: diff del manifiesto regenerado contra el
   anterior = solo la línea de `trust.rs`; ningún otro archivo cambió de
   origen ni de hash. `preparar_ci_repo.py` y `.gitignore` salen del
   manifiesto, sin listas a mano que desincronizar. Error evitado: subir
   solo `trust.rs` sin manifiesto habría hecho fallar `--check` en CI
   (hash distinto del fijado upstream).
3. **Fidelidad**: `trust.rs` es el del original salvo la ruta del
   `include_bytes!` del test; `root_keys.toml` sigue llegando de upstream
   fijado por manifiesto, byte a byte. Búsqueda de rutas iguales:
   `app/src/main` solo queda en comentarios/docs del motor
   (CMakeLists/HOOKS/README de import y third_party, sin efecto en CI) y
   menciones `android-pack-jni` en comentarios/descripción del crate.
   `include_bytes/include_str` rotos solo en tests/examples de crates
   vendor (28, p. ej. `der`/`pkcs8`/`spki` examples): no se compilan,
   el workspace solo tiene `ios-pack-ffi` y cargo no construye tests de
   dependencias.
4. **Seguridad/licencias/verdad**: `trust.rs` propio conserva su origen
   GPL-3.0 del original; sin secretos ni claves nuevas (root_keys.toml
   es la clave pública de confianza del original, ya viajaba por
   manifiesto). Nada subido a GitHub en esta tanda: quedan por subir
   solo los archivos cambiados (ver informe).

## Tanda 9 — 5 pasadas sobre la CI (2026-12-27, orden de Sebastián)

1. **Workflow/runner:** deployment target iOS 26.0 (project.yml:9) con
   macos-15 (Xcode 16.4, SDK iOS 18.5 por defecto) = fallo casi seguro en
   xcodebuild y causa raíz también del nm viejo. Arreglado: runs-on
   macos-26 (GA, Xcode 26 por defecto, SDK iOS 26).
2. **Proyecto generado:** main renombrado con -Dmain=peanuts_host_main ✓;
   entitlements los genera xcodegen ✓; pero MBEDTLS_USER_CONFIG_FILE iba
   sin comillas (upstream lo define con comillas escapadas) = error de
   compilación seguro en mbedTLS. Arreglado en el generador y project.yml.
3. **Compilación 487 fuentes:** 388 C + 59 C++ + 18 ObjC + 22 asm;
   sintaxis local previa 388 OK; riesgo residual: errores solo visibles
   con SDK Apple (mach/VideoToolbox) y duplicados de basename
   (cpu.c/entropy.c/threading.c) que el build system nuevo desambigua.
4. **Enlace:** libpeanuts_kits.a (rustc 1.100/LLVM 23) contra ld de
   Xcode 16 = mismo riesgo que nm; macos-26 lo elimina. Símbolos pnk_*
   solo buscados por dlsym: dead-strip podía borrarlos pese a force_load.
   Arreglado: -Wl,-u,_pnk_* (11 símbolos) en OTHER_LDFLAGS.
5. **SwiftUI/IPA:** sin APIs iOS 26-only en Swift; Info.plist válido
   (sin icono = aviso, no error); empaquetado Payload+zip correcto para
   LiveContainer; MinimumOSVersion 26 ≤ iOS 27 del iPhone.

Verificación: generar_proyecto_motor.py --check OK, ci-repo regenerado
(81 archivos, 2.31 MiB). Sin compilar localmente (no hay Xcode aquí).

## Tanda 10 — CI #7: web_apple.m y _XOPEN_SOURCE (5 pasadas)

Log real (build-log.zip, 981 KB): 14 errores, todos en
`engine/apple/host/web_apple.m` (target PeanutsMotor). Causa raíz:
`apple/host/front.h` es un forwarder propio al `front.h` de Peanuts, que no
trae `dm_web_opts`/`dm_web_*`/`front_metal_layer` (el núcleo de Peanuts no
tiene applet web, sin hle_web); esas declaraciones viven en el `front.h` de
nxnative copiado a `apple/front/front.h`. Además `dm.h` → `plat/plat.h`
incluye `<ucontext.h>` sin `_XOPEN_SOURCE` (error del SDK iOS 26.5).

Arreglo: el forwarder añade solo las declaraciones web idénticas a las de
nxnative (incluir ambos front.h enteros choca: los dos definen `dm_touch`
como struct anónimo); stubs débiles `dm_web_message/ended/failed` en
`front_adaptador.m` (sin hle_web nadie abre páginas; `front_web_touch` lo
necesita DmGamepad, por eso web_apple.m se queda); `_XOPEN_SOURCE=700` en
las definiciones del target motor (generador + project.yml).

Pasadas: 1) log real error por error, sin resúmenes. 2) Mismo patrón en
apple/host y apple/front: solo web_apple.m, memstat.m, front_ios.m,
DmGamepad.m y front_adaptador.m incluyen dm.h/front.h; los de apple/front
ganan el front.h de nxnative de su carpeta. front_adaptador.m incluía ambos
front.h: mismo choque dm_touch latente, corregido declarando la firma de
Peanuts a mano. 3) Símbolos front_*/dm_* declarados sin definición en
engine/: solo dm_set_game_image_header, front_before_exec y
front_fullscreen_handoff, sin uso; no rompen enlace. 4) Sintaxis local cc y
clang ObjC de front.h y front_adaptador.m OK (la primera versión del
comentario llevaba un cierre de comentario accidental: cazado aquí).
5) Simulación ci-repo en /tmp: reunir + --check OK, diff contra engine/
vacío, _XOPEN_SOURCE presente en project.yml simulado.

## Tanda 11 — 10 pasadas preventivas (2026-12-27, orden de Sebastián)

Mientras la CI corre con el arreglo de web_apple (tanda 10), 10 ángulos
sobre lo que aún no ha pasado CI. Fallos seguros encontrados y arreglados
en local; nada subido (no mezclar ejecuciones).

1. **Includes/headers duplicados:** `DmGamepad.m` incluía
   `stick_deadzone.h`, `input_map.h`, `ctrl_prompt.h`,
   `pad_switch2_apple.h` y `hle_ssl_apple.m`/`dm_lan_peers.h`
   `net_socket.h`: ninguno estaba copiado al motor (fallo seguro en
   cuanto la compilación llegara ahí). Copiados de nxnative fijado
   (+ `switch2_proto.h`, `pad_switch2_apple.m` como fuente 488) y al
   manifiesto como upstream. Además `dm_input.h`: en `apple/front`
   ganaba el de Peanuts por orden de búsqueda y `DmGamepad.m` necesita
   el de nxnative (`DM_BTN_GL/GR`, `dm_pad_letters`,
   `dm_players_reported`): forwarder propio `apple/front/dm_input.h` y
   `dm_players_reported` implementado en `front_adaptador.m` sobre
   `dm_pad_usable` (sin desdoble Joy-Con, que Peanuts no modela).
   Resto de duplicados (`dm.h`, `front.h`, `nvn_*.h`, `config.h` de
   dav1d): el de la carpeta gana en includes con comillas y el orden
   actual es el buscado (dav1d gana su config Apple).
2. **Símbolos duplicados:** heurística sobre las 488 fuentes (3999
   definiciones): solo macros (`HLE_FORCE`, `NVN`) y dos nombres C++
   en namespace anónimo/sobrecarga. Sin duplicados reales; asm sin
   choque con C.
3. **Símbolos sin definición:** `dm_switch2_*` (sin la fuente copiada),
   `dm_players_reported`: arreglados en la pasada 1. `front_metal_layer`
   y `front_web_touch` sí definidos (front_ios.m/web_apple.m).
4. **Macros de CMake vs proyecto:** definiciones del host y de
   peanuts_rt ya espejadas; `DM_MOD_LIBS` tiene default vacío en
   hle_mod.c. Faltaba `-mcpu=apple-m1` (dm/ios/project.yml de
   nxnative: las atómicas LSE del asm no las acepta la base por
   defecto): añadido a C y C++ en el generador.
5. **ObjC/Metal/frameworks:** faltaban en el enlace MetalFX, ImageIO,
   UniformTypeIdentifiers, CoreText, Network, AVFAudio, CoreBluetooth,
   CoreMedia, CoreVideo y CoreGraphics (espejo iOS de HOST_FRAMEWORKS
   del Makefile de nxnative + imports reales): añadidos al generador.
   host_msl_gen.h se regenera en CI con fuentes si no hay toolchain.
6. **C++:** rt/mods usa `std::format` y `std::jthread`/`stop_token`;
   en libc++ de Apple van tras `-fexperimental-library`: añadido.
   SPIRV-Cross y excepciones sin señal de problema.
7. **Terceros:** libvpx config arm64 NEON ✓, dav1d config Apple con
   asm ✓ (el orden de búsqueda gana esa, no la de Android), zstd
   amalgamado con xxhash interno ✓, mbedTLS con config propia ✓.
   Linux-ismos sin guarda en el núcleo (fallo seguro): `sys/auxv.h`
   en crash.c, `eventfd`/`accept4`/`gettid` en pn_net.c, `gettid` en
   pn_ssl.c/hle_audren.c, `MAP_NORESERVE` en loader.c/plat_guestmap.h,
   `pipe2` y `pthread_setname_np` de 2 args en peanuts.c. Arreglo:
   compatibilidad central en `plat.h` (propio: gettid vía
   pthread_threadid_np, MAP_NORESERVE=0, pipe2/accept4 con fcntl),
   crash.c con PAC=1 en Apple, pn_net.c con pipe en vez de eventfd,
   peanuts.c con setname de 1 arg. crash.c y pn_net.c pasan a
   «propio» en el manifiesto.
8. **SwiftUI:** la carpeta de fuentes incluía `Info.plist` (error
   clásico «Multiple commands produce Info.plist»): excluido junto a
   entitlements en el generador. Info.plist sin
   `UIApplicationSceneManifest`/`CFBundleExecutable` y sin descripciones
   de Bluetooth/red local/fotos que el motor usa (pad_switch2,
   lan_discovery, capturas): añadidas en español, con
   NSBonjourServices `_http._tcp` como upstream.
   `ASSETCATALOG_COMPILER_APPICON_NAME=""` y `ENABLE_BITCODE=NO`
   como dm/ios/project.yml.
9. **Kits Rust:** 11 símbolos `pnk_*` coinciden entre header, ffi.rs y
   `-Wl,-u` del enlace; force_load ya estaba. LTO/strip de la
   staticlib sin señal de problema; bitcode fuera.
10. **IPA/LiveContainer:** Payload+zip correcto, sin firma como se
    busca; entitlements de memoria aumentada viajan en el proyecto.
    Riesgo residual: tamaño final y arranque real solo se saben con
    el IPA en el iPhone.

Verificación: manifiesto regenerado (3556 archivos, 44 propios; diff =
solo lo de esta tanda), `generar_proyecto_motor.py --check` OK (488
fuentes), simulación ci-repo en /tmp reunir + --check OK y diff contra
engine/ vacío, includes sin resolver en apple/ = solo `pad_jc1.h` en
rama macOS. Sin compilar (no hay SDK Apple aquí): la CI decide.

## Tanda 12 — otras 10 pasadas sobre el árbol corregido (2026-12-27)

Orden de Sebastián: analizar otra vez a fondo tras la tanda 11. Regresiones
de aquella: ninguna (headers copiados con dependencias transitivas cerradas,
forwarder dm_input.h correcto, plat.h contra cada uso, frameworks contra
cada import con guardas TARGET_OS correctas, -mcpu=apple-m1 espejo del
project.yml iOS de nxnative, Info.plist coherente con la app SwiftUI,
-fexperimental-library solo en C++). Fallos nuevos cazados:

1. **Símbolos sin definición del front iOS** (enlace seguro): dm_joy_*
   y dm_motion_*_joy (pad_switch2_apple.m/DmGamepad.m llaman; el hle_hid.c
   de Peanuts no modela el desdoble Joy-Con), dm_input_peek (web_apple.m),
   dm_game_menu y dm_show_launcher (Swift de nxnative que no viaja),
   dm_account_users_reload/dm_account_parse_user_env (front_ios.m),
   front_ios_boot/boot_ok/boot_message/device_check/hud (main.m de
   nxnative). Stubs débiles veraces en front_adaptador.m.
2. **dm_audio_input_***: hle_audio.c los llama y audio_input.c no estaba
   copiado. Copiado entero de nxnative fijado como fuente 489 (deps solo
   libc/pthread), regla en el generador y manifiesto regenerado.
3. **dm_log/dm_control_read/dm_vi_docked_res/dm_audio_device_changed/
   dm_haptics_set_enabled/dm_oe_request_exit/dm_net_dup_native/
   dm_net_close_generation**: declarados en el hle.h/dm.h de nxnative, no
   en los de Peanuts; nvn_mtl.m (MLOG), lan_discovery.m, hle_vk.m,
   hle_audio.c, front_ios.m y hle_ssl_apple.m los usan. Declaraciones en
   el forwarder apple/host/hle.h + stubs débiles (dm_log escribe a stderr
   como el LOG de Peanuts; dm_control_read devuelve -1 y el llamante pone
   ceros, como upstream sin control data).
4. Resto de pasadas sin fallo: Swift contra PeanutsMotor.h/KitsPnk
   (firmas coherentes), workflow macos-26 contra ci-repo (84 archivos,
   2.42 MiB), manifiesto 3557 archivos/44 propios, simulación ci-repo en
   /tmp reunir + --check OK y diff contra engine/ vacío, sintaxis ObjC de
   front_adaptador.m OK. Riesgo residual: errores solo con SDK Apple en
   las 489 fuentes; la CI decide.

## Tanda 13 — contraste con la lista de ChatGPT (2026-12-27)

Sebastián recordó que ChatGPT puede ayudar; su lista de riesgos iOS se
contrastó punto a punto con el árbol, con evidencia local.

**Ya cubiertos por tandas 11-12:** símbolos duplicados Peanuts/nxnative
(heurística 3999 definiciones, sin duplicados reales) y force_load con
raíz `-Wl,-u,_pnk_*` (sin dependencia normal duplicada de la .a: solo
force_load); frameworks del enlace espejo de nxnative; C++ gnu++20 con
libc++ y `-fexperimental-library`, sin `.mm` necesario (ningún .cpp
incluye ObjC); página 16K ya asumida (plat_page_size = getpagesize,
guardas 0x4000, hle_cheats con sysconf); MTLStorageModeManaged no se
usa en ninguna fuente compilada (solo Shared/Private, como exige iOS);
metallib no se empaqueta como recurso: host_msl_gen.h lleva fuentes y
compila en runtime si no hay toolchain; recursos de la app solo dos
JSON por Bundle.main con guarda; constructores globales ligeros
(fdstat/font/sead_rate registran hooks, sin trabajo pesado ni doble
inicialización desde SwiftUI: un solo @main).

**Aplicaban y se arreglaron:**
1. Plataforma Mach-O implícita: SDKROOT/ARCHS/SUPPORTED_PLATFORMS/
   IPHONEOS_DEPLOYMENT_TARGET no estaban escritos (xcodegen infería).
   Explícitos en ambos targets vía generador. Rust ya compilaba
   aarch64-apple-ios con IPHONEOS_DEPLOYMENT_TARGET=26.0 en workflow.
2. Transitivas Rust: Security/SystemConfiguration ya enlazadas;
   añadidas libresolv/libiconv y el workflow imprime
   `--print native-static-libs` al log para ver la lista real.
3. `MAP_FIXED_NOREPLACE` en peanuts.c: no existe en Darwin (fallo
   seguro que las tandas anteriores no cazaron). Equivalente en plat.h
   con mach_vm_allocate VM_FLAGS_FIXED sin OVERWRITE, misma semántica.
4. Diagnóstico de enlace: LD_GENERATE_MAP_FILE=YES, artefacto linkmap,
   y paso CI que verifica el Mach-O (file, vtool -show-build, otool -L,
   LC_RPATH) al build.log.

**No aplican / riesgo aceptado con evidencia:** JNI solo tras
`#if __ANDROID__` (amiibo/frametime); /proc tras `__linux__` o con
fallo inofensivo (hle_thread lee nombre de hilo, open falla y sigue);
eventfd es emulación del guest, no syscall del anfitrión; __APPLE__
solo selecciona Apple-vs-Android y TARGET_OS_IPHONE ya distingue
iOS/macOS en la mitad Apple; asm Mach-O consciente (símbolos con _,
@PAGE, zerofill, sp múltiplo de 16 en entry.S) y x18 tratado por el
rewriter (slot K18, entry.S lo salta a propósito); va_list del guest
no se lee (hle_sdk16 lo declara); MAP_FIXED solo sobre reservas
propias del guest/módulos, como el original; JIT: el código guest
reescrito se mapea RW y se sella RX, exige LiveContainer+SideInstaller
como ya auditó motor-ios.md — entitlement solo increased-memory-limit,
sin inventar allow-jit (no es concedible a una app sin firmar).

## Tanda 14 — CI #11: mkdtemp/O_NOFOLLOW + 10 pasadas POSIX/Darwin (2026-12-27)

CI #11: solo 2 errores, ambos en rt/mods/mod_module.cpp (128 mkdtemp,
136 O_NOFOLLOW); web_apple ya compila. Causa raíz: el target definía
_XOPEN_SOURCE=700 sin _DARWIN_C_SOURCE, y en Darwin eso esconde las
extensiones no-XSI de <fcntl.h>/<stdlib.h> (en Android/glibc vienen por
defecto; upstream CMake no pone feature-test macros). Además el archivo
no incluía <cstdlib>: mkdtemp le llegaba por transitividad.

Arreglo: _DARWIN_C_SOURCE en las definiciones del target motor (generador
+ project.yml regenerado) y #include <cstdlib> en mod_module.cpp, que
pasa a propio en el manifiesto (45 propios, 3557 archivos).

10 pasadas buscando el mismo patrón en las 489 fuentes compiladas:
1. mkdtemp/mkstemp: mod_module (arreglado), hle_fs mkstemp con <stdlib.h>
   vía headers del host; resto son nombres guest/comentarios.
2. O_NOFOLLOW/O_CLOEXEC/O_DIRECTORY: nvn_gpuarchiver.m usa los tres y
   compila (Foundation define _DARWIN_C_SOURCE); con el define global
   quedan cubiertos también los .c/.cpp sin Foundation (nx_*, peanuts.c).
3. strdup (15 archivos) compila ya; strndup/asprintf/vasprintf: 0 usos.
4. realpath solo en pack_worker.c (no compilado, excluido); readlink en
   hle_fs.c con <unistd.h>.
5. arc4random/getentropy: hle_os.c y coop_plat.c, declarados en Darwin
   con _DARWIN_C_SOURCE; entropy_poll de mbedTLS tras su config.
6. pthread_*/clock_*: 96/30 archivos, todos con <pthread.h>/<time.h>
   directos o vía plat.h; timer_*/shm_*/sem_*: 0 usos del anfitrión.
7. scandir/alphasort/getopt/regex/glob/fnmatch: 0 usos. basename/dirname:
   solo dirname en nvn_mtl.m con <libgen.h> (basename es variable en
   SPIRV-Cross).
8. mmap/stat/dlopen/sockets/sysctl/señales/nanosleep/fsync/strcasecmp:
   presentes y compilando en CI #11 (solo cayeron los 2 de mod_module);
   MAP_ANON/F_GETPATH/clonefile/renamex_np/strlcpy/memmem son Darwin y
   el define global los deja visibles en todo el target.
9. posix_memalign/getpagesize/sysconf/backtrace: plat_apple.c,
   hle_audren.c, nvn_mtl.m con sus headers; ucontext ya resuelto en
   tanda 10 con _XOPEN_SOURCE=700 (convive con _DARWIN_C_SOURCE).
10. mach_*/dispatch_*: mitad Apple con <mach/mach.h>/<dispatch/dispatch.h>
    directos; sin cambios.

Verificación: generador --check OK, manifiesto regenerado, ci-repo
regenerado y simulación en /tmp reunir + --check OK. Sin SDK Apple aquí:
la CI decide, pero el patrón completo queda cubierto por el define.

## Tanda 15 — CI #23: Cargo.lock propio modificado + 10 pasadas de deriva (2026-12-27)

CI #23 cayó en «Reunir motor», único error: «archivo propio
modificado: engine/kits/Cargo.lock». No era el lock: era la subida.
En la tanda 13 la prueba de native-static-libs corrió cargo sin
--locked y reescribió engine/kits/Cargo.lock en local (mtime 10:26
UTC); el manifiesto regenerado absorbió el hash nuevo
(046684bc…) y ci-repo/ se regeneró bien, pero la lista de subida de
las tandas 11-13 (14 archivos) no incluía Cargo.lock: el repo quedó
con el lock viejo y el manifiesto nuevo, y reunir lo cazó.

10 pasadas del patrón:
1. Log real: un solo error, en reunir, antes de compilar nada.
2. Local coherente: engine/, ci-repo/ y manifiesto con el mismo
   sha256 de Cargo.lock (046684bc…); la deriva era solo repo↔local.
3. Origen: mtime del lock dentro de la tanda 13; ningún otro propio
   cambió fuera de las listas de subida (mtimes auditados: trust.rs
   tanda 8, resto tandas 11-14, Cargo.lock la única excepción).
4. Lock correcto: cargo metadata --locked --offline OK (60 paquetes,
   workspace ios-pack-ffi) y el lock no se mueve; el intento de
   cargo test --locked cayó solo por /tmp lleno, lock intacto,
   target limpiado (engine/kits/target no existe).
5. Los 45 propios: engine/ = ci-repo/ = manifiesto, hash exacto,
   archivo a archivo.
6. ci-repo/ entero (85 archivos, 2,45 MiB): cada archivo byte a byte
   igual a su fuente local; .gitignore des-ignora Cargo.lock.
7. Simulación desde ci-repo/ en /tmp: reunir (3512 copiados, 45
   propios verificados, 3557 total) + --check OK + diff -qr contra
   engine/ vacío.
8. Prueba negativa reunir: lock tocado en la simulación → error con
   hash de repo y de manifiesto y la causa («falta subir el archivo
   junto al manifiesto»), rc=1.
9. Detección futura en preparar_ci_repo.py: exige propio local =
   manifiesto antes de copiar y copia en ci-repo/ = manifiesto al
   final; prueba negativa en simulación → ERROR con ambos hashes,
   rc=1. Antes copiaba sin mirar el manifiesto.
10. Detección futura en ci_reunir_motor.py --generar-manifiesto:
    lista «AVISO: propio nuevo o modificado, subir también: …» para
    cada propio cuyo hash cambia al regenerar (probado en simulación
    con el lock tocado); regenerar ya no absorbe derivas en silencio.

Verificación: preparar_ci_repo.py OK, simulación reunir+check OK,
diff vacío, tres pruebas negativas cazadas. El manifiesto no cambia
(el hash ya era el bueno): falta subir el lock que lo acompaña.

## Tanda 16 — CI #25: mach_vm_* no existe en el SDK de iPhone + 10 pasadas plat (2026-12-27)

CI #25 cayó compilando web_apple.m con solo 3 errores, todos en
plat.h:84/86/88: mach_vm_allocate/mach_vm_protect/mach_vm_deallocate
no declaradas. La raíz no era un include olvidado: el SDK de iPhone
no trae <mach/mach_vm.h> (upstream nxnative lo guarda con
!TARGET_OS_IPHONE en hle_cheats.c y code_write.h, y nvn_mtl.m lo
comenta al usar vm_region_recurse_64). Añadir el include habría
caído con file not found. La vía iOS de nxnative usa las clásicas
vm_allocate/vm_protect/vm_deallocate/vm_remap, declaradas vía
<mach/mach.h> (mach/vm_map.h).

10 pasadas del patrón en plat.h + capa plat:
1. Log real: 3 errores únicos, tipos mach_vm_* y VM_FLAGS/KERN_SUCCESS
   sí venían de <mach/mach.h>; faltaban solo las funciones MIG.
2. Upstream: mach_vm.h ausente en iOS SDK confirmado en 3 sitios;
   vm_* clásicas usadas por nvn_mtl.m/nvn_rows.h en iOS.
3. Arreglo: mach_vm_* → vm_* y mach_vm_address_t/size_t →
   vm_address_t/vm_size_t en plat.h y plat_apple.c (este último
   latente: mach_vm_remap/allocate/protect/deallocate en
   plat_mem_alias/alias_at/reserve/threads_release, aún sin compilar
   en CI). Grep final: mach_vm_ solo en el comentario explicativo.
4. vm_read_overwrite/vm_write/vm_region_64: ya vm_* con <mach/mach.h>
   en plat_apple.c, nvn_mtl.m, memstat.m, hle_movie.c; sin cambios.
5. task_info/task_threads/thread_suspend/resume/get_state/info,
   mach_port_deallocate, mach_thread_self, arm_thread_state64_t,
   task_vm_info_data_t, thread_basic_info_data_t: declarados vía
   <mach/mach.h> en plat_apple.c; sin cambios.
6. mach_absolute_time/mach_timebase_info/mach_wait_until:
   <mach/mach_time.h> ya incluido en plat_apple.c.
7. dispatch_semaphore/queue/source/after_f/time:
   <dispatch/dispatch.h> ya incluido; os_* no se usa en la capa plat.
8. pthread_*_np (threadid/mach_thread/setname/stackaddr/stacksize/
   qos): <pthread.h> Darwin los declara; plat.h ya lo incluía.
   Hueco cazado: PLAT_ENOATTR sin <errno.h> en plat.h (dependía del
   includer) → añadido, válido en Apple y Android.
9. clonefile <sys/clonefile.h>, renamex_np/RENAME_SWAP <stdio.h>,
   sysctlbyname <sys/sysctl.h>, getxattr/setxattr/removexattr
   <sys/xattr.h>, malloc_zone_* <malloc/malloc.h>, mergesort
   <stdlib.h>, CC_SHA256 <CommonCrypto/CommonDigest.h>,
   getsectiondata <mach-o/getsect.h>, F_GETPATH <fcntl.h>: todos ya
   incluidos en plat_apple.c. Hueco cazado: sys_icache_invalidate
   declarado a mano con extern → <libkern/OSCacheControl.h>, como
   upstream.
10. Sintaxis local con stubs Mach/Darwin: plat.h compila como C,
    C++ y ObjC (-Wall -Wextra, usando plat_mmap_fixed_noreplace);
    plat_apple.c entero solo deja el artefacto Linux de
    uc_mcontext (en Darwin es puntero con __es.__esr). Sin SDK Apple
    aquí: la CI decide el resto.

Verificación: manifiesto regenerado (3557 archivos, 45 propios;
AVISO de subida solo plat.h y plat_apple.c), ci-repo regenerado
(85 archivos, 2,45 MiB), simulación en /tmp reunir + --check OK y
diff -qr contra engine/ vacío.

## Tanda 17 — CI #28: save_sync_apple.m, deriva de ABI save_sync (2026-12-27)

8 errores, todos en engine/apple/host/save_sync_apple.m: ss_cloud_id
desconocido, ss_fetch_copy/ss_store_conditional no declaradas,
SS_STORE_ERR no declarado. Log real revisado, sin resúmenes.

Causa raíz: save_sync_apple.m es de nxnative y espera su save_sync.h
(ABI de 3 argumentos: front_save_sync_fetch(cloud, local, ss_cloud_id*),
primitivas ss_fetch_copy/ss_store_conditional en su save_sync.c). En el
árbol reunido incluía el save_sync.h de Peanuts (peanuts/host va antes
que apple/front en HEADER_SEARCH_PATHS y no había forwarder en
apple/host), cuya ABI es de 2 argumentos con defaults débiles en su
save_sync.c. Declarar los tipos de nxnative solo habría movido el fallo
al enlace (ss_* no existen en Peanuts) y el símbolo
front_save_sync_fetch con otra aridad habría pisado el default débil
leyendo un tercer argumento basura.

Arreglo, diseño de forwarders existente:
1. Nuevo engine/apple/host/save_sync.h: forwarder al de Peanuts, como
   dm.h/front.h/hle.h/romfs_image.h. La propia carpeta gana siempre.
2. engine/apple/front/save_sync.h deja de ser copia del de nxnative y
   pasa a forwarder al de Peanuts: front_ios.m lo incluía desde su
   carpeta con deriva latente (ss_meta con campo bytes, ss_way con
   SS_ASK, save_sync_mount devolviendo int, front_* de 3 argumentos);
   solo usaba save_sync_flush, misma firma, por eso no había caído.
3. save_sync_apple.m adaptado a propio con la ABI de Peanuts (2
   argumentos, mismas respuestas que los defaults débiles: fetch
   1/0/-1, store .nosync + rename 1/0), conservando lo de plataforma:
   materializar el item de iCloud listado y NSFileCoordinator en
   lectura/escritura, y front_save_backup_exclude. Primitivas de copia
   estáticas espejo de los defaults, probadas con harness local.

10 pasadas del patrón en apple/host + apple/front:
1. Log real: 8 errores, un solo archivo, una sola raíz.
2. Headers duplicados en el search path: 20 nombres; en host/front:
   dm.h, dm_input.h, front.h, hle.h, hle_movie_yuv.h, romfs_image.h,
   save_sync.h (ya con forwarder o copia deliberada, ver abajo) y 13
   nvn_* en gfx (cada lado incluye el de su carpeta; deriva conocida
   de tandas anteriores, tex_t/view_t ya verificados idénticos).
3. Resolución de cada include entrecomillado de apple/host+front
   (script, propia carpeta → search path): todo resuelve salvo
   pad_jc1.h (solo rama macOS de haptics_apple.m) y vpx/dav1d/
   stb_vorbis (third_party, fuera de la lista truncada del script).
4. dm.h/hle.h/romfs_image.h en apple/host: forwarders al host de
   Peanuts, correctos. front.h: forwarder + declaraciones web.
5. dm_input.h: apple/host es la copia nxnative deliberada y
   apple/front un forwarder a ella (tanda 11); el de Peanuts queda en
   sombra para apple pero es el que usa su núcleo: ABI de entrada ya
   auditada, sin cambio.
6. hle_movie_yuv.h: la copia apple añade md_vpx_open, definido en
   apple/host/hle_movie.c; el núcleo incluye la suya. Sin conflicto.
7. Símbolos front_/dm_/ss_/save_ declarados en los headers que ve
   apple/ y usados ahí sin definición en las fuentes compiladas:
   solo dm_control_read y front_hud_env, ambos static inline en su
   header. Sin huecos de enlace por esta vía.
8. Símbolos que solo declara apple/front/front.h (22) usados desde
   apple/host, donde ese header no es visible: ninguno.
9. Includes con ruta ../ de apple/host+front: 8, todos existen,
   incluidos los dos forwarders nuevos de save_sync.h.
10. Sintaxis/semántica local: primitivas de copia extraídas y
    compiladas con -Wall -Wextra -Werror + harness (store/fetch/
    ENOENT/ausente OK); grep de ss_cloud_id/ss_fetch_copy/
    ss_store_conditional/SS_STORE en engine/apple/: solo comentarios.
    Sin SDK Apple aquí: la parte ObjC la decide la CI.

Verificación: manifiesto regenerado (3558 archivos, 48 propios; diff
solo las 3 líneas de esta tanda), ci-repo regenerado (88 archivos,
2,46 MiB), simulación en /tmp reunir + --check OK y diff -qr contra
engine/ vacío.

Archivos exactos a subir (5, juntos):
1. engine/apple/host/save_sync.h — nuevo
2. engine/apple/host/save_sync_apple.m — pasa a propio
3. engine/apple/front/save_sync.h — pasa a propio (forwarder)
4. tools/motor-origenes.tsv — manifiesto
5. audit/revision-4-pasadas.md — esta tanda

## Tanda 18 — CI #31: getpagesize en probe.c (2026-12-27)

3 errores, todos en engine/peanuts/host/probe.c (111/178/406):
getpagesize no declarada. Log real revisado: 218 CompileC, único
archivo caído.

Causa raíz: probe.c sí incluye <unistd.h>, pero con
_XOPEN_SOURCE=700 el unistd.h de Darwin esconde getpagesize (bloque
«Removed in Issue 6»: solo visible con _POSIX_C_SOURCE < 200112) y
_DARWIN_C_SOURCE no lo reexpone. El símbolo sí está en libSystem.
Arreglo central en plat.h (ya propio, sección compatibilidad):
declaración de getpagesize, por donde pasan todos sus usos
(probe, hle_svc, hle_cheats, loader, nvn_dirty, nvn_vpool,
nvn_mtl, plat_apple; verificado por cadena de includes).

10 pasadas de declaraciones implícitas latentes:
1. Log real: 3 errores, un archivo, una raíz; defines de la línea
   de compilación confirmados (_DARWIN_C_SOURCE ya estaba).
2. Cobertura getpagesize: 8 archivos, todos alcanzan plat.h.
3. Bloque «Removed in Issue 6» entero: getdtablesize/getpass/getwd
   sin usos; usleep/sleep/alarm/pause visibles con XOPEN 700.
4. Escáner propio (489 fuentes × ~300 funciones POSIX/Darwin,
   usos contra headers alcanzados directos+transitivos): 72
   sospechas; triaje: C++ con headers c*, Foundation/UIKit,
   terceros con -w y transitividad, y ya compilados en CI #31.
5. Sospechas reales restantes: strcasecmp/strncasecmp sin
   strings.h (loader, pn_net, lan_discovery, nx_nca, nximport),
   sched_yield sin sched.h (nvn_shpool), select sin sys/select.h
   (coop_plat, mbedtls). plat.h ahora incluye strings.h, sched.h
   y sys/select.h; nx_*/coop/mbedtls quedan con string.h/
   sys/socket.h de Darwin, que los declara, y mbedtls compila
   con -w como en todo macOS.
6. Funciones Linux sin guarda: clock_nanosleep + TIMER_ABSTIME en
   peanuts.c (no existe en Darwin, fallo seguro latente) →
   wrapper plat_clock_nanosleep en plat.h, abstime convertido a
   relativo contra el mismo reloj, probado con harness local.
   memfd_create/eventfd/sched_setaffinity ya guardados;
   fdatasync/timer_create/sem_open/shm_open sin usos.
7. Constantes Linux: MSG_NOSIGNAL sin guarda en pn_net.c/pn_ssl.c
   (Darwin: SO_NOSIGPIPE por socket) → 0 en plat.h, como ya hacía
   coop_plat con su #ifdef. TCP_KEEPIDLE en pn_net.c → TCP_KEEPALIVE.
   MSG_DONTWAIT/O_DIRECTORY/MADV_FREE/MADV_WILLNEED existen en
   Darwin; PR_SET_NAME/EFD_CLOEXEC/MFD_CLOEXEC guardados.
8. errno: ENOKEY en peanuts_nsp.c (no existe en Darwin, solo
   centinela) → define local, pasa a propio. Resto de errno
   usados existen en Darwin.
9. Campos de struct y señales: d_type, tm_gmtoff/tm_zone, sin_len
   existen en Darwin; señales usadas, todas Darwin.
10. Extensiones BSD (strlcpy/strlcat/memmem/asprintf/getline/
    arc4random/getentropy): visibles con _DARWIN_C_SOURCE en sus
    headers, que los archivos ya incluyen; escáner sin sospechas.

Verificación: harness del wrapper clock_nanosleep (abstime futuro
y pasado, -Wall -Wextra -Werror) OK; manifiesto regenerado
(3558 archivos, 49 propios; diff solo plat.h y peanuts_nsp.c),
ci-repo regenerado (89 archivos, 2,49 MiB), simulación en /tmp
reunir + --check OK y diff -qr contra engine/ vacío.

Archivos exactos a subir (4, juntos):
1. engine/peanuts/host/plat/plat.h — modificado
2. engine/peanuts/peanuts/peanuts_nsp.c — pasa a propio
3. tools/motor-origenes.tsv — manifiesto
4. audit/revision-4-pasadas.md — esta tanda

## Tanda 19 — CI #34: _mh_execute_header sin ldsyms.h (2026-12-27)

Log real: 234 CompileC, un solo error —
`engine/apple/plat/plat_apple.c:51:34: missing '#include
<mach-o/ldsyms.h>'; '_mh_execute_header' must be declared before it
is used`. getsect.h declara getsectiondata pero no el símbolo.

Arreglo: `#include <mach-o/ldsyms.h>` en plat_apple.c. Además
plat_table pasa de `&_mh_execute_header` a `&__dso_handle` (el
DM_HOST_IMAGE de nxnative): las tablas swhle/swforce/swnvn viven en
nuestra imagen, y en LiveContainer el ejecutable anfitrión no las
contiene; con _mh_execute_header plat_table devolvería NULL y la
tabla HLE quedaría vacía en dispositivo.

10 pasadas del patrón (símbolos Mach-O/dyld sin su header):
1. Log real: 1 error, 1 archivo; hle_gl.m/hle_vk.m/nvn_mtl.m y demás
   mitad Apple aún no compilaban en la #34 (build parado antes).
2. Escáner propio sobre las 37 fuentes apple/puente compiladas
   (símbolo → header que lo declara, includes directos+transitivos
   locales): únicos huecos, plat_apple.c (ldsyms) y hle_gl.m/
   hle_vk.m — getsectiondata sin getsect.h y DM_HOST_IMAGE/
   DM_REGISTER sin definir en toda la cadena.
3. Causa: registration.h de nxnative (DM_REGISTER, DM_HOST_IMAGE,
   getsect.h) no viajó en la copia; el forwarder apple/host/hle.h
   no lo espejaba. Añadido ahí, idéntico al original (sección
   __DATA,<sect>, aligned, no_sanitize address, __dso_handle):
   cubre hle_gl.m y hle_vk.m, que incluyen ../../host/hle.h.
4. dyld: _NSGetExecutablePath en nvn_mtl.m con mach-o/dyld.h
   directo; _dyld_* sin otros usos en la mitad Apple.
5. loader/fat: mach_header_64/segment_command_64/section_64/
   LC_SEGMENT_64/LC_NOTE/MH_MAGIC_64/MH_GPU_EXECUTE en nvn_mtl.m,
   cubiertos por mach-o/dyld.h + mach-o/fat.h que ya incluye;
   FAT_MAGIC/fat_arch/OSSwap* con fat.h y OSByteOrder.h.
6. dladdr/dlopen/dlsym: dlfcn.h presente donde se usan en Apple
   (nvn_mtl.m, nvn_gpuarchiver.m); _NSGetEnviron en hle_gl.m tras
   TARGET_OS_OSX con crt_externs.h, no compila en iOS.
7. Mach VM/task/thread: mach/mach.h paraguas en todos los usos
   (vm_region_64, vm_read_overwrite, task_info, thread_get_state,
   mach_task_self…); mach_time.h donde va mach_absolute_time/
   mach_wait_until; vm_page_size vía mach.h en memstat.m.
8. libkern/os: sys_icache_invalidate con OSCacheControl.h en
   plat_apple.c; os_proc_available_memory con os/proc.h;
   os_unfair_lock con os/lock.h; notify_* con notify.h;
   backtrace con execinfo.h. Sin huecos.
9. Módulos que esconden declaraciones: sin @import en ObjC de la
   mitad Apple (todo #import de framework + #include C); Swift
   solo import Darwin en KitsPnk.swift para dlopen/dlsym, correcto.
10. Mismo patrón en el núcleo Peanuts compilado: sin usos de
    _mh_execute_header/getsectiondata/_dyld_/_NSGet/mach_header_64/
    DM_HOST_IMAGE/DM_REGISTER fuera de terceros; plat_table es la
    única puerta y ya apunta a la imagen propia.

Verificación: escáner repetido tras el arreglo, 0 huecos y
DM_REGISTER/DM_HOST_IMAGE definidos en la cadena de hle_gl/vk;
manifiesto regenerado (3558 archivos, 49 propios; diff solo los
hashes de plat_apple.c y apple/host/hle.h), ci-repo regenerado,
simulación en /tmp reunir + --check OK y diff -qr contra engine/
vacío. Sin SDK Apple aquí: la CI decide el resto.

Archivos exactos a subir (4, juntos):
1. engine/apple/plat/plat_apple.c — modificado (ldsyms.h, __dso_handle)
2. engine/apple/host/hle.h — modificado (DM_REGISTER/DM_HOST_IMAGE)
3. tools/motor-origenes.tsv — manifiesto
4. audit/revision-4-pasadas.md — esta tanda

## Tanda 20 — CI #37: pthread_condattr_setclock no existe en Darwin (2026-12-27)

Error único en el log real: `peanuts_amiibo.c:223:54: error: call to
undeclared function 'pthread_condattr_setclock'`. Las cvs de amiibo
(g_cv, g_lib_cv) se crean para CLOCK_MONOTONIC y sus dos
pthread_cond_timedwait reciben plazos absolutos monotónicos
(mono_ns()/clock_gettime(CLOCK_MONOTONIC)). En Darwin no hay
setclock: pthread_cond_timedwait siempre toma el reloj de pared, así
que un plazo monotónico (segundos desde el arranque) ya pasó frente
al epoch y cada espera expiraría al instante (ticker en bucle,
wait_lib sin esperar).

Arreglo de raíz en plat.h, pareja init/wait:
`plat_cond_init_mono(cv)` (Android: condattr+setclock MONOTONIC, como
antes; Apple: pthread_cond_init NULL) y
`plat_cond_timedwait_mono(cv, mu, abstime)` (Android:
pthread_cond_timedwait tal cual; Apple: convierte el plazo absoluto
monotónico a tiempo restante sobre el mismo reloj y espera con
pthread_cond_timedwait_relative_np, como la mitad Apple de nxnative;
plazo ya pasado = ETIMEDOUT sin esperar). El reloj de pared cambiado
a mitad de espera no mueve el plazo, que es la razón de ser del
monotónico en estos sitios. Convertidos los 3 init con setclock y
los 5 waits con plazo monotónico: amiibo (2+2), hle_thread.c
wait_cv_init (t->cv, g_main_handoff_cv) + block_wait +
main_handoff_wait, hle_fontll.c font_attach + font_enter. Solo
amiibo había compilado en la #37; los otros dos habrían caído igual
en la siguiente.

10 pasadas del patrón pthread en todo el núcleo compilado:
1. Log real: 1 error, 1 archivo; el resto de CompileC no llegó.
2. condattr_*: solo los 3 setclock de arriba (init/destroy en los
   mismos sitios); sin getclock ni setpshared. Tras el arreglo,
   setclock solo queda en la rama Android de plat.h.
3. Cada timedwait con su reloj: los demás del núcleo (hle_audren
   ×3, hle_net efd_wait, save_sync ×3 vía deadline(), hle_thread
   core_lock y pcv) usan CLOCK_REALTIME sobre cvs por defecto:
   correctos en Darwin sin tocar. Mitad Apple igual (nvn_mtl
   REALTIME o relative_np; link_deadline REALTIME).
4. mutexattr_*: solo settype PTHREAD_MUTEX_RECURSIVE ×2
   (hle_audren, hle_thread), que Darwin sí tiene; sin
   setpshared/setprotocol/setprioceiling. Tipos de mutex: solo
   INITIALIZER y RECURSIVE.
5. rwlock: init/rdlock/wrlock/tryrdlock/unlock/destroy e
   INITIALIZER (hle_fs, loader, nvn_pool, nvn_mtl): POSIX en
   Darwin; sin rwlockattr_*.
6. barrier/spin/cancel/setcancel/testcancel/cleanup/timedjoin/
   tryjoin/getattr_np: cero usos en fuentes compiladas.
7. sem_*: cero usos; los semáforos van por plat_sem
   (dispatch_semaphore en Apple).
8. attr_*: solo init/destroy/setdetachstate/setstacksize; sin
   setscope/setinheritsched/setsched/setaffinity. setname_np: el
   de 2 args solo en hle_movie.c de Peanuts, excluido del motor
   (entra el Apple), en peanuts.c tras __APPLE__ y en shim.cpp tras
   __linux__; el resto 1 arg Darwin. getname_np/mach_thread_np/
   from_mach_thread_np/threadid_np/get_stackaddr_np/
   get_stacksize_np/qos_class_np: solo mitad Apple o plat.h,
   nativos Darwin.
9. Terceros: dav1d con HAVE_PTHREAD_GETAFFINITY_NP 0,
   SET_NAME_NP 0, SETNAME_NP 0 en su config (la rama Apple de
   cpu.c); __pthread_get_minstack solo vía dlsym con guarda.
   Resto de terceros: mutex/cond/once/create/join estándar.
10. Semántica del arreglo: harness local con la lógica Apple
    (relative_np simulado sobre Linux): plazo pasado =
    ETIMEDOUT inmediato, timeout monotónico de 60 ms expira a
    tiempo, señal a los 30 ms despierta con 0. Los llamantes
    reevalúan predicado/plazo en bucle (block_wait, font_enter,
    wait_lib) o recomputan el siguiente evento (ticker), así que
    la conversión a relativo en cada vuelta no acumula deriva.

Verificación: manifiesto regenerado (3558 archivos, 52 propios;
diff solo las 4 líneas: hle_fontll.c, hle_thread.c y
peanuts_amiibo.c pasan a propio, plat.h hash nuevo), ci-repo
regenerado, simulación en /tmp reunir + --check OK y diff -qr
contra engine/ vacío. Sin SDK Apple aquí: la CI decide el resto.

Archivos exactos a subir (6, juntos):
1. engine/peanuts/host/plat/plat.h — modificado (plat_cond_*_mono)
2. engine/peanuts/host/hle_thread.c — pasa a propio
3. engine/peanuts/host/hle_fontll.c — pasa a propio
4. engine/peanuts/peanuts/peanuts_amiibo.c — pasa a propio
5. tools/motor-origenes.tsv — manifiesto
6. audit/revision-4-pasadas.md — esta tanda

## Tanda 21 — CI #41: DM_BTN_* redefinidos (dm_input.h duplicado)

16 errores, todos en pad_switch2_apple.m: switch2_proto.h incluye
el dm_input.h de apple/host (misma carpeta) y pad_switch2_apple.h
incluye hle_haptics.h, que solo existe en peanuts/host y a su vez
incluye su dm_input.h de la misma carpeta. Dos archivos distintos
con #pragma once: la guarda no protege entre ellos.

Arreglo: engine/apple/host/dm_input.h pasa a propio, forwarder-unión
como front.h/hle.h: incluye el de Peanuts y añade solo lo de
nxnative idéntico al original (raíles LSL/LSR/RSL/RSR, GL/GR,
dm_pad_letters/dm_face_by_letter, dm_players_reported,
dm_stick_motion_*, dm_joy_*/dm_joy_mouse_*/dm_joy_npad,
dm_input_hold/peek, dm_pad_hook). Valores DM_BTN_* 0..15,
DM_BTN_SHAKE, DM_STICK_MAX y DM_PLAYERS coinciden en ambos
originales: sin cambio de semántica. Incluir ambos en cualquier
orden compila (verificado local con cc -Werror y hle_haptics.h).

10 pasadas del patrón (headers duplicados en rutas de búsqueda):
1. Cadena exacta del log: pad_switch2_apple.m -> switch2_proto.h
   -> apple/host/dm_input.h; pad_switch2_apple.h -> hle_haptics.h
   (peanuts/host, único) -> peanuts/host/dm_input.h.
2. Valores comparados: DM_BTN_* 0..15, SHAKE 1<<63, STICK_MAX
   32767, DM_PLAYERS 8 idénticos; Apple añade, no difiere.
3. Unión sin pérdida: símbolos de ambos originales cubiertos
   (grep dm_*/DM_* contra la unión + el incluido de Peanuts).
4. Inventario de duplicados en HEADER_SEARCH_PATHS: 20 nombres
   (dm.h, dm_input.h, front.h, hle.h, hle_movie_yuv.h,
   romfs_image.h, save_sync.h, dmsh_abi/chain.h, nvn_*.h x11).
5. Forwarders ya correctos: apple/host dm.h, hle.h, romfs_image.h,
   front.h y apple/front save_sync.h/dm_input.h incluyen el de
   Peanuts por ruta relativa; una sola declaración real.
6. Grafo de includes de las 489 fuentes compiladas (resolución
   misma-carpeta primero, luego orden de búsqueda): ninguna TU
   alcanza las dos versiones de un duplicado salvo forwarders y
   dm_input.h (ahora unión). Terceros dav1d/mbedtls: duplicados
   internos de upstream, diseño suyo.
7. front.h: apple/front es el real de nxnative y apple/host el
   forwarder a Peanuts; ninguna TU alcanza ambos (front_adaptador
   declara a mano lo de Peanuts, tanda 10).
8. nvn_*.h/dmsh_*.h duplicados peanuts/gfx vs apple/gfx: cada
   lado incluye el de su carpeta; ninguna TU cruza. Ojo semántico
   ya conocido: DMSH_CHAIN y NVN_NFUNC difieren entre árboles
   (077302b21a05/739 Peanuts, a0c0ae340c91/743 nxnative) y gana
   el de cada carpeta, como hasta ahora; sin guarda en
   dmsh_chain.h/nvn_count.h, pero sin TU que incluya ambos.
9. hle_movie_yuv.h: Apple añade md_vpx_open; solo lo incluye
   apple/host/hle_movie.c (compilado) y peanuts hle_codec_video.c
   con el suyo, que no lo llama. Sin cruce.
10. Guardas: #pragma once en todos los duplicados salvo
    dmsh_chain.h/nvn_count.h (solo macros); ningún guard macro
    compartido entre archivos distintos que oculte el segundo.

Verificación: manifiesto regenerado (3558 archivos, 53 propios;
diff solo dm_input.h pasa a propio), ci-repo regenerado
(93 archivos, 2,70 MiB), simulación en /tmp reunir + --check OK
y diff -qr contra engine/ vacío. Sin SDK Apple aquí: la CI
decide el resto.

Archivos exactos a subir (4, juntos):
1. engine/apple/host/dm_input.h — nuevo propio (unión)
2. tools/motor-origenes.tsv — manifiesto
3. .gitignore — des-ignora el nuevo propio
4. audit/revision-4-pasadas.md — esta tanda

## Tanda 22 — CI #43: dm_log no declarada en nvn_owner.m (2026-12-27)

19 errores, todos `dm_log` sin declarar en
`engine/apple/gfx/nvn/nvn_owner.m` (log real). Causa: dm_log se
declaró en tanda 12 solo en el forwarder `apple/host/hle.h`, pero
nvn_owner.m/nvn_mtl.m incluyen `../../host/dm.h` por ruta relativa
y nunca alcanzan hle.h. Raíz más honda: `peanuts/host` iba antes
que `apple/host` en HEADER_SEARCH_PATHS, así que un
`#include "dm.h"`/`"hle.h"` plano (front_ios.m, DmGamepad.m)
tampoco alcanzaba los forwarders-unión.

Arreglo: `apple/host/dm.h` pasa a forwarder-unión como hle.h:
incluye el de Peanuts y añade lo del dm.h de nxnative que la mitad
Apple usa (dm_log, dm_fstep_settle, dm_gfx_capture_next y
dm_game_t/dm_game_by_program/dm_game_program_count, cuyo
game_profile.h no viaja; el host genérico sirve un programa).
`apple/host/hle.h` añade dm_audio_muted/dm_audio_route
(hle_audio.c). Stubs débiles en front_adaptador.m
(dm_fstep_settle no-op, count 1, by_program NULL tras la guarda
count > 1 de nvn_mtl.m). Y el generador pone `apple/host` antes
que `peanuts/host`: los 7 duplicados son forwarders-unión y las
TU de peanuts/host siguen ganando el header de su carpeta.

10 pasadas (símbolos dm_*/front_*/ss_* sin declaración alcanzable
según cadena real de includes, grafo con resolución misma-carpeta
primero y orden de búsqueda, includes con comillas y ángulo):
1. Log real: 19 errores, un solo símbolo, una sola TU.
2. Barrido apple/gfx+apple/front (16 TU compiladas): antes del
   arreglo 3 TU con huecos — nvn_owner.m (dm_log), nvn_mtl.m
   (dm_log, dm_game_by_program + tipo dm_game_t), front_ios.m
   (dm_audio_muted, dm_audio_route, dm_fstep_settle,
   dm_gfx_capture_next, dm_haptics_set_enabled).
3. Declaraciones locales en el propio .m contadas (front_ios_boot,
   dm_show_launcher, dm_vi_layer_size/crop, dm_opmode...): no son
   huecos, el original las declara en el archivo.
4. Definiciones existentes localizadas: dm_audio_muted/route en
   hle_audio.c, dm_gfx_capture_next en nvn_mtl.m, dm_log y
   dm_haptics_set_enabled débiles en front_adaptador.m;
   dm_fstep_settle y dm_game_* sin definición en Peanuts: stub.
5. Firmas idénticas a upstream nxnative (dm.h:37/375/382,
   hle.h:156/169, game_profile.h:67-69; solo se lee pg->id).
6. ss_*: ningún uso en apple/gfx ni apple/front compilados.
7. Reorden apple/host: inventario de duplicados (7) revisado uno
   a uno; hle_movie_yuv.h solo lo incluyen TU de su carpeta,
   save_sync.h es forwarder a Peanuts, front.h apple/front sigue
   ganando en su carpeta. Sin TU de Peanuts que pierda su header.
8. Regresión: barrido de las 452 TU de peanuts — 8 avisos, todos
   declaraciones de ámbito de bloque o punteros a función en el
   propio archivo (dm_ctl_peek, dm_fontll_enter...), preexistentes
   y ajenos al reorden.
9. Tras el arreglo: barrido de las 36 TU apple compiladas
   (gfx+front+host) = 0 huecos; bloque de declaraciones nuevo
   compila con cc -Wall -Werror; una sola definición débil de
   dm_log/dm_fstep_settle/dm_game_* en todo engine/.
10. Manifiesto y ci-repo regenerados; simulación en /tmp reunir +
    --check y diff contra engine/ (ver verificación).

Verificación: generador --check OK (489 fuentes), manifiesto
regenerado, ci-repo regenerado, simulación ci-repo en /tmp
reunir + --check OK y diff -qr contra engine/ vacío. Sin SDK
Apple aquí: la CI decide el resto.

Archivos exactos a subir (7, juntos):
1. engine/apple/host/dm.h — forwarder-unión
2. engine/apple/host/hle.h — dm_audio_muted/route
3. engine/apple/front/front_adaptador.m — stubs débiles
4. tools/generar_proyecto_motor.py — orden de includes
5. ios/project.yml — regenerado
6. tools/motor-origenes.tsv — manifiesto
7. audit/revision-4-pasadas.md — esta tanda

## Tanda 23 — CI #47: API 27 sin guarda de compilación (2026-12-27)

19 errores, todos en nvn_mtl.m (log real, SDK iPhoneOS 26.5 /
Xcode 26.6): getpagesize en nvn_rows.h/msl_image.h,
guest_ns_at_host_time sin declarar y en conflicto con su débil, y
14 propiedades MetalFX de iOS/macOS 27
(outputResolutionMotionVectorsEnabled, reactiveMaskTextureUsage,
*ContentOffsetX/Y, outputOffsetX/Y). Causa: nxnative se escribe
contra el SDK 27; @available guarda en runtime pero el SDK 26.5
no declara esas propiedades. Donde upstream sí guarda en
compilación (front_ios.m: __IPHONE_27_0, __has_include
UIHingeInteraction) compila; en el bloque DLSS no guardaba.

Arreglo, mismo comportamiento: guarda de compilación
`#if defined(__IPHONE_27_0) || defined(__MAC_27_0)` en las 8
zonas 27 de nvn_mtl.m, incluidos los flags native_out_mv/
native_subout (sin SDK 27 manda el fallback pre-27 que el
original ya trae: dlss_motion_to_input y staging; si el flag se
activara en runtime 27 sin propiedad compilada, el scaler
recibiría vectores a tamaño de salida esperando de entrada).
reactiveMaskTextureUsage cae al nombre pre-27
reactiveTextureUsage. DmGamepad.m: deviceMotionBody (iOS 27)
con la misma guarda, cazado en las pasadas antes de que CI lo
pise. getpagesize declarado en nvn_rows.h/msl_image.h (se
incluyen antes que el forwarder dm.h) y en el forwarder;
guest_ns_at_host_time declarado en el forwarder dm.h y
definición fuerte en peanuts/host/hle_os.c idéntica a nxnative
(proyección host->guest con pausa/DM_DETCLOCK; antes quedaba la
débil identidad). Cinco dm_* más sin declarar cazados:
dm_gfx_capture_cancel/dm_movie_active al forwarder dm.h,
dm_audio_mute_set/dm_audio_route_changed/dm_host_lock al
forwarder hle.h (front_ios.m, hle_movie.c).

10 pasadas (patrón Metal/MetalFX y declaraciones en apple/):
1. Log real: 19 errores, una TU, tres causas.
2. @available 27 en todo apple/: solo nvn_mtl.m, front_ios.m
   (guardado upstream) y DmGamepad.m (sin guardar: arreglado).
3. MTL4*/MTLFX*: 63+4 tokens, son Metal 4 = iOS/macOS 26, no
   27; el fallback pre-27 los usa sin guarda y CI no los marcó.
4. Propiedades del scaler/descriptor que CI no marcó
   (supportsMetal4FX, reactiveMaskTextureEnabled, inputContent*,
   requiresSynchronousInitialization): declaradas en SDK 26.5.
5. Flags native_*: guardar también el flag-setting, no solo la
   propiedad (runtime 27 con build SDK 26).
6. POSIX escondidos por _XOPEN_SOURCE=700: el bloque Issue 6
   solo trae getdtablesize/getpagesize/getpass; los otros dos
   sin usos en apple/. Resto de símbolos revisados visibles.
7. getpagesize: todos los usos cubiertos tras el arreglo
   (headers gfx propios, cuerpo tras dm.h:81, plat_apple.c).
8. dm_*/guest_* en apple/gfx: todo declarado y alcanzado;
   huérfanos .inc sin compilar, cubiertos si entran.
9. dm_* fuera de gfx: los 5 sin declarar de front/host,
   declarados en forwarders con firma de la definición.
10. Manifiesto/ci-repo regenerados y simulación en /tmp.

Verificación: manifiesto 3558 archivos (58 propios; nvn_mtl.m,
nvn_rows.h, msl_image.h, DmGamepad.m y hle_os.c pasan a
propios), ci-repo 98 archivos / 6,08 MiB, simulación ci-repo
en /tmp reunir + --check OK y diff -qr contra engine/ vacío.
Sin SDK Apple aquí: la CI decide el resto. En iOS 26 el DLSS
usa el camino pre-27 del original; la API 27 solo entra si se
compila con SDK 27.

Archivos exactos a subir (10, juntos):
1. engine/apple/gfx/nvn/nvn_mtl.m — pasa a propio (3,4 MB)
2. engine/apple/gfx/nvn/nvn_rows.h — pasa a propio
3. engine/apple/gfx/nvn/msl_image.h — pasa a propio
4. engine/apple/front/DmGamepad.m — pasa a propio
5. engine/apple/host/dm.h — forwarder
6. engine/apple/host/hle.h — forwarder
7. engine/peanuts/host/hle_os.c — pasa a propio
8. tools/motor-origenes.tsv — manifiesto
9. .gitignore — des-ignora los nuevos propios
10. audit/revision-4-pasadas.md — esta tanda

## Tanda 24 — CI #52: front_* de pantalla y DM_GAME_UPSCALER (10 pasadas)

10 errores, todos en nvn_mtl.m: front_screen_max_fps,
front_picture_shape y front_screen_variable_refresh sin declarar
(uso antes de su definición débil al final del archivo; error de
tipos en conflicto incluido) y DM_GAME_UPSCALER_N/KEYS sin definir.

1. Log real: solo esos 10, sin otros archivos.
2. Declaraciones: viven en apple/front/front.h (nxnative), pero
   nvn_mtl.m incluye ../../host/front.h, el forwarder-unión a
   Peanuts, que no las traía. Añadidas idénticas al forwarder;
   no se incluye el front.h entero (choque dm_touch, tanda 10).
3. Definiciones: front_ios.m define max_fps (g_screen_hz real de
   la pantalla, 120 en el 17 Pro, 60 en Low Power) y
   picture_shape; variable_refresh solo front_mac.m y nvn_mtl.m
   ya trae su débil 0 (iOS: ninguna, como dice el original).
   Sin stubs nuevos ni valores inventados.
4. Macros: DM_GAME_UPSCALER_* son del game_profile.h de
   nxnative (dm_game_cur()->upscaler_*); el perfil genérico de
   Peanuts no tiene esos campos. Default del original ("", 0)
   en engine/gen/game_profile.h; las claves runtime por
   DM_NVN_SHMAP (#NDSR@0x, g_up_keys) siguen funcionando.
5. Barrido front_* en apple/gfx+front+host (uso antes de
   declaración/definición alcanzable): solo esos 3 en nvn_mtl.m.
6. Barrido DM_GAME_* usados en apple/ contra definidos en el
   perfil genérico + gen: solo UPSCALER y INVALIDATE_WAIT
   (nvn_queue.inc huérfano sin compilar; default 0 añadido,
   DM_NVN_INVALIDATE_WAIT manda). PROFILE/MENU_TEXT son strings.
7. Firmas front_* comunes Peanuts/nxnative: sin diferencias.
8. Sintaxis cc de forwarder + gen/game_profile.h: OK.
9. Manifiesto regenerado: 3558 archivos, 58 propios; solo
   cambian hashes de front.h y gen/game_profile.h.
10. Simulación ci-repo en /tmp: reunir + --check OK, diff
    contra engine/ vacío.

Archivos exactos a subir (4, juntos):
1. engine/apple/host/front.h — forwarder con 3 declaraciones
2. engine/gen/game_profile.h — defaults upscaler/invalidate
3. tools/motor-origenes.tsv — manifiesto
4. audit/revision-4-pasadas.md — esta tanda

## Tanda 25 — CI #55: ABI mav1 (hle_movie_av1) + dm_movie_playing

2 errores: apple/host/hle_movie_av1.c definía mav1_new(movie_vt_control*)
y mav1_decode(...,int64_t ts,...) (ABI nxnative) contra la declaración
peanuts/host/hle_movie_av1.h mav1_new(void) / mav1_decode sin ts.
Llamante real: peanuts/host/hle_codec_video.c usa mav1_new(),
mav1_set_time(ts) antes de mav1_decode, mav1_async/send/flush.
Adaptada la mitad Apple a la ABI de Peanuts, sin perder nada:
control VideoToolbox propio dentro de mav1 (history.control=&a->control;
las esperas de ciclo de vida siguen gateadas por dm_movie_active, solo
se pierde la cancelación externa que el llamante de Peanuts no tiene),
next_ts guardado por mav1_set_time y usado como ts en decode/dav1d.

10 pasadas:
1. Log real: solo esos 2 errores.
2. ABI completa del header: faltaban mav1_set_time/async/send/flush en
   la mitad Apple (enlace seguro). Implementadas: async=0 veraz (dav1d
   ya frame-threadea dentro de decode), send/flush reales vía
   decode+dav1d_step emitiendo en orden.
3. mav1_picture: la mitad Apple rellenaba has_pts=timestamp y pts=0
   (struct de Peanuts añadió has_pts); corregido en VT y dav1d
   (has_pts=1, pts=ts/timestamp).
4. Drain EOS: mav1_decode(NULL,0) del llamante caía en decode_dav1d
   con n=0; ahora drena dav1d (dav1d_step drain=1), VT devuelve 0.
5. Headers duplicados apple/host vs peanuts/host: dm.h, dm_input.h,
   front.h, hle.h, hle_movie_yuv.h, romfs_image.h, save_sync.h —
   todos forwarder/unión salvo hle_movie_yuv.h (apple añade
   md_vpx_open, definido en apple hle_movie.c, sin conflicto).
6. Barrido argc: definiciones en apple/host compiladas contra las 232
   declaraciones de peanuts/host/*.h — sin diferencias de aridad.
7. dm_movie_playing: solo existía el débil 0 de nvn_present.c (cap
   30 fps de película perdido). Implementado fuerte en apple
   hle_movie.c con g_movie_pic_ns actualizado en dm_movie_picture,
   misma ventana MD_PLAYING_NS que Peanuts.
8. hle_movie_avc.h: sin duplicado apple; mavc_* definidos en el
   hle_movie_avc.c de Peanuts compilado, ABI única.
9. Manifiesto regenerado: 3558 archivos, 60 propios; hle_movie.c y
   hle_movie_av1.c pasan a propio (único diff del tsv).
10. Simulación ci-repo en /tmp: reunir + --check OK, diff contra
    engine/ vacío. ci-repo 100 archivos, 6,21 MiB.

Archivos exactos a subir (5, juntos):
1. engine/apple/host/hle_movie_av1.c — nuevo propio (ABI Peanuts)
2. engine/apple/host/hle_movie.c — nuevo propio (dm_movie_playing)
3. tools/motor-origenes.tsv — manifiesto
4. .gitignore — des-ignora los dos nuevos propios (preparar_ci_repo)
5. audit/revision-4-pasadas.md — esta tanda

## Tanda 26 — CI #57: rama arm32 muerta y movie_native_color_keys

20 errores, todos en apple/host/hle_movie.c: g_is_arm32,
arm32_call/addr/ptr sin declarar y
module_t.movie_native_color_keys inexistente (el campo es de
module_t, no de un profile_movie). Peanuts es Switch 1 solo con
guest arm64; el runtime arm32 de nxnative quedó excluido en la
tanda 5 y no viaja.

Arreglo: en el forwarder apple/host/hle.h, g_is_arm32 constante 0
en compilación con las firmas de arm32.h como static inline no-op
(arm32_thread_ctx/alloc_aux/dup_str/call/call6/ptr/addr,
g_guest32_base nulo, arm32_ctx_t solo con r[]): la rama muerta
desaparece y no queda símbolo arm32 que enlazar. En hle_movie.c,
native_color_keys = 0 veraz y override por título de Peanuts
movie_nv12_colorspace aplicado en md_format.

10 pasadas:
1. Log real: 20 errores y «too many errors» — había más del
   mismo patrón tras el límite (hle_movie.c tiene 46 líneas con
   arm32/g_is_arm32/g_guest32).
2. Inventario apple/host+front+gfx: solo hle_movie.c (45 líneas)
   y hle_audio.c (1, aout_buf_data); front/ y gfx/ limpios.
   Símbolos: g_is_arm32, g_guest32_base, arm32_ctx_t,
   arm32_thread_ctx, arm32_alloc_aux, arm32_dup_str, arm32_call,
   arm32_call6, arm32_ptr, arm32_addr.
3. Ambos archivos compilados (project.yml); adyacentes
   guest_base32, ->is_arm32, ARM32_*, g_arm32, DM_ARM32 en
   apple/: cero.
4. Cada uso arm32 va tras g_is_arm32 (if con return arm64,
   ternario de símbolo/vtable, && en hle_audio.c, bloque if):
   ninguno incondicional; con constante 0 la ruta arm64 es la
   única que queda, intacta.
5. El arm32.h de nxnative ya trae defaults débiles no-op sin
   DM_ARM32_IMPL; firmas copiadas de ahí. Constante en vez de
   débil: la rama se elimina en compilación, sin símbolos.
6. Cadena de includes: hle_movie.c/hle_audio.c incluyen "hle.h"
   de su carpeta; el dm.h que alcanza peanuts/host/hle.h es el
   de peanuts/host, no el forwarder apple/host/dm.h. Por eso el
   bloque va en apple/host/hle.h.
7. Peanuts sin arm32: cero g_is_arm32/arm32_ en su host/peanuts;
   su loader no lee ARCH ni MOVIE_NATIVE_COLOR_KEYS de
   fixups.tsv (claves de nxnative).
8. Campos module_t solo-nxnative (is_arm32, guest_base32,
   movie_native_color_keys, fps_*, unity_*, ue_fixed_*, etc.)
   accedidos en apple/: solo movie_native_color_keys sobre
   module_t (dir/alone son de otros structs locales,
   verificados). DM_GAME_* usados en apple/: todos definidos en
   el perfil genérico + gen, salvo DM_GAME_PROFILE/MENU_TEXT,
   que son strings en player_env.h.
9. Color: native_color_keys=0 es el mapeo base (b709?3:1)+full,
   el mismo que el md_colorspace de Peanuts; y se aplica su
   override real movie_nv12_colorspace (game.tsv, un título con
   2) vía DM_GAME_MOVIE_NV12_COLORSPACE del perfil genérico.
10. Harness cc -Wall -Wextra -Werror con el bloque y usos
    calcados (wrappers, find con ctx->r[13], alloc, ev_ok,
    aout_buf_data): ruta arm64 correcta, 0 símbolos arm32 en nm.
    Manifiesto regenerado: 3558 archivos, 60 propios, solo
    cambian hashes de hle.h y hle_movie.c. ci-repo 100 archivos,
    6,22 MiB; simulación en /tmp reunir + --check OK, diff
    contra engine/ vacío.

Archivos exactos a subir (4, juntos):
1. engine/apple/host/hle.h — forwarder con rama arm32 muerta
2. engine/apple/host/hle_movie.c — native_color_keys + override
3. tools/motor-origenes.tsv — manifiesto
4. audit/revision-4-pasadas.md — esta tanda

## Tanda 27 — CI #59: ABI mavc (hle_movie_avc)

3 errores, todos en apple/host/hle_movie.c: mavc_new(&d->vt) contra
peanuts/host/hle_movie_avc.h mavc_new(void), y mavc_ready /
mavc_bt709 sin declarar. Mismo patrón que mav1 (tanda 25): el
llamante compilado de Peanuts (peanuts/host/hle_codec_video.c) usa
mavc_new() y la ABI de Peanuts, y la definición compilada es el
hle_movie_avc.c de Peanuts (VideoToolbox); la mitad Apple
(nxnative) pedía su control prestado y dos funciones suyas.

Arreglo, ABI de Peanuts sin perder nada:
- apple hle_movie.c: mavc_new() a secas.
- peanuts/host/hle_movie_avc.c pasa a propio: control
  VideoToolbox propio dentro de mavc (history.control=&a->control,
  como mav1 en tanda 25; las esperas de ciclo de vida siguen
  gateadas por dm_movie_active, solo se pierde la cancelación
  externa que el llamante de Peanuts no tiene) e history real:
  movie_vt_create al abrir sesión (espera app inactiva / decoder
  no disponible, MOVIE_VT_CANCELLED = paquete no erróneo),
  movie_vt_submit + remember desde el IDR, y si la sesión muere
  (kVTInvalidSessionErr) se reabre y se repite el history sin
  re-encolar fotos (on_frame ignora replaying y guarda
  history.status). mavc_drop limpia el history.
- mavc_ready real, declarado en hle_movie_avc.h (pasa a propio):
  la misma condición que mavc_take sin flush (nq > depth o
  secuencia anterior en cabeza), no la del DPB ordenado de
  nxnative, que esta cola no tiene.
- Color sin mavc_bt709: md_format usa mavc_colour de Peanuts
  (VUI del SPS) y el mapeo md_colorspace del original (1 BT.601
  limited, 2 full, 3 BT.709 limited, 4 full, 5 BT.2020; sin
  declarar 1 sea cual sea el tamaño). El mavc_bt709 de nxnative
  adivinaba BT.709 desde 720 líneas y perdía full y BT.2020;
  Peanuts lo documenta como el fallo de Devil May Cry 3. VP9
  igual: el color de su cabecera (con BT.2020), sin declarar 1;
  md_rgba conserva su regla por tamaño, idéntica en Peanuts.
- au_add salta también NAL 10/11 (fin de secuencia/stream): una
  muestra solo con eso la rechaza VideoToolbox, como ya hacía
  nxnative.

10 pasadas:
1. Log real: solo esos 3 errores, un archivo; los 20 arm32 de la
   #57 ya no aparecen.
2. Llamantes compilados (fuentes-motor.txt): apple hle_movie.c y
   peanuts hle_codec_video.c; definición única, el
   hle_movie_avc.c de Peanuts. La ABI que manda es la suya.
3. Barrido mavc_*/mav1_*/movie_*/dm_movie_* en fuentes
   compiladas contra declaración (peanuts/host + apple/host
   *.h) y definición: tras el arreglo, todo mavc_/mav1_ usado
   tiene declaración y definición con la misma firma.
   mav1_next queda definido sin declaración ni llamante en el
   port (era del hle_codec_video.c de nxnative); inocuo.
   dm_movie_hz/present/picture/stopped solo se definen y usan
   dentro de apple hle_movie.c; dm_movie_active/playing con
   declaración y definición únicas.
4. movie_vt_*: cancel/continue/wait/wait_unavailable declarados
   en hle_movie_vt.h y definidos en apple hle_movie.c;
   clear/remember/submit/create/replay son static inline del
   header, ahora usados por av1 y avc por igual. La cadena de
   includes de peanuts/host/hle_movie_avc.c alcanza
   hle_movie_vt.h por HEADER_SEARCH_PATHS (apple/host va antes
   que peanuts/host) y die/LOG vienen de su hle.h de carpeta.
5. Control: d->vt de apple hle_movie.c ya no lo presta ningún
   decoder (av1 y avc llevan el suyo); movie_vt_cancel/continue
   sobre él quedan sin efecto, como en tanda 25. La puerta real
   es dm_movie_active (front_ios.m al pasar a segundo plano).
6. History: clear en drop, en dirty (SPS/PPS/RGBA nuevos) y en
   cada IDR (key=idr); remember solo tras submit sin error;
   replay solo con key y sesión inválida, reabriendo antes;
   cancelado devuelve 0, no -1, como nxnative/av1.
7. Ready = take sin flush, verificado por harness cc
   -Wall -Wextra -Werror barriendo nq/depth/secuencias, y la
   tabla de claves de color 1-5 con known/full/2020.
8. Color: mavc_colour ya existía y lo usaba el hle_movie.c de
   Peanuts (no compilado); ahora lo usa el Apple compilado.
   Sin SPS leído devuelve 0 y md_format da 1, el default del
   SDK según Peanuts; el override movie_nv12_colorspace de
   tanda 26 sigue mandando si el perfil lo trae.
9. Manifiesto regenerado: 3558 archivos, 62 propios;
   hle_movie_avc.c/.h pasan a propio y solo cambia además el
   hash de apple hle_movie.c.
10. ci-repo regenerado y simulación en /tmp: reunir + --check
    OK, diff contra engine/ vacío (verificado tras regenerar).

Archivos exactos a subir (6, juntos):
1. engine/apple/host/hle_movie.c — mavc_new() + color Peanuts
2. engine/peanuts/host/hle_movie_avc.c — nuevo propio (control VT)
3. engine/peanuts/host/hle_movie_avc.h — nuevo propio (mavc_ready)
4. tools/motor-origenes.tsv — manifiesto
5. .gitignore — des-ignora los dos nuevos propios
6. audit/revision-4-pasadas.md — esta tanda

## Tanda 28 — CI #62: aout_buf / DM_AUDIO_SINK_CHANNELS (2026-12-27)

20 errores en apple/host/hle_audio.c. Causa raíz con choque de ABI
real detrás: aout_buf y DM_AUDIO_SINK_CHANNELS viven en el hle.h de
nxnative; el de Peanuts no los trae. Peanuts usa un gbuf privado de
24 B {ptr,cap,size} y se queda las funciones descriptoras del SDK;
nxnative usa el AudioOutBuffer del SDK tal cual, 40 B {next,ptr
+0x08,cap +0x10,size +0x18,offset +0x20}, y deja las descriptoras
al SDK del juego. Como el hle_audio.c compilado es el Apple
(CoreAudio; el de Peanuts es AAudio y no entra), manda el layout
del SDK: forwarder apple/host/hle.h gana aout_buf idéntico con su
_Static_assert, DM_AUDIO_SINK_CHANNELS=8 (bloque DeviceSink 6+fold
de nxnative; el renderer de Peanuts abre dm_pcmout_open(2) estéreo
como en el original y no usa el sink) y declaraciones
dm_audio_output_channels/dm_audio_pause/dm_pcmout_*.

Arreglo de comportamiento, no solo de compilación: los bloques
internos de peanuts/host/hle_audren.c y hle_audren_svc.c eran gbuf
de 24 B; el Apple habría leído cap como puntero y size como cap.
Pasan a layout aout_buf (mismos nombres ptr/cap/size, init
designada); estéreo, tamaños y ritmo intactos.

10 pasadas:
1. Log real: 20 errores, un archivo, dos símbolos.
2. Origen: dm/host/hle.h de nxnative; Peanuts sin equivalente.
3. ABI guest: descriptoras en el SDK escriben +0x08/+0x18; el
   host Apple lee ese layout. Adaptar el Apple al gbuf de 24 B
   rompería el guest; se adapta el productor interno.
4. Productores dm_pcmout_append compilados: solo audren y
   audren_svc, ambos a layout nuevo. OutputStream/oblock del
   propio hle_audio.c ya era aout_buf.
5. Barrido aout_*/dm_audio_*/DM_AUDIO_*/dm_pcmout_* en apple
   host+front compilados contra declaración alcanzable: sin
   declarar solo aout_buf, DM_AUDIO_SINK_CHANNELS y definiciones
   propias/env (DM_AUDIO, _DUMP, _MUTE, _CHANNELS, _DEVICE).
6. Firmas dm_audio_* contra peanuts/host/hle.h: suspend/reset/
   render_calls idénticas; muted/route/mute_set/route_changed/
   device_changed ya declaradas en el forwarder (tandas 12/22/23).
7. dm_audio_input_device_changed: lo llama audio_input.c, su
   definición nxnative vive en su hle_audren.c no compilado;
   Peanuts ata las notificaciones y nunca las señala, así que
   débil no-op en front_adaptador.m = comportamiento Peanuts
   (igual que dm_audio_device_changed).
8. Harness cc -Wall -Wextra -Werror: gbuf nuevo y aout_buf
   intercambiables, offsets SDK +8/+24 correctos.
9. Manifiesto regenerado: 3558 archivos, 64 propios;
   hle_audren.c/hle_audren_svc.c pasan a propio.
10. ci-repo regenerado y simulación en /tmp: reunir + --check
    OK, diff contra engine/ vacío (verificado tras regenerar).

Archivos exactos a subir (7, juntos):
1. engine/apple/host/hle.h — aout_buf + canales + declaraciones
2. engine/apple/front/front_adaptador.m — débil input_device_changed
3. engine/peanuts/host/hle_audren.c — nuevo propio (layout aout_buf)
4. engine/peanuts/host/hle_audren_svc.c — nuevo propio (layout)
5. tools/motor-origenes.tsv — manifiesto
6. .gitignore — des-ignora los dos nuevos propios
7. audit/revision-4-pasadas.md — esta tanda

## Tanda 29 — CI #66: hle_destroy_system_event (2026-12-27)

1 error: apple/host/hle_audio.c:1617 llama hle_destroy_system_event
al cerrar el InputStream (ReleaseStreamDataEvent ->
DestroySystemEvent) y no estaba declarada. Es del dm.h de nxnative
(dm.h:280); el de Peanuts trae signal/bind/clear/bound/binding pero
no destroy, y su hle_thread.c tampoco lo definía.

Semántica real (nxnative hle_thread.c:1924): en hilo guest ejecuta
el nn::os::DestroySystemEvent del SDK del juego, que cierra los
handles del SystemEvent; el CloseHandle (SVC 0x16) desvincula la
entrada de g_se y libera el event_t al cerrar ambos extremos. No
es un clear: sin esto los handles y la vinculación quedaban vivos
tras cerrar el stream. Peanuts ya hacía lo mismo a mano en
hle_audren.c/hle_codec_video.c con gsym(DestroySystemEvent).

Arreglo: definición en peanuts/host/hle_thread.c (ya propio),
idéntica a nxnative sin la rama arm32 (Peanuts es Switch 1, sin
arm32); declaración en los forwarders apple/host/hle.h (el que
incluye hle_audio.c) y apple/host/dm.h, como dm_log.

10 pasadas:
1. Log real: 1 error, un archivo, un símbolo.
2. Origen: dm.h/hle_thread.c de nxnative; Peanuts sin destroy.
3. Semántica: DestroySystemEvent del SDK cierra handles;
   CloseHandle desvincula g_se y libera event_t (verificado en
   el SVC 0x16 de nuestro hle_thread.c).
4. Llamante: h_is_Close es HLE_FORCE, corre en hilo guest, como
   exige la función; el evento se vinculó en AcquireStreamData
   (hle_bind_system_event, línea 1558).
5. Doble destroy imposible: objmap_del retira el stream antes;
   un segundo CloseInputStream no encuentra objeto.
6. Barrido hle_*event* en apple/: solo bind/signal/signal_bound/
   destroy; los tres primeros declarados en peanuts dm.h y
   definidos en su hle_thread.c; destroy ahora igual.
7. Familia ancha (hle_new_event, hle_signal_event_handle,
   hle_dup_readable_handle, binding): sin usos en apple/;
   declaradas/definidas en Peanuts de todos modos.
8. Definición única: ningún otro hle_destroy_system_event en
   engine/; guest_sym/die/g_keythr ya usados en el mismo archivo.
9. Harness cc -Wall -Wextra -Werror de declaración+llamada: OK.
   Manifiesto regenerado: 3558 archivos, 64 propios; solo cambian
   hashes de los tres tocados.
10. ci-repo regenerado (104 archivos, 6,35 MiB) y simulación en
    /tmp: reunir + --check OK, diff contra engine/ vacío.

Archivos exactos a subir (5, juntos):
1. engine/peanuts/host/hle_thread.c — definición real
2. engine/apple/host/hle.h — declaración
3. engine/apple/host/dm.h — declaración
4. tools/motor-origenes.tsv — manifiesto
5. audit/revision-4-pasadas.md — esta tanda

## Tanda 30 — CI #69: pad_slot_take_lowest (2026-12-27)

2 errores: apple/front/DmGamepad.m:1057/1388 llama
pad_slot_take_lowest (DM_PAD_PRESS_TO_JOIN=1: el mando es jugador
a su primera pulsación, el slot libre más bajo) y no estaba
declarada. Vive en el pad_slots.h de nxnative (dm/host); el de
Peanuts (engine/host) trae pressed y pad_slot_first/fill/back/
swap para el launcher Android, pero no take_lowest. DmGamepad.m
incluye "pad_slots.h" plano y ganaba el de Peanuts por orden de
búsqueda (apple/host va antes que peanuts/host, tanda 22; en
apple/host no había pad_slots.h).

Arreglo, diseño forwarder-unión como dm_input.h (tanda 21):
nuevo engine/apple/host/pad_slots.h propio que incluye el de
Peanuts por ruta relativa y añade pad_slot_take_lowest idéntico
a nxnative (ya con slot devuelve el suyo; owner NULL -1; slot
libre más bajo sea cual sea el nombre guardado; lleno -1; graba
el nombre) salvo pressed[p]=0, el invariante del struct de
Peanuts (take/free lo limpian; sin esto el slot reusado heredaba
la hora de pulsación del anterior). El original de Peanuts queda
intacto y DmGamepad.m no cambia. No viajan pad_slot_ready/
hold_until_release/reset ni held[] de nxnative: DmGamepad.m no
los usa (su press-to-join no espera a soltar botones).

10 pasadas:
1. Log real: 2 errores, un archivo, un símbolo; la compilación
   ya había pasado hle_audio.c (tanda 29) y llegó a DmGamepad.m.
2. Origen: dm/host/pad_slots.h de nxnative; Peanuts sin
   take_lowest (su orden al conectar es nombre/player1/nunca
   usado/libre, pad_slot_take).
3. Semántica comparada: take_lowest ignora el nombre guardado
   (los jugadores eligen orden pulsando); harness lo verifica
   contra take (nombre en slot alto, libre bajo: lowest da el
   bajo, take daría el del nombre).
4. Llamantes: solo DmGamepad.m incluye "pad_slots.h" en todo
   engine/; GCController (1057) y Switch 2 Bluetooth (1388),
   ambos tras g_press_to_join y con botón pulsado; -1 ya se
   trata (log y return). Liberación: pad_slot_free de Peanuts
   en desconexión (GC y s2), deja el nombre y limpia pressed.
5. Barrido pad_*/dm_joy_*/dm_pad_* usados en las 15 fuentes
   compiladas de apple/front+host contra declaración alcanzable
   y definición: único hueco take_lowest. pad_slot_of/take/free/
   mask en el pad_slots.h de Peanuts; pad_map_* en input_map.h;
   dm_pad_face/lights/labelled en pad_apple.h; dm_pad_letters
   en la unión dm_input.h; dm_pad_set/set_player/players/usable
   definidos en peanuts hle_hid.c y declarados en su dm_input.h;
   dm_joy_attach/colors/set/mouse/mouse_wanted/npad declarados
   en la unión dm_input.h y definidos débiles en
   front_adaptador.m (tanda 12, sin desdoble Joy-Con de
   Peanuts); dm_pad_tap/custom/scale/opacity/swap_face/control
   definidos en DmGamepad.m y declarados en DmGameMenu.h;
   pad_name/lights/listen/report/usable/live_* locales de
   DmGamepad.m.
6. Headers apple/front+host: mismas familias sin llamadas
   huérfanas (DmGameMenu.h declara lo que DmGamepad.m define;
   pad_apple.h usa dm_pad_letters de la unión).
7. dm_players_reported (tanda 11) sigue definido en
   front_adaptador.m vía dm_pad_usable de Peanuts; sin relación
   con slots y sin cambios.
8. Orden de búsqueda: apple/host antes que peanuts/host en
   HEADER_SEARCH_PATHS, así que el forwarder gana para
   DmGamepad.m; una TU en peanuts/host seguiría ganando el de
   su carpeta. Incluir ambos en cualquier orden compila
   (harness cc -Wall -Wextra -Werror -Wno-unused-function,
   el flag del proyecto).
9. Harness de semántica: NULL -1, ya-con-slot el suyo, libre
   más bajo ignorando nombre, lleno -1, nombre NULL graba "",
   pressed limpio al reusar, mask completa. OK.
10. Manifiesto regenerado: 3559 archivos, 65 propios (nuevo
    apple/host/pad_slots.h; el de Peanuts sigue upstream con su
    hash). ci-repo regenerado (105 archivos, 6,36 MiB) y
    simulación en /tmp: reunir + --check OK, diff contra
    engine/ vacío. Sin SDK Apple aquí: la CI decide el resto.

Archivos exactos a subir (4, juntos):
1. engine/apple/host/pad_slots.h — nuevo propio (unión)
2. tools/motor-origenes.tsv — manifiesto
3. .gitignore — des-ignora el nuevo propio
4. audit/revision-4-pasadas.md — esta tanda

## Tanda 31 — CI #71: type-checker Swift atascado (2026-12-27)

Gran avance: el target PeanutsMotor compiló y enlazó entero
(Libtool libPeanutsMotor.a); el fallo pasó a Swift en el target
PeanutsIOS. Log real: 2 errores «unable to type-check this
expression in reasonable time», ControlesTactiles.swift:211
(.gesture del botón táctil del editor) y :458 (Text de
MandoTactilVista). No hay ningún ?? [Double](repeating:) en el
código: las dos expresiones son la misma cadena Text con
font(.system(size: max(11, lado * 0.34), weight: ternario)),
foregroundStyle, frame, background(Color.opacity, in: Circle()),
overlay(Circle().stroke(ternario, lineWidth: ternario)),
opacity(producto Double) y position(min/max anidados), más
onTapGesture y DragGesture en la del editor. Demasiadas
sobrecargas y literales numéricos sin tipo en una sola expresión.

Arreglo, mismo comportamiento: tipos explícitos en lets previos
(tamanoFuente/peso/fuente/fondo/borde/grosor/opacidad/posX/posY
como CGFloat/Font.Weight/Font/Color/Double) y la cadena partida
en texto -> circulo -> return con opacity/position/gestos.
MandoTactilVista extrae elementoVista(_:en:) con el mismo patrón.
Sin cambios visuales ni de interacción.

10 pasadas por todo el Swift de ios/PeanutsIOS (18 archivos,
6887 líneas):
1. Log real: solo esos 2 errores Swift; el resto de avisos son
   del motor C/C++. PeanutsMotor enlazó entero.
2. Cadenas de modificadores: escaneo de runs >=5 y de
   background(_:in:)/overlay/position/gesture/font(.system(size:).
   Solo las dos cadenas fallidas combinan todo; preventivos en
   el mismo lienzo (botones combinados y ojo: fondo/borde Color
   explícitos, foregroundStyle(Color.white)).
3. Cadenas ?? con literales: 91 en Modelos.swift son
   decodeIfPresent(T.self) ?? literal, con T fijado; diccionarios
   [:] siempre en contexto [String: String] declarado. Los
   únicos ?? [:] dentro de una llamada larga eran las 6 líneas
   PuenteMotor de PaginaJuego/Vistas: partidas en
   interruptores/env/resultado con tipo.
4. Ternarios: el único con varios en una expresión era la
   interpolación de AjustesGlobales ayuda (3 ternarios en un
   string): partida en claves/firmware/carpeta String. Ternarios
   aritméticos en modificadores (UsuariosMii pelo/ojo/boca,
   ControlesTactiles peso/grosor): CGFloat/Font.Weight
   explícitos.
5. Diccionarios y literales heterogéneos: SelectorPredeterminado
   <T: Hashable> recibía tuplas sin etiquetar y map { ($0,
   $0.rawValue) }; ahora (valor:, texto:) en las 6 llamadas, T
   fijado por la tupla y por seleccion. Sin diccionarios
   heterogéneos [String: Any] salvo lectura JSON en KitsPnk.
6. ViewBuilder gigantes: las vistas ya están descompuestas en
   subvistas (Vistas 918 y PaginaJuego 826 líneas son muchas
   vistas pequeñas, ningún body monolítico); sin cambios.
7. Aritmética en modificadores: EnJuego min(320/340, ancho *
   literal) -> CGFloat explícitos; panel companion con
   fraccion/altoPanel/transparencia/fondoPanel tipados en vez de
   ?? dentro de frame/background. UsuariosMii w/h CGFloat
   explícitos. El resto es frame/padding con literales, sin
   ambigüedad.
8. Binding inline: Binding<Int/ModoConsola/Double/Reescalador/
   Bool> en EnJuego rendimiento y PaginaJuego imagen/velocidad
   (el ?? .sobremesa/.metalFX ya no infiere el enum), y
   Binding<Bool/String> en trucos/mods de EnJuego y
   PartidasMods. Los de alert/fileImporter infieren Bool de
   isPresented, sin ambigüedad.
9. Concatenaciones e interpolaciones largas y cadenas
   map/filter: líneas >150 son textos literales o las llamadas
   PuenteMotor ya partidas; map/filter/sorted encadenados solo
   3, simples (envTxt, archivos joined, compactMap de letras).
10. Balance de llaves/paréntesis/corchetes por archivo: 0 en los
    7 tocados. Sin Swift local: la CI decide. ci-repo
    regenerado y simulación en /tmp: reunir + --check OK, diff
    contra engine/ vacío. El manifiesto del motor no cambia
    (solo Swift y esta auditoría).

Archivos exactos a subir (8, juntos):
1. ios/PeanutsIOS/ControlesTactiles.swift — las dos expresiones
2. ios/PeanutsIOS/EnJuego.swift — preventivos
3. ios/PeanutsIOS/PaginaJuego.swift — preventivos
4. ios/PeanutsIOS/Vistas.swift — preventivos
5. ios/PeanutsIOS/UsuariosMii.swift — preventivos
6. ios/PeanutsIOS/AjustesGlobales.swift — preventivo
7. ios/PeanutsIOS/PartidasMods.swift — preventivos
8. audit/revision-4-pasadas.md — esta tanda

## Tanda 32 — CI #73: enlazador final, 76 símbolos no definidos

CI #73 (run 52120510126): PeanutsMotor compiló y enlazó entero,
Swift compiló; el enlazador final de la app dio 76 símbolos no
definidos, casi todos referenciados desde nvn_mtl.o. La lista
exacta salió del build.log real (el resumen del navegador traía
nombres inventados: cap_record, dm_guest_metal, zstd_* no
existen). Causa raíz: el backend Metal de nxnative espera los
servicios que en su árbol le daba su hle_nvn.c monolítico
(6696 líneas, no copiado) y su nvn_dirty.c nuevo; y el HLE NVN
de Peanuts espera servicios de su backend Vulkan Android
(vka_*.c, solo se copiaron las cabeceras). Ninguna fuente Apple
gfx faltaba por copiar: faltaban los servicios entre las dos
mitades. Sin stubs que mientan: implementación real donde
existe, adaptador veraz donde el servicio no existe en este
diseño, y limitaciones documentadas abajo.

10 pasadas:
1. Log real: 76 exactos (18 nvn_dirty_*, 18 nvn_sparse_*,
   9 nvn_shadow_*, 7 nvn_gl_*, resto sueltos). Localizados
   todos en upstream: hle_nvn.c, nvn_dirty.c/nvn_capture.c de
   nxnative, nvn_tex.c/nvn_deswizzle.c excluidos de Peanuts,
   vka_*.c de su backend Vulkan, PrewarmUpload.swift.
2. dirty: la versión de Peanuts (492 líneas) se sustituye por
   la de nxnative (1245) en engine/apple/gfx/nvn/nvn_dirty.c,
   con mp_fail contado de verdad y hold/unhold mapeados a
   open/close (el llamante débil de hle_codec_video sigue
   funcionando; open no marca escrito, close detecta por hash
   y reprotege). Cabecera de Peanuts sustituida por la de
   nxnative (firmas comunes idénticas). Se pierde solo el
   diagnóstico dm_fault_explain y la protección por bloques de
   64 KiB (KGSL/Android; en iOS por página es lo correcto).
3. capture: no se cambia el archivo entero — la numeración OP
   diverge desde 54 (Peanuts WAIT_EVENT=54; nxnative
   DLSS=54, WAIT_EVENT=56) y su walk leería mal los records de
   Peanuts. Se añaden cap_record_unsupported (con los OP de
   Peanuts), cap_queue_note y cap_queue_unsupported tal cual.
   Solo afecta a DM_NVN_CAPTURE, no al replay normal.
4. queue: nvn_queue.inc no se compila (exige el submit de
   hle_nvn, OP_COUNT==66 y semántica sync distinta). Peanuts
   envía síncrono bajo g_sub_mu: nvn_event_publish_gpu publica
   el evento atómicamente de verdad (sin latch: no hay colas
   aparcadas) y nvn_queue_gpu_progress no tiene estado que
   podar. Si algún día se adopta el scheduler, entra el .inc
   entero con su ruta de submit.
5. tex/gob: nvn_fmt_bpb y nvn_tex_write_linear reales desde el
   nvn_tex.c excluido (la tabla de formatos coincide salvo
   0xA2: Apple bpb=8, Peanuts 0; manda Apple). El campo de
   4 bytes de texdesc tenía dos codificaciones: SetPackaged-
   TextureLayout ahora escribe la de Apple y TextureInitialize
   pone gob_order como hle_nvn.c (bit 16 del device NVN2);
   sin esto las texturas empaquetadas se deswizzleaban como
   Switch 2. nvn_gob_switch2 definido. pool_t gana
   asked/addr_whole/has_buf en los offsets de Apple, a cero
   al inicializar (Metal leía basura).
6. sparse/shadow/vpool: el estado vive en nvn_vpool.c de
   Peanuts (tabla de páginas, sin vm_remap ni copias shadow:
   limitación preexistente de su diseño Android, donde la
   página del host es 4 KiB). Se extiende esa TU: g_nvn_vp_gen
   exportado, notas, log, backing, alias/read_alias,
   dirty_info, pages, protect_tile, tile_phys/state,
   copy_tbuf, buffer_pages/write_ranges, vpool_unmapped y
   vpool_note reales desde la tabla de páginas;
   nvn_sparse_protect pasa a int veraz (tracked o no). Los
   9 shadow_* y sparse_shadow_* son no-op/0 veraces solo bajo
   este diseño: nunca se crean copias shadow, no hay nada que
   armar/sincronizar/devolver. Limitación documentada, no
   escondida: sin la coherencia de nxnative, los rangos
   sparse desalineados (4 KiB contra página host de 16 KiB)
   escritos por GPU y los buffers GPU en direcciones virtuales
   sparse no resuelven a memoria física; las texturas sparse
   van por copia/páginas. La implementación completa exige
   portar el vpool_map de nxnative entero (vm_remap + runs +
   shadow + fences de Metal): trabajo posterior declarado.
7. ft_written: registro de Peanuts extendido con stamp/span y
   protección al registrar (como el de nxnative; elegibilidad
   sigue la de Peanuts), clasificación real vía
   mtl_tex_cpu_rewritten con espera si PENDING. Extraer solo
   la función de nxnative habría creado un segundo registro
   vacío: siempre 0, texturas CPU nunca subidas. Simplificación
   declarada: sin la maquinaria edge/hot/poll; nvn_ft_poll
   provisto sin llamante aún (el primer uso ya comprueba).
   prog_code_len: caché real en nvn_program.c poblada en
   SetShaders (leer control después podría ser memoria
   liberada). rt_join/rt_tick reales extraídos de hle_nvn.c
   (THREAD_TIME_CONSTRAINT_POLICY) con el contador de frames
   de nvn_present.c; dm_perf_time_constraint = rt_acquire.
   Salvedad: Peanuts llama solo cuando cambia el periodo,
   nxnative en cada acquire (muestreo y anti-stall): queda
   declarado.
8. Familia vka_*/GL: la sincronización GL es real sobre la
   capa GL→Metal que ya existe (dm_gl_sync_publish/serial/
   wait_serial, serial codificado +1, espera por trozos si
   timeout infinito). nvn_gl_tex_desc devuelve 0 veraz (sin
   AHardwareBuffer en iOS; la textura GL queda vacía, no
   fingida) y bind/release no-op coherentes; la vía fiel
   posterior es el flujo de nxnative (mtl_tex_init_gl),
   declarado. nvn_tex_follow=1 (Metal ya tiene el equivalente;
   0 rompería el registro ft), counts a cero, tf_ctl_note y
   líneas de panel no-op de log, vka_panel_tick identidad
   (nunca 0: alimenta el pacer). dm_guest_file_active=0 veraz
   (reserva anónima, sin DM_GUEST_FILE; 1 haría mlock de todo).
   dm_prewarm_upload_schedule no-op: la real sube datos a un
   servidor de terceros, no es un stub neutro.
9. Barrido completo referenciados contra definidos en las
   490 fuentes: los 76 definidos, sin duplicados. Candidatos
   latentes que el dead_strip escondía revisados uno a uno:
   casi todos weak o inline; tres reales provistos en el
   adaptador (dm_gfx_ctl/env veraces, nvn_vsync_hz=60 hasta
   cablear 120 fps, vka_vp_adjust_get thread-local real) más
   nvn_shadow_stats/pending y nvn_ft_poll preventivos.
10. Sintaxis local con stubs mínimos de headers Apple: limpios
    capture, tex, vpool, texture, program, pool, rt_apple y
    adaptador; dirty solo falla por tipos Mach que el SDK real
    sí tiene. Generador: 490 fuentes (489 + dirty Apple + rt
    − dirty Peanuts). Manifiesto y ci-repo regenerados,
    simulación en /tmp: reunir + --check OK, diff vacío.

Archivos exactos a subir (17, juntos; manifiesto 3561
archivos/75 propios, ci-repo 115 archivos/6,68 MiB):
1. engine/apple/gfx/nvn/nvn_dirty.c — nuevo (nxnative + mp_fail/hold)
2. engine/apple/gfx/nvn/nvn_rt_apple.c — nuevo (rt real)
3. engine/apple/gfx/nvn/nvn_tex.c — fmt_bpb/write_linear
4. engine/apple/front/front_adaptador.m — queue/GL/vka/latentes
5. engine/peanuts/gfx/nvn/nvn_capture.c — cap_* añadidos
6. engine/peanuts/gfx/nvn/nvn_capture.h — declaraciones cap_*
7. engine/peanuts/gfx/nvn/nvn_vpool.c — sparse/shadow/vpool
8. engine/peanuts/gfx/nvn/nvn_texture.c — gob/ft_written/ft_poll
9. engine/peanuts/gfx/nvn/nvn_program.c — prog_code_len
10. engine/peanuts/gfx/nvn/nvn_obj.h — pool_t asked/addr_whole/has_buf
11. engine/peanuts/gfx/nvn/nvn_pool.c — pool_t a cero
12. engine/manifests/fuentes-motor.txt — 490 fuentes
13. tools/generar_proyecto_motor.py — exclusión dirty Peanuts
14. tools/motor-origenes.tsv — manifiesto regenerado
15. ios/project.yml — fuentes regeneradas
16. .gitignore — des-ignora los dos archivos propios nuevos
17. audit/revision-4-pasadas.md — esta tanda
(nvn_dirty.h de Peanuts no se sube: es idéntico al de
nxnative y el manifiesto lo copia de upstream.)

## Tanda 33 — CI #79: thread_selfcounts sin declarar (2026-12-27)

Corrección previa: el parte del navegador inventó los errores
(struct nvn_rt_services sin guest_ns_at_host_time/
guest_metal_device en nvn_rt_apple.c:42-43). Ese struct no
existe en engine/ ni en upstream, dm_guest_metal tampoco, y
las líneas 42-43 son rt_init. El build.log real trae UN solo
error: nvn_rt_apple.c:17:82 call to undeclared function
'thread_selfcounts'. Los 76 símbolos de la #73 ya no salen.

1. Log real: 1 error único, 271 CompileC antes de parar;
   de la tanda 32 ya compilaron nvn_tex.c, nvn_texture.c y
   nvn_vpool.c; pendientes nvn_dirty.c, front_adaptador.m,
   nvn_capture.c, nvn_program.c, nvn_pool.c.
2. Origen: la extracción rt de tanda 32 trajo thr_counts de
   hle_nvn.c:2688 pero no su declaración de la línea 2685
   (extern int thread_selfcounts(int, void *, size_t),
   interfaz privada de libSystem en Mac e iOS). Añadida
   idéntica en nvn_rt_apple.c, junto a dm_log/dm_nvn_frame_
   count. Sin header unión: es interfaz privada, no pública.
3. Structs *_services en todo engine/ (sin third_party):
   solo peanuts_services/pnrt_services/mod_module_services
   de Peanuts; ningún nvn_*_services ni vka_*_services.
   guest_ns_at_host_time ya vive como función (hle_os.c,
   declarada en apple/host/dm.h desde tanda 23) y
   dm_guest_metal no existe en ningún árbol: nada que
   asignar, ningún servicio perdido.
4. Asignaciones s->/svc->/services-> en apple/gfx: ninguna
   sobre struct de servicios; son structs locales (fstep,
   slabs, sparse, GL/VK) ya compilados en tandas previas.
5. Structs de callbacks vecinos: cap_ops (addr/obj) es
   idéntico en apple/gfx/nvn/nvn_capture.h y peanuts/gfx/
   nvn/nvn_capture.h; g_cap_enc lo inicializa posicional y
   ops->addr/obj son los únicos miembros leídos. Sin deriva.
6. vka_*: ninguna asignación de struct en apple/gfx ni
   front; los servicios vka de tanda 32 son funciones
   sueltas en front_adaptador.m, ya barridas en tanda 32.
7. Declaraciones extern sueltas en apple/gfx: ninguna antes
   del arreglo; thread_selfcounts era la única llamada a
   interfaz privada sin declarar. El resto de Darwin en
   nvn_rt_apple.c (thread_info, thread_policy_set,
   pthread_threadid_np, pthread_mach_thread_np,
   clock_gettime_nsec_np, dispatch_*) viene de mach/dispatch
   públicos ya incluidos; getenv/atoi/strcmp/memset de
   stdlib/string vía nvn_rt.h.
8. Pendientes de compilar de tanda 32 revisados por el
   mismo patrón: nvn_dirty.c solo usa mach_absolute_time
   (mach_time.h público); capture/program/pool/adaptador
   sin llamadas privadas Darwin nuevas.
9. Sintaxis local de nvn_rt_apple.c con stubs mínimos
   Mach/dispatch: cc -Wall -Wextra
   -Werror=implicit-function-declaration limpio.
10. Manifiesto regenerado: 3561 archivos/75 propios, único
    propio modificado nvn_rt_apple.c; ci-repo regenerado y
    simulación en /tmp: reunir + --check OK, diff vacío.

Archivos exactos a subir (3, juntos):
1. engine/apple/gfx/nvn/nvn_rt_apple.c — declaración
   thread_selfcounts idéntica a hle_nvn.c upstream
2. tools/motor-origenes.tsv — manifiesto regenerado
3. audit/revision-4-pasadas.md — esta tanda

## Tanda 34 — CI #81: nvn_dirty_mp_fail sin declarar (2026-12-27)

1. Log real: 1 error único, nvn_present.c:258:28 call to
   undeclared function 'nvn_dirty_mp_fail' (277 CompileC
   antes de parar; nvn_vpool.c y nvn_program.c de la tanda
   32 ya compilaron). Sin Undefined symbols.
2. Origen: la declaración es de Peanuts (su nvn_dirty.h:24,
   firma void nvn_dirty_mp_fail(uint64_t *, int *)). En la
   tanda 32 el header de Peanuts se sustituyó por el de
   nxnative (ambas copias salían de dm/gfx/nvn/nvn_dirty.h
   en el manifiesto) y la declaración se perdió; la
   definición sí viajó: apple/gfx/nvn/nvn_dirty.c:179
   cuenta de verdad (g_mp_fail/g_mp_errno en mp()).
3. Arreglo, header unión idéntico en las dos copias
   (peanuts/gfx/nvn/nvn_dirty.h y apple/gfx/nvn/
   nvn_dirty.h): la línea de Peanuts tras nvn_dirty_mp_
   stats, con su comentario. Las dos copias siguen siendo
   byte a byte iguales, gane la que gane en cada TU
   (misma carpeta primero; en HEADER_SEARCH_PATHS
   peanuts/gfx/nvn va antes que apple/gfx/nvn), y la TU
   que define (apple nvn_dirty.c, incluye su copia) queda
   también con la declaración delante: firma comprobada
   por el compilador, no solo por el llamante.
4. Cadena real del llamante: nvn_present.c incluye
   nvn_internal.h, que incluye "nvn_dirty.h" (línea 28,
   copia de Peanuts). Ahí es donde faltaba; stats y
   mp_stats de las líneas 256-257 sí estaban declarados.
5. Barrido nvn_dirty_* en peanuts/gfx compilado (15 TU,
   cierre de includes real por TU): 11 símbolos usados
   (pool 2, present 3, texture 4, vpool 4 dirty); único
   sin declaración alcanzable, mp_fail. Tras el arreglo:
   0 huecos.
6. Barrido nvn_sparse_* en peanuts/gfx: 29 símbolos, todos
   en nvn_vpool.c, definidos ahí mismo (incluidos
   buffer_pages/tile_phys, retorno const uint8_t **/*);
   nvn_pool.c solo los nombra en comentarios. 0 huecos.
7. Barrido nvn_shadow_*: 11 símbolos en nvn_vpool.c,
   definidos ahí (no-op/0 veraces de la tanda 32). En
   apple/gfx, nvn_mtl.m los declara localmente donde los
   usa (3694, 4368, 28346). 0 huecos.
8. Extendido a las 468 TU compiladas (490 fuentes):
   78 símbolos dirty/sparse/shadow distintos usados,
   mp_fail era el único sin declaración alcanzable;
   definiciones únicas, sin duplicados (dirty en apple
   nvn_dirty.c, sparse/shadow en peanuts nvn_vpool.c,
   hold/unhold en apple nvn_dirty.c:182-183).
9. Declaraciones solo-Peanuts perdidas en la tanda 32,
   revisadas una a una: hold/unhold vivos (definidos en
   apple, declarados weak en hle_codec_video.c:130-131);
   unprotect_unused, release_all, block_at_least,
   block_bytes, bounds_since y debug sin ningún uso en
   las fuentes compiladas: no se reponen (declarar sin
   definición ni llamante sería ruido). mp_fail era la
   única con llamante compilado.
10. Verificación: barrido repetido tras el arreglo, 0
    huecos en peanuts/gfx y en las 468 TU; harness cc
    -Wall -Wextra -Werror=implicit-function-declaration
    con la llamada exacta de nvn_present.c contra las dos
    copias del header, limpio. Manifiesto regenerado:
    3561 archivos/77 propios, únicos cambios las dos
    copias de nvn_dirty.h (pasan a propio, mismo hash);
    ci-repo regenerado y simulación en /tmp: reunir +
    --check OK, diff contra engine/ vacío.

Archivos exactos a subir (5, juntos):
1. engine/peanuts/gfx/nvn/nvn_dirty.h — nuevo propio
   (unión nxnative + mp_fail de Peanuts)
2. engine/apple/gfx/nvn/nvn_dirty.h — nuevo propio,
   idéntico al anterior
3. tools/motor-origenes.tsv — manifiesto regenerado
4. .gitignore — des-ignora los dos propios nuevos
5. audit/revision-4-pasadas.md — esta tanda

## Tanda 35 — Análisis 100 pasadas y arreglos (2026-12-27)

Orden de Sebastián: analizar 100 veces a fondo, buscar errores y
solucionarlos. Informe completo en audit/analisis-100-pasadas.md
(100 pasadas numeradas en 5 frentes, resumen ejecutivo, riesgos
ordenados, plan siguiente fase). Hallazgos que cambian el panorama:
motor compilado entero en la .a pero solo 186/490 fuentes en el
binario (dead-strip, peanuts_host_main ausente); reserva guest
>6 GiB en 56 perfiles (FC 27 7,0 GiB) que mataría el arranque;
kits inalcanzables sin confianza; arrastre táctil roto; persistencia
que podía perder todo el estado.

Arreglos aplicados sin subir aún: Swift 15 archivos (arrastre,
herencia menú rápido, entornoExtra, developer por juego, kits
copia+verificación+confianza, persistencia tolerante+.bak+.roto+
flush, [v65536], sala fantasma, Online veraz, amiibo, color usuario,
búsqueda ajustes, decimales es_ES, Info.plist 0.2.3/es, L3/R3,
registro motor compartido); puente estado veraz + env por ámbito +
log capado + sonda JIT/memoria; shim stats reales + tope OP_JUMP +
clamp BIND_TEX1 + hueco por tipo; plat QoS + sem_destroy;
dm_pad_letters TU única; guest_layout recorte alias iOS a 5,5 GiB
(pasa a propio) + etiqueta log en hle_svc.c (propio); DMSH_CHAIN
única la del backend (dmsh_chain.h peanuts pasa a propio); CI con
asserts/pipefail/concurrency/timeout/retention/sha256/versiones;
licencias GPL-3.0-or-later + MIT + NOTICE en ci-repo y bundle;
root_keys.toml en bundle; icono AppIcon 1024 creado.
Manifiesto regenerado 3561 archivos/79 propios, --check OK.
Sin arreglar priorizado: prueba en dispositivo + veredicto sonda,
arranque host, NativeAOT C#, packer en dispositivo, OP_WAIT,
pausa segundo plano. Nada subido en esta tanda.

## Tanda 36 — Solución total (2026-12-27)

Orden de Sebastián 19:06 CET: «soluciona todo, todo de todo» sobre el
informe de 100 pasadas. Cinco frentes integrados en el árbol fuente
(detalle audit/solucion-total.md y audit/solucion-total/01..05):
arranque host real (VentanaJuego DmRootVC, ArranqueHost, pausa foco,
vsync 120 por perfil), constructor en iPhone (ConstructorJuego C+Swift,
NativeAOT ios-arm64 + job CI separado), gráficos (OP_WAIT reales por
reordenado, arnés 27/27 ASan/UBSan; DrawTexture sin doble base; GL tex
real), superficie (botón sonda JIT en Ajustes→Ayuda, pnamiibo/pnforce
Mach-O, setup 5 pasos, temas Forms, toggles, .pnc zip v2, feed kits
con permiso), integración (inventario, strip medido, protocolo prueba).
Manifiesto 3569 archivos/89 propios --check OK; ci-repo 154 archivos
7,47 MiB; simulación /tmp reunir+check OK, diff engine vacío. Assert CI
símbolos sonda/constructor. Pendiente: primera CI de este árbol (Swift
y Apple sin compilar local; dead-strip ya no tira el motor), packer
CPython+backend, prueba y veredicto sonda en el iPhone de Sebastián.
Nada subido en esta tanda: subida la lanza el padre.

## Tanda 37 — Análisis predictivo solución total + CI #104 (2026-12-27)

Orden «Analízalo» 19:36 CET, cinco frentes en paralelo, detalle
audit/analisis-solucion-total.md. Swift: 7 arreglos (carrera doble
resume FeedKits, nonisolated(unsafe) VentanaJuego, Sendable ×5,
cadena TemaFormulario partida, sleep(for:) ×2). C/ObjC: nanosleep
sin <time.h> en ArranqueHost.c, firma real Py_InitializeFromConfig,
guarda C++ gpb_esperas.h. Enlace, hallazgo grande: extracción de
archivo tiraba 18 TU de tabla Mach-O (~920 entradas HLE/NVN,
retenidos 182/493) → -force_load libPeanutsMotor.a + raíces -u ×56;
indefinidos reales vka_frame/vka_vertex_hook y thr_name_of definidos
de verdad; duplicados fuertes cero. Workflow NativeAOT: sparse sin
dmsh_xlate_android daba tree-sha falso en silencio (crítico),
fallback digest mentía, obj/ compartido, sonda con variantes
excluyentes, minos sin fijar → AppleMinOSVersion 26.0 + asserts,
DynamicDependency Main, humo que ejecuta, always()/timeout 90.
project.yml: DEC-1 fijada en settings, apple/gpb en HSP, listas
nominales → glob; 493 fuentes --check verde. CI #104 durante el
análisis: ConstructorJuego.swift:217 @convention(c) con struct
Swift no representable → UnsafeRawPointer (único caso en el Swift);
dmsh-xlate-ios NETSDK1147 → dotnet workload restore antes de
publicar. Manifiesto 3569/89, ci-repo 156 archivos 7,49 MiB,
simulación reunir+check OK diff vacío. Nada subido: la subida
la lanza el padre tras la CI en curso.

## Tanda 38 — CI #106: dm_input.h y NativeAOT (2026-12-27)

Dos fallos, 10 análisis por fallo.

### Fallo 1: uint8_t desconocido en dm_input.h al compilar DmGamepad.m
1. Cadena real: DmGamepad.m incluye "dm_input.h" (misma carpeta:
   apple/front/dm_input.h, forwarder) -> ../host/dm_input.h (unión
   tanda 21) -> ../../peanuts/host/dm_input.h (upstream, con stdint).
   La unión usaba uint8_t/uint64_t/int32_t sin incluir stdint ella
   misma: dependía del include de Peanuts.
2. dm_pad_letters TU única (tanda 35) tocó la unión y dejó el
   header sin autosuficiencia declarada.
3. Arreglo: <stdint.h> propio en apple/host/dm_input.h y en el
   forwarder apple/front/dm_input.h, antes de cualquier forward.
4. Barrido headers propios (30 del manifiesto) compilados en
   solitario (cc -fsyntax-only, stubs TargetConditionals/Metal):
   25/30 OK; los 5 restantes solo caen por mach/mach.h (SDK Apple
   ausente en Linux), no por tipos.
5. apple/host/front.h: uint32_t de dm_web_opts dependía del
   front.h de Peanuts -> stdint propio.
6. apple/host/dm.h: stdint estaba tras el forward -> movido antes.
7. peanuts/host/hle.h: size_t/uint*_t dependían de dm.h ->
   stddef+stdint propios.
8. apple/gfx/nvn/nvn_rows.h: size_t sin stddef -> añadido.
9. apple/gfx/nvn/msl_image.h: size_t/uint64_t/strlen sin
   stddef/stdint/string -> añadidos. peanuts/gfx/nvn/nvn_obj.h:
   size_t vía string.h -> stddef propio.
10. Re-barrido tras arreglos: 25/30 OK (mismos 5 de mach/mach.h);
    front/dm_input.h y host/dm_input.h en solitario sin nada antes:
    OK. Sin SDK Apple aquí: la CI decide el resto.

### Fallo 2: dmsh-xlate-ios NETSDK1147 mobile-librarybuilder-net10
1. workload restore sobre nuestro csproj pasó (CI #104->#106) pero
   publicar seguía NETSDK1147 en proyectos Ryujinx referenciados.
2. Los csproj Ryujinx no piden NativeLib ni workload: son librerías
   net10.0 normales (verificado en upstream fijado).
3. Causa raíz: -p:NativeLib/-p:OutputType en dotnet publish son
   propiedades GLOBALES de MSBuild y se propagan a todo el grafo,
   incluidos los referenciados, que entonces intentan NativeLib y
   exigen mobile-librarybuilder-net10.
4. workload restore no cubre eso: restaura lo que pide el proyecto
   raíz evaluado sin esas propiedades globales de publish.
5. Arreglo raíz: forma por variable de entorno DMSH_NATIVE_LIB,
   leída solo por engine/traductor/dmsh_xlate_ios.csproj; los
   referenciados no la conocen. OutputType ya era Library en el
   csproj: fuera también de la línea de comandos.
6. Los tres publish (ios Static, ios Shared, osx Shared) sin
   ninguna propiedad global.
7. Cinturón y tirantes: dotnet workload install
   mobile-librarybuilder-net10 explícito antes del restore, el ID
   exacto que nombra NETSDK1147 (documentación Microsoft: install
   <workload ID>), por si el proyecto raíz sí lo necesita al
   publicar NativeLib en iOS.
8. Espejo audit/solucion-total/nativeaot-ci.yml actualizado igual
   para que nadie copie la forma rota.
9. csproj: NativeLib por defecto Static si no hay variable; la
   sonda y el humo osx no cambian de forma ni de salida.
10. Sin dotnet local para probar publish: la CI macos-26 decide.
    Si NETSDK1147 volviera ya solo en el proyecto raíz, el install
    explícito lo cubre; si volviera en referenciados, sería otra
    propiedad global (revisar -r: RuntimeIdentifier sí debe
    propagarse, es lo normal en publish).

Manifiesto regenerado 3569 archivos/89 propios, --check OK;
ci-repo 156 archivos 7,49 MiB; simulación /tmp reunir+check OK,
diff engine vacío. Nada subido: la subida la lanza el padre
(workflow va por navegador, sin permiso Workflows en el conector).

## Tanda 39 — CI #108: 5 indefinidos y sonda NativeAOT (2026-12-27)

Job dmsh-xlate-ios VERDE (NativeAOT ios-arm64 estático+compartido,
Mach-O iOS 26.0, humo OK). Job build: enlace final, 5 indefinidos.
Log real verificado (build.log, 1 línea error:, la del ld):
_Py_InitializeFromConfig y _dmsh_xlate_main desde
pn_constructor_capacidades (ConstructorJuego.o), _nxhost_env_str
desde g_host (hle_mod.o), _vka_env_gen y _vka_env_str desde probe.o.

### 10 análisis
1. Los 5 ya estaban declarados __attribute__((weak)): la intención
   upstream/propia era «opcional, NULL si ausente». No eran
   referencias fuertes olvidadas.
2. Causa raíz Mach-O: weak en declaración externa NO crea
   referencia débil en Darwin; ld64 lo trata como indefinido
   fuerte. La forma Darwin es weak_import. En ELF weak basta, por
   eso Android/Linux nunca lo pisaron.
3. nximport_keys (misma declaración) no salió: está definido
   (import/nx_nca.c) y enlazado.
4. vka_env_gen/vka_env_str/nxhost_env_str los define upstream en
   vk_android/vka_ctl.c (control en vivo del replay Vulkan), TU no
   compilada en iOS. Sin definición, probe/hle_mod quedaban
   colgando al retenerlos force_load (tanda 37).
5. La tabla de switches (vka_ctlenv.h) es portable y sin Vulkan:
   definición real en front_adaptador.m con su semántica (64
   switches, clave<64, valor<256, «env KEY=» limpia y lee como no
   puesto, override antes que entorno, gen desde 1 y +1 por línea
   aplicada). dm_gfx_ctl_env ya existía vía setenv: ahora alimenta
   la tabla y sube la generación; setenv se mantiene para lectores
   getenv (desviación declarada, como aplicar al instante en vez
   de en el límite de frame: no hay hook vka_ctl_sub en Metal).
   nxhost_env_changed también definido (vka_ctl.c).
6. Con definición real, probe devtools/DRS y el env_str de mods
   funcionan de verdad: hay control en vivo de switches en iOS.
7. ConstructorJuego.c: PN_DEBIL = weak_import en Apple, weak en
   ELF, para nximport_keys/dmsh_xlate_main/Py_InitializeFromConfig.
   Capacidades sigue diciendo la verdad (NULL = ausente) hasta
   enlazar traductor NativeAOT y CPython.
8. Barrido latente del mismo patrón (weak sin definición en las
   493 fuentes): nxhost_fps (probe.c), nxhost_overlay_set/state
   (peanuts_graph.c), vka_pso_watch/learn (peanuts_shaderwatch.c)
   -> weak_import en Apple. vka_swap_rb vive en el hle_movie.c de
   Peanuts, no compilado (entra el Apple): sin tocar. Definirlos
   en el adaptador habría cambiado la detección de ausencia
   (los llamantes comprueban NULL): weak_import es lo exacto.
9. Sonda NativeAOT: test -f duro sobre bootstrapperdll.o abortaba
   antes del resumen (el pack ios-arm64 10.0.16 no lo trae con
   ese nombre). Ahora descubre .o suelto (dll preferido) o
   archivo bootstrapper con -force_load; sin ninguno, resumen
   FALLO y salida limpia. Espejo nativeaot-ci.yml igual.
10. Verificación local: ConstructorJuego.c compila, nm muestra los
    3 símbolos w; lógica de tabla probada en Linux (entorno,
    override, limpieza, gen 1->4); shaderwatch sintaxis OK; YAML
    válido. Sin SDK Apple aquí: weak_import y el enlace final los
    decide la CI macos-26.

Manifiesto regenerado 3569 archivos/92 propios (probe.c,
peanuts_graph.c y peanuts_shaderwatch.c pasan a propio por el
weak_import); ci-repo regenerado; simulación reunir+check en el
informe de la tanda. Nada subido: la subida la lanza el padre
(workflow va por navegador, sin permiso Workflows en el conector).

## Tanda 40 — CI #110: weak_import no bastaba, par -Wl,-U (2026-12-27)

Job dmsh-xlate-ios VERDE entero (sonda de enlace estático incluida).
Job build: enlace final, 2 indefinidos. Log real verificado
(build.log descargado, exactamente 1 línea error:, la del ld):
_Py_InitializeFromConfig y _dmsh_xlate_main desde
pn_constructor_capacidades (libPeanutsMotor.a[4](ConstructorJuego.o)).
Desaparecieron _nxhost_env_str/_vka_env_gen/_vka_env_str de la #108
(definición real de la tanda 39). Sin warnings de
weak_reference_mismatches ni declaración previa fuerte: el
ConstructorJuego.c compilado es el de la tanda 39 (PN_DEBIL =
weak_import en Apple, -target arm64-apple-ios26.0 en la línea de
compilación del log).

### 10 análisis
1. weak_import NO es «NULL si nadie lo define». Cubre «la dylib
   enlazada no trae el símbolo en esta versión del sistema»: bind
   débil que dyld deja a 0 si falta en su librería. Si el símbolo
   no está en NINGUNA librería enlazada, con two-level namespace
   ld64 no sabe de qué dylib vendría y -undefined error (default)
   tumba el enlace igual que una referencia fuerte. La tanda 39
   corrigió weak -> weak_import y se quedó a mitad de camino.
2. nximport_keys (misma declaración, mismo PN_DEBIL) no salió en
   la #108 ni en la #110 porque está definido (import/nx_nca.c):
   no era que weak_import funcionara para él, era que no hacía
   falta.
3. Los otros weak_import sin definición (nxhost_fps en probe.c,
   nxhost_overlay_set/state en peanuts_graph.c,
   vka_pso_watch/learn en peanuts_shaderwatch.c) tampoco salieron:
   sus átomos referentes no están vivos en el enlace de hoy
   (dead-strip), no porque weak_import los salvara. En cuanto un
   llamante los retenga (overlay/fps/pso cableados), serían el
   mismo fallo de la #110. Latentes reales.
4. Barrido completo: weak_import solo existe en ConstructorJuego.c,
   probe.c, peanuts_graph.c y peanuts_shaderwatch.c (front_adaptador.m
   solo lo menciona en un comentario). Los weak a secas restantes o
   tienen definición en el árbol enlazado (pn_audio_follow,
   dm_audren_dump, dm_bigstack_guest_ctx, nxhost_fps_limit_get,
   vka_env_* desde la tanda 39...) o sus referentes están muertos
   hoy (vka_panel_tick, vka_swap_rb del hle_movie.c de Peanuts no
   compilado, nvn_dirty_hold/unhold...): si estuvieran vivos, la
   #110 los habría listado junto a los 2. No se tocan: convertir
   decenas de archivos upstream a propio por símbolos muertos es
   ruido; el patrón a aplicar cuando uno despierte es el de aquí.
5. Arreglo elegido: weak_import + -Wl,-U,_simbolo por símbolo en
   OTHER_LDFLAGS. -U es dynamic lookup acotado a ese símbolo (sin
   abrir -undefined dynamic_lookup a todo el enlace, que escondería
   indefinidos de verdad): ld64 lo deja sin definir, dyld lo busca
   en las imágenes cargadas y el bind débil de weak_import lo deja
   a NULL si no aparece. Los llamantes ya comprueban NULL.
6. Verdad futura preservada: en cuanto la pieza se enlace de
   verdad (dmsh_xlate.a NativeAOT estático, CPython XCFramework,
   host con overlay/fps/pso), la definición gana, la dirección deja
   de ser NULL y capacidades dice presente sin tocar código; el -U
   sobra sin estorbar.
7. Descartado dlsym(RTLD_DEFAULT) para capacidades: sin referencia
   de enlace, sí, pero la verdad pasaría a depender de que el
   símbolo futuro quede exportado en la trie dinámica
   (-fvisibility=hidden en PeanutsMotor; NativeAOT/CPython
   exportan por defecto, pero es una condición más que puede
   fallar en silencio y decir «ausente» estando presente). La
   referencia directa con -U no tiene ese modo de fallo.
8. Descartado definir stubs débiles: la dirección nunca sería NULL
   y capacidades mentiría presente; distinguir stub de real por
   comparación de direcciones es frágil con archivos estáticos
   (la definición fuerte puede no extraerse si el débil ya
   satisface). Descartado -undefined dynamic_lookup global:
   escondería el próximo indefinido real.
9. Cambios: tools/generar_proyecto_motor.py genera los 7
   -Wl,-U (dmsh_xlate_main, Py_InitializeFromConfig, nxhost_fps,
   nxhost_overlay_set, nxhost_overlay_state, vka_pso_watch,
   vka_pso_watch_learn) con el porqué en comentario; ios/project.yml
   regenerado (diff: solo la línea OTHER_LDFLAGS); comentarios
   corregidos en ConstructorJuego.c, probe.c, peanuts_graph.c y
   peanuts_shaderwatch.c para que nadie quite el par creyendo que
   weak_import basta. Sin cambios de comportamiento.
10. Verificación local: ConstructorJuego.c compila en Linux
    (-Wall -Wextra), nm muestra los 3 símbolos w; project.yml
    regenerado y --check OK, YAML válido, los 7 -Wl,-U presentes;
    manifiesto y ci-repo regenerados y simulación reunir+check
    (abajo). Sin SDK Apple aquí: el enlace final lo decide la
    próxima CI macos-26; si -U no resolviera, el siguiente paso
    sería dlsym, no otro atributo.

Nada subido: la subida la lanza el padre (sin workflow en esta
tanda: ios.yml no cambia).
Verificación de cierre: manifiesto 3569 archivos/92 propios (diff:
solo los 4 hashes de los comentarios corregidos); ci-repo
regenerado 159 archivos, 7,57 MiB; simulación desde ci-repo:
reunir 3477 de upstream + 92 propios verificados, --check OK,
diff -qr contra engine/ vacío.

## Tanda 41 — «Corrige todo» + «Analiza y todo» (2026-12-27 20:52 CET)

Informe completo: audit/corrige-todo.md; detalle por frente en
audit/corrige-todo/01..05-*.md, cada uno analizado contra el original
0.2.3-1 antes de corregir. Nada subido (CI tanda 40 en curso manda
sobre el árbol anterior).

1. Packer: backend C 6 etapas + pack_ios.py + tools.zip reales;
   CPython 3.14.6/capstone/lz4/zbic cableados en CI con asserts;
   build needs dmsh-xlate-ios, enlace NativeAOT+Python+motor.
2. Sparse: coherencia vm_remap+shadow por run real (83/0 ASan/UBSan
   20/20); shim mdi/exec_rest/sub_index/tex_write_region reales
   (24/0 y 20/0).
3. DM_*: ajustes amables llegan al motor, 209/662 honradas medidas,
   453 sin efecto declaradas en pantalla; en vivo real. Overlay sobre
   DmRootVC con fps/frametime reales y pausa suspend_apply.
4. Documents packs/saves visibles + migración; BGTask feed con
   permiso; RetroArch/ARMSX2 implementados, skins .pnc declaradas;
   barrido superficie fila a fila, Online corregido.
5. amiibo DB 932 offline + .bin real; Mii CharInfo/import reales,
   render 3D declarado; Get mods/mod kits firmados con permiso;
   layouts; companion validado+instalado (módulo Android declarado);
   Local Bonjour real con protocolo exacto.
6. Integración: ajustesGlobales, DM_MII_DB/DM_COOP*, PN_AMIIBO
   tri-estado, raíces amiibo, AreaCompanion, workflow doble.
Verificación: manifiesto 3571/97 --check OK; ci-repo 185 archivos
8,23 MiB; simulación reunir+--check+diff vacío; harnesses locales
verdes. Swift/Metal/enlace completo los decide la próxima CI;
dispositivo sigue pendiente (LiveContainer + sonda + build real).
