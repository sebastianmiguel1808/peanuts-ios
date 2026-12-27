#!/usr/bin/env python3
"""Genera el catálogo iOS desde los perfiles games/<titleID>/game.tsv de Peanuts Native.

Uso: python3 tools/generar_catalogo.py [ruta-a-peanuts-native]
Salida: ios/PeanutsIOS/catalogo.json
Solo lee metadatos del perfil (nombre, title ID, versiones); ningún archivo de juego.
"""
import json
import pathlib
import sys

raiz = pathlib.Path(__file__).resolve().parent.parent
upstream = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else raiz / "upstream" / "peanuts-native"
games = upstream / "games"
if not games.is_dir():
    sys.exit(f"No existe {games}; clona primero igawa6/peanuts-native")

catalogo = []
for carpeta in sorted(games.iterdir()):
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
    if nombre:
        catalogo.append({"titleID": title_id, "nombre": nombre, "versiones": versiones})

catalogo.sort(key=lambda j: j["nombre"].lower())
salida = raiz / "ios" / "PeanutsIOS" / "catalogo.json"
salida.write_text(json.dumps(catalogo, ensure_ascii=False, indent=1) + "\n")
print(f"{len(catalogo)} juegos -> {salida}")
