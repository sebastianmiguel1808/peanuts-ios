#!/usr/bin/env python3
"""Harness local del frente 4/5 (superficie): sin Swift en esta máquina,
comprueba el formato .pnc v2 contra la especificación de Pnc.java /
ControlsDoc.java (zip stored como escribe FormatoPncV2, zip deflate como
escribe el original, CRC, límites y forma de controls.json), la lógica
de pasos de SetupSteps.java y, con clang, la lectura de tablas por
sección estilo plat_table. No prueba el código Swift: eso lo hace CI."""
import binascii
import io
import json
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

fallos = []


def comprueba(nombre, condicion):
    print(("OK  " if condicion else "FALLO ") + nombre)
    if not condicion:
        fallos.append(nombre)


# --- controls.json según ControlsDoc/Pnc v2 ---
layout = {
    "format": "peanuts-controls", "version": 1, "name": "Mi disposición",
    "look": {"preset": "default", "base": None, "colors": {}},
    "screens": {"20x9": {"controls": [
        {"id": i, "kind": k, "x": 0.1, "y": 0.2, "size": 1, "shown": True,
         **({"presses": [i]} if k == "button" and i not in ("home", "capture") else {}),
         **({"stick": "left", "mode": "fixed"} if i == "stick_l" else {}),
         **({"stick": "right", "mode": "swipe"} if i == "stick_r" else {})}
        for i, k in [("zl", "button"), ("l", "button"), ("zr", "button"),
                     ("r", "button"), ("minus", "button"), ("plus", "button"),
                     ("stick_l", "stick"), ("dpad", "dpad"), ("l3", "button"),
                     ("a", "button"), ("b", "button"), ("x", "button"),
                     ("y", "button"), ("stick_r", "stick"), ("r3", "button"),
                     ("home", "home"), ("capture", "capture")]
    ] + [{"id": "extra1", "kind": "button", "presses": ["zl", "zr"],
          "x": 0.5, "y": 0.5, "size": 1, "shown": True}]}},
}
controls = {
    "format": "peanuts-controls", "version": 2, "revision": 4,
    "layout": layout,
    "settings": {"opacity": 0.85, "haptics": True, "button": True,
                 "hide_after": 0, "grid": True, "invert_y": False,
                 "swipe": 1.0, "haptic_strength": 0.6, "backdrop": "none"},
    "games": {"0100000000010000": {"settings": {"opacity": 0.5}}},
    "campo_de_una_version_futura": {"se": "conserva"},
}
controls_json = json.dumps(controls, sort_keys=True).encode()

# Zip deflate como el ZipOutputStream del original -> se lee igual.
buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("controls.json", controls_json)
    z.writestr("skins/mi-skin/skin.json", b"{}")
    z.writestr("editor/backdrop.jpg", b"\xff\xd8\xff\xe0")
datos_deflate = buf.getvalue()
with zipfile.ZipFile(io.BytesIO(datos_deflate)) as z:
    comprueba("zip deflate: controls.json presente",
              z.read("controls.json") == controls_json)
    comprueba("zip deflate: método 8 en controls.json",
              z.getinfo("controls.json").compress_type == zipfile.ZIP_DEFLATED)

# Zip stored como escribe ZipPnc (cabecera local + central + fin).
def zip_stored(entradas):
    salida, central = b"", b""
    for nombre, datos in entradas:
        nombre_b = nombre.encode()
        crc = binascii.crc32(datos) & 0xFFFFFFFF
        desplazamiento = len(salida)
        salida += struct.pack("<IHHHHHIIIHH", 0x04034B50, 20, 0x0800, 0, 0,
                              0x21, crc, len(datos), len(datos),
                              len(nombre_b), 0) + nombre_b + datos
        central += struct.pack("<IHHHHHHIIIHHHHHII", 0x02014B50, 20, 20,
                               0x0800, 0, 0, 0x21, crc, len(datos),
                               len(datos), len(nombre_b), 0, 0, 0, 0, 0,
                               desplazamiento) + nombre_b
    inicio = len(salida)
    salida += central
    salida += struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, len(entradas),
                          len(entradas), len(central), inicio, 0)
    return salida

datos_stored = zip_stored([("controls.json", controls_json),
                           ("skins/mi-skin/a.png", b"\x89PNG")])
with zipfile.ZipFile(io.BytesIO(datos_stored)) as z:
    comprueba("zip stored: zipfile lo lee y el CRC casa",
              z.read("controls.json") == controls_json
              and z.testzip() is None)
comprueba("CRC32 vector conocido (123456789 -> 0xCBF43926)",
          binascii.crc32(b"123456789") & 0xFFFFFFFF == 0xCBF43926)
comprueba("inflate crudo de zlib casa con deflate de zip",
          zlib.decompress(zlib.compress(controls_json)[2:-4], -15)
          == controls_json)

