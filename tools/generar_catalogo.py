#!/usr/bin/env python3
"""Genera el catálogo iOS desde los perfiles games/<titleID>/game.tsv de Peanuts Native.

Uso: python3 tools/generar_catalogo.py [ruta-a-peanuts-native]
Salida: ios/PeanutsIOS/catalogo.json
Solo lee metadatos del perfil (nombre, title ID, versiones); ningún archivo de juego.
"""
import json
import pathlib
import re
import sys

raiz = pathlib.Path(__file__).resolve().parent.parent
upstream = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else raiz / "upstream" / "peanuts-native"
games = upstream / "games"
if not games.is_dir():
    sys.exit(f"No existe {games}; clona primero igawa6/peanuts-native")

catalogo = []
for carpeta in sorted(games.iterdir()):
    if carpeta.is_symlink():
        continue
    tsv = carpeta / "game.tsv"
    if not tsv.is_file():
        continue
    nombre = None
    title_id = carpeta.name
    versiones = []
    for linea in tsv.read_text(errors="replace").splitlines():
        if linea.startswith("#") or "\t" not in linea:
            continue
        campos = linea.split("\t")
        clave, valor = campos[0].strip(), campos[1].strip()
        if clave == "name":
            nombre = valor
        elif clave == "title_id":
            title_id = valor
        elif clave == "build" and len(campos) > 2:
            versiones.append(campos[2].strip())
    if not nombre:
        continue
    title_id = title_id.upper()
    if not re.fullmatch(r"[0-9A-F]{16}", title_id):
        sys.exit(f"{tsv}: title_id no válido: {title_id!r}")
    if title_id != carpeta.name.upper():
        sys.exit(f"{tsv}: title_id {title_id} != carpeta {carpeta.name}")
    # Versiones sin repetir, en el orden del perfil.
    versiones = list(dict.fromkeys(v for v in versiones if v))
    catalogo.append({"titleID": title_id, "nombre": nombre,
                     "versiones": versiones})

ids = [j["titleID"] for j in catalogo]
if len(ids) != len(set(ids)):
    sys.exit("catálogo con title ID repetidos: no se escribe")
if len(catalogo) < 100:
    sys.exit(f"solo {len(catalogo)} juegos: ¿upstream incompleto?")
catalogo.sort(key=lambda j: (j["nombre"].lower(), j["titleID"]))
salida = raiz / "ios" / "PeanutsIOS" / "catalogo.json"
salida.write_text(json.dumps(catalogo, ensure_ascii=False, indent=1) + "\n",
                  encoding="utf-8", newline="\n")
print(f"{len(catalogo)} juegos -> {salida}")
