#!/usr/bin/env python3
"""Packer de iOS: gemelo de scripts/pack_android.py del original.

Corre DENTRO de la app (CPython 3.14 embebido, sin fork ni exec: el
runner de engine/puente/PackerBackend.c lo ejecuta con runpy, igual
que dm_pack.c en Android) y también en un ordenador para probarlo.

No reimplementa el packer: reutiliza las piezas del original tal cual
vienen en tools.zip (scripts/pack_android.py, pack_dump.py,
games/game.py, packer/patch_nso.py --target apple, shader_split.py,
dmsh_build.py job_for). Lo que cambia frente a Android:

- rewriter con --target apple y clave <módulo>.apple.key (el loader
  rechaza módulos del otro target; una clave .android.key aquí sería
  mentir sobre qué se construyó);
- shaders: NVN -> SPIR-V con el traductor C# NativeAOT enlazado en la
  app (dmsh_xlate_main por ctypes sobre el binario principal), sin la
  mitad Vulkan/Turnip: la librería queda como SPIR-V + reflexión en
  shaders/spv-<DMSH_CHAIN>/ y la conversión SPIR-V -> MSL -> Metal la
  hace el host al jugar/prewarm (SPIRV-Cross + newLibraryWithSource),
  porque en el iPhone no hay xcrun;
- pack.tsv con target ios y la ruta de esa librería;
- kit: perfil incluido en tools.zip, kit local del jugador (zip, solo
  datos: un .py dentro = rechazado, patches.tsv solo si coincide con
  el de la app o viene firmado) o descarga del manifiesto firmado
  ECDSA P-256 de la release kits-0.2, solo con permiso (sin permiso
  y sin kit: salida 2, el puente para el build a pedirlo, como la
  tarjeta del original, antes de escribir nada).

Etapas (las 6 del constructor, en orden):
    kit  importar*  reescribir  encontrar  shaders  terminar
* importar lo hace el backend C con el importador del original
  (nximport); aquí solo se lee su resultado (trabajo/importado.tsv).

Uso: pack_ios.py <etapa> --title <16hex> --juego <ruta> --pack <dir>
     --trabajo <dir> --herramientas <tools desempaquetadas>
     [--claves prod.keys] [--firmware <ruta>] [--permiso 0|1|2]
     [--kit-local <zip>]
Salida: 0 ok; 2 falta permiso de kit; 1 error con línea [RED] final.
Progreso: líneas «progress <hechos> <total> <texto>» en stdout.
"""
import argparse
import base64
import hashlib
import json
import os
import shutil
import struct
import sys
import zipfile
from pathlib import Path

VERSION_APP = "0.2.3"          # VERSION del original fijado
BASE_KITS = ("https://github.com/igawa6/peanuts-native/releases/"
             "download/kits-0.2/")
# kits/signing-key.pub del original (ECDSA P-256, X.509 SPKI base64):
# la misma clave con la que Kits.java verifica el manifiesto.
CLAVE_KITS_B64 = ("MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEqiFdh7Ic5uuyMd0tgHXulOuZ6wxe"
                  "m+5QKSmoWn/CqFn4naBB2gByWWcYMVR2Ot5JiLeIFB4pKC32Puf2FTp31g==")
MAX_KIT = 64 << 20             # Kits.java MAX_KIT / MAX_UNPACKED
MAX_DESCOMPRIMIDO = 256 << 20


class Error(Exception):
    pass


def progreso(hechos, total, texto):
    print(f"progress {hechos} {total} {texto}", flush=True)


def escribir_lf(ruta, texto):
    ruta.parent.mkdir(parents=True, exist_ok=True)
    with open(ruta, "w", encoding="utf-8", newline="\n") as f:
        f.write(texto)


# ---------------------------------------------------------------- kit

