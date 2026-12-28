# Auditoría UI/Swift — pasadas 1–20 (de 400)

Orden de Sebastián: «Osea 400 pasadas». Este frente: pasadas **1–20**,
foco UI/Swift, solo `ios/PeanutsIOS/*.swift`. Port idéntico a Peanuts
Native Android v0.2.3-1, UI en español, prueba en LiveContainer.
Leídas y no repetidas: `paridad-original.md`, `paridad-original-2.md`,
`analisis-100-paridad.md`, `100p-01-20.md`, `100p-41-60.md`. Solo
hallazgos nuevos: botones muertos, estados falsos, defaults, inglés
visible, crashes Swift y persistencia. **No** se regeneró `ci-repo`
ni se subió nada a GitHub. Otros frentes editaban el mismo árbol a la
vez; las líneas citadas son las del momento de escribir esto y pueden
desplazarse.

## Pasada 1 — Force unwrap / `try!` / `fatalError`

- Hallazgo: dos force unwrap reales. `Amiibo.swift:322` `juegoID!` al
  calcular `asignadoAqui` → `juegoID.map { … } ?? false`.
  `ImportarMandos.swift:185` `mejor!.tomados` →
  `tomados > (mejor?.tomados ?? -1)`.
- Evidencia: sin `try!`; el único `fatalError` es el
  `required init?(coder:)` de `ControlesTactiles.swift` (sin
  storyboard, patrón estándar). Los 28 `Button(...) {}` son
  cancelaciones de alertas/diálogos, no botones muertos.

## Pasada 2 — Índices en el parser amiibo

- `AmiiboBase.swift:75`: fila `W` exige `0 ≤ n ≤ 100_000` (antes un
  índice negativo crasheaba en `palabras[n]` y uno enorme colgaba
  rellenando el array).
- `AmiiboBase.swift:80`: fila `U` exige `w ≥ 0`.
- `AmiiboBase.swift:138`: `usosEn` exige `0 ≤ w < palabras.count`
  (antes solo el límite superior).

## Pasada 3 — Conversiones numéricas y JSON del constructor

- `ConstructorJuego.swift:197`: `necesarios` del puente C debe ser
  `1…1 MiB`; antes un tamaño absurdo intentaba reservar memoria
  enorme para un JSON de estado.
- Porcentaje limitado a `0…100`, `enCola ≥ 0`, `capacidades` con
  `UInt32(clamping:)` (`ConstructorJuego.swift:221`; antes
  `UInt32(negativo)` crasheaba). Números leídos como `NSNumber`: un
  `45.5` ya no se lee como 0.
- Etapas con clave vacía o duplicada se descartan conservando la
  primera (rompían la identidad del `ForEach`, `Etapa.id == clave`).

## Pasada 4 — Concurrencia y puerto Local

- Evidencia: `Tienda`, `ConstructorJuego`, `RedLocalBonjour` y
  `TiempoJugado` están `@MainActor`; el `CADisplayLink` de
  `MedidorFotogramas` va a `.main`; las cachés de `AmiiboBase` solo
  se tocan desde vistas.
- Hallazgo: `LocalRed.swift:101` el TXT ya no anuncia un puerto fuera
  de `1…65535` (usa 47600) y `anunciar` valida el rango antes de
  `Int32(puerto)` (un puerto del motor > `Int32.max` crasheaba).

## Pasada 5 — Persistencia que no finge

- `PeanutsIOSApp.swift:365` `avisarGuardadoFallido()`: si
  `escribirEstado()` falla (URL/encode/write) se avisa una vez, sin
  pisar un aviso existente, de que ajustes/biblioteca pueden no estar
  al reabrir; se rearma tras guardar bien. Antes se tragaba en
  silencio.
- `guardarCaratulaPropia` (:457), `guardarFotoUsuario` (:532) y
  `guardarFotoFondoEditor` (:558) devuelven `Bool` verificado byte a
  byte; los llamadores (UsuariosMii, Amiibo, PaginaJuego,
  ControlesTactiles) ya no marcan la foto como guardada si no lo
  está, y avisan.
