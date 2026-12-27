# Corrige todo 01 — Packer completo en dispositivo

Fecha: 2026-12-27. Frente: backend 6 etapas + CPython embebido +
tools.zip + capstone5/lz4/zbic + pack_ios.py + enlace del traductor
NativeAOT en la app. No se subió nada ni se regeneró `ci-repo/`
(coordinador). Diff de workflow aparte en
`audit/corrige-todo/workflow-packer.patch` por si el frente BGTask
toca el mismo archivo.

## Veredicto

El packer ya tiene backend real registrado y cableado de punta a
punta: las 6 etapas ejecutan trabajo del original (importador C,
`patch_nso.py --target apple`, `shader_split.py`, traductor C#
NativeAOT NVN→SPIR-V, pack con `pack.tsv` target ios) en el CPython
3.14 oficial embebido, sin fork/exec y sin JIT, como en Android.
CI deja de tratar el traductor como experimento: `build` lo consume
por `needs`/artefacto y lo enlaza estático; si falta cualquier pieza
(CPython, capstone, lz4, zbic, tools.zip, símbolos), CI cae
ruidosamente en vez de sacar una IPA que finja construir. Lo que
decide CI/dispositivo está listado abajo sin maquillar.

## Contra el original (evidencia)

- Android: CPython 3.14 + `python.zip`/`tools.zip` en assets,
  desempaquetados al primer uso; packer en proceso (`dm_pack.c`,
  runpy, sin fork); helpers C por ctypes (zbic, cra, rwspin);
  capstone 5.0.7 y lz4 4.4.5 fijados por SHA-256 en
  `packer/android/build.sh` (PYV 3.14.6); tools.zip según
  `nxPackTools` de `app/build.gradle`; kits zip con manifiesto
  firmado ECDSA P-256 (`Kits.java`, clave `kits/signing-key.pub`),
  kit = solo datos, `patches.tsv` solo firmado, nada se descarga
  sin permiso, kit fijado durante el build.
- Las tablas grandes (`shader_map.tsv` etc.) viven fuera del repo
  (`kits/tables/` + store, `scripts/tables.py`): un tools.zip
  bundled NO las trae. Por eso el kit firmado descargado (o local)
  es la ruta real para la mayoría de juegos, y sin permiso la etapa
  kit para antes de escribir nada (salida 2 → tarjeta de permiso).
  Comprobado en local: perfil incluido sin `shader_map.tsv` →
  rc=2, nada escrito.
- CPython iOS oficial: XCFramework de python.org (PEP 730, docs
  «Using Python on iOS»: artefacto oficial framework; módulos
  binarios como frameworks en `Frameworks/` con `.fwork`;
  `install_python`/`install_site_packages` de `build/utils.sh`;
  home = subcarpeta `python` del bundle). URL por patrón oficial
  `https://www.python.org/ftp/python/3.14.6/python-3.14.6-iOS-XCframework.tar.gz`
  (misma versión que el Android del original). No se inventó
  SHA-256: CI lo imprime y afirma estructura/Mach-O arm64/minos
  ≤26/símbolo `Py_InitializeFromConfig`/cabeceras; si la URL no
  existe para 3.14.6, `curl -f` tumba CI y hay que subir de versión
  menor (decisión CI, abajo).

## Qué quedó real (archivos)

Nuevos:

- `engine/puente/PackerBackend.h/.c` — backend de las 6 etapas,
  registrado al cargar el motor (constructor + force_load) y con
  raíz `pn_packer_registrar`. Runner espejo de `dm_pack.c` (runpy,
  sin fork/exec, argv/env/cwd/módulos restaurados, interrupción por
  excepción asíncrona al cancelar), desempaquetado ZIP propio
  (stored+deflate, rutas inseguras rechazadas) de `pack/tools.zip`
  a Application Support con marca `version.txt`, home de Python en
  el bundle (`python/`, forma oficial; `python.zip` solo respaldo
  de pruebas), vigilante de log que pasa `progress h t texto` al
  progreso de la etapa y corta Python/nximport al cancelar.
  Importar: nximport C real (claves, fuentes del firmware, modo
  directo NSP/XCI con `nximport_extract_exefs` — cero RomFS
  copiado — o `.nup` con `nximport_write_nup`, verificación de
  `.nup`, carpeta de dump tal cual), registro `importado.tsv`.
  Sin pieza enlazada, la etapa para con el motivo en español.
