#!/usr/bin/env python3
"""Reúne engine/ en CI desde los upstream fijados (tanda 7).

El repo que se sube a GitHub lleva solo código nuestro (la app SwiftUI,
tools/, audit/ y los archivos propios/modificados de engine/); el
resto de engine/ (66 MB, miles de archivos) no cabe en la subida por
conector (máx. 2000 archivos / 16 MiB UTF-8). En CI el workflow clona
los dos upstream en los commits fijados abajo y este script copia cada
archivo según tools/motor-origenes.tsv (destino, repo, origen, sha256),
verificando el hash de cada copia. Los archivos marcados «propio» ya
viven en el repo y no se tocan: solo se verifica su hash.

Uso:
    python3 tools/ci_reunir_motor.py                 # reunir (CI)
    python3 tools/ci_reunir_motor.py --check         # sin red: compara
        engine/ actual contra el manifiesto y fuentes-motor.txt
    python3 tools/ci_reunir_motor.py --check --upstream-dir upstream
        además verifica que cada origen existe en el clon local con
        el hash fijado
    python3 tools/ci_reunir_motor.py --generar-manifiesto
        regenera motor-origenes.tsv casando engine/ contra upstream/
        por sha256 (solo al actualizar el motor; revisar el diff)

Origen fijado (el árbol del que se copió engine/ en la tanda 5):
  - Peanuts Native v0.2.3-1 (VERSION 0.2.3), commit posterior a la
    release solo de catálogo: 075173975b2d06fda1cf72c465c8d3d70d5a3538
    https://github.com/igawa6/peanuts-native
  - nxnative: 67b5e6d21c2100f9362bf4fde9692e05b6276059
    https://github.com/seedds/nxnative
"""
import argparse
import hashlib
import os
import re
import shutil
import sys

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFIESTO = os.path.join(RAIZ, "tools", "motor-origenes.tsv")
FUENTES = os.path.join(RAIZ, "engine", "manifests", "fuentes-motor.txt")

REPOS = {
    "peanuts-native": {
        "url": "https://github.com/igawa6/peanuts-native",
        "commit": "075173975b2d06fda1cf72c465c8d3d70d5a3538",
        "nota": "Peanuts Native v0.2.3-1 (VERSION 0.2.3)",
    },
    "nxnative": {
        "url": "https://github.com/seedds/nxnative",
        "commit": "67b5e6d21c2100f9362bf4fde9692e05b6276059",
        "nota": "mitad Apple/Metal",
    },
}


def sha256(ruta):
    m = hashlib.sha256()
    with open(ruta, "rb") as f:
        for trozo in iter(lambda: f.read(1 << 20), b""):
            m.update(trozo)
    return m.hexdigest()


def _ruta_segura(ruta, prefijo=""):
    """Ruta relativa sin salir del árbol: sin absolutos, sin
    «..» y, si se pide, bajo el prefijo (engine/). El manifiesto
    es código del repo, pero una fila dañada no debe copiar ni
    verificar archivos fuera del workspace en CI."""
    partes = ruta.split("/")
    return (bool(ruta) and not ruta.startswith("/")
            and "\\" not in ruta
            and all(p not in ("", ".", "..", ".git") for p in partes)
            and (not prefijo or ruta.startswith(prefijo)))


def _componente_symlink(base, ruta_rel):
    """Primer componente de base/ruta_rel que es symlink, o None.

    islink() del archivo final no basta: un directorio intermedio
    symlink (en el clon o en engine/) haría leer/escribir fuera del
    árbol siguiendo su destino.
    """
    actual = base
    for parte in ruta_rel.split("/"):
        actual = os.path.join(actual, parte)
        if os.path.islink(actual):
            return actual
    return None


