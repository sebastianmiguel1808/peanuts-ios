#!/usr/bin/env python3
"""Genera ios/project.yml y engine/manifests/fuentes-motor.txt.

La lista de fuentes del target PeanutsMotor sale de las reglas de abajo
(espejo de app/host/CMakeLists.txt del original, con la mitad Apple de
nxnative en vez de vk_android/Android). Nada se elige a mano archivo a
archivo: si upstream añade un hle_*.c, entra solo; las exclusiones son
explícitas y con motivo. Uso:

    python3 tools/generar_proyecto_motor.py           # escribe
    python3 tools/generar_proyecto_motor.py --check   # CI: sale 1 si caducó
"""
import argparse
import glob
import os
import sys

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(RAIZ)

# (patrón, motivo) — todo lo que el glob traería y NO entra, y por qué.
EXCLUIR = [
    ("engine/peanuts/gfx/nvn/nvn_tex.c", "duplicado: entra el de apple/gfx/nvn (mismos símbolos, layout Metal)"),
    ("engine/peanuts/gfx/tex/nvn_deswizzle.c", "duplicado: entra el de apple/gfx/tex"),
    ("engine/apple/front/front_peanuts.m", "front por defecto de la tanda 4: entra front_ios.m real"),
    ("engine/peanuts/peanuts/import/nximport_cli.c", "CLI de escritorio, no va en el IPA"),
    ("engine/peanuts/host/hle_audio.c", "versión Android (AAudio): entra la Apple de nxnative (CoreAudio)"),
    ("engine/peanuts/host/hle_movie.c", "versión Android (AMediaCodec): entra la Apple de nxnative"),
    ("engine/peanuts/host/hle_movie_av1.c", "versión Android (NdkMediaCodec): entra la Apple (VideoToolbox+dav1d)"),
    ("engine/peanuts/gfx/nvn/nvn_dirty.c", "versión anterior sin sparse/shadow/log: entra la de apple/gfx/nvn (nxnative + mp_fail/hold de Peanuts, tanda 32)"),
    ("engine/peanuts/peanuts/pack_worker/", "Python embebido del packer (pack_worker/nxaes/nxyaz0): construcción en iPhone posterior"),
    ("engine/peanuts/mods/", "mods ctgp/dbfz: en el original son .so aparte que el host abre; en iOS estáticos es trabajo posterior (DM_MOD_LIBS vacío)"),
]

# Reglas de inclusión (glob relativo a la raíz del repo). Globs por
# carpeta, no listas archivo a archivo: una fuente nueva en una carpeta
# del motor entra sola (y si no debe entrar, va a EXCLUIR con motivo);
# con listas nominales quedaba fuera en silencio y el --check seguía
# verde hasta el error de enlace en CI (frente proyecto, tanda 36).
INCLUIR = [
    "engine/puente/*.c",
    "engine/puente/*.m",
    "engine/apple/plat/*.c",
    "engine/apple/plat/*.m",
    "engine/apple/gpb/*.c",
    "engine/apple/gpb/*.m",
    "engine/apple/front/*.m",   # front_peanuts.m queda fuera por EXCLUIR
    "engine/apple/host/*.m",   # incluye pad_switch2_apple.m (mandos Switch 2 por Bluetooth, DmGamepad lo llama)
    "engine/apple/host/*.c",   # hle_audio/audio_input/hle_movie/hle_movie_av1 (mitad Apple)
    "engine/apple/gfx/nvn/*.m",
    "engine/apple/gfx/nvn/*.c",
    "engine/apple/gfx/tex/*.c",
    "engine/apple/gfx/tex/*.m",
    "engine/apple/gfx/gl/*.m",
    "engine/apple/gfx/vk/*.m",
    "engine/apple/gfx/vk/*.cpp",
    # Núcleo Peanuts: espejo de HOST_C/GFX_C de app/host/CMakeLists.txt
    "engine/peanuts/host/*.c",          # incluye hle_movie_avc.c (VideoToolbox)
    "engine/peanuts/host/entry.S",
    "engine/peanuts/gfx/*.c",
    "engine/peanuts/gfx/nvn/*.c",
    "engine/peanuts/gfx/nvn/*.S",
    "engine/peanuts/peanuts/*.c",
    "engine/peanuts/peanuts/profile/*.c",
    "engine/peanuts/peanuts/coop/*.c",
    "engine/peanuts/peanuts/net/*.c",
    "engine/peanuts/peanuts/import/*.c",
    # pack_worker/*.c NO va: está en EXCLUIR (antes el glob y la
    # exclusión se anulaban y parecía incluido sin estarlo).
    # Companion runtime C++ (peanuts_rt de su CMakeLists)
    "engine/peanuts/peanuts/rt/mods/*.cpp",
    "engine/peanuts/peanuts/rt/shim/*.cpp",
    "engine/peanuts/peanuts/rt/*.cpp",
    # Terceros
    "engine/peanuts/third_party/libvpx/**/*.c",
    "engine/peanuts/third_party/dav1d/src/*.c",
    "engine/peanuts/third_party/dav1d/config/tmpl/*.c",
    "engine/peanuts/third_party/dav1d/src/arm/cpu.c",
    "engine/peanuts/third_party/dav1d/src/arm/64/*.S",
    "engine/peanuts/third_party/mbedtls/library/*.c",
    "engine/peanuts/third_party/zstd/zstddeclib.c",
    "engine/peanuts/third_party/bc_decoder/*.cpp",
    "engine/peanuts/third_party/astc/video_core/textures/astc.cpp",
    "engine/apple/third_party/spirv-cross/*.cpp",
]


