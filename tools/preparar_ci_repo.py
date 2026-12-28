#!/usr/bin/env python3
"""Prepara ci-repo/: lo único que se sube a GitHub (tanda 7).

La subida por conector admite máx. 2000 archivos y 16 MiB UTF-8, y
engine/ entero pesa 66 MB. El repo lleva solo código nuestro: ios/,
tools/, audit/, .github/, los archivos «propio» de engine/ según
tools/motor-origenes.tsv y las licencias (GPL, MIT de nxnative y
NOTICE). El único binario admitido es el PNG del icono de la app.
El workflow clona Peanuts
v0.2.3-1 y nxnative en commits fijados y reconstruye engine/ con
tools/ci_reunir_motor.py verificando hashes.

Uso: python3 tools/preparar_ci_repo.py   (reconstruye ci-repo/ entero)
Sale 1 si se supera algún límite o aparece un binario/secreto/juego.
"""
import hashlib
import os
import re
import shutil
import sys

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DESTINO = os.path.join(RAIZ, "ci-repo")
MAX_ARCHIVOS = 2000
MAX_BYTES = 16 * 1024 * 1024

README = """# Peanuts Native para iOS

Traducción de Peanuts Native v0.2.3-1 (Android) para que haga
exactamente lo mismo en iOS, con la interfaz en español, para
instalar sin firmar en LiveContainer. Solo cambian las adaptaciones
que iOS obliga: Metal en vez de Vulkan/Turnip, el companion como
panel en una pantalla y los selectores de archivos de iOS.

## Qué hay en este repo (y qué no)

Solo código nuestro: la app SwiftUI en español (`ios/`), herramientas
(`tools/`), auditorías (`audit/`) y los archivos propios/modificados
del motor. El motor completo no se sube: el workflow de CI clona
Peanuts Native y nxnative en commits fijados y reconstruye `engine/`
archivo a archivo según `tools/motor-origenes.tsv`, verificando el
sha256 de cada copia (`tools/ci_reunir_motor.py`).

**Sin juegos, sin claves, sin firmware.** Como el original, cada
jugador aporta los archivos de su propia consola; nunca salen del
iPhone y nada se descarga sin su permiso.

## Licencia

GPL-3.0-or-later (ver `LICENSE` y el aviso en `NOTICE`), como
Peanuts Native. La mitad Apple/Metal viene de nxnative (MIT, ver
`LICENSE-MIT-nxnative`) y los terceros vendored conservan cada uno
su licencia.

## Compilar

GitHub Actions (`workflow_dispatch` o push): clona upstream fijado,
reúne el motor, regenera `schema_stamp.h` y `host_msl_gen.h`, pasa los
tests Rust de kits `.pnk`, compila `libpeanuts_kits.a` y la app sin
firmar en macOS, y sube `PeanutsNative-iOS.ipa` y `build.log` como
artefactos.
"""

SECRETOS = re.compile(
    r"BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY|ghp_[A-Za-z0-9]{20,}"
    r"|gh[ousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}"
    r"|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}")
# .keys: prod.keys y cualquier archivo de claves (root_keys.toml
# es la lista pública de raíces de kits y no lleva esta extensión).
PROHIBIDOS = (".nsp", ".xci", ".nsz", ".xcz", ".ipa", ".nup", ".pnk",
              ".keys", ".p12", ".mobileprovision", ".keystore")


def propios():
    """{destino: sha256} de los archivos propios según el manifiesto."""
    out = {}
    with open(os.path.join(RAIZ, "tools", "motor-origenes.tsv"),
              encoding="utf-8") as f:
        for linea in f:
            if linea.startswith("#") or not linea.strip():
                continue
            destino, repo, _origen, digest = linea.rstrip("\n").split("\t")
            if repo == "propio":
                out[destino] = digest
    return out


def sha256(ruta):
    m = hashlib.sha256()
    with open(ruta, "rb") as f:
        for trozo in iter(lambda: f.read(1 << 20), b""):
            m.update(trozo)
    return m.hexdigest()


def gitignore(lista_propios):
    lineas = [
        "# Generado por tools/preparar_ci_repo.py (tanda 7)",
        "# Upstream y motor reunido en CI: no se suben, se reconstruyen",
        "upstream/",
        "build.log",
        "linkmap.txt",
        "ios/build/",
        "ios/Payload/",
        "ios/*.xcodeproj/",
        ".DS_Store",
        "*.ipa",
        "engine/kits/target/",
        "__pycache__/",
        "engine/**",
    ]
    # Des-ignorar los directorios padre y cada archivo propio.
    dirs = set()
    for ruta in lista_propios:
        partes = ruta.split("/")[:-1]
        for i in range(1, len(partes) + 1):
            dirs.add("/".join(partes[:i]))
    for d in sorted(dirs):
        lineas.append(f"!{d}/")
    for ruta in sorted(lista_propios):
        lineas.append(f"!{ruta}")
    return "\n".join(lineas) + "\n"


