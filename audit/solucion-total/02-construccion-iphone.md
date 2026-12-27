# Frente 2/5 — Construcción en el iPhone (packer + traductor C# NativeAOT)

Fecha: 2026-12-27. Base: `audit/analisis-100-pasadas.md` (pasadas 90–99),
`audit/kits-packer.md`, upstream fijado
`075173975b2d06fda1cf72c465c8d3d70d5a3538` (v0.2.3-1).
Tanda 35 cerrada (CI #97 verde, IPA 5,47 MB): esta pieza ya está
**integrada** en el árbol fuente, no solo diseñada. No se regeneró
`ci-repo/` (coordinador al final) ni se subió nada.

## Veredicto

Construir en el iPhone es viable sin JIT y sin que nada salga del
dispositivo, porque el packer del original ya corre en proceso en
Android (una app no puede lanzar programas ni hacer fork). La
máquina de estados, la cola, el permiso de kit, la cancelación y la
UI en español están integradas y probadas en local; lo que falta es
el **backend por etapas** (Python embebido + pack_ios + enlace del
traductor NativeAOT), y hasta que entre, cada etapa para el build
con el motivo en español. Nada finge un build.

## Qué es el packer del original (investigado en upstream)

| Pieza | Lenguaje | Entradas → salidas |
|---|---|---|
| Importador `engine/peanuts/import` (`libnximport`) | C11 portable | NSP/XCI/NSZ/XCZ + prod.keys → `.nup` (o modo directo: ExeFS extraído, RomFS leído donde está); probe de títulos/iconos, fuentes del firmware |
| Rewriter `packer/patch_nso.py` (3.112 líneas) + `nso*.py`, `sdk_patches.*`, `nro_collect.py` | Python + capstone 5 + lz4 | Módulos NSO/NRO + `patches.tsv`/`game.tsv` del perfil → `<módulo>.patched.bin` + fixups/gates; **ya tiene `--target apple\|android`** (forma Apple = x18 vía `tpidrro_el0`, la original de nxnative; el loader rechaza el target contrario) |
| Split `packer/shader_split.py` (5.886 líneas) + `formats/ssr_*.py` | Python puro (+ helper Yaz0 C opcional) | RomFS/archivos del juego + `shader_map/pairs/facts.tsv` → paquete de shaders NVN casados con el perfil; si falta un shader del mapa, el build para |
| Traductor `packer/dmsh_xlate/Program.cs` (358 líneas) sobre Ryujinx vendorizado | C# net10.0 | Job JSON (key, stage vs/ps/cs, code, tex/img/attr/fout…) → `<key>.spv` + `<key>.res.json`; en Android corre como `libdmsh_xlate.so` NativeAOT `linux-bionic-arm64` con export `dmsh_xlate_main(argc,argv,log)` |
| Cadena Android `vk_android_build.py` | Python | SPIR-V → `dmsh_vk.lib` Vulkan/Turnip. **No viaja a iOS** |
| Cadena Apple (nxnative, borrada de Peanuts) | Python + SPIRV-Cross + Metal | SPIR-V → MSL con reescrituras → Metal. En el iPhone no hay `xcrun`: MSL se compila en proceso (`newLibraryWithSource`, ya en `host_msl.m`) al jugar/prewarm |
| Orquestador `scripts/pack_android.py` (1.637 líneas) | Python, modo `--in-process` | Dump/.nup + kit fijado → pack (`*.patched.bin`, `game.tsv`, `pack.tsv`, librería de shaders, NROs, cheats, overlays; el RomFS **no** va en el pack). En proceso: rewriter con `runpy`, `DM_REWRITE_J=1`, un módulo tras otro |
| Reuse `engine/peanuts/reuse/*.py` | Python puro | Rewrite/split/shaders reutilizados por claves/digests; muestra 1/50 retraducida y comparada; topes 4 GB / 2 GB libres. Rebuild típico ~1 min frente a 5–40 min completo |
| Kits build zip + manifiesto firmado ECDSA P-256 | Datos + Java (`Kits.java`) | Descarga solo con permiso, SHA-256 contra manifiesto firmado, kit fijado durante el build; sin kit ni permiso el build para **antes de escribir nada** y la tarjeta ofrece «Allow build kit downloads» / «Use a kit file…» |
| CPython embebido Android | CPython 3.14 + `python.zip` (stdlib, capstone, lz4) + `tools.zip` (scripts/packer/games) | Desempaquetado a `filesDir` al primer uso; helpers C (`libnxpack`, zbic, cra, spvn, rwspin) degradan a Python si faltan |

Pasos que ve el jugador (`ui/BuildSteps.java`, orden exacto):
Importing the game → Converting the game's code → Finding the
shaders → Making shaders for this phone → Finishing up (+ companion
en Android; en iOS es panel en el juego, etapa eliminada).

## Qué ya estaba en engine/ (antes de este frente)

- **Kits Rust**: `engine/kits/ios-pack-ffi` compila a
  `aarch64-apple-ios`, C ABI `pnk_*` (11 símbolos), FEATURES
  `gfx.metal`/`companion.panel` sin Vulkan/Turnip, trust con
  `root_keys.toml`, `pnk_compilar_perfil` (runtime.toml →
  profile.bin). Es la única pieza de construcción ya dentro de la IPA.
- **Importador C**: las 9 fuentes `engine/peanuts/peanuts/import/*.c`
  están en el target PeanutsMotor (project.yml), sin llamante.
- **Perfil/schema**: `profile_rt.c` + `schema_stamp.h`
  (`DM_PROFILE_SCHEMA_VERSION 2564921149u`, layout 8872 B) compilan;
  el dato (`profile.bin`, `DM_PROFILE_PATH`) nunca llega aún.
- **SPIRV-Cross**: vendorizado en `engine/apple/third_party/spirv-cross`
  y usado por `vk_spirv.cpp` (SPIR-V → MSL en runtime); `host_msl.m`
  compila MSL con `newLibraryWithSource`.
- No había: packer, Python, perfiles de juego, traductor C#.

## Integrado en esta tanda (archivos nuevos + ediciones)

Nuevos:

- `engine/puente/ConstructorJuego.h/.c` — máquina de estados real:
  etapas kit → importar → reescribir → encontrar → shaders →
  terminar (textos del original en español), cola FIFO máx. 16, un
  build a la vez en hilo propio, cancelación cooperativa (lo hecho
  queda para reuse), permiso de kit que para el build antes de
  escribir nada y espera respuesta, progreso por etapa, foto JSON
  para Swift, detección de capacidades por símbolos débiles
  (importador / `dmsh_xlate_main` / CPython / backend completo).
  Sin backend registrado, cada etapa devuelve `SIN_BACKEND` con el
  motivo en español. API con visibilidad por defecto (el target
  compila `-fvisibility=hidden` y Swift busca por `dlsym`).
- `ios/PeanutsIOS/ConstructorJuego.swift` — `ObservableObject`
  compartido, sondeo del estado JSON, tarjeta `VistaConstructorJuego`
  con pasos/porcentaje/detalle, botones «Permitir descargar kits de
  construcción» / «Usar un archivo de kit…» / «No descargar nada» /
  «Cancelar la construcción», y encolado desde la biblioteca con
  rutas reales (dump en carpeta de juegos, prod.keys y firmware por
  bookmark con acceso de seguridad abierto durante el build; pack y
  trabajo en Application Support). Por `dlsym`, como KitsPnk: si el
  constructor no estuviera enlazado, lo dice.
- `engine/traductor/dmsh_xlate_ios.csproj` + `EntradaIos.cs` — el
  mismo `Program.cs` del original (sin copiarlo: `PeanutsSrc` al
  checkout fijado), NativeAOT `ios-arm64`, `NativeLib=Static`,
  src0/src1 incrustados para que `--source-sha` coincida con Mac,
  avisos IL2026/IL3050/IL3002 como errores (igual que Android),
  mismo GC no concurrente 16 MB. Sin `Sha256.cs`: en Apple .NET usa
  CommonCrypto (en bionic buscaba OpenSSL). Export idéntico:
  `dmsh_xlate_main(argc, argv, log)`, multihilo con log por hilo.
- `audit/solucion-total/nativeaot-ci.yml` — fragmento/experimento
  aislado (fuente del job integrado abajo).

Ediciones a archivos existentes:

- `tools/generar_proyecto_motor.py`: raíz de enlace
  `-Wl,-u,_pn_constructor_{encolar,estado_json,responder_permiso_kit,cancelar}`
  (Swift busca por dlsym; sin raíz el enlazador tira el objeto).
  `engine/puente/*.c` y la carpeta de la app ya recogían los
  archivos nuevos por glob. Regenerados `ios/project.yml` y
  `engine/manifests/fuentes-motor.txt` (`--check` al día; 493
  fuentes con el trabajo paralelo de otros frentes).
- `ios/PeanutsIOS/PaginaJuego.swift`: área Construir muestra la
  tarjeta real de pasos; el botón Construir (página y área) encola
  de verdad en el constructor compartido y guarda el env con
  `PuenteMotor.aplicarEnv`. «Construir todo» de `Vistas.swift` sigue
  en el puente viejo (pendiente, ver abajo).
- `.github/workflows/ios.yml`: job separado `dmsh-xlate-ios`
  (macos-26, `continue-on-error: true`, no bloquea la IPA):
  checkout fijado parcial del original, .NET 10, publish NativeAOT
  ios-arm64 estático y compartido, assert del export
  `dmsh_xlate_main` y Mach-O arm64/iOS, sonda de enlace estático
  (bootstrapperdll.o directo + `-force_load` + .a del runtime pack)
  que reporta en el resumen sin fingir, humo AOT en osx-arm64
  etiquetado como no-iOS, artefactos 30 días.
- `tools/motor-origenes.tsv`: 4 filas `propio` nuevas
  (ConstructorJuego.c/.h, traductor csproj/EntradaIos.cs) con
  sha256, para que el coordinador las lleve a ci-repo.

Verificación local (sin Mac ni swiftc en esta máquina):

- `ConstructorJuego.c` compila con `clang -Wall -Wextra -Werror`
  (también `-fvisibility=hidden`: los 10 `pn_constructor_*` salen
  `T` globales; `nximport_keys`/`dmsh_xlate_main`/`Py_InitializeFromConfig`
  quedan débiles sin definir, como se diseñó).
- Harness C en /tmp: sin backend → error veraz en etapa kit;
  backend falso completo + sin permiso → espera permiso → permitir
  → listo (kit reintentado con descarga permitida); denegar →
  cancelado sin escribir; argumento inválido rechazado; JSON de
  estado correcto con escapes. Todo OK.
- csproj XML válido; workflow YAML válido (jobs `build`,
  `dmsh-xlate-ios`); generador `--check` al día.
- Swift: sin compilador local; revisión manual + llaves/paréntesis
  equilibrados. La compilación real la dice la próxima CI.

## NativeAOT ios-arm64: evidencia y fallback

- Microsoft documenta desde .NET 9 NativeAOT para plataformas
  iOS-like sin APIs de SO: `PublishAot` +
  `PublishAotUsingRuntimePack` + RID `ios-arm64`, librerías
  nativas autocontenidas (learn.microsoft.com/dotnet/core/deploying/
  native-aot/ios-like-platforms y …/creating-and-consuming-custom-frameworks).
  `Program.cs` solo usa BCL (System.Text.Json, IO, Linq) +
  Ryujinx.Graphics.Shader/Common/Spv.Generator (net10.0; paquetes
  Humanizer/MsgPack/Gommon/RecyclableMemoryStream con versiones
  fijadas en `Directory.Packages.props`). El gemelo Android ya
  prueba que este código pasa ILC con avisos como errores.
- Forma elegida: **estática** enlazada en PeanutsMotor. La IPA va
  sin firmar a LiveContainer; un `.dylib`/framework aparte
  dependería de la firma del anfitrión. El enlace estático exige
  `bootstrapperdll.o` como objeto directo + `-force_load` de la .a
  + .a de soporte del runtime pack
  `Microsoft.NETCore.App.Runtime.NativeAOT.ios-arm64` + frameworks
  (Foundation, Security, SystemConfiguration, iconv, z, c++): es la
  sonda del job CI. Hasta que esa sonda salga verde y se enlace en
  el target, el traductor **no** está en la app.
- Fallback si no saliera: B1, forma compartida en `.framework`
  dentro de la IPA (documentado por Microsoft; riesgo = firma en
  LiveContainer, a probar en el iPhone). B2, reimplementar
  NVN → SPIR-V sin C# (portar el traductor Ryujinx): meses, solo si
  B1 también cae. No existe plan «construir en CI/servidor»: claves
  y juegos nunca salen del iPhone; imposible por diseño.
- Restaurar NuGet en CI descarga SDK/runtime pack/paquetes fijados;
  para reproducibilidad offline futura, vendorizar el caché NuGet
  como se hizo con Rust. Nada de juegos/claves/kits entra en CI.

## Python embebido: ruta exacta y qué falta

El packer es portable tal cual (Python + C + Rust, sin JIT, sin
ejecutar código del juego), pero **Python no está en la IPA** y sin
él no hay rewriter/split/pack. Ruta:

1. CPython 3.14 iOS oficial (XCFramework, soporte iOS desde 3.13):
   enlazar como framework estático en PeanutsMotor; stdlib en zip
   de solo lectura dentro del bundle (zipimport) en vez de
   desempaquetar; `tools.zip` (scripts/packer/games del original,
   sin binarios Mac ni `patches.py` de kits) desempaquetado a
   Application Support al primer uso, como Android a `filesDir`.
2. Extensiones nativas enlazadas estáticas y registradas con
   `PyImport_AppendInittab` (en iOS/LiveContainer no se puede
   confiar en `dlopen` de `.so` sueltos sin firmar): capstone 5
   (obligatorio, el rewriter exige 5.x), lz4, zbic; zstd viene en
   la stdlib 3.14 (`compression.zstd`). Helpers C del original
   (`dm_pack.c`, cra, spvn, rwspin, `_nxyaz0`) recompilados iOS o
   degradación a Python lento, como el diseño original.
3. Backend C que registra las 6 etapas en
   `pn_constructor_registrar_backend`: kit (lógica `Kits.java`
   traducida: manifiesto firmado ECDSA, caché, pin; descarga solo
   con el permiso ya registrado), importar (nximport C ya en el
   target; modo directo NSP/XCI por defecto por espacio/sandbox),
   reescribir/encontrar (Python en proceso, `runpy`,
   `DM_REWRITE_J=1`, `--target apple`), shaders
   (`dmsh_xlate_main` + SPIRV-Cross → MSL, reuse/delta), terminar
   (`pack_ios.py`, gemelo de `pack_android.py --in-process` sin
   librería Vulkan y con la Metal en su sitio; `profile.bin` vía
   kits Rust ya presentes).
4. Perfiles `games/<title ID>/` llegan por kit (zip firmado o
   `.pnk`), nunca código: un `.py` en un kit = kit rechazado;
   `patches.tsv` solo lo cambia un kit firmado.

## Pendiente exacto (ediciones futuras, en orden)

1. Primera CI con este árbol: confirmar que la app compila con
   ConstructorJuego (Swift+C) y que el job `dmsh-xlate-ios`
   publica; leer la sonda de enlace estático. Quitar
   `continue-on-error` solo tras varias verdes.
2. Enlazar el traductor en PeanutsMotor (generador: `-force_load`
   dmsh_xlate.a + bootstrapperdll.o + soporte + frameworks; paso CI
   previo a xcodebuild que lo publique). Entonces
   `pn_constructor_capacidades` bit 1 se enciende solo.
3. CPython embebido + tools.zip + extensiones estáticas (arriba).
4. Backend de etapas + `pack_ios.py` + lógica de kits zip en Swift/C.
5. «Construir todo» (`Vistas.swift:299,313`) al constructor
   compartido encolando por juego; selector «Usar un archivo de
   kit…» conectado en la tarjeta (hoy el botón solo aparece si
   quien monta la vista pasa la acción).
6. Reuse/cola persistente entre lanzamientos, pausa por calor,
   reanudación tras kill de iOS (el diseño de keys ya lo tolera;
   falta persistir la cola y el historial como BuildHistory).
7. Prueba en el iPhone: construir un juego pequeño en LiveContainer
   y medir memoria/tiempo/calor por etapa.

## Riesgos

- **Memoria de construcción**: shaders es la etapa hambrienta
  (traductor C# + split + Python en el mismo proceso que la UI,
  ~6 GB compartidos con LiveContainer). Mitigación del original:
  un build a la vez, reuse, GC del traductor acotado, modo directo
  sin copiar RomFS. Medir con la sonda de memoria existente antes
  de prometer juegos grandes; FC 27 (60–80k shaders) es el techo.
- **Tiempo/calor**: primer build completo 5–40 min en primer plano
  (iOS mata background; no hay foreground service). Pantalla
  encendida, pausa por `thermalState`, reanudable por keys/reuse.
  A19 Pro debería ir más rápido que la referencia Android, sin
  prometer cifras hasta medir en el dispositivo.
- **JIT**: construir **no** necesita JIT (transformación de datos
  con código firmado: C, Python interpretado, NativeAOT). El JIT de
  SideInstaller/LiveContainer solo hace falta para **jugar**
  (mapear el código reescrito como ejecutable). Aunque el JIT
  fallara, los packs construidos quedan guardados.
- **Firma/LiveContainer**: todo lo nuevo va estático dentro del
  binario (constructor C, futuro traductor/Python); nada de
  `.dylib` sueltos ni exec. Los `.py` son datos interpretados.
- **Espacio**: pack + trabajo + caché de kits + reuse (tope 4 GB,
  2 GB libres) sobre el dump del jugador; modo directo por defecto.
- **Cadena de shaders**: reconciliar `DMSH_CHAIN` Peanuts ↔
  nxnative para que las tablas de perfil valgan en Metal; MSL en
  runtime puede añadir minutos al primer arranque (prewarm + caché
  PSO en el propio iPhone).
- **Seguridad**: nada descarga sin permiso (el puente lo impone
  antes de escribir); claves/juegos nunca salen del iPhone; kit =
  solo datos; `patches.tsv` solo firmado. CI solo compila la app y
  el traductor desde fuentes públicas fijadas.
