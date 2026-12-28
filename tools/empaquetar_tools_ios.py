#!/usr/bin/env python3
"""Empaqueta tools.zip del packer iOS, espejo de nxPackTools de
app/build.gradle del original (APK bundled: perfiles completos en el
zip, sin descargar nada para construir).

    python3 tools/empaquetar_tools_ios.py --upstream upstream/peanuts-native \
        --salida ios/PeanutsIOS/pack

Escribe <salida>/tools.zip y <salida>/version.txt (digest de los dos
zips cuando python.zip ya está, como nxPackAssets). Falla ruidosamente
si falta cualquier pieza que el packer en dispositivo necesita: una
IPA sin rewriter/split/perfiles no debe salir fingiendo que construye.
"""
import argparse
import hashlib
import os
import sys
import zipfile
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent

# Includes de nxPackTools (build.gradle), forma bundled. Lo que no
# viaja a iOS: la cadena Vulkan (vk_android_*.py entra porque
# pack_android.py la importa al cargarse, pero nunca se ejecuta: la
# etapa de shaders de pack_ios.py no la llama), binarios Mac
# (dmsh_xlate_bin, spirv_cross_bin) y notas de desarrollo.
INCLUIR = [
    "packer/formats/*.py",
    "scripts/pack_android.py", "scripts/pack_dump.py",
    "scripts/dump_layout.py", "scripts/nsp_extract.py",
    "scripts/nup_meta.py", "scripts/log_digest.py",
    "scripts/packer_env.py",
    "packer/*.py", "games/*.py", "engine/gfx/nvn/*.h",
    "engine/peanuts/profile/mod_memory.tsv",
    "engine/peanuts/profile/gen_runtime_profile.py",
    "peanuts-docs/reference/env_switches.tsv",
    "peanuts-docs/reference/env_gates_retired.tsv",
    "engine/peanuts/nsp_romfs.py",
    "engine/peanuts/reuse/*.py", "engine/peanuts/reuse/equiv.tsv",
    "engine/peanuts/mods/*.py",
    "packer/rewriter_equiv/*",
    "packer/sdk_patches.tsv",
    "games/*/patches.py", "games/*/patches.tsv",
    "packer/*.lock", "packer/vk_android_same.tsv",
    "packer/dmsh_chain_same.tsv",
    "packer/dmsh_xlate/Program.cs", "packer/dmsh_xlate/*.csproj",
    "third_party/ryujinx/src/**/*.cs",
    "third_party/ryujinx/src/**/*.csproj",
    "packer/dmsh_xlate_android/*.cs", "packer/dmsh_xlate_android/*.csproj",
    "packer/vk_android_spv_native/spvn.c",
    "packer/rwspin_native/rwspin.c",
    "kits/signing-key.pub",
    # Licencias de lo que viaja compilado o en el zip (Ryujinx
    # del traductor, zbic): el IPA no debe llevar el código sin
    # su aviso.
    "third_party/ryujinx/LICENSE.txt",
    "third_party/ryujinx/COPYING.GPL-3.0",
    "third_party/zstd-zbic/LICENSE",
]
# Perfiles completos (bundled), menos lo que build.gradle excluye.
EXCLUIR_JUEGO = ("README.md", "vk_prewarm.bin", "vk_programs.bin",
                 "pc_build.tsv", "thread_cuts.py")
OBLIGATORIOS = [
    "scripts/pack_ios.py", "scripts/pack_android.py",
    "scripts/pack_dump.py", "games/game.py",
    "packer/patch_nso.py", "packer/shader_split.py",
    "packer/dmsh_build.py", "packer/dmsh_chain.py",
    "packer/nso.py", "packer/sdk_patches.tsv",
]


def reunir(upstream):
    archivos = {}   # ruta en el zip -> ruta en disco
    for patron in INCLUIR:
        for f in sorted(upstream.glob(patron)):
            if f.is_symlink():
                raise SystemExit(f"symlink no admitido en tools.zip: {f}")
            if f.is_file() and "__pycache__" not in f.parts:
                archivos[f.relative_to(upstream).as_posix()] = f
    juegos = upstream / "games"
    perfiles = 0
    for juego in sorted(juegos.iterdir()):
        # Un enlace a carpeta se recorría entero: los archivos de
        # dentro no son symlink y entraban desde fuera del upstream.
        if juego.is_symlink():
            raise SystemExit(f"symlink no admitido en tools.zip: {juego}")
        if not juego.is_dir() or len(juego.name) != 16:
            continue
        if not (juego / "game.tsv").is_file():
            continue
        perfiles += 1
        for f in sorted(juego.rglob("*")):
            if f.is_symlink():
                raise SystemExit(f"symlink no admitido en tools.zip: {f}")
            if not f.is_file() or f.name in EXCLUIR_JUEGO:
                continue
            rel = f.relative_to(upstream)
            if "mod_ports" in rel.parts or "__pycache__" in rel.parts:
                continue
            archivos[rel.as_posix()] = f
    # Nuestro pack_ios.py va como scripts/pack_ios.py: pack_android.py
    # calcula REPO como el padre de scripts/, así que el árbol
    # desempaquetado se comporta como el repo del original.
    archivos["scripts/pack_ios.py"] = RAIZ / "tools" / "pack_ios.py"
    return archivos, perfiles


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--upstream", required=True)
    ap.add_argument("--salida", required=True)
    a = ap.parse_args()
    upstream = Path(a.upstream).resolve()
    salida = Path(a.salida)
    salida.mkdir(parents=True, exist_ok=True)
    archivos, perfiles = reunir(upstream)
    if perfiles < 100:
        print(f"ERROR: solo {perfiles} perfiles en {upstream}/games; "
              "tools.zip bundled debe llevarlos todos", file=sys.stderr)
        return 1
    for obligatorio in OBLIGATORIOS:
        if obligatorio not in archivos:
            print(f"ERROR: falta {obligatorio} para tools.zip", file=sys.stderr)
            return 1
    # Dos nombres que solo difieren en caso son el mismo archivo
    # al desempaquetar en APFS: el segundo pisaría al primero.
    vistos = {}
    for nombre in archivos:
        if nombre.casefold() in vistos:
            print(f"ERROR: {nombre} y {vistos[nombre.casefold()]} son "
                  "el mismo archivo en APFS", file=sys.stderr)
            return 1
        vistos[nombre.casefold()] = nombre
    destino = salida / "tools.zip"
    with zipfile.ZipFile(destino, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for nombre in sorted(archivos):
            info = zipfile.ZipInfo(nombre, date_time=(2026, 1, 1, 0, 0, 0))
            info.create_system = 3      # Unix siempre: zip determinista
            info.external_attr = 0o644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, archivos[nombre].read_bytes())
    # version.txt: digest de python.zip + tools.zip (nxPackAssets);
    # sin python.zip aún, solo tools.zip y se regenera en CI tras él.
    h = hashlib.sha256()
    for nombre in ("python.zip", "tools.zip"):
        f = salida / nombre
        if f.is_file():
            h.update(nombre.encode())
            h.update(f.read_bytes())
    (salida / "version.txt").write_text(h.hexdigest()[:16] + "\n",
                                        encoding="utf-8", newline="\n")
    print(f"tools.zip: {len(archivos)} archivos, {perfiles} perfiles, "
          f"{destino.stat().st_size / 2**20:.1f} MiB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