def _excluida(f):
    # Exacta o carpeta (con / final): antes startswith a secas, y
    # excluir hle_audio.c también excluía un futuro hle_audio.cpp
    # o hle_audio.c.bak en silencio.
    return any(f == e or (e.endswith("/") and f.startswith(e))
               for e, _ in EXCLUIR)


# Centinelas: si el árbol está a medias (ci-repo sin reunir, clon
# parcial), generar encogería project.yml en silencio. Con estos y
# el suelo, el generador cae antes de escribir nada.
CENTINELAS = ("engine/peanuts/host/main.c",
              "engine/apple/front/front_ios.m",
              "engine/apple/gfx/nvn/nvn_mtl.m",
              "engine/apple/plat/plat_apple.c",
              "engine/puente/PeanutsMotor.c")


def fuentes():
    out = []
    for patron in INCLUIR:
        for f in sorted(glob.glob(patron, recursive=True)):
            if _excluida(f):
                continue
            if "/tests/" in f or "/test/" in f or f.endswith("_tmpl.c") or f.endswith("_tmpl.S") or f.endswith("/util.S"):
                continue
            if os.path.islink(f):
                raise SystemExit(f"fuente symlink no admitida: {f}")
            if f not in out:
                out.append(f)
    faltan = [c for c in CENTINELAS if c not in out]
    if faltan or len(out) < 400:
        raise SystemExit(f"árbol incompleto: {len(out)} fuentes, "
                         f"faltan centinelas {faltan} (¿sin reunir "
                         "el motor? ci_reunir_motor.py primero)")
    return out


def flags(f):
    if f == "engine/peanuts/host/main.c":
        return ["-Dmain=peanuts_host_main"]
    if "/third_party/" in f:
        fl = ["-w", "-O2"]
        if "/dav1d/" in f:
            fl.append("-D_GNU_SOURCE")
        return fl
    if "/peanuts/rt/" in f:
        return ["-Wno-unused-parameter", "-Wno-unused-function",
                "-Wno-unused-variable", "-Wno-unused-but-set-variable",
                "-Wno-missing-field-initializers"]
    return []