def _ec_verificar(clave_spki_b64, datos, firma_der):
    """ECDSA P-256 sobre SHA-256, en Python puro (la stdlib no trae
    ECDSA y en el iPhone no hay openssl que llamar). Espejo de
    Kits.java: Signature SHA256withECDSA con la clave X.509."""
    spki = base64.b64decode(clave_spki_b64)
    # SPKI P-256: cabecera fija de 26 bytes + punto sin comprimir 65 B.
    punto = spki[-65:]
    if punto[0] != 4:
        return False
    qx = int.from_bytes(punto[1:33], "big")
    qy = int.from_bytes(punto[33:65], "big")
    # Firma DER: SEQUENCE { INTEGER r, INTEGER s }
    try:
        if firma_der[0] != 0x30:
            return False
        i = 2 if firma_der[1] < 0x80 else 2 + (firma_der[1] & 0x7F)
        enteros = []
        for _ in range(2):
            if firma_der[i] != 0x02:
                return False
            n = firma_der[i + 1]
            enteros.append(int.from_bytes(firma_der[i + 2:i + 2 + n], "big"))
            i += 2 + n
        r, s = enteros
    except (IndexError, ValueError):
        return False
    p = (1 << 256) - (1 << 224) + (1 << 192) + (1 << 96) - 1
    a = p - 3
    n_orden = int("FFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551", 16)
    gx = int("6B17D1F2E12C4247F8BCE6E563A440F277037D812DEB33A0F4A13945D898C296", 16)
    gy = int("4FE342E2FE1A7F9B8EE7EB4A7C0F9E162BCE33576B315ECECBB6406837BF51F5", 16)
    if not (1 <= r < n_orden and 1 <= s < n_orden):
        return False

    def suma(P, Q):
        if P is None:
            return Q
        if Q is None:
            return P
        x1, y1 = P
        x2, y2 = Q
        if x1 == x2 and (y1 + y2) % p == 0:
            return None
        if P == Q:
            m = (3 * x1 * x1 + a) * pow(2 * y1, -1, p) % p
        else:
            m = (y2 - y1) * pow(x2 - x1, -1, p) % p
        x3 = (m * m - x1 - x2) % p
        return x3, (m * (x1 - x3) - y1) % p

    def multiplica(k, P):
        R = None
        while k:
            if k & 1:
                R = suma(R, P)
            P = suma(P, P)
            k >>= 1
        return R

    z = int.from_bytes(hashlib.sha256(datos).digest(), "big")
    w = pow(s, -1, n_orden)
    punto_r = suma(multiplica(z * w % n_orden, (gx, gy)),
                   multiplica(r * w % n_orden, (qx, qy)))
    return punto_r is not None and punto_r[0] % n_orden == r


def _descargar(url, maximo):
    import urllib.request
    peticion = urllib.request.Request(url, headers={"User-Agent": "PeanutsNative-iOS"})
    with urllib.request.urlopen(peticion, timeout=30) as respuesta:
        datos = respuesta.read(maximo + 1)
    if len(datos) > maximo:
        raise Error(f"{url}: más de {maximo} bytes, no se acepta")
    return datos


def _manifiesto_kits():
    """Manifiesto firmado de la release, verificado. {title: fila}."""
    nombre = f"kits-{VERSION_APP}.tsv"
    datos = _descargar(BASE_KITS + nombre, 1 << 20)
    firma = _descargar(BASE_KITS + nombre + ".sig", 1 << 16)
    # .sig: líneas «# mncf-signature: ecdsa-p256 <key_id> <base64>» o
    # DER crudo; se aceptan ambas, la verificación manda.
    firma_der = firma
    for linea in firma.decode("utf-8", "replace").splitlines():
        partes = linea.split()
        if len(partes) >= 4 and partes[1].startswith("mncf-signature"):
            firma_der = base64.b64decode(partes[-1])
    if not _ec_verificar(CLAVE_KITS_B64, datos, firma_der):
        raise Error("el manifiesto de kits no verifica con la clave de la app: no se usa")
    filas = {}
    for linea in datos.decode("utf-8").splitlines():
        if not linea or linea.startswith("#"):
            continue
        c = linea.split("\t")
        if len(c) >= 5 and len(c[0]) == 16:
            filas[c[0].upper()] = {"version": c[1], "archivo": c[2],
                                   "tamano": int(c[3]), "sha256": c[4]}
    return filas


