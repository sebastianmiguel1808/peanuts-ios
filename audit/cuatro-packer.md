# Auditoría 400 pasadas — 21-40 (packer/kits/tools, segunda vuelta)

Fecha: 2026-12-28. Leídas `analisis-100-paridad.md` y `100p-21-40.md`;
nada de lo corregido allí se repite. Cruces de segunda vuelta
integrados: Claude (locale coma decimal Python/.NET, firma/rutas,
límite de FD) y ChatGPT (CPython+NativeAOT juntos, packer
sintético). Solo frente packer/kits/tools; no se regeneró ci-repo
ni se subió nada a GitHub. El manifiesto `tools/motor-origenes.tsv`
queda desactualizado respecto a los propios tocados
(`PackerBackend.c`, `engine/kits/ios-pack-ffi/src/*.rs`): lo
regenera quien cierre la tanda, junto a ci-repo.

## Pasada 21 — Kit zip: duplicados, enlaces, cifrado, controles
- Hallazgo: dos entradas que solo difieren en mayúsculas
  (`game.tsv`/`GAME.TSV`) se pisaban en APFS, la segunda sin
  comprobar; una entrada symlink se escribía como archivo con la
  ruta destino dentro; una cifrada moría con el inglés de zipfile;
  un nombre con salto de línea forjaba líneas `progress`/`[RED]`
  en el log que lee el vigilante. Sin tope de entradas.
- Corrección (`tools/pack_ios.py:305` `_revisar_entrada_zip`,
  `_abrir_zip` 4096 entradas, duplicado casefold en `_extraer_kit`).
  Sintético: duplicado y symlink rechazados en español.

## Pasada 22 — Descarga, manifiesto y firma ECDSA (firma/rutas)
- Hallazgo: `_descargar` seguía la redirección a cualquier host y
  solo miraba el destino final, con la petición ya hecha; el
  manifiesto aceptaba juego repetido (el último ganaba), versión
  sin patrón y columnas build/play sin validar; la firma DER
  aceptaba bytes de sobra, enteros negativos disfrazados y ceros
  de relleno (maleable, no es la que Java verifica); un base64
  roto o un manifiesto no UTF-8 salían en inglés.
- Corrección (`pack_ios.py:192` handler que comprueba cada
  redirección antes de seguirla, solo https sin credenciales;
  `:238` parse con versión/build/play/duplicado; DER canónico
  exacto). Sintético: duplicado y versión mala rechazados, tres
  DER no canónicos rechazados.

## Pasada 23 — Colocación .pnk frente a placeForPack
- Hallazgo grave: `profile/PATCHES.TSV` no pasaba la comprobación
  de patches y en APFS pisaba el `patches.tsv` comprobado;
  `profile/sub/game.tsv` se ignoraba en vez de rechazarse;
  profile/ se copiaba plano y cualquier extensión (un
  `profile/speedfix/x.tsv` se perdía, un `profile/evil.sh`
  entraba); la base de la app se copiaba sin subcarpetas; el orden
  de capas era alfabético (shaders pisaban a profile, al revés que
  el original); `shader_map.partN-of-M.tsv` no se unía.
- Corrección (`pack_ios.py:495` `_colocar_pnk` reescrito: reservados
  case-insensitive solo en raíz de profile/, profile recursivo
  solo .tsv con `:` rechazado, base recursiva, capas
  base→shaders→semilla→profile, unión de partes con falta =
  error, registro casefold de lo puesto). Sintético OK.

## Pasada 24 — game.tsv del kit y tier de lo instalado
- Hallazgo: sin `gameTsvProblem` del original: un game.tsv de otro
  juego o con `\x0b`/`\x85`/U+2028 (splitlines corta ahí) pasaba;
  `tier_level: true` en `.installed.json` era tier 1 porque bool
  es int en Python; la carpeta instalada se leía siguiendo
  symlinks fuera de lo verificado y sin topes.
- Corrección (`pack_ios.py` `_revisar_game_tsv`, `:642`
  `_extraer_pnk`: tier solo int exacto, symlink = rechazo, topes
  64 MiB/256 MiB/4096). Sintético: otro juego, control y tier
  true rechazados.