- Foto de usuario: nombre `b64-<id en base64 seguro>.img` (:521),
  como carátulas. Antes el id iba tal cual a la ruta y un id guardado
  con `../` escribía fuera de `fotos-usuarios`. Se siguen leyendo los
  nombres viejos y `fondo-editor` queda fuera de las fotos de usuario.

## Pasada 6 — Decode tolerante, pickers y rangos guardados

- Hallazgo grande: `decodeIfPresent` **lanza** si el tipo cambió o un
  enum trae un raw desconocido; un solo valor viejo tumbaba todo
  `EstadoGuardado` a la copia `.bak` o a cero.
  `Modelos.swift:9` `decodeTolerante` (237 sitios en Modelos,
  ModelosSuperficie y PeanutsIOSApp): lo ilegible lee como ausente y
  manda el default.
- `ArchivoJuego` con decoder propio: tipo desconocido →
  `.desconocido` (se lista como tal, no se finge base al construir).
  `JuegoCatalogo` tolerante: sin `versiones` no tumba el catálogo.
- Strings de picker validados al decodificar con `opcionValida`
  (`Modelos.swift:36`): idioma de consola, superposición, rotación,
  juego sin companion, vista de inicio, tema personalizado
  (fondo/acento/color), lugar y tamaño de avisos, última pestaña en
  juego, forma/posición de pantalla, tamaño/texto de menú, cómo abre
  el menú y relación de aspecto por juego. Antes un valor desconocido
  dejaba el picker en blanco y viajaba crudo al motor.
- Disposición táctil con clamp a los rangos del editor (x/y, escala,
  opacidad, color; opacidad global, vibración, espaciado,
  desplazamiento, aspecto, fondo, ocultar tras 0/3/5/10). Clave:
  `sensibilidadDeslizar` 0,25–2 — una sensibilidad enorme importada
  daba un eje NaN en modo cámara y `Int32(NaN)` crasheaba al publicar.
- Mii: altura/complexión 0–1; copia de partida: tamaño ≥ 0.

## Pasada 7 — Botones muertos: panel companion

- Hallazgo: el botón de borde del panel se mostraba si el juego tenía
  `panelCompanion`, pero el panel solo se dibuja si además el global
  «Panel en el juego» está encendido. Con el global apagado era un
  botón muerto y, en el juego real, `panelAbierto = true` escondía el
  mando táctil (`activo = !panelAbierto`) sin panel visible.
- Corrección en `EnJuego.swift` (vista previa y juego real): botón
  solo si `panelCompanion && panelEnJuego`; apagar el global con el
  panel abierto lo cierra (`onChange`); la tarea de frame de la vista
  previa depende del panel realmente visible y no presenta nada al
  runtime si no se dibuja.
- Sin hallazgo nuevo: «Comprobar actualizaciones» e «Importar pack…»
  ya declaran sin efecto; «Autoprueba de gráficos» declara que no
  finge resultado.

## Pasada 8 — Estados falsos / notas que ya no son verdad

- AjustesGlobales: la nota de Pantallas decía que el tamaño del panel
  «sobre el juego real aún no aplica»; falso, `EnJuego.swift` usa
  `panelTamano` en el panel real. Nota corregida, y el comentario de
  `PanelCompanionSuperficie` en ModelosSuperficie igual.
- AjustesGlobales: «Pestaña de mods — ya manda en la vista previa» se
  quedaba corto; manda también en el menú real. Corregido.
- EnJuego: comentario «el panel companion sigue en la vista previa»
  corregido (existe `PanelCompanionRealView`).
- Estado falso Local: la pestaña Jugadores aparecía con un
  `rol == "unirse"` guardado de otra sesión aunque la unión armada
  hubiera caducado (2 min, por título). Ahora exige vigencia real
  (`LocalRed.hayUnionArmada`, `LocalRed.swift:656`, solo lectura;
  `EnJuego.swift:980`).

## Pasada 9 — Inglés visible residual

