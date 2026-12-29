#!/usr/bin/env python3
"""Verificación de contenido de la IPA (paso Empaquetar IPA).

Extraído del workflow: el bloque run: con expresiones
de GitHub superaba el límite de 21000 caracteres de GitHub
Actions. Se ejecuta con cwd ios/ y argv: versión del
upstream y «run_number.run_attempt». Código idéntico al
heredoc que vivía en ios.yml.
"""
import ast, hashlib, io, json, os, plistlib, re, sys
import unicodedata, zipfile
z = zipfile.ZipFile("PeanutsNative-iOS.ipa")
nombres = z.namelist()
errores = []
if len(nombres) != len(set(nombres)):
    errores.append("entradas duplicadas en la IPA")
# Colisión caja/Unicode: dos entradas que solo difieren
vistos = {}
for n in nombres:
    clave = unicodedata.normalize("NFC", n).casefold()
    if clave in vistos and vistos[clave] != n:
        errores.append(f"colisión caja/Unicode en la IPA: "
                       f"{n} y {vistos[clave]}")
    vistos[clave] = n
# CRC de todas las entradas: solo se leían Info.plist y
corrupta = z.testzip()
if corrupta:
    errores.append(f"CRC roto en la IPA: {corrupta}")
# Entradas que LiveContainer puede abrir (ronda 21):
for info in z.infolist():
    if info.flag_bits & 0x1:
        errores.append(
            f"entrada cifrada en la IPA: {info.filename}")
    if info.compress_type not in (0, 8):
        errores.append(
            f"método de compresión {info.compress_type} "
            f"en la IPA (solo store/deflate): "
            f"{info.filename}")
for n in nombres:
    if n.startswith("/") or ".." in n.split("/"):
        errores.append(f"ruta que escapa: {n}")
    # Componentes que al extraer se normalizan y
    # colisionan con otra entrada (./, //, barra
    # invertida) o disfrazan el nombre (bidi/
    # invisibles), también anidados bajo python/ o
    # Frameworks/ donde el primer nivel no los ve
    # (r97); zip -r desde el .app no los produce.
    _partes = n.rstrip("/").split("/")
    if "\\" in n or any(
            p in ("", ".", "..") for p in _partes) \
            or any(unicodedata.category(c) in
                   ("Cc", "Cf", "Zl", "Zp")
                   or (unicodedata.category(c)
                       == "Zs" and c != " ")
                   for c in n):
        errores.append(
            "componente vacío/./.. o bidi en la "
            f"IPA: {n!r}")
    # zip guarda la entrada de carpeta «Payload/»:
    if n != "Payload/" and not n.startswith(
            "Payload/PeanutsIOS.app/"):
        errores.append(f"fuera del .app: {n}")
    bajo = n.lower()
    # Lista alineada con preparar_ci_repo/tools.zip
    if bajo.endswith((".keys", ".p12", ".mobileprovision",
                      ".nsp", ".xci", ".nsz", ".xcz",
                      ".ipa", ".nup", ".pnk", ".nca",
                      ".tik", ".wad", ".cia", ".iso",
                      ".pem", ".key", ".cer", ".der",
                      ".p8", ".jks", ".keystore")) \
            or "/.git/" in n \
            or bajo.endswith(".ds_store") \
            or bajo.rsplit("/", 1)[-1].startswith(".env"):
        errores.append(f"prohibido en la IPA: {n}")
base = "Payload/PeanutsIOS.app/"
# Primer nivel del .app cerrado (ronda 8): IPA == .app
primer_nivel = {n[len(base):].split("/")[0]
                for n in nombres
                if n.startswith(base) and n != base}
esperado_nivel = {
    "PeanutsIOS", "Info.plist", "Assets.car",
    "catalogo.json", "interruptores.json",
    "amiibo_db.tsv", "root_keys.toml", "standard.ttf",
    "OFL.txt", "controller-art.txt",
    "nintendo_ext.ttf", "LICENSE", "NOTICE",
    "LICENSE-MIT-nxnative", "pack", "python",
    "Frameworks"}
# PkgInfo lo crea Xcode; si deja de crearlo no es un
if not esperado_nivel <= primer_nivel or \
        not primer_nivel <= esperado_nivel | {"PkgInfo"}:
    errores.append(
        f"primer nivel del .app {sorted(primer_nivel)} "
        f"!= {sorted(esperado_nivel)} (+PkgInfo)")
