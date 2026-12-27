# Peanuts Native: kits y packer — auditoría para el port a iOS

Fecha: 2026-12-27. Repo auditado: `~/workspace/peanuts-ios/upstream/peanuts-native`, versión 0.2.3.
Alcance: `kits/`, `packer/`, `crates/`, `scripts/` (kits/pack) y los paquetes Java `dev.peanuts.build`,
`dev.peanuts.importer`, `dev.peanuts.pack`. No se ha modificado código upstream.

## Veredicto en una frase

El packer es **casi todo portable a iOS tal cual** (Python + C + Rust, sin JIT y sin ejecutar código del
juego), porque Peanuts ya lo diseñó para correr dentro de una app que no puede lanzar procesos; lo que
**no** viaja es la mitad gráfica Android (Vulkan/Turnip, librería SPIR-V) y el pegamento JNI/Java, y lo
que **falta** en este repo es la mitad Apple de la cadena de shaders (SPIRV-Cross → MSL → Metal), que
Peanuts borró junto al host de Mac/iOS y hay que reenganchar desde nxnative/DmIOS. Los kits `.pnk`
viajan enteros: son datos firmados leídos por Rust puro.

---

## 1. Hay dos sistemas de kits, no uno

Esto es lo primero que hay que tener claro, porque se confunden:

| | Build kits (zip) | Kits `.pnk` |
|---|---|---|
| Qué es | El perfil de un juego empaquetado: tablas de `games/<title ID>/` (`game.tsv`, `shader_map.tsv`, `shader_pairs.tsv`…) + archivos de juego (`profile.bin`, `.seed`, `.programs`) | Lo mismo en esencia, en un solo archivo importable por el jugador: `game.tsv` y tablas del perfil, tablas de shaders, semillas de prewarm y layouts de mando en pantalla (`ux/*.pnc`) |
| Nombre | `kit-<title ID>-<12 hex del SHA-256>.zip` | `<algo>.pnk` |
| Firma | El zip no se firma; se firma el **manifiesto** que lo nombra: `kits-<versión>.tsv`, índice e historial llevan `.sig` ECDSA P-256 sobre SHA-256, clave pública en `kits/signing-key.pub` | Firma **dentro** del archivo: `kit.sig` Ed25519 sobre `SHA-256(kit.toml)`, con `kit.cert` opcional (delegaciones) |
| De dónde viene | Release `kits-0.2` del propio repo (una por línea de versión); la app lo descarga al construir si el jugador lo permite | Feed firmado de `davdxpx/peanuts-kits` (`feed.json` + `feed.json.sig`) o un archivo que el jugador importa a mano |
| Quién lo lee | Java (`dev.peanuts.build.Kits`, ~la lógica de descarga, caché, fixes) | Rust (`libpeanuts_pack.so`) vía JNI (`PnkNative`/`PnkImporter`/`PnkStore`) |
| Docs | `peanuts-docs/development/BUILD-KITS.md` | `peanuts-docs/development/pnk-kits.md` |

Reglas comunes, importantes para el port porque son de seguridad, no de Android:

- **Un kit es solo datos**: nunca código. Un `.py` dentro de un kit = kit rechazado, aunque venga firmado.
  El `patches.py` de un perfil (hoy ningún juego de release tiene uno) viaja con la app, no con el kit;
  lo que viaja en el kit es `patches.tsv`, la tabla de parches como datos.
- **`patches.tsv` solo lo puede cambiar un kit firmado.** Sus filas dicen qué bytes escribe el rewriter
  en el código del juego; un kit sin firmar debe traer el `patches.tsv` de la propia app byte a byte
  (o ninguno). El "sí" del jugador a un kit sin firmar es para datos, nunca para bytes en el código.
- **Nada se descarga sin permiso del jugador** (ni manifiesto, ni kit, ni chequeo en segundo plano).
- Un kit puede **añadir un juego que la app no lista**, solo si su perfil es solo-datos (sin
  `patches.py`): la fila del índice firmado (o la del propio kit sin firmar aceptado) lo da de alta.
- Cada juego tiene su historial de versiones del kit en `kits/games/<title ID>.tsv` (198 archivos hoy;
  `kits/tables/` tiene 279 manifiestos de tablas grandes que viven fuera del árbol). La versión del
  kit es la más nueva de sus notas; el digest es el SHA-256 de su `kit.tsv`.