- `tools/pack_ios.py` — gemelo iOS de `pack_android.py
  --in-process`, reutilizando las piezas del original desde
  tools.zip (`pack_android`, `pack_dump`, `game`, `patch_nso.py
  --target apple` con clave `.apple.key` escrita la última y reuse
  por rewrite key, NROs, `shader_split.py` en proceso con la
  comprobación de mapa del perfil, `dmsh_build.py:job_for` tomado
  por nombre como hace `vk_android_build.py`, traducción por lotes
  de 64 vía `dmsh_xlate_main` por ctypes sobre el binario
  principal, librería `shaders/spv-<DMSH_CHAIN>/` con `.spv` +
  `.res.json` + `inputs.tsv`, `pack.tsv` format 1 target ios).
  Kit: local (solo datos, `.py` = rechazo, topes, `patches.tsv`
  sin firmar solo si es el de la app), incluido completo, o
  descarga con manifiesto ECDSA P-256 verificado en Python puro
  (la stdlib no trae ECDSA) + SHA-256 del kit contra el manifiesto
  + caché + fijado; `patches.py` siempre el de la app.
- `tools/empaquetar_tools_ios.py` — tools.zip espejo de
  `nxPackTools` bundled (2070 archivos, 282 perfiles, 7,3 MiB en
  local) + `scripts/pack_ios.py` + `version.txt`; falla si falta
  una pieza obligatoria o hay <100 perfiles.
- `tools/preparar_packer_ios.sh` — CI macOS: descarga CPython
  3.14.6 XCFramework oficial y capstone 5.0.7/lz4 4.4.5 con los
  SHA-256 del original, compila capstone (solo AArch64) y las
  extensiones lz4 `_version/_block/_frame` para
  arm64-apple-ios26.0, compila zbic/cra/rwspin desde las fuentes
  fijadas del upstream (rwspin con el `RWSPIN_SHA` que
  `patch_nso.py` exige, comprobado) a `libpn_helpers.a`, afirma
  Mach-O arm64/minos/símbolos de cada pieza y genera tools.zip.
- `audit/corrige-todo/01-packer.md` (esto) y
  `audit/corrige-todo/workflow-packer.patch`.

Editados:

- `tools/generar_proyecto_motor.py` (+ `ios/project.yml` y
  `engine/manifests/fuentes-motor.txt` regenerados, 494 fuentes):
  cabeceras Python del XCFramework en HEADER_SEARCH_PATHS,
  recursos `pack/tools.zip` + `pack/version.txt`,
  `Python.xcframework` embebido, enlace `-force_load` de
  `dmsh_xlate.a` + `bootstrapper.o` + soporte NativeAOT +
  `libpn_helpers.a`, símbolos exportados para ctypes
  (`dmsh_xlate_main`, `zbic_*`, `cra_unscramble`, `rws_*`), raíz
  `pn_packer_registrar`.
- `.github/workflows/ios.yml` (solo parte packer/traductor):
  `build` con `needs: dmsh-xlate-ios`; dmsh sin
  `continue-on-error`, soporte/bootstrapper deterministas (la
  sonda de enlace ahora tumba el job si cae) y artefacto con
  `dmsh_xlate.a` + `libdmsh_runtime_support.a` + `bootstrapper.o`;
  build descarga y aplana el artefacto, corre
  `preparar_packer_ios.sh`, tras xcodebuild mete stdlib +
  capstone/lz4 en el .app con `install_python`/
  `install_site_packages` y `libcapstone.dylib` en Frameworks/;
  asserts finales de símbolos del packer en el binario
  (`_dmsh_xlate_main`, `_Py_InitializeFromConfig`,
  `_zbic_decompress`, `_cra_unscramble`, `_rws_source`,
  `_pn_packer_registrar`), archivos del bundle y enlace a
  Python.framework. Capacidades dejan de decir «ausente» porque
  los símbolos débiles resuelven de verdad.