# PkgInfo presente pero con otro tipo (ronda 21): se
if base + "PkgInfo" in nombres and \
        z.read(base + "PkgInfo") != b"APPL????":
    errores.append(
        f"PkgInfo != APPL???? en la IPA: "
        f"{z.read(base + 'PkgInfo')!r}")
# pack/ cerrado (ronda 10): el primer nivel cerraba
en_pack = {n[len(base + "pack/"):] for n in nombres
           if n.startswith(base + "pack/")
           and n != base + "pack/"}
if en_pack != {"tools.zip", "version.txt"}:
    errores.append(f"pack/ en la IPA {sorted(en_pack)} "
                   "!= tools.zip+version.txt")
# Frameworks enteros (ronda 11): el primer nivel y
frameworks_ipa = set()
for n in nombres:
    m = re.match(re.escape(base) +
                 r"Frameworks/([^/]+)\.framework/", n)
    if m:
        frameworks_ipa.add(m.group(1))
for fw in sorted(frameworks_ipa):
    binario_fw = (base + f"Frameworks/{fw}.framework/"
                  f"{fw}")
    if binario_fw not in nombres or \
            z.getinfo(binario_fw).file_size == 0:
        errores.append(
            f"framework sin binario en la IPA: {fw}")
# Raíz de Frameworks/ e Info.plist de cada framework
for n in nombres:
    if n.startswith(base + "Frameworks/"):
        resto = n[len(base + "Frameworks/"):]
        if resto and "/" not in resto.rstrip("/") \
                and resto != "libcapstone.dylib" \
                and not resto.rstrip("/").endswith(
                    ".framework"):
            errores.append(
                f"archivo suelto en Frameworks/: {n} "
                "(sombra @rpath no afirmada)")
for fw in sorted(frameworks_ipa):
    plist_fw = (base + f"Frameworks/{fw}.framework/"
                "Info.plist")
    if plist_fw not in nombres:
        errores.append(
            f"framework sin Info.plist en la IPA: {fw}")
        continue
    try:
        datos_fw = plistlib.loads(z.read(plist_fw))
    except Exception as e:
        errores.append(
            f"Info.plist de {fw}.framework ilegible: {e}")
        continue
    if datos_fw.get("CFBundleExecutable") not in (
            None, fw):
        errores.append(
            f"{fw}.framework declara ejecutable "
            f"{datos_fw.get('CFBundleExecutable')!r}")
    if datos_fw.get("CFBundlePackageType") not in (
            None, "FMWK"):
        errores.append(
            f"{fw}.framework declara paquete "
            f"{datos_fw.get('CFBundlePackageType')!r}")
    minos_fw = datos_fw.get("MinimumOSVersion")
    if minos_fw is not None:
        # Tipo exacto (ronda 21): str(26.0) convertía
        if not isinstance(minos_fw, str):
            errores.append(
                f"{fw}.framework MinimumOSVersion "
                f"no string: {minos_fw!r}")
            continue
        try:
            partes = tuple(int(p) for p in
                           minos_fw.split("."))
        except ValueError:
            partes = (99,)
        if partes > (26, 0):
            errores.append(
                f"{fw}.framework MinimumOSVersion "
                f"{minos_fw} > 26.0")
# Python que viaja fuera de tools.zip (ronda 14): la
n_py_ipa = 0
conjunto_nombres = set(nombres)
for n in sorted(nombres):
    bajo = n.lower()
    nombre_bajo = bajo.rsplit("/", 1)[-1]
    if nombre_bajo.endswith(".pth") or nombre_bajo in (
            "sitecustomize.py", "usercustomize.py",
            "sitecustomize.pyc", "usercustomize.pyc"):
        errores.append(
            f"auto-ejecutable Python en la IPA: {n}")
    if bajo.endswith(".pyc"):
        if "/__pycache__/" in bajo:
            carpeta, archivo = n.rsplit(
                "/__pycache__/", 1)
            fuente = (carpeta + "/" +
                      archivo.split(".")[0] + ".py")
        else:
            fuente = n[:-4] + ".py"
        if fuente not in conjunto_nombres:
            errores.append(
                f"bytecode sin fuente en la IPA: {n}")
    if not n.endswith(".py") or n.startswith(
            base + "pack/"):
        continue
    if {"test", "tests", "idle_test"} & \
            set(n.split("/")):
        continue
    n_py_ipa += 1
    try:
        ast.parse(z.read(n), filename=n,
                  feature_version=(3, 14))
    except (SyntaxError, ValueError) as e:
        errores.append(
            f"Python no parsea en la IPA: {n}: {e}")
