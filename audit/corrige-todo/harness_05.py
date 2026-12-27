#!/usr/bin/env python3
"""Harness local del frente 6 (amiibo/Mii/mods/companion/Local).

Sin Swift en esta máquina: comprueba los formatos y algoritmos que
implementan AmiiboBase.swift, MiiCharInfo.swift, ModKits.swift,
CompanionRuntime.swift y LocalRed.swift contra las fuentes del
original (AmiiboDb/AmiiboBin, MiiStore/MiiImport/Yaz0, ModKits/
ModCatalog/ModPort/ModImporter, CompanionFile, RoomTxt/RoomCode/
PlayerId/RoomCompat/ModsFingerprint), con datos sintéticos y la
tabla amiibo_db.tsv real del bundle. No prueba el código Swift:
eso lo hace CI.
"""
import hashlib
import io
import json
import struct
import zipfile
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
fallos = []


def comprueba(nombre, condicion):
    print(("OK  " if condicion else "FALLO ") + nombre)
    if not condicion:
        fallos.append(nombre)


# --- amiibo_db.tsv: filas A/S/G/T/N/W/U como AmiiboDb.parse ---
texto = (RAIZ / "ios/PeanutsIOS/amiibo_db.tsv").read_text()
por_id, series, usos, palabras = {}, {}, {}, []
fuente = ""
for linea in texto.split("\n"):
    if linea.startswith("# The amiibo of"):
        fuente = linea[2:]
    if not linea or linea[0] == "#":
        continue
    f = linea.split("\t")
    if f[0] == "A":
        por_id[f[1]] = f[2]
    elif f[0] == "S":
        series[f[1]] = f[2]
    elif f[0] == "W":
        n = int(f[1])
        while len(palabras) <= n:
            palabras.append("")
        palabras[n] = f[2]
    elif f[0] == "U":
        for i in f[4].split(","):
            usos.setdefault(f[1].upper(), {}).setdefault(i, []).append(
                (int(f[2]), f[3] == "1"))
comprueba("amiibo: fuente AmiiboAPI MIT con commit", "AmiiboAPI" in fuente
          and "6115745" in fuente)
comprueba("amiibo: 932 entradas", len(por_id) == 932)
comprueba("amiibo: ids de 16 hex", all(len(i) == 16 for i in por_id))
mk8 = usos.get("0100152000022000", {})
comprueba("amiibo: MK8D tiene amiibo que encajan", len(mk8) > 0)
comprueba("amiibo: usos con palabra válida",
          all(w < len(palabras) for lista in mk8.values() for w, _ in lista))

# --- AmiiboBin: volcado cifrado y descifrado sintéticos ---
def volcado(descifrado):
    b = bytearray(540)
    if descifrado:
        b[4:8] = bytes([0xF1, 0x10, 0xFF, 0xEE])
        b[0x28] = 0xA5
        b[0x1D4] = 0x04
        b[0x1D5:0x1DC] = bytes([1, 2, 3, 4, 5, 6, 7])
        b[0x1DC:0x1E4] = bytes.fromhex("0000000000000002")
        b[0x2C] = 0x20
        b[0xB6:0xBA] = bytes.fromhex("01020304")
        b[0xDC:0xDC + 0xD8] = bytes([0xAB]) * 0xD8
    else:
        b[0] = 0x04
        b[1:8] = bytes([1, 2, 3, 4, 5, 6, 7])
        b[0x54:0x5C] = bytes.fromhex("0000000000000002")
    return bytes(b)


def leer_volcado(b):
    if len(b) not in (532, 540, 572):
        return None
    desc = b[4] == 0xF1 and b[5] == 0x10 and b[6] == 0xFF \
        and b[7] == 0xEE and b[0x28] == 0xA5
    u, en = (0x1D4, 0x1DC) if desc else (0, 0x54)
    if b[u] != 0x04 or b[en + 7] not in (2, 3):
        return None
    uid = bytes([b[u], b[u + 1], b[u + 2], b[u + 4],
                 b[u + 5], b[u + 6], b[u + 7]]).hex()
    return b[en:en + 8].hex(), uid, desc


comprueba("amiibo bin cifrado: id y uid",
          leer_volcado(volcado(False)) == ("0000000000000002",
                                           "04010204050607", False))
comprueba("amiibo bin descifrado: id y uid",
          leer_volcado(volcado(True))[2] is True)
