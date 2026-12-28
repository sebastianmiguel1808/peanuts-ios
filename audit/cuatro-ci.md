# Auditoría 400 pasadas — 81 a 100, frente CI/IPA/proyecto (2026-12-28)

Segunda vuelta sobre `analisis-100-paridad.md` y `100p-81-100.md`, sin
repetirlas: solo errores nuevos en `.github/workflows/ios.yml`,
`ios/project.yml`, `Info.plist`/entitlements,
`tools/preparar_ci_repo.py`, `tools/ci_reunir_motor.py`,
`tools/motor-origenes.tsv` y `tools/generar_proyecto_motor.py`.
Incluye el cruce pedido en la 2ª vuelta: `-U` ocultos, registros
Mach-O en LiveContainer y orden de CI primero. `ci-repo/` NO
regenerado (lo hace el coordinador) y nada subido a GitHub. Otros
frentes editaban en paralelo `engine/` y estas mismas herramientas
(symlink de carpeta en preparar/ci_reunir, argparse/newline en el
generador ya venían de ellos; no se pisan).

## 81. Orden CI: herramientas primero (fallo barato)

Hallazgo: `brew install xcodegen` iba tras cargo+packer y el runner
no se afirmaba Xcode/SDK 26; un fallo de herramientas costaba
decenas de minutos macOS. Además `rustc --version` en la raíz
registraba el toolchain del runner, no el fijado de kits (1.100.1).
Corregido `.github/workflows/ios.yml:25`: paso de herramientas justo
tras checkout, asserts `Xcode 26.` y SDK iphoneos `26.`, versiones
de rustc/cargo dentro de `engine/kits` (línea 164).

## 82. SHA sin fijar: actions y .NET

Hallazgo (pendiente de la vuelta anterior, ahora con datos): las 4
actions iban por tag mutable `@v4` y .NET por `10.0.x` flotante.
Corregido con SHA corroborados en varias fuentes el 2026-12-28:
checkout v4.4.0 `11d5960a…` (ios.yml:19,574,581), upload-artifact
v4.6.2 `ea165f8d…`, download-artifact v4.3.0 `d3f86a10…`,
setup-dotnet v4.3.1 `67a3573c…` y `dotnet-version: "10.0.405"`
(SDK de 10.0.16, ios.yml:616). Pendiente declarado: `brew install
xcodegen` sin versión fijable por brew y el SHA-256 del tarball
CPython (vive en `tools/preparar_packer_ios.sh`, fuera de este
frente); no se inventan.

## 83. Caché: cargo/rustup sí, target no

Hallazgo: sin caché, cada CI redescarga registro cargo y toolchain.
Corregido ios.yml:153: `actions/cache` fijada por SHA
(`0057852b…` v4.3.0), clave por hash de `Cargo.lock` +
`rust-toolchain.toml`, rutas `~/.cargo/registry`, `~/.cargo/git`,
`~/.rustup/toolchains`. `engine/kits/target/` NO se cachea a
propósito: un `libpeanuts_kits.a` restaurado podría pasar el assert
de símbolos siendo de fuentes viejas. Pendiente: caché NuGet del
job dmsh (sin lockfile, con restore flotante no se cachea a ciegas).

## 84. Disparadores, concurrencia y re-runs

Sin hallazgo en triggers/permisos (`contents: read`, sin
`pull_request`, paths correctos). Hallazgo en re-run:
upload-artifact v4 es inmutable por nombre y ningún upload llevaba
`overwrite`, así que «Re-run failed jobs» podía chocar con el
artefacto del intento anterior; y `CFBundleVersion` era solo
`run_number`, idéntico entre intentos (IPA indistinguible al
actualizar en LiveContainer). Corregido: `overwrite: true` en los 4
uploads (ios.yml:536,546,555,826) y build
`run_number.run_attempt` (ios.yml:239, assert en Verificar
Info.plist).

## 85. SHA upstream: coherencia entre los 3 sitios

Hallazgo: el SHA de cada upstream vive en el workflow (peanuts dos
veces: clone y job dmsh), en la cabecera de `motor-origenes.tsv` y
en `REPOS` de `ci_reunir_motor.py`; solo se afirmaba el HEAD del
clon. Corregido: el paso de clone exige ambos SHA en manifiesto y
en `ci_reunir_motor.py` (ios.yml, paso Clonar upstream), y
`leer_manifiesto` valida la cabecera contra `REPOS`
(`tools/ci_reunir_motor.py:97`). Manifiesto actual parsea: 3.571
filas, 99 propios, sin duplicados ni colisión de mayúsculas.