def _extraer_kit(zip_ruta, destino, title, firmado):
    """Kit zip -> destino/games/<title>/ con las reglas del original:
    solo datos (un .py = rechazo), sin rutas que salgan, topes de
    tamaño, y patches.tsv de un kit sin firmar solo si es byte a byte
    el de la app (lo comprueba quien llama con `firmado`)."""
    destino.mkdir(parents=True, exist_ok=True)
    total = 0
    with zipfile.ZipFile(zip_ruta) as z:
        for info in z.infolist():
            nombre = info.filename.replace("\\", "/")
            if nombre.endswith("/"):
                continue
            partes = [p for p in nombre.split("/") if p not in ("", ".")]
            if ".." in partes or nombre.startswith("/"):
                raise Error(f"kit con ruta insegura: {nombre}")
            # Prefijos del formato: dm/games/<title>/… o games/<title>/…
            if partes[:2] == ["dm", "games"]:
                partes = partes[1:]
            if len(partes) < 3 or partes[0] != "games" or partes[1].upper() != title:
                continue
            if partes[-1].endswith(".py"):
                raise Error(f"el kit trae código ({nombre}): un kit es solo datos, rechazado")
            total += info.file_size
            if total > MAX_DESCOMPRIMIDO:
                raise Error("el kit descomprime a más de 256 MB: rechazado")
            salida = destino.joinpath(*partes)
            salida.parent.mkdir(parents=True, exist_ok=True)
            with z.open(info) as entrada, open(salida, "wb") as f:
                shutil.copyfileobj(entrada, f)
    if not (destino / "games" / title / "game.tsv").is_file():
        raise Error(f"el kit no trae games/{title}/game.tsv: no es el kit de este juego")


def etapa_kit(a):
    herramientas = Path(a.herramientas)
    trabajo = Path(a.trabajo)
    perfil_app = herramientas / "games" / a.title
    fijado = trabajo / "kit-fijado.tsv"
    # El kit que toma un build queda fijado durante todo el build.
    if fijado.is_file() and (trabajo / "kit" / "games" / a.title / "game.tsv").is_file():
        progreso(1, 1, "kit ya fijado para esta construcción")
        return 0
    origen = None
    if a.permiso == 2 and a.kit_local:
        progreso(0, 1, "comprobando el archivo de kit")
        _extraer_kit(Path(a.kit_local), trabajo / "kit", a.title, firmado=False)
        # patches.tsv sin firmar: solo el de la app, byte a byte.
        kit_patches = trabajo / "kit" / "games" / a.title / "patches.tsv"
        app_patches = perfil_app / "patches.tsv"
        if kit_patches.is_file() and (not app_patches.is_file() or
                                      kit_patches.read_bytes() != app_patches.read_bytes()):
            raise Error("el kit local cambia patches.tsv y no está firmado: "
                        "eso solo lo puede hacer un kit firmado")
        origen = "local"
    elif (perfil_app / "game.tsv").is_file() and (perfil_app / "shader_map.tsv").is_file():
        # Perfil completo incluido en tools.zip (como el APK bundled):
        # no hace falta descargar nada ni pedir permiso.
        destino = trabajo / "kit" / "games" / a.title
        if destino.exists():
            shutil.rmtree(destino)
        shutil.copytree(perfil_app, destino)
        origen = "incluido"
    elif a.permiso == 1:
        progreso(0, 2, "descargando el manifiesto firmado de kits")
        filas = _manifiesto_kits()
        fila = filas.get(a.title)
        if not fila:
            raise Error(f"la release de kits no tiene kit para {a.title}")
        cache = trabajo / "kits" / (fila["sha256"] + ".zip")
        if not cache.is_file():
            progreso(1, 2, "descargando el kit del juego")
            datos = _descargar(BASE_KITS + fila["archivo"], MAX_KIT)
            if hashlib.sha256(datos).hexdigest() != fila["sha256"]:
                raise Error("el kit descargado no coincide con el SHA-256 del manifiesto firmado")
            cache.parent.mkdir(parents=True, exist_ok=True)
            cache.write_bytes(datos)
        _extraer_kit(cache, trabajo / "kit", a.title, firmado=True)
        origen = "descargado"
    else:
        # Sin kit y sin permiso: parar ANTES de escribir nada (2).
        print("sin kit en el iPhone y sin permiso de descarga", flush=True)
        return 2
    # patches.py siempre es el de la app, nunca el del kit (regla del
    # original: el código viaja con la app, el kit solo trae datos).
    destino = trabajo / "kit" / "games" / a.title
    for py in destino.glob("*.py"):
        py.unlink()
    if (perfil_app / "patches.py").is_file():
        shutil.copyfile(perfil_app / "patches.py", destino / "patches.py")
    escribir_lf(fijado, f"title_id\t{a.title}\norigen\t{origen}\n")
    progreso(1, 1, f"kit listo ({origen})")
    return 0