def main():
    os.chdir(RAIZ)
    if os.path.isdir(DESTINO):
        shutil.rmtree(DESTINO)
    os.makedirs(DESTINO)
    mapa_propios = propios()
    lista_propios = sorted(mapa_propios)
    # Deriva silenciosa (CI #23): una herramienta (cargo sin --locked)
    # reescribió un propio, el manifiesto regenerado absorbió el hash
    # nuevo y la lista de subida a mano lo omitió: el repo quedó con el
    # archivo viejo y el manifiesto nuevo. Aquí se exige que cada
    # propio local case byte a byte con el manifiesto antes de copiar,
    # y la copia en ci-repo/ se verifica igual al final.
    deriva = [f"propio local != manifiesto: {ruta} "
              f"(local {sha256(os.path.join(RAIZ, ruta))[:12]}…, "
              f"manifiesto {digest[:12]}…); regenera el manifiesto y "
              f"sube también este archivo"
              for ruta, digest in mapa_propios.items()
              if not os.path.isfile(os.path.join(RAIZ, ruta))
              or sha256(os.path.join(RAIZ, ruta)) != digest]
    if deriva:
        for e in deriva:
            print("ERROR:", e)
        return 1
    copiar = []
    for base in ("ios", "tools", "audit", ".github"):
        for dp, dn, fn in os.walk(base):
            # Artefactos locales de build (ver .gitignore): no se suben.
            dn[:] = [d for d in dn if d != "__pycache__"
                     and not d.endswith(".xcodeproj")
                     and d not in ("build", "Payload")]
            for nombre in fn:
                ruta = os.path.join(dp, nombre)
                # Un symlink se copiaría siguiendo su destino,
                # también fuera del repo: no entra nunca.
                if os.path.islink(ruta):
                    print(f"ERROR: symlink no admitido en la subida: "
                          f"{os.path.relpath(ruta, RAIZ)}")
                    return 1
                if nombre != ".DS_Store":
                    copiar.append(os.path.relpath(ruta, RAIZ))
    copiar += lista_propios
    for rel in sorted(copiar):
        destino = os.path.join(DESTINO, rel)
        os.makedirs(os.path.dirname(destino), exist_ok=True)
        shutil.copyfile(os.path.join(RAIZ, rel), destino)
    # Licencias en la raíz (textos íntegros de los originales): GPL de
    # Peanuts, su NOTICE y la MIT de la mitad Apple/Metal de nxnative.
    for origen, nombre in (
            (os.path.join("engine", "peanuts", "LICENSE"), "LICENSE"),
            (os.path.join("engine", "peanuts", "NOTICE"), "NOTICE"),
            (os.path.join("engine", "apple", "LICENSE"),
             "LICENSE-MIT-nxnative")):
        shutil.copyfile(os.path.join(RAIZ, origen),
                        os.path.join(DESTINO, nombre))
    with open(os.path.join(DESTINO, "README.md"), "w", encoding="utf-8") as f:
        f.write(README)
    with open(os.path.join(DESTINO, ".gitignore"), "w", encoding="utf-8") as f:
        f.write(gitignore(lista_propios))

    # Verificación: conteo, tamaño, UTF-8, binarios, secretos, juegos.
    archivos, total, errores = [], 0, []
    for dp, _dn, fn in os.walk(DESTINO):
        for nombre in fn:
            ruta = os.path.join(dp, nombre)
            rel = os.path.relpath(ruta, DESTINO)
            datos = open(ruta, "rb").read()
            archivos.append(rel)
            total += len(datos)
            if rel.lower().endswith(".png"):
                # Único binario admitido: el icono de la app.
                if not datos.startswith(b"\x89PNG\r\n\x1a\n"):
                    errores.append(f"PNG sin cabecera PNG: {rel}")
                continue
            try:
                texto = datos.decode("utf-8")
            except UnicodeDecodeError:
                errores.append(f"no UTF-8/binario: {rel}")
                continue
            if "\x00" in texto:
                errores.append(f"binario (NUL): {rel}")
            if SECRETOS.search(texto):
                errores.append(f"posible secreto: {rel}")
            if rel.lower().endswith(PROHIBIDOS) or nombre == "prod.keys":
                errores.append(f"juego/clave prohibido: {rel}")
    for ruta, digest in mapa_propios.items():
        copia = os.path.join(DESTINO, ruta)
        if not os.path.isfile(copia) or sha256(copia) != digest:
            errores.append(f"propio en ci-repo/ != manifiesto: {ruta}")
    if len(archivos) > MAX_ARCHIVOS:
        errores.append(f"{len(archivos)} archivos > {MAX_ARCHIVOS}")
    if total > MAX_BYTES:
        errores.append(f"{total} bytes > {MAX_BYTES}")
    for e in errores:
        print("ERROR:", e)
    print(f"ci-repo/: {len(archivos)} archivos, {total} bytes "
          f"({total / 1048576:.2f} MiB) de máx. {MAX_ARCHIVOS} archivos / "
          f"16 MiB; propios de engine/: {len(lista_propios)}")
    return 1 if errores else 0


if __name__ == "__main__":
    sys.exit(main())
