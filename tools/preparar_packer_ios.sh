#!/bin/sh
# Prepara el packer en dispositivo para CI (macOS): CPython 3.14
# oficial iOS + capstone 5 + lz4 + helpers C del original + tools.zip.
# Todo fijado por versión (y SHA-256 donde el original lo fija, en
# packer/android/build.sh) y afirmado: si una pieza no es arm64/iOS
# o no trae sus símbolos, esto cae y no sale una IPA fingiendo.
#
# Uso: sh tools/preparar_packer_ios.sh [upstream/peanuts-native]
# Deja: engine/packer-stage/{Python.xcframework,libpn_helpers.a,
#       libcapstone.dylib,app_packages/} y ios/PeanutsIOS/pack/
#       {tools.zip,version.txt}. El traductor dmsh lo deja el job
#       dmsh-xlate-ios en engine/packer-stage/dmsh/ (artefacto).
set -eu
UPSTREAM=${1:-upstream/peanuts-native}
RAIZ=$(pwd)
STAGE=$RAIZ/engine/packer-stage
DL=$STAGE/dl
mkdir -p "$DL" "$STAGE/app_packages"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CC="xcrun --sdk iphoneos clang -target arm64-apple-ios26.0 -isysroot $SDK"
PYV=3.14.6

falla() { echo "ERROR packer: $1" >&2; exit 1; }
comprueba_macho() { # archivo simbolo
    [ -f "$1" ] || falla "falta $1"
    [ "$(lipo -archs "$1")" = "arm64" ] || falla "$1 no es arm64: $(lipo -archs "$1")"
    MINOS=$(xcrun vtool -show-build "$1" | awk '$1 == "minos" {print $2}')
    echo "$1: arm64, minos $MINOS"
    # 26.0 exacto o anterior: 26.1 ya no arrancaría en iOS 26.0.
    case "$MINOS" in 26.0|2[0-5].*|1[0-9].*) ;; *) falla "$1 minos $MINOS > 26.0";; esac
    if [ -n "${2:-}" ]; then
        nm -gU "$1" | grep -q " _$2\$" || falla "$1 no exporta $2"
    fi
}
descarga() { # url sha256|-
    f=$DL/$(basename "$1")
    # Antes: «[ -f ] || curl && mv» movía un .part viejo sobre la
    # caché buena, y una caché con el hash mal nunca se rebajaba.
    if [ -f "$f" ] && [ "$2" != "-" ] && echo "$2  $f" | shasum -a 256 -c - >/dev/null 2>&1; then
        echo "$f"; return
    fi
    if [ ! -f "$f" ] || [ "$2" != "-" ]; then
        rm -f "$f.part"
        curl -fSL --proto '=https' --tlsv1.2 -o "$f.part" "$1" || falla "no se pudo descargar $1"
        mv "$f.part" "$f"
    fi
    if [ "$2" != "-" ]; then
        # A stderr: stdout es la ruta que captura quien llama.
        echo "$2  $f" | shasum -a 256 -c - >&2 || falla "SHA-256 de $f no coincide"
    else
        shasum -a 256 "$f" >&2
    fi
    echo "$f"
}

# --- CPython 3.14 oficial (XCFramework de python.org, PEP 730) ---
# Misma versión que el Android del original (PYV en su build.sh).
XCF_TAR=$(descarga "https://www.python.org/ftp/python/$PYV/python-$PYV-iOS-XCframework.tar.gz" -)
rm -rf "$STAGE/Python.xcframework" "$STAGE/xcf"
mkdir -p "$STAGE/xcf"
tar -xzf "$XCF_TAR" -C "$STAGE/xcf"
XCF=$(find "$STAGE/xcf" -maxdepth 3 -name Python.xcframework -type d | sort | head -1)
[ -n "$XCF" ] || falla "el tarball de python.org no trae Python.xcframework"
mv "$XCF" "$STAGE/Python.xcframework"
FW=$STAGE/Python.xcframework/ios-arm64/Python.framework
[ -f "$FW/Headers/Python.h" ] || falla "sin Headers/Python.h en el slice ios-arm64"
[ -f "$STAGE/Python.xcframework/build/utils.sh" ] || falla "sin build/utils.sh (install_python) en el XCFramework"
comprueba_macho "$FW/Python" Py_InitializeFromConfig
INC=$FW/Headers