- `min_app` y `baseline`: un kit declara la app más vieja que lo puede leer (qué filas/formatos trae,
  `kits/first-versions.tsv`) y la época de "default gates" a la que fue comprobado. La app nunca toma
  un kit que sus herramientas no sepan leer.

Para iOS: todo esto es lógica de datos y se porta tal cual. Lo único Android es dónde vive la caché
(`files/peanuts/kits/<sha256>.zip`, `files/peanuts/pnk/<title ID>/`) y la UI que pregunta.

## 2. El formato `.pnk` y su librería Rust

### Formato

Definido fuera de este repo, en [pnk-crates](https://github.com/davdxpx/pnk-crates) (GPL-3.0-only,
autor davdxpx), vendorizado en `third_party/rust-vendor/pnk-*-1.0.0` y fijado por commit en
`crates/Cargo.toml` (`rev = 093ee326…`). Lo que se ve en el código vendorizado
(`pnk-format-1.0.0/src/container.rs`, `trust.rs`, `manifest.rs`):

- Es un **ZIP estricto**: la primera entrada es `kit.toml`, en offset 0, sin comprimir y sin cifrar;
  sin multi-disco, sin campos extra ni comentarios de entrada, CRC-32 comprobado por entrada,
  deflate vía `miniz_oxide`. Cualquier desviación = rechazo, no "mejor esfuerzo".
- `kit.toml` es el manifiesto: identidad del juego, módulos que trae (perfil, shaders, semillas,
  layouts), digests SHA-256 de cada archivo, y `[abi] needs`: las funciones de la app sin las que el
  kit no funciona. La app tiene su lista (`FEATURES` en `crates/android-pack-jni/src/lib.rs`, hoy
  `kit.options`, `kit.recommend`, más la ventana de baselines `EPOCH_FLOOR=0`, `EPOCH_CURRENT=3`).
  Solo esas dos listas deciden si la app puede usar un kit; el nombre de versión no decide nada, así
  que un fork (el nuestro de iOS) se juzga por lo que sabe hacer. Esto nos viene perfecto: declaramos
  nuestras FEATURES y los kits compatibles entran, los demás se rechazan con explicación.
- `kit.sig`: líneas `# mncf-signature: ed25519 <key_id> <base64>`, firma Ed25519
  (`ed25519-dalek`) sobre `SHA-256(kit.toml)`. `kit.cert`: certificado de delegación (clave raíz →
  clave delegada con rol y alcance por juego, caducidad, revocaciones).
- **Tres niveles de confianza**: oficial (clave raíz/delegada oficial), creador de confianza
  (delegada con ese rol) y local sin firmar (tier 2). Las capacidades que cada nivel puede ejercer se
  evalúan en `evaluate_capabilities`: un kit sin firmar no puede cambiar filas de `game.tsv` que
  toquen código (`fps_decouple`, `variant`, planes de fps/aspecto, `cheats`, argumentos/entorno del
  juego… la lista `PnkStore.CODE_KEYS`), ni traer otro `patches.tsv` que el de la app.
- Dato curioso y relevante: hoy la app **no trae clave raíz empaquetada** en las llamadas normales
  (`TrustPolicy::default()` vacío), así que en el teléfono todo kit es tier 2 y pide el "sí" del
  jugador en su ficha; la confianza delegada se carga aparte (`nativeSetTrust`, assets
  `pnk-trust/root_keys.toml`) para verificar el feed. Es decir: el sistema de firma está completo,
  pero la política por defecto es conservadora. En iOS podemos copiar esa misma política.

### La librería (`crates/`)

- Workspace Rust mínimo: un solo crate, `android-pack-jni` (112 KB de fuentes), que produce
  `libpeanuts_pack.so`. Toolchain fijado (`rust-toolchain.toml`: canal 1.100.1, target
  `aarch64-linux-android`), edición 2024, GPL-3.0-or-later. Dependencias vendorizadas y offline
  (`crates/.cargo/config.toml`), build con `--locked`: compilar no descarga nada.