print(f"IPA: {n_py_ipa} .py fuera de tools.zip "
      "parsean (3.14)")
if n_py_ipa < 400:
    errores.append(
        f"IPA con {n_py_ipa} .py < suelo 400 "
        "(stdlib a medias)")
for info in z.infolist():
    nombre = info.filename.rsplit("/", 1)[-1]
    if info.file_size == 0 and (
            re.search(r"\.(so|dylib)(\.|$)", nombre)
            or re.search(r"/([^/]+)\.framework/\1$",
                         info.filename)):
        errores.append(
            f"Mach-O vacío en la IPA: {info.filename}")
for f in ("PeanutsIOS", "Info.plist", "Assets.car", "catalogo.json",
          "interruptores.json", "amiibo_db.tsv", "root_keys.toml",
          "standard.ttf", "OFL.txt", "controller-art.txt",
          "nintendo_ext.ttf", "LICENSE", "NOTICE",
          "LICENSE-MIT-nxnative", "pack/tools.zip", "pack/version.txt",
          "python/lib/python3.14/os.py",
          "python/lib/python3.14/encodings/__init__.py",
          "python/lib/python3.14/runpy.py",
          "python/lib/python3.14/json/__init__.py",
          "python/lib/python3.14/zipfile/__init__.py",
          "python/lib/python3.14/ctypes/__init__.py",
          "Frameworks/Python.framework/Python",
          "Frameworks/libcapstone.dylib"):
    if base + f not in nombres:
        errores.append(f"falta {f} en la IPA")
    elif z.getinfo(base + f).file_size == 0:
        # Existir vacío pasaba: catálogo/interruptores/
        errores.append(f"{f} vacío en la IPA")
# JSON del bundle parseable y con contenido: un
ids_catalogo = None
for f, suelo in (("catalogo.json", 250),
                 ("interruptores.json", 600)):
    if base + f in nombres:
        try:
            datos = json.loads(
                z.read(base + f),
                parse_constant=lambda c: (_ for _ in ()).throw(
                    ValueError(f"constante JSON no estricta {c}")))
            if not isinstance(datos, list) \
                    or len(datos) < suelo:
                errores.append(f"{f} con "
                               f"{len(datos) if isinstance(datos, list) else '?'} "
                               f"filas < suelo {suelo}")
            elif f == "catalogo.json":
                ids_catalogo = {j.get("titleID")
                                for j in datos
                                if isinstance(j, dict)}
        except Exception as e:
            errores.append(f"{f} no parsea como JSON: {e}")
if base + "amiibo_db.tsv" in nombres:
    lineas = z.read(base + "amiibo_db.tsv").count(b"\n")
    if lineas < 1000:
        errores.append(f"amiibo_db.tsv con {lineas} "
                       "líneas < suelo 1000")
if not any(n.endswith("capstone/__init__.py")
           and z.getinfo(n).file_size > 0 for n in nombres):
    errores.append("falta paquete capstone en la IPA")
# La copia que el paquete carga por ctypes (ronda 21,
if not any(n.endswith("capstone/lib/libcapstone.dylib")
           and z.getinfo(n).file_size > 0 for n in nombres):
    errores.append(
        "falta capstone/lib/libcapstone.dylib en la IPA")