## 86. ci_reunir: rutas y symlinks intermedios

Hallazgos: `_ruta_segura` admitía origen `.git/…` (leer el clon por
dentro), destino duplicado solo se detectaba en `comprobar` (no al
reunir), propio con origen distinto de `-` pasaba, y `islink` solo
miraba el archivo final: un directorio intermedio symlink en el
clon o en `engine/` hacía leer/escribir fuera del árbol.
Corregido `tools/ci_reunir_motor.py:76` (`_componente_symlink`),
`:129` (duplicado y propio en `leer_manifiesto`), uso en comprobar
(:165) y reunir (:222), `.git` rechazado en `_ruta_segura`.
Verificado que ningún destino del manifiesto pasa por el symlink
legítimo `rt/include/core/mods`.

## 87. Generar manifiesto y preparar: validación de filas

Hallazgos: `--generar-manifiesto` indexaba symlinks del upstream
(generaba filas que reunir rechaza después), seguía un symlink en
`engine/` al hashear y escribía el manifiesto no atómico (corte a
mitad = manifiesto truncado). Corregido `tools/ci_reunir_motor.py`
(índice sin symlinks, error si hay symlink en engine, escritura
`.tmp` + `os.replace`). En `preparar_ci_repo.py`, `propios()` no
validaba nada: destino absoluto o con `..` copiaría fuera de
ci-repo y un duplicado se pisaba. Corregido
`tools/preparar_ci_repo.py:93` (misma validación que ci_reunir).

## 88. preparar_ci_repo: binarios exactos (standard.ttf rompía)

Hallazgo gordo: la verificación solo eximía `.png`; `standard.ttf`
(337.344 B, ya en ci-repo) no es UTF-8, así que el script copiaba
todo y salía 1. Y al revés, cualquier `.png` en cualquier carpeta
pasaba con solo la cabecera. Corregido
`tools/preparar_ci_repo.py:81-91,263`: binarios solo por ruta
exacta, icono con IHDR 1024×1024 RGB sin alfa, y `standard.ttf`
con sha256 fijado `5d9684f4…` (= `third_party/fonts/
NotoSans-Regular-subset.ttf` del upstream fijado, comprobado).

## 89. preparar_ci_repo: secretos, prohibidos y pack generado

Hallazgos: regex de secretos sin `ENCRYPTED/PGP PRIVATE KEY`,
`sk-…`, `AIza…` ni JWT; prohibidos sin `.pem/.key/.cer/.der/.p8/
.jks` ni nombres `.env*`/`.netrc`/`id_rsa` (un `.env` en `ios/` o
`tools/` subía tal cual); `ios/PeanutsIOS/pack/` generado en local
no se excluía (`tools.zip` binario tumbaba la verificación y
`version.txt` viejo subía como fuente); sin control de colisión de
mayúsculas; y la lista de deriva llamaba `sha256()` sobre un propio
ausente dentro del f-string: crash en vez de error. Corregido
`tools/preparar_ci_repo.py:81` (secretos/prohibidos), `:144`
(gitignore pack + exclusión en el walk), `:178` (deriva sin crash),
`:219` (duplicados/mayúsculas). Regex nuevo sin falsos positivos en
ios/tools/audit/.github actuales.

## 90. Generador de proyecto: exclusiones y árbol a medias

Hallazgos: exclusión por `startswith` a secas (excluir
`hle_audio.c` excluía un futuro `hle_audio.cpp` en silencio);
`pack_worker/*.c` en INCLUIR y su carpeta en EXCLUIR se anulaban
(parecía incluido sin estarlo); y generar desde un árbol sin reunir
(ci-repo recién clonado) encogía `project.yml` sin avisar.
Corregido `tools/generar_proyecto_motor.py:88` (exacta o carpeta),
glob muerto retirado con comentario, centinelas + suelo de 400
fuentes y fuente symlink rechazada (:99-118), escritura atómica
(:475). Regenerado: 494 fuentes, `--check` verde.

## 91. project.yml: entitlements y listas de símbolos

Hallazgo: el bloque `entitlements:` de xcodegen no dejaba
`CODE_SIGN_ENTITLEMENTS` explícito; la firma ad-hoc de CI dependía
de un plist fabricado en el workflow (pasada 96) y un build firmado
local podía no pedir Increased Memory Limit. Corregido en el
generador (`tools/generar_proyecto_motor.py:318`) y regenerado
`ios/project.yml:960`. Añadidos asserts de generación: raíces `-u`
y débiles `-U` sin duplicados ni solape entre sí (:431).