# Forma y límites de la especificación.
raiz = json.loads(controls_json)
comprueba("controls.json: format/version/revision",
          raiz["format"] == "peanuts-controls" and raiz["version"] == 2
          and raiz["revision"] == 4)
ids = [c["id"] for c in raiz["layout"]["screens"]["20x9"]["controls"]]
comprueba("layout: 17 controles + extra1, sin duplicados",
          len(ids) == 18 and len(set(ids)) == 18)
comprueba("settings: claves conocidas del original",
          set(raiz["settings"]) <= {
              "mode", "button", "hide_after", "scale", "opacity", "fit",
              "haptics", "haptic_feel", "haptic_own", "haptic_strength",
              "beside", "stick_l", "stick_r", "invert_y", "invert_x",
              "swipe", "skin", "grid", "grid_size", "backdrop"})

# --- SetupSteps.java: bienvenida + 5, opcionales, canFinish ---
COUNTED = ["access", "keys", "firmware", "games", "kits"]
def done(paso, st):
    return {"access": st["access"], "keys": st["keys"],
            "firmware": st["firmware"], "games": st["gameFolders"] > 0,
            "kits": st["kits"]}.get(paso, False)
def optional(paso):
    return paso in ("keys", "firmware")
def can_finish(st):
    return st["gameFolders"] > 0
def can_go_on(paso, st):
    if paso == "access":
        return st["access"]
    return paso != "games" or st["gameFolders"] > 0

st = dict(access=True, keys=False, firmware=False, gameFolders=0, kits=False)
comprueba("setup: sin carpeta no se termina ni se sigue de juegos",
          not can_finish(st) and not can_go_on("games", st))
comprueba("setup: Más tarde solo en claves/firmware",
          optional("keys") and optional("firmware")
          and not optional("access") and not optional("games")
          and not optional("kits"))
st["gameFolders"] = 1
comprueba("setup: con carpeta se puede terminar; kits cuenta al responder",
          can_finish(st) and not done("kits", st))
st["kits"] = True
comprueba("setup: los 5 pasos contados", len(COUNTED) == 5 and done("kits", st))

# --- Tablas por sección (plat_table en ELF; en Mach-O getsectiondata) ---
codigo_c = r"""
#include <stdio.h>
#include <string.h>
typedef struct { const char *name; void *fn; const char *why; } hle_force_ent;
static int uno(void) { return 1; }
static int dos(void) { return 2; }
#define TABLA(nombre) __attribute__((used, retain, section(#nombre)))
TABLA(pnamiibo) static const hle_force_ent e_uno = {"_ZN2nn3nfp1", (void *)uno, "x"};
TABLA(pnamiibo) static const hle_force_ent e_dos = {"_ZN2nn3nfc2", (void *)dos, "y"};
TABLA(pnforce) static const hle_force_ent e_tres = {"socket", (void *)uno, "z"};
extern const char __start_pnamiibo[], __stop_pnamiibo[];
extern const char __start_pnforce[], __stop_pnforce[];
static const void *plat_table(const char *name, unsigned long *size) {
    const char *b = 0, *e = 0;
    if (!strcmp(name, "pnamiibo")) { b = __start_pnamiibo; e = __stop_pnamiibo; }
    else if (!strcmp(name, "pnforce")) { b = __start_pnforce; e = __stop_pnforce; }
    *size = b ? (unsigned long)(e - b) : 0;
    return b;
}
int main(void) {
    unsigned long sz; const hle_force_ent *t =
        (const hle_force_ent *)plat_table("pnamiibo", &sz);
    unsigned n = t ? (unsigned)(sz / sizeof *t) : 0;
    int hallado = 0;
    for (unsigned i = 0; i < n; i++)
        if (!strcmp(t[i].name, "_ZN2nn3nfc2")) hallado = ((int (*)(void))t[i].fn)();
    unsigned long sz2; const hle_force_ent *f =
        (const hle_force_ent *)plat_table("pnforce", &sz2);
    printf("pnamiibo=%u pnforce=%lu hallado=%d\n", n,
           f ? sz2 / sizeof *f : 0, hallado);
    return !(n == 2 && sz2 / sizeof *f == 1 && hallado == 2);
}
"""
with tempfile.TemporaryDirectory() as tmp:
    fuente = Path(tmp) / "tablas.c"
    fuente.write_text(codigo_c)
    r = subprocess.run(["clang", "-o", str(Path(tmp) / "tablas"),
                        str(fuente)], capture_output=True, text=True)
    if r.returncode == 0:
        r = subprocess.run([str(Path(tmp) / "tablas")],
                           capture_output=True, text=True)
        print("     " + r.stdout.strip())
        comprueba("tablas C: pnamiibo=2 pnforce=1 por plat_table",
                  r.returncode == 0)
    else:
        print(r.stderr)
        comprueba("tablas C: compila", False)

print("\n%d fallo(s)" % len(fallos))
sys.exit(1 if fallos else 0)
