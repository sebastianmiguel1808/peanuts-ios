"""Pruebas locales. Desde la raíz, python3 -B -m unittest discover -s tools/tests."""
import gzip
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
import zipfile
from unittest.mock import patch

from tools import pack_ios as packer

RAIZ = Path(__file__).resolve().parents[2]


class PruebasIOS(unittest.TestCase):
    def setUp(self):
        temporal = tempfile.TemporaryDirectory()
        self.addCleanup(temporal.cleanup)
        self.base = Path(temporal.name)
        self.ctx = SimpleNamespace(
            pack=self.base / "pack",
            g=SimpleNamespace(dir=self.base, id="0100123456789001", rows=[]),
            game=SimpleNamespace(table_path=lambda ruta, nombre: ruta / nombre))

    def test_arranque_sin_uikit(self):
        puente = self.base / "puente"
        puente.mkdir()
        for nombre in ("ArranqueHost.c", "ArranqueHost.h"):
            shutil.copyfile(RAIZ / "engine/puente" / nombre, puente / nombre)
        # Cabecera de upstream ausente en la distribución ci-repo.
        cabecera = self.base / "apple/gfx/nvn/dmsh_chain.h"
        cabecera.parent.mkdir(parents=True)
        cabecera.write_text('#define DMSH_CHAIN "123456abcdef"\n')
        exe = self.base / "prueba"
        subprocess.run([os.environ.get("CC", "cc"), "-std=gnu11", "-Wall",
                        "-Wextra", "-Werror", "-pthread", "-I", str(puente),
                        str(Path(__file__).with_name("arranque_host.c")),
                        "-o", str(exe)], check=True)
        r = subprocess.run([exe], cwd=self.base, timeout=5,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("SPIR-V (pack/shaders/spv-abcdef123456) sin convertir", r.stderr)
        self.assertNotIn("incompatible con", r.stderr)
        self.assertIn("DM_USERS=(oculto)", r.stderr)
        self.assertNotIn("cuenta-de-prueba", r.stderr)
        self.assertNotIn("id-de-prueba", r.stderr)
        # Hilo constructor: pila de 64 MiB (el secundario iOS de
        # 512K segfaultaba con sello_arbol_rec a 60 niveles y con
        # json C anidado) y RLIMIT_NOFILE subido de 256 a 4096
        # antes de la primera etapa, como el arranque del host.
        arnes = self.base / "constructor.c"
        arnes.write_text(
            "#define _GNU_SOURCE\n"
            '#include "ConstructorJuego.h"\n'
            "#include <pthread.h>\n#include <stdio.h>\n"
            "#include <string.h>\n#include <sys/resource.h>\n"
            "#include <unistd.h>\n"
            "static size_t pila; static unsigned long long limite;\n"
            "static pn_constructor_resultado_t etapa(void *u,"
            " const pn_constructor_peticion_t *p,"
            " pn_constructor_contexto_t *c, char *e, size_t n) {\n"
            " (void)u; (void)p; (void)c; (void)e; (void)n;\n"
            "#ifdef __APPLE__\n pila = pthread_get_stacksize_np(pthread_self());\n"
            "#else\n pthread_attr_t a; pthread_getattr_np(pthread_self(), &a);\n"
            " pthread_attr_getstacksize(&a, &pila); pthread_attr_destroy(&a);\n"
            "#endif\n struct rlimit rl; getrlimit(RLIMIT_NOFILE, &rl);\n"
            " limite = rl.rlim_cur; return PN_CONSTRUCTOR_OK; }\n"
            "int main(void) { struct rlimit rl;"
            " getrlimit(RLIMIT_NOFILE, &rl); rl.rlim_cur = 256;"
            " setrlimit(RLIMIT_NOFILE, &rl);\n"
            " pn_constructor_backend_t b = {etapa, etapa, etapa,"
            " etapa, etapa, etapa, NULL};\n"
            " pn_constructor_registrar_backend(&b);\n"
            " pn_constructor_peticion_t p = {\"0100123456789001\","
            " \"Juego\", \"/tmp/juego\", NULL, NULL, \"/tmp/pack\","
            " \"/tmp/trabajo\", PN_CONSTRUCTOR_KIT_DESCARGA_PERMITIDA,"
            " NULL};\n"
            " char error[256] = \"\";"
            " if (pn_constructor_encolar(&p, error, sizeof error) <= 0)"
            " { puts(error); return 2; }\n"
            " char estado[4096];\n"
            " for (int i = 0; i < 500; i++) {"
            " pn_constructor_estado_json(estado, sizeof estado);"
            " if (strstr(estado, \"\\\"listo\\\"\")) break;"
            " usleep(10000); }\n"
            " printf(\"pila=%zu limite=%llu %s\\n\", pila, limite, estado);\n"
            " return pila >= (64u << 20) && limite >= 4096 ? 0 : 3; }\n")
        exe2 = self.base / "prueba-constructor"
        subprocess.run([os.environ.get("CC", "cc"), "-std=gnu11", "-Wall",
                        "-Wextra", "-Werror", "-pthread",
                        "-I", str(RAIZ / "engine/puente"), str(arnes),
                        str(RAIZ / "engine/puente/ConstructorJuego.c"),
                        "-o", str(exe2)], check=True)
        r = subprocess.run([exe2], cwd=self.base, timeout=5,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        # Binarios del bundle (r82): sin lz4.frame o sin zstd el
        # preflight nombra la pieza antes de convertir; con las
        # tres piezas falsas pasa. Antes solo se miraba lz4.block
        # y encontrar moría a mitad.
        import sys
        import types
        cap = types.ModuleType("capstone")
        cap.__version__ = "5.0.7"
        cap.cs_version = lambda: (5, 0, 7)
        falsos = {"capstone": cap,
                  "lz4": types.ModuleType("lz4"),
                  "lz4.block": types.ModuleType("lz4.block"),
                  "compression": types.ModuleType("compression"),
                  "compression.zstd":
                      types.ModuleType("compression.zstd")}
        falsos["compression"].zstd = falsos["compression.zstd"]
        with patch.dict(sys.modules, falsos):
            sys.modules.pop("lz4.frame", None)
            with self.assertRaises(packer.Error) as cm:
                packer._comprobar_binarios_packer()
            self.assertIn("lz4.frame", str(cm.exception))
            falsos["lz4.frame"] = types.ModuleType("lz4.frame")
            with patch.dict(sys.modules, falsos):
                packer._comprobar_binarios_packer()

    def test_perfil_comprimido_y_plano_equivalentes(self):
        ruta = self.base / "pso_manifest.tsv"
        datos = b"G\tv2\tf2\r\nG\tv1\tf1\nG\tv2\tf2\n"
        ruta.write_bytes(datos)
        esperado = packer._inputs_msl(self.ctx)
        ruta.write_bytes(b"")
        self.assertNotEqual(packer._inputs_msl(self.ctx), esperado)
        ruta.with_suffix(".tsv.gz").write_bytes(gzip.compress(datos))
        self.assertEqual(packer._inputs_msl(self.ctx), esperado)

    def test_gzip_incompleto(self):
        ruta = self.base / "pso_manifest.tsv.gz"
        ruta.write_bytes(gzip.compress(b"G\ta\tb\n")[:-4])
        with self.assertRaises(packer.Error):
            packer._inputs_msl(self.ctx)

    def test_limite_durante_descompresion(self):
        ruta = self.base / "pso_manifest.tsv.gz"
        ruta.write_bytes(gzip.compress(b"G\ta\tb\n" * 100000))
        with patch.object(packer, "MAX_TABLA", 65536), self.assertRaises(packer.Error):
            packer._inputs_msl(self.ctx)

    def test_variantes_separadas_en_apfs(self):
        def variantes(*nombres):
            pa = SimpleNamespace(variants=lambda _: [(n, ["main"]) for n in nombres])
            return packer._variantes_perfil(pa, self.ctx.g)
        self.assertEqual(variantes("60"), [("60", ["main"])])
        for nombres in [("MSL",), ("Kit",), ("Shaders",), ("prueba", "Prueba")]:
            with self.subTest(nombres=nombres), self.assertRaises(packer.Error):
                variantes(*nombres)
        # ſ es s en APFS: prod.keyſ/evil.ſo/juego.nſp en un kit
        # zip son claves/código/datos del juego, no datos de
        # construcción (lower() no los veía; casefold sí).
        titulo = self.ctx.g.id
        for nombre in ("prod.key\u017f", "evil.\u017fo",
                       "juego.n\u017fp"):
            ruta = self.base / "kit.zip"
            with zipfile.ZipFile(ruta, "w") as z:
                z.writestr("kit.tsv",
                           f"format\t1\ntitle_id\t{titulo}\n")
                z.writestr(f"games/{titulo}/game.tsv",
                           f"title_id\t0x{titulo}\nmodules\tmain\n")
                z.writestr(f"games/{titulo}/{nombre}", "x")
            with self.subTest(nombre=nombre), \
                    self.assertRaises(packer.Error):
                packer._extraer_kit(ruta, self.base / "staging",
                                    titulo, firmado=False)
        # Tabla/semilla del .pnk en mayúsculas: en APFS son el
        # shader_map.tsv/vk_prewarm.bin que se abre en minúsculas
        # (oldkit los canoniza); la allowlist exacta los saltaba
        # en silencio y el kit salía incompleto trayéndolos.
        ruta = self.base / "kit.pnk"
        with zipfile.ZipFile(ruta, "w") as z:
            z.writestr("kit.toml", 'format = "pnk/1"\n'
                       f'title_id = "{titulo}"\nversion = "1.0.0"\n')
            z.writestr("profile/game.tsv",
                       f"title_id\t0x{titulo}\nmodules\tmain\n")
            z.writestr("shaders/base/SHADER_MAP.TSV",
                       "vs_main.bin\t0\tvs\t0123456789abcdef\tsrc\n")
            z.writestr("seeds/VK_PREWARM.BIN", b"semilla")
        staging = self.base / "staging-pnk"
        packer._extraer_pnk(ruta, staging, titulo,
                            self.base / "sin-perfil")
        juego = staging / "games" / titulo
        self.assertTrue((juego / "shader_map.tsv").is_file())
        self.assertTrue((juego / "vk_prewarm.bin").is_file())
        self.assertTrue(
            (staging / "profiles" / f"{titulo}.seed").is_file())
        self.assertTrue(packer._carpeta_kit_completa(juego, titulo))
        # Sin profile/game.tsv queda el de la base (r77): un
        # .pnk sin firmar de solo shaders se rechazaba como si
        # quitara el variant del perfil; trayendo game.tsv sin
        # esa fila sí se rechaza.
        perfil_base = self.base / "perfil-base"
        perfil_base.mkdir()
        (perfil_base / "game.tsv").write_text(
            f"title_id\t0x{titulo}\nmodules\tmain\n"
            "variant\t60\tmain\n")
        (perfil_base / "shader_map.tsv").write_text(
            "vs_main.bin\t0\tvs\t0123456789abcdef\tsrc\n")
        for con_game in (False, True):
            with zipfile.ZipFile(ruta, "w") as z:
                z.writestr("kit.toml", 'format = "pnk/1"\n'
                           f'title_id = "{titulo}"\n'
                           'version = "1.0.0"\n')
                if con_game:
                    z.writestr("profile/game.tsv",
                               f"title_id\t0x{titulo}\n"
                               "modules\tmain\n")
                z.writestr("shaders/base/shader_map.tsv",
                           "vs_main.bin\t0\tvs\t"
                           "0123456789abcdef\tsrc\n")
            staging2 = self.base / "staging-sin-game"
            juego2 = staging2 / "games" / titulo
            if con_game:
                with self.assertRaises(packer.Error):
                    packer._extraer_pnk(ruta, staging2, titulo,
                                        perfil_base)
            else:
                packer._extraer_pnk(ruta, staging2, titulo,
                                    perfil_base)
                self.assertIn("variant\t60\tmain",
                              (juego2 / "game.tsv").read_text())
                self.assertTrue(
                    packer._carpeta_kit_completa(juego2, titulo))
        # Fila inválida tras la primera válida (r68): parar en
        # la primera fijaba el kit como completo y la etapa de
        # shaders moría sin caer a otro kit ni a pedir permiso.
        mapa = juego / "shader_map.tsv"
        valida = mapa.read_text()
        for extra in ("ps_b.bin\t1\n",
                      "ps_b.BIN\t1\tps\tfedcba9876543210\tsrc\n",
                      "ps_b.bin\t1\tps\t0123456789abcdef\tsrc\n"):
            mapa.write_text(valida + extra)
            self.assertFalse(
                packer._carpeta_kit_completa(juego, titulo), extra)
        mapa.write_text(valida + valida)  # mismo sitio: vale
        self.assertTrue(packer._carpeta_kit_completa(juego, titulo))
        # Compañeras del mapa (r69): pares dañada o seen
        # vacío/ajeno fijaban el kit completo y la etapa de
        # shaders moría sin caer a otro kit ni a permiso.
        pares = juego / "shader_pairs.tsv"
        seen = juego / "shader_seen.tsv"
        pares.write_text("basura\n")
        self.assertFalse(packer._carpeta_kit_completa(juego, titulo))
        pares.write_text("0123456789abcdef 0123456789abcdef\n")
        self.assertTrue(packer._carpeta_kit_completa(juego, titulo))
        seen.write_text("ffffffffffffffff\tvs\n")
        self.assertFalse(packer._carpeta_kit_completa(juego, titulo))
        seen.write_text("0123456789abcdef\tvs\n")
        # Con seen manda _claves_seleccionadas: el autopar no vale.
        self.assertFalse(packer._carpeta_kit_completa(juego, titulo))
        pares.write_text("0123456789abcdef 0123456789abcde0\n")
        self.assertTrue(packer._carpeta_kit_completa(juego, titulo))
        pares.unlink()
        seen.unlink()
        # Reuse ponible (r70): el restaurado se sella sobre el
        # árbol que haya y un helper.py/.so o una carpeta
        # .kit-puesto reusaban sin permiso para morir en
        # _poner_kit sin caer a pedirlo; limpio y con el
        # patches.py de la raíz sí reusa (rc 0), el resto pide
        # permiso (rc 2).
        for nombre, extra in (
                ("limpio", None), ("patches", "patches.py"),
                ("helper", "helper.py"), ("so", "sub/evil.SO"),
                ("marca", ".kit-puesto/")):
            trabajo = self.base / f"reuse-{nombre}"
            juego_r = trabajo / "kit" / "games" / titulo
            juego_r.mkdir(parents=True)
            (juego_r / "game.tsv").write_text(
                f"title_id\t0x{titulo}\nmodules\tmain\n")
            (juego_r / "shader_map.tsv").write_text(valida)
            if extra and extra.endswith("/"):
                (juego_r / extra).mkdir()
            elif extra:
                (juego_r / extra).parent.mkdir(exist_ok=True)
                (juego_r / extra).write_text("x\n")
            args = SimpleNamespace(
                herramientas=str(self.base / "sin-herramientas"),
                trabajo=str(trabajo), pack=str(trabajo / "pack"),
                title=titulo, permiso=0, kit_local="")
            self.assertEqual(
                packer.etapa_kit(args),
                0 if nombre in ("limpio", "patches") else 2, nombre)
        # Patches ausente ≠ vacío en reuse (r78).
        for nombre, origen, app_p, kit_p, con_game, rc in (
                ("pnk-sin-app", "pnk", None, b"codigo\n", 1, 2),
                ("local-sin-app", "local", None, b"codigo\n", 1, 2),
                ("incl-sin-app", "incluido", None, b"codigo\n", 1, 2),
                ("pnk-vacio-sin-app", "pnk", None, b"", 1, 2),
                ("desc-sin-app", "descargado", None, b"codigo\n", 1, 0),
                ("incl-sin-perfil", "incluido", None, b"codigo\n", 0, 0),
                ("pnk-app-vacia", "pnk", b"", b"", 1, 0),
                ("pnk-app-vacia-ausente", "pnk", b"", None, 1, 0),
                ("desc-quita", "descargado", b"app\n", b"", 1, 0),
                ("pnk-vacio-contra-app", "pnk", b"app\n", b"", 1, 2)):
            herr = self.base / f"herr-{nombre}"
            if con_game:
                perfil = herr / "games" / titulo
                perfil.mkdir(parents=True)
                (perfil / "game.tsv").write_text(
                    f"title_id\t0x{titulo}\nmodules\tmain\n")
                if app_p is not None:
                    (perfil / "patches.tsv").write_bytes(app_p)
            trabajo = self.base / f"reuse-{nombre}"
            juego_r = trabajo / "kit" / "games" / titulo
            juego_r.mkdir(parents=True)
            (juego_r / "game.tsv").write_text(
                f"title_id\t0x{titulo}\nmodules\tmain\n")
            (juego_r / "shader_map.tsv").write_text(valida)
            if kit_p is not None:
                (juego_r / "patches.tsv").write_bytes(kit_p)
            (trabajo / "kit-fijado.tsv").write_text(
                packer._texto_fijado(titulo, origen, "1.0.0", "",
                    packer._sello_arbol(trabajo / "kit")))
            args = SimpleNamespace(herramientas=str(herr),
                trabajo=str(trabajo), pack=str(trabajo / "pack"),
                title=titulo, permiso=0, kit_local="")
            self.assertEqual(packer.etapa_kit(args), rc, nombre)
        # Bundled sellado vs remote (r83): el incluido completo
        # manda sobre la descarga; truncado a filas válidas tras
        # el primer uso ya no pisa el kit fijado (reuse) ni, sin
        # fijado, muere en shaders (pide permiso, rc 2); con
        # versión de tools nueva se re-sella. Sin mapa (remote)
        # cae a permiso/descarga firmada/reuse tal cual.
        import hashlib as _hashlib
        import io as _io
        mapa2 = valida + "ps_main.bin\t1\tps\tfedcba9876543210\tsrc\n"
        def escenario83(nombre, mapa):
            raiz = self.base / nombre
            herr = raiz / "packer" / "tools"
            perfil = herr / "games" / titulo
            perfil.mkdir(parents=True)
            (herr.parent / "version.txt").write_text("v-tools-1\n")
            (perfil / "game.tsv").write_text(
                f"title_id\t0x{titulo}\nmodules\tmain\n")
            (perfil / "patches.py").write_text("# app\n")
            (perfil / "patches.tsv").write_bytes(b"codigo\n")
            if mapa is not None:
                (perfil / "shader_map.tsv").write_text(mapa)
            (herr / "profiles").mkdir()
            (herr / "profiles" / f"{titulo}.seed").write_bytes(b"s")
            trabajo = raiz / "trabajo"
            trabajo.mkdir()
            return herr, perfil, trabajo, lambda permiso: \
                SimpleNamespace(herramientas=str(herr),
                    trabajo=str(trabajo), pack=str(raiz / "pack"),
                    title=titulo, permiso=permiso, kit_local="")
        herr, perfil, trabajo, args83 = escenario83("sellado", mapa2)
        self.assertEqual(packer.etapa_kit(args83(0)), 0)
        with patch.object(packer, "_manifiesto_kits",
                          side_effect=AssertionError("descargó")):
            self.assertEqual(packer.etapa_kit(args83(1)), 0)
        (perfil / "shader_map.tsv").write_text(valida)
        self.assertEqual(packer.etapa_kit(args83(0)), 0)
        self.assertEqual((trabajo / "kit" / "games" / titulo
                          / "shader_map.tsv").read_text(), mapa2)
        shutil.rmtree(trabajo / "kit")
        (trabajo / "kit-fijado.tsv").unlink()
        self.assertEqual(packer.etapa_kit(args83(0)), 2)
        (herr.parent / "version.txt").write_text("v-tools-2\n")
        self.assertEqual(packer.etapa_kit(args83(0)), 0)
        self.assertEqual((trabajo / "kit" / "games" / titulo
                          / "shader_map.tsv").read_text(), valida)
        herr, perfil, trabajo, args83 = escenario83("remote", None)
        self.assertEqual(packer.etapa_kit(args83(0)), 2)
        bufer = _io.BytesIO()
        with zipfile.ZipFile(bufer, "w") as z:
            z.writestr("kit.tsv", f"format\t1\ntitle_id\t{titulo}\n")
            z.writestr(f"games/{titulo}/game.tsv",
                       f"title_id\t0x{titulo}\nmodules\tmain\n")
            z.writestr(f"games/{titulo}/shader_map.tsv", mapa2)
        datos_kit = bufer.getvalue()
        fila83 = {"version": "0.2.3", "archivo": "kit.zip",
                  "sha256": _hashlib.sha256(datos_kit).hexdigest(),
                  "tamano": len(datos_kit)}
        with patch.object(packer, "_manifiesto_kits",
                          return_value={titulo: fila83}), \
                patch.object(packer, "_descargar",
                             return_value=datos_kit):
            self.assertEqual(packer.etapa_kit(args83(1)), 0)
        self.assertIn("origen\tdescargado",
                      (trabajo / "kit-fijado.tsv").read_text())
        self.assertEqual((trabajo / "kit" / "games" / titulo
                          / "patches.tsv").read_bytes(), b"codigo\n")
        # La seed de herramientas/profiles completa también
        # la descarga si el kit no la trae (r84; en forma
        # remote no hay profiles/ y no se completa nada):
        # antes solo se copiaba en la rama incluida y el
        # pack salía sin seed en silencio.
        self.assertEqual((trabajo / "kit" / "profiles"
                          / f"{titulo}.seed").read_bytes(), b"s")
        self.assertEqual(packer.etapa_kit(args83(0)), 0)
        # gs_slice presente vacío/nulo ≠ ausente (r78).
        import json as _json
        msl = self.base / "msl-gs"
        msl.mkdir()
        clave = "0123456789abcdef"
        (msl / f"{clave}_b.runtime.metal").write_text(
            "using namespace metal;\nvoid main0(){}")
        for corte, vale in ((None, True), ({}, False),
                            ({"loc": 0, "comp": "x"}, False)):
            refl = {"chain": "c", "key": f"{clave}_b",
                    "stage": "ps", "entry": "main0",
                    "route": "B", "bindings": []}
            if corte is not None:
                refl["gs_slice"] = corte
            (msl / f"{clave}_b.json").write_text(_json.dumps(refl))
            self.assertEqual(packer._msl_clave_valida(
                msl, clave, "c", "ps"), vale, corte)
        refl["gs_slice"] = None
        (msl / f"{clave}_b.json").write_text(_json.dumps(refl))
        self.assertFalse(packer._msl_clave_valida(msl, clave, "c", "ps"))
        # Lateral presente vacío ≠ ausente (r79): el host lo
        # lee por ser dict; sin su runtime no vale, y la poda
        # no lo retira si está.
        for campo, sufijo in (("pull", "_bp"), ("vin", "_bv"),
                              ("bias_depth", "_bd"), ("alpha", "_bx"),
                              ("logic", "_bx"), ("fetch", "_bf")):
            refl = {"chain": "c", "key": f"{clave}_b",
                    "stage": "ps", "entry": "main0", campo: {},
                    "route": "B", "bindings": []}
            (msl / f"{clave}_b.json").write_text(_json.dumps(refl))
            self.assertFalse(packer._msl_clave_valida(
                msl, clave, "c", "ps"), campo)
            (msl / f"{clave}{sufijo}.runtime.metal").write_text(
                "using namespace metal;\nvoid main0(){}")
            self.assertTrue(packer._msl_clave_valida(
                msl, clave, "c", "ps"), campo)
            packer._borrar_salidas_msl(msl, {clave: "ps"})
            self.assertTrue(
                (msl / f"{clave}{sufijo}.runtime.metal").exists(),
                campo)
            (msl / f"{clave}{sufijo}.runtime.metal").unlink()
        refl = {"chain": "c", "key": f"{clave}_b", "stage": "vs",
                "entry": "main0", "entry_z": "",
                "route": "B", "bindings": []}
        (msl / f"{clave}_b.json").write_text(_json.dumps(refl))
        self.assertFalse(packer._msl_clave_valida(msl, clave, "c", "vs"))
        refl["entry_z"] = "main0_z"
        (msl / f"{clave}_b.json").write_text(_json.dumps(refl))
        self.assertTrue(packer._msl_clave_valida(msl, clave, "c", "vs"))
        # Base/dicts presentes vacíos o ausentes (r80): sin
        # route/bindings el host muere ([] vale), y
        # layer_from/mesh_stage/geometry {} no son ausentes.
        geo = {"vertices": 3, "invocations": 1, "output": 6,
               "stride": 8, "index_stride": 6}
        for extra, etapa, vale in (
                ({"route": None}, "vs", False),
                ({"bindings": None}, "vs", False),
                ({"layer_from": {}}, "vs", False),
                ({"layer_from": {"loc": 0}}, "vs", False),
                ({"layer_from": {"loc": 0, "comp": "x"},
                  "entry_layer": "main0_l",
                  "entry_layer_z": "main0_lz"}, "vs", True),
                ({"mesh_stage": {}}, "vs", False),
                ({"mesh_stage": {"kind": "ms", "threads": 32,
                                 "payload": 0, "task": True}},
                 "ms", True),
                ({}, "ms", False), ({"geometry": {}}, "vs", False),
                ({"geometry": geo}, "vs", True), ({}, "gs", False)):
            refl = {"chain": "c", "key": f"{clave}_b",
                    "stage": etapa, "entry": "main0",
                    "route": "B", "bindings": []}
            for campo, valor in extra.items():
                if valor is None:
                    refl.pop(campo)
                else:
                    refl[campo] = valor
            (msl / f"{clave}_b.json").write_text(_json.dumps(refl))
            self.assertEqual(packer._msl_clave_valida(
                msl, clave, "c", etapa), vale, extra)
        # gs entero: laterales con su base/geometry/reader.
        refl = {"chain": "c", "key": f"{clave}_b", "stage": "gs",
                "entry": "main0", "route": "B", "bindings": [],
                "geometry": geo}
        (msl / f"{clave}_b.json").write_text(_json.dumps(refl))
        for sufijo in ("_bg0", "_bg1", "_bg2", "_bg3", "_bg4",
                       "_bgv"):
            (msl / f"{clave}{sufijo}.runtime.metal").write_text(
                "using namespace metal;\nvoid main0(){}")
            lado = {"chain": "c", "key": f"{clave}{sufijo}",
                    "stage": "vs" if sufijo == "_bgv" else "gs",
                    "entry": "main0", "route": "B", "bindings": []}
            if sufijo == "_bgv":
                lado.update(geometry_reader=True, geometry_output=6)
            else:
                lado["geometry"] = geo
            (msl / f"{clave}{sufijo}.json").write_text(
                _json.dumps(lado))
        self.assertTrue(packer._msl_clave_valida(msl, clave, "c", "gs"))
        lado = _json.loads((msl / f"{clave}_bg0.json").read_text())
        lado["geometry"] = {}
        (msl / f"{clave}_bg0.json").write_text(_json.dumps(lado))
        self.assertFalse(packer._msl_clave_valida(msl, clave, "c", "gs"))
        # kit.toml: title_id/version presentes vacíos no se
        # ignoran por venir primero (r79).
        perfil_pnk = self.base / "perfil-pnk"
        perfil_pnk.mkdir()
        (perfil_pnk / "game.tsv").write_text(
            f"title_id\t0x{titulo}\nmodules\tmain\n")
        for nombre, toml in (
                ("title-vacio", 'format="pnk/1"\ntitle_id=""\n'
                 f'[kit]\ntitle_id="{titulo}"\n'),
                ("version-vacia", 'format="pnk/1"\n'
                 f'title_id="{titulo}"\nversion=""\n'
                 '[kit]\nversion="1.0.0"\n')):
            ruta_pnk = self.base / f"{nombre}.pnk"
            with zipfile.ZipFile(ruta_pnk, "w") as z:
                z.writestr("kit.toml", toml)
            with packer._abrir_zip(ruta_pnk, "kit") as z, \
                    self.assertRaises(packer.Error, msg=nombre):
                packer._colocar_pnk(
                    z, {i.filename: i for i in z.infolist()},
                    self.base / f"out-{nombre}", titulo,
                    perfil_pnk, 2)
        # name="" en la raíz no tapa el de [kit] (r80).
        ruta_pnk = self.base / "name-vacio.pnk"
        with zipfile.ZipFile(ruta_pnk, "w") as z:
            z.writestr("kit.toml", 'format="pnk/1"\n'
                       f'title_id="{titulo}"\nname=""\n'
                       '[kit]\nname="Bueno"\n')
        sin_perfil = self.base / "sin-perfil-pnk"
        sin_perfil.mkdir()
        with packer._abrir_zip(ruta_pnk, "kit") as z:
            packer._colocar_pnk(
                z, {i.filename: i for i in z.infolist()},
                self.base / "out-name-vacio", titulo,
                sin_perfil, 2)
        self.assertIn(
            "name\tBueno\n",
            (self.base / "out-name-vacio" / "games" / titulo
             / "game.tsv").read_text())
        # Tabla conocida como carpeta (r71): shader_facts/
        # bf_want/geo_pairs/pso_manifest.tsv.gz carpeta se
        # fijaba completo y _inputs_msl moría al sellar Metal
        # sin caer a otro kit ni a permiso (también la
        # variante de caso/ſ, que en APFS es esa tabla).
        for tabla in ("shader_facts.tsv", "bf_want.tsv",
                      "geo_pairs.tsv", "pso_manifest.tsv.gz",
                      "SHADER_FACTS.TSV", "shader_fact\u017f.tsv"):
            (juego / tabla).mkdir()
            self.assertFalse(
                packer._carpeta_kit_completa(juego, titulo), tabla)
            (juego / tabla).rmdir()
        (juego / "shader_facts.tsv").write_text("x\t1\n")
        self.assertTrue(packer._carpeta_kit_completa(juego, titulo))
        (juego / "shader_facts.tsv").unlink()
        import hashlib
        (juego / "shader_facts.tsv").mkdir()
        with self.assertRaises(packer.Error):
            packer._hash_tabla_msl(
                hashlib.sha256(), "shader_facts.tsv",
                juego / "shader_facts.tsv")
        (juego / "shader_facts.tsv").rmdir()
        # Contenido dañado de tabla conocida (r72): regular
        # pero ilegible para su lectora (pso_manifest en
        # _inputs_msl, bf_want/conflictos al convertir,
        # facts/manual en dmsh_facts/split) se fijaba
        # completo y moría sin caer a otro kit ni a permiso.
        for tabla, datos in (
                ("pso_manifest.tsv.gz",
                 gzip.compress(b"G\ta\tb\n")[:-4]),
                ("pso_manifest.tsv", b"G\ta\tb\n\xff\n"),
                ("bf_want.tsv", b"a" * (5 << 20) + b"\n"),
                ("shader_map.tsv.conflicts.tsv",
                 b"a" * (5 << 20) + b"\n"),
                ("shader_facts.tsv", b"basura\n"),
                ("shader_facts_manual.tsv",
                 b"0123456789abcdef\t1\n"),
                # r73: optional/files/pares opcionales en
                # UTF-8 roto morían en el split/may_lack.
                ("shader_optional.tsv", b"a\n\xff\n"),
                ("shader_files.tsv", b"a\n\xff\n"),
                ("shader_pairs_optional.tsv", b"a\n\xff\n"),
                ("pso_pairs_optional.tsv", b"a\n\xff\n"),
                ("SHADER_OPTIONAL.TSV", b"a\n\xff\n")):
            (juego / tabla).write_bytes(datos)
            self.assertFalse(
                packer._carpeta_kit_completa(juego, titulo), tabla)
            (juego / tabla).unlink()
        (juego / "pso_manifest.tsv.gz").write_bytes(
            gzip.compress(b"G\ta\tb\n"))
        (juego / "shader_facts.tsv").write_text(
            '0123456789abcdef\t{"tex":1}\n')
        self.assertTrue(packer._carpeta_kit_completa(juego, titulo))
        (juego / "pso_manifest.tsv.gz").unlink()
        (juego / "shader_facts.tsv").unlink()
        # Filas de game.tsv que reescribir parsea sin red
        # (r74): sin modules/primera vacía/inválida, build
        # corta o sin «=», variant/guest imposibles y cheats
        # sin archivo/build fijaban el kit completo y la
        # etapa moría sin caer a otro kit ni a permiso.
        game = juego / "game.tsv"
        sano = game.read_text()
        (juego / ("A" * 16 + ".txt")).write_text("x\n")
        for extra in ("", "modules\t\nmodules\tmain\n",
                      "modules\t../evil\n",
                      "modules\tmain\nbuild\tv1\n",
                      "modules\tmain\nbuild\tv1\t1.0\tmain\n",
                      "modules\tmain\nvariant\tshaders\tmain\n",
                      "modules\tmain\nguest_vulkan\ta\t"
                      "guest_vulkan\tb\n",
                      "modules\tmain\ncheats\t"
                      + "A" * 16 + ".txt\n",
                      # r75: gemelos de esas filas.
                      "modules\tmain\nvariant\t60\tsubsdk9\n",
                      "modules\tmain\nvariant\t60\t,,,\n",
                      "modules\tmain\n" + "".join(
                          f"variant\tv{i}\tmain\n"
                          for i in range(17)),
                      "modules\tmain\nguest_spirv\tabc\n",
                      "modules\tmain\nguest_spirv\t" + "a" * 32
                      + "\tzz\t10\t" + "b" * 64 + "\n",
                      "modules\tmain\nguest_spirv\t" + "a" * 32
                      + "\t0\t0\t" + "b" * 64 + "\n",
                      "modules\tmain\nshader_key_skip\tbasura\n",
                      "modules\tmain\nshader_key_skip\t"
                      "0x200000+0x10\n",
                      # r76: build repetida, cheats de la
                      # tapada (builds() se queda la última).
                      "modules\tmain\nbuild\tv1\t1.0\tmain="
                      + "a" * 32 + "\nbuild\tv1\t1.0\tmain="
                      + "b" * 32 + "\ncheats\t" + "A" * 16
                      + ".txt\n",
                      "modules\tmain\nbuild\tv1\t1.0\tmain="
                      + "a" * 32 + "\tmain=" + "b" * 32
                      + "\ncheats\t" + "A" * 16 + ".txt\n"):
            game.write_text(f"title_id\t0x{titulo}\n" + extra)
            self.assertFalse(
                packer._carpeta_kit_completa(juego, titulo), extra)
        game.write_text(sano + "build\tv1\t1.0\tmain="
                        + "a" * 32 + "\nvariant\t60\tmain\n")
        self.assertTrue(packer._carpeta_kit_completa(juego, titulo))
        game.write_text(sano)
        # Prefijo/conjunto en mayúsculas: SHADERS/BASE/… se
        # saltaba en silencio y BASE+base eran «dos conjuntos»;
        # PROFILE/extra.tsv también se perdía sin motivo.
        with zipfile.ZipFile(ruta, "w") as z:
            z.writestr("kit.toml", 'format = "pnk/1"\n'
                       f'title_id = "{titulo}"\nversion = "1.0.0"\n')
            z.writestr("profile/game.tsv",
                       f"title_id\t0x{titulo}\nmodules\tmain\n")
            z.writestr("SHADERS/BASE/shader_map.tsv",
                       "vs_main.bin\t0\tvs\t0123456789abcdef\tsrc\n")
            z.writestr("shaders/base/shader_facts.tsv", "x\t1\n")
            z.writestr("PROFILE/extra.tsv", "x\t1\n")
        packer._extraer_pnk(ruta, staging, titulo,
                            self.base / "sin-perfil")
        for tabla in ("shader_map.tsv", "shader_facts.tsv",
                      "extra.tsv"):
            self.assertTrue((juego / tabla).is_file(), tabla)
        # Y una salida _b.j\u017fon plantada rompe el digest MSL
        # en vez de viajar invisible (es el _b.json que el host
        # abre en APFS).
        carpeta = self.base / "b-123456abcdef"
        carpeta.mkdir()
        clave = "0123456789abcdef"
        (carpeta / f"{clave}_b.metal").write_text("metal")
        self.assertIsNotNone(
            packer._digest_salidas_msl(carpeta, {clave}))
        (carpeta / f"{clave}_b.j\u017fon").write_text("plantada")
        self.assertIsNone(
            packer._digest_salidas_msl(carpeta, {clave}))
        # Anti-rollback: la versión fijada con prerelease/build
        # o v inicial daba tupla None y la descarga vieja
        # rebajaba el kit sin decir nada (Swift sí compara).
        t = packer._tupla_version
        for fijada in ("2.0.0-beta", "2.0.0+build", "v2.0.0",
                       "2.0.0.0.1"):
            self.assertLess(t("1.0.0"), t(fijada), fijada)
        self.assertLess(t("2.0.0-beta"), t("2.0.0"))
        self.assertLess(t("2.0.0-alpha.2"), t("2.0.0-alpha.10"))
        self.assertIsNone(t("basura"))
        # Núcleo de 9 partes: truncar a 8 lo igualaba a 1.0.0
        # y la descarga vieja pasaba; ceros finales no cuentan.
        self.assertLess(t("1.0.0"), t("1.0.0.0.0.0.0.0.1"))
        self.assertEqual(t("2.0"), t("2.0.0.0"))
        # ruta_kit con salto/tabulador partía kit-fijado y el
        # reuse firmado leía una ruta truncada: va en b64 y
        # vuelve entera; el fijado viejo crudo sigue valiendo.
        ruta = "/tmp/carpeta\ncon salto\tkit.pnk"
        texto = packer._texto_fijado(titulo, "pnk-firmado",
                                     "1.0.0", "a" * 64, "b" * 64,
                                     ruta)
        filas = dict(linea.split("\t", 1)
                     for linea in texto.splitlines())
        self.assertEqual(packer._decodificar_ruta_kit(
            filas["ruta_kit"]), ruta)
        self.assertEqual(packer._decodificar_ruta_kit(
            "/tmp/kit.pnk"), "/tmp/kit.pnk")
        # Huella con separador Unicode general (•/／/é): la
        # lista cerrada de Python la dejaba entera mientras
        # Rust/C redactan toda racha no alfanumérica ASCII;
        # una fecha corta sigue intacta.
        for sep in ("•", "／", "é"):
            self.assertEqual(packer._sanear_motivo(
                "huella " + sep.join(["a1b2"] * 8)),
                "huella [redactado]", sep)
        self.assertEqual(packer._sanear_motivo(
            "fecha 2026-12-28"), "fecha 2026-12-28")
        # Dos grupos bastan (16:16, 2:30): la regex exigía
        # tres y la huella salía entera; Rust/C redactan
        # desde dos grupos con 32+ hex en total (r62).
        for huella in ("a" * 16 + ":" + "b" * 16,
                       "aa•" + "b" * 30,
                       "a" * 31 + " " + "bb"):
            self.assertEqual(packer._sanear_motivo(
                "huella " + huella), "huella [redactado]", huella)
        # El tope del separador cuenta caracteres, no bytes
        # (r64): 17 «é» son 34 bytes y Rust/C, que contaban
        # bytes, dejaban la huella entera; aquí ya se
        # redactaba y la definición queda fijada en los tres.
        for sep in ("é" * 17, "é" * 32, "\u00a0" * 17,
                    "😀" * 9):
            huella = "a" * 16 + sep + "b" * 16
            self.assertEqual(packer._sanear_motivo(
                "huella " + huella), "huella [redactado]", huella)
        # La racha de invisibles/espacios Unicode se colapsa
        # a un espacio antes de la huella agrupada (r65):
        # 33 NBSP/ZWSP redactan aquí y salían enteros en
        # Rust/C, que contaban cada invisible como un
        # carácter del separador; la definición común es el
        # colapso, también con separadores distintos por
        # grupo que colapsan al mismo espacio.
        for huella in ("a" * 16 + "\u00a0" * 33 + "b" * 16,
                       "a" * 16 + "\u200b" * 100 + "b" * 16,
                       "a" * 16 + "\u00a0" * 20 + ":" * 20
                       + "b" * 16,
                       "a" * 16 + "\u00a0" * 40 + "b" * 16
                       + "\u200b" * 40 + "c" * 16):
            self.assertEqual(packer._sanear_motivo(
                "huella " + huella), "huella [redactado]", huella)
        # Huella agrupada como basename o con barras de
        # separador (r66): la ruta se quedaba con el basename
        # y enseñaba la última mitad («<16>/<16>/<16>»), y en
        # C el basename agrupado salía entero; Rust redacta
        # la huella antes que la ruta y los tres coinciden.
        for forma in ("en a/b/" + "a" * 16 + ":" + "b" * 16,
                      "en /a/b/" + "a" * 16 + ":" + "b" * 16,
                      "huella " + "/".join(["a" * 16] * 3),
                      "huella " + "\\".join(["a" * 16] * 3)):
            self.assertEqual(packer._sanear_motivo(forma + " fallo"),
                             forma.split(" ")[0] + " [redactado] fallo",
                             forma)
        # Una coincidencia agrupada que no llega a 32 no se
        # consume (r67): «mac aa:bb:…» casaba primero «ac aa»
        # y «cafe <16>:<16>» casaba «cafe <16>», y la huella
        # real, que empieza dentro de esa coincidencia, salía
        # entera; Rust/C avanzan carácter a carácter y la
        # redactan. Una fecha corta sigue intacta.
        mac = ":".join(["aa", "bb", "cc", "dd", "ee", "ff",
                        "00", "11", "22", "33", "44", "55",
                        "66", "77", "88", "99"])
        for forma, esperado in (
                (f"mac {mac} fin", "mac [redactado] fin"),
                ("cafe " + "a" * 16 + ":" + "b" * 16 + " fin",
                 "cafe [redactado] fin"),
                ("ab cd " + "a" * 16 + ":" + "b" * 16 + " fin",
                 "ab cd [redactado] fin"),
                ("en cafe/" + "a" * 16 + ":" + "b" * 16 + " fallo",
                 "en cafe/[redactado] fallo")):
            self.assertEqual(packer._sanear_motivo(forma),
                             esperado, forma)
        # «.pnK» (Kelvin) no es «.pnk»: lower() Unicode lo
        # bajaba y Python lo trataba como kit que Swift, en
        # ASCII, no registra; «.PNK» sí vale.
        self.assertFalse(packer._es_pnk(Path("kit.pnK")))
        self.assertTrue(packer._es_pnk(Path("kit.PNK")))
        # EOCD que miente en la cuenta: declara 4096 y el
        # directorio trae 5000 entradas mínimas; zipfile lo
        # recorre sin mirar la cuenta y las parseaba todas
        # antes del rechazo. Y un byte tras el EOCD saltaba
        # el prechequeo entero (r63).
        import struct
        cd = b"".join(struct.pack(
            "<IHHHHHHIIIHHHHHII", 0x02014B50, 20, 20, 0, 0, 0,
            0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0) + b"a"
            for _ in range(5000))
        ruta = self.base / "mentiroso.zip"
        ruta.write_bytes(cd + struct.pack(
            "<IHHHHIIH", 0x06054B50, 0, 0, 4096, 4096,
            len(cd), 0, 0))
        with self.assertRaises(packer.Error):
            packer._abrir_zip(ruta, "el kit")
        with zipfile.ZipFile(ruta, "w") as z:
            z.writestr("kit.tsv", "format\t1\n")
        with open(ruta, "ab") as f:
            f.write(b"X")
        with self.assertRaises(packer.Error):
            packer._abrir_zip(ruta, "el kit")

    def test_conservar_imagen_metal_solo_del_mismo_perfil(self):
        def sellar(inputs):
            return packer._sellar_msl(self.ctx, cadena="123456abcdef",
                                      inputs=inputs)[2]
        carpeta = sellar("abc")
        imagen = carpeta.with_suffix(".img")
        imagen.write_bytes(b"imagen")
        fuente = carpeta / "a_b.metal"
        fuente.write_text("fuente")
        sellar("abc")
        self.assertEqual(imagen.read_bytes(), b"imagen")
        self.assertTrue(fuente.exists())
        sellar("def")
        self.assertFalse(imagen.exists())
        self.assertFalse(fuente.exists())
        self.assertIn("inputs\tdef\n", (carpeta / "inputs.tsv").read_text())

    def test_r84_packer(self):
        # Progreso: el detalle llega a la tarjeta tal cual;
        # ruta y hex largo se redactan como en el error.
        import contextlib
        import io
        salida = io.StringIO()
        with contextlib.redirect_stdout(salida):
            packer.progreso(0, 1, "build " + "a" * 64 +
                            " en /var/mobile/contenedor/prod.keys")
            packer.progreso(1, 1, "kit listo (incluido)")
        texto = salida.getvalue()
        self.assertNotIn("a" * 64, texto)
        self.assertNotIn("/var/mobile", texto)
        self.assertIn("kit listo (incluido)", texto)
        # Semilla .pnk vacía no pisa la de la base; la que
        # pasa de MAX_HELD se rechaza en vez de descartarse
        # en silencio al terminar.
        titulo = self.ctx.g.id
        perfil_base = self.base / "perfil-r84"
        perfil_base.mkdir()
        (perfil_base / "game.tsv").write_text(
            f"title_id\t0x{titulo}\nmodules\tmain\n")
        (perfil_base / "shader_map.tsv").write_text(
            "vs_main.bin\t0\tvs\t0123456789abcdef\tsrc\n")
        (perfil_base / "vk_prewarm.bin").write_bytes(b"app")
        for semilla, vale in ((b"", True),
                              (b"x" * (packer.MAX_HELD + 1), False)):
            ruta = self.base / "kit-r84.pnk"
            with zipfile.ZipFile(ruta, "w") as z:
                z.writestr("kit.toml", 'format = "pnk/1"\n'
                           f'title_id = "{titulo}"\n'
                           'version = "1.0.0"\n')
                z.writestr("seeds/vk_prewarm.bin", semilla)
            staging = self.base / "staging-r84"
            if vale:
                packer._extraer_pnk(ruta, staging, titulo,
                                    perfil_base)
                self.assertEqual(
                    (staging / "games" / titulo
                     / "vk_prewarm.bin").read_bytes(), b"app")
            else:
                with self.assertRaises(packer.Error):
                    packer._extraer_pnk(ruta, staging, titulo,
                                        perfil_base)

    def test_r85_packer(self):
        # Progreso: hex agrupado y base64 largo sin barra no
        # disparaban el saneado de r84 y salían enteros.
        import contextlib
        import io
        agrupado = ":".join(["ab"] * 16)
        b64 = "Ab1+" * 12
        salida = io.StringIO()
        with contextlib.redirect_stdout(salida):
            packer.progreso(0, 1, f"huella {agrupado}")
            packer.progreso(0, 1, f"firma {b64}")
            packer.progreso(1, 1, "kit listo (incluido)")
        texto = salida.getvalue()
        self.assertNotIn(agrupado, texto)
        self.assertNotIn(b64, texto)
        self.assertIn("kit listo (incluido)", texto)
        # Empaquetador: carpeta de perfil en minúsculas con
        # manifiesto de tablas en mayúsculas (canónico) no
        # pierde las tablas en un FS sensible.
        import hashlib
        from tools import empaquetar_tools_ios as emp
        titulo = "0100ABCDEF123001"
        upstream = self.base / "upstream-r85"
        perfil = upstream / "games" / titulo.lower()
        perfil.mkdir(parents=True)
        (perfil / "game.tsv").write_text(
            f"title_id\t0x{titulo}\nmodules\tmain\n")
        tabla = b"vs_main.bin\t0\tvs\t0123456789abcdef\tsrc\n"
        blob = hashlib.sha1(
            b"blob %d\0" % len(tabla) + tabla).hexdigest()
        store = self.base / "store-r85"
        guardada = store / blob / "shader_map.tsv"
        guardada.parent.mkdir(parents=True)
        guardada.write_bytes(tabla)
        manifiesto = (upstream / "kits" / "tables"
                      / f"{titulo}.tsv")
        manifiesto.parent.mkdir(parents=True)
        manifiesto.write_text(
            f"shader_map.tsv\t{blob}\t{len(tabla)}\n")
        with patch.object(emp, "INCLUIR", []), \
                patch.dict(os.environ,
                           {"DM_TABLES_STORE": str(store)}):
            archivos, perfiles = emp.reunir(upstream)
        self.assertEqual(perfiles, 1)
        self.assertIn(f"games/{titulo}/shader_map.tsv",
                      archivos)
        self.assertIn(f"games/{titulo}/game.tsv", archivos)

    def test_r86_packer(self):
        # _abrir_zip: un EOCD falso en el comentario o un
        # ZIP64 con el EOCD normal pequeno hacian que
        # zipfile parseara el directorio grande entero
        # antes del tope de entradas.
        import struct
        cd = b""
        for n in range(6000):
            nombre = f"f{n}".encode()
            cd += struct.pack(
                "<IHHHHHHIIIHHHHHII", 0x02014B50, 20, 20, 0,
                0, 0, 0, 0, 0, 0, len(nombre), 0, 0, 0, 0,
                0, 0) + nombre
        falso = struct.pack("<IHHHHIIH", 0x06054B50, 0, 0,
                            1, 1, len(cd) + 22, 0, 5)
        real = struct.pack("<IHHHHIIH", 0x06054B50, 0, 0,
                           1, 1, 51, 0, len(falso))
        ruta = self.base / "falso.zip"
        ruta.write_bytes(cd + real + falso)
        with self.assertRaises(packer.Error):
            packer._abrir_zip(ruta, "el kit")
        cd64 = struct.pack("<IQHHIIQQQQ", 0x06064B50, 44,
                           45, 45, 0, 0, 6000, 6000,
                           len(cd), 0)
        loc = struct.pack("<IIQI", 0x07064B50, 0, len(cd), 1)
        real2 = struct.pack("<IHHHHIIH", 0x06054B50, 0, 0,
                            1, 1, 46, 0, 0)
        ruta.write_bytes(cd + cd64 + loc + real2)
        with self.assertRaises(packer.Error):
            packer._abrir_zip(ruta, "el kit")
        # Un zip legitimo con comentario sigue abriendo.
        with zipfile.ZipFile(ruta, "w") as z:
            z.writestr("kit.tsv", "format\t1\n")
            z.comment = b"kit de prueba"
        with packer._abrir_zip(ruta, "el kit") as z:
            self.assertEqual(z.namelist(), ["kit.tsv"])
        # python.zip: mismo prechequeo en el empaquetador.
        from tools import empaquetar_tools_ios as emp
        ruta.write_bytes(cd + real + falso)
        self.assertIsNotNone(emp._validar_python_zip(ruta))
        ruta.write_bytes(cd + cd64 + loc + real2)
        self.assertIsNotNone(emp._validar_python_zip(ruta))
        with zipfile.ZipFile(ruta, "w") as z:
            z.writestr("lib/python3.14/os.py", "# os\n")
        self.assertIsNone(emp._validar_python_zip(ruta))
        # Sello y ruta de kit con nombre no UTF-8: sellan y
        # viajan en b64 sin UnicodeEncodeError crudo.
        arbol = self.base / "arbol-r86"
        arbol.mkdir()
        fd = os.open(os.fsencode(arbol) + b"/tabla-\xff.tsv",
                     os.O_WRONLY | os.O_CREAT, 0o644)
        os.write(fd, b"x\n")
        os.close(fd)
        self.assertTrue(packer._sello_arbol(arbol))
        ruta_rara = "/tmp/kit-\udcff.pnk"
        self.assertEqual(
            packer._decodificar_ruta_kit(
                packer._codificar_ruta_kit(ruta_rara)),
            ruta_rara)
        # Descarga: el plazo total manda tambien en las
        # redirecciones, no solo en el cuerpo.
        opener = packer._opener_kits(lambda u: True, plazo=0)
        manejador = next(
            h for h in opener.handlers
            if type(h).__name__ == "Redirecciones")
        with self.assertRaises(packer.Error):
            manejador.redirect_request(
                None, None, 302, "", {},
                "https://github.com/x")
        # _poner_kit: el kit fijado reutilizado tambien
        # tiene tope antes de copiarlo sobre herramientas.
        titulo = self.ctx.g.id
        trabajo = self.base / "trabajo-r86"
        origen = trabajo / "kit" / "games" / titulo
        origen.mkdir(parents=True)
        (origen / "game.tsv").write_text(
            f"title_id\t0x{titulo}\nmodules\tmain\n")
        with open(origen / "extra.bin", "wb") as f:
            f.truncate(packer.MAX_DESCOMPRIMIDO + 1)
        (trabajo / "kit-fijado.tsv").write_text(
            packer._texto_fijado(
                titulo, "restaurado", "", "",
                packer._sello_arbol(trabajo / "kit")))
        ctx = object.__new__(packer.Contexto)
        ctx.a = SimpleNamespace(title=titulo)
        ctx.trabajo = trabajo
        ctx.herramientas = self.base / "herramientas-r86"
        with self.assertRaises(packer.Error):
            ctx._poner_kit()
        # CPython no busca bytecode en __pycache__ plantado.
        backend = (RAIZ / "engine/puente/PackerBackend.c") \
            .read_text(encoding="utf-8")
        self.assertIn("pycache_prefix", backend)
        self.assertIn("/dev/null/peanuts-pycache", backend)

    def test_r87_packer(self):
        # python.zip con descriptor de datos o tamanos
        # saturados ZIP64 pasaba el validador y el
        # desempaquetador C (local = central exacto, sin
        # ZIP64) lo rechazaba en el dispositivo.
        import io
        import struct
        from tools import empaquetar_tools_ios as emp
        ruta = self.base / "python-r87.zip"

        class NoSeek(io.RawIOBase):
            def __init__(self, f):
                self.f = f

            def writable(self):
                return True

            def write(self, b):
                return self.f.write(b)

            def seekable(self):
                return False

        with open(ruta, "wb") as f:
            with zipfile.ZipFile(NoSeek(f), "w",
                                 zipfile.ZIP_DEFLATED) as z:
                z.writestr("lib/python3.14/os.py", "x = 1\n")
        with zipfile.ZipFile(ruta) as z:
            self.assertTrue(z.infolist()[0].flag_bits & 0x08)
        self.assertIsNotNone(emp._validar_python_zip(ruta))
        with zipfile.ZipFile(ruta, "w",
                             zipfile.ZIP_DEFLATED) as z:
            info = zipfile.ZipInfo("lib/python3.14/os.py")
            with z.open(info, "w", force_zip64=True) as e:
                e.write(b"x = 1\n")
        datos = bytearray(ruta.read_bytes())
        self.assertEqual(
            struct.unpack_from("<II", datos, 18),
            (0xFFFFFFFF, 0xFFFFFFFF))
        self.assertIsNotNone(emp._validar_python_zip(ruta))
        # Extra ZIP64 inocuo con tamanos reales iguales
        # en local y central: el C lo ignora y pasa.
        with zipfile.ZipFile(ruta) as z:
            info = z.infolist()[0]
            reales = (info.compress_size, info.file_size)
        struct.pack_into("<II", datos, 18, *reales)
        ruta.write_bytes(datos)
        self.assertIsNone(emp._validar_python_zip(ruta))
        with zipfile.ZipFile(ruta, "w",
                             zipfile.ZIP_DEFLATED) as z:
            z.writestr("lib/python3.14/os.py", "x = 1\n")
        self.assertIsNone(emp._validar_python_zip(ruta))
        # Descarga: el timeout del salto y el del socket
        # del cuerpo se acotan al plazo restante, no al
        # de la apertura (30 s mas alla del plazo).
        import time
        import urllib.request
        opener = packer._opener_kits(
            lambda u: True, plazo=time.monotonic() + 5)
        manejador = next(
            h for h in opener.handlers
            if type(h).__name__ == "Redirecciones")
        peticion = urllib.request.Request(
            "https://github.com/x")
        peticion.timeout = 30
        nueva = manejador.redirect_request(
            peticion, None, 302, "", {},
            "https://github.com/y")
        self.assertIsNotNone(nueva)
        self.assertLessEqual(peticion.timeout, 5)
        self.assertGreater(peticion.timeout, 4)

        class SocketFalso:
            def __init__(self):
                self.timeout = None

            def settimeout(self, segundos):
                self.timeout = segundos

        socket_falso = SocketFalso()
        respuesta = SimpleNamespace(
            fp=SimpleNamespace(
                fp=SimpleNamespace(
                    raw=SimpleNamespace(_sock=socket_falso))))
        packer._ajustar_timeout_respuesta(respuesta, 2.5)
        self.assertEqual(socket_falso.timeout, 2.5)
        # Sin socket en la cadena no rompe: el plazo se
        # sigue mirando entre lecturas.
        packer._ajustar_timeout_respuesta(
            SimpleNamespace(fp=None), 2.5)

    def test_r88_packer(self):
        # python.zip desempaquetable sin el os.py de la
        # 3.14 se sellaba y el centinela del dispositivo
        # lo rechazaba tras desempaquetarlo entero.
        from tools import empaquetar_tools_ios as emp
        ruta = self.base / "python-r88.zip"
        for nombre in ("x.txt", "lib/python3.13/os.py"):
            with zipfile.ZipFile(ruta, "w") as z:
                z.writestr(nombre, "x = 1\n")
            self.assertIsNotNone(emp._validar_python_zip(ruta))
        with zipfile.ZipFile(ruta, "w") as z:
            z.writestr("lib/python3.14/os.py", "x = 1\n")
        self.assertIsNone(emp._validar_python_zip(ruta))
        # La marca de kit puesto no viaja en un perfil.
        titulo = self.ctx.g.id
        with self.assertRaises(SystemExit):
            emp._revisar_sensibles(
                {f"games/{titulo}/.kit-puesto": ruta})
        emp._revisar_sensibles(
            {f"games/{titulo}/game.tsv": ruta})
        # Registro del sello incluido danado: no se
        # re-sella encima aceptando el perfil cambiado
        # con la misma version de tools.
        herramientas = self.base / "base-r88" / "tools"
        trabajo = self.base / "trabajo-r88"
        perfil = herramientas / "games" / titulo
        perfil.mkdir(parents=True)
        (trabajo / "perfil-app").mkdir(parents=True)
        (herramientas.parent / "version.txt").write_text("v1\n")
        (perfil / "game.tsv").write_text(
            f"title_id\t{titulo}\nmodules\tmain\n"
            "shader_note\tno nvn shaders\n")
        (perfil / "shader_map.tsv").write_text("x\n")
        self.assertTrue(packer._incluido_sellado(
            herramientas, trabajo, titulo, perfil))
        registro = trabajo / "perfil-app" / f"{titulo}.sello"
        sello_viejo = registro.read_text().splitlines()[-1]
        (perfil / "shader_map.tsv").write_text("yy\n")
        for danado in (sello_viejo + "\n",
                       "v1\nextra\n" + sello_viejo + "\n", ""):
            registro.write_text(danado)
            self.assertFalse(packer._incluido_sellado(
                herramientas, trabajo, titulo, perfil))
            self.assertEqual(registro.read_text(), danado)
        # La marca .kit-puesto como carpeta tambien es
        # kit puesto, no perfil de la app.
        (perfil / ".kit-puesto").mkdir()
        self.assertEqual(
            packer._perfil_app(herramientas, trabajo, titulo),
            trabajo / "sin-perfil-app" / titulo)

    def test_r89_packer(self):
        # Espacio/punto final, carpeta y doble extension
        # no disfrazan claves/codigo/datos (r89): pasaban
        # la guarda de base/endswith del kit y la de
        # sensibles del empaquetador.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("prod.keys ", "prod.keys.",
                       "prod.keys/datos", "prod.keys.txt",
                       "x.nsp ", "evil.py ", "evil.py/datos"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "shader_map.tsv",
                       "patches.tsv", "cheats/0100.txt"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/prod.keys ",
                    f"games/{titulo}/.env ",
                    f"games/{titulo}/.ssh /config",
                    f"games/{titulo}/.kit-puesto "):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        emp._revisar_sensibles({f"games/{titulo}/game.tsv": self.base})
        # programs con formato imposible no es valido:
        # tapaba el bueno de la app (r89).
        prog = self.base / "vk_programs.bin"
        for datos, vale in ((b"x", False), (b"", False),
                            (b"\0" * 64, True),
                            (b"PNTPGRP3" + (144).to_bytes(8, "little"),
                             True),
                            (b"PNTPGRP3" + (144).to_bytes(8, "little")
                             + b"\0" * 144, True),
                            (b"PNTPGRP3" + (64).to_bytes(8, "little"),
                             False),
                            (b"PNTPGRP3" + (144).to_bytes(8, "little")
                             + b"\0" * 10, False)):
            prog.write_bytes(datos)
            self.assertEqual(packer._programs_valido(prog), vale,
                             datos[:16])

    def test_r90_packer(self):
        # Tilde de backup no disfraza (r90): prod.keys~/
        # evil.py~/juego.nsp~ pasaban el kit y oldkit
        # aunque el empaquetador ya pelaba "~".
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("prod.keys~", "evil.py~",
                       "juego.nsp~", "prod.keys~/datos"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "cheats/0100.txt"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        # Sensibles por componente, no solo nombre final
        # (r90): la carpeta prohibida con un .cs dentro
        # viajaba en la IPA por los patrones recursivos.
        for rel in ("third_party/ryujinx/src/prod.keys/x.cs",
                    "third_party/ryujinx/src/.env/x.cs",
                    "third_party/ryujinx/src/.ssh.txt/config.cs",
                    "third_party/ryujinx/src/credentials.txt/x.cs",
                    "third_party/ryujinx/src/juego.nsp/x.cs",
                    f"games/{titulo}/prod.keys~/datos.tsv"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        for rel in (f"games/{titulo}/game.tsv",
                    "packer/formats/zip.py",
                    "third_party/ryujinx/src/Ryujinx/Program.cs",
                    "kits/signing-key.pub"):
            emp._revisar_sensibles({rel: self.base})

    def test_r91_packer(self):
        # La lista del vendor se quedaba corta (r91):
        # ticket/cert/nacp/cnmt/npdm y elf/ips/dll/exe/
        # pyw/pyd/pth pasaban el kit y se ponian sobre
        # games/<title>; nacp/cnmt tambien el
        # empaquetador y viajaban en la IPA.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("title.tik", "title.cert",
                       "control.nacp", "meta.cnmt",
                       "otro.npdm", "evil.kip", "evil.elf",
                       "evil.ips", "evil.ips32", "evil.dll",
                       "evil.exe", "evil.pyw", "evil.pyd",
                       "evil.pth", "title.tik.txt",
                       "control.nacp/datos"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "shader_map.tsv",
                       "vk_prewarm.bin", "cheats/0100.txt"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/control.nacp",
                    f"games/{titulo}/meta.cnmt",
                    f"games/{titulo}/evil.ips32"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})

    def test_r92_packer(self):
        # Modulos exefs sin extension (r92): main/rtld/sdk/
        # subsdkN son el codigo NSO del juego y la guarda
        # por extension no los veia; pasaban el kit zip y
        # el .pnk, oldkit los metia en profile/ y el
        # empaquetador los dejaba viajar en tools.zip.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("main", "rtld", "sdk", "subsdk0",
                       "subsdk12", "MAIN", "main ", "main.",
                       "subsdk1~", "speedfix/main"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        # Carpeta sdk/main con tablas y nombres parecidos
        # son dato de perfil, no un modulo.
        for nombre in ("game.tsv", "main.tsv", "domain.tsv",
                       "sdk/datos.tsv", "main/datos.tsv",
                       "subsdk.tsv", "maintenance"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        info = zipfile.ZipInfo(f"games/{titulo}/sdk/")
        info.external_attr = 0o040755 << 16
        packer._revisar_entrada_zip(info, info.filename)
        for rel in (f"games/{titulo}/main",
                    f"games/{titulo}/subsdk0",
                    "packer/rewriter_equiv/rtld"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        for rel in (f"games/{titulo}/game.tsv",
                    f"games/{titulo}/sdk/datos.tsv",
                    "kits/signing-key.pub"):
            emp._revisar_sensibles({rel: self.base})

    def test_r94_packer(self):
        # Contenedores/imagenes del juego, scripts y
        # archivos anidados (r94): romfs.img, ui.sarc,
        # evil.sh o un .zip/.pnk anidado pasaban el kit
        # y se ponian sobre games/<title>; nrr/sarc/
        # pack/sh/command/ps1/jar/zip/7z tambien el
        # empaquetador y viajaban en tools.zip/IPA.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("romfs.img", "juego.iso",
                       "juego.rom", "juego.wad",
                       "juego.pak", "main.nrr",
                       "ui.sarc", "ui.pack", "evil.sh",
                       "evil.command", "evil.bat",
                       "evil.cmd", "evil.ps1",
                       "evil.wasm", "evil.jar",
                       "anidado.zip", "anidado.tar",
                       "anidado.tgz", "anidado.7z",
                       "anidado.rar", "anidado.pnk",
                       "evil.apk", "evil.ipa",
                       "romfs.img.txt", "evil.sh/datos"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        # El perfil legitimo sigue pasando: tablas,
        # semilla, notas y el manifiesto .tsv.gz.
        for nombre in ("game.tsv", "shader_map.tsv",
                       "pso_manifest.tsv.gz",
                       "vk_prewarm.bin", "notas.md",
                       "cheats/0100.txt", "runtime.toml"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/main.nrr",
                    f"games/{titulo}/ui.sarc",
                    f"games/{titulo}/ui.pack",
                    f"games/{titulo}/evil.sh",
                    f"games/{titulo}/evil.command",
                    f"games/{titulo}/evil.ps1",
                    f"games/{titulo}/evil.jar",
                    f"games/{titulo}/anidado.zip",
                    f"games/{titulo}/anidado.7z"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        for rel in (f"games/{titulo}/game.tsv",
                    "kits/signing-key.pub"):
            emp._revisar_sensibles({rel: self.base})

    def test_r95_packer(self):
        # Divergencia kit/empaquetador y firmware (r95):
        # juego de otra consola, contenedor de clave,
        # anidado comprimido, codigo de otro lenguaje,
        # clave/firmware sin extension y carpeta
        # romfs/exefs/firmware pasaban el kit; .xz/.js y
        # el firmware tambien tools.zip, y la barra
        # invertida disfrazaba en el empaquetador.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("juego.3ds", "juego.cia",
                       "juego.wbfs", "juego.rvz",
                       "clave.pfx", "clave.gpg",
                       "clave.kdbx", "anidado.xz",
                       "anidado.bz2", "anidado.zst",
                       "anidado.dmg", "anidado.whl",
                       "evil.js", "evil.lua", "evil.php",
                       "evil.scpt", "evil.class",
                       "master_key_00", "titlekey",
                       "keyblob", "package1", "boot0",
                       "prodinfo", "cal0", "rawnand",
                       "romfs/datos.bin",
                       "exefs/datos.bin",
                       "firmware/datos.bin"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "romfs.tsv",
                       "pso_manifest.tsv.gz",
                       "vk_prewarm.bin", "runtime.toml"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/anidado.xz",
                    f"games/{titulo}/evil.js",
                    f"games/{titulo}/master_key_00",
                    f"games/{titulo}/package1",
                    f"games/{titulo}/romfs/datos.bin",
                    f"games/{titulo}/prod.keys\\datos"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        for rel in (f"games/{titulo}/romfs.tsv",
                    f"games/{titulo}/game.tsv"):
            emp._revisar_sensibles({rel: self.base})

    def test_r96_packer(self):
        # Fuente nativa, bundles Apple, secretos sin
        # extension y resto de otra consola (r96): el
        # .c/.rs/.go/.metal, un evil.app con el binario
        # dentro, .env/id_rsa/credentials.json/.ssh y
        # un .pkg/.rap/.cue o pickle/.db pasaban el
        # kit; el bundle tambien tools.zip.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("evil.c", "evil.h", "evil.cpp",
                       "evil.rs", "evil.go", "evil.m",
                       "evil.mm", "evil.metal",
                       "evil.glsl", "evil.asm",
                       "evil.ipynb", "Makefile",
                       "Dockerfile", "package.json",
                       "evil.app/Contents/MacOS/evil",
                       "evil.framework/evil",
                       "evil.kext/Contents/MacOS/evil",
                       "evil.xpc/evil", "evil.appex/evil",
                       "evil.plugin/evil", ".env",
                       "id_rsa", "credentials.json",
                       ".ssh/config", ".git/config",
                       "authorized_keys", "wallet.dat",
                       "token.json", "juego.pkg",
                       "firmware.pup", "licencia.rap",
                       "licencia.rif", "juego.xex",
                       "disco.cue", "disco.dsk",
                       "evil.ko", "evil.pickle",
                       "evil.db", "secreto.token",
                       "evil.mobileprovision",
                       "evil.keychain", "evil.odex",
                       "evil.apkm", "evil.msix"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "romfs.tsv",
                       "shader_map.part1-of-2.tsv",
                       "pso_manifest.tsv.gz",
                       "vk_prewarm.bin", "runtime.toml",
                       "notas.md"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        self.assertFalse(packer._nombre_prohibido_kit(
            f"profiles/{titulo}.seed"))
        for rel in (f"games/{titulo}/evil.app/Contents/MacOS/evil",
                    f"games/{titulo}/evil.framework/evil",
                    f"games/{titulo}/evil.kext/evil",
                    f"games/{titulo}/evil.xpc/evil",
                    f"games/{titulo}/evil.ko",
                    f"games/{titulo}/evil.edat",
                    f"games/{titulo}/resources.assets"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        # El .c/.h/.metal de INCLUIR sigue viajando.
        for rel in ("packer/vk_android_spv_native/spvn.c",
                    "engine/gfx/nvn/dmsh_chain.h",
                    "apple-tools/dmsh_pull.metal",
                    f"games/{titulo}/game.tsv",
                    f"profiles/{titulo}.seed"):
            emp._revisar_sensibles({rel: self.base})

    def test_r97_packer(self):
        # Activos del juego, media, guardado y config
        # ejecutable (r97): un .bfres/.bntx/.szs, la
        # media .png/.wav/.mp4/.ttf, el guardado
        # .sav/.state, un .plist/.mobileconfig/
        # .terminal o un .pdf/.fbx/.pck pasaban el
        # kit; el activo/media/guardado tambien
        # tools.zip. El config generico solo cae en
        # el kit: en tools.zip puede ser INCLUIR.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("modelo.bfres", "textura.bntx",
                       "ui.szs", "datos.byaml",
                       "texto.msbt", "audio.bfstm",
                       "foto.png", "musica.wav",
                       "video.mp4", "fuente.ttf",
                       "partida.sav", "partida.state",
                       "config.plist",
                       "perfil.mobileconfig",
                       "evil.terminal", "datos.xml",
                       "datos.yaml", "doc.pdf",
                       "modelo.fbx", "evil.swf",
                       "evil.pck", "evil.appxbundle"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "romfs.tsv",
                       "pso_manifest.tsv.gz",
                       "vk_prewarm.bin", "runtime.toml",
                       "notas.md", "shader.spv"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/modelo.bfres",
                    f"games/{titulo}/textura.bntx",
                    f"games/{titulo}/foto.png",
                    f"games/{titulo}/video.mp4",
                    f"games/{titulo}/fuente.ttf",
                    f"games/{titulo}/partida.state",
                    f"games/{titulo}/doc.pdf",
                    f"games/{titulo}/evil.pck"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        # INCLUIR legitimo y config generico en tools.zip.
        for rel in ("packer/vk_android_spv_native/spvn.c",
                    "apple-tools/dmsh_pull.metal",
                    "packer/rewriter_equiv/datos.xml",
                    "packer/rewriter_equiv/datos.yaml",
                    f"games/{titulo}/game.tsv",
                    f"profiles/{titulo}.seed"):
            emp._revisar_sensibles({rel: self.base})

    def test_r98_packer(self):
        # Layout/audio que quedaba, web ejecutable,
        # motor ajeno, retro, archivo, firmware y
        # secreto sin extension (r98): un .bflyt/
        # .acb/.wem, una pagina .html/.svg, un atajo
        # .shortcut, un .utoc/.rpa/.rgssad, una ROM
        # .d64/.a26, un .cpio/.wim, un firmware
        # .hex/.dfu, un volcado .dmp/.har, una foto
        # .heic, un correo .eml/.pst, un 3D .stl o
        # un shadow/.gitmodules pasaban el kit; casi
        # todo tambien tools.zip. La web y el .log
        # solo caen en el kit: en tools.zip pueden
        # ser fixture de INCLUIR.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("ui.bflyt", "ui.bflan",
                       "audio.acb", "audio.awb",
                       "audio.wem", "audio.bnk",
                       "pagina.html", "pagina.htm",
                       "icono.svg", "estilo.css",
                       "evil.shortcut", "evil.scptd/datos",
                       "evil.service", "evil.node",
                       "juego.utoc", "juego.ucas",
                       "juego.rpa", "juego.rgssad",
                       "juego.obb", "juego.tipa",
                       "juego.d64", "juego.a26",
                       "juego.fds", "anidado.cpio",
                       "anidado.wim", "anidado.xar",
                       "firmware.hex", "firmware.dfu",
                       "firmware.ota", "volcado.dmp",
                       "sesion.har", "captura.pcapng",
                       "foto.heic", "foto.avif",
                       "icono.icns", "video.flv",
                       "correo.eml", "buzon.pst",
                       "contacto.vcf", "doc.rtf",
                       "hoja.ods", "modelo.stl",
                       "modelo.dae", "modelo.skp",
                       "shadow", "passwd", ".pgpass",
                       ".gitmodules", "kubeconfig",
                       ".envrc", "estado.tfstate",
                       "datos.parquet", "modelo.tflite",
                       "registro.log"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "romfs.tsv",
                       "pso_manifest.tsv.gz",
                       "vk_prewarm.bin", "runtime.toml",
                       "notas.md", "shader.spv"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/ui.bflyt",
                    f"games/{titulo}/audio.acb",
                    f"games/{titulo}/evil.shortcut",
                    f"games/{titulo}/juego.utoc",
                    f"games/{titulo}/juego.rpa",
                    f"games/{titulo}/juego.a26",
                    f"games/{titulo}/anidado.cpio",
                    f"games/{titulo}/anidado.wim",
                    f"games/{titulo}/firmware.dfu",
                    f"games/{titulo}/foto.heic",
                    f"games/{titulo}/correo.eml",
                    f"games/{titulo}/modelo.stl",
                    f"games/{titulo}/.gitmodules"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        # INCLUIR legitimo y web/.log en tools.zip.
        for rel in ("packer/vk_android_spv_native/spvn.c",
                    "apple-tools/dmsh_pull.metal",
                    "packer/rewriter_equiv/pagina.html",
                    "packer/rewriter_equiv/icono.svg",
                    "packer/rewriter_equiv/registro.log",
                    f"games/{titulo}/game.tsv",
                    f"profiles/{titulo}.seed",
                    "kits/signing-key.pub"):
            emp._revisar_sensibles({rel: self.base})

    def test_r99_packer(self):
        # Nintendo/media/secreto/codigo que quedaba
        # (r99): un .brres/.bcsar/.sharc/.tmd/.wup,
        # un .ktx2/.exr/.bik/.srt/.mod/.spc, un
        # .bios/.enc/.kdb/.wal/.1pux/.vault, un
        # history/logins.json/deploy_key/.codex o
        # un .awk/.coffee/.php3/.phtml/.sln/.patch/
        # .ear/.chm/.usd/.eot pasaban el kit; el
        # empaquetador ya vetaba el secreto/codigo
        # clasico y ahora tambien el resto salvo la
        # plantilla web, fixture como la web r98.
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("modelo.brres", "audio.bcsar",
                       "datos.sharc", "datos.sharcb",
                       "fisica.bphcl", "ia.ainb",
                       "control.tmd", "icono.icn",
                       "juego.cfa", "juego.3dz",
                       "juego.wua", "juego.wup",
                       "juego.rpl", "juego.zso",
                       "trofeo.trp", "textura.ktx2",
                       "foto.exr", "foto.tiff",
                       "foto.dng", "lienzo.psb",
                       "video.bik", "video.bk2",
                       "subs.srt", "subs.ass",
                       "video.f4v", "video.vob",
                       "musica.mod", "musica.xm",
                       "musica.spc", "bios.bios",
                       "clave.enc", "bd.kdb",
                       "bd.wal", "bd.journal",
                       "disco.dd", "vault.1pux",
                       "vault.psafe3", "secreto.vault",
                       "clave.snk", "history",
                       "bookmarks", "logins.json",
                       "login data", "deploy_key",
                       "privkey", "password",
                       "id_ed25519_sk",
                       ".codex/config.toml",
                       ".claude/settings.json",
                       ".bash_history", "evil.awk",
                       "evil.bas", "evil.coffee",
                       "evil.php3", "evil.phtml",
                       "evil.jsp", "evil.asp",
                       "evil.erb", "evil.ejs",
                       "proyecto.sln",
                       "proyecto.xcconfig",
                       "build.ninja", "cambio.patch",
                       "cambio.diff", "simbolos.map",
                       "anidado.ear", "anidado.war",
                       "anidado.zipx", "evil.gadget",
                       "evil.vbe", "evil.wsh",
                       "evil.vsix", "doc.chm",
                       "libro.fb2", "libro.azw",
                       "modelo.usd", "mapa.shp",
                       "fuente.eot", "fuente.ttc"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "romfs.tsv",
                       "pso_manifest.tsv.gz",
                       "vk_prewarm.bin", "runtime.toml",
                       "notas.md", "shader.spv"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/modelo.brres",
                    f"games/{titulo}/audio.bcsar",
                    f"games/{titulo}/juego.wup",
                    f"games/{titulo}/textura.ktx2",
                    f"games/{titulo}/video.bik",
                    f"games/{titulo}/subs.srt",
                    f"games/{titulo}/musica.mod",
                    f"games/{titulo}/bios.bios",
                    f"games/{titulo}/clave.enc",
                    f"games/{titulo}/bd.wal",
                    f"games/{titulo}/history",
                    f"games/{titulo}/logins.json",
                    f"games/{titulo}/.codex/config.toml",
                    f"games/{titulo}/evil.awk",
                    f"games/{titulo}/evil.php3",
                    f"games/{titulo}/cambio.patch",
                    f"games/{titulo}/anidado.ear",
                    f"games/{titulo}/doc.chm",
                    f"games/{titulo}/modelo.usd",
                    f"games/{titulo}/fuente.eot"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        # INCLUIR legitimo y plantilla web en tools.zip.
        for rel in ("packer/vk_android_spv_native/spvn.c",
                    "apple-tools/dmsh_pull.metal",
                    "packer/dmsh_xlate/Program.cs",
                    "packer/rewriter_equiv/pagina.jsp",
                    "packer/rewriter_equiv/pagina.html",
                    f"games/{titulo}/game.tsv",
                    f"profiles/{titulo}.seed",
                    "kits/signing-key.pub"):
            emp._revisar_sensibles({rel: self.base})

    def test_r100_packer(self):
        # Evento Nintendo, firmware Apple, disco,
        # extension de navegador, playlist/subtitulo,
        # documento y proyecto que quedaba (r100):
        # un .bfevfl/.blarc/.gma/.vdf, un .ipsw/
        # .sparsebundle/.daa, un .xpi/.safariextz,
        # un .m3u8/.idx/.sub, un .rst/.org/.bib o
        # un .cts/.tf/.nix/.vcxproj pasaban el kit;
        # el empaquetador ya vetaba .dem/.sub y
        # ahora tambien el resto salvo .lock
        # (packer/*.lock es INCLUIR legitimo).
        from tools import empaquetar_tools_ios as emp
        titulo = self.ctx.g.id
        for nombre in ("evento.bfevfl", "evento.bfevtm",
                       "datos.blarc", "audio.bfseq",
                       "mod.gma", "config.vdf",
                       "datos.grf", "demo.dem",
                       "firmware.ipsw", "operador.ipcc",
                       "disco.sparsebundle", "disco.daa",
                       "disco.uif", "disco.toast",
                       "disco.cdr", "ext.xpi",
                       "ext.safariextz", "ext.oex",
                       "ext.nex", "parche.msp",
                       "parche.mst", "parche.msm",
                       "lista.m3u8", "lista.pls",
                       "subs.idx", "subs.sub",
                       "notas.nfo", "notas.diz",
                       "doc.rmd", "doc.qmd",
                       "doc.org", "doc.adoc",
                       "doc.rst", "doc.sty",
                       "doc.cls", "doc.bib",
                       "doc.dtx", "evil.cts",
                       "infra.tf", "infra.hcl",
                       "entorno.nix", "deps.lock",
                       "vault.opvault",
                       "vault.agilekeychain",
                       "proyecto.vcxproj",
                       "proyecto.wixproj",
                       "proyecto.wxs", "proyecto.wxi",
                       "proyecto.suo", "cache.ipch",
                       "build.tlog", "cabecera.pch",
                       "cabecera.gch", "enlace.ilk",
                       "recurso.rc"):
            info = zipfile.ZipInfo(f"games/{titulo}/{nombre}")
            info.external_attr = 0o100644 << 16
            with self.assertRaises(packer.Error, msg=nombre):
                packer._revisar_entrada_zip(info, info.filename)
        for nombre in ("game.tsv", "romfs.tsv",
                       "pso_manifest.tsv.gz",
                       "vk_prewarm.bin", "runtime.toml",
                       "notas.md", "shader.spv"):
            self.assertFalse(packer._nombre_prohibido_kit(
                f"games/{titulo}/{nombre}"), nombre)
        for rel in (f"games/{titulo}/evento.bfevfl",
                    f"games/{titulo}/datos.blarc",
                    f"games/{titulo}/firmware.ipsw",
                    f"games/{titulo}/disco.daa",
                    f"games/{titulo}/ext.xpi",
                    f"games/{titulo}/lista.m3u8",
                    f"games/{titulo}/subs.idx",
                    f"games/{titulo}/doc.rst",
                    f"games/{titulo}/evil.cts",
                    f"games/{titulo}/infra.tf",
                    f"games/{titulo}/proyecto.vcxproj"):
            with self.assertRaises(SystemExit, msg=rel):
                emp._revisar_sensibles({rel: self.base})
        # INCLUIR legitimo en tools.zip (.lock incluido).
        for rel in ("packer/dmsh.lock",
                    "packer/rewriter_equiv/pagina.html",
                    f"games/{titulo}/game.tsv",
                    f"profiles/{titulo}.seed",
                    "kits/signing-key.pub"):
            emp._revisar_sensibles({rel: self.base})

    def test_parche_nvn_mtl_recorte_ci_repo(self):
        # r95: nvn_mtl.m viaja como parche U0 generado; aplicar
        # debe reconstruir byte a byte y rechazar deriva.
        from tools import ci_reunir_motor as reunir
        destino = "engine/apple/gfx/nvn/nvn_mtl.m"
        self.assertIn(destino, reunir.PARCHES)
        info = reunir.PARCHES[destino]
        # .patch/.diff son extensiones sensibles prohibidas en
        # la subida; el parche viaja como .parche.
        self.assertTrue(info["parche"].endswith(".parche"))
        base = "uno\ndos\ntres\ncuatro\ncinco\n"
        propio = "cero\nuno\nDOS\ncuatro\ncinco\nseis\n"
        parche = reunir.generar_parche(destino, base, propio)
        self.assertEqual(
            reunir.aplicar_parche(destino, base, parche), propio)
        # Inserción al principio/final, borrado y sustitución
        # ya van en el caso de arriba; deriva de base, parche
        # truncado y cabecera tocada paran en seco.
        with self.assertRaises(ValueError):
            reunir.aplicar_parche(
                destino, base.replace("dos", "DOS!"), parche)
        with self.assertRaises(ValueError):
            reunir.aplicar_parche(
                destino, base, parche.rsplit("\n", 2)[0] + "\n")
        with self.assertRaises(ValueError):
            reunir.aplicar_parche(
                destino, base,
                parche.replace("no editar a mano", "editado"))
        with self.assertRaises(ValueError):
            reunir.generar_parche(destino, base, base)
        with self.assertRaises(ValueError):
            reunir.generar_parche(destino, base, propio.rstrip("\n"))
        # CRLF byte a byte (r96): base/propio/parche se leen
        # con newline="" en reunir y preparar; con traducción
        # universal preparar se autoverificaba en LF y CI
        # reconstruía otro archivo (hash distinto).
        import hashlib
        base_crlf = "uno\r\ndos\r\ntres\r\n"
        propio_crlf = "uno\r\nDOS\r\ntres\r\ncuatro\r\n"
        raiz_tmp = self.base / "crlf"
        base_tmp = (raiz_tmp / "upstream" / info["repo"]
                    / info["origen"])
        parche_tmp = raiz_tmp / info["parche"]
        base_tmp.parent.mkdir(parents=True)
        parche_tmp.parent.mkdir(parents=True)
        base_tmp.write_bytes(base_crlf.encode())
        raiz_real, sha_real = reunir.RAIZ, info["base_sha256"]
        try:
            reunir.RAIZ = str(raiz_tmp)
            # La cabecera del parche lleva el sha de la base:
            # se fija el sintético antes de generarlo.
            info["base_sha256"] = hashlib.sha256(
                base_crlf.encode()).hexdigest()
            parche_tmp.write_bytes(reunir.generar_parche(
                destino, base_crlf, propio_crlf).encode())
            datos, error = reunir._reconstruir_parcheado(
                destino, "upstream",
                hashlib.sha256(propio_crlf.encode()).hexdigest())
        finally:
            reunir.RAIZ = raiz_real
            info["base_sha256"] = sha_real
        self.assertIsNone(error)
        self.assertEqual(datos, propio_crlf.encode())
        # Las lecturas fieles no se pierden en una edición:
        # reunir 2 (base/parche), preparar 4 (workflow,
        # guardia, base y propio del parche).
        self.assertGreaterEqual(
            (RAIZ / "tools/ci_reunir_motor.py").read_text(
                encoding="utf-8").count('newline=""'), 2)
        self.assertGreaterEqual(
            (RAIZ / "tools/preparar_ci_repo.py").read_text(
                encoding="utf-8").count('newline=""'), 4)
        # Ronda 97 CI: nombres disfrazados/segundo workflow/
        # dotfile/parcial no suben (preparar reafirma la forma
        # sobre el staging copiado), y reunir nombra el
        # destino carpeta antes de copiar nada.
        from tools import preparar_ci_repo as preparar
        for rel_mala in (
                "ios/PeanutsIOS/Vista\u202etxt.swift",
                "tools/json\u200b.py",
                ".github/workflows/otro.yml",
                "tools/.env",
                "ios/PeanutsIOS/catalogo.json.parcial-1.tmp"):
            self.assertIsNotNone(
                preparar._ruta_no_subible(rel_mala), rel_mala)
        for rel_buena in (
                ".gitignore", ".github/workflows/ios.yml",
                "engine/kits/.cargo/config.toml",
                "ios/PeanutsIOS/Vista.swift"):
            self.assertIsNone(
                preparar._ruta_no_subible(rel_buena), rel_buena)
        raiz_r = self.base / "reunir-r97"
        for nombre_r, datos_r in (("a.c", b"A\n"),
                                  ("b.c", b"B\n")):
            origen_r = (raiz_r / "upstream/peanuts-native"
                        / nombre_r)
            origen_r.parent.mkdir(parents=True, exist_ok=True)
            origen_r.write_bytes(datos_r)
        (raiz_r / "tools").mkdir(parents=True)
        (raiz_r / "engine/x/b.c").mkdir(parents=True)
        (raiz_r / "ios/PeanutsIOS").mkdir(parents=True)
        filas_r = [
            ("engine/x/a.c", "peanuts-native", "a.c",
             hashlib.sha256(b"A\n").hexdigest()),
            ("engine/x/b.c", "peanuts-native", "b.c",
             hashlib.sha256(b"B\n").hexdigest())]
        manifiesto_r = raiz_r / "tools/motor-origenes.tsv"
        manifiesto_r.write_text(
            "# destino\trepo\torigen\tsha256\n" + "\n".join(
                [f"# {repo} {info_r['url']} commit "
                 f"{info_r['commit']} ({info_r['nota']})"
                 for repo, info_r in reunir.REPOS.items()]
                + ["\t".join(f) for f in filas_r]) + "\n",
            encoding="utf-8")
        guardados = (reunir.RAIZ, reunir.MANIFIESTO,
                     reunir.FUENTES, reunir._arte_error,
                     reunir._bloquear)
        try:
            reunir.RAIZ = str(raiz_r)
            reunir.MANIFIESTO = str(manifiesto_r)
            reunir.FUENTES = str(
                raiz_r / "engine/manifests/fuentes-motor.txt")
            reunir._arte_error = lambda *a, **k: None
            reunir._bloquear = lambda *a, **k: None
            self.assertEqual(reunir.reunir("upstream"), 1)
        finally:
            (reunir.RAIZ, reunir.MANIFIESTO, reunir.FUENTES,
             reunir._arte_error,
             reunir._bloquear) = guardados
        # Sin tocar engine/: a.c no se copió antes del error.
        self.assertFalse((raiz_r / "engine/x/a.c").exists())
        # Generadores (r97): la estructura que para no se
        # pierde en una edición.
        self.assertIn(
            "choice sin opciones",
            (RAIZ / "tools/generar_interruptores.py")
            .read_text(encoding="utf-8"))
        self.assertIn(
            "versión display repetida",
            (RAIZ / "tools/generar_catalogo.py")
            .read_text(encoding="utf-8"))
        # Ronda 98 CI: credenciales CLI/netrc en SECRETOS,
        # opciones etiqueta=valor, fps fuera de rango, OK
        # exacto sin skipped y checkout sin bidi.
        for muestra in (
                "sshpass -p " + "ClaveSecreta123 ssh u@h",
                "curl -u usuario:" + "ClaveSecreta123 https://x",
                "docker login -p " + "ClaveSecreta123",
                "machine x login u password " + "ClaveSecreta123"):
            self.assertIsNotNone(
                preparar.SECRETOS.search(muestra), muestra)
        for muestra in (
                'sshpass -p "$CLAVE" ssh u@h',
                "docker login --password-stdin",
                "curl -u usuario:$CLAVE https://x"):
            self.assertIsNone(
                preparar.SECRETOS.search(muestra), muestra)
        self.assertIn(
            "etiqueta=valor repetidas",
            (RAIZ / "tools/generar_interruptores.py")
            .read_text(encoding="utf-8"))
        self.assertIn(
            "fps_limit fuera del rango",
            (RAIZ / "tools/generar_catalogo.py")
            .read_text(encoding="utf-8"))
        wf_r98 = (RAIZ / ".github/workflows/ios.yml").read_text(
            encoding="utf-8")
        self.assertEqual(wf_r98.count("Ran 23 tests"), 3)
        self.assertIn("sin OK exacto", wf_r98)
        self.assertEqual(
            wf_r98.count("invisibles/bidi en el checkout"), 2)
        # Ronda 99 CI: concatenación corta/frase en
        # SECRETOS, rango number, fps_modes, etiquetas y
        # resumen de pruebas único. Las muestras se parten
        # para no disparar el propio barrido de preparar.
        for muestra in (
                'k = "gh' + 'p_" + "Ab3dEf6hIjKlMnOpQrStUv"',
                "api_key = \"Ab3d\" + "
                + "\"Ef6hIjKlMnOpQrStUv\"",
                "pass" + "wd: correct horse battery staple"):
            self.assertIsNotNone(
                preparar.SECRETOS.search(muestra), muestra)
        self.assertIn(
            "dentro del rango",
            (RAIZ / "tools/generar_interruptores.py")
            .read_text(encoding="utf-8"))
        self.assertIn(
            "fps_modes fuera del rango",
            (RAIZ / "tools/generar_catalogo.py")
            .read_text(encoding="utf-8"))
        self.assertIn(
            "etiqueta repetida",
            (RAIZ / "tools/generar_catalogo.py")
            .read_text(encoding="utf-8"))
        self.assertIn("sin OK exacto único", wf_r98)
        self.assertIn(
            "cambió durante preparar",
            (RAIZ / "tools/preparar_ci_repo.py")
            .read_text(encoding="utf-8"))
        # En CI el parche y la base están: reconstrucción real
        # contra el hash final del manifiesto. En local el
        # parche no vive (lo genera preparar en ci-repo).
        parche_real = RAIZ / info["parche"]
        base_real = (RAIZ / "upstream" / info["repo"]
                     / info["origen"])
        if parche_real.is_file() and base_real.is_file():
            filas = {f[0]: f for f in reunir.leer_manifiesto()}
            self.assertEqual(filas[destino][1], "propio")
            datos, error = reunir._reconstruir_parcheado(
                destino, "upstream", filas[destino][3])
            self.assertIsNone(error)
            self.assertEqual(
                datos,
                (RAIZ / destino).read_bytes())
