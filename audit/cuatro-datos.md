# Auditoría datos — pasadas 41-60 (de 400)

Frente: partidas/mods/trucos/amiibo/Mii/companion/Local/usuarios.
Paridad: original v0.2.3-1 (`upstream/peanuts-native`). Leídas
`audit/analisis-100-paridad.md` y `audit/100p-41-60.md`; no se repiten
sus hallazgos. Segunda vuelta de Claude incorporada: saves con rutas
absolutas/no atómicos (41, 42, 45, 57) y memoria en LiveContainer
(43, 47, 55, 57, 59). No se tocó UI general, packer ni motor gráfico.
Swift no compilado en la VM: deciden CI y prueba en LiveContainer.
No se regeneró `ci-repo` ni se subió nada a GitHub.

## 41. Partidas: rutas persistidas/absolutas y traversal
Hallazgo: `borrarCopia` aceptaba por prefijo léxico rutas con `../`
dentro de `importadas/` y borraba fuera; el bookmark de una copia se
aceptaba aunque resolviera en otro contenedor (ruta absoluta de un
LiveContainer anterior); `juegoID`/`usuarioID`/`nombreArchivo` guardados
entraban en rutas sin validar.
Corrección: `componenteSeguro` y validación de componentes, borrado por
ruta estandarizada contenida, bookmark solo dentro de `RutasJuego.visible`.
`ios/PeanutsIOS/PartidasMods.swift:246`, `:255`, `:623`.

## 42. Partidas: copias no atómicas
Hallazgo: importar, copiar seguridad de la viva y copiar a otro usuario
escribían directo al nombre bueno; un corte dejaba copia incompleta
con nombre válido.
Corrección: `copiarAtomico` a `.parcial-<UUID>` en la misma carpeta y
renombrado al completar; aplicado a las tres rutas.
`ios/PeanutsIOS/PartidasMods.swift:465`, `:119`, `:1068`.

## 43. Partidas: memoria al validar/restaurar zip en LiveContainer
Hallazgo: validar una importada cargaba y descomprimía zips de hasta
4 GiB (`Data` + `ZipPnc.leer`); restaurar hacía lo mismo.
Corrección: `zipConArchivos` valida leyendo solo cola/EOCD y directorio
central con `FileHandle` y topes; restauración rechaza zips >512 MiB
con motivo y vía carpeta descomprimida.
`ios/PeanutsIOS/PartidasMods.swift:373`, `:362`.
Pendiente: `ZipPnc.leer` sigue cargando zip + copia + entradas en
memoria (frente packer); no hay descompresión en streaming.

## 44. Restaurar vacío, layout y conflictos en zip
Hallazgo: una carpeta envoltorio vacía sustituía la viva diciendo
«restaurada»; `Main`/`DEVICE`/`Save` no se reconocían; zip con
homónimos por mayúsculas/Unicode o conflicto archivo/carpeta se
extraía pisándose.
Corrección: `tieneArchivosReales` por parte, layout sin distinguir
mayúsculas, duplicados canónicos y conflicto `a`/`a/b` rechazados.
`ios/PeanutsIOS/PartidasMods.swift:286`, `:752`.

## 45. Migración de saves (`RutasJuego.prepararSaves`)
Hallazgo: `otrosUsuarios` no se usaba (se copiaban usuarios e
`importadas/` dentro de la partida); crear la carpeta destino marcaba
la migración hecha aunque cada copia fallara en silencio; se copiaba
un device por usuario a `<destino>_device` que nadie lee.
Corrección: exclusiones aplicadas, marca `<destino>.migracion-ok` solo
al completar con reintento de lo que falte, copia por hijo a parcial +
renombrado, device común único.
`ios/PeanutsIOS/VentanaJuego.swift:101`, `:114`.