# --- Capstone 5.0.7 y python-lz4 4.4.5 (fijados por el original) ---
CAP_TAR=$(descarga "https://files.pythonhosted.org/packages/dd/9c/28b11f64e2425774efb21c206a6e952cfce6e3e2ef3e4b63cdae32ccd8a5/capstone-5.0.7.tar.gz" \
    796bdd69b05fa124fc2aa2e74b9a0b3d4c4e7f3e02add5e583cf2f3bca282ede)
LZ4_TAR=$(descarga "https://files.pythonhosted.org/packages/57/51/f1b86d93029f418033dddf9b9f79c8d2641e7454080478ee2aab5123173e/lz4-4.4.5.tar.gz" \
    5f0b9e53c1e82e88c10d7c180069363980136b9d7a8306c4dca4f760d60c39f0)
rm -rf "$STAGE/src"; mkdir -p "$STAGE/src"
tar -xzf "$CAP_TAR" -C "$STAGE/src"
tar -xzf "$LZ4_TAR" -C "$STAGE/src"

# Capstone C, solo AArch64 (el rewriter no desensambla otra cosa).
cmake -S "$STAGE/src/capstone-5.0.7/src" -B "$STAGE/build-capstone" \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_OSX_SYSROOT=iphoneos \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON \
    -DCAPSTONE_ARCHITECTURE_DEFAULT=OFF -DCAPSTONE_ARM64_SUPPORT=ON \
    -DCAPSTONE_BUILD_TESTS=OFF -DCAPSTONE_BUILD_CSTOOL=OFF \
    -DCAPSTONE_INSTALL=OFF > "$STAGE/capstone.log"
cmake --build "$STAGE/build-capstone" >> "$STAGE/capstone.log"
CAP_LIB=$(find "$STAGE/build-capstone" -name 'libcapstone*.dylib' | sort | head -1)
[ -n "$CAP_LIB" ] || falla "capstone no produjo libcapstone.dylib (ver capstone.log)"
cp -L "$CAP_LIB" "$STAGE/libcapstone.dylib"
comprueba_macho "$STAGE/libcapstone.dylib" cs_version
# Paquete Python de capstone en app_packages (carga lib/libcapstone.dylib;
# la copia real va también a Frameworks/ en el paso de empaquetado).
rm -rf "$STAGE/app_packages/capstone"
cp -R "$STAGE/src/capstone-5.0.7/capstone" "$STAGE/app_packages/capstone"
# Licencia BSD de capstone junto al paquete que viaja en el IPA.
for lic in "$STAGE/src/capstone-5.0.7"/LICENSE* "$STAGE/src/capstone-5.0.7"/COPYING*; do
    [ -f "$lic" ] && cp "$lic" "$STAGE/app_packages/capstone/"
done
mkdir -p "$STAGE/app_packages/capstone/lib"
cp "$STAGE/libcapstone.dylib" "$STAGE/app_packages/capstone/lib/libcapstone.dylib"

# lz4: _version, block y frame (frame lo exige el split, issue #78
# del original: sin él se perdían 9.693 shaders de Kirby).
L=$STAGE/src/lz4-4.4.5
rm -rf "$STAGE/app_packages/lz4"
mkdir -p "$STAGE/app_packages/lz4/block" "$STAGE/app_packages/lz4/frame"
cp "$L/lz4/__init__.py" "$L/lz4/version.py" "$STAGE/app_packages/lz4/"
cp "$L/lz4/block/__init__.py" "$STAGE/app_packages/lz4/block/"
cp "$L/lz4/frame/"*.py "$STAGE/app_packages/lz4/frame/"
# Licencia BSD de python-lz4 junto al paquete que viaja en el IPA.
for lic in "$L"/LICENSE* "$L"/COPYING*; do
    [ -f "$lic" ] && cp "$lic" "$STAGE/app_packages/lz4/"
done
SFX=cpython-314-arm64-ios.so
EXT="-shared -fPIC -O2 -I$INC -I$L/lz4libs -undefined dynamic_lookup"
# shellcheck disable=SC2086
$CC $EXT -o "$STAGE/app_packages/lz4/_version.$SFX" \
    "$L/lz4/_version.c" "$L/lz4libs/lz4.c" "$L/lz4libs/lz4hc.c"
# shellcheck disable=SC2086
$CC $EXT -o "$STAGE/app_packages/lz4/block/_block.$SFX" \
    "$L/lz4/block/_block.c" "$L/lz4libs/lz4.c" "$L/lz4libs/lz4hc.c"