# ------------------------------------------------------- contexto común

class Contexto:
    """Herramientas del original importadas desde tools.zip ya
    desempaquetado, con el perfil del kit puesto sobre games/<title>
    (Kits.place del original) y el dump efectivo de la importación."""

    def __init__(self, a):
        self.a = a
        self.herramientas = Path(a.herramientas).resolve()
        self.trabajo = Path(a.trabajo).resolve()
        self.pack = Path(a.pack).resolve()
        for sub in ("scripts", "games", "packer"):
            sys.path.insert(0, str(self.herramientas / sub))
        os.environ.setdefault("DM_GAME", a.title)
        os.environ["DM_REWRITE_J"] = "1"      # en proceso, sin fork
        os.environ["DM_SPLIT_J"] = "1"
        # Helpers C enlazados estáticos en la app: ctypes sobre el
        # binario principal (el backend pone PN_BINARIO_APP). Sin él
        # (ordenador), cada pieza degrada a Python como en el diseño
        # original, salvo zbic, que nso.py exige si el módulo lo usa.
        binario = os.environ.get("PN_BINARIO_APP")
        if binario:
            os.environ.setdefault("DM_ZBIC_LIB", binario)
            os.environ.setdefault("DM_CRA_LIB", binario)
            os.environ.setdefault("DM_REWRITE_NATIVE", binario)
        self._poner_kit()
        import pack_android
        import pack_dump
        import game
        self.pack_android = pack_android
        self.pack_dump = pack_dump
        self.game = game
        self.juego = self._ruta_efectiva()
        app, vers, dlc = pack_dump.scan(self.juego)
        if f"{app:016X}" != a.title:
            raise Error(f"el dump es de {app:016X}, no de {a.title}")
        self.app, self.vers, self.dlc = app, vers, dlc
        self.ver = max(vers, default=0)
        self.vdir = pack_dump.version_dir(self.juego, vers, self.ver)
        self.exe = pack_dump.version_part(self.juego, vers, self.ver, "exefs")
        self.romfs = pack_dump.version_part(self.juego, vers, self.ver, "romfs")
        try:
            self.g = game.load(a.title)
        except SystemExit:
            raise Error(f"sin perfil games/{a.title}: el kit no lo trae") from None

    def _poner_kit(self):
        origen = self.trabajo / "kit" / "games" / self.a.title
        if not (origen / "game.tsv").is_file():
            raise Error("falta el kit fijado: la etapa del kit no terminó")
        destino = self.herramientas / "games" / self.a.title
        # Respaldo del perfil incluido una sola vez (patches.py de la
        # app); el kit se pone encima, como Kits.place.
        respaldo = self.trabajo / "perfil-app" / self.a.title
        if destino.is_dir() and not respaldo.exists():
            respaldo.parent.mkdir(parents=True, exist_ok=True)
            shutil.copytree(destino, respaldo)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.copytree(origen, destino)
        if (respaldo / "patches.py").is_file():
            shutil.copyfile(respaldo / "patches.py", destino / "patches.py")

    def _ruta_efectiva(self):
        registro = self.trabajo / "importado.tsv"
        if registro.is_file():
            for linea in registro.read_text(encoding="utf-8").splitlines():
                clave, _, valor = linea.partition("\t")
                if clave == "ruta" and valor:
                    return Path(valor)
        return Path(self.a.juego)