## 46. Staging de mods: firma/caché/manifiesto
Hallazgo: firma solo por nº archivos/bytes/fecha (renombrar o
intercambiar igual tamaño dejaba staging viejo); caché no comprobaba
el staging real; marcas código/trucos/DLC se cerraban tras guardar la
firma y la caché las olvidaba; dos entradas al mismo destino se
pisaban; paquete base+DLC saltaba el romfs base.
Corrección: firma SHA-256 de líneas `ruta|tamaño|fecha`, manifiesto
`zona/ruta|bytes` en `.peanuts-firma` con igualdad exacta al usar
caché, destinos duplicados rechazados, marcas antes de la firma,
`soloDLC`.
`ios/PeanutsIOS/PartidasMods.swift:1243`, `:1310`, `:1431`.

## 47. Disposición de mods, kits, versiones y descargas
Hallazgo: Atmosphère/Ryujinx/Yuzu elegían el primer título/mod con
varios candidatos; archivos SD fuera del envoltorio Yuzu se perdían;
`compararVersiones` valía `1.0-beta`=`1.0` y `2a`=0; `cubre` aceptaba
cambiar SHA con la misma versión o quitar mods; `actualizar()`
devolvía éxito sin guardar; descarga de kit cargaba todo en memoria.
Corrección: base manda sobre DLC/otro juego, exactamente un mod/
envoltorio o `nil`, SD registrado, comparación como
`CompanionFile.compareVersions`, `cubre` con mismo SHA y sin perder
mods, error si no guarda, descarga a archivo con tope previo.
`ios/PeanutsIOS/ModKits.swift:740`, `:258`, `:241`, `:390`.

## 48. Emisión de entorno de mods y estados falsos
Hallazgo: IDs activados duplicados metían el mod dos veces en el
overlay; el estado decía «emitido» aunque hubiera línea manual o el
juego no estuviera en biblioteca.
Corrección: deduplicación previa, `emitir` devuelve `Bool` y el estado
solo dice emitido si se emitió; sin biblioteca se declara escenificado
pero no aplicado.
`ios/PeanutsIOS/PartidasMods.swift:1550`.

## 49. Parser/importación de trucos
Hallazgo: etiquetas sin código no ocupaban nombre para el sufijo `#2`
(original sí); reimportar cambiando `[normal]`↔`{master}` contaba
«ya estaba» y el master nunca entraba; cabeceras con controles/largas;
`buildTrucos` ignoraba `mod_build`.
Corrección: paridad con `Cheats.parse`, actualización de master y
`activado`, cabecera saneada con tope 127, primera fila
`build`/`mod_build`.
`ios/PeanutsIOS/PartidasMods.swift` (parser de trucos y `buildTrucos`).

## 50. Archivo fusionado de trucos
Hallazgo: clave con controles/`[]{}` o duplicada solo por mayúsculas
compartía interruptor en silencio; `.enabled` de otro build
resucitaba.
Corrección: clave saneada (sin controles ni `[]{}`, ≤127),
deduplicación sin mayúsculas, borrado de `.txt`/`.enabled` de otros
builds como `Cheats.merge`, exportación saneada igual.
`ios/PeanutsIOS/PartidasMods.swift` (fusión de trucos).

## 51. Migración de usuarios/datos guardados y fotos
Hallazgo: nombres con controles que no fueran `\n`/`\t`, color no
validado, `usuarioPorJuego`/`amiiboPorJuego` a IDs inexistentes, Mii
con `createID` repetido por mayúsculas, altura/complexión fuera de
rango o no finitas, IDs amiibo sin normalizar; foto con ID `../`
salía de `fotos-usuarios`.
Corrección: limpieza y filtrado tras decodificar (sobre el
`decodeTolerante`/`sinDuplicados`/topes de otro frente, sin pisarlos),
validación de ID antes de guardar/borrar foto.
`ios/PeanutsIOS/ModelosSuperficie.swift:225`, `:560`;
`ios/PeanutsIOS/UsuariosMii.swift`; `ios/PeanutsIOS/Amiibo.swift`.