Corregido a los términos que la propia app ya usa (claves internas
`DM_*`, `{master}`, `esMaster`, `nxhost_*` intactos):

- «Overlay» → «Superposición» (picker e índice de búsqueda de
  AjustesGlobales, nota DM_OVERLAY de Interruptores, enlace de vista
  previa de PaginaJuego, «no se emite overlay» de PartidasMods,
  «el overlay se lee» de EnJuego).
- «Home»/«Capture» → «Inicio»/«Captura» (interruptores del editor y
  su nota; `nombreVisible` ya decía Inicio/Captura).
- «Master/master» visible → «Principal/principales» (PartidasMods y
  EnJuego; la marca interna `{master}` no se toca, el texto de ayuda
  ahora dice `{Nombre} principales`).
- «Aspecto (skin)» → «Aspecto»; «skin de imágenes» → «aspecto con
  imágenes»; «overlay de RetroArch» → «capa de RetroArch».
- «host» visible → «motor» (QoS→prioridad del motor, salida limpia,
  PaginaJuego); «launcher» → «la app»; «frametime» → «tiempo por
  fotograma»; «preset» → «ajuste»; «guest» → «del juego»; «stub» →
  «sin lector»/«está vacía»; «online» → «en línea»; «1% low» →
  «1 % más bajo»; «SoC» → «procesador».
- «companion» se mantiene como término de producto de toda la app
  (el área es «Pantalla compañera»); no se hizo churn masivo.

## Pasada 10 — `localizedDescription` crudo

- `Vistas.swift:1391` `motivoErrorArchivo(_:)`: motivo en español
  (sin espacio, ya no está, sin permiso, ya existe, cancelado, sin
  conexión, tardó demasiado…); conserva el motivo español de los
  errores propios de dominio `"Partidas"`. `mensajeErrorArchivo` lo
  reutiliza.
- Sustituidos los 15 sitios que enseñaban el texto crudo del sistema
  (a menudo en inglés): Escaneo, FeedKits (incluido su `texto(_:)`),
  PartidasMods ×8 y VentanaJuego ×2. Queda solo el
  `ns.localizedDescription` interno para el dominio propio.

## Pasada 11 — Presentación: alertas y sheets que se pisan

- Raíz (`PeanutsIOSApp.swift`): el sheet «¿Quién juega?» y la alerta
  global `tienda.aviso` cuelgan del mismo `Group`; si llegaba un
  aviso con el sheet abierto, SwiftUI podía no presentar la alerta.
  Ahora el sheet solo se presenta sin aviso y aparece al cerrarlo.
- Pendiente declarado: avisos locales justo tras cerrar un
  `fileImporter` pueden competir con la presentación del selector;
  rehacer la arquitectura de avisos sin compilar/probar en iPhone no
  es seguro en esta tanda.

## Pasada 12 — Identidades `ForEach` duplicadas

- `sinDuplicados` (`Modelos.swift:44`, por id y por String,
  conservando el primero) aplicado al decodificar: `kitsImportados`,
  `botonesCombinados`, elementos de la disposición, usuarios, Miis,
  amiibos, copias de partida, mods y trucos; y a la biblioteca al
  cargar el estado en Tienda.
- Invariantes: usuarios nunca cero y máximo 8 al decodificar (sin
  primer usuario no hay partida ni «¿Quién juega?»); Miis máximo 100.
- Etapas del constructor ya deduplicadas en la pasada 3. Listas
  constantes/enums con `id: \.self` revisadas sin duplicados.

## Pasada 13 — Accesibilidad

- Botones X de cerrar panel (vista previa y real, `EnJuego.swift`):
  `accessibilityLabel` «Cerrar panel de pantalla compañera» (antes
  solo imagen).
- `Toggle("")` de mods y trucos (`PartidasMods.swift`):
  `accessibilityLabel` «Activar mod/truco <nombre>».
- Botones de borde ya tenían etiqueta (Menú de sesión/Menú
  rápido/Pantalla compañera): evidencia sin hallazgo.