# ------------------------------------------------------------ reescribir

def etapa_reescribir(a):
    ctx = Contexto(a)
    pa = ctx.pack_android
    try:
        import capstone
        import lz4.block  # noqa: F401
    except ImportError as e:
        raise Error(f"falta {e.name} en el Python embebido: el reescritor lo necesita") from None
    if capstone.cs_version()[0] != 5:
        raise Error(f"Capstone {capstone.__version__}: el reescritor exige Capstone 5")
    mods = pa.dump_modules(ctx.g, ctx.exe)
    srcs = {m: ctx.exe / m for m in mods}
    if falta := [m for m in mods if not srcs[m].is_file()]:
        raise Error(f"faltan módulos del perfil en el dump: {' '.join(falta)}")
    if zb := [m for m in mods if pa.nso_zbic(srcs[m])]:
        sys.path.insert(0, str(ctx.herramientas / "packer"))
        import nso
        try:
            ok = nso.zbic_decoder()
        except nso.Error as e:
            raise Error(f"{' '.join(zb)}: ZBIC (sistema 22.0.0+): {e}") from None
        if not ok:
            raise Error(f"{' '.join(zb)}: ZBIC y no hay decodificador enlazado (zbic)")
    # NROs que el juego carga en runtime, como pack_android.
    nros = pa.collect_nros(ctx.exe, ctx.romfs, ctx.trabajo, in_process=True)
    todos = srcs | nros
    ctx.pack.mkdir(parents=True, exist_ok=True)
    claves = {}
    for m, src in todos.items():
        claves[m] = pa.rewrite_key(src, ctx.g)
    hechos = 0
    for m, src in todos.items():
        clave_f = ctx.pack / f"{m}.apple.key"
        if clave_f.is_file() and clave_f.read_text().strip() == claves[m] and \
                (ctx.pack / f"{m}.patched.bin").is_file():
            hechos += 1
            progreso(hechos, len(todos), f"{m} ya convertido (reuse)")
            continue
        clave_f.unlink(missing_ok=True)
        etapa_dir = ctx.pack / f".rewrite-{m}"
        shutil.rmtree(etapa_dir, ignore_errors=True)
        etapa_dir.mkdir(parents=True)
        progreso(hechos, len(todos), f"convirtiendo {m} para Apple")
        rc = pa.run_in_process(
            ctx.herramientas / "packer" / "patch_nso.py",
            [str(src), str(etapa_dir), m, "--target", "apple"],
            {"DM_GAME": ctx.g.id, "DM_REWRITE_J": "1"},
            ctx.pack / f"rewrite_{m}.log")
        if rc != 0:
            raise Error(f"patch_nso.py --target apple falló en {m} (código {rc}); "
                        f"ver rewrite_{m}.log")
        for f in etapa_dir.iterdir():
            if f.is_file():
                os.replace(f, ctx.pack / f.name)
        etapa_dir.rmdir()
        # La clave va la última: un módulo sin clave está sin terminar.
        escribir_lf(clave_f, claves[m] + "\n")
        hechos += 1
        progreso(hechos, len(todos), f"{m} convertido")
    if nros:
        pa.place_nros(pa.nro_manifest(ctx.trabajo, nros), ctx.pack)
    escribir_lf(ctx.trabajo / "reescrito.tsv",
                "".join(f"{m}\t{claves[m]}\n" for m in todos))
    return 0


# ------------------------------------------------------------- encontrar