# shellcheck disable=SC2086
$CC $EXT -o "$STAGE/app_packages/lz4/frame/_frame.$SFX" \
    "$L/lz4/frame/_frame.c" "$L/lz4libs/lz4.c" "$L/lz4libs/lz4hc.c" \
    "$L/lz4libs/lz4frame.c" "$L/lz4libs/xxhash.c"
comprueba_macho "$STAGE/app_packages/lz4/_version.$SFX" PyInit__version
comprueba_macho "$STAGE/app_packages/lz4/block/_block.$SFX" PyInit__block
comprueba_macho "$STAGE/app_packages/lz4/frame/_frame.$SFX" PyInit__frame

# --- Helpers C del original, estáticos en la app ---
# zbic (third_party/zstd-zbic, mismos fuentes/flags que su build.sh),
# cra (packer/cra_unscramble.c) y rwspin (packer/rwspin_native,
# con el SHA que patch_nso.py exige en RWSPIN_SHA).
OBJ=$STAGE/obj; rm -rf "$OBJ"; mkdir -p "$OBJ"
Z=$UPSTREAM/third_party/zstd-zbic
[ -d "$Z" ] || falla "falta $Z en el upstream fijado"
for f in lib/common/debug.c lib/common/error_private.c \
         lib/common/fse_decompress.c lib/common/xxhash.c \
         lib/common/zstd_common.c lib/decompress/huf_decompress.c \
         lib/decompress/zstd_ddict.c lib/decompress/zstd_decompress_block.c \
         zbic/zbic_entropy.c zbic/zbic_frame.c zbic/zbic_ncount.c zbic/zbic.c; do
    # shellcheck disable=SC2086
    $CC -c -O2 -DNDEBUG -fvisibility=hidden \
        -DZSTD_LEGACY_SUPPORT=0 -DZSTD_DISABLE_ASM -DZSTD_TRACE=0 \
        -DDEBUGLEVEL=0 -DZSTDLIB_VISIBLE= -DZSTDERRORLIB_VISIBLE= \
        -DXXH_NAMESPACE=ZBIC_ \
        "$Z/$f" -o "$OBJ/$(basename "$f" .c).o"
done
# shellcheck disable=SC2086
$CC -c -O2 -Wall -Werror "$UPSTREAM/packer/cra_unscramble.c" -o "$OBJ/cra.o"
RW_SHA=$(grep -o "RWSPIN_SHA = '[0-9a-f]*'" "$UPSTREAM/packer/patch_nso.py" | grep -o '[0-9a-f]\{64\}')
[ -n "$RW_SHA" ] || falla "patch_nso.py no nombra RWSPIN_SHA"
REAL_SHA=$(shasum -a 256 "$UPSTREAM/packer/rwspin_native/rwspin.c" | cut -d' ' -f1)
[ "$REAL_SHA" = "$RW_SHA" ] || falla "rwspin.c no es el que patch_nso.py nombra ($REAL_SHA != $RW_SHA)"
# shellcheck disable=SC2086
$CC -c -O2 -std=gnu11 -fvisibility=hidden -DRWS_SOURCE="\"$RW_SHA\"" \
    "$UPSTREAM/packer/rwspin_native/rwspin.c" -o "$OBJ/rwspin.o"
xcrun libtool -static -o "$STAGE/libpn_helpers.a" "$OBJ"/*.o
for simbolo in zbic_decompress zbic_error_name cra_unscramble rws_source rws_heads; do
    nm -gU "$STAGE/libpn_helpers.a" | grep -q " _$simbolo\$" \
        || falla "libpn_helpers.a no trae $simbolo"
done
echo "libpn_helpers.a: zbic/cra/rwspin presentes"

# --- tools.zip (herramientas + perfiles, espejo nxPackTools) ---
python3 tools/empaquetar_tools_ios.py --upstream "$UPSTREAM" \
    --salida ios/PeanutsIOS/pack
[ -f ios/PeanutsIOS/pack/tools.zip ] || falla "sin tools.zip"
[ -f ios/PeanutsIOS/pack/version.txt ] || falla "sin pack/version.txt"
echo "packer preparado: Python $PYV, capstone 5.0.7, lz4 4.4.5, zbic/cra/rwspin, tools.zip"