for modulo in ("_version", "block/_block", "frame/_frame"):
    # Mismo sufijo importable e identidad que en
    prefijo = base + "python/lib/python3.14/site-packages/lz4/" + modulo
    patron_lz4 = re.compile(
        re.escape(prefijo) +
        r"(\.so|\.abi3\.so|\.fwork|"
        r"\.cpython-314-[a-z0-9_-]+\.(so|fwork))$")
    entradas = [n for n in nombres
                if patron_lz4.fullmatch(n)
                and z.getinfo(n).file_size]
    if len(entradas) != 1:
        errores.append(f"extensión lz4/{modulo} ausente o duplicada en la IPA")
    elif entradas[0].endswith(".fwork"):
        try:
            relativo = z.read(entradas[0]).decode(
                "utf-8").strip()
        except UnicodeDecodeError:
            relativo = ""
            errores.append(
                f"marcador {entradas[0]} no es UTF-8")
        esperado = {"lz4." + modulo.replace("/", "."),
                    modulo.rsplit("/", 1)[-1]}
        partes = relativo.split("/")
        destino = base + relativo
        if (len(partes) != 3 or partes[0] != "Frameworks"
                or partes[1] != partes[2] + ".framework"
                or partes[2] not in esperado
                or destino not in conjunto_nombres
                or not z.getinfo(destino).file_size):
            errores.append(f"marcador {entradas[0]} sin binario lz4 en la IPA: {relativo!r}")
# Módulos Python de capstone/lz4 (como en Meter Python):
for m in ("capstone/arm64.py", "lz4/__init__.py",
          "lz4/block/__init__.py", "lz4/frame/__init__.py"):
    if not any(n.endswith("/" + m)
               and z.getinfo(n).file_size > 0 for n in nombres):
        errores.append(f"falta {m} en la IPA")
# Licencias del bundle exactas contra el engine reunido
for f, origen in (("LICENSE", "../engine/peanuts/LICENSE"),
                  ("LICENSE-MIT-nxnative",
                   "../engine/apple/LICENSE")):
    if base + f in nombres and os.path.isfile(origen):
        if z.read(base + f) != open(origen, "rb").read():
            errores.append(f"{f} en la IPA != {origen}")
if base + "NOTICE" in nombres and b"AmiiboAPI" not in z.read(
        base + "NOTICE"):
    errores.append("NOTICE en la IPA sin el aviso de AmiiboAPI")
# NOTICE entero exacto contra su fuente (ronda 7): es
if base + "NOTICE" in nombres and os.path.isfile(
        "../ios/PeanutsIOS/NOTICE"):
    if z.read(base + "NOTICE") != open(
            "../ios/PeanutsIOS/NOTICE", "rb").read():
        errores.append("NOTICE en la IPA != "
                       "../ios/PeanutsIOS/NOTICE")
# Licencias de capstone/lz4 dentro de la IPA (ronda 7):
for paquete in ("capstone", "lz4"):
    if not any(paquete in n.split("/")[-2:-1] or
               any(parte.startswith(paquete)
                   for parte in n.split("/")[:-1])
               for n in nombres
               if n.rsplit("/", 1)[-1].upper().startswith(
                   ("LICENSE", "COPYING"))
               and z.getinfo(n).file_size > 0):
        errores.append(f"sin licencia de {paquete} en la IPA")
# IPA == .app en disco, entrada a entrada: antes solo
app_disco = ("build/Build/Products/Release-iphoneos/"
             "PeanutsIOS.app")
for info in z.infolist():
    n = info.filename
    # Permisos legibles (ronda 9): solo se afirmaba el
    modo = info.external_attr >> 16
    if n.endswith("/"):
        if modo & 0o500 != 0o500:
            errores.append(
                f"carpeta sin r+x del dueño en la IPA: "
                f"{n} modo {modo & 0o7777:o}")
    elif not modo & 0o400:
        errores.append(
            f"archivo sin lectura del dueño en la IPA: "
            f"{n} modo {modo & 0o7777:o}")
    # Sin setuid/setgid/sticky ni escribible por todos
    if modo & 0o7000:
        errores.append(
            f"setuid/setgid/sticky en la IPA: {n} "
            f"modo {modo & 0o7777:o}")
    if modo & 0o002:
        errores.append(
            f"escribible por todos en la IPA: {n} "
            f"modo {modo & 0o7777:o}")
    if n.endswith("/") or not n.startswith(base):
        continue
    disco = os.path.join(app_disco, n[len(base):])
    if not os.path.isfile(disco):
        errores.append(f"en la IPA pero no en el .app: {n}")
    elif hashlib.sha256(z.read(n)).digest() != hashlib.sha256(
            open(disco, "rb").read()).digest():
        errores.append(f"IPA != .app en disco: {n}")
    # Mach-O embebido con permiso de ejecución: solo se
    nombre = n.rsplit("/", 1)[-1]
    es_framework = re.search(
        r"/([^/]+)\.framework/\1$", n) is not None
    if (re.search(r"\.(so|dylib)(\.|$)", nombre)
            or es_framework) \
            and not (info.external_attr >> 16) & 0o111:
        errores.append(f"Mach-O sin permiso x en la IPA: {n}")