def etapa_encontrar(a):
    ctx = Contexto(a)
    pa = ctx.pack_android
    pkg = ctx.trabajo / "shaders" / "pkg"
    if (pkg / "shader_map.tsv").is_file() or pkg.is_dir() and any(pkg.iterdir()):
        progreso(1, 1, "shaders ya encontrados (reuse)")
        return 0
    tmp = ctx.trabajo / "shaders" / "pkg.tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True)
    nros = pa.collected_nros(ctx.trabajo)
    env = {"DM_GAME": ctx.g.id, "DM_SPLIT_TARGETED": "1", "DM_SPLIT_DIRECT": "1",
           "DM_SPLIT_J": "1"}
    if nros:
        env["DM_NRO_DIR"] = str(nros)
    aoc = pa.indexed_aoc(ctx.dlc, ctx.app)
    args = [str(ctx.romfs), str(ctx.exe / "main"), str(tmp / "pkg"),
            str(tmp / "shader_map.tsv"), str(tmp / "shader_facts.tsv"),
            str(tmp / "shader_pairs.tsv"), str(tmp / "pso_pairs.tsv")]
    if aoc:
        args.append(pa.AOC_SEP.join(f"{i}={p}" for i, p in aoc))
    progreso(0, 1, "buscando los shaders en el RomFS")
    rc = pa.run_in_process(ctx.herramientas / "packer" / "shader_split.py",
                           args, env, ctx.trabajo / "split.log")
    if rc != 0:
        raise Error(f"shader_split.py falló (código {rc}); ver split.log")
    # El split debe contener todos los shaders del mapa del perfil
    # (salvo los de otra versión registrada), como split_shaders.
    if ctx.game.table_path(ctx.g.dir, "shader_map.tsv").is_file():
        quiero = pa.map_keys(ctx.game.table_path(ctx.g.dir, "shader_map.tsv"))
        tengo = pa.map_keys(tmp / "shader_map.tsv")
        if not tengo and not pa.no_nvn_shaders(ctx.g):
            raise Error("no se encontró ningún shader: el dump no es de este juego o está incompleto")
        faltan = sorted(quiero - tengo)
        duros = sorted(set(faltan) - pa.may_lack(ctx.g, ctx.ver,
                                                 pa.other_version_keys(ctx.g, ctx.ver)))
        if duros:
            raise Error(f"faltan {len(duros)} shaders del perfil en el dump "
                        f"(primero {duros[0]}): otra versión o dump incompleto")
        if faltan:
            escribir_lf(tmp / "pkg" / "_absent.tsv",
                        "".join(k + "\n" for k in faltan))
    shutil.rmtree(pkg, ignore_errors=True)
    (tmp / "pkg").rename(pkg)
    for f in list(tmp.iterdir()):
        os.replace(f, pkg.parent / f.name)
    tmp.rmdir()
    progreso(1, 1, "shaders encontrados")
    return 0


# --------------------------------------------------------------- shaders

def _traductor():
    """dmsh_xlate_main enlazado en la app, por ctypes sobre el binario
    principal. Sin él, error veraz: no se finge la traducción."""
    import ctypes
    binario = os.environ.get("PN_BINARIO_APP")
    try:
        lib = ctypes.CDLL(binario) if binario else ctypes.CDLL(None)
        fn = lib.dmsh_xlate_main
    except (OSError, AttributeError):
        raise Error("el traductor de shaders (NativeAOT) no está enlazado en la app") from None
    fn.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_char_p), ctypes.c_char_p]
    fn.restype = ctypes.c_int
    return fn