- Dependencias: los tres crates `pnk`, `pnk-format`, `pnk-profile` (formato, verificación, compilador
  de perfil `runtime.toml` → `profile.bin`), `serde_json` y `jni-sys` (solo el pegamento). Todo lo
  demás (ed25519, sha2, miniz, toml, serde) entra por los crates pnk.
- API que expone a Java (`PnkNative.java`, todo devuelve JSON como String): `nativeVersion`,
  `nativeProbeKit` (qué es este archivo y si se puede usar), `nativeInstallKit`,
  `nativeCompileProfile`, `nativeDiffKitImpact` (qué pasos de build pediría un kit nuevo),
  `nativePnkFromFolder`, `nativeSetTrust`, `nativeVerifyAndFilterFeed`. En `lib.rs` la lógica real
  (`probe_kit_file`, etc.) ya está separada de los `#[no_mangle]` JNI; `oldkit.rs` convierte kits
  `.zip` viejos a `.pnk` en el propio dispositivo; `feed.rs` es un stub de 6 líneas (el feed vive en
  Java); `trust.rs` guarda el almacén de confianza del proceso.

**Port a iOS: es la pieza más fácil de todas.** Rust compila a `aarch64-apple-ios` sin cambios en los
crates pnk (son Rust puro, sin dependencias de plataforma; `getrandom`/`cpufeatures` del vendor son
transitivos de ed25519 y tienen backend Apple). Solo hay que sustituir la capa JNI por una capa C ABI
(`extern "C"` con los mismos JSON de entrada/salida) y llamarla desde Swift. El crate se puede
renombrar/forkear como `ios-pack-ffi` manteniendo `lib.rs`/`oldkit.rs`/`trust.rs`. Ojo con la
licencia: pnk-crates es GPL-3.0-only, así que la librería resultante es GPL-3.0 entera (igual que en
Android) y el port iOS que la enlace hereda eso. Es el mismo régimen que el resto de Peanuts.

## 3. Cómo se construye un juego en el teléfono Android, paso a paso

### Antes de construir (una sola vez)

1. El jugador aporta de su propia consola: **dumps de sus juegos, su `prod.keys` y un dump de
   firmware** (carpeta de NCA o .zip). La app no trae nada de eso ni lo descarga jamás.
   (`peanuts-docs/players/faq/getting-started.md`, `keys-and-firmware.md`.)
2. `prod.keys` se copia al almacenamiento privado de la app. Se exige que contenga `header_key` y
   `key_area_key_application_00`; máximo 1 MB. Si a un juego le falta una clave de su generación
   (`titlekek_0c` y similares), el build para con ese mensaje: keys más viejas que el juego.
3. Del firmware la app se queda **solo con las fuentes compartidas** (`standard.ttf`,
   `nintendo_ext.ttf`, extraídas por el importador C) y poco más; el resto no se guarda.

### La construcción (Build)

Pasos que ve el jugador en la página Builds: **Importing the game → Converting the game's code →
Finding the shaders → Making shaders for this phone → Finishing up** (+ instalar el companion de
segunda pantalla si toca). Solo un build a la vez; hay cola. Detalle:

1. **Kit primero.** Antes de importar nada, `Kits.fetch` baja (si el jugador lo permitió) el manifiesto
   más nuevo de su línea y el kit del juego si no está en caché; SHA-256 comprobado contra el
   manifiesto firmado o el kit no se usa. Sin kit y sin permiso de descarga, el build para antes de
   escribir nada y la tarjeta ofrece **Allow build kit downloads** o **Use a kit file…**. El kit que
   toma un build queda **fijado** (pin) durante todo el build aunque llegue un manifiesto nuevo.
   `Kits.place` pone la carpeta del kit sobre `games/<title ID>/` de las herramientas desempaquetadas,
   conservando el `patches.py` de la app. Juegos de varios programas: un kit por programa.
2. **Importar el dump.** NSP/XCI/NSZ/XCZ se importan a un único `.nup` (formato propio de paquetes)
   con las keys del jugador; una carpeta de dump (`base/`, `updates/<versión>/`, `dlc/`) o un `.nup`
   se usan tal cual. Lo hace el importador en C, `engine/peanuts/import` (`libnximport.so`):
   descifra NCA con las keys (`nx_crypto.c`, `nx_nca.c`, `nx_ncz.c` para los comprimidos), sondea
   títulos/versiones/iconos, extrae fuentes del firmware. Hay además modo **directo NSP/XCI**
   (`NspDirect`, `extractExefs`): se extrae solo el ExeFS y el RomFS se lee donde está, sin copiar
   gigabytes (en la verificación de `NSP-DIRECT.md`: 149 MB de build frente a 18,1 GB con `.nup`).
   En iOS este modo directo vale oro por el sandbox y el espacio (ver §6).