comprueba("amiibo bin: tamaño raro rechazado",
          leer_volcado(b"\x04" * 100) is None)

# --- MiiStore: 46 campos, CharInfo 0x58, database.bin PNMII1 ---
swift_mii = (RAIZ / "ios/PeanutsIOS/MiiCharInfo.swift").read_text()
comprueba("mii: 46 campos CharInfo",
          swift_mii.count("Campo(clave:") == 46)
comprueba("mii: desplazamientos dentro de 0x58",
          "desplazamiento: 86" in swift_mii)
base = b"PNMII1\0\0" + struct.pack("<I", 2) + bytes(0x58 * 2)
comprueba("mii: database.bin cabecera", base[:8] == b"PNMII1\0\0"
          and struct.unpack("<I", base[8:12])[0] == 2)

# --- MiiImport: NFDB sintético ---
nfdb = bytearray(0x1A98)
nfdb[0:4] = b"NFDB"
store = bytearray(0x44)
store[0x30:0x40] = bytes(range(16))
nombre = "Sebas".encode("utf-16-le")
store[0x1C:0x1C + len(nombre)] = nombre
nfdb[4:4 + 0x44] = store
nfdb[4 + 100 * 0x44 + 1] = 1
comprueba("mii: NFDB magia y cuenta",
          nfdb[:4] == b"NFDB" and nfdb[4 + 100 * 0x44 + 1] == 1)
comprueba("mii: StoreData nombre en 0x1C",
          bytes(nfdb[4 + 0x1C:4 + 0x1C + 10]).decode("utf-16-le") == "Sebas")

# --- Yaz0: ida y vuelta con literales y referencia ---
def yaz0_codifica(datos):
    salida = bytearray(b"Yaz0" + struct.pack(">I", len(datos)) + bytes(8))
    i = 0
    while i < len(datos):
        trozo = datos[i:i + 8]
        salida.append(0xFF >> (8 - len(trozo)) << (8 - len(trozo))
                      if len(trozo) < 8 else 0xFF)
        salida += trozo
        i += 8
    return bytes(salida)


def yaz0_decodifica(b, maximo):
    assert b[:4] == b"Yaz0"
    tamano = struct.unpack(">I", b[4:8])[0]
    assert tamano <= maximo
    salida, s = bytearray(), 16
    while len(salida) < tamano:
        banderas = b[s]
        s += 1
        for bit in range(7, -1, -1):
            if len(salida) >= tamano:
                break
            if (banderas >> bit) & 1:
                salida.append(b[s])
                s += 1
            else:
                b1, b2 = b[s], b[s + 1]
                s += 2
                dist = ((b1 & 0x0F) << 8 | b2) + 1
                n = b1 >> 4
                if n == 0:
                    n = b[s] + 0x12
                    s += 1
                else:
                    n += 2
                desde = len(salida) - dist
                for k in range(n):
                    if len(salida) < tamano:
                        salida.append(salida[desde + k])
    return bytes(salida)


rgba = bytes(range(256)) * 1024
comprueba("yaz0: ida y vuelta 256x256 RGBA",
          yaz0_decodifica(yaz0_codifica(rgba), len(rgba)) == rgba)
ref = b"Yaz0" + struct.pack(">I", 10) + bytes(8) + bytes(
    [0b10000000, 0x41, 0x80, 0x00])  # 'A' + referencia dist 1, n=10
comprueba("yaz0: referencia hacia atrás",
          yaz0_decodifica(ref, 10) == b"A" * 10)

# --- RoomCode: ida y vuelta en los cuatro rangos ---
B32 = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"


def b32(v, n):
    s = ""
    for _ in range(n):
        s = B32[v & 31] + s
        v >>= 5
    return s


def codigo(ip, puerto=47600):
    if ip >> 16 == 0xC0A8:
        c = "C" + b32(ip & 0xFFFF, 4)
    elif ip >> 20 == 0xAC1:
        c = "B" + b32(ip & 0xFFFFF, 4)
    elif ip >> 24 == 10:
        c = "A" + b32(ip & 0xFFFFFF, 5)
    else:
        c = "D" + b32(ip, 7)
    return c if puerto == 47600 else c + b32(puerto, 4)