## Pasada 14 — Plurales y formato español

- `textoCantidad` (`Modelos.swift:51`): «1 archivo/3 archivos»
  (PaginaJuego ×2), usuarios, juegos listos, kits importados,
  trucos importados/ya estaban/principales (fuera «truco(s)» y
  «master siempre activo(s)»), Miis importados (fuera «Mii(s)»).
- Visible con locale `es_ES` (coma decimal): RAM en GB y tiempo por
  fotograma en ms (`EnJuego.swift`). Los valores `DM_*` del motor
  (`DM_VIEWPORT_SCALE`, `DM_MOTION_SENS`, escala/nitidez/sensibilidad
  de Interruptores) siguen con punto decimal a propósito.
- Fechas visibles ya con `es_ES`; `en_US_POSIX` solo en nombres de
  archivo, correcto.

## Pasada 15 — Sliders, pickers y rangos

- La corrección principal es la validación/clamp al decodificar de
  las pasadas 6 y 12: ningún slider/picker recibe ya un valor fuera
  de su rango desde el estado guardado.
- Evidencia sin hallazgo: el picker global de fps incluye 90/120
  experimentales además de 15/20/30/40/45/60 y «El del juego»;
  escala, nitidez, sensibilidad, panel, opacidades, columnas, tiempo
  y cantidad de avisos ya se ajustaban al leer; `limiteFps`, DRS y
  CRT ya validaban contra sus pasos.
- `maxJugadores` de Local sigue sin lector (ya declarado en
  auditorías previas); no se inventó rango.

## Pasada 16 — TextFields y validación

- PaginaJuego, «Entorno extra»: la caption decía «lo que escribas
  gana sobre el catálogo» sin matiz. Ahora declara el formato
  `CLAVE=valor` por línea y que las líneas sin `=` y las claves que
  pone la app no se aplican (es lo que hace el arranque).
- Campo «Valor» de trucos ya declaraba que solo se guarda; solo se
  renombró Master→Principal en esa zona.
- Nombre de usuario/Mii/Local ya tenían borrador, limpieza y
  duplicados. `codigoUnion` prellenado se deja como comodidad
  declarada en Local; no se presenta como corregido.

## Pasada 17 — Selectores de archivos silenciosos

- Hallazgo: 8 `fileImporter` hacían `guard case .success … else
  { return }`, tragando errores reales del selector. Ahora avisan con
  `mensajeErrorSelector` (cancelar sigue sin avisar): Amiibo (foto /
  archivo amiibo), ControlesTactiles (foto de fondo y disposición),
  PartidasMods (partida; mod/trucos/kit) y UsuariosMii (foto, foto
  de firmware, Miis, carpeta de piezas).
- Ya correctos como evidencia: tema en AjustesGlobales,
  ConfiguracionInicial, companion/carátula en PaginaJuego, carpeta e
  importar en Vistas. Tras la corrección no queda ningún
  `guard case .success` silencioso.

## Pasada 18 — Timers, tareas y polling

- Panel companion (vista previa y real): en segundo plano ya no pide
  frame ni háptico cada 100 ms; duerme 1 s y reintenta leyendo
  `applicationState` en vivo (la vista no desaparece al ir a segundo
  plano). `presente(false)` al desaparecer intacto.
- Constructor: si el puente deja de dar un JSON válido, a los 40
  fallos seguidos (~20 s) el sondeo se para y el detalle declara que
  el porcentaje puede estar viejo (`ConstructorJuego.swift:270`).
  No marca error en la biblioteca ni cierra accesos: el trabajo puede
  seguir en el motor.
- Evidencia sin fuga clara: `MedidorFotogramas` arranca/para con
  onAppear/onDisappear; `TiempoJugado` limpia timer y observadores
  en `detener()` y ya pausaba al resignar.

## Pasada 19 — Memoria: importaciones cargadas enteras

