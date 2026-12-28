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
- actualización y DLC como el original: el constructor deja en
  trabajo/entradas.tsv el base y cada actualización/DLC que el
  escaneo encontró junto a él, y aquí se reimporta con TODAS las
  entradas (nximport_extract_exefs directo o nximport_write_nup,
  por ctypes sobre el binario de la app, como el traductor), porque
  el backend C de importar solo recibe un archivo. De ahí el scan
  de pack_dump elige la actualización más nueva (su código y su
  RomFS) y cada DLC entra en el split de shaders y en las filas
  aoc de pack.tsv / aoc.txt, que el arranque monta en DM_AOC_DIR.
  Una carpeta de volcado o un .nup ya traen dentro su actualización
  y sus DLC: no se reimportan, el scan los lee tal cual;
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
import re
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
    # Atómico: un corte a mitad no deja un registro a medias que la
    # siguiente etapa lea como bueno (fijado, aplicadas, marca, clave).
    ruta.parent.mkdir(parents=True, exist_ok=True)
    parcial = ruta.with_name(ruta.name + ".parcial")
    with open(parcial, "w", encoding="utf-8", newline="\n") as f:
        f.write(texto)
        f.flush()
        os.fsync(f.fileno())
    os.replace(parcial, ruta)


def _sha256_archivo(ruta):
    """Huella en trozos: read_bytes() de un kit/caché de gigabytes
    mataba el proceso por memoria antes de poder rechazarlo."""
    huella = hashlib.sha256()
    with open(ruta, "rb") as f:
        while trozo := f.read(1 << 20):
            huella.update(trozo)
    return huella.hexdigest()


def _sin_controles(texto):
    return all(ord(c) >= 0x20 and ord(c) != 0x7F for c in texto)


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
        # DER canónico y exacto, como el verify de Java: sin bytes
        # de sobra, sin enteros negativos disfrazados ni ceros de
        # relleno (una firma maleable no es la que se firmó).
        if len(firma_der) < 8 or firma_der[0] != 0x30 \
                or firma_der[1] != len(firma_der) - 2:
            return False
        i = 2
        enteros = []
        for _ in range(2):
            if firma_der[i] != 0x02:
                return False
            n = firma_der[i + 1]
            crudo = firma_der[i + 2:i + 2 + n]
            if not n or len(crudo) != n or crudo[0] & 0x80 \
                    or (n > 1 and crudo[0] == 0 and not crudo[1] & 0x80):
                return False
            enteros.append(int.from_bytes(crudo, "big"))
            i += 2 + n
        if i != len(firma_der):
            return False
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


HOSTS_KITS = {"github.com", "objects.githubusercontent.com",
              "release-assets.githubusercontent.com"}  # Kits.java HOSTS