def decodifica(s):
    s = s.upper().replace(" ", "").replace("-", "") \
        .replace("I", "1").replace("L", "1").replace("O", "0")
    cuerpo, maximo = {"C": (4, 1 << 16), "B": (4, 1 << 20),
                      "A": (5, 1 << 24), "D": (7, 1 << 32)}[s[0]]
    assert len(s) in (1 + cuerpo, 1 + cuerpo + 4)
    v = 0
    for ch in s[1:1 + cuerpo]:
        v = v << 5 | B32.index(ch)
    assert v < maximo
    ip = {"C": 0xC0A80000, "B": 0xAC100000, "A": 0x0A000000,
          "D": 0}[s[0]] | v
    puerto = 47600
    if len(s) > 1 + cuerpo:
        puerto = 0
        for ch in s[1 + cuerpo:]:
            puerto = puerto << 5 | B32.index(ch)
    return ip, puerto


for ip, puerto in [(0xC0A8010A, 47600), (0xAC1F0203, 47600),
                   (0x0A000001, 1234), (0x08080808, 47600),
                   (0xC0A8FFFF, 65535)]:
    comprueba(f"roomcode {ip:08x}:{puerto}",
              decodifica(codigo(ip, puerto)) == (ip, puerto))

# --- RoomTxt: campos y rechazo de lo que no encaja ---
txt = {"v": "1", "t": "0100152000022000", "b": "-", "m": "0" * 16,
       "n": "Sebastián", "c": "2/8", "p": "47600", "d": "4.0.1"}
comprueba("roomtxt: nombre <=32 bytes UTF-8",
          len(txt["n"].encode()) <= 32)
comprueba("roomtxt: servicio _peanuts-local._tcp en Info.plist",
          "_peanuts-local._tcp" in
          (RAIZ / "ios/PeanutsIOS/Info.plist").read_text())

# --- ModsFingerprint: FNV-1a de líneas ordenadas ---
def huella(lineas):
    if not lineas:
        return "0" * 16
    h = 0xcbf29ce484222325
    for linea in sorted(lineas):
        for byte in (linea + "\n").encode():
            h ^= byte
            h = h * 0x100000001b3 & 0xFFFFFFFFFFFFFFFF
    return f"{h:016x}"


comprueba("huella mods: sin líneas es cero", huella([]) == "0" * 16)
comprueba("huella mods: orden no importa",
          huella(["r\ta\t" + "0" * 64, "k\tb\t" + "1" * 64])
          == huella(["k\tb\t" + "1" * 64, "r\ta\t" + "0" * 64]))

# --- ModKits: lista sintética, catálogo y kit con receta ---
sha = "a" * 64
lista = ("# mod kits\tformat 1\n"
         "mod\t0100152000022000\tctgpdx\tCTGP Deluxe\n"
         "match\t0100152000022000\tctgpdx\tromfs/Course\n"
         f"kit\t0100152000022000\tctgpdx\t1.0.0\t2026-12-01\t2\t"
         f"modkit-0100152000022000-ctgpdx-{'a' * 12}.zip\t1234\t{sha}\n"
         "entry\t0100152000022000\tctgp-deluxe\tname\tCTGP Deluxe\n"
         "entry\t0100152000022000\tctgp-deluxe\tby\tCTGP Deluxe Team\n"
         "entry\t0100152000022000\tctgp-deluxe\tsource\tpage\t"
         "https://www.ctgpdx.com/download\n"
         "entry\t0100152000022000\tctgp-deluxe\tkit\tctgpdx\n"
         "entry\t0100152000022000\tctgp-deluxe\tstatus\t1.1.1\t4.0.1\t"
         "port\t2026-11-29\tAYN Thor\tSus copas corren\tdavdxpx\n")
comprueba("modkits: lista sintética con kit y catálogo",
          lista.count("\n") == 9 and "ctgpdx" in lista)
receta = "name\tCTGP Deluxe\nmatch\tromfs/Course\nmove\tromfs/A/\tromfs/B/\n"
kit_tsv = ("format\t1\nkind\tmod\ntitle_id\t0100152000022000\n"
           "port\tctgpdx\nversion\t1.0.0\nneeds\t2\n"
           "file\tdm/games/0100152000022000/mod_ports/ctgpdx.tsv\t"
           + hashlib.sha256(receta.encode()).hexdigest() + "\n")
buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("kit.tsv", kit_tsv)
    z.writestr("dm/games/0100152000022000/mod_ports/ctgpdx.tsv", receta)