# Y al revés (ronda 6): la ronda 5 solo recorría las
en_ipa = set(nombres)
pila = [(app_disco, ())]
while pila:
    carpeta, ancestros = pila.pop()
    real = os.path.realpath(carpeta)
    if real in ancestros:
        continue
    ancestros = ancestros + (real,)
    for nombre in sorted(os.listdir(carpeta)):
        ruta = os.path.join(carpeta, nombre)
        rel = os.path.relpath(ruta, app_disco)
        if os.path.isdir(ruta):
            if base + rel + "/" not in en_ipa:
                errores.append(
                    f"carpeta del .app sin entrada en la IPA: {rel}")
            pila.append((ruta, ancestros))
        elif os.path.isfile(ruta):
            if base + rel not in en_ipa:
                errores.append(
                    f"en el .app pero no en la IPA: {rel}")
        else:
            errores.append(f"no regular en el .app: {rel}")
# Recursos del bundle exactos contra su fuente en
for f in ("catalogo.json", "interruptores.json",
          "amiibo_db.tsv", "root_keys.toml",
          "standard.ttf", "OFL.txt",
          "controller-art.txt", "nintendo_ext.ttf",
          "pack/tools.zip", "pack/version.txt"):
    origen = os.path.join("../ios/PeanutsIOS", f)
    if base + f in nombres and os.path.isfile(origen):
        if z.read(base + f) != open(origen, "rb").read():
            errores.append(f"{f} en la IPA != {origen}")
# Y contra su origen real (ronda 8): exacto contra la
for f, origen in (
        ("root_keys.toml",
         "../engine/kits/trust/root_keys.toml"),
        ("standard.ttf", "../upstream/peanuts-native/"
         "third_party/fonts/"
         "NotoSans-Regular-subset.ttf"),
        ("OFL.txt", "../upstream/peanuts-native/"
         "third_party/fonts/OFL.txt")):
    if base + f in nombres:
        if not os.path.isfile(origen):
            errores.append(f"sin origen de {f}: {origen}")
        elif z.read(base + f) != open(origen, "rb").read():
            errores.append(f"{f} en la IPA != {origen}")