3. **Convertir el código (rewrite).** `packer/patch_nso.py` reescribe cada módulo del juego
   (`main`, `sdk`, `subsdk*`, y los NRO que el juego carga en runtime, recogidos por
   `nro_collect.py`) para que sus llamadas al sistema lleguen al host: parchea x18 (slot de hilo),
   SVC, accesos a registros, aplica los cortes del SDK (`sdk_patches.py`/`.tsv`) y las filas de
   `patches.tsv` del perfil. Salida por módulo: `<módulo>.patched.bin` + tablas
   (`fixups.tsv`, `gates.tsv`…). **Dato clave: `patch_nso.py` ya tiene `--target apple|android`** —
   la forma Apple (x18 vía `tpidrro_el0`) es la original de nxnative y sigue en el código; la de
   Android es una instrucción más larga y el loader rechaza módulos del otro target. O sea: el
   rewriter no hay que portarlo, hay que llamarlo con `--target apple`.
   Cada módulo lleva su **rewrite key** (SHA-256 del rewriter, del módulo, de `patches.py`/`patches.tsv`
   y de las filas de `game.tsv` que el rewriter lee): si nada cambió, el módulo no se reescribe.
4. **Encontrar los shaders (split).** `packer/shader_split.py` + lectores de archivos
   (`packer/formats/ssr_*.py`: RomFS, UE pak, CPK, UnityFS, ARC…) escanean los archivos del juego y
   extraen cada shader NVN, casándolo con las tablas del perfil (`shader_map.tsv`, `shader_pairs.tsv`,
   `shader_facts.tsv`). El perfil manda: el split debe contener todos los shaders que el mapa nombra
   (salvo ausencias declaradas opcionales) o el build para.
5. **Hacer los shaders para este teléfono.** La cadena: traductor C# (`packer/dmsh_xlate/Program.cs`,
   sobre el traductor de shaders de Ryujinx vendorizado en `third_party/ryujinx`) convierte cada
   shader NVN a SPIR-V; en Android ahí se para y `packer/vk_android_build.py` empaqueta la librería
   `shaders/v-<DMSH_VK_CHAIN>/dmsh_vk.lib` (módulos zstd, ABI de descriptores de
   `engine/gfx/nvn/dmsh_abi_vk.h`), validada con spirv-val. En el teléfono el traductor corre como
   `libdmsh_xlate.so`: el mismo `Program.cs` compilado con **.NET NativeAOT** para
   `linux-bionic-arm64` (`packer/dmsh_xlate_android/`). Es el paso más largo del build.
6. **Terminar (pack).** `scripts/pack_android.py` monta el pack: módulos reescritos, `game.tsv`,
   `pack.tsv` (title ID, versión, build IDs, rutas de RomFS/DLC relativas, ruta de la librería de
   shaders), NROs, cheats, overlays de RomFS (aspecto/resolución), y en `<pack>/kit/` lo que el juego
   necesita para jugar sin kit (`profile.bin`, seed, programs, qué kit lo construyó). El RomFS **no**
   va en el pack: el host lo lee de la carpeta del juego. Un pack nunca se comparte ni se sube: es
   para el teléfono de su dueño.

### Cómo corre eso dentro de la app (la parte que más nos importa)

Android no deja a una app lanzar programas, y el proceso packer no debe hacer fork. La solución de
Peanuts, y es directamente reutilizable en iOS:

- La app lleva un **CPython 3.14 embebido** (`libpython3.14.so` + `assets/pack/python.zip` con la
  librería estándar, capstone y lz4) y las herramientas del repo en `assets/pack/tools.zip`
  (`scripts/`, `packer/`, `games/<juego>/`). Al primer uso se desempaquetan a `filesDir`.