- `URL.datosSiNoPasaDe(_:)` (`Modelos.swift:21`): comprueba
  `fileSize` antes de cargar en memoria donde ya existía un tope
  posterior. Aplicado: carátula y foto de fondo (5 MB), foto amiibo
  (5 MB), `.bin` amiibo (1024 B), foto de usuario (5 MB), importar
  Miis (64 MB), kit de mods (`ModKits.maxKit`, también la caché de
  `ModKits.bytes`), nombres de un mod zip (512 MiB, el mismo tope que
  escenificarlo) y trucos (256 KiB, comprobado antes de leer).
- Foto de firmware: tope holgado de 4 MiB antes de cargar (la salida
  Yaz0 ya estaba limitada a 256 KiB; no cambia qué se acepta).
- Evidencia ya correcta: disposición táctil (64 MiB antes de leer),
  validar partida zip por directorio central en trozos (4 GiB sin
  cargar), restaurar zip con tope 512 MiB antes de leer,
  `esProdKeys` con `.mappedIfSafe` y tope 1 MiB.
- Pendientes declarados: companion desde archivo sin tope previo
  conocido (la descarga de catálogo sí limita a 256 MiB tras
  descargar; no se inventó un cap sin base upstream) y fotos de
  AmiiboAPI cargadas de red antes de comprobar 4 MB (pediría
  streaming).

## Pasada 20 — Defaults contra upstream, lote nuevo

Verificado contra `upstream/peanuts-native/.../PeanutsPrefs.java`,
sin divergencia nueva en este lote:

- `home_view` = `"grid"` (Cuadrícula), `library_sort` = `"last"` con
  agrupado, `kits_ahead` = `"mine"`, `kits_next` sí,
  `companions_auto` no, `beta_updates` no, `mods_tab`/`mods_tab_all`
  sí, `amiibo_when` = sugerir (0), `menu_layout` = dos menús,
  `learn_shaders` sí, `mix_audio` no, `direct_nsp` no, construir
  solo cargando/de noche no.
- `companion_beside`: upstream por defecto es `ownControls()` (solo
  handheld Android con controles propios); en iPhone sin controles
  integrados, `false` en iOS es correcto y no se cambió.

## Pendientes declarados (no fingidos)

1. Avisos locales tras cerrar `fileImporter` pueden competir con la
   presentación del selector (pasada 11).
2. Companion desde archivo sin tope de tamaño previo; fotos de
   AmiiboAPI sin streaming (pasada 19).
3. Campos solo guardados ya conocidos de auditorías previas
   (`companionMuestra`, `etiquetasXbox`, `notaPeanuts`,
   `carpetaSavesPropia`, `catalogoID`, `maxJugadores`/
   `relojDelAnfitrion`/`paquetesGrandesPorSala` de Local,
   `companionJuntoAlJuego`/`juegoSinCompanion` sin lector): no se
   inventó efecto para ninguno.

## Verificación local

- Diff contra la copia previa de los 29 Swift: solo se tocó
  `ios/PeanutsIOS/*.swift` (más este archivo). Otros frentes de las
  400 pasadas editaban el mismo árbol a la vez; todos mis reemplazos
  fueron exactos con conteo afirmado, así que ninguno pisó trabajo
  ajeno en silencio.
- Greps de regresión: sin `juegoID!`/`mejor!`/`try!`/`as!` reales,
  sin `error.localizedDescription` visible, sin `Picker("Overlay"`,
  `"Home"`, `"Capture"` ni `Master:` visibles, sin
  `guard case .success` silencioso; `datosSiNoPasaDe` definido y
  usado en 11 sitios.
- Balance de llaves/paréntesis por archivo (script aproximado fuera
  de strings/comentarios): sin desbalance nuevo; los tres avisos del
  script ya existían igual en la copia previa o son de otro frente.
- Simulación Python de la lógica pura: clamp de puerto/porcentaje,
  `opcionValida`, dedup y pluralización correctos.
- **Swift no se pudo compilar en esta VM** (no hay `swiftc`/`swift`/
  `swiftformat`): la CI y la prueba en iPhone/LiveContainer deciden.
  Nada subido a GitHub; `ci-repo` no regenerado.