# tools.zip anidado entero, no solo no-vacío (ronda 4):
if base + "pack/tools.zip" in nombres:
    datos_tools = z.read(base + "pack/tools.zip")
    try:
        tz = zipfile.ZipFile(io.BytesIO(datos_tools))
        corrupta = tz.testzip()
        if corrupta:
            errores.append(f"CRC roto en tools.zip: {corrupta}")
        tnombres = set(tz.namelist())
        for f in ("scripts/pack_ios.py",
                  "scripts/pack_android.py",
                  "scripts/pack_dump.py", "games/game.py",
                  "packer/patch_nso.py",
                  "packer/shader_split.py",
                  "kits/signing-key.pub",
                  "third_party/ryujinx/LICENSE.txt",
                  "third_party/zstd-zbic/LICENSE"):
            if f not in tnombres or tz.getinfo(f).file_size == 0:
                errores.append(f"tools.zip sin {f}")
        perfiles = sum(1 for n in tnombres if re.fullmatch(
            r"games/[0-9A-Fa-f]{16}/game\.tsv", n))
        if perfiles < 100:
            errores.append(f"tools.zip con {perfiles} perfiles "
                           "(bundled debe llevarlos todos)")
        print(f"tools.zip: {len(tnombres)} entradas, "
              f"{perfiles} perfiles")
        peso_tools = sum(tz.getinfo(n).file_size
                         for n in tnombres)
        print(f"tools.zip: {len(datos_tools)} B "
              f"comprimido, {peso_tools} B crudo")
        if len(tnombres) < 2400 or peso_tools < 500000000:
            errores.append(
                f"tools.zip {len(tnombres)} entradas/"
                f"{peso_tools} B < suelos 2400/"
                "500000000 B (¿tablas bundled "
                "caídas?)")
        # Perfiles exactos contra el catálogo y no
        ids_perfiles = {
            m.group(1).upper() for n in tnombres
            for m in [re.fullmatch(
                r"games/([0-9A-Fa-f]{16})/game\.tsv",
                n)] if m}
        if ids_catalogo is not None and \
                ids_perfiles != ids_catalogo:
            errores.append(
                "perfiles de tools.zip != catálogo: "
                f"solo en tools.zip "
                f"{sorted(ids_perfiles - ids_catalogo)[:5]}"
                f", solo en catálogo "
                f"{sorted(ids_catalogo - ids_perfiles)[:5]}")
        for n in tnombres:
            if re.fullmatch(
                    r"games/[0-9A-Fa-f]{16}/game\.tsv",
                    n) and tz.getinfo(n).file_size == 0:
                errores.append(
                    f"perfil vacío en tools.zip: {n}")
        # Modos del zip anidado (ronda 11): la IPA
        for info in tz.infolist():
            modo_t = info.external_attr >> 16
            if info.flag_bits & 0x1:
                errores.append(
                    "entrada cifrada en tools.zip: "
                    f"{info.filename}")
            if modo_t & 0o170000 == 0o120000:
                errores.append(
                    "symlink en tools.zip: "
                    f"{info.filename}")
            elif modo_t & 0o7777 != 0o644:
                errores.append(
                    f"modo {modo_t & 0o7777:o} != 644 "
                    f"en tools.zip: {info.filename}")
        # Prohibidos/duplicados/caja dentro del zip
        lista_t = tz.namelist()
        if len(lista_t) != len(set(lista_t)):
            errores.append("entradas duplicadas en tools.zip")
        vistos_t = {}
        for n in lista_t:
            clave = unicodedata.normalize(
                "NFC", n).casefold()
            if clave in vistos_t and vistos_t[clave] != n:
                errores.append(
                    f"colisión caja/Unicode en tools.zip: "
                    f"{n} y {vistos_t[clave]}")
            vistos_t[clave] = n
            if n.startswith("/") or ".." in n.split("/"):
                errores.append(
                    f"ruta que escapa en tools.zip: {n}")
            # Lista alineada con la de la IPA (ronda
            bajo_t = n.lower()
            nombre_t = bajo_t.rsplit("/", 1)[-1]
            if bajo_t.endswith(
                    (".keys", ".p12", ".mobileprovision",
                     ".nsp", ".xci", ".nsz", ".xcz",
                     ".ipa", ".nup", ".pnk", ".nca",
                     ".tik", ".wad", ".cia", ".iso",
                     ".pem", ".key", ".cer", ".der",
                     ".p8", ".jks", ".keystore",
                     ".pth")) \
                    or "/.git/" in n \
                    or bajo_t.endswith(".ds_store") \
                    or nombre_t.startswith(".env") \
                    or nombre_t in (
                        "sitecustomize.py",
                        "usercustomize.py",
                        "sitecustomize.pyc",
                        "usercustomize.pyc"):
                errores.append(
                    f"prohibido en tools.zip: {n}")
            if bajo_t.endswith(".pyc"):
                if "/__pycache__/" in bajo_t:
                    carpeta_t, archivo_t = n.rsplit(
                        "/__pycache__/", 1)
                    fuente_t = (
                        carpeta_t + "/" +
                        archivo_t.split(".")[0] + ".py")
                else:
                    fuente_t = n[:-4] + ".py"
                if fuente_t not in tnombres:
                    errores.append(
                        "bytecode sin fuente en "
                        f"tools.zip: {n}")
        # Obligatorios exactos contra su fuente
        for f, origen in (
                ("scripts/pack_ios.py",
                 "../tools/pack_ios.py"),
                ("scripts/pack_android.py",
                 "../upstream/peanuts-native/"
                 "scripts/pack_android.py"),
                ("scripts/pack_dump.py",
                 "../upstream/peanuts-native/"
                 "scripts/pack_dump.py"),
                ("games/game.py",
                 "../upstream/peanuts-native/"
                 "games/game.py"),
                ("packer/patch_nso.py",
                 "../upstream/peanuts-native/"
                 "packer/patch_nso.py"),
                ("packer/shader_split.py",
                 "../upstream/peanuts-native/"
                 "packer/shader_split.py"),
                ("kits/signing-key.pub",
                 "../upstream/peanuts-native/"
                 "kits/signing-key.pub"),
                ("third_party/ryujinx/LICENSE.txt",
                 "../upstream/peanuts-native/"
                 "third_party/ryujinx/LICENSE.txt"),
                ("third_party/zstd-zbic/LICENSE",
                 "../upstream/peanuts-native/"
                 "third_party/zstd-zbic/LICENSE")):
            if f in tnombres:
                if not os.path.isfile(origen):
                    errores.append(
                        f"sin origen de {f} en "
                        f"tools.zip: {origen}")
                elif tz.read(f) != open(
                        origen, "rb").read():
                    errores.append(
                        f"{f} en tools.zip != {origen}")
        # Eslabón Metal en tools.zip (ronda 23, sobre
        apple_fuente = {}
        carpeta_apple = "../engine/apple/tools"
        if os.path.isdir(carpeta_apple):
            for nombre in sorted(os.listdir(
                    carpeta_apple)):
                if re.fullmatch(r"dmsh_.*\.py", nombre) \
                        or nombre == "dmsh_pull.metal":
                    apple_fuente["apple-tools/" + nombre] = \
                        os.path.join(carpeta_apple, nombre)
        apple_fuente["engine/apple/gfx/nvn/"
                     "dmsh_chain.h"] = (
            "../engine/apple/gfx/nvn/dmsh_chain.h")
        if len(apple_fuente) < 20:
            errores.append(
                f"solo {len(apple_fuente)} piezas Apple "
                "en la fuente (suelo 20; ¿carpeta "
                "engine/apple/tools a medias?)")
        apple_zip = {n for n in tnombres
                     if n.startswith("apple-tools/")
                     or n == "engine/apple/gfx/nvn/"
                             "dmsh_chain.h"}
        if apple_zip != set(apple_fuente):
            errores.append(
                "apple-tools/dmsh_chain.h en tools.zip "
                "!= fuente: solo en tools.zip "
                f"{sorted(apple_zip - set(apple_fuente))[:5]}"
                ", solo en fuente "
                f"{sorted(set(apple_fuente) - apple_zip)[:5]}")
        for f, origen in sorted(apple_fuente.items()):
            if f not in tnombres:
                continue
            if not os.path.isfile(origen):
                errores.append(
                    f"sin origen de {f} en tools.zip: "
                    f"{origen}")
            elif tz.getinfo(f).file_size == 0:
                errores.append(f"tools.zip con {f} vacío")
            elif tz.read(f) != open(
                    origen, "rb").read():
                errores.append(
                    f"{f} en tools.zip != {origen}")
        cabecera_zip = "engine/apple/gfx/nvn/dmsh_chain.h"
        if cabecera_zip in tnombres:
            m_cadena = re.search(
                rb'#define DMSH_CHAIN "([0-9a-f]{12})"',
                tz.read(cabecera_zip))
            if not m_cadena:
                errores.append(
                    "dmsh_chain.h en tools.zip sin "
                    "DMSH_CHAIN de 12 hex (¿cabecera de "
                    "otra cadena o truncada?)")
            else:
                print("tools.zip: apple-tools "
                      f"{len(apple_zip)} piezas exactas, "
                      "DMSH_CHAIN "
                      f"{m_cadena.group(1).decode()}")
        # Sintaxis de todo el Python que viaja (ronda
        n_py = 0
        for n in sorted(tnombres):
            if not n.endswith(".py"):
                continue
            n_py += 1
            try:
                ast.parse(tz.read(n), filename=n,
                          feature_version=(3, 14))
            except (SyntaxError, ValueError) as e:
                errores.append(
                    f"Python no parsea en tools.zip: "
                    f"{n}: {e}")
        print(f"tools.zip: {n_py} .py parsean (3.14)")
        if n_py < 100:
            errores.append(
                f"tools.zip con {n_py} .py < suelo 100")
    except Exception as e:
        errores.append(f"tools.zip ilegible: {e}")
    if base + "pack/version.txt" in nombres:
        sello = z.read(base + "pack/version.txt").decode(
            "utf-8", "replace").strip()
        esperado = hashlib.sha256(
            b"tools.zip" + datos_tools).hexdigest()[:16]
        if sello != esperado:
            errores.append(f"version.txt {sello} != digest de "
                           f"tools.zip {esperado}")