- `tools/motor-origenes.tsv`: 2 filas `propio` (PackerBackend.c/.h)
  con sha256 para el coordinador.

No tocado: Swift (ni ConstructorJuego.swift hizo falta),
`engine/apple/gpb`, vpool, `ci-repo/`.

## Verificación local (Linux, sin Mac)

- `PackerBackend.c` + `ConstructorJuego.c` compilan
  `clang -Wall -Wextra -Werror -fvisibility=hidden` contra
  Python.h del sistema.
- Harness real (backend + constructor + CPython enlazado, bundle
  falso con tools.zip/python.zip): capacidades=12 (Python+backend;
  importador/traductor ausentes en Linux, como debe ser); kit sin
  permiso → `esperando_permiso_kit` → responder no → cancelado sin
  escribir; kit local → etapa kit lista y avance a importar, que
  para veraz («El importador de juegos no está enlazado»).
- `pack_ios.py`: py_compile; kit local válido rc=0 y fijado; kit
  con `.py` rechazado rc=1; sin kit ni permiso rc=2; ECDSA P-256
  verificado contra firma de openssl (acepta válida, rechaza
  alterada); todos los atributos reutilizados de
  `pack_android`/`pack_dump`/`dmsh_chain` existen en el upstream
  fijado (import real desde tools.zip desempaquetado).
- `empaquetar_tools_ios.py` contra upstream: 2070 archivos, 282
  perfiles, 7,3 MiB. `preparar_packer_ios.sh`: `sh -n` OK (la
  ejecución real es macOS/CI). Workflow: YAML válido, `build`
  needs dmsh, dmsh sin continue-on-error. Generador `--check` al
  día.

## Qué decide CI / dispositivo (no verificado aquí)

1. URL del XCFramework 3.14.6 en python.org y su estructura
   interna (`ios-arm64/Python.framework`, `build/utils.sh`,
   firma de `install_site_packages` con 2 o 3 argumentos — el
   workflow prueba ambas). Si 3.14.6 no tiene artefacto iOS, CI
   cae en la descarga y toca subir a la menor que lo tenga.
2. Enlace completo en la app: NativeAOT estático + bootstrapper +
   soporte junto a Python.framework, Rust kits y el motor (símbolos
   duplicados, orden, frameworks). La sonda dmsh prueba el enlace
   aislado; el de la app lo dice la primera CI.
3. XcodeGen: sintaxis `framework: … embed: true codeSign: false`
   y recursos `pack/*.zip` generados antes de `xcodegen generate`.
4. LiveContainer: carga de Python.framework y frameworks de
   módulos binarios sin firmar de origen, `libcapstone.dylib`
   suelto en Frameworks/ (capstone lo busca por nombre/ruta
   relativa), dlopen del binario principal para zbic/cra/rwspin/
   dmsh por ctypes, memoria/calor de un build completo.
5. SPIR-V→MSL→Metal sigue siendo del host al jugar/prewarm
   (SPIRV-Cross + `newLibraryWithSource`): la etapa shaders deja
   la librería SPIR-V en el pack; reconciliar `DMSH_CHAIN` y el
   consumo de `shaders/spv-<chain>/` por el host es del frente
   gráficos/arranque, no se fingió aquí.
6. Descarga de kit real contra la release `kits-0.2` (formato
   exacto de `.sig` y filas del manifiesto) y construcción de un
   juego pequeño entero en el iPhone: la prueba que cierra el
   frente.