def leer_manifiesto():
    filas, vistos = [], set()
    with open(MANIFIESTO, encoding="utf-8") as f:
        for numero, linea in enumerate(f, 1):
            linea = linea.rstrip("\n")
            if linea.startswith("#"):
                # La cabecera declara repo+commit: debe casar con
                # REPOS (antes se ignoraba y podía mentir).
                m = re.match(r"# (peanuts-native|nxnative) \S+ commit "
                             r"([0-9a-f]{40})\b", linea)
                if m and REPOS[m.group(1)]["commit"] != m.group(2):
                    raise SystemExit(
                        f"manifiesto línea {numero}: cabecera "
                        f"{m.group(1)} commit {m.group(2)} != REPOS "
                        f"{REPOS[m.group(1)]['commit']}")
                continue
            if not linea:
                continue
            campos = linea.split("\t")
            if len(campos) != 4:
                raise SystemExit(
                    f"manifiesto línea {numero}: se esperaban 4 campos")
            destino, repo, origen, digest = campos
            if not _ruta_segura(destino, "engine/"):
                raise SystemExit(
                    f"manifiesto línea {numero}: destino inseguro {destino!r}")
            if repo != "propio" and repo not in REPOS:
                raise SystemExit(
                    f"manifiesto línea {numero}: repo desconocido {repo!r}")
            if repo != "propio" and not _ruta_segura(origen):
                raise SystemExit(
                    f"manifiesto línea {numero}: origen inseguro {origen!r}")
            if repo == "propio" and origen != "-":
                raise SystemExit(
                    f"manifiesto línea {numero}: propio con origen "
                    f"{origen!r} != '-'")
            if destino in vistos:
                raise SystemExit(
                    f"manifiesto línea {numero}: destino duplicado "
                    f"{destino}")
            vistos.add(destino)
            if not re.fullmatch(r"[0-9a-f]{64}", digest):
                raise SystemExit(
                    f"manifiesto línea {numero}: sha256 no válido")
            filas.append((destino, repo, origen, digest))
    return filas


def archivos_engine():
    out = []
    for dp, _dn, fn in os.walk(os.path.join(RAIZ, "engine")):
        for nombre in fn:
            out.append(os.path.relpath(os.path.join(dp, nombre), RAIZ))
    return sorted(out)


def comprobar(upstream_dir=None):
    """Compara engine/ contra el manifiesto. Devuelve lista de errores."""
    filas = leer_manifiesto()
    errores = []
    destinos = {}
    for destino, repo, origen, digest in filas:
        if destino in destinos:
            errores.append(f"destino duplicado en manifiesto: {destino}")
        destinos[destino] = (repo, origen, digest)
        ruta = os.path.join(RAIZ, destino)
        if os.path.islink(ruta):
            errores.append(f"symlink en engine/ (no se sigue): {destino}")
        elif not os.path.isfile(ruta):
            errores.append(f"falta en engine/: {destino} ({repo}:{origen})")
        elif sha256(ruta) != digest:
            errores.append(f"hash distinto en engine/: {destino}")
        if upstream_dir and repo != "propio":
            fuente = os.path.join(RAIZ, upstream_dir, repo, origen)
            if _componente_symlink(os.path.join(RAIZ, upstream_dir, repo),
                                   origen):
                errores.append(f"symlink en upstream (no se sigue): {repo}:{origen}")
            elif not os.path.isfile(fuente):
                errores.append(f"falta origen upstream: {repo}:{origen} -> {destino}")
            elif sha256(fuente) != digest:
                errores.append(f"hash distinto en upstream: {repo}:{origen} -> {destino}")
    for dp, dn, _fn in os.walk(os.path.join(RAIZ, "engine")):
        for nombre in dn:
            if os.path.islink(os.path.join(dp, nombre)):
                rel = os.path.relpath(os.path.join(dp, nombre), RAIZ)
                if rel != "engine/peanuts/peanuts/rt/include/core/mods":
                    errores.append(f"symlink de carpeta en engine/: {rel}")
    for rel in archivos_engine():
        if rel not in destinos:
            errores.append(f"en engine/ pero no en manifiesto: {rel}")
    # fuentes-motor.txt (lo que compila el target) debe estar cubierto.
    if os.path.isfile(FUENTES):
        vistas = set()
        with open(FUENTES, encoding="utf-8") as f:
            for linea in f:
                linea = linea.strip()
                if not linea or linea.startswith("#"):
                    continue
                if linea in vistas:
                    errores.append(f"fuentes-motor.txt duplicada: {linea}")
                vistas.add(linea)
                if linea not in destinos:
                    errores.append(f"fuentes-motor.txt sin origen: {linea}")
    else:
        errores.append("falta engine/manifests/fuentes-motor.txt")
    enlace = os.path.join(
        RAIZ, "engine/peanuts/peanuts/rt/include/core/mods")
    if not os.path.islink(enlace) or os.readlink(enlace) != "../../mods":
        errores.append("symlink ausente o distinto: "
                       "engine/peanuts/peanuts/rt/include/core/mods -> ../../mods")
    return filas, errores