## Pasada 25 — Memoria, espacio y staging de la etapa kit
- Hallazgo: `read_bytes()` del kit local, de la caché y de lo
  instalado sin tope previo (un archivo de gigabytes mataba el
  proceso antes de poder rechazarlo); el staging de un kit que
  fallaba quedaba ocupando sitio; el kit fijado sin permiso no
  comprobaba que el fijado fuera de este juego; `patches.py`
  anidado del kit sobrevivía (solo se borraba la raíz).
- Corrección (`pack_ios.py:711` etapa_kit: tope 64 MiB, huella en
  trozos `_sha256_archivo`, staging limpio al fallar, fijado con
  title_id casado, `.py` recursivo fuera; `escribir_lf` atómico
  con fsync para fijado/aplicadas/marca/clave).

## Pasada 26 — Reuse de importación: el completo, no el del backend
- Hallazgo grave: el backend C reescribe `importado.tsv` en cada
  build apuntando a su importación de solo el base; con las
  mismas entradas, la huella aplicada casaba y esa ruta existía,
  así que el segundo build perdía actualización y DLC en silencio.
- Corrección (`pack_ios.py:986`): reuse solo si la ruta es
  `<title>-completo[.nup]`. Sintético: con el .nup del backend se
  reimporta (error de prod.keys sin claves); con el completo se
  reutiliza.

## Pasada 27 — Backend importar: .nup, progreso y borrado
- Hallazgo: el `.nup` del backend se reutilizaba si existía (juego
  cambiado = juego anterior) y se escribía sobre sí mismo
  (cancelar = .nup a medias); los pasos de nximport llegaban en
  inglés a la tarjeta; `borrar_directorio` seguía symlinks y
  borraba el contenido de fuera de trabajo/.
- Corrección (`engine/puente/PackerBackend.c:918` .nup siempre a
  `.parcial` + rename; `:771` progreso en español; `:803` lstat,
  un enlace se borra como enlace; `escribir_archivo` atómico).

## Pasada 28 — Locale y coma decimal (Claude)
- Sin hallazgo en el packer: Python formatea y parsea floats
  siempre con punto (probado con locale es_ES: `format`/`json`/
  `float` dan `1.5`), el job a NativeAOT va por JSON, y el
  NumberFormatter de Ryujinx usa InvariantCulture; los
  `slot.ToString()` del traductor son enteros. No se inventó un
  `LC_ALL` que tocara al host.
- Hallazgo en tools: salidas de texto sin encoding/newline
  (catálogo, manifiesto, project.yml, README/.gitignore de
  ci-repo) dependían del locale del proceso que las genera.
- Corrección: `encoding="utf-8", newline="\n"` en
  `generar_catalogo.py`, `ci_reunir_motor.py`,
  `generar_proyecto_motor.py`, `preparar_ci_repo.py`,
  `empaquetar_tools_ios.py`.

## Pasada 29 — Rutas que salen del pack (firma/rutas, Claude)
- Hallazgo: la clave de shader del mapa era nombre de archivo de
  salida sin validar (`../../evil` escribía fuera), el paquete
  podía salir de `pkg/`, `int()` de una fila mala salía en inglés,
  una clave repetida en dos sitios ganaba la primera, y el nombre
  de módulo del perfil era ruta en el pack sin validar.
- Corrección (`pack_ios.py` etapa_shaders: clave
  `[0-9a-f]{16}`, paquete basename `.bin`, índice dígitos,
  duplicado distinto = error; `:1177` `_revisar_modulos` en
  reescribir/terminar; symlink de patch_nso rechazado; filas de
  pack.tsv sin salto inyectado, tabulador de contrato intacto).

## Pasada 30 — Límite de FD en shaders (Claude)
- Hallazgo: un FD por paquete abierto y solo cerrado en el camino
  feliz; un error o un cancelar los dejaba abiertos en el CPython
  que vive entre etapas y builds, hasta agotar el límite del
  proceso. El índice por hash además reabría paquetes ya abiertos
  pisando su FD sin cerrar.