INCLUDES = [
    "$(SRCROOT)/../engine/gen",
    "$(SRCROOT)/../engine/puente",
    "$(SRCROOT)/../engine/kits/include",
    # Tanda 22: apple/host antes que peanuts/host. Los 7 nombres
    # duplicados son forwarders-unión que incluyen el de Peanuts por
    # ruta relativa y añaden lo de nxnative; con peanuts/host primero,
    # un #include "dm.h"/"hle.h" plano (front_ios.m, DmGamepad.m)
    # nunca alcanzaba la unión (CI #43 y latentes). Las TU de
    # peanuts/host siguen ganando el de su carpeta.
    "$(SRCROOT)/../engine/apple/host",
    "$(SRCROOT)/../engine/peanuts/host",
    "$(SRCROOT)/../engine/peanuts/gfx/nvn",
    "$(SRCROOT)/../engine/peanuts/gfx/nvn/include",
    "$(SRCROOT)/../engine/peanuts/gfx/tex",
    "$(SRCROOT)/../engine/peanuts/peanuts",
    "$(SRCROOT)/../engine/peanuts/peanuts/profile",
    "$(SRCROOT)/../engine/peanuts/peanuts/coop",
    "$(SRCROOT)/../engine/peanuts/peanuts/net",
    "$(SRCROOT)/../engine/peanuts/peanuts/import",
    "$(SRCROOT)/../engine/peanuts/peanuts/rt",
    "$(SRCROOT)/../engine/peanuts/peanuts/rt/shim",
    "$(SRCROOT)/../engine/peanuts/peanuts/rt/include",
    "$(SRCROOT)/../engine/apple/gfx/nvn",
    "$(SRCROOT)/../engine/apple/gfx/tex",
    "$(SRCROOT)/../engine/apple/gfx/gl",
    "$(SRCROOT)/../engine/apple/gfx/vk",
    "$(SRCROOT)/../engine/apple/front",
    # gpb_esperas.h solo lo incluían sus vecinos de carpeta; sin esta
    # ruta, el primer #include desde gfx/front caía en CI (tanda 36).
    # Nombre único en el árbol: no sombrea a ninguna otra cabecera.
    "$(SRCROOT)/../engine/apple/gpb",
    "$(SRCROOT)/../engine/peanuts/third_party",
    "$(SRCROOT)/../engine/peanuts/third_party/libvpx",
    "$(SRCROOT)/../engine/peanuts/third_party/libvpx/config",
    "$(SRCROOT)/../engine/peanuts/third_party/dav1d",
    "$(SRCROOT)/../engine/peanuts/third_party/dav1d/include",
    "$(SRCROOT)/../engine/peanuts/third_party/dav1d/config",
    "$(SRCROOT)/../engine/peanuts/third_party/dav1d_config",
    "$(SRCROOT)/../engine/peanuts/third_party/mbedtls/include",
    "$(SRCROOT)/../engine/peanuts/third_party/stb",
    "$(SRCROOT)/../engine/peanuts/third_party/stb_vorbis",
    "$(SRCROOT)/../engine/peanuts/third_party/bc_decoder",
    "$(SRCROOT)/../engine/peanuts/third_party/astc",
    "$(SRCROOT)/../engine/peanuts/third_party/vulkan-headers/include",
    "$(SRCROOT)/../engine/apple/third_party/spirv-cross",
    # Packer: Python.h del XCFramework oficial que CI descarga a
    # engine/packer-stage/ (PackerBackend.c lo incluye; sin él la
    # compilación cae en CI, no finge un packer sin Python).
    "$(SRCROOT)/../engine/packer-stage/Python.xcframework/ios-arm64/Python.framework/Headers",
]

# Espejo iOS de HOST_FRAMEWORKS (dm/host/Makefile de nxnative) + los que
# importan las fuentes apple (MetalFX, ImageIO, UniformTypeIdentifiers,
# CoreText en DmGamepad, Network en lan_discovery, AVFAudio, CoreBluetooth
# en pad_switch2_apple.m): sin ellos el enlace final cae con símbolos
# sin definir aunque cada .m compile.
FRAMEWORKS = ["Metal", "MetalFX", "QuartzCore", "CoreAudio", "AudioToolbox",
              "AVFoundation", "AVFAudio", "VideoToolbox", "CoreMedia",
              "CoreVideo", "CoreGraphics", "GameController", "CoreMotion",
              "CoreHaptics", "CoreBluetooth", "CoreText", "ImageIO",
              "UniformTypeIdentifiers", "Network", "UIKit", "Foundation",
              "CoreFoundation", "Security", "WebKit", "UserNotifications",
              "Photos", "SystemConfiguration", "CFNetwork"]