def reunir(upstream_dir):
    filas = leer_manifiesto()
    copiados = propios = 0
    for destino, repo, origen, digest in filas:
        ruta = os.path.join(RAIZ, destino)
        if repo == "propio":
            if not os.path.isfile(ruta):
                print(f"ERROR: archivo propio ausente del repo: {destino}")
                return 1
            if sha256(ruta) != digest:
                print(f"ERROR: archivo propio modificado: {destino} "
                      f"(repo {sha256(ruta)[:12]}…, "
                      f"manifiesto {digest[:12]}…; falta subir el "
                      f"archivo junto al manifiesto)")
                return 1
            propios += 1
            continue
        fuente = os.path.join(RAIZ, upstream_dir, repo, origen)
        if (_componente_symlink(os.path.join(RAIZ, upstream_dir, repo),
                                origen)
                or _componente_symlink(RAIZ, destino)):
            print(f"ERROR: symlink no admitido: {repo}:{origen} -> {destino}")
            return 1
        if not os.path.isfile(fuente):
            print(f"ERROR: falta origen {repo}:{origen} (¿clon en {upstream_dir}/?)")
            return 1
        if sha256(fuente) != digest:
            print(f"ERROR: hash de origen distinto (¿commit equivocado?): {repo}:{origen}")
            return 1
        os.makedirs(os.path.dirname(ruta), exist_ok=True)
        shutil.copyfile(fuente, ruta)
        if sha256(ruta) != digest:
            print(f"ERROR: copia corrupta: {destino}")
            return 1
        copiados += 1
    # Symlink propio del árbol local (git no lo conserva vía manifiesto):
    # rt/include/core/mods -> ../../mods, para los #include <core/mods/...>.
    enlace = os.path.join(RAIZ, "engine/peanuts/peanuts/rt/include/core/mods")
    os.makedirs(os.path.dirname(enlace), exist_ok=True)
    if os.path.islink(enlace):
        if os.readlink(enlace) != "../../mods":
            print("ERROR: symlink rt/include/core/mods apunta a otro sitio")
            return 1
    elif os.path.exists(enlace):
        print("ERROR: rt/include/core/mods existe y no es el symlink esperado")
        return 1
    else:
        os.symlink("../../mods", enlace)
    print(f"motor reunido: {copiados} archivos copiados de upstream, "
          f"{propios} propios verificados, {len(filas)} en total")
    return 0


def _sufijo_comun(a, b):
    pa, pb = a.split("/"), b.split("/")
    n = 0
    while n < len(pa) and n < len(pb) and pa[-1 - n] == pb[-1 - n]:
        n += 1
    return n


