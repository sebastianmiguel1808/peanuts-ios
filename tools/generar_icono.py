#!/usr/bin/env python3
"""Genera el icono de la app: cacahuete simple sobre crema, 1024x1024.

Escribe ios/PeanutsIOS/Assets.xcassets/AppIcon.appiconset/ con el PNG
(sin canal alfa: actool lo exige para el icono) y su Contents.json.
Determinista: misma salida en cada ejecución. Requiere Pillow.

Uso: python3 tools/generar_icono.py
"""
import json
import math
import os
import random

from PIL import Image, ImageChops, ImageDraw, ImageFilter

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DESTINO = os.path.join(RAIZ, "ios", "PeanutsIOS", "Assets.xcassets",
                       "AppIcon.appiconset")
LADO = 1024
CREMA = (255, 243, 214)
CASCARA = (217, 160, 91)
CASCARA_OSCURA = (138, 90, 43)
PUNTO = (176, 116, 54)


def cacahuete():
    """Cacahuete vertical en capa transparente, para girarlo un poco."""
    cx = LADO // 2
    # Dos lóbulos (arriba algo menor) unidos por la cintura central.
    lobulos = [(cx - 190, 150, cx + 190, 560),   # superior
               (cx - 215, 440, cx + 215, 900)]   # inferior
    # Silueta = unión de los lóbulos; el contorno es la banda entre la
    # silueta y su erosión, así la cintura queda limpia sin líneas de
    # unión entre elipses.
    mascara = Image.new("L", (LADO, LADO), 0)
    dm = ImageDraw.Draw(mascara)
    for caja in lobulos:
        dm.ellipse(caja, fill=255)
    interior = mascara.filter(ImageFilter.MinFilter(23))
    capa = Image.new("RGBA", (LADO, LADO), (0, 0, 0, 0))
    capa.paste(Image.new("RGBA", (LADO, LADO), CASCARA + (255,)),
               (0, 0), mascara)
    capa.paste(Image.new("RGBA", (LADO, LADO), CASCARA_OSCURA + (255,)),
               (0, 0), ImageChops.subtract(mascara, interior))
    # Textura de cáscara: puntos deterministas dentro del interior.
    puntos = Image.new("RGBA", (LADO, LADO), (0, 0, 0, 0))
    d = ImageDraw.Draw(puntos)
    rng = random.Random(20261227)
    for x0, y0, x1, y1 in lobulos:
        for _ in range(170):
            ang = rng.uniform(0, 2 * math.pi)
            radio = math.sqrt(rng.uniform(0, 0.8))
            x = (x0 + x1) / 2 + radio * (x1 - x0) / 2 * math.cos(ang)
            y = (y0 + y1) / 2 + radio * (y1 - y0) / 2 * math.sin(ang)
            r = rng.uniform(4, 8)
            d.ellipse([x - r, y - r, x + r, y + r], fill=PUNTO + (255,))
    capa.paste(puntos, (0, 0),
               ImageChops.multiply(puntos.split()[3], interior))
    return capa.rotate(18, resample=Image.BICUBIC, center=(cx, LADO // 2))


def main():
    icono = Image.new("RGB", (LADO, LADO), CREMA)
    capa = cacahuete()
    icono.paste(capa, (0, 0), capa)
    os.makedirs(DESTINO, exist_ok=True)
    icono.save(os.path.join(DESTINO, "AppIcon-1024.png"))
    contenidos = {
        "images": [{"filename": "AppIcon-1024.png", "idiom": "universal",
                    "platform": "ios", "size": "1024x1024"}],
        "info": {"author": "xcode", "version": 1},
    }
    with open(os.path.join(DESTINO, "Contents.json"), "w",
              encoding="utf-8") as f:
        json.dump(contenidos, f, indent=2)
        f.write("\n")
    with open(os.path.join(os.path.dirname(DESTINO), "Contents.json"),
              "w", encoding="utf-8") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)
        f.write("\n")
    print("escrito", os.path.relpath(DESTINO, RAIZ))


if __name__ == "__main__":
    main()