for info in z.infolist():
    if (info.external_attr >> 16) & 0o170000 == 0o120000:
        errores.append(f"symlink en la IPA (sin materializar): {info.filename}")
info = z.getinfo(base + "PeanutsIOS")
if not (info.external_attr >> 16) & 0o111:
    errores.append("ejecutable sin permiso de ejecución en la IPA")
plist = plistlib.loads(z.read(base + "Info.plist"))
if plist.get("CFBundleIdentifier") != "dev.peanuts.ios":
    errores.append(f"bundle id en IPA: {plist.get('CFBundleIdentifier')}")
if plist.get("CFBundleShortVersionString") != sys.argv[1]:
    errores.append(f"versión en IPA: {plist.get('CFBundleShortVersionString')} != {sys.argv[1]}")
if plist.get("CFBundleVersion") != sys.argv[2]:
    errores.append(f"build en IPA: {plist.get('CFBundleVersion')} != {sys.argv[2]}")
if z.getinfo(base + "PeanutsIOS").file_size == 0:
    errores.append("ejecutable vacío en la IPA")
# Peso por pieza (r82/r83), forma bundled actual:
# tools.zip = 282 perfiles+tablas, 675 MiB crudos,
# deflate 150-215 MB (suelo 100 MB; sin tablas
# ~7,6 MB, pasaba el suelo r82 de 4 MB). .app
# 235-265 MB (suelo 170), IPA 190-210 (suelo 120).
# Si Sebastián elige remote, revertir estos suelos.
# Inventario impreso:
peso = {}
for info in z.infolist():
    if info.filename.startswith(base) and \
            not info.filename.endswith("/"):
        pieza = info.filename[len(base):].split("/")[0]
        peso[pieza] = peso.get(pieza, 0) + info.file_size