- El packer corre **en proceso** (`pack_android.py --in-process`): el rewriter se ejecuta con `runpy`
  en el mismo Python, un módulo tras otro (`DM_REWRITE_J=1`), y la librería de shaders debe estar ya
  en caché o construirse por el paso de shaders del job, no por subprocesos.
- Las partes calientes están en C y se cargan como librerías: `libnxpack.so` (núcleo del packer,
  `packer/android/dm_pack.c`), `libdmsh_xlate.so` (traductor NativeAOT), `libSPIRV-Tools-shared.so`
  (validación), `libzbicdec.so`/`libcra.so` (descompresores de segmentos NSO nuevos), y helpers
  pequeños (`libdmsh_spvn.so` post-pases SPIR-V, `libdmsh_rwspin.so` búsqueda de spin-waits del
  rewriter, `_nxyaz0` Yaz0 del split). Sin ellos, Python hace lo mismo pero mucho más lento: el
  diseño degrada, no se rompe.
- Todo el job corre en un proceso/servicio aparte (`:pack`, `PackService`) con cola, progreso por
  paso, pausa por calor, reanudación tras interrupción y parada si no hay progreso (30 min sin CPU /
  3 h sin avance). Lo construido se queda: reanudar sigue donde iba.

### Shader reuse (y reuse en general)

`engine/peanuts/reuse/` + `peanuts-docs/development/INCREMENTAL-BUILD.md`. Es de lo mejor del
proyecto y es Python puro:

- **Shaders**: tras un build, se guarda el registro de cada shader (digest de "su parte" del perfil:
  etapa, fila de `shader_facts`, parejas, membresías, filas `nvn_*`/`shader_*`…) y el hash de su
  entrada en la librería. En el siguiente build del mismo juego (update, DLC, reintento, app nueva)
  solo se traducen los shaders cuya parte cambió; los demás se copian byte a byte de la librería
  anterior vía el camino delta de `vk_android_build.py` (manifiesto `vk_delta.tsv` generado al vuelo).
  Una **muestra** (1 de cada 50, mín. 16, máx. 1000) se traduce igualmente y se compara: si una sola
  difiere, se tira lo reutilizado y se traduce todo. Después, con el teléfono enchufado, una
  **comprobación completa** en segundo plano retraduce todo y compara entrada a entrada.
- **Rewrite**: si la rewrite key cambió pero la parte que afecta a un módulo no, el módulo reescrito
  se conserva (`rewrite_reuse.py`, con copias de los archivos del rewriter que lo hicieron).
- **Split**: el escaneo de archivos se reutiliza si no cambiaron las fuentes que lo determinan
  (digest de `shader_split.py` y de todo lo que importa de `packer/`, `formats/`, `games/`,
  `engine/peanuts/`).
- Topes de espacio: máximo 4 GB de copias entre todos los juegos, nunca dejando menos de 2 GB
  libres; lo más viejo se va primero. Referencia de tiempos (AYN Thor, ACNH): rewrite 4 min, split
  51 s, shaders 2 min 40 s para 9.766 shaders; un perfil de 60.000–80.000 shaders, 15–25 min.
  Con reuse, un rebuild típico baja a ~1 minuto.

Para iOS esto no es un lujo: es lo que hace viable construir en el iPhone sin que cada update de la
app o del juego cueste media hora y un calentón. Se porta tal cual, cambiando rutas.

## 4. Qué corre en iOS tal cual, qué no, y su sustituto