- Corrección (`pack_ios.py:1533` try/finally que cierra todos;
  índice reutiliza el FD abierto). Sintético con job_for roto
  cinco veces: FD 4→4.

## Pasada 31 — CPython+NativeAOT juntos: cancelación (ChatGPT)
- Hallazgo: la interrupción asíncrona podía caer entre el fin de
  una etapa y el principio de la siguiente y matar la siguiente
  (o a un hilo que reutilizó el identificador); si Python fallaba
  al arrancar, la siguiente etapa reintentaba
  `Py_InitializeFromConfig` tras un fallo parcial; listas de
  argumentos sin comprobar (un NULL a `PyList_Append`).
- Corrección (`PackerBackend.c:369` cerrojo corto de estado
  hilo/interrumpido, sin tomar el cerrojo de la corrida;
  `:371` fallo de arranque con cerrojo y mensaje de reabrir la
  app; comprobaciones de lista y de `PyLong_AsLong`).
- Pendiente de dispositivo, ya declarado: señales de NativeAOT
  conviviendo con CPython en el mismo proceso y la excepción
  asíncrona esperando a que vuelva una llamada nativa larga.

## Pasada 32 — Log, vigilante y [RED]
- Hallazgo: el log se abría en append y el vigilante leía desde 0
  (progreso y último [RED] de la corrida anterior como si fueran
  de esta); una línea parcial al final se consumía a medias y el
  resto ya no casaba con `progress`; el [RED] final podía llevar
  saltos y el inglés crudo de la excepción.
- Corrección (`PackerBackend.c:707` log truncado por etapa,
  `:648` solo líneas completas; `pack_ios.py:1782` [RED] de una
  línea saneada, KeyboardInterrupt = 130 «cancelado»).

## Pasada 33 — Zip del bundle en el backend
- Hallazgo: sin CRC (un tools.zip corrupto desempaquetaba un .py
  torcido y version.txt lo daba por bueno para siempre), sumas de
  offsets en 32 bits que podían desbordar, ruta insegura saltada
  en silencio, duplicados pisándose, nombre local sin casar con
  el central, desempaquetar sobre lo anterior dejando .py stale
  de la versión vieja, y `al_dia` solo miraba que existieran las
  carpetas.
- Corrección (`PackerBackend.c:165` CRC en stored y deflate con
  parada al pasar lo esperado, offsets en 64 bits, EOCD con
  comentario exacto, duplicado casefold = rechazo, symlink =
  rechazo, topes 20000 entradas/1 GiB; `:585` staging `.nuevo` y
  cambio al final; al_dia exige `scripts/pack_ios.py`).

## Pasada 34 — Contexto: entorno y respaldo del perfil
- Hallazgo: `DM_GAME`/helpers con `setdefault` heredaban el valor
  de otro juego en el mismo proceso; el respaldo del perfil de la
  app se hacía una vez y para siempre, así que tras actualizar la
  app resucitaba el `patches.py` viejo; el kit puesto podía traer
  symlinks que copytree seguía.
- Corrección (`pack_ios.py:1130` asignación directa, respaldo con
  sello de versión de tools, symlink en el kit = rechazo).

## Pasada 35 — Huella del split de shaders
- Hallazgo: la huella nombraba ruta/versión/DLC y tres tablas,
  pero no el estado del dump: sustituir el juego en la misma ruta
  y versión reutilizaba el split anterior.
- Corrección (`pack_ios.py:1278` stat tamaño/mtime/ctime/inode de
  exefs y RomFS cuando son carpetas/archivos; en .nup manda la
  invalidación por entradas de la pasada 26).

## Pasada 36 — Reuse de .spv y de módulos reescritos
- Hallazgo: sin `inputs.tsv` (lote cancelado tras mover .spv) lo
  traducido contaba como reuse de cualquier perfil/cadena; un
  .spv/.res.json vacío contaba como traducido; un
  `.patched.bin` vacío con su clave contaba como convertido.