## 52. Mii CharInfo/base del motor
Hallazgo: nombre partía pares sustitutos UTF-16; `createID` inválido
inyectaba en `miis.tsv` y salía a cero en CharInfo; altura/complexión
no finitas convertían a `Int`; campos ausentes tomaban el mínimo;
vista previa no distinguía gafas ni barba/bigote; zip aceptaba
`fakemiidatabase.dat` y bases enormes/ambiguas; `guardarBase`
presentaba la base vieja como nueva si fallaba escribir;
`comprobarPiezas` cargaba archivos de >64 MiB para la magia.
Corrección: nombre ≤10 caracteres y ≤10 unidades UTF-16, `createID`
32 hex o nuevo y en minúsculas, rangos finitos, defecto de consola,
vista previa por `glasses_type`/`beard_type`/`mustache_type`, basename
exacto con tope 1 MiB y preferencia `8000000000000030`, deduplicación
y cuenta real en cabecera, error si no escribe, magia por cabecera.
`ios/PeanutsIOS/MiiCharInfo.swift:97`, `:157`, `:275`.

## 53. Editor Mii: vista previa frente a CharInfo
Hallazgo: selectores de gafas/barba no escribían valores distintos ni
separaban bigote de barba; selectores de estilo solo dibujaban sin
decirlo.
Corrección: gafas 0/1/2/3, bigote `mustache_type=1`+`beard_type=0`,
barba 1/2 limpiando bigote, texto que declara que pelo/ojos/boca/
cejas/nariz solo dibujan y su campo real es el stepper CharInfo (sin
inventar equivalencia que upstream no da).
`ios/PeanutsIOS/UsuariosMii.swift:742`.

## 54. Amiibo: descripción, claves y áreas
Hallazgo: `titleID`/`miiHex` sin validar en la descripción; ID/UID sin
normalizar (carpeta propia distinta por mayúsculas); áreas duplicadas
por mayúsculas emitían dos líneas `area=`.
Corrección: `titleID` 16 hex si viene, `miiHex` 176 hex, ID/UID y
access/hex de área en minúsculas, deduplicación de áreas.
(El índice `W` negativo de la tabla ya lo había corregido otro frente.)
`ios/PeanutsIOS/AmiiboBase.swift:253`, `:271`.

## 55. Amiibo: colección, foto y memoria
Hallazgo: duplicado ID+UID y marca «Tuyo» sensibles a mayúsculas;
borrar un registro borraba la carpeta compartida con otro igual; foto
aceptaba caché corrupta como imagen, marcas con fecha futura
bloqueaban para siempre y la descarga cargaba hasta 4 MiB sin tope
previo.
Corrección: comparaciones en minúsculas, no borrar carpeta si queda
otro registro, firma PNG en caché y descarga, caché corrupta borrada
y reintentada, marcas futuras ignoradas, descarga a archivo con tope
antes de cargar.
`ios/PeanutsIOS/Amiibo.swift:236`, `:260`, `:433`;
`ios/PeanutsIOS/AmiiboBase.swift:414`, `:423`.

## 56. Companion: lectura del paquete
Hallazgo: campos por regex (primera clave en cualquier objeto/cadena,
no la que lee el runtime); `min_runtime` negativo/decimal/cadena
valía 0 y saltaba la puerta; bloque `android-arm64-v8a` incompleto
marcaba módulo sin verificar huella; ruta del módulo con `../`;
duplicados en zip solo exactos; `title_id` del manifiesto fuera de
los primeros 4 KiB no lo ve el runtime.
Corrección: JSON real para package/manifiesto, `min_runtime` entero
estricto o dañado, bloque incompleto rechazado, ruta contenida en
`dualscreen/` con SHA 64 hex, duplicados por mayúsculas/Unicode/
barra invertida, title del manifiesto exigido en la cabeza.
`ios/PeanutsIOS/CompanionRuntime.swift:118`, `:177`, `:197`, `:248`.