def _descargar(url, maximo):
    """Descarga con los hosts del original, comprobados ANTES de
    seguir cada redirección: antes urllib la seguía a cualquier
    https (o http) y solo se miraba el destino final, con la
    petición ya hecha a un host que no era de las releases."""
    import urllib.error
    import urllib.parse
    import urllib.request

    def permitido(u):
        partes = urllib.parse.urlparse(u)
        return partes.scheme == "https" and partes.hostname in HOSTS_KITS \
            and not partes.username and not partes.password

    if not permitido(url):
        raise Error("la descarga no sale de las releases de kits: rechazada")

    class Redirecciones(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            if not permitido(newurl):
                raise Error("la descarga salió de las releases "
                            f"({urllib.parse.urlparse(newurl).hostname}): rechazada")
            return super().redirect_request(req, fp, code, msg, headers, newurl)

    peticion = urllib.request.Request(url, headers={"User-Agent": "PeanutsNative-iOS"})
    try:
        with urllib.request.build_opener(Redirecciones).open(
                peticion, timeout=30) as respuesta:
            if not permitido(respuesta.geturl()):
                raise Error("la descarga salió de las releases: rechazada")
            trozos, total = [], 0
            while trozo := respuesta.read(1 << 16):
                total += len(trozo)
                if total > maximo:
                    raise Error(f"{url}: más de {maximo} bytes, no se acepta")
                trozos.append(trozo)
    except Error:
        raise
    except (urllib.error.URLError, OSError) as e:
        # Sin el inglés de urllib en la tarjeta: motivo en español.
        raise Error(f"no se pudo descargar de las releases de kits "
                    f"({type(e).__name__}): comprueba la conexión y "
                    "vuelve a construir") from None
    return b"".join(trozos)


def _manifiesto_kits():
    """Manifiesto firmado de la release, verificado. {title: fila}."""
    nombre = f"kits-{VERSION_APP}.tsv"
    datos = _descargar(BASE_KITS + nombre, 1 << 20)
    firma = _descargar(BASE_KITS + nombre + ".sig", 1 << 16)
    # .sig: una línea «# mncf-signature: ecdsa-p256 <key_id> <base64>»
    # o DER crudo; se aceptan ambas, la verificación manda. Dos
    # líneas de firma o un base64 roto no se interpretan a medias.
    firma_der = firma
    marcadas = [linea.split() for linea in
                firma.decode("utf-8", "replace").splitlines()
                if len(linea.split()) >= 4
                and linea.split()[1].startswith("mncf-signature")]
    if len(marcadas) > 1:
        raise Error("la firma del manifiesto de kits trae dos firmas: no se usa")
    if marcadas:
        try:
            firma_der = base64.b64decode(marcadas[0][-1], validate=True)
        except ValueError:
            raise Error("la firma del manifiesto de kits no se puede leer: "
                        "no se usa") from None
    if not _ec_verificar(CLAVE_KITS_B64, datos, firma_der):
        raise Error("el manifiesto de kits no verifica con la clave de la app: no se usa")
    # Parse estricto como Kits.parse: cabecera de esta versión y
    # cada fila bien formada; una fila dañada invalida el manifiesto
    # entero, nunca se usa a medias. min_app (columna 9) por encima
    # de esta app deja la fila fuera, como el original.
    try:
        lineas = datos.decode("utf-8").splitlines()
    except UnicodeDecodeError:
        raise Error("el manifiesto de kits no es texto UTF-8: no se usa") from None
    cabecera = lineas[0].split("\t") if lineas else []
    if "# build kits" not in cabecera or "format 1" not in cabecera \
            or f"app {VERSION_APP}" not in cabecera:
        raise Error("el manifiesto de kits no es el de esta versión de la app: no se usa")
    filas, vistos = {}, set()
    for linea in lineas:
        if not linea or linea.startswith("#"):
            continue
        c = linea.split("\t")
        if len(c) < 5 or not re.fullmatch(r"[0-9A-F]{16}", c[0]) \
                or not re.fullmatch(r"(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})", c[1]) \
                or not re.fullmatch(r"kit-[0-9A-F]{16}-[0-9a-f]{12}\.zip", c[2]) \
                or not re.fullmatch(r"[1-9][0-9]{0,9}", c[3]) \
                or not re.fullmatch(r"[0-9a-f]{64}", c[4]) \
                or c[2] != f"kit-{c[0]}-{c[4][:12]}.zip" \
                or int(c[3]) > MAX_KIT \
                or (len(c) > 6 and not (re.fullmatch(r"[0-9a-f]{64}", c[5])
                                        and re.fullmatch(r"[0-9a-f]{64}", c[6]))):
            raise Error("el manifiesto de kits trae una fila dañada: no se usa")
        if c[0] in vistos:
            raise Error("el manifiesto de kits repite un juego: no se usa")
        vistos.add(c[0])
        if len(c) > 8:
            if not re.fullmatch(r"\d{1,6}\.\d{1,6}\.\d{1,6}(\.\d{1,6})?", c[8]):
                raise Error("el manifiesto de kits trae una fila dañada: no se usa")
            clave = lambda v: tuple(int(x) for x in (v.split(".") + ["0"] * 4)[:4])
            if clave(c[8]) > clave(VERSION_APP):
                continue        # pide una app más nueva: fuera
        filas[c[0]] = {"version": c[1], "archivo": c[2],
                       "tamano": int(c[3]), "sha256": c[4]}
    return filas


MAX_ENTRADAS_ZIP = 4096        # MAX_ENTRIES del contenedor .pnk


def _revisar_entrada_zip(info, nombre):
    """Una entrada de kit que no es un archivo de datos normal no
    entra: symlink/dispositivo (su contenido es una ruta, y al
    desempaquetar en otro sitio se convierte en enlace), cifrada,
    con controles que forjan líneas de progreso/[RED] en el log, o
    con una ruta que no cabe en el formato .pnk (512 bytes)."""
    tipo = (info.external_attr >> 16) & 0o170000
    if tipo and tipo not in (0o100000, 0o040000):
        raise Error(f"el kit trae una entrada que no es un archivo "
                    f"de datos ({nombre!r}): rechazado")
    if info.flag_bits & 0x1:
        raise Error("el kit viene cifrado: no se puede comprobar, rechazado")
    if not _sin_controles(nombre) or len(nombre.encode()) > 512:
        raise Error("el kit trae una ruta con caracteres de control "
                    "o demasiado larga: rechazado")


def _abrir_zip(ruta, que):
    try:
        z = zipfile.ZipFile(ruta)
    except (zipfile.BadZipFile, OSError) as e:
        raise Error(f"{que} no es un zip legible ({type(e).__name__}): "
                    "no se usa") from None
    if len(z.infolist()) > MAX_ENTRADAS_ZIP:
        z.close()
        raise Error(f"{que} trae más de {MAX_ENTRADAS_ZIP} entradas: rechazado")
    return z


def _extraer_kit(zip_ruta, destino, title, firmado):
    """Kit zip -> destino/ con las reglas del original: solo datos
    (un .py = rechazo), sin rutas que salgan, topes de tamaño, y
    patches.tsv de un kit sin firmar solo si es byte a byte el de la
    app (lo comprueba quien llama con `firmado`).

    Se conserva todo lo que el kit trae de este juego, como en el
    original (Kits.java): dm/games/<title>/… (o games/<title>/…) en
    destino/games/<title>/, los archivos de juego
    profiles/<title>.profile.bin/.seed/.programs en
    destino/profiles/ y el manifiesto kit.tsv en destino/kit.tsv.
    Antes los dos últimos se saltaban y etapa_terminar no tenía de
    dónde sacar profile.bin/seed.bin/programs.bin ni el registro
    del kit. Lo de otro juego se sigue saltando."""
    # Destino limpio: sin esto, un patches.tsv/profile.bin del kit
    # anterior sobrevivía a un kit nuevo que ya no lo trae.
    shutil.rmtree(destino, ignore_errors=True)
    destino.mkdir(parents=True, exist_ok=True)
    total = 0
    # Sufijos de los archivos de juego en profiles/ (Kits.java PLAY).
    play = {".profile.bin", ".seed", ".programs"}
    vistos = set()
    with _abrir_zip(zip_ruta, "el kit") as z:
        for info in z.infolist():
            nombre = info.filename.replace("\\", "/")
            _revisar_entrada_zip(info, nombre)
            if nombre.endswith("/"):
                continue
            partes = [p for p in nombre.split("/") if p not in ("", ".")]
            if ".." in partes or nombre.startswith("/"):
                raise Error(f"kit con ruta insegura: {nombre}")
            if nombre.lower().endswith(".py"):
                raise Error(f"el kit trae código ({nombre}): un kit es solo datos, rechazado")
            # Prefijos del formato: dm/games/<title>/… o games/<title>/…
            if partes[:2] == ["dm", "games"]:
                partes = partes[1:]
            elif partes[:2] == ["dm", "profiles"]:
                partes = partes[1:]
            if partes == ["kit.tsv"]:
                pass                    # el manifiesto, tal cual
            elif len(partes) == 2 and partes[0] == "profiles" \
                    and partes[1][:len(title)].upper() == title \
                    and partes[1][len(title):].lower() in play:
                # Nombre canónico: title ID en mayúsculas y sufijo
                # en minúsculas, venga como venga en el zip.
                partes = ["profiles", title + partes[1][len(title):].lower()]
            elif len(partes) >= 3 and partes[0] == "games" \
                    and partes[1].upper() == title:
                partes[1] = title
            else:
                continue
            # Duplicado exacto o solo distinto en mayúsculas: en
            # APFS es el mismo archivo y el segundo pisaba al
            # primero ya comprobado (patches.tsv incluido).
            clave_destino = "/".join(partes).casefold()
            if clave_destino in vistos:
                raise Error(f"el kit repite {nombre}: rechazado")
            vistos.add(clave_destino)
            total += info.file_size
            if total > MAX_DESCOMPRIMIDO:
                raise Error("el kit descomprime a más de 256 MB: rechazado")
            if partes == ["kit.tsv"]:
                # El manifiesto dice de qué juego es: si nombra otro,
                # no es el kit de este juego aunque traiga su carpeta.
                datos = z.read(info)
                for linea in datos.decode("utf-8", "replace").splitlines():
                    clave, _, valor = linea.partition("\t")
                    if clave == "title_id" and valor.strip().upper() != title:
                        raise Error(f"el kit.tsv del kit es de {valor.strip()}, "
                                    f"no de {title}")
                salida = destino / "kit.tsv"
                salida.write_bytes(datos)
                continue
            salida = destino.joinpath(*partes)
            salida.parent.mkdir(parents=True, exist_ok=True)
            escritos = 0
            with z.open(info) as entrada, open(salida, "wb") as f:
                while trozo := entrada.read(1 << 20):
                    escritos += len(trozo)
                    if escritos > info.file_size or total - info.file_size + escritos > MAX_DESCOMPRIMIDO:
                        raise Error("el kit descomprime a más de lo que declara: rechazado")
                    f.write(trozo)
    if not (destino / "games" / title / "game.tsv").is_file():
        raise Error(f"el kit no trae games/{title}/game.tsv: no es el kit de este juego")


# ------------------------------------------------------------ kit .pnk
#
# El constructor pasa el .pnk registrado (importado a mano o bajado
# del feed) como kit local. Antes esto caía en _extraer_kit, que
# espera el zip de build kit (games/<title>/game.tsv): todo .pnk
# moría con «no trae games/…/game.tsv» y el kit del feed nunca
# construía nada. Aquí se coloca como PnkStore.placeForPack del
# original: se parte del perfil de la app, encima van las tablas de
# profile/, las de su único conjunto shaders/<set>/ (allowlist del
# original) y seeds/vk_prewarm.bin; los .toml no se colocan y el
# profile.bin del .pnk (PNKPROF) tampoco: el del pack lo genera
# etapa_terminar desde game.tsv, como el host genérico espera.
# Tier: el del .installed.json que FeedKits deja al instalar con el
# verificador Rust, solo si su huella casa con este .pnk; sin eso,
# tier 2 (sin firmar) y mandan las reglas del original: patches.tsv
# solo el de la app y filas CODE_KEYS de game.tsv solo las de la app.

TABLAS_SHADERS_PNK = {
    "shader_map.tsv", "shader_map.tsv.conflicts.tsv", "shader_facts.tsv",
    "shader_facts_manual.tsv", "shader_pairs.tsv",
    "shader_pairs_optional.tsv", "shader_files.tsv",
    "shader_optional.tsv", "pso_manifest.tsv", "pso_pairs.tsv",
    "pso_pairs_optional.tsv", "bf_want.tsv", "dual_want.tsv",
    "gl_capture.tsv", "vk_capture.tsv", "vk_delta.tsv", "geo_mesh.tsv"}
CLAVES_CODIGO_PNK = {
    "fps_decouple", "variant", "variant_romfs", "fpslocker_plan",
    "fps_plan", "fps_plan_120", "aspect_plan", "ue_malloc", "drs_floor",
    "fpslocker", "fps_memory", "fps_lock", "fps_step_elapsed", "aspect",
    "skip_layers", "window_fn", "fps_steps", "drs_ctl", "devtools",
    "option_patch", "cheats", "game_args", "game_env", "fastboot_env"}


def _filas_codigo(datos):
    filas = {}
    if not datos:
        return filas
    for linea in datos.decode("utf-8", "replace").splitlines():
        c = [x.strip() for x in linea.split("\t")]
        if c and c[0] in CLAVES_CODIGO_PNK:
            filas.setdefault(c[0], []).append("\t".join(c))
    return filas


def _revisar_game_tsv(datos, title):
    """gameTsvProblem del original: UTF-8 sin controles que acaben
    línea para el packer (splitlines también corta en \\x0b, \\x85,
    U+2028…: una fila CODE_KEYS escondida tras uno no la veía la
    comparación pero sí el packer), filas clave/valor y title_id/
    program_id de este juego. Vale también para un kit firmado."""
    try:
        texto = datos.decode("utf-8")
    except UnicodeDecodeError:
        raise Error("el game.tsv del kit .pnk no es texto UTF-8: rechazado") from None
    for i, c in enumerate(texto):
        crlf = c == "\r" and texto[i + 1:i + 2] == "\n"
        if (ord(c) < 0x20 and c not in "\t\n" and not crlf) \
                or ord(c) == 0x7F or c in "\x85\u2028\u2029":
            raise Error("el game.tsv del kit .pnk trae un carácter de "
                        f"control (U+{ord(c):04X}) que acabaría una línea "
                        "para el packer: rechazado")
    for n, linea in enumerate(texto.split("\n"), 1):
        linea = linea[:-1] if linea.endswith("\r") else linea
        if not linea.strip() or linea.strip().startswith("#"):
            continue
        clave = linea.split("\t")[0].strip()
        if not re.fullmatch(r"[a-z][a-z0-9_]*", clave):
            raise Error(f"el game.tsv del kit .pnk trae una fila que no "
                        f"es clave y valores (línea {n}): rechazado")
        valor = linea.split("\t", 1)[1].strip() if "\t" in linea else ""
        desnudo = valor[2:] if valor.lower().startswith("0x") else valor
        if clave in ("title_id", "program_id") and desnudo.upper() != title:
            raise Error(f"el game.tsv del kit .pnk es de otro juego "
                        f"({clave} {valor}), no de {title}")


def _colocar_pnk(entradas, destino, title, perfil_app, nivel):
    """entradas: {ruta: bytes} del .pnk (o de su carpeta instalada).
    destino queda como el de un build kit: games/<title>/… +
    profiles/<title>.seed si trae semilla.

    Espejo de placeForPack/copyModule del original, que la primera
    versión aplanaba: profile/ se copia recursivo y solo .tsv (un
    profile/speedfix/x.tsv se perdía y un profile/evil.sh entraba),
    game.tsv/patches.tsv solo en la raíz de profile/ y con ese
    caso exacto (un profile/PATCHES.TSV pisaba en APFS el
    patches.tsv ya comprobado sin pasar la comprobación), capas en
    orden base -> shaders -> semillas -> profile (profile manda),
    y shader_map partido en shader_map.partN-of-M.tsv se une."""
    vistos = set()
    for nombre in entradas:
        if not _sin_controles(nombre) or "\\" in nombre \
                or nombre.startswith("/") or len(nombre.encode()) > 512 \
                or any(parte in ("", ".", "..")
                       for parte in nombre.split("/")):
            raise Error(f"kit .pnk con ruta insegura: {nombre!r}")
        if nombre.casefold() in vistos:
            raise Error(f"el kit .pnk repite {nombre} (mayúsculas "
                        "incluidas): rechazado")
        vistos.add(nombre.casefold())
        base = nombre.rsplit("/", 1)[-1]
        if base.lower() in ("game.tsv", "patches.tsv") \
                and nombre not in ("profile/game.tsv", "profile/patches.tsv"):
            raise Error(f"el kit .pnk trae {base} fuera de profile/ "
                        f"({nombre}): rechazado")
    if any(n.lower().endswith(".py") for n in entradas):
        raise Error("el kit .pnk trae código (.py): un kit es solo datos, rechazado")
    # kit.toml declara de qué juego es (title_id en la raíz o [kit]).
    manifiesto = entradas.get("kit.toml", b"").decode("utf-8", "replace")
    declarado = ""
    version = ""
    for linea in manifiesto.splitlines():
        m = re.match(r'\s*(title_id|version)\s*=\s*"([^"]*)"', linea)
        if m and m.group(1) == "title_id" and not declarado:
            declarado = m.group(2)
        elif m and m.group(1) == "version" and not version:
            version = m.group(2)
    if declarado and declarado.upper() != title:
        raise Error(f"el kit .pnk es de {declarado}, no de {title}")
    if "profile/game.tsv" in entradas:
        _revisar_game_tsv(entradas["profile/game.tsv"], title)
    if nivel >= 2:
        kit_patches = entradas.get("profile/patches.tsv")
        app_patches = perfil_app / "patches.tsv"
        if kit_patches is not None and (not app_patches.is_file()
                                        or kit_patches != app_patches.read_bytes()):
            raise Error("el kit .pnk no está firmado y cambia patches.tsv: "
                        "eso solo lo puede hacer un kit firmado")
        base = (perfil_app / "game.tsv").read_bytes() \
            if (perfil_app / "game.tsv").is_file() else b""
        mias = _filas_codigo(entradas.get("profile/game.tsv"))
        suyas = _filas_codigo(base)
        for clave in sorted(CLAVES_CODIGO_PNK):
            if mias.get(clave, []) != suyas.get(clave, []):
                raise Error(f"el kit .pnk no está firmado y cambia las filas "
                            f"{clave} de game.tsv, que tocan el código del juego: "
                            "solo un kit firmado puede cambiarlas")
    conjuntos = sorted({n.split("/")[1] for n in entradas
                        if n.startswith("shaders/") and len(n.split("/")) >= 3})
    if len(conjuntos) > 1:
        raise Error(f"el kit .pnk trae {len(conjuntos)} conjuntos de shaders "
                    "y no declara cuál usar en esta construcción: no se usa")
    shutil.rmtree(destino, ignore_errors=True)
    juegos = destino / "games" / title
    juegos.mkdir(parents=True, exist_ok=True)
    # Registro casefold de lo puesto: sobrescribir la misma ruta
    # exacta es la capa siguiente; una variante de caso pisaría en
    # APFS un archivo ya comprobado sin ser esa capa.
    puestos = {}

    def poner(rel, datos):
        clave = rel.casefold()
        if clave in puestos and puestos[clave] != rel:
            raise Error(f"el kit .pnk pone {rel} sobre {puestos[clave]} "
                        "(el mismo archivo en APFS): rechazado")
        puestos[clave] = rel
        salida = juegos.joinpath(*rel.split("/"))
        salida.parent.mkdir(parents=True, exist_ok=True)
        salida.write_bytes(datos)

    if perfil_app.is_dir():     # la base de la app, recursiva como copyExistingBaseDir
        for f in sorted(perfil_app.rglob("*")):
            if f.is_symlink() or not f.is_file() \
                    or "__pycache__" in f.parts or f.name == "patches.py":
                continue
            poner(f.relative_to(perfil_app).as_posix(), f.read_bytes())
    total = 0

    def contar(datos):
        nonlocal total
        total += len(datos)
        if total > MAX_DESCOMPRIMIDO:
            raise Error("el kit .pnk descomprime a más de 256 MB: rechazado")

    if conjuntos:
        prefijo = f"shaders/{conjuntos[0]}/"
        for nombre in sorted(entradas):
            if nombre.startswith(prefijo) \
                    and nombre[len(prefijo):] in TABLAS_SHADERS_PNK:
                contar(entradas[nombre])
                poner(nombre[len(prefijo):], entradas[nombre])
        # shader_map partido (joinShaderMap): las partes mandan el
        # total en el nombre; falta una = mapa parcial, no se usa.
        partes = {}
        for nombre in entradas:
            m = re.fullmatch(re.escape(prefijo)
                             + r"shader_map\.part(\d+)-of-(\d+)\.tsv", nombre)
            if m:
                partes[int(m.group(1))] = (int(m.group(2)), entradas[nombre])
        if partes:
            if prefijo + "shader_map.tsv" in entradas:
                raise Error("el kit .pnk trae shader_map.tsv y también "
                            "sus partes: rechazado")
            totales = {t for t, _ in partes.values()}
            if len(totales) != 1 or sorted(partes) != list(
                    range(1, totales.pop() + 1)):
                raise Error("al shader_map partido del kit .pnk le "
                            "falta una parte: no se usa a medias")
            unido = b"".join(partes[i][1] for i in sorted(partes))
            contar(unido)
            poner("shader_map.tsv", unido)
    if "seeds/vk_prewarm.bin" in entradas:
        contar(entradas["seeds/vk_prewarm.bin"])
        poner("vk_prewarm.bin", entradas["seeds/vk_prewarm.bin"])
        perfiles = destino / "profiles"
        perfiles.mkdir(parents=True, exist_ok=True)
        (perfiles / f"{title}.seed").write_bytes(entradas["seeds/vk_prewarm.bin"])
    for nombre in sorted(entradas):
        if not nombre.startswith("profile/"):
            continue
        rel = nombre[len("profile/"):]
        if ":" in rel:
            raise Error(f"el kit .pnk trae una ruta con ':' ({nombre}): rechazado")
        if not rel.lower().endswith(".tsv"):
            continue            # copyModule: del perfil solo tablas .tsv
        contar(entradas[nombre])
        poner(rel, entradas[nombre])
    if not (juegos / "game.tsv").is_file():
        raise Error("el kit .pnk no trae profile/game.tsv ni la app tiene "
                    f"perfil de {title}: no es el kit de este juego")
    return version


def _extraer_pnk(ruta, destino, title, perfil_app):
    """Un .pnk local -> destino. Si el feed ya lo instaló con el
    verificador Rust (kits-instalados/<title> junto a kits/, con
    .installed.json cuya huella casa), se coloca desde ahí con su
    nivel; si no, se lee el zip como tier 2. Devuelve (versión,
    nivel). La firma de un .pnk suelto NO se finge: sin instalación
    verificada manda tier 2 aunque trajera kit.sig."""
    if ruta.stat().st_size > MAX_KIT:
        raise Error("el kit .pnk pasa de 64 MB: no es un kit de esta app")
    sha = _sha256_archivo(ruta)
    instalada = ruta.parent.parent / "kits-instalados" / title
    meta_ruta = instalada / ".installed.json"
    if meta_ruta.is_file() and not meta_ruta.is_symlink():
        try:
            meta = json.loads(meta_ruta.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            meta = {}
        if isinstance(meta, dict) \
                and str(meta.get("sha256", "")).lower() == sha \
                and str(meta.get("title_id", "")).upper() == title:
            entradas, total = {}, 0
            for f in sorted(instalada.rglob("*")):
                if f.name == ".installed.json" and f.parent == instalada:
                    continue
                # Un enlace dentro de lo instalado leería fuera de
                # la carpeta verificada: no se sigue ninguno.
                if f.is_symlink():
                    raise Error("la carpeta del kit instalado trae un "
                                "enlace: no se usa")
                if not f.is_file():
                    continue
                total += f.stat().st_size
                if total > MAX_DESCOMPRIMIDO or len(entradas) >= MAX_ENTRADAS_ZIP:
                    raise Error("el kit instalado pasa de 256 MB o de "
                                f"{MAX_ENTRADAS_ZIP} entradas: rechazado")
                entradas[f.relative_to(instalada).as_posix()] = f.read_bytes()
            nivel = meta.get("tier_level", 2)
            # bool es int en Python: un tier_level true no es tier 1.
            nivel = nivel if type(nivel) is int and nivel in (0, 1, 2) else 2
            return _colocar_pnk(entradas, destino, title, perfil_app, nivel), nivel
    entradas = {}
    total = 0
    with _abrir_zip(ruta, "el kit .pnk") as z:
        for info in z.infolist():
            nombre = info.filename.replace("\\", "/")
            _revisar_entrada_zip(info, nombre)
            if nombre.endswith("/"):
                continue
            if nombre.startswith("/") or ".." in nombre.split("/"):
                raise Error(f"kit .pnk con ruta insegura: {nombre}")
            total += info.file_size
            if total > MAX_DESCOMPRIMIDO:
                raise Error("el kit .pnk descomprime a más de 256 MB: rechazado")
            # En trozos y contra lo declarado: z.read() de una
            # entrada que miente en su tamaño se comía la memoria.
            trozos, leidos = [], 0
            with z.open(info) as entrada:
                while trozo := entrada.read(1 << 20):
                    leidos += len(trozo)
                    if leidos > info.file_size:
                        raise Error("el kit .pnk descomprime a más de "
                                    "lo que declara: rechazado")
                    trozos.append(trozo)
            entradas[nombre] = b"".join(trozos)
    if "kit.toml" not in entradas:
        raise Error("eso no es un kit .pnk (sin kit.toml): no se usa")
    return _colocar_pnk(entradas, destino, title, perfil_app, 2), 2


def etapa_kit(a):
    herramientas = Path(a.herramientas)
    trabajo = Path(a.trabajo)
    perfil_app = herramientas / "games" / a.title
    fijado = trabajo / "kit-fijado.tsv"
    # Sin «kit ya fijado» eterno: trabajo/ persiste entre builds y
    # el pin del original es por build. Antes, el primer kit que
    # entró ganaba para siempre: actualizar el kit del feed, traer
    # otro archivo o bajar un fix no cambiaba nada. Ahora cada
    # build reelige según su permiso; solo sin permiso se conserva
    # el kit ya fijado en el teléfono (caché, como el original).
    origen = None
    version_kit = ""
    sha_kit = ""
    if a.permiso == 2 and a.kit_local:
        progreso(0, 1, "comprobando el archivo de kit")
        ruta_kit = Path(a.kit_local)
        # Extracción en staging y cambio al final: sin restos del
        # kit anterior mezclados y, si este falla, el kit que ya
        # estaba en el teléfono sigue entero.
        if not ruta_kit.is_file() or ruta_kit.stat().st_size > MAX_KIT:
            raise Error("el archivo de kit no existe o pasa de 64 MB: "
                        "no es un kit de esta app")
        staging = trabajo / "kit-nuevo"
        shutil.rmtree(staging, ignore_errors=True)
        try:
            if ruta_kit.suffix.lower() == ".pnk":
                version_kit, nivel = _extraer_pnk(
                    ruta_kit, staging, a.title, perfil_app)
                origen = "pnk" if nivel >= 2 else "pnk-firmado"
            else:
                _extraer_kit(ruta_kit, staging, a.title, firmado=False)
                # patches.tsv sin firmar: solo el de la app, byte a byte.
                kit_patches = staging / "games" / a.title / "patches.tsv"
                app_patches = perfil_app / "patches.tsv"
                if kit_patches.is_file() and (not app_patches.is_file() or
                                              kit_patches.read_bytes() != app_patches.read_bytes()):
                    raise Error("el kit local cambia patches.tsv y no está firmado: "
                                "eso solo lo puede hacer un kit firmado")
                origen = "local"
        except BaseException:
            # Sin staging a medias ocupando sitio ni mezclándose
            # con el kit que ya estaba en el teléfono.
            shutil.rmtree(staging, ignore_errors=True)
            raise
        shutil.rmtree(trabajo / "kit", ignore_errors=True)
        os.replace(staging, trabajo / "kit")
        sha_kit = _sha256_archivo(ruta_kit)
    elif (perfil_app / "game.tsv").is_file() and (perfil_app / "shader_map.tsv").is_file():
        # Perfil completo incluido en tools.zip (como el APK bundled):
        # no hace falta descargar nada ni pedir permiso. Destino
        # limpio, sin restos del kit anterior.
        shutil.rmtree(trabajo / "kit", ignore_errors=True)
        destino = trabajo / "kit" / "games" / a.title
        shutil.copytree(perfil_app, destino)
        for sufijo in ("profile.bin", "seed", "programs"):
            play = herramientas / "profiles" / f"{a.title}.{sufijo}"
            if play.is_file():
                (trabajo / "kit" / "profiles").mkdir(parents=True, exist_ok=True)
                shutil.copyfile(play, trabajo / "kit" / "profiles" / play.name)
        origen = "incluido"
        version_kit = VERSION_APP
    elif a.permiso == 1:
        progreso(0, 2, "descargando el manifiesto firmado de kits")
        filas = _manifiesto_kits()
        fila = filas.get(a.title)
        if not fila:
            raise Error(f"la release de kits no tiene kit para {a.title}")
        cache = trabajo / "kits" / (fila["sha256"] + ".zip")
        # La caché se verifica siempre: antes un zip truncado de una
        # descarga cortada se usaba para siempre sin casar su huella.
        en_cache = cache.is_file() \
            and cache.stat().st_size == fila["tamano"] \
            and _sha256_archivo(cache) == fila["sha256"]
        if not en_cache:
            progreso(1, 2, "descargando el kit del juego")
            datos = _descargar(BASE_KITS + fila["archivo"], MAX_KIT)
            if len(datos) != fila["tamano"] or \
                    hashlib.sha256(datos).hexdigest() != fila["sha256"]:
                raise Error("el kit descargado no coincide con el manifiesto firmado")
            cache.parent.mkdir(parents=True, exist_ok=True)
            parcial = cache.with_suffix(".zip.parcial")
            parcial.write_bytes(datos)
            os.replace(parcial, cache)
        staging = trabajo / "kit-nuevo"
        shutil.rmtree(staging, ignore_errors=True)
        try:
            _extraer_kit(cache, staging, a.title, firmado=True)
        except BaseException:
            shutil.rmtree(staging, ignore_errors=True)
            raise
        shutil.rmtree(trabajo / "kit", ignore_errors=True)
        os.replace(staging, trabajo / "kit")
        origen = "descargado"
        version_kit = fila["version"]
        sha_kit = fila["sha256"]
    elif fijado.is_file() and (trabajo / "kit" / "games" / a.title / "game.tsv").is_file() \
            and f"title_id\t{a.title}" in fijado.read_text(
                encoding="utf-8", errors="replace").splitlines():
        progreso(1, 1, "kit ya en el iPhone (sin descargar nada)")
        return 0
    else:
        # Sin kit y sin permiso: parar ANTES de escribir nada (2).
        print("sin kit en el iPhone y sin permiso de descarga", flush=True)
        return 2
    # patches.py siempre es el de la app, nunca el del kit (regla del
    # original: el código viaja con la app, el kit solo trae datos).
    destino = trabajo / "kit" / "games" / a.title
    for py in destino.rglob("*.py"):
        py.unlink()
    if (perfil_app / "patches.py").is_file():
        shutil.copyfile(perfil_app / "patches.py", destino / "patches.py")
    escribir_lf(fijado, f"title_id\t{a.title}\norigen\t{origen}\n"
                        f"version\t{version_kit}\nsha256\t{sha_kit}\n")
    progreso(1, 1, f"kit listo ({origen})")
    return 0


# ------------------------------------------- actualización y DLC (AOC)
#
# El original (BuildService) importa base + actualización + DLC en
# una sola pasada: inputs() lleva todos los archivos y el importador
# escribe el .nup (o el directo nsp-direct.tsv) con base,
# update/<versión> y addon/<title ID>. Aquí el backend C de importar
# solo recibe ruta_juego (el base), así que el constructor Swift deja
# trabajo/entradas.tsv con todo lo que el escaneo encontró y esta
# pieza reimporta con todas las entradas antes del scan, en la
# primera etapa Python tras importar (reescribir). La huella de las
# entradas aplicadas evita reimportar en cada etapa y en cada build
# sin cambios; si las entradas cambian (llega un DLC, se quita la
# actualización), se reimporta y el paquete de shaders se invalida,
# porque el split anterior no vio esos RomFS.

EXTENSIONES_VOLCADO = {".nsp", ".xci", ".nsz", ".xcz"}


def _entradas(trabajo):
    """[(tipo, ruta)] de trabajo/entradas.tsv (base/actualizacion/
    dlc, ruta absoluta), sin repetidas; [] si el constructor no lo
    dejó (builds antiguos o uso en ordenador)."""
    registro = trabajo / "entradas.tsv"
    if not registro.is_file():
        return []
    entradas, vistas = [], set()
    for linea in registro.read_text(encoding="utf-8").splitlines():
        tipo, _, valor = linea.partition("\t")
        valor = valor.strip()
        if valor and valor not in vistas:
            vistas.add(valor)
            entradas.append((tipo.strip() or "base", Path(valor)))
    return entradas


def _huella_entradas(entradas):
    huella = hashlib.sha256()
    for tipo, ruta in entradas:
        try:
            datos = ruta.stat()
            marca = f"{datos.st_size}:{datos.st_mtime_ns}:{datos.st_ctime_ns}:{datos.st_ino}"
        except OSError:
            marca = "ausente"
        huella.update(f"{tipo}\t{ruta}\t{marca}\n".encode())
    return huella.hexdigest()


def _invalidar_shaders(trabajo):
    """El split anterior se hizo sin estas entradas: su paquete y
    sus tablas no valen (etapa_encontrar los reutilizaría)."""
    shutil.rmtree(trabajo / "shaders" / "pkg", ignore_errors=True)
    for nombre in ("shader_map.tsv", "shader_facts.tsv",
                   "shader_pairs.tsv", "pso_pairs.tsv",
                   "sin-shaders.tsv", "pkg-origen.tsv"):
        (trabajo / "shaders" / nombre).unlink(missing_ok=True)


def _lib_importador():
    """nximport enlazado en la app, por ctypes sobre el binario
    principal (como _traductor). Sin él, error veraz."""
    import ctypes
    binario = os.environ.get("PN_BINARIO_APP")
    try:
        lib = ctypes.CDLL(binario) if binario else ctypes.CDLL(None)
        lib.nximport_keys.argtypes = [ctypes.c_char_p]
        lib.nximport_keys.restype = ctypes.c_int
        for nombre in ("nximport_write_nup", "nximport_extract_exefs"):
            fn = getattr(lib, nombre)
            fn.argtypes = [ctypes.c_char_p,
                           ctypes.POINTER(ctypes.c_char_p),
                           ctypes.c_int, ctypes.c_char_p,
                           ctypes.c_void_p, ctypes.c_void_p]
            fn.restype = ctypes.c_int
        lib.nximport_last_error.argtypes = []
        lib.nximport_last_error.restype = ctypes.c_char_p
        lib.nximport_cancel.argtypes = [ctypes.c_int]
        lib.nximport_cancel.restype = None
    except (OSError, AttributeError):
        raise Error("el importador de juegos (nximport) no está "
                    "enlazado en la app: no se puede importar la "
                    "actualización/DLC") from None
    return lib


def _error_importador(lib):
    texto = lib.nximport_last_error()
    return texto.decode("utf-8", "replace") if texto else "sin motivo"


def _progreso_importador():
    """Callback de progreso de nximport -> líneas progress en
    español, con freno por porcentaje (lo llaman hilos del
    importador; imprimir es lo único que se hace)."""
    import ctypes
    ultimo = [-1]

    def al_progresar(_usuario, paso, hechos, total):
        if total <= 0:
            return
        porcentaje = int(hechos * 100 / total)
        if porcentaje == ultimo[0]:
            return
        ultimo[0] = porcentaje
        nombre = paso.decode("utf-8", "replace") if paso else ""
        if nombre.startswith("update/"):
            texto = "importando la actualización"
        elif nombre.startswith("addon/"):
            texto = "importando un DLC"
        elif nombre.startswith("base/"):
            texto = "importando el juego base"
        elif nombre in ("probe", "exefs"):
            texto = "importando el juego con su actualización y DLC"
        else:
            texto = "importando el juego"
        progreso(hechos, total, texto)

    tipo = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_char_p,
                            ctypes.c_longlong, ctypes.c_longlong)
    return tipo(al_progresar)


def _asegurar_importacion(a, trabajo, principal):
    """La ruta efectiva a escanear si hubo que reimportar con la
    actualización/DLC, o None si vale la importación del backend C
    (sin entradas registradas, carpeta de volcado o .nup —ya traen
    dentro su actualización y sus DLC—, o entradas ya aplicadas).

    Directo (NSP/XCI sin comprimir) primero, como el backend y como
    el original con directoNSP; si el directo no puede (contenido
    comprimido disfrazado), .nup con todas las entradas. Un fallo
    de las dos vías es error con el motivo del importador, nunca un
    build solo con el base fingiendo que el DLC entró."""
    entradas = _entradas(trabajo)
    if not entradas or principal.is_dir() \
            or principal.suffix.lower() not in EXTENSIONES_VOLCADO:
        return None
    if principal not in [ruta for _, ruta in entradas]:
        entradas = [("base", principal)] + entradas
    rutas = [ruta for _, ruta in entradas]
    if faltan := [ruta.name for ruta in rutas if not ruta.is_file()]:
        raise Error("faltan archivos encontrados al escanear "
                    f"({', '.join(faltan)}): vuelve a escanear la "
                    "carpeta de juegos y construye de nuevo")
    huella = _huella_entradas(entradas)
    aplicadas = trabajo / "entradas-aplicadas.tsv"
    efectiva_actual = None
    registro = trabajo / "importado.tsv"
    if registro.is_file():
        for linea in registro.read_text(encoding="utf-8").splitlines():
            clave, _, valor = linea.partition("\t")
            if clave == "ruta" and valor:
                efectiva_actual = Path(valor)
    # Solo vale como reuse la importación COMPLETA de esta pieza:
    # el backend C reescribe importado.tsv en cada build apuntando
    # a su importación de solo el base (title.nup / directo), y
    # aceptarla aquí por existir perdía la actualización/DLC en el
    # segundo build con las mismas entradas.
    completas = {trabajo / "importado" / f"{a.title}-completo",
                 trabajo / "importado" / f"{a.title}-completo.nup"}
    if aplicadas.is_file() \
            and aplicadas.read_text(encoding="utf-8").strip() == huella \
            and efectiva_actual in completas and efectiva_actual.exists():
        return efectiva_actual
    if len(rutas) == 1 and efectiva_actual is not None \
            and efectiva_actual.is_dir():
        # Solo el base y la importación de esta pasada ya es directa
        # (el backend reextrae siempre): no hay actualización/DLC
        # que añadir ni un .nup viejo que pueda esconderlos.
        escribir_lf(aplicadas, huella + "\n")
        _invalidar_shaders(trabajo)
        return efectiva_actual
    if not a.claves:
        raise Error("para importar la actualización/DLC hacen falta "
                    "tus prod.keys")
    import ctypes
    lib = _lib_importador()
    # Un cancelar anterior deja nx_stop=1 para siempre (el llamante
    # limpia al empezar, nximport.h): sin esto toda importación
    # posterior moría «the import was stopped».
    lib.nximport_cancel(0)
    if lib.nximport_keys(str(a.claves).encode()) != 0:
        raise Error(f"prod.keys no vale: {_error_importador(lib)}")
    extras = [tipo for tipo, _ in entradas[1:]]
    que = ("con su actualización y DLC" if extras else "de nuevo")
    progreso(0, 1, f"importando el juego {que} ({len(rutas)} archivos)")
    importado = trabajo / "importado"
    importado.mkdir(parents=True, exist_ok=True)
    entradas_c = (ctypes.c_char_p * len(rutas))(
        *[str(ruta).encode() for ruta in rutas])
    callback = _progreso_importador()
    callback_c = ctypes.cast(callback, ctypes.c_void_p)
    efectiva = None
    if all(ruta.suffix.lower() in (".nsp", ".xci") for ruta in rutas):
        salida = importado / f"{a.title}-completo"
        parcial = importado / f"{a.title}-completo.parcial"
        shutil.rmtree(parcial, ignore_errors=True)
        parcial.mkdir(parents=True)
        rc = lib.nximport_extract_exefs(
            str(parcial).encode(), entradas_c, len(rutas),
            a.title.encode(), callback_c, None)
        if rc == 0 and (parcial / "nsp-direct.tsv").is_file():
            shutil.rmtree(salida, ignore_errors=True)
            os.replace(parcial, salida)
            efectiva = salida
        else:
            shutil.rmtree(parcial, ignore_errors=True)
    if efectiva is None:
        # El .nup completo va junto al anterior: sin espacio para
        # las entradas no se empieza a escribirlo a medias.
        necesario = sum(ruta.stat().st_size for ruta in rutas)
        libre = shutil.disk_usage(trabajo).free
        if libre < necesario:
            raise Error("no hay espacio libre para importar el juego con "
                        f"su actualización/DLC: hacen falta unos "
                        f"{necesario // (1 << 20)} MB y quedan "
                        f"{libre // (1 << 20)} MB")
        salida = importado / f"{a.title}-completo.nup"
        parcial = importado / f"{a.title}-completo.nup.parcial"
        parcial.unlink(missing_ok=True)
        rc = lib.nximport_write_nup(
            str(parcial).encode(), entradas_c, len(rutas),
            a.title.encode(), callback_c, None)
        if rc != 0:
            parcial.unlink(missing_ok=True)
            raise Error("no se pudo importar el juego "
                        f"{que}: {_error_importador(lib)}")
        os.replace(parcial, salida)
        efectiva = salida
    escribir_lf(registro, f"ruta\t{efectiva}\ntitle_id\t{a.title}\n")
    escribir_lf(aplicadas, huella + "\n")
    _invalidar_shaders(trabajo)
    progreso(1, 1, f"juego importado {que}")
    return efectiva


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
        # Asignado, no setdefault: un DM_GAME heredado de otro
        # juego en el mismo proceso (CPython vive entre etapas)
        # hacía leer a las herramientas el perfil equivocado.
        os.environ["DM_GAME"] = a.title
        os.environ["DM_REWRITE_J"] = "1"      # en proceso, sin fork
        os.environ["DM_SPLIT_J"] = "1"
        # Helpers C enlazados estáticos en la app: ctypes sobre el
        # binario principal (el backend pone PN_BINARIO_APP). Sin él
        # (ordenador), cada pieza degrada a Python como en el diseño
        # original, salvo zbic, que nso.py exige si el módulo lo usa.
        binario = os.environ.get("PN_BINARIO_APP")
        if binario:
            # Solo si el símbolo está de verdad: apuntar a un binario
            # sin rwspin hacía caer patch_nso con AttributeError
            # (solo espera OSError); sin él, su búsqueda en Python.
            import ctypes
            try:
                lib = ctypes.CDLL(binario)
                tiene = lambda n: hasattr(lib, n)
            except OSError:
                tiene = lambda n: False
            if tiene("zbic_decompress"):
                os.environ["DM_ZBIC_LIB"] = binario
            if tiene("cra_unscramble"):
                os.environ["DM_CRA_LIB"] = binario
            os.environ["DM_REWRITE_NATIVE"] = \
                binario if tiene("rws_source") else "0"
        self._poner_kit()
        import pack_android
        import pack_dump
        import game
        self.pack_android = pack_android
        self.pack_dump = pack_dump
        self.game = game
        # Actualización/DLC: si el escaneo encontró archivos junto
        # al base, la importación efectiva es la de todas las
        # entradas (el backend C solo importó el base).
        self.juego = _asegurar_importacion(
            a, self.trabajo, Path(a.juego)) or self._ruta_efectiva()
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
        # El respaldo es de la versión de tools que lo hizo: tras
        # actualizar la app, herramientas/ trae el perfil nuevo y
        # el respaldo viejo resucitaba su patches.py para siempre.
        marca = self.herramientas.parent / "version.txt"
        version_tools = marca.read_text(encoding="utf-8", errors="replace") \
            if marca.is_file() else ""
        sello = self.trabajo / "perfil-app" / f"{self.a.title}.version"
        if destino.is_dir() and (not respaldo.exists()
                                 or not sello.is_file()
                                 or sello.read_text(encoding="utf-8",
                                                    errors="replace") != version_tools):
            # Solo se refresca si destino aún no es un kit puesto:
            # sin sello y con kit puesto, el respaldo que hay vale
            # más que capturar el kit como si fuera la app.
            if not respaldo.exists() or sello.is_file():
                shutil.rmtree(respaldo, ignore_errors=True)
                respaldo.parent.mkdir(parents=True, exist_ok=True)
                shutil.copytree(destino, respaldo)
                escribir_lf(sello, version_tools)
        if any(f.is_symlink() for f in origen.rglob("*")):
            raise Error("el kit fijado trae un enlace: no se pone")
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

def _revisar_modulos(mods):
    # El nombre de módulo es nombre de archivo en el pack: un
    # ../ en el perfil escribía fuera de él.
    for m in mods:
        if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", m) or ".." in m:
            raise Error(f"el perfil nombra un módulo que no es un "
                        f"nombre de archivo ({m!r}): rechazado")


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
    _revisar_modulos(mods)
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
        parcheado = ctx.pack / f"{m}.patched.bin"
        if clave_f.is_file() and clave_f.read_text().strip() == claves[m] and \
                parcheado.is_file() and parcheado.stat().st_size > 0:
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
            if f.is_symlink():
                raise Error(f"patch_nso.py dejó un enlace ({f.name}) "
                            "en vez de un módulo: no se pone en el pack")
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
    # Reuse solo si el split se hizo de este dump/versión/DLC y con
    # este perfil: antes cualquier pkg viejo valía, y un kit nuevo
    # o una actualización nueva reutilizaban el split anterior.
    huella = hashlib.sha256()
    huella.update(f"{ctx.juego}\t{ctx.ver}\t{sorted(ctx.dlc)}\n".encode())
    # Y el estado de los archivos del dump: sustituir el juego en
    # la misma ruta y versión (otro volcado, DLC cambiado) dejaba
    # el split anterior como reuse porque la huella solo nombraba
    # rutas. Stat por archivo, sin leer gigabytes de RomFS.
    for raiz in (ctx.exe, ctx.romfs):
        candidatos = [raiz] if raiz.is_file() else sorted(raiz.rglob("*")) \
            if raiz.is_dir() else []
        for f in candidatos:
            try:
                datos = f.stat()
                huella.update(f"{f}\t{datos.st_size}:{datos.st_mtime_ns}:"
                              f"{datos.st_ctime_ns}:{datos.st_ino}\n".encode())
            except OSError:
                huella.update(f"{f}\tausente\n".encode())
    for nombre in ("game.tsv", "shader_map.tsv", "shader_files.tsv"):
        tabla = ctx.game.table_path(ctx.g.dir, nombre)
        if tabla.is_file():
            huella.update(nombre.encode() + tabla.read_bytes())
    marca = ctx.trabajo / "shaders" / "pkg-origen.tsv"
    if pkg.is_dir() and any(pkg.iterdir()) and marca.is_file() \
            and marca.read_text(encoding="utf-8").strip() == huella.hexdigest():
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
    escribir_lf(marca, huella.hexdigest() + "\n")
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


def _skey(ctx):
    """skey(ctl, code) de shader_split.py, tomado por nombre como
    vk_android_build.borrow_key (una sola copia de la clave)."""
    import ast
    fuente = (ctx.herramientas / "packer" / "shader_split.py").read_text(encoding="utf-8")
    arbol = ast.parse(fuente)
    nombres = ("nvn2_ctl", "ctl_len", "key_ctl", "skey")
    fns = [n for n in arbol.body
           if isinstance(n, ast.FunctionDef) and n.name in nombres]
    consts = [n for n in arbol.body if isinstance(n, ast.Assign)
              and any(isinstance(t, ast.Name)
                      and t.id in ("NVN2_KEY_CTL", "CTL_MAGIC")
                      for t in n.targets)]
    if len(fns) != len(nombres):
        raise Error("shader_split.py ya no define skey: no se puede verificar el paquete")
    salto = tuple(int(x, 0) for x in
                  ctx.g.get("shader_key_skip", "0+0").split("+"))
    ns = {"struct": struct, "hashlib": hashlib, "KEY_SKIP": salto}
    exec(compile(ast.Module(body=consts + fns, type_ignores=[]),
                 "shader_split.py", "exec"), ns)
    return ns["skey"]


def _clave_registro(rec, skey):
    """La clave de un registro del paquete (record_key del original)."""
    if len(rec) < 0x38 or rec[:8] != b"BTCDBTCD":
        return None
    tl, cl = struct.unpack_from("<2I", rec, 0x28)
    if tl < 0x24 or 0x38 + cl + tl > len(rec):
        return None
    return skey(rec[0x38 + cl:0x38 + cl + tl], rec[0x38:0x38 + cl])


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
    # Localizar cada clave del mapa en el paquete. Columnas del mapa:
    # package, index, stage, key, source. La etapa sale del nombre
    # del paquete (vs_…/ps_….bin, como vk_android_build STAGE_OF y
    # job_for name[:2]); antes se pasaba c[4] (la ruta fuente) y todo
    # job nacía con etapa «/g»/«ro»…: ningún shader traducía bien.
    loc = {}
    for linea in mapa.read_text(encoding="utf-8", errors="replace").splitlines():
        c = linea.rstrip("\n").split("\t")
        if len(c) > 4 and c[0].endswith(".bin"):
            # La clave es un nombre de archivo de salida y el
            # paquete una ruta de entrada: una clave con ../ o un
            # paquete fuera de pkg/ escribía/leía fuera del pack.
            if not re.fullmatch(r"[0-9a-f]{16}", c[3]) \
                    or not re.fullmatch(r"[A-Za-z0-9_.-]+\.bin", c[0]) \
                    or ".." in c[0] or not c[1].isdigit():
                raise Error("el shader_map.tsv del perfil trae una fila "
                            f"que no se puede usar ({c[0]!r} #{c[1]!r} "
                            f"{c[3]!r}): no se traduce a ciegas")
            if c[3] in loc and loc[c[3]] != (c[0], int(c[1])):
                raise Error(f"el shader_map.tsv repite la clave {c[3]} "
                            "en dos sitios: no se sabe cuál vale")
            loc[c[3]] = (c[0], int(c[1]))
    ausentes = set()
    if (pkg / "_absent.tsv").is_file():
        ausentes = set((pkg / "_absent.tsv").read_text().split())
    destino = ctx.pack / "shaders" / f"spv-{dmsh_chain.version()}"
    destino.mkdir(parents=True, exist_ok=True)
    # Reuse de .spv solo con los mismos inputs de cadena/perfil: si
    # el kit o la cadena cambiaron, lo traducido antes no vale.
    sello = (f"game\t{ctx.g.id}\ninputs\t{dmsh_chain.inputs(ctx.g)}\n"
             f"chain\t{dmsh_chain.version()}\n")
    sello_ruta = destino / "inputs.tsv"
    previo = None
    if sello_ruta.is_file():
        previo = "\n".join(sello_ruta.read_text(
            encoding="utf-8", errors="replace").splitlines()[:3]) + "\n"
    if previo != sello:
        # Sin sello tampoco vale el reuse: un lote cancelado tras
        # mover .spv pero antes de escribir inputs.tsv dejaba
        # shaders de otro perfil/cadena contando como traducidos.
        for viejo in list(destino.glob("*.spv")) + list(destino.glob("*.res.json")):
            viejo.unlink(missing_ok=True)
    # Locate por hash (vk_android_build.locate): el índice del mapa
    # es del split que hizo el perfil; otro split numera distinto y
    # leer por índice daría el código de otro shader. Se verifica
    # cada registro contra su clave con skey de shader_split.py y,
    # si no está donde el mapa dice, se busca en su etapa.
    skey = _skey(ctx)
    paquetes = {}
    def registro(archivo, indice):
        if archivo not in paquetes:
            ruta = pkg / archivo
            if not ruta.is_file():
                return None
            fd, offsets = ns["record_index"](str(ruta))
            paquetes[archivo] = (fd, offsets, ruta)
        fd, offsets, ruta = paquetes[archivo]
        if not 0 <= indice < len(offsets) - 1:
            return None
        return os.pread(fd, offsets[indice + 1] - offsets[indice], offsets[indice])
    indice_claves = None
    def localizar(clave):
        nonlocal indice_claves
        archivo, indice = loc[clave]
        rec = registro(archivo, indice)
        if rec is not None and _clave_registro(rec, skey) == clave:
            return archivo, rec
        if indice_claves is None:
            indice_claves = {}
            for f in sorted(pkg.glob("*.bin")):
                if f.name in paquetes:
                    fd, offsets, _ruta = paquetes[f.name]
                else:
                    fd, offsets = ns["record_index"](str(f))
                    paquetes[f.name] = (fd, offsets, f)
                for j in range(len(offsets) - 1):
                    r = os.pread(fd, offsets[j + 1] - offsets[j], offsets[j])
                    k = _clave_registro(r, skey)
                    if k:
                        indice_claves.setdefault((f.name[:2], k), (f.name, r))
        return indice_claves.get((archivo[:2], clave), (archivo, None))
    trabajo = ctx.trabajo / "shaders" / "xlate"
    trabajo.mkdir(parents=True, exist_ok=True)
    fn = _traductor()
    claves = [k for k in loc if k not in ausentes]
    hechos = fallos = 0
    lote = []
    try:
        for clave in claves:
            spv = destino / f"{clave}.spv"
            res = destino / f"{clave}.res.json"
            if spv.is_file() and spv.stat().st_size > 0 \
                    and res.is_file() and res.stat().st_size > 0:
                hechos += 1
                continue
            archivo, rec = localizar(clave)
            if rec is None:
                raise Error(f"el paquete no trae el shader {clave} "
                            f"(el mapa lo pone en {loc[clave][0]}#{loc[clave][1]}): "
                            "otro split u otra versión")
            job, _c1 = ns["job_for"](clave, archivo, rec, str(trabajo))
            lote.append(job)
            if len(lote) >= 64:
                fallos += _traducir_lote(fn, lote, trabajo, destino)
                hechos += len(lote)
                lote = []
                progreso(hechos, len(claves), "traduciendo shaders a SPIR-V")
        if lote:
            fallos += _traducir_lote(fn, lote, trabajo, destino)
            hechos += len(lote)
    finally:
        # CPython vive entre etapas y builds: un error o un
        # cancelar dejaba un FD por paquete abierto para siempre
        # hasta agotar el límite del proceso.
        for fd, _offsets, _ruta in paquetes.values():
            try:
                os.close(fd)
            except OSError:
                pass
        paquetes.clear()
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
    # Sin restos de lotes anteriores: un .spv viejo contaba como
    # traducido aunque este lote fallara para esa clave. Log por
    # lote: el traductor lo trunca y solo quedaba el último.
    for job in lote:
        (trabajo / f"{job['key']}.spv").unlink(missing_ok=True)
        (trabajo / f"{job['key']}.res.json").unlink(missing_ok=True)
    log = trabajo / f"xlate-{lote[0]['key']}.log"
    argv = (ctypes.c_char_p * 2)(str(job_ruta).encode(), str(trabajo).encode())
    rc = fn(2, argv, str(log).encode())
    fallos = 0
    for job in lote:
        clave = job["key"]
        spv = trabajo / f"{clave}.spv"
        res = trabajo / f"{clave}.res.json"
        if spv.is_file() and spv.stat().st_size > 0 \
                and res.is_file() and res.stat().st_size > 0:
            os.replace(spv, destino / spv.name)
            os.replace(res, destino / res.name)
        else:
            fallos += 1
    if rc != 0 and not fallos:
        fallos = len(lote)
    return fallos


# -------------------------------------------------------------- terminar

def _terminar_kit(ctx, title):
    """Los archivos de juego del kit en el pack, como Kits.keep del
    original: profile.bin/seed.bin/programs.bin en pack/kit/ (y en la
    raíz del pack, donde el arranque iOS lee profile.bin) y el
    registro pack/kit/kit.tsv de qué kit se construyó.

    Fuente, en orden: profiles/<title>.* del kit fijado en la etapa
    del kit; si no vino, los del perfil (profile.bin, vk_prewarm.bin
    como seed y vk_programs.bin como programs, el mapa de kits.py).
    Lo que ninguna fuente trae se borra del pack: un profile.bin de
    un kit anterior fingiría ser el de este build. Sin manifiesto
    del kit, el registro se escribe con lo fijado en kit-fijado.tsv
    (origen/versión/huella) y build/play vacíos, como el registro de
    un kit sin firmar del original: no se inventan resúmenes."""
    kit = ctx.trabajo / "kit"
    destino_kit = ctx.pack / "kit"
    destino_kit.mkdir(parents=True, exist_ok=True)
    fuentes = [
        ("profile.bin", [kit / "profiles" / f"{title}.profile.bin",
                         ctx.g.dir / "profile.bin"]),
        ("seed.bin", [kit / "profiles" / f"{title}.seed",
                      ctx.g.dir / "vk_prewarm.bin"]),
        ("programs.bin", [kit / "profiles" / f"{title}.programs",
                          ctx.g.dir / "vk_programs.bin"]),
    ]
    for nombre, candidatos in fuentes:
        origen = next((c for c in candidatos if c.is_file()
                       and c.stat().st_size > 0), None)
        if nombre == "profile.bin" and origen is None:
            # Sin profile.bin el pack no arranca (ArranqueHost lo
            # exige) y tools.zip no trae profiles/: en el APK bundled
            # lo genera nxGenericProfiles. Aquí se genera igual, en
            # proceso y sin subprocesos, desde el game.tsv ya puesto
            # (kit o app) con gen_runtime_profile.py de tools.zip.
            generador = (ctx.herramientas / "engine" / "peanuts"
                         / "profile" / "gen_runtime_profile.py")
            if not generador.is_file():
                raise Error("falta profile.bin y tools.zip no trae "
                            "gen_runtime_profile.py para generarlo")
            generado = ctx.trabajo / "profile-generado.bin"
            generado.unlink(missing_ok=True)
            rc = ctx.pack_android.run_in_process(
                generador, ["profile", title, str(generado)],
                {"DM_GAME": title}, ctx.trabajo / "profile.log")
            if rc != 0 or not generado.is_file() or generado.stat().st_size == 0:
                raise Error(f"no se pudo generar profile.bin (código {rc}); "
                            "ver profile.log")
            origen = generado
        if nombre == "profile.bin" and \
                origen.read_bytes()[:4] not in (b"PNPR", b"RPNP"):
            raise Error("profile.bin no es un perfil PNPR del host genérico: "
                        "no se deja un pack que no arrancaría")
        for destino in (ctx.pack / nombre, destino_kit / nombre):
            if origen is None:
                destino.unlink(missing_ok=True)
            elif origen.resolve() != destino.resolve():
                shutil.copyfile(origen, destino)
    manifiesto = kit / "kit.tsv"
    if manifiesto.is_file():
        shutil.copyfile(manifiesto, destino_kit / "kit.tsv")
        return
    fijado = {}
    registro = ctx.trabajo / "kit-fijado.tsv"
    if registro.is_file():
        for linea in registro.read_text(encoding="utf-8").splitlines():
            clave, _, valor = linea.partition("\t")
            if clave:
                fijado[clave] = valor
    filas = [("title_id", title), ("version", fijado.get("version", "")),
             ("sha256", fijado.get("sha256", "")), ("build", ""),
             ("play", ""), ("origen", fijado.get("origen", ""))]
    escribir_lf(destino_kit / "kit.tsv",
                "".join(f"{k}\t{v}\n" for k, v in filas))


def etapa_terminar(a):
    ctx = Contexto(a)
    pa = ctx.pack_android
    mods = pa.dump_modules(ctx.g, ctx.exe)
    _revisar_modulos(mods)
    faltan = [m for m in mods
              if not (ctx.pack / f"{m}.patched.bin").is_file()
              or not (ctx.pack / f"{m}.apple.key").is_file()]
    if faltan:
        raise Error(f"la conversión no terminó para: {' '.join(faltan)}")
    shutil.copyfile(ctx.g.dir / "game.tsv", ctx.pack / "game.tsv")
    pa.place_cheats(ctx.g, ctx.pack)
    _terminar_kit(ctx, a.title)
    sys.path.insert(0, str(ctx.herramientas / "packer"))
    import dmsh_chain
    shaders = ctx.pack / "shaders" / f"spv-{dmsh_chain.version()}"
    sin_shaders = (ctx.trabajo / "shaders" / "sin-shaders.tsv").is_file()
    if not sin_shaders and not (shaders / "inputs.tsv").is_file():
        raise Error("la librería de shaders no está terminada (inputs.tsv)")
    ids = {m: pa.nso_build_id(ctx.exe / m) for m in mods}
    top = ctx.juego.parent if ctx.pack_dump.nup.is_nup(ctx.juego) else ctx.juego
    def rel(p):
        p = Path(p)
        # is_relative_to, no prefijo de texto: /a/bc no está en /a/b.
        return p.relative_to(top).as_posix() if p.is_relative_to(top) else str(p)
    filas = [("format", "1"), ("title_id", a.title),
             ("name", ctx.g.get("name", "")), ("version", str(ctx.ver)),
             ("target", "ios"), ("modules", " ".join(mods)),
             *[("build", f"{m}={ids[m]}") for m in mods],
             ("romfs", rel(ctx.romfs)),
             *[("aoc", f"{i}\t{rel(p)}") for i, p in pa.indexed_aoc(ctx.dlc, ctx.app)]]
    if not sin_shaders:
        filas.append(("shaders", shaders.relative_to(ctx.pack).as_posix()))
    # Filas variant del contrato (pack_android variant_overlays):
    # solo variantes completas en el pack —cada módulo reescrito en
    # pack/<variante>/ con su clave—, con su overlay de RomFS o «-».
    # La etapa de reescribir aún no hace variantes: sin carpeta
    # completa no se escribe la fila, no se promete una que no hay.
    try:
        variantes = pa.variants(ctx.g)
    except Exception:
        variantes = []
    for nombre_var, mods_var in variantes:
        carpeta_var = ctx.pack / nombre_var
        completa = nombre_var.isalnum() and all(
            (carpeta_var / f"{m}.patched.bin").is_file()
            and ((carpeta_var / f"{m}.apple.key").is_file()
                 or (carpeta_var / f"{m}.android.key").is_file())
            for m in mods_var)
        if completa:
            overlay = (f"{nombre_var}/romfs"
                       if (carpeta_var / "romfs").is_dir() else "-")
            filas.append(("variant", f"{nombre_var}\t{overlay}"))
    # Sin pa.commit(): llama a git por subprocess y en el iPhone no
    # hay subprocesos que valgan (LiveContainer); la fila dice la
    # versión de esta app, o el commit si CI lo pasa por entorno.
    filas.append(("packer", os.environ.get("DM_PACKER_COMMIT")
                  or f"peanuts-ios-{VERSION_APP}"))
    # Filas del contrato (pack_android contract_rows): la clave de
    # reescritura de cada módulo tal como quedó en su .apple.key y
    # la cadena de shaders de la librería que lleva el pack.
    for m in mods:
        clave_f = ctx.pack / f"{m}.apple.key"
        if clave_f.is_file():
            filas.append(("rewrite_key",
                          f"{m}\t{clave_f.read_text().strip()}"))
    if not sin_shaders:
        filas.append(("chain", dmsh_chain.version()))
    # romfs.txt: la especificación DM_ROMFS exacta del RomFS usado
    # en este build (carpeta o «<.nup>:base/romfs»), que es lo que
    # RutasJuego.romfs lee al arrancar; pack.tsv lleva la relativa.
    escribir_lf(ctx.pack / "romfs.txt", str(ctx.romfs) + "\n")
    # aoc.txt: lo mismo para cada DLC, «<índice>\t<especificación>»
    # con la ruta de este build (carpeta RomFS del volcado,
    # «<.nup>:addon/<title ID>/romfs» o «<directo>/nsp-direct.tsv:
    # aoc/<índice>»); el arranque lo monta en DM_AOC_DIR como
    # Pack.aocLinks del original. Sin DLC, archivo vacío: un aoc.txt
    # de un build anterior no debe resucitar DLC ya quitados. Las
    # filas aoc de pack.tsv quedan como el contrato del original.
    escribir_lf(ctx.pack / "aoc.txt", "".join(
        f"{i}\t{p}\n" for i, p in pa.indexed_aoc(ctx.dlc, ctx.app)))
    # Un salto en un valor (el nombre del juego viene del perfil)
    # inyectaría filas en pack.tsv; el tabulador solo se aplana
    # donde no es subcolumna del contrato (aoc/variant/rewrite_key).
    filas = [(k, re.sub(r"[\r\n]+", " ", str(v))
              if k in ("aoc", "variant", "rewrite_key")
              else re.sub(r"[\t\r\n]+", " ", str(v)))
             for k, v in filas]
    tmp = ctx.pack / "pack.tsv.partial"
    escribir_lf(tmp, "".join(f"{k}\t{v}\n" for k, v in filas))
    os.replace(tmp, ctx.pack / "pack.tsv")
    progreso(1, 1, f"pack terminado (versión {ctx.ver}, "
                   f"{len(ctx.dlc)} DLC)")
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
    ap.add_argument("--permiso", type=int, default=0, choices=(0, 1, 2))
    ap.add_argument("--kit-local")
    a = ap.parse_args()
    a.title = a.title.upper()
    if not re.fullmatch(r"[0-9A-F]{16}", a.title):
        print(f"[RED] title ID no válido: {a.title}", file=sys.stderr)
        return 1
    try:
        return ETAPAS[a.etapa](a)
    except Error as e:
        print("[RED] " + " ".join(str(e).splitlines()), file=sys.stderr,
              flush=True)
        return 1
    except KeyboardInterrupt:
        print("[RED] cancelado", file=sys.stderr, flush=True)
        return 130
    except Exception as e:  # motivo veraz, nunca éxito fingido
        import traceback
        traceback.print_exc()
        detalle = " ".join(str(e).splitlines())[:300]
        print(f"[RED] la etapa paró ({type(e).__name__}): {detalle}",
              file=sys.stderr, flush=True)
        return 1


if __name__ == "__main__":
    sys.exit(main())