def etapa_shaders(a):
    ctx = Contexto(a)
    pa = ctx.pack_android
    sys.path.insert(0, str(ctx.herramientas / "packer"))
    import dmsh_abi as abi
    import dmsh_ampere
    import dmsh_chain
    import dmsh_facts
    pkg = ctx.trabajo / "shaders" / "pkg"
    if not pkg.is_dir():
        raise Error("falta el paquete de shaders: la etapa de encontrar no terminó")
    mapa = ctx.game.table_path(ctx.g.dir, "shader_map.tsv")
    if not mapa.is_file() or not pa.map_keys(mapa):
        if pa.no_nvn_shaders(ctx.g):
            escribir_lf(ctx.trabajo / "shaders" / "sin-shaders.tsv", "sin_nvn\t1\n")
            progreso(1, 1, "este juego no usa shaders NVN")
            return 0
        raise Error("el perfil no trae shader_map.tsv: no se sabe qué shaders hacer")
    # job_for y ayudantes del original, tomados de dmsh_build.py por
    # nombre (el mismo borrow de vk_android_build.py): una sola copia
    # de la lectura de la sección de control.
    import ast
    import collections
    import mmap
    import re
    fuente = (ctx.herramientas / "packer" / "dmsh_build.py").read_text(encoding="utf-8")
    ns = {"os": os, "re": re, "mmap": mmap, "sys": sys, "struct": struct,
          "collections": collections, "abi": abi, "dmsh_ampere": dmsh_ampere,
          "FACTS": dmsh_facts.load(),
          "TEX_BASE": abi.C2_TEX, "IMG_BASE": abi.C2_IMG,
          "IMG_SLOTS": abi.C2_IMG_SLOTS, "SEPTEX_BASE": abi.C2_SEPTEX,
          "SEPTEX_SLOT0": abi.SEPTEX_SLOT0, "SAMP_BASE": abi.C2_SAMP}
    arbol = ast.parse(fuente)
    for nodo in arbol.body:
        if isinstance(nodo, ast.FunctionDef):
            exec(compile(ast.Module(body=[nodo], type_ignores=[]),
                         "dmsh_build.py", "exec"), ns)
    # Localizar cada clave del mapa en el paquete (locate del original,
    # simplificado: por el registro que el mapa nombra, hash skey).
    loc = {}
    for linea in mapa.read_text(encoding="utf-8", errors="replace").splitlines():
        c = linea.rstrip("\n").split("\t")
        if len(c) > 4 and c[0].endswith(".bin"):
            loc.setdefault(c[3], (c[0], int(c[1]), c[4]))
    ausentes = set()
    if (pkg / "_absent.tsv").is_file():
        ausentes = set((pkg / "_absent.tsv").read_text().split())
    destino = ctx.pack / "shaders" / f"spv-{dmsh_chain.version()}"
    destino.mkdir(parents=True, exist_ok=True)
    trabajo = ctx.trabajo / "shaders" / "xlate"
    trabajo.mkdir(parents=True, exist_ok=True)
    fn = _traductor()
    claves = [k for k in loc if k not in ausentes]
    hechos = fallos = 0
    lote = []
    for clave in claves:
        if (destino / f"{clave}.spv").is_file() and (destino / f"{clave}.res.json").is_file():
            hechos += 1
            continue
        archivo, indice, etapa_nombre = loc[clave]
        ruta = pkg / archivo
        if not ruta.is_file():
            raise Error(f"el paquete no trae {archivo} para el shader {clave}")
        fd, offsets = ns["record_index"](str(ruta))
        try:
            with open(ruta, "rb") as f:
                f.seek(offsets[indice])
                rec = f.read(offsets[indice + 1] - offsets[indice])
        finally:
            os.close(fd)
        job, _c1 = ns["job_for"](clave, etapa_nombre, rec, str(trabajo))
        lote.append(job)
        if len(lote) >= 64:
            fallos += _traducir_lote(fn, lote, trabajo, destino)
            hechos += len(lote)
            lote = []
            progreso(hechos, len(claves), "traduciendo shaders a SPIR-V")
    if lote:
        fallos += _traducir_lote(fn, lote, trabajo, destino)
        hechos += len(lote)
    progreso(len(claves), len(claves), "shaders traducidos a SPIR-V")
    if fallos:
        raise Error(f"{fallos} shaders no se pudieron traducir; ver shaders/xlate/*.log")
    escribir_lf(destino / "inputs.tsv",
                f"game\t{ctx.g.id}\ninputs\t{dmsh_chain.inputs(ctx.g)}\n"
                f"chain\t{dmsh_chain.version()}\nshaders\t{len(claves)}\n")
    return 0


def _traducir_lote(fn, lote, trabajo, destino):
    import ctypes
    job_ruta = trabajo / "job.json"
    job_ruta.write_text(json.dumps(lote), encoding="utf-8")
    log = trabajo / "xlate.log"
    argv = (ctypes.c_char_p * 2)(str(job_ruta).encode(), str(trabajo).encode())
    rc = fn(2, argv, str(log).encode())
    fallos = 0
    for job in lote:
        clave = job["key"]
        spv = trabajo / f"{clave}.spv"
        res = trabajo / f"{clave}.res.json"
        if spv.is_file() and res.is_file():
            os.replace(spv, destino / spv.name)
            os.replace(res, destino / res.name)
        else:
            fallos += 1
    if rc != 0 and not fallos:
        fallos = len(lote)
    return fallos