| Pieza | ¿Tal cual en iOS? | Sustituto / trabajo |
|---|---|---|
| Kits `.pnk` + crates `pnk*` (Rust) | **Sí** | Compilar a `aarch64-apple-ios`; capa C ABI en vez de JNI; Swift llama con los mismos JSON |
| `crates/android-pack-jni` (lógica) | Casi | `lib.rs`/`oldkit.rs`/`trust.rs` se quedan; fuera `jni-sys` y los `Java_…`; entra un `ffi.rs` fino |
| Build kits zip + manifiesto firmado (ECDSA P-256) | **Sí** (datos) | Reimplementar la lógica de `Kits.java` en Swift (descarga, caché, pin, fixes, `min_app`); verificación ECDSA con CryptoKit o el mismo Rust |
| `scripts/kits.py` (hacer/verificar kits) | **Sí**, en CI/ordenador | No va en el teléfono; es herramienta de publicación. Solo necesita Python 3 + openssl para firmar |
| Importador C (`engine/peanuts/import`) | **Casi** | Es C portable (cripto NCA, NCZ, zip, iconos, fuentes). Fuera `nximport_jni.c`; entra una cabecera C que Swift llama. Revisar `nx_compat.h` y asunciones POSIX/Android |
| Rewriter `patch_nso.py` + `nso*.py`, `sdk_patches.*` | **Sí** | Ya tiene `--target apple`. Necesita capstone 5 y lz4 como extensiones nativas iOS (ver Python abajo) |
| Split `shader_split.py` + `formats/` | **Sí** | Python puro + helper Yaz0 en C (`_nxyaz0`) recompilado para iOS, o sin él (más lento) |
| Reuse (`engine/peanuts/reuse/*.py`) | **Sí** | Cambiar rutas `no_backup/` por el contenedor de la app; la lógica de topes se queda |
| `pack_android.py` | En su mayor parte | Es el orquestador: hay que hacer su gemelo `pack_ios.py` (o parametrizarlo): pack sin librería Vulkan, con la librería Metal en su sitio, rewrite `--target apple`, claves de pack iOS. La lógica de claves/reuse/NRO/mods se reutiliza |
| CPython embebido + `tools.zip` | **Sí, con trabajo** | CPython tiene soporte iOS oficial (XCFramework) desde la línea 3.13/3.14; hay que empaquetarlo como framework, compilar capstone/lz4/zbic como extensiones arm64 iOS y correr todo en proceso, igual que en Android. Sin fork, sin exec: el diseño de Peanuts ya cumple eso. Los `.py` son datos interpretados por un intérprete firmado: en sideload/LiveContainer no hay problema de tienda |
| Traductor de shaders C# (`dmsh_xlate`, Ryujinx) | **A verificar** | En Android es NativeAOT bionic. En iOS las vías: (a) NativeAOT `ios-arm64` como librería estática enlazada — hay que probarlo en CI, es la incógnita técnica nº 1 del packer; (b) si no sale, traducir NVN→SPIR-V sigue haciendo falta en el teléfono, así que la alternativa es portar/reescribir esa etapa, no saltársela. El código C# en sí es el mismo `Program.cs` que en Mac |
| Cadena Vulkan (`vk_android_*.py`, `dmsh_vk.lib`, Turnip) | **No** | Sustituto: la cadena Apple de nxnative — SPIR-V → SPIRV-Cross → MSL con reescrituras → Metal. Esa mitad **no está en este repo** (borrada con el host Mac/iOS; `packer/dmsh_build.py` conserva solo las funciones que la cadena Vulkan reutiliza: `job_for` y ayudantes). Hay que reengancharla desde nxnative/DmIOS: `dmsh_fetch/vin/pull/logic/alpha/mesh`, `ios_metal.py`, `pso_offline.py`, etc. |
| Compilador Metal (`xcrun metal`, metallib, archivo PSO) | **No en el teléfono** | En Mac/CI es `xcrun -sdk iphoneos metal` (Xcode 26+ con toolchain Metal aparte) y el archivo de pipelines por GPU (`g18p` = A19/A19 Pro del iPhone 17). En el iPhone no hay `xcrun`: la vía en dispositivo es compilar MSL en proceso con `MTLDevice.makeLibrary(source:)` al primer uso/prewarm, o traer metallibs prehechos. Decisión de diseño pendiente (ver §6): afecta a tiempos de primer arranque y memoria |
| SPIRV-Tools (`spirv-val`) | Opcional | Es C++ portable, compilable para iOS; o se valida solo en CI y en el teléfono se confía en la cadena (Android lo usa como puerta de calidad) |
| Helpers C (`dm_pack.c`, zbic, cra, spvn, rwspin) | **Casi** | C portable; fuera lo específico de bionic/Android. `vk_android_spv_native` y los post-pases SPIR-V de Vulkan se caen con la cadena Vulkan |
| Java de build/import/pack (`dev.peanuts.build` ~60 archivos, `importer`, `pack`) | **No** | Se traduce a Swift: cola de builds, progreso, historial/tiempos, kits, feed, importador, reuse-check. Es la parte grande de UI/lógica, pero es lógica, no misterio |
| JNI en general | **No** | C ABI + Swift. Nada de JNI en iOS |
| Servicio en segundo plano / notificaciones de build | **No tal cual** | iOS mata procesos en segundo plano sin piedad y no hay foreground service. Sustituto: build en primer plano con la app abierta (pantalla encendida, como su modo "Screens off" pero al revés), reanudable gracias a reuse/keys; el diseño ya tolera interrupciones |