## 92. Débiles `-U` ocultos (cruce 2ª vuelta)

Barrido de `weak_import` en las 494 fuentes: los 9 de la lista
`debiles` (dmsh, Py, nxhost_fps/overlay×2, vka_pso_watch×2,
vka_rb×2) más 57 `mtl_*`/`nvn_*` de `gpb_metal_shim.c` (macro
DEBIL) y 8 `nximport_*` de puente. Sin hallazgo de `-U` que falte:
los 57 y los 8 tienen definición en las fuentes compiladas
(comprobado nombre a nombre; `mtl_prog_release` en
`nvn_owner.m`), así que si uno desaparece el enlace cae ruidoso en
vez de valer NULL en silencio — no se les añade `-U`, que taparía
una definición perdida. Las declaraciones `weak` a secas sin
definición aparente también tienen definición en el árbol
(`vka_env_gen/str`, `nxhost_env_str`, `pn_online_*`, `pn_host_*`,
`vka_panel_tick`, `pn_audio_follow`, `nvn_dirty_hold`…). Único
retoque: el log de débiles de CI no incluía `vka_rb_*`; añadidos
(ios.yml, paso Verificar Mach-O).

## 93. Asserts de símbolos: definidos, no strings

Hallazgo: presencia de símbolos se afirmaba con
`{ nm; strings; } | grep -qx`, pero `strings` saca la strtab: un
débil sin definir (`-U`) aparece igual que uno enlazado, así que
`_dmsh_xlate_main` o `_pnk_*` ausentes podían pasar. Corregido
ios.yml:331: solo símbolos definidos de `nm` (tipo
`[TtDdBbSsCc]`, 3 campos), `nm` debe leer el binario (va sin strip
a propósito) y el conteo `_pnk_*` sale de definidos. Lógica
probada con nm sintético: el `U _nxhost_fps` queda fuera.

## 94. Registros Mach-O en LiveContainer (cruce 2ª vuelta)

Hallazgo: CI solo afirmaba que existieran `swhle/swforce/swnvn`
(sin segmento ni tamaño) y ni miraba `pnamiibo/pnforce`; una
sección en otro segmento que `__DATA` pasa el grep pero
`plat_table`/`getsectiondata("__DATA",…)` no la encuentra en
LiveContainer, y una sección con 1 entrada también pasaba.
Corregido ios.yml:413-417: las 5 secciones parseadas con
sectname/segname/size, segmento `__DATA` exigido, tamaño múltiplo
de 8 y suelo de entradas bajo el conteo de macros en fuentes
(swhle ~521 GL/VK/EGL → suelo 400; swforce ~1.080 HLE_FORCE(+BIG)
→ 900; swnvn ~496 NVN → 400; pnamiibo 32 → 20; pnforce ~176 → 80;
entrada 16 B hle_ent/nvn_impl, 24 B hle_force_ent). Awk probado
con salida otool sintética.

## 95. Rpath, dependencias y Mach-O embebidos

Hallazgos: LC_RPATH se afirmaba con grep sobre toda la salida de
otool (una dependencia `@rpath` también casa); Python se afirmaba
con `grep -i python`; nada impedía una dependencia con ruta del
runner/homebrew; los Mach-O embebidos (Python, capstone, `.so` de
lz4) solo se afirmaban existentes, no arm64; y un symlink del
`.app` apuntando fuera metería un archivo del runner en la IPA al
desreferenciar zip. Corregido en Verificar Mach-O: ruta parseada
dentro del LC_RPATH, `Python.framework/Python` exacto, rechazo de
`/Users/runner|/opt/homebrew|/usr/local/`, `lipo -archs` = arm64
para todo Mach-O en `Frameworks/` y symlinks solo relativos
internos, todos registrados en build.log.

## 96. Firma ad-hoc: fuente única y valor true

Hallazgo: el paso de firma fabricaba su propio plist con un solo
entitlement (si `project.yml` ganaba otro, la firma no lo llevaba)
y el assert era grep de la clave: un `<false/>` pasaba y jetsam
quedaba bajo igual. Corregido ios.yml:289: firma con el
`PeanutsIOS.entitlements` que xcodegen genera de `project.yml`
(exigido con `test -f`, contenido al log) y valor afirmado con
PlistBuddy `= true` antes y después de firmar (también en
Verificar Mach-O). `xattr -cr` ahora sobre todo el `.app`.