- Corrección (`pack_ios.py` etapa_shaders: sin sello casado se
  borra lo anterior, reuse solo con tamaño > 0; etapa_reescribir
  igual para el módulo).

## Pasada 37 — tools.zip determinista y sin escapes
- Hallazgo: `create_system` dependía del host que empaqueta; una
  carpeta de juego symlink se recorría entera desde fuera del
  upstream; dos nombres solo distintos en caso se pisaban al
  desempaquetar en APFS.
- Corrección (`tools/empaquetar_tools_ios.py` create_system=3,
  symlink de juego rechazado, duplicado casefold rechazado).
  Evidencia: dos empaquetados seguidos, mismo SHA-256
  (2073 archivos, 282 perfiles, testzip OK).

## Pasada 38 — Shell del packer y tools de generación
- Hallazgo: en `descarga()`, `[ -f ] || curl && mv` movía un
  `.part` viejo sobre la caché buena y una caché con el hash mal
  nunca se rebajaba; el `shasum -c` imprimía a stdout y
  contaminaba la ruta capturada por `$(descarga …)`;
  `generar_proyecto_motor.py --chek` (typo) escribía en vez de
  comprobar; tabla repetida en regenerar_schema_stamp ganaba la
  última y la escritura no era atómica; symlink de carpeta en
  engine/ci-repo invisible para los checks.
- Corrección (`tools/preparar_packer_ios.sh:35` descarga con
  rebajada si el hash no casa y verificación a stderr;
  argparse estricto; tabla repetida = error y escritura atómica;
  symlink de carpeta = error en `ci_reunir_motor.py` y
  `preparar_ci_repo.py`, origen upstream symlink en --check).

## Pasada 39 — Kits Rust: snapshot, oldkit, confianza, idioma
- Hallazgo: instalar verificaba el archivo y luego lo instalaba
  por ruta (ventana para que cambiara entre medias, con el visto
  bueno del primero); oldkit seguía symlinks fuera de la carpeta,
  un FIFO bloqueaba la lectura, sin topes ni duplicados, y la
  salida dentro de la carpeta se leía como archivo del kit y se
  borraba a sí misma al fallar; `read_kit` medía y luego leía sin
  tope; un serial mínimo negativo se recortaba a 0 desactivando
  el anti-rollback; errores propios en inglés.
- Corrección (`engine/kits/ios-pack-ffi/src/lib.rs` instalar desde
  copia de trabajo de una sola lectura; `oldkit.rs` sin
  enlaces/especiales, topes 4096/256 MiB, duplicado casefold,
  reservados anidados y `:` rechazados, salida fuera de la
  carpeta; `trust.rs` lectura acotada al leer; `ffi.rs` serial
  negativo = error; errores propios en español).
- Pendiente: los errores del vendor `pnk`/`pnk-format` (decenas
  de `PnkError::new` en inglés) siguen llegando a la UI; traducir
  eso es tocar el vendor o mapear por código en Swift, fuera de
  este frente.

## Pasada 40 — Packer sintético y pendientes (ChatGPT)
- Evidencia local ejecutada: sintético de kit/.pnk/manifiesto/
  DER/tier/reuse (`SINTETICO_OK`), sintético de shaders con FD
  (`FD 4 4`, `FD_OK`), tools.zip dos veces con el mismo hash,
  `cargo test --offline` en engine/kits 24/24,
  `gcc -c -Wall -Wextra` de PackerBackend.c (solo warnings
  preexistentes de truncado snprintf y weak en ELF),
  `py_compile` de tools/*.py, `sh -n` del shell,
  regenerar_schema_stamp --check y generar_proyecto_motor
  --check en verde.
- Pendiente declarado, sin fingir: conjuntos [builds] múltiples
  y joinShaderMap base+overlay, ANSWERS Metal, estimación fina
  de espacio, SHA-256 del tarball CPython, errores vendor en
  inglés (pasada 39), y todo lo de dispositivo (señales
  CPython/NativeAOT, capstone en LiveContainer, JIT/memoria).