for pieza in sorted(peso, key=peso.get, reverse=True):
    print(f"peso .app {pieza}: {peso[pieza]} B")
print(f"peso .app total sin comprimir: "
      f"{sum(peso.values())} B")
suelos_peso = {
    "PeanutsIOS": 20000000, "pack": 100000000,
    "python": 15000000, "Frameworks": 8000000,
    "catalogo.json": 50000,
    "interruptores.json": 250000,
    "amiibo_db.tsv": 60000, "standard.ttf": 200000,
    "LICENSE": 20000, "NOTICE": 1000, "OFL.txt": 2000,
    "controller-art.txt": 250000,
    "nintendo_ext.ttf": 2000,
    "root_keys.toml": 100, "Assets.car": 10000,
    "Info.plist": 500}
for pieza, suelo in suelos_peso.items():
    if peso.get(pieza, 0) < suelo:
        errores.append(
            f"peso {pieza} {peso.get(pieza, 0)} B < "
            f"suelo {suelo} B (¿pieza caída o a medias?)")
if sum(peso.values()) < 170000000:
    errores.append(
        f"peso .app {sum(peso.values())} B < suelo "
        "170000000 B (¿tablas bundled/tools fuera?)")
for ruta, suelo in (
        ("pack/tools.zip", 100000000),
        ("Frameworks/Python.framework/Python", 3000000),
        ("Frameworks/libcapstone.dylib", 1000000)):
    if base + ruta not in nombres or \
            z.getinfo(base + ruta).file_size < suelo:
        errores.append(
            f"peso {ruta} < suelo {suelo} B en la IPA")
for n in nombres:
    if n.endswith("capstone/lib/libcapstone.dylib") and \
            z.getinfo(n).file_size < 1000000:
        errores.append(
            f"peso {n} < suelo 1000000 B en la IPA")
print(f"IPA: {len(nombres)} entradas, versión {plist.get('CFBundleShortVersionString')} build {plist.get('CFBundleVersion')}")
for e in errores:
    print("ERROR IPA:", e)
sys.exit(1 if errores else 0)