def generar_manifiesto(upstream_dir):
    indice = {}
    for repo in REPOS:
        base = os.path.join(RAIZ, upstream_dir, repo)
        if not os.path.isdir(base):
            print(f"ERROR: no existe {base}")
            return 1
        for dp, dn, fn in os.walk(base):
            dn[:] = [d for d in dn if d != ".git"
                     and not os.path.islink(os.path.join(dp, d))]
            for nombre in fn:
                ruta = os.path.join(dp, nombre)
                # Un symlink upstream indexado generaría una fila
                # que reunir rechaza después: no entra al índice.
                if os.path.islink(ruta):
                    continue
                indice.setdefault(sha256(ruta), []).append(
                    (repo, os.path.relpath(ruta, base)))
    filas = []
    for rel in archivos_engine():
        if os.path.islink(os.path.join(RAIZ, rel)):
            print(f"ERROR: symlink en engine/ al generar: {rel}")
            return 1
        digest = sha256(os.path.join(RAIZ, rel))
        candidatos = indice.get(digest, [])
        if not candidatos:
            filas.append((rel, "propio", "-", digest))
            continue
        preferido = ("nxnative" if rel.startswith("engine/apple/")
                     else "peanuts-native")
        candidatos.sort(key=lambda c: (c[0] != preferido,
                                       -_sufijo_comun(rel, c[1]),
                                       len(c[1]), c[1]))
        repo, origen = candidatos[0]
        filas.append((rel, repo, origen, digest))
    # Aviso anti-deriva (CI #23): regenerar absorbe en silencio un
    # propio reescrito por una herramienta (p. ej. cargo sin --locked
    # tocando Cargo.lock); si ese archivo no entra luego en la lista
    # de subida, CI cae en «archivo propio modificado». Se listan los
    # propios cuyo hash cambia respecto al manifiesto anterior.
    anteriores = {}
    if os.path.isfile(MANIFIESTO):
        for destino, repo, _origen, digest in leer_manifiesto():
            if repo == "propio":
                anteriores[destino] = digest
    cambiados = [rel for rel, repo, _o, digest in filas
                 if repo == "propio" and anteriores.get(rel) != digest]
    # Atómico: interrumpir a mitad no deja el manifiesto truncado.
    temporal = MANIFIESTO + ".tmp"
    with open(temporal, "w", encoding="utf-8", newline="\n") as f:
        f.write("# destino\trepo\torigen\tsha256 — generado por "
                "tools/ci_reunir_motor.py --generar-manifiesto\n")
        for repo, info in REPOS.items():
            f.write(f"# {repo} {info['url']} commit {info['commit']} "
                    f"({info['nota']})\n")
        f.write("# propio = código nuestro/modificado, vive en el repo\n")
        for fila in filas:
            f.write("\t".join(fila) + "\n")
    os.replace(temporal, MANIFIESTO)
    propios = sum(1 for f in filas if f[1] == "propio")
    print(f"manifiesto: {len(filas)} archivos ({propios} propios, "
          f"{len(filas) - propios} de upstream)")
    for rel in cambiados:
        print(f"AVISO: propio nuevo o modificado, subir también: {rel}")
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--check", action="store_true",
                    help="solo comparar engine/ contra el manifiesto")
    ap.add_argument("--generar-manifiesto", action="store_true")
    ap.add_argument("--upstream-dir", default="upstream",
                    help="carpeta con los clones peanuts-native/ y nxnative/")
    args = ap.parse_args()
    os.chdir(RAIZ)
    if args.generar_manifiesto:
        return generar_manifiesto(args.upstream_dir)
    if args.check:
        # Sin --upstream-dir explícito no se exige el clon (CI lo pasa
        # tras clonar; en local basta engine/ contra el manifiesto).
        upstream = args.upstream_dir if "--upstream-dir" in sys.argv else None
        filas, errores = comprobar(upstream)
        for e in errores:
            print("ERROR:", e)
        if errores:
            print(f"check: {len(errores)} diferencias exactas (arriba)")
            return 1
        propios = sum(1 for f in filas if f[1] == "propio")
        print(f"check OK: engine/ = manifiesto ({len(filas)} archivos, "
              f"{propios} propios, hashes exactos) y fuentes-motor.txt cubierto")
        return 0
    rc = reunir(args.upstream_dir)
    if rc:
        return rc
    _filas, errores = comprobar(args.upstream_dir)
    for e in errores:
        print("ERROR:", e)
    return 1 if errores else 0


if __name__ == "__main__":
    sys.exit(main())