## 5. La cadena de shaders: dónde se bifurca Android de iOS

Resumen porque es el corazón del asunto (`peanuts-docs/development/android/SHADERS.md`,
`shader-chain.md`):

- **Común**: split (encontrar shaders) → traductor Ryujinx C# (NVN → SPIR-V, con las "respuestas"
  por plataforma en `dmsh_abi.py`/`dmsh_facts.py`/`dmsh_ampere.py`). Las traducciones Apple son
  byte a byte las mismas con las respuestas de Android desactivadas: el SPIR-V de partida es el mismo.
- **Android**: SPIR-V tal cual a Vulkan 1.3 (`dmsh_vk.lib`, ABI `dmsh_abi_vk.h`), driver Turnip.
  `DMSH_VK_CHAIN` versiona toda la cadena; cambiarla obliga a retraducir en cada teléfono (con delta
  `vk_delta.tsv` si el perfil lo trae, o con reuse).
- **iOS (nxnative)**: SPIR-V → SPIRV-Cross → MSL + reescrituras propias → compilador Metal →
  metallib (+ archivo PSO por arquitectura GPU para no compilar pipelines en el primer arranque).
  Esa mitad fue **eliminada de este repo** tras borrar los hosts de Mac/iOS; queda la tabla en
  SHADERS.md como registro de qué se convirtió en qué. Por tanto el port no es "cambiar Vulkan por
  Metal en Peanuts": es **reunir las dos mitades** — perfiles/kits/reuse/importador de Peanuts con la
  cadena Metal y el host de nxnative/DmIOS — y reconciliar versiones de cadena (`DMSH_CHAIN` de un
  lado, la de nxnative del otro) para que las tablas de shaders de los perfiles (hechas contra la
  cadena de Peanuts) sigan valiendo. Las tablas en sí (`shader_map`, `shader_pairs`, `shader_facts`)
  son datos del juego y del split, no de la GPU: viajan.
- Los perfiles traen a veces `vk_delta.tsv`/`vk_prewarm.bin` (semillas y deltas Vulkan): en iOS se
  ignoran o se regeneran equivalentes Metal; no bloquean.

## 6. Qué significa para Sebastián (iPhone 17 Pro, LiveContainer, JIT, sin Mac)

- **Construir en el propio iPhone es la vía**, y es justo lo que Peanuts ya hace en Android: importar
  dump + keys + firmware una vez, y cada juego se construye en el teléfono (rewrite + split +
  shaders) sin Mac y sin subir nada a ningún sitio. Sus keys y sus dumps **no salen del iPhone**:
  ni a CI, ni a GitHub, ni a nosotros. Eso descarta "construir los juegos en CI": CI solo compila
  **la app** (runner macOS con Xcode, IPA sin firmar para LiveContainer). Los packs se hacen en casa,
  en su teléfono, como en Android.
- **El packer no necesita JIT.** Reescribir código, descifrar NCA, traducir shaders: todo es
  transformación de datos con código firmado. El JIT (SideInstaller) hace falta para **jugar**
  (mapear el código reescrito del juego como ejecutable), no para construir. Buena noticia: aunque el
  JIT fallara un día, los builds seguirían funcionando y quedando guardados.
- **LiveContainer**: todo vive en el contenedor de la app (Documents): dumps importados, packs,
  caché de kits, reuse. No hay escaneo de carpetas ni tarjeta SD como en Android: la importación es
  por el selector de archivos de iOS / compartir a la app, con bookmarks de seguridad si se quiere
  leer un dump donde está. Por espacio, el **modo directo NSP/XCI** (sin copiar el RomFS a un
  `.nup`) debería ser el camino por defecto en iOS, y el `.nup` la opción. Hay que vigilar el
  límite de memoria aumentada dentro de LiveContainer durante el paso de shaders (el más hambriento)
  y el calor: builds largos en primer plano, con pausa y reanudación, reutilizando el diseño de
  reuse para que casi nunca sea un build completo.