# -------------------------------------------------------------- terminar

def etapa_terminar(a):
    ctx = Contexto(a)
    pa = ctx.pack_android
    mods = pa.dump_modules(ctx.g, ctx.exe)
    faltan = [m for m in mods
              if not (ctx.pack / f"{m}.patched.bin").is_file()
              or not (ctx.pack / f"{m}.apple.key").is_file()]
    if faltan:
        raise Error(f"la conversión no terminó para: {' '.join(faltan)}")
    shutil.copyfile(ctx.g.dir / "game.tsv", ctx.pack / "game.tsv")
    pa.place_cheats(ctx.g, ctx.pack)
    # profile.bin del kit/perfil si viene; si no, el host usa el suyo.
    for nombre in ("profile.bin",):
        origen = ctx.g.dir / nombre
        if origen.is_file():
            shutil.copyfile(origen, ctx.pack / nombre)
    sys.path.insert(0, str(ctx.herramientas / "packer"))
    import dmsh_chain
    shaders = ctx.pack / "shaders" / f"spv-{dmsh_chain.version()}"
    sin_shaders = (ctx.trabajo / "shaders" / "sin-shaders.tsv").is_file()
    if not sin_shaders and not (shaders / "inputs.tsv").is_file():
        raise Error("la librería de shaders no está terminada (inputs.tsv)")
    ids = {m: pa.nso_build_id(ctx.exe / m) for m in mods}
    top = ctx.juego.parent if ctx.pack_dump.nup.is_nup(ctx.juego) else ctx.juego
    rel = lambda p: Path(p).relative_to(top).as_posix() if str(p).startswith(str(top)) else str(p)
    filas = [("format", "1"), ("title_id", a.title),
             ("name", ctx.g.get("name", "")), ("version", str(ctx.ver)),
             ("target", "ios"), ("modules", " ".join(mods)),
             *[("build", f"{m}={ids[m]}") for m in mods],
             ("romfs", rel(ctx.romfs)),
             *[("aoc", f"{i}\t{rel(p)}") for i, p in pa.indexed_aoc(ctx.dlc, ctx.app)]]
    if not sin_shaders:
        filas.append(("shaders", shaders.relative_to(ctx.pack).as_posix()))
    filas.append(("packer", pa.commit()))
    tmp = ctx.pack / "pack.tsv.partial"
    escribir_lf(tmp, "".join(f"{k}\t{v}\n" for k, v in filas))
    os.replace(tmp, ctx.pack / "pack.tsv")
    progreso(1, 1, "pack terminado")
    return 0


ETAPAS = {"kit": etapa_kit, "reescribir": etapa_reescribir,
          "encontrar": etapa_encontrar, "shaders": etapa_shaders,
          "terminar": etapa_terminar}


def main():
    ap = argparse.ArgumentParser(description="Packer iOS (gemelo de pack_android.py)")
    ap.add_argument("etapa", choices=sorted(ETAPAS))
    ap.add_argument("--title", required=True)
    ap.add_argument("--juego", required=True)
    ap.add_argument("--pack", required=True)
    ap.add_argument("--trabajo", required=True)
    ap.add_argument("--herramientas", required=True)
    ap.add_argument("--claves")
    ap.add_argument("--firmware")
    ap.add_argument("--permiso", type=int, default=0)
    ap.add_argument("--kit-local")
    a = ap.parse_args()
    a.title = a.title.upper()
    try:
        return ETAPAS[a.etapa](a)
    except Error as e:
        print(f"[RED] {e}", file=sys.stderr, flush=True)
        return 1
    except Exception as e:  # motivo veraz, nunca éxito fingido
        import traceback
        traceback.print_exc()
        print(f"[RED] {type(e).__name__}: {e}", file=sys.stderr, flush=True)
        return 1


if __name__ == "__main__":
    sys.exit(main())