## 97. Info.plist: identidad del bundle construido

Sin hallazgo en el `Info.plist` fuente (permisos Bluetooth/red
local/fotos-add casan con el uso; micrófono sigue sin pedirse
porque la captura es stub; escena TV sigue pendiente de probar en
dispositivo, no se declara a ciegas). Hallazgo en el assert: del
plist construido solo se miraban BGTask/fetch/FileSharing/versión.
Corregido: `CFBundleIdentifier`, `CFBundleExecutable`,
`CFBundlePackageType`, `MinimumOSVersion 26.0`,
`CFBundleIconName AppIcon`, `UIDeviceFamily` con 1 y
`CFBundleSupportedPlatforms` con iPhoneOS, que es lo que
LiveContainer lee al importar.

## 98. Contenido IPA: entero, no 4 rutas

Hallazgo: la IPA se afirmaba con 4 `unzip -l`; recursos que la app
busca (catálogo, interruptores, amiibo_db, root_keys, fuente,
licencias, Assets.car), duplicados, rutas que escapan, claves
dentro o ejecutable sin permiso x pasaban. Corregido ios.yml:484:
verificación con zipfile (todo bajo `Payload/PeanutsIOS.app/`, sin
duplicados ni `..`, prohibidos `.keys/.p12/.nsp/.xci/.ipa/.git/
.DS_Store`, recursos exigidos, capstone y ≥3 `.so` de lz4,
ejecutable con x, bundle id del plist interno), `.sha256` junto a
la IPA en el artefacto y `compression-level: 0` (la IPA ya es zip;
recomprimirla quemaba minutos). Probado con IPA sintética: la buena
pasa, con `prod.keys` dentro cae con rc=1.

## 99. Job dmsh: tree.sha, pipefail y timeouts

Hallazgos: build descargaba el artefacto dmsh y nadie miraba
`tree.sha` (un traductor de otro árbol pasaba; el digest existe
justo para eso), el aplanado cogía la primera copia de cada
archivo si había varias, y dos pasos dmsh con tuberías iban sin
`pipefail` (`nm | grep`, `ls | sort | tail` para el runtime pack,
que podía quedar vacío y fallar lejos). Corregido ios.yml:215
(tree.sha contra `xlate_tree.py` recalculado del clon completo de
build, exactamente 1 copia de cada pieza), `set -o pipefail` en
Comprobar export y en la sonda, `PACK` no vacío afirmado, y
timeouts por paso en los cuellos caros (brew 15, cargo 30+30,
packer 30, xcodebuild 60, publishes dmsh 40×3).

## 100. host_msl, versión temprana y cierre

Hallazgos menores: de `host_msl_gen.h` se imprimían SDK/compilador
pero solo se afirmaba compilador ≠ none si había toolchain; y la
versión se afirmaba al final, tras compilar todo. Corregido:
`HOST_MSL_SDK "iphoneos"` exacto y nº de fuentes embebidas = nº de
`.metal` (23 hoy), y `MARKETING_VERSION` = VERSION upstream +
entitlement en project.yml afirmados en el paso de proyecto al día
(barato, antes de cargo/packer/compile).

Verificación hecha en esta VM: YAML del workflow parseado (24+15
pasos), `bash -n` de todos los bloques `run` sin errores,
py_compile de las tres herramientas, generador regenerado y
`--check` verde (494 fuentes), manifiesto parseado por el
`leer_manifiesto` nuevo (3.571 filas), regex de secretos sin falsos
positivos, y simulaciones en /tmp de los asserts de IPA,
secciones/rpath y nm definidos. `ci_reunir_motor.py --check` ahora
falla por ediciones paralelas de otros frentes (18 propios con hash
distinto y `engine/kits/target/` presente), no por este frente: el
coordinador regenera manifiesto y ci-repo al cierre. Sin compilar
Swift/Mach-O en esta VM: la CI decide, 10 análisis por fallo.

Pendientes declarados: SHA-256 del tarball CPython y versión de
xcodegen por brew (pasada 82), caché NuGet dmsh (83), escena TV de
Info.plist en dispositivo (97), y en el iPhone: que LiveContainer
conserve Increased Memory Limit tras refirmar, que los embebidos
sin firmar carguen y la sonda JIT/memoria con números.