- **Tiempos esperables**: el A19 Pro es más rápido que el Snapdragon 8 Gen 2 de la AYN Thor de
  referencia; un primer build completo de un juego mediano debería estar en el orden de minutos
  (rewrite + shaders), y los rebuilds con reuse en ~1 minuto o menos. La incógnita es la compilación
  MSL→Metal en el teléfono si se elige esa vía: puede añadir minutos al primer arranque de cada
  juego (prewarm) a cambio de no necesitar Mac. La alternativa metallib prehecho exige Mac/CI por
  juego, lo que choca con "sin Mac" y con no subir datos del juego: **recomendación: MSL compilado en
  el dispositivo con caché**, aceptando un primer arranque más lento, y archivo PSO generado en el
  propio iPhone tras el primer juego.
- **Kits en iOS**: los `.pnk` y build kits existentes sirven tal cual como datos (perfiles de 197+
  juegos) siempre que nuestras FEATURES cubran lo que piden y la cadena de shaders reconciliada
  acepte sus tablas. Las descargas de kits siguen siendo opt-in, como en Android. La UI de kits va
  en español, como todo el launcher.
- **Lo que no tendrá**: companion de segunda pantalla (panel en el juego en su lugar, decisión ya
  tomada), Turnip/drivers (Metal es Metal), builds en segundo plano con la app cerrada.

## 7. Orden de trabajo sugerido para kits+packer

1. **Rust `.pnk` a iOS** (días, bajo riesgo): fork del crate sin JNI, C ABI, tests `cargo test` en CI
   macOS + `aarch64-apple-ios`. Prueba con un `.pnk` real de peanuts-kits: probe/install/diff.
2. **Importador C a iOS**: compilar `engine/peanuts/import` sin JNI; probar keys/probe/iconos/fuentes
   y modo directo con un dump de Sebastián en el iPhone (en LiveContainer).
3. **Python embebido + tools**: CPython XCFramework + capstone/lz4/zbic iOS; correr
   `patch_nso.py --target apple` y `shader_split.py` en proceso sobre un juego pequeño; medir memoria.
4. **Traductor C#**: probar NativeAOT `ios-arm64` de `dmsh_xlate` en CI. Si sale, la cadena en el
   teléfono está completa hasta SPIR-V; si no, plan B antes de seguir.
5. **Cadena Metal de nxnative**: reenganchar SPIRV-Cross/MSL y decidir compilación en dispositivo
   (`makeLibrary`) vs metallib; reconciliar `DMSH_CHAIN` y validar que un perfil de Peanuts produce
   una librería Metal jugable en DmIOS.
6. **`pack_ios.py` + reuse + cola de builds en Swift**: el orquestador y la UI de Builds en español,
   con kits (zip y `.pnk`), pin, fixes y reanudación.

Riesgos principales, en orden: (1) NativeAOT iOS del traductor C#; (2) reconciliación de la cadena de
shaders Peanuts↔nxnative y validez de las tablas de perfil contra ella; (3) memoria/ calor en builds
largos dentro de LiveContainer; (4) compilación MSL en dispositivo (tiempo/memoria del primer
arranque); (5) CPython iOS + extensiones nativas (capstone/lz4) empaquetados sin fricción en la IPA.

## Fuentes principales en el repo

- `peanuts-docs/development/pnk-kits.md`, `BUILD-KITS.md`, `rust.md`, `INCREMENTAL-BUILD.md`,
  `NSP-DIRECT.md`, `shader-chain.md`, `android/SHADERS.md`, `project/ARCHITECTURE.md`
- `peanuts-docs/players/faq/getting-started.md`, `keys-and-firmware.md`, `building.md`
- `kits/README.md`, `packer/README.md`, `crates/Cargo.toml`, `crates/android-pack-jni/src/`
- `scripts/pack_android.py` (cabecera: formato del pack y modo `--in-process`), `scripts/kits.py`
- `app/build.gradle` (CPython/tools.zip embebidos), `app/src/main/java/dev/peanuts/build|importer|pack/`
- `third_party/rust-vendor/pnk-format-1.0.0/src/container.rs` y `trust.rs` (formato y firma)