## 57. Companion: instalar/quitar/archivo de versiones
Hallazgo: `versionVieja` sin validar nombraba carpeta en
`.peanuts-versions/` (`../../x` borraba fuera al archivar);
`installed.json` por interpolación (origen con comillas inyectaba
JSON); intercambio activo↔`.old` interrumpido dejaba «sin companion»
aunque hubiera `.old` reparable; `descargar` no validaba
title/paquete/versión y cargaba 256 MiB en memoria.
Corrección: versión archivada validada o «anterior», marca con
`JSONSerialization`, reparación del `.old` al consultar instalado,
entrada de catálogo validada (https github.com) y descarga a archivo
con tope previo.
`ios/PeanutsIOS/CompanionRuntime.swift:486` y funciones
`instalar`/`instaladoEnDisco`/`descargar`.
Pendiente: instalar sigue descomprimiendo dos veces en memoria
(`leer` + extracción); sin streaming del frente packer.

## 58. Local: TXT y compatibilidad
Hallazgo: `codificarTXT` anunciaba `c=9/8` que su propio decodificador
rechaza; decodificar otra versión devolvía nombre sin limpiar;
versión negativa/enorme aceptada; hex de build/mods solo en
minúsculas (original acepta mayúsculas); `c` no exigido en v1;
pantalla Local solo miraba `build`, no `mod_build`.
Corrección: cuenta recortada y máximo 1...8 o `-`, nombre limpio
≤32 bytes en cualquier versión, versión 1...9999 en dígitos, hex sin
mayúsculas normalizado a minúsculas, `c` obligatorio en v1, build de
pantalla como `RoomCompat.mainBuild`.
`ios/PeanutsIOS/LocalRed.swift:55`, `:111`; `ios/PeanutsIOS/Local.swift:98`.

## 59. Local: huella, build, caché y memoria
Hallazgo: `huellaActual` rehasheaba el romfs escenificado en cada
acceso/render y por sala; rutas ganadas sensibles a mayúsculas/Unicode;
`juegoID`/`mod.id` sin validar en la ruta; clave de trucos con
tabuladores rompía la línea canónica; líneas repetidas; `readData`
podía lanzar excepción Objective-C.
Corrección: caché de hashes ruta+tamaño+fecha como
`ModsFingerprint.Hashes` (escritura atómica), ganadas canónicas,
componentes validados, clave saneada y líneas deduplicadas, lectura
con error controlado.
`ios/PeanutsIOS/LocalRed.swift:517` y `huellaActual`/`lineasTrucos`.
Sin hallazgo: SD fuera de la huella es paridad (original tampoco la
incluye). Declarado: AOC/código/variante no se aplican en arranque iOS,
así que frente a Android da «otros mods», no falso compatible.

## 60. Local: unión armada, Bonjour y estados falsos
Hallazgo: caducidad guardada `inf`/muy futura armaba unión eterna;
`pasarAnfitriones` aceptaba dirección con tabulador/salto (anfitriones
falsos al motor); `lineasEntorno` emitía `join::puerto` sin endpoint
y ID/huella con saltos inyectaban líneas; el propio anuncio se
descubría como sala cercana tras parar el anuncio; TXT que pasaba a
inválido dejaba la sala vieja como compatible; salas obsoletas al
parar la búsqueda.
Corrección: caducidad finita ≤ ahora+120 s (+5 de margen), IPv4 y
puerto validados, entorno solo con ID/huella válidos y endpoint en
`unirse`, exclusión del propio servicio por nombre, retirada de sala
con TXT inválido y limpieza al parar búsqueda.
`ios/PeanutsIOS/LocalRed.swift` (`unionArmada`, `lineasEntorno`,
`pasarAnfitriones`, `RedLocalBonjour`).
Declarado: cuenta/máximo/puerto del anuncio se fijan al crear la sala;
sin reanuncio periódico desde `salaDelMotor` pueden quedar viejos.

## Pendientes declarados
- Primer usuario iOS sin el UID fijo del motor
  `78626c000000000153574e4154495645` (de auditoría previa; arreglo
  coordinado `VentanaJuego`/`RutasJuego`/migración, no tocado aquí).
- `ZipPnc.leer` en memoria: restauración de partidas >512 MiB y doble
  descompresión companion quedan limitadas/declaradas (frente packer).
- Anuncio Local sin actualización periódica de cuenta/puerto.
- CI y prueba en iPhone/LiveContainer: Swift no compilado en la VM.