def project_yml(fs):
    lineas = []
    a = lineas.append
    a("# Generado por tools/generar_proyecto_motor.py — no editar a mano.")
    a("# El motor se compila entero en la librería estática PeanutsMotor")
    a("# (núcleo Peanuts 0.2.3 + mitad Apple/Metal de nxnative + terceros)")
    a("# y la app la enlaza con -force_load: los servicios del host se")
    a("# registran por secciones Mach-O (swhle/swforce/swnvn/pnamiibo/")
    a("# pnforce, PLAT_TABLE/HLE_FORCE/NVN) y por constructores, sin que")
    a("# ningún símbolo los referencie; con la extracción normal de un")
    a("# archivo estático el enlazador tiraba esas TU en silencio (18")
    a("# archivos de tabla, ~920 entradas, en el barrido de la tanda 36).")
    a("# Es el espejo de los originales: nxnative mete las fuentes en el")
    a("# target app y Peanuts enlaza libnxhost entera. El dead-strip sí")
    a("# sigue actuando sobre lo cargado: las entradas de tabla llevan")
    a("# __attribute__((used)) (raíz no_dead_strip) y la superficie que")
    a("# Swift busca por dlsym va con raíz -Wl,-u en OTHER_LDFLAGS.")
    a("# La frontera con la app sigue siendo PeanutsMotor.h.")
    a("# Regenerar: python3 tools/generar_proyecto_motor.py")
    a("name: PeanutsIOS")
    a("options:")
    a("  bundleIdPrefix: dev.peanuts")
    a("  deploymentTarget:")
    a('    iOS: "26.0"')
    a("targets:")
    a("  PeanutsMotor:")
    a("    type: library.static")
    a("    platform: iOS")
    a("    sources:")
    for f in fs:
        fl = flags(f)
        if fl:
            a(f"      - path: ../{f}")
            a(f"        compilerFlags: [{', '.join(repr(x) for x in fl)}]")
        else:
            a(f"      - ../{f}")
    a("    settings:")
    a("      base:")
    a("        PRODUCT_NAME: PeanutsMotor")
    a("        HEADER_SEARCH_PATHS: " + " ".join(INCLUDES))
    a("        GCC_C_LANGUAGE_STANDARD: gnu11")
    a("        CLANG_CXX_LANGUAGE_STANDARD: gnu++20")
    a("        CLANG_ENABLE_OBJC_ARC: YES")
    # _DARWIN_C_SOURCE: sin él, _XOPEN_SOURCE=700 esconde extensiones Darwin (O_NOFOLLOW, mkdtemp; CI #11)
    a('        GCC_PREPROCESSOR_DEFINITIONS: _GNU_SOURCE _DARWIN_C_SOURCE _XOPEN_SOURCE=700 DM_NUP_ZSTD DM_NSP_DIRECT PN_AMIIBO NX_COOP_VENDOR=1 PNRT=1 EDEN_DSMOD_BUILD_DEV_TOOLS=0 MBEDTLS_USER_CONFIG_FILE=\\"pn_mbedtls_config.h\\"')
    a("        OTHER_CFLAGS: -Wno-unused-function -Wno-format -fvisibility=hidden -mcpu=apple-m1")  # LSE: el asm del host las usa y la base por defecto no las acepta (dm/ios/project.yml)
    a("        OTHER_CPLUSPLUSFLAGS: -Wno-unused-function -Wno-format -fvisibility=hidden -fvisibility-inlines-hidden -mcpu=apple-m1 -fexperimental-library")  # std::jthread/std::format de rt/mods en libc++ de Apple
    a("        CODE_SIGNING_ALLOWED: NO")
    a("        SDKROOT: iphoneos")   # plataforma Mach-O explícita (tanda 13): sin ella xcodegen/Xcode infieren y un cambio de default cuela macOS/simulator
    a("        ARCHS: arm64")
    a("        SUPPORTED_PLATFORMS: iphoneos")
    a('        IPHONEOS_DEPLOYMENT_TARGET: "26.0"')
    a("  PeanutsIOS:")
    a("    type: application")
    a("    platform: iOS")
    a("    sources:")
    a("      - path: PeanutsIOS")
    # Info.plist/entitlements: si no, Multiple commands produce Info.plist.
    # Licencias y root_keys.toml se excluyen de la carpeta y se listan
    # abajo con buildPhase resources: sin extensión conocida (.toml,
    # LICENSE…) xcodegen no garantiza que entren en el bundle.
    # amiibo_db.tsv igual: la tabla offline de AmiiboBase.swift se
    # lee del bundle por nombre y .tsv no es extensión que
    # xcodegen garantice como recurso.
    # standard.ttf: la fuente compartida del original (Noto Sans OFL,
    # third_party/fonts; GameFonts.java la copia a fonts/standard.ttf y
    # DM_FONT_DIR apunta ahí). Sin ella hle_sdk16 no encuentra ninguna
    # fuente en iOS (sus rutas de sistema son las de Android) y los
    # juegos que piden la compartida leen un registro sin inicializar.
    a("        excludes: [Info.plist, PeanutsIOS.entitlements, LICENSE, NOTICE, LICENSE-MIT-nxnative, root_keys.toml, amiibo_db.tsv, standard.ttf, OFL.txt]")
    for recurso in ("LICENSE", "NOTICE", "LICENSE-MIT-nxnative",
                    "root_keys.toml", "amiibo_db.tsv",
                    "standard.ttf", "OFL.txt"):
        a(f"      - path: PeanutsIOS/{recurso}")
        a("        buildPhase: resources")
    # Packer en dispositivo: tools.zip (herramientas del original +
    # pack_ios.py) y su marca de versión, generados por CI en
    # PeanutsIOS/pack/ antes de xcodegen (como assets/pack del APK).
    # La stdlib de Python y los módulos binarios (capstone/lz4) los
    # mete CI en el .app con install_python/install_site_packages
    # del XCFramework oficial, tras xcodebuild.
    for recurso in ("pack/tools.zip", "pack/version.txt"):
        a(f"      - path: PeanutsIOS/{recurso}")
        a("        buildPhase: resources")
    a("    dependencies:")
    a("      - target: PeanutsMotor")
    # CPython 3.14 oficial (python.org) embebido: el packer corre en
    # proceso como en Android. CI lo descarga a packer-stage/ y
    # afirma Mach-O arm64/minos/símbolos antes de enlazar.
    a("      - framework: ../engine/packer-stage/Python.xcframework")
    a("        embed: true")
    a("        codeSign: false")
    for fw in FRAMEWORKS:
        a(f"      - sdk: {fw}.framework")
    a("      - sdk: libz.tbd")
    a("      - sdk: libsqlite3.tbd")
    a("      - sdk: libresolv.tbd")   # transitivas de std Rust aarch64-apple-ios (tanda 13); Security/SystemConfiguration ya van en FRAMEWORKS
    a("      - sdk: libiconv.tbd")
    a("    settings:")
    a("      base:")
    a("        PRODUCT_BUNDLE_IDENTIFIER: dev.peanuts.ios")
    a("        PRODUCT_NAME: PeanutsIOS")
    # Versión del original fijado (VERSION 0.2.3, release -1); el
    # número de build lo pone CI con el run_number para que cada
    # IPA sea distinguible al actualizar en LiveContainer.
    a('        MARKETING_VERSION: "0.2.3"')
    a('        CURRENT_PROJECT_VERSION: "1"')
    a("        INFOPLIST_FILE: PeanutsIOS/Info.plist")
    # Explícito, no solo el bloque entitlements de xcodegen: la
    # firma ad-hoc de CI lee ese archivo generado y un build firmado
    # local debe pedir lo mismo (Increased Memory Limit).
    a("        CODE_SIGN_ENTITLEMENTS: PeanutsIOS/PeanutsIOS.entitlements")
    a("        CODE_SIGNING_ALLOWED: NO")
    a('        TARGETED_DEVICE_FAMILY: "1,2"')
    a('        SWIFT_VERSION: "5.0"')
    a('        ASSETCATALOG_COMPILER_APPICON_NAME: "AppIcon"')  # PeanutsIOS/Assets.xcassets (tools/generar_icono.py)
    a("        ENABLE_BITCODE: NO")
    a("        SDKROOT: iphoneos")
    a("        ARCHS: arm64")
    a("        SUPPORTED_PLATFORMS: iphoneos")
    a('        IPHONEOS_DEPLOYMENT_TARGET: "26.0"')
    a("        LD_GENERATE_MAP_FILE: YES")   # mapa de enlace como artefacto (tanda 13)
    # Python.framework y libcapstone.dylib viven en Frameworks/:
    # sin rpath explícito el @rpath de su install name no resuelve
    # y dyld mata la app al arrancar (no fiarse del default).
    a('        LD_RUNPATH_SEARCH_PATHS: "@executable_path/Frameworks"')
    # DEC-1 (audit/solucion-total/05-integracion.md §3): símbolos en el
    # binario durante el diagnóstico en dispositivo — el assert de CI
    # busca _pn_motor_sonda (visibilidad oculta: solo vive en la tabla
    # de símbolos, no en la trie de exportación ni en strings) y un
    # .ips de Sebastián se simboliza contra este binario. Hoy ya salía
    # sin strip por el default de XcodeGen/Xcode; se fija aquí para que
    # un cambio de default no lo quite en silencio. Revisitar al
    # entregar «para otros» (strip + dSYM/linkmap archivados).
    a("        DEPLOYMENT_POSTPROCESSING: NO")
    a("        STRIP_INSTALLED_PRODUCT: NO")
    a("        SWIFT_OBJC_BRIDGING_HEADER: PeanutsIOS/PeanutsIOS-Bridging-Header.h")
    a("        HEADER_SEARCH_PATHS: $(SRCROOT)/../engine/puente $(SRCROOT)/../engine/kits/include")
    # -force_load del motor entero (tanda 36, frente enlace): sin él la
    # extracción de archivo tira las TU que solo registran por sección
    # (HLE_FORCE/NVN/DM_REGISTER), los constructores de hle_fdstat/
    # hle_fontll y las TU tapadas por un weak retenido (hle_account tras
    # el front_user_select débil, save_sync_apple tras el débil de
    # save_sync.c, hle_eos/hle_codec_video/hle_misc...). Raíces -Wl,-u:
    # todo lo que Swift busca por dlsym (pnk_*, pn_constructor_*) y la
    # superficie puente/companion sin llamante directo hoy (pn_motor_*,
    # pn_arranque_*, nxhost_*), que el dead-strip se comería pese al
    # force_load. pnk_* además va force_load como antes.
    raices = ["pnk_version", "pnk_caracteristicas", "pnk_verificar",
              "pnk_instalar", "pnk_compilar_perfil", "pnk_diferencia",
              "pnk_desde_carpeta", "pnk_fijar_confianza", "pnk_verificar_feed",
              "pnk_gpu_metal", "pnk_liberar",
              "pn_constructor_encolar", "pn_constructor_estado_json",
              "pn_constructor_responder_permiso_kit", "pn_constructor_cancelar",
              "pn_constructor_registrar_backend", "pn_constructor_capacidades",
              "pn_constructor_vaciar_cola", "pn_constructor_etapa_texto",
              "pn_constructor_progreso", "pn_constructor_cancelado",
              "pn_packer_registrar",
              "pn_motor_version_original", "pn_motor_version_puente",
              "pn_motor_estado", "pn_motor_estado_texto", "pn_motor_construir",
              "pn_motor_lanzar", "pn_motor_parar", "pn_motor_aplicar_env",
              "pn_motor_registro", "pn_motor_sonda",
              "pn_arranque_preparar", "pn_arranque_estado",
              "pn_arranque_estado_texto", "pn_arranque_mensaje",
              "pn_arranque_codigo_salida", "pn_arranque_vista_raiz",
              "pn_arranque_evento_foco", "pn_arranque_nota",
              "pn_arranque_hz_pantalla", "pn_arranque_parar",
              "nxhost_peanuts_snapshot", "nxhost_peanuts_frame_size",
              "nxhost_peanuts_frame", "nxhost_peanuts_frame_again",
              "nxhost_peanuts_touch", "nxhost_peanuts_panel",
              "nxhost_peanuts_present", "nxhost_peanuts_rt_state",
              "nxhost_peanuts_haptic", "nxhost_peanuts_local_room",
              "nxhost_peanuts_local_kick", "nxhost_peanuts_local_hosts",
              "nxhost_peanuts_amiibo_place", "nxhost_peanuts_amiibo_remove",
              "nxhost_peanuts_amiibo_status", "nxhost_peanuts_amiibo_wait_lib",
              "nxhost_drs_set", "nxhost_exec_program_callback",
              "nxhost_graphics_mode_set",
              # Solo lo busca Swift por dlsym (trucos en vivo): sin raíz
              # el dead-strip se lo comía pese al force_load y el panel
              # decía siempre «desde el próximo arranque» (pasada 73).
              "nxhost_cheat_set"]
    # Débiles sin definición en el árbol (tanda 40, CI #110):
    # weak_import SOLO no basta en Mach-O cuando el símbolo no está
    # en ninguna librería enlazada: con two-level namespace ld64 no
    # sabe de qué dylib vendría y -undefined error (default) tumba
    # el enlace igual que una referencia fuerte. weak_import cubre
    # «la dylib enlazada no trae el símbolo en esta versión del
    # sistema» (bind débil -> NULL), no «nadie lo define». El par
    # exacto es -Wl,-U,_simbolo: dynamic lookup por símbolo (sin
    # abrir -undefined dynamic_lookup a todo), y con el bind débil
    # de weak_import dyld lo deja a NULL si no aparece en ninguna
    # imagen cargada; los llamantes ya comprueban NULL. Si la pieza
    # se enlaza de verdad (NativeAOT estático, CPython XCFramework,
    # host con overlay/fps/pso), la definición gana y -U sobra sin
    # estorbar. nximport_keys no va: está definido (import/nx_nca.c).
    debiles = ["dmsh_xlate_main", "Py_InitializeFromConfig",
               "nxhost_fps", "nxhost_overlay_set", "nxhost_overlay_state",
               "vka_pso_watch", "vka_pso_watch_learn",
               # shim_readback.cpp (companion): escapó al barrido de las
               # tandas 39/40 por su forma extern "C" de C++ (pasada 73).
               "vka_rb_available", "vka_rb_submit"]
    # Packer: traductor C# NativeAOT estático (job dmsh-xlate-ios,
    # artefacto consumido por needs) con su bootstrapper y soporte
    # del runtime pack, y helpers C del original (zbic/cra/rwspin)
    # compilados por CI desde las fuentes fijadas. force_load: nadie
    # referencia dmsh_xlate_main salvo el símbolo débil del
    # constructor y ctypes desde Python, y el constructor del
    # runtime NativeAOT tiene que entrar sí o sí. Los símbolos que
    # Python busca por ctypes sobre el binario principal
    # (PN_BINARIO_APP) van exportados.
    packer_ld = ("-force_load $(SRCROOT)/../engine/packer-stage/dmsh/dmsh_xlate.a "
                 "$(SRCROOT)/../engine/packer-stage/dmsh/bootstrapper.o "
                 "-force_load $(SRCROOT)/../engine/packer-stage/dmsh/libdmsh_runtime_support.a "
                 "-force_load $(SRCROOT)/../engine/packer-stage/libpn_helpers.a "
                 "-Wl,-exported_symbol,_dmsh_xlate_main "
                 "-Wl,-exported_symbol,_zbic_decompress "
                 "-Wl,-exported_symbol,_zbic_error_name "
                 "-Wl,-exported_symbol,_cra_unscramble "
                 "-Wl,-exported_symbol,_rws_source "
                 "-Wl,-exported_symbol,_rws_new "
                 "-Wl,-exported_symbol,_rws_free "
                 "-Wl,-exported_symbol,_rws_heads "
                 "-Wl,-exported_symbol,_rws_asked "
                 "-Wl,-exported_symbol,_rws_word")
    assert len(raices) == len(set(raices)), "raíz -u duplicada"
    assert len(debiles) == len(set(debiles)), "débil -U duplicado"
    assert not set(raices) & set(debiles), "símbolo raíz y débil a la vez"
    a("        OTHER_LDFLAGS: -lc++ -force_load $(BUILT_PRODUCTS_DIR)/libPeanutsMotor.a -force_load $(SRCROOT)/../engine/kits/target/aarch64-apple-ios/release/libpeanuts_kits.a "
      + packer_ld + " "
      + " ".join(f"-Wl,-u,_{s}" for s in raices)
      + " " + " ".join(f"-Wl,-U,_{s}" for s in debiles))
    a("    entitlements:")
    a("      path: PeanutsIOS/PeanutsIOS.entitlements")
    a("      properties:")
    a("        com.apple.developer.kernel.increased-memory-limit: true")
    return "\n".join(lineas) + "\n"


def manifiesto(fs):
    lineas = ["# Fuentes del target PeanutsMotor (generado por tools/generar_proyecto_motor.py)",
              f"# {len(fs)} archivos. Exclusiones con motivo:"]
    for e, m in EXCLUIR:
        lineas.append(f"#   {e} — {m}")
    lineas += fs
    return "\n".join(lineas) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--check", action="store_true",
                    help="no escribe; sale 1 si caducó")
    args = ap.parse_args()
    fs = fuentes()
    salidas = {"ios/project.yml": project_yml(fs),
               "engine/manifests/fuentes-motor.txt": manifiesto(fs)}
    if args.check:
        mal = [p for p, c in salidas.items()
               if not os.path.exists(p)
               or open(p, encoding="utf-8").read() != c]
        if mal:
            print("caducado:", ", ".join(mal),
                  "— regenera con tools/generar_proyecto_motor.py")
            return 1
        print(f"al día: {len(fs)} fuentes")
        return 0
    for p, c in salidas.items():
        with open(p + ".tmp", "w", encoding="utf-8", newline="\n") as fh:
            fh.write(c)
        os.replace(p + ".tmp", p)
        print("escrito", p)
    print(len(fs), "fuentes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