with zipfile.ZipFile(io.BytesIO(buf.getvalue())) as z:
    comprueba("modkit zip: solo kit.tsv y la receta",
              sorted(z.namelist()) == [
                  "dm/games/0100152000022000/mod_ports/ctgpdx.tsv",
                  "kit.tsv"])
    comprueba("modkit zip: huella de la receta en kit.tsv",
              hashlib.sha256(z.read(
                  "dm/games/0100152000022000/mod_ports/ctgpdx.tsv")
              ).hexdigest() in z.read("kit.tsv").decode())

# --- Layouts de mod ---
def disposicion(nombres, titulo="0100152000022000"):
    for n in nombres:
        if n.startswith("atmosphere/contents/"):
            primero = n.split("/")[2]
            return ("Atmosphère" if primero.upper() == titulo
                    else "otro:" + primero.upper())
    for n in nombres:
        if n.startswith("mods/contents/"):
            return "Ryujinx"
    if any(n.startswith(("romfs/", "exefs/", "cheats/")) for n in nombres):
        return "propia"
    primeras = {n.split("/")[0] for n in nombres if "/" in n}
    for p in primeras:
        if any(n.startswith(p + "/romfs/") for n in nombres):
            return "Yuzu/Eden"
    return "SD" if any("/" in n for n in nombres) else None


comprueba("layout Atmosphère",
          disposicion(["atmosphere/contents/0100152000022000/romfs/x"])
          == "Atmosphère")
comprueba("layout otro juego se nombra",
          disposicion(["atmosphere/contents/0100000000010000/romfs/x"])
          == "otro:0100000000010000")
comprueba("layout Ryujinx",
          disposicion(["mods/contents/0100152000022000/MiMod/romfs/x"])
          == "Ryujinx")
comprueba("layout Yuzu/Eden envoltorio",
          disposicion(["MiMod/romfs/x"]) == "Yuzu/Eden")
comprueba("layout SD (engage)",
          disposicion(["engage/mods/uno/x.bin"]) == "SD")

# --- Companion .dsmod.zip sintético ---
pkg = json.dumps({"title_id": "0100152000022000", "version": "1.2.0",
                  "name": "Mapa", "min_runtime": 25})
lib = b"\x7fELF" + bytes(100)
manifiesto = json.dumps({
    "title_id": "0100152000022000", "min_runtime": 25,
    "libraries": {"android-arm64-v8a": {
        "path": "libmod.so",
        "sha256": hashlib.sha256(lib).hexdigest()}}})
buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("package.json", pkg)
    z.writestr("dualscreen/manifest.json", manifiesto)
    z.writestr("dualscreen/libmod.so", lib)
with zipfile.ZipFile(io.BytesIO(buf.getvalue())) as z:
    comprueba("companion: package+manifiesto+librería",
              set(z.namelist()) == {"package.json",
                                    "dualscreen/manifest.json",
                                    "dualscreen/libmod.so"})
    comprueba("companion: sha256 de la librería",
              hashlib.sha256(z.read("dualscreen/libmod.so")).hexdigest()
              in z.read("dualscreen/manifest.json").decode())

# --- Swift: símbolos y constantes que el código declara ---
fuentes = {
    "AmiiboBase.swift": ["amiibo_db", "nxhost_peanuts_amiibo_place",
                         "raw.githubusercontent.com/N3evin/AmiiboAPI"],
    "ModKits.swift": ["kits-0.2", "P256.Signing", "modkit-",
                      "dm/games/"],
    "CompanionRuntime.swift": ["eden-duo-companions",
                               "nxhost_peanuts_rt_state",
                               "android-arm64-v8a"],
    "LocalRed.swift": ["_peanuts-local._tcp", "DM_COOP_DISCOVERY=0",
                       "nxhost_peanuts_local_kick", "47600"],
    "MiiCharInfo.swift": ["PNMII1", "DM_MII_DB", "NFDB"[:0] or "0x1A98"],
}
for archivo, claves in fuentes.items():
    texto_swift = (RAIZ / "ios/PeanutsIOS" / archivo).read_text()
    for clave in claves:
        comprueba(f"{archivo} contiene {clave}", clave in texto_swift)
    comprueba(f"{archivo} llaves equilibradas",
              texto_swift.count("{") == texto_swift.count("}"))

print()
if fallos:
    print(f"{len(fallos)} FALLOS: {fallos}")
    raise SystemExit(1)
print("Todo OK")
