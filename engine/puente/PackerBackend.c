// Backend del packer en dispositivo (ver PackerBackend.h).
//
// Piezas, todas del original o espejo suyo:
// - CPython 3.14 embebido (XCFramework oficial de python.org, enlazado
//   por CI): el runner es el de packer/android/dm_pack.c (runpy, sin
//   fork/exec, argv/env/cwd restaurados, módulos de herramientas
//   fuera tras cada corrida, interrupción por excepción asíncrona).
// - tools.zip + python.zip en Resources/pack/ del bundle (como
//   assets/pack/ del APK), desempaquetados al primer uso a
//   Application Support con version.txt como marca (PackNative).
// - importar: nximport C (claves, fuentes, directo NSP/XCI o .nup).
// - El resto: scripts/pack_ios.py de tools.zip (gemelo iOS de
//   pack_android.py --in-process, --target apple).
//
// Sin Python.h en el árbol: CI pone las cabeceras del XCFramework en
// HEADER_SEARCH_PATHS y afirma que existen; en Linux se compila
// contra el Python del sistema para probar la sintaxis y el runner.

#include "PackerBackend.h"

#include <dirent.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <limits.h>
#include <unistd.h>
#include <zlib.h>

#if defined(__APPLE__)
#include <mach-o/dyld.h>
#define PN_DEBIL __attribute__((weak_import))
#else
#define PN_DEBIL __attribute__((weak))
#endif

#if __has_include(<Python.h>)
#include <Python.h>
#define PN_CON_PYTHON 1
#else
#define PN_CON_PYTHON 0
#endif

// Fallo de etapa con motivo en `error` (el enum de resultado no
// tiene un genérico: cualquier código != OK/ESPERANDO para el build).
#define PN_FALLO_ETAPA ((pn_constructor_resultado_t)-5)

// Importador del original (engine/peanuts/peanuts/import/nximport.h;
// débil para poder compilar/probar este archivo suelto en Linux).
typedef struct {
    char title_id[17], app_id[17];
    int kind;
    unsigned version;
    char name[256], publisher[256];
    unsigned long long size, unpack, check;
    unsigned programs;
} pn_nx_info;
extern int nximport_keys(const char *) PN_DEBIL;
extern int nximport_probe(const char *, pn_nx_info *, int, int *) PN_DEBIL;
extern int nximport_write_nup(const char *, const char **, int, const char *,
                              void (*)(void *, const char *, long long, long long),
                              void *) PN_DEBIL;
extern int nximport_extract_exefs(const char *, const char **, int, const char *,
                                  void (*)(void *, const char *, long long, long long),
                                  void *) PN_DEBIL;
extern int nximport_firmware_fonts(const char *, const char *) PN_DEBIL;
extern int nximport_verify_nup(const char *,
                               int (*)(void *, const char *, unsigned long long,
                                       unsigned long long, int),
                               void *) PN_DEBIL;
extern void nximport_cancel(int) PN_DEBIL;
extern const char *nximport_last_error(void) PN_DEBIL;
extern int dmsh_xlate_main(int, char **, const char *) PN_DEBIL;

// ------------------------------------------------------------ utilidades

static void poner_error(char *error, size_t capacidad, const char *texto) {
    if (error && capacidad > 0)
        snprintf(error, capacidad, "%s", texto ? texto : "");
}

static int existe(const char *ruta) {
    struct stat st;
    return ruta && stat(ruta, &st) == 0;
}

static int es_directorio(const char *ruta) {
    struct stat st;
    return ruta && stat(ruta, &st) == 0 && S_ISDIR(st.st_mode);
}

static int crear_directorios(const char *ruta) {
    char tmp[2048];
    if (!ruta || strlen(ruta) >= sizeof tmp) return -1;
    snprintf(tmp, sizeof tmp, "%s", ruta);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            mkdir(tmp, 0755);
            *p = '/';
        }
    }
    return mkdir(tmp, 0755) == 0 || es_directorio(tmp) ? 0 : -1;
}

static void directorio_padre(const char *ruta, char *salida, size_t capacidad) {
    snprintf(salida, capacidad, "%s", ruta);
    char *barra = strrchr(salida, '/');
    if (barra) *barra = '\0';
}

static int leer_archivo(const char *ruta, char *salida, size_t capacidad) {
    FILE *f = fopen(ruta, "rb");
    if (!f) return -1;
    size_t n = fread(salida, 1, capacidad - 1, f);
    fclose(f);
    salida[n] = '\0';
    return 0;
}

static int escribir_archivo(const char *ruta, const char *texto) {
    // Atómico (.parcial + rename): importado.tsv/version.txt a
    // medias tras un corte se leían como buenos en el siguiente build.
    char padre[2048], parcial[4096];
    directorio_padre(ruta, padre, sizeof padre);
    crear_directorios(padre);
    if (snprintf(parcial, sizeof parcial, "%s.parcial", ruta) >= (int)sizeof parcial)
        return -1;
    FILE *f = fopen(parcial, "wb");
    if (!f) return -1;
    int ok = fputs(texto, f) >= 0 && fclose(f) == 0;
    if (!ok || rename(parcial, ruta) != 0) { remove(parcial); return -1; }
    return 0;
}

// Ruta del ejecutable de la app (el .app en iOS; para Resources/pack
// y para PN_BINARIO_APP, sobre el que ctypes resuelve los helpers C
// enlazados estáticos: zbic, cra, rwspin, dmsh_xlate_main).
static void ruta_ejecutable(char *salida, size_t capacidad) {
#if defined(__APPLE__)
    uint32_t n = (uint32_t)capacidad;
    if (_NSGetExecutablePath(salida, &n) != 0)
        snprintf(salida, capacidad, "%s", "");
#else
    ssize_t n = readlink("/proc/self/exe", salida, capacidad - 1);
    if (n < 0) snprintf(salida, capacidad, "%s", "");
    else salida[n] = '\0';
#endif
}

// ------------------------------------------------- desempaquetar zips
// Lector ZIP mínimo (stored + deflate, sin ZIP64: tools.zip y
// python.zip los hacemos nosotros en CI y caben de sobra). Rutas
// inseguras (absolutas o con ..) = rechazo, como el kit.

static uint16_t u16(const unsigned char *p) { return p[0] | (p[1] << 8); }
static uint32_t u32(const unsigned char *p) {
    return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int inflar(const unsigned char *entrada, size_t n_entrada,
                  const char *destino, size_t esperado, uint32_t crc_esperado) {
    FILE *f = fopen(destino, "wb");
    if (!f) return -1;
    z_stream zs;
    memset(&zs, 0, sizeof zs);
    if (inflateInit2(&zs, -15) != Z_OK) { fclose(f); return -1; }
    zs.next_in = (Bytef *)entrada;
    zs.avail_in = (uInt)n_entrada;
    unsigned char buffer[65536];
    size_t total = 0;
    uLong crc = crc32(0L, Z_NULL, 0);
    int rc;
    do {
        zs.next_out = buffer;
        zs.avail_out = sizeof buffer;
        rc = inflate(&zs, 0);
        size_t hecho = sizeof buffer - zs.avail_out;
        if (hecho) crc = crc32(crc, buffer, (uInt)hecho);
        if (hecho && fwrite(buffer, 1, hecho, f) != hecho) rc = Z_DATA_ERROR;
        total += hecho;
        if (total > esperado) rc = Z_DATA_ERROR;   // bomba: parar ya
    } while (rc == Z_OK);
    inflateEnd(&zs);
    int cierre = fclose(f);
    // Sin CRC, un tools.zip corrupto desempaquetaba un .py torcido
    // y version.txt lo daba por bueno para siempre.
    return (rc == Z_STREAM_END && total == esperado &&
            (uint32_t)crc == crc_esperado && cierre == 0) ? 0 : -1;
}

static int desempaquetar_zip(const char *zip, const char *destino) {
    FILE *f = fopen(zip, "rb");
    if (!f) return -1;
    fseek(f, 0, SEEK_END);
    long tamano = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (tamano < 22) { fclose(f); return -1; }
    unsigned char *datos = malloc((size_t)tamano);
    if (!datos || fread(datos, 1, (size_t)tamano, f) != (size_t)tamano) {
        free(datos); fclose(f); return -1;
    }
    fclose(f);
    int resultado = -1;
    // Directorio central al final (EOCD), con su comentario exacto:
    // una firma dentro del comentario no es el EOCD.
    long eocd = -1;
    for (long i = tamano - 22; i >= 0 && i >= tamano - 22 - 65536; i--) {
        if (u32(datos + i) == 0x06054b50 &&
            i + 22 + u16(datos + i + 20) == tamano) { eocd = i; break; }
    }
    if (eocd < 0) goto fin;
    uint32_t entradas = u16(datos + eocd + 10);
    uint64_t offset = u32(datos + eocd + 16);
    if (entradas > 20000) goto fin;
    resultado = 0;
    uint64_t total_crudo = 0;
    // Duplicados (también de caso: APFS) sin pisarse en silencio.
    char (*vistos)[1024] = calloc(entradas ? entradas : 1, sizeof *vistos);
    if (!vistos) goto fin;
    for (uint32_t i = 0; i < entradas && resultado == 0; i++) {
        if (offset + 46 > (uint64_t)tamano) { resultado = -1; break; }
        const unsigned char *cd = datos + offset;
        if (u32(cd) != 0x02014b50) { resultado = -1; break; }
        uint16_t metodo = u16(cd + 10);
        uint32_t crc = u32(cd + 16);
        uint32_t comprimido = u32(cd + 20), crudo = u32(cd + 24);
        uint16_t n_nombre = u16(cd + 28), n_extra = u16(cd + 30),
                 n_comentario = u16(cd + 32);
        uint32_t atributos = u32(cd + 38);
        uint64_t local = u32(cd + 42);
        char nombre[1024];
        if (n_nombre == 0 || n_nombre >= sizeof nombre ||
            offset + 46 + n_nombre > (uint64_t)tamano) {
            resultado = -1; break;
        }
        memcpy(nombre, cd + 46, n_nombre);
        nombre[n_nombre] = '\0';
        offset += 46 + n_nombre + n_extra + n_comentario;
        // Ruta insegura = rechazo, no salto silencioso: un zip del
        // bundle así no es el nuestro. Symlink/dispositivo igual.
        uint32_t tipo = (atributos >> 16) & 0170000;
        if (nombre[0] == '/' || strchr(nombre, '\\') ||
            strstr(nombre, "../") || !strcmp(nombre, "..") ||
            strstr(nombre, "//") || strstr(nombre, "/./") ||
            (n_nombre >= 3 && !strcmp(nombre + n_nombre - 3, "/..")) ||
            strlen(nombre) != n_nombre ||
            (tipo && tipo != 0100000 && tipo != 0040000)) {
            resultado = -1; break;
        }
        for (uint32_t j = 0; j < i; j++) {
            if (!strcasecmp(vistos[j], nombre)) { resultado = -1; break; }
        }
        if (resultado != 0) break;
        snprintf(vistos[i], sizeof vistos[i], "%s", nombre);
        total_crudo += crudo;
        if (total_crudo > (1ull << 30)) { resultado = -1; break; }
        char salida[2048];
        if (snprintf(salida, sizeof salida, "%s/%s", destino, nombre)
                >= (int)sizeof salida) { resultado = -1; break; }
        if (nombre[n_nombre - 1] == '/') {
            if (crear_directorios(salida) != 0) resultado = -1;
            continue;
        }
        char padre[2048];
        directorio_padre(salida, padre, sizeof padre);
        if (crear_directorios(padre) != 0) { resultado = -1; break; }
        if (local + 30 > (uint64_t)tamano ||
            u32(datos + local) != 0x04034b50) { resultado = -1; break; }
        uint16_t n_local = u16(datos + local + 26);
        uint64_t datos_off = local + 30 + n_local + u16(datos + local + 28);
        // El nombre local tiene que ser el del directorio central:
        // si no, los datos leídos no son los de esta entrada.
        if (n_local != n_nombre || datos_off > (uint64_t)tamano ||
            memcmp(datos + local + 30, nombre, n_nombre) != 0 ||
            datos_off + comprimido > (uint64_t)tamano) {
            resultado = -1; break;
        }
        if (metodo == 0) {
            if (comprimido != crudo ||
                (uint32_t)crc32(crc32(0L, Z_NULL, 0), datos + datos_off,
                                crudo) != crc) { resultado = -1; break; }
            FILE *o = fopen(salida, "wb");
            if (!o || fwrite(datos + datos_off, 1, crudo, o) != crudo ||
                fclose(o) != 0)
                resultado = -1;
        } else if (metodo == 8) {
            if (inflar(datos + datos_off, comprimido, salida, crudo, crc) != 0)
                resultado = -1;
        } else {
            resultado = -1;
        }
    }
    free(vistos);
fin:
    free(datos);
    return resultado;
}

// ------------------------------------------------------- Python embebido

#if PN_CON_PYTHON
// Runner espejo de dm_pack.c (ver cabecera del archivo).
static const char RUNNER[] =
"import os, runpy, signal, subprocess, sys, traceback\n"
"# Sin fork/exec/subprocesos en dispositivo (LiveContainer: el proceso es la app, con CPython y NativeAOT dentro; un fork con hilos de los dos runtimes es corrupción). El runner del original solo tapaba fork/execv/execve; subprocess/posix_spawn/system/popen quedaban abiertos y pa.commit() (git) los usaba.\n"
"_signal, _execs = signal.signal, {k: getattr(os, k) for k in ('fork', 'forkpty', 'execv', 'execve', 'execl', 'execle', 'execlp', 'execvp', 'execvpe', 'posix_spawn', 'posix_spawnp', 'system', 'popen') if hasattr(os, k)}\n"
"_popen = subprocess.Popen\n"
"def _no_signal(s, h):\n"
"    return signal.getsignal(s)\n"
"def _no_exec(*a, **k):\n"
"    raise OSError('sin fork ni exec en el packer (en proceso, como el original)')\n"
"def run(tool, args, env, log):\n"
"    saved = (sys.argv, list(sys.path), dict(os.environ), set(sys.modules), sys.stdout, sys.stderr, os.getcwd())\n"
"    f = open(log, 'a', buffering=1, encoding='utf-8', errors='backslashreplace') if log else None\n"
"    signal.signal = _no_signal\n"
"    for k in _execs: setattr(os, k, _no_exec)\n"
"    subprocess.Popen = _no_exec\n"
"    if f: sys.stdout = sys.stderr = f\n"
"    code = 0\n"
"    try:\n"
"        for kv in env or ():\n"
"            k, _, v = kv.partition('='); os.environ[k] = v\n"
"        sys.argv = [tool] + list(args)\n"
"        sys.path.insert(0, os.path.dirname(os.path.abspath(tool)))\n"
"        runpy.run_path(tool, run_name='__main__')\n"
"    except SystemExit as e:\n"
"        c = e.code\n"
"        if c is None: code = 0\n"
"        elif isinstance(c, int): code = c\n"
"        else:\n"
"            c = str(c); print(c if c.startswith('[RED] ') else '[RED] ' + c, file=sys.stderr); code = 1\n"
"    except KeyboardInterrupt:\n"
"        print('[packer] interrumpido', file=sys.stderr); code = 130\n"
"    except BaseException as e:\n"
"        code = 1\n"
"        try: traceback.print_exc()\n"
"        except BaseException: pass\n"
"        msg = (str(e).strip().splitlines() or [''])[0]\n"
"        print(f'[RED] {type(e).__name__}: {msg}', file=sys.stderr)\n"
"    finally:\n"
"        try: sys.stdout.flush(); sys.stderr.flush()\n"
"        except Exception: pass\n"
"        argv, path, environ, mods, out, err, cwd = saved\n"
"        sys.argv, sys.path[:], sys.stdout, sys.stderr = argv, path, out, err\n"
"        signal.signal = _signal\n"
"        subprocess.Popen = _popen\n"
"        for k, v in _execs.items(): setattr(os, k, v)\n"
"        for k in set(os.environ) - set(environ): del os.environ[k]\n"
"        for k, v in environ.items():\n"
"            if os.environ.get(k) != v: os.environ[k] = v\n"
"        os.chdir(cwd)\n"
"        base = os.path.realpath(sys.prefix) + os.sep\n"
"        for m in set(sys.modules) - mods:\n"
"            fn = getattr(sys.modules.get(m), '__file__', None) or ''\n"
"            if not os.path.realpath(fn).startswith(base): sys.modules.pop(m, None)\n"
"        if f: f.close()\n"
"    return code\n";

static pthread_mutex_t g_py_lock = PTHREAD_MUTEX_INITIALIZER;
// Cerrojo corto solo para hilo/interrumpido: el vigilante no puede
// tomar g_py_lock (lo tiene la corrida entera), pero sin nada la
// interrupción podía caer entre el fin de una etapa y el principio
// de la siguiente y matar la siguiente, o a un hilo que reutilizó
// el identificador.
static pthread_mutex_t g_py_estado_lock = PTHREAD_MUTEX_INITIALIZER;
static atomic_int g_py_arrancado;
static atomic_int g_py_fallado;
static PyObject *g_runner;
static atomic_ulong g_py_hilo;
static atomic_int g_py_interrumpido;

static int python_arrancar(const char *home, char *error, size_t capacidad) {
    pthread_mutex_lock(&g_py_lock);
    if (atomic_load(&g_py_arrancado)) { pthread_mutex_unlock(&g_py_lock); return 0; }
    if (atomic_load(&g_py_fallado)) {
        // Reintentar Py_InitializeFromConfig tras un fallo parcial
        // es comportamiento indefinido: se dice y no se toca más.
        poner_error(error, capacidad,
                    "El Python embebido no arrancó en esta sesión; "
                    "cierra y vuelve a abrir la app.");
        pthread_mutex_unlock(&g_py_lock);
        return -1;
    }
    if (!&Py_InitializeFromConfig) {
        poner_error(error, capacidad,
                    "El Python embebido no está enlazado en esta compilación, "
                    "así que no se ha construido nada.");
        pthread_mutex_unlock(&g_py_lock);
        return -1;
    }
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.install_signal_handlers = 0;
    config.site_import = 1;   // site-packages: capstone y lz4
    config.write_bytecode = 0;
    config.buffered_stdio = 0;
    PyStatus estado = PyConfig_SetBytesString(&config, &config.home, home);
    if (!PyStatus_Exception(estado))
        estado = PyConfig_SetBytesString(&config, &config.program_name, "python3");
    if (!PyStatus_Exception(estado))
        estado = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(estado)) {
        char texto[512];
        snprintf(texto, sizeof texto, "Python no arrancó (home %s): %s",
                 home, estado.err_msg ? estado.err_msg : "?");
        poner_error(error, capacidad, texto);
        atomic_store(&g_py_fallado, 1);
        pthread_mutex_unlock(&g_py_lock);
        return -1;
    }
    PyObject *modulo = PyImport_AddModule("_pn_pack");
    PyObject *dict = modulo ? PyModule_GetDict(modulo) : NULL;
    PyObject *r = dict ? PyRun_String(RUNNER, Py_file_input, dict, dict) : NULL;
    g_runner = r ? PyDict_GetItemString(dict, "run") : NULL;
    Py_XINCREF(g_runner);
    Py_XDECREF(r);
    if (!g_runner) {
        PyErr_Print();
        poner_error(error, capacidad, "Python arrancó pero el runner del packer no.");
        atomic_store(&g_py_fallado, 1);
        PyEval_SaveThread();
        pthread_mutex_unlock(&g_py_lock);
        return -1;
    }
    PyEval_SaveThread();
    atomic_store(&g_py_arrancado, 1);
    pthread_mutex_unlock(&g_py_lock);
    return 0;
}

static void python_interrumpir(void) {
    // Sin g_py_lock: python_correr lo tiene durante toda la corrida
    // y el vigilante se quedaba esperando el cerrojo hasta que la
    // etapa terminaba sola — cancelar no cancelaba nada y tampoco
    // llegaba el nximport_cancel de después. La señal va por
    // excepción asíncrona al hilo del packer (install_signal_handlers
    // =0: las señales del proceso son de la app/NativeAOT, no de
    // Python); si ese hilo está en una llamada nativa (traductor,
    // importador, capstone) llega al volver a bytecode, por eso el
    // vigilante también llama nximport_cancel.
    if (!atomic_load(&g_py_arrancado)) return;
    pthread_mutex_lock(&g_py_estado_lock);
    unsigned long hilo = atomic_load(&g_py_hilo);
    if (hilo) {
        PyGILState_STATE gil = PyGILState_Ensure();
        PyThreadState_SetAsyncExc(hilo, PyExc_KeyboardInterrupt);
        atomic_store(&g_py_interrumpido, 1);
        PyGILState_Release(gil);
    }
    pthread_mutex_unlock(&g_py_estado_lock);
}

// Corre una herramienta .py en proceso. Devuelve su código de salida.
static int python_correr(const char *herramienta, int argc, char **argv,
                         const char *const *env, const char *log) {
    pthread_mutex_lock(&g_py_lock);
    if (!atomic_load(&g_py_arrancado)) { pthread_mutex_unlock(&g_py_lock); return -1; }
    PyGILState_STATE gil = PyGILState_Ensure();
    pthread_mutex_lock(&g_py_estado_lock);
    atomic_store(&g_py_hilo, PyThread_get_thread_ident());
    atomic_store(&g_py_interrumpido, 0);
    pthread_mutex_unlock(&g_py_estado_lock);
    PyObject *args = PyList_New(0), *envl = PyList_New(0);
    int lista_ok = args && envl;
    for (int i = 0; lista_ok && i < argc; i++) {
        PyObject *s = PyUnicode_DecodeFSDefault(argv[i]);
        if (!s || PyList_Append(args, s) != 0) lista_ok = 0;
        Py_XDECREF(s);
    }
    for (const char *const *e = env; lista_ok && e && *e; e++) {
        PyObject *s = PyUnicode_DecodeFSDefault(*e);
        if (!s || PyList_Append(envl, s) != 0) lista_ok = 0;
        Py_XDECREF(s);
    }
    if (!lista_ok) {
        PyErr_Clear();
        Py_XDECREF(args);
        Py_XDECREF(envl);
        pthread_mutex_lock(&g_py_estado_lock);
        atomic_store(&g_py_hilo, 0);
        pthread_mutex_unlock(&g_py_estado_lock);
        PyGILState_Release(gil);
        pthread_mutex_unlock(&g_py_lock);
        return -1;
    }
    PyObject *r = PyObject_CallFunction(g_runner, "(sOOz)", herramienta,
                                        args, envl, log);
    int codigo = 1;
    if (r) {
        long valor = PyLong_AsLong(r);
        if (valor == -1 && PyErr_Occurred()) { PyErr_Clear(); codigo = 1; }
        else codigo = (int)valor;
        Py_DECREF(r);
    } else PyErr_Print();
    pthread_mutex_lock(&g_py_estado_lock);
    if (atomic_load(&g_py_interrumpido)) {
        PyThreadState_SetAsyncExc(atomic_load(&g_py_hilo), NULL);
        if (codigo != 0) codigo = 130;
    }
    atomic_store(&g_py_hilo, 0);
    atomic_store(&g_py_interrumpido, 0);
    pthread_mutex_unlock(&g_py_estado_lock);
    if (PyErr_Occurred()) PyErr_Clear();
    Py_DECREF(args);
    Py_DECREF(envl);
    PyGILState_Release(gil);
    pthread_mutex_unlock(&g_py_lock);
    return codigo;
}
#endif /* PN_CON_PYTHON */

// ------------------------------------------- preparación de herramientas

static int borrar_directorio(const char *ruta);

typedef struct {
    char base[2048];        // .../peanuts/packer (desempaquetado)
    char herramientas[2048]; // base/tools
    char python_home[2048];  // base/python
    char ejecutable[2048];
} preparacion_t;

static int preparar(const pn_constructor_peticion_t *peticion,
                    preparacion_t *prep, char *error, size_t capacidad) {
    // trabajo = Application Support/peanuts/trabajo/<title>
    char trabajo_padre[2048], peanuts[2048];
    directorio_padre(peticion->directorio_trabajo, trabajo_padre,
                     sizeof trabajo_padre);
    directorio_padre(trabajo_padre, peanuts, sizeof peanuts);
    snprintf(prep->base, sizeof prep->base, "%s/packer", peanuts);
    snprintf(prep->herramientas, sizeof prep->herramientas, "%s/tools", prep->base);
    snprintf(prep->python_home, sizeof prep->python_home, "%s/python", prep->base);
    ruta_ejecutable(prep->ejecutable, sizeof prep->ejecutable);

    char bundle[2048], version_bundle[64] = "", version_puesta[64] = "";
    directorio_padre(prep->ejecutable, bundle, sizeof bundle);
    char ruta[4096];
    snprintf(ruta, sizeof ruta, "%s/pack/version.txt", bundle);
    leer_archivo(ruta, version_bundle, sizeof version_bundle);
    snprintf(ruta, sizeof ruta, "%s/version.txt", prep->base);
    leer_archivo(ruta, version_puesta, sizeof version_puesta);
    // La stdlib vive en el bundle (python/, puesta por
    // install_python del XCFramework oficial: los módulos binarios
    // van como frameworks en Frameworks/, la única forma que iOS
    // carga sin pelear con la firma). python.zip desempaquetado es
    // solo el respaldo de las pruebas en ordenador.
    char python_bundle[4096], os_py[4096];
    snprintf(python_bundle, sizeof python_bundle, "%s/python", bundle);
    snprintf(os_py, sizeof os_py, "%s/lib/python3.14/os.py", python_bundle);
    int python_en_bundle = existe(os_py);
    if (python_en_bundle)
        snprintf(prep->python_home, sizeof prep->python_home, "%s", python_bundle);
    char pack_ios[4096];
    snprintf(pack_ios, sizeof pack_ios, "%s/scripts/pack_ios.py",
             prep->herramientas);
    int al_dia = version_bundle[0] &&
                 !strcmp(version_bundle, version_puesta) &&
                 existe(pack_ios) &&
                 existe(prep->python_home);
    if (!al_dia) {
        char tools_zip[4096], python_zip[4096];
        snprintf(tools_zip, sizeof tools_zip, "%s/pack/tools.zip", bundle);
        snprintf(python_zip, sizeof python_zip, "%s/pack/python.zip", bundle);
        if (!existe(tools_zip) || (!python_en_bundle && !existe(python_zip))) {
            poner_error(error, capacidad,
                        "Esta compilación no trae las herramientas del packer "
                        "(pack/tools.zip y la stdlib python/ en el bundle), así "
                        "que no se ha construido nada.");
            return -1;
        }
        if (!version_bundle[0]) {
            poner_error(error, capacidad,
                        "Esta compilación no trae pack/version.txt, así "
                        "que no se ha construido nada.");
            return -1;
        }
        // A staging y cambio al final: desempaquetar sobre lo
        // anterior dejaba .py que la versión nueva ya no trae
        // (stale) y un corte a mitad mezclaba dos versiones.
        char tools_nuevo[4096], python_nuevo[4096];
        snprintf(tools_nuevo, sizeof tools_nuevo, "%s.nuevo", prep->herramientas);
        snprintf(python_nuevo, sizeof python_nuevo, "%s.nuevo", prep->python_home);
        borrar_directorio(tools_nuevo);
        crear_directorios(tools_nuevo);
        if (!python_en_bundle) {
            borrar_directorio(python_nuevo);
            crear_directorios(python_nuevo);
        }
        if (desempaquetar_zip(tools_zip, tools_nuevo) != 0 ||
            (!python_en_bundle &&
             desempaquetar_zip(python_zip, python_nuevo) != 0)) {
            borrar_directorio(tools_nuevo);
            if (!python_en_bundle) borrar_directorio(python_nuevo);
            poner_error(error, capacidad,
                        "No se pudieron desempaquetar las herramientas del "
                        "packer en el iPhone (espacio o zip dañado).");
            return -1;
        }
        borrar_directorio(prep->herramientas);
        if (rename(tools_nuevo, prep->herramientas) != 0 ||
            (!python_en_bundle &&
             (borrar_directorio(prep->python_home),
              rename(python_nuevo, prep->python_home) != 0))) {
            poner_error(error, capacidad,
                        "No se pudieron poner las herramientas del "
                        "packer en el iPhone (espacio).");
            return -1;
        }
        snprintf(ruta, sizeof ruta, "%s/version.txt", prep->base);
        if (escribir_archivo(ruta, version_bundle) != 0) {
            poner_error(error, capacidad,
                        "No se pudo guardar la marca de versión del packer.");
            return -1;
        }
    }
    return 0;
}

// Vigilante del log: pasa las líneas «progress h t texto» de
// pack_ios.py al progreso de la etapa y corta Python si cancelan.
typedef struct {
    const char *log;
    pn_constructor_contexto_t *ctx;
    volatile int parar;
} vigilante_t;

static void *vigilar(void *arg) {
    vigilante_t *v = arg;
    long leido = 0;
    while (!v->parar) {
        if (pn_constructor_cancelado(v->ctx)) {
#if PN_CON_PYTHON
            python_interrumpir();
#endif
            if (&nximport_cancel) nximport_cancel(1);
            break;
        }
        FILE *f = fopen(v->log, "rb");
        if (f) {
            fseek(f, leido, SEEK_SET);
            char linea[1024];
            while (fgets(linea, sizeof linea, f)) {
                // Solo líneas completas: una parcial al final del
                // archivo se relee entera en la siguiente vuelta,
                // no se consume su primera mitad.
                size_t n = strlen(linea);
                if (!n || linea[n - 1] != '\n') break;
                leido = ftell(f);
                long long hechos, total;
                char texto[512];
                if (sscanf(linea, "progress %lld %lld %511[^\n]",
                           &hechos, &total, texto) == 3)
                    pn_constructor_progreso(v->ctx, hechos, total, texto);
            }
            fclose(f);
        }
        usleep(200 * 1000);
    }
    return NULL;
}

static void ultimo_red(const char *log, char *error, size_t capacidad) {
    FILE *f = fopen(log, "rb");
    if (!f) return;
    char linea[1024], ultimo[1024] = "";
    while (fgets(linea, sizeof linea, f)) {
        char *red = strstr(linea, "[RED] ");
        if (red) snprintf(ultimo, sizeof ultimo, "%s", red + 6);
    }
    fclose(f);
    size_t n = strlen(ultimo);
    while (n && (ultimo[n - 1] == '\n' || ultimo[n - 1] == '\r'))
        ultimo[--n] = '\0';
    if (ultimo[0]) poner_error(error, capacidad, ultimo);
}

// Etapa Python genérica: pack_ios.py <etapa> con la petición entera.
static pn_constructor_resultado_t etapa_python(
        const char *etapa, const pn_constructor_peticion_t *peticion,
        pn_constructor_contexto_t *ctx, char *error, size_t capacidad) {
#if !PN_CON_PYTHON
    (void)etapa; (void)peticion; (void)ctx;
    poner_error(error, capacidad,
                "Compilado sin cabeceras de Python: el packer no puede correr.");
    return PN_CONSTRUCTOR_SIN_BACKEND;
#else
    preparacion_t prep;
    if (preparar(peticion, &prep, error, capacidad) != 0)
        return PN_CONSTRUCTOR_SIN_BACKEND;
    if (python_arrancar(prep.python_home, error, capacidad) != 0)
        return PN_CONSTRUCTOR_SIN_BACKEND;
    char herramienta[4096], log[4096];
    snprintf(herramienta, sizeof herramienta, "%s/scripts/pack_ios.py",
             prep.herramientas);
    if (!existe(herramienta)) {
        poner_error(error, capacidad,
                    "tools.zip no trae scripts/pack_ios.py: packer incompleto.");
        return PN_CONSTRUCTOR_SIN_BACKEND;
    }
    snprintf(log, sizeof log, "%s/pack-%s.log", peticion->directorio_trabajo, etapa);
    crear_directorios(peticion->directorio_trabajo);
    // Log de esta corrida: el runner abre en append y el vigilante
    // leía desde 0, así que el progreso (y el último [RED]) de la
    // corrida anterior se repetían como si fueran de esta.
    escribir_archivo(log, "");
    crear_directorios(peticion->directorio_pack);
    char permiso[8];
    snprintf(permiso, sizeof permiso, "%d", (int)peticion->permiso_kit);
    char *argv[] = {
        (char *)etapa,
        "--title", (char *)peticion->title_id,
        "--juego", (char *)peticion->ruta_juego,
        "--pack", (char *)peticion->directorio_pack,
        "--trabajo", (char *)peticion->directorio_trabajo,
        "--herramientas", prep.herramientas,
        "--permiso", permiso,
        NULL, NULL, NULL, NULL, NULL, NULL, NULL,
    };
    int argc = 13;
    if (peticion->ruta_claves) {
        argv[argc++] = "--claves";
        argv[argc++] = (char *)peticion->ruta_claves;
    }
    if (peticion->ruta_firmware) {
        argv[argc++] = "--firmware";
        argv[argc++] = (char *)peticion->ruta_firmware;
    }
    if (peticion->ruta_kit_local) {
        argv[argc++] = "--kit-local";
        argv[argc++] = (char *)peticion->ruta_kit_local;
    }
    char env_binario[4096], env_home[4096];
    snprintf(env_binario, sizeof env_binario, "PN_BINARIO_APP=%s", prep.ejecutable);
    snprintf(env_home, sizeof env_home, "PYTHONHOME=%s", prep.python_home);
    const char *env[] = {env_binario, env_home, "DM_REWRITE_J=1",
                         "DM_SPLIT_J=1", NULL};
    vigilante_t vigilante = {log, ctx, 0};
    pthread_t hilo;
    int hay_hilo = pthread_create(&hilo, NULL, vigilar, &vigilante) == 0;
    int codigo = python_correr(herramienta, argc, argv, env, log);
    vigilante.parar = 1;
    if (hay_hilo) pthread_join(hilo, NULL);
    if (codigo == 0) return PN_CONSTRUCTOR_OK;
    if (codigo == 2 && !strcmp(etapa, "kit"))
        return (pn_constructor_resultado_t)PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT;
    if (pn_constructor_cancelado(ctx)) {
        poner_error(error, capacidad, "Cancelado.");
        return PN_FALLO_ETAPA;
    }
    char texto[512];
    snprintf(texto, sizeof texto,
             "La etapa %s paró (código %d); el motivo está en pack-%s.log.",
             etapa, codigo, etapa);
    poner_error(error, capacidad, texto);
    ultimo_red(log, error, capacidad);
    return PN_FALLO_ETAPA;
#endif
}

// -------------------------------------------------------------- importar

typedef struct {
    pn_constructor_contexto_t *ctx;
} progreso_import_t;

static void progreso_import(void *usuario, const char *paso,
                            long long hechos, long long total) {
    progreso_import_t *p = usuario;
    // Los pasos de nximport (probe/exefs/base/…) en español, como
    // ya hacía pack_ios.py con los suyos.
    const char *texto = "importando el juego";
    if (paso && !strncmp(paso, "update/", 7)) texto = "importando la actualización";
    else if (paso && !strncmp(paso, "addon/", 6)) texto = "importando un DLC";
    else if (paso && !strncmp(paso, "base/", 5)) texto = "importando el juego base";
    pn_constructor_progreso(p->ctx, hechos, total, texto);
    if (pn_constructor_cancelado(p->ctx) && &nximport_cancel)
        nximport_cancel(1);
}

static int termina_en(const char *ruta, const char *sufijo) {
    size_t a = strlen(ruta), b = strlen(sufijo);
    if (a < b) return 0;
    const char *cola = ruta + a - b;
    for (size_t i = 0; i < b; i++) {
        char x = cola[i], y = sufijo[i];
        if (x >= 'A' && x <= 'Z') x += 32;
        if (x != y) return 0;
    }
    return 1;
}


// Borra un directorio y su contenido (solo rutas nuestras de
// trabajo/importado). -1 si algo queda.
static int borrar_directorio(const char *ruta) {
    struct stat st;
    if (lstat(ruta, &st) != 0) return -1;
    // Un enlace se borra como enlace: seguirlo borraba el
    // contenido de fuera de trabajo/ (es_directorio sigue enlaces).
    if (!S_ISDIR(st.st_mode)) return remove(ruta);
    DIR *d = opendir(ruta);
    if (!d) return -1;
    struct dirent *e;
    int rc = 0;
    while ((e = readdir(d)) != NULL) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        char hijo[4096];
        if (snprintf(hijo, sizeof hijo, "%s/%s", ruta, e->d_name)
                >= (int)sizeof hijo) { rc = -1; continue; }
        if (borrar_directorio(hijo) != 0) rc = -1;
    }
    closedir(d);
    if (rmdir(ruta) != 0) rc = -1;
    return rc;
}

static pn_constructor_resultado_t etapa_importar(
        void *usuario, const pn_constructor_peticion_t *peticion,
        pn_constructor_contexto_t *ctx, char *error, size_t capacidad) {
    (void)usuario;
    if (!&nximport_keys || !&nximport_write_nup) {
        poner_error(error, capacidad,
                    "El importador de juegos no está enlazado en la app.");
        return PN_CONSTRUCTOR_SIN_BACKEND;
    }
    crear_directorios(peticion->directorio_trabajo);
    crear_directorios(peticion->directorio_pack);
    // Limpiar el stop de un cancelar anterior (nximport.h: el
    // llamante limpia al empezar); sin esto, tras cancelar una vez
    // toda importación posterior moría al instante.
    if (&nximport_cancel) nximport_cancel(0);
    if (peticion->ruta_claves) {
        pn_constructor_progreso(ctx, 0, 0, "comprobando tus claves (prod.keys)");
        if (nximport_keys(peticion->ruta_claves) != 0) {
            char texto[512];
            snprintf(texto, sizeof texto, "prod.keys no vale: %s",
                     &nximport_last_error ? nximport_last_error() : "?");
            poner_error(error, capacidad, texto);
            return PN_FALLO_ETAPA;
        }
    }
    if (peticion->ruta_firmware && &nximport_firmware_fonts) {
        char fuentes[4096];
        snprintf(fuentes, sizeof fuentes, "%s/fuentes", peticion->directorio_trabajo);
        crear_directorios(fuentes);
        pn_constructor_progreso(ctx, 0, 0, "sacando las fuentes de tu firmware");
        // Sin fuentes el juego puede seguir (el host degrada); no es
        // motivo para parar el build, pero queda en el detalle.
        if (nximport_firmware_fonts(peticion->ruta_firmware, fuentes) != 0)
            pn_constructor_progreso(ctx, 0, 0,
                "sin fuentes del firmware (se sigue; faltarán glifos del sistema)");
    }
    const char *juego = peticion->ruta_juego;
    char efectiva[4096];
    snprintf(efectiva, sizeof efectiva, "%s", juego);
    progreso_import_t progreso = {ctx};
    if (es_directorio(juego)) {
        // Carpeta de dump: se usa tal cual (base/, updates/, dlc/).
    } else if (termina_en(juego, ".nup")) {
        if (&nximport_verify_nup &&
            nximport_verify_nup(juego, NULL, NULL) != 0) {
            char texto[512];
            snprintf(texto, sizeof texto, "el .nup no verifica: %s",
                     &nximport_last_error ? nximport_last_error() : "?");
            poner_error(error, capacidad, texto);
            return PN_FALLO_ETAPA;
        }
    } else if (termina_en(juego, ".nsp") || termina_en(juego, ".xci") ||
               termina_en(juego, ".nsz") || termina_en(juego, ".xcz")) {
        if (!peticion->ruta_claves) {
            poner_error(error, capacidad,
                        "Para importar un NSP/XCI hacen falta tus prod.keys.");
            return PN_FALLO_ETAPA;
        }
        const char *entradas[] = {juego};
        int directo = 0;
        if ((termina_en(juego, ".nsp") || termina_en(juego, ".xci")) &&
            &nximport_extract_exefs) {
            // Modo directo: solo ExeFS, el RomFS se lee donde está
            // (cero gigabytes copiados; el defecto en iOS).
            char salida[4096], parcial[4096], manifiesto[4096];
            snprintf(salida, sizeof salida, "%s/importado/%s",
                     peticion->directorio_trabajo, peticion->title_id);
            snprintf(parcial, sizeof parcial, "%s.parcial", salida);
            // A un parcial limpio y con manifiesto comprobado: antes
            // se extraía sobre el directo anterior (restos de otra
            // actualización/DLC) y un éxito sin nsp-direct.tsv se
            // daba por bueno hasta que el scan fallaba sin motivo.
            borrar_directorio(parcial);
            crear_directorios(parcial);
            pn_constructor_progreso(ctx, 0, 0,
                                    "importando en modo directo (sin copiar el RomFS)");
            snprintf(manifiesto, sizeof manifiesto, "%s/nsp-direct.tsv", parcial);
            if (nximport_extract_exefs(parcial, entradas, 1, peticion->title_id,
                                       progreso_import, &progreso) == 0 &&
                existe(manifiesto)) {
                borrar_directorio(salida);
                if (rename(parcial, salida) == 0) {
                    snprintf(efectiva, sizeof efectiva, "%s", salida);
                    directo = 1;
                }
            }
            if (!directo) borrar_directorio(parcial);
        }
        if (!directo) {
            char salida[4096];
            snprintf(salida, sizeof salida, "%s/importado/%s.nup",
                     peticion->directorio_trabajo, peticion->title_id);
            char padre[4096], parcial[4096];
            directorio_padre(salida, padre, sizeof padre);
            crear_directorios(padre);
            snprintf(parcial, sizeof parcial, "%s.parcial", salida);
            // Siempre de nuevo y a parcial: reutilizar el .nup que
            // existiera dejaba el juego anterior si el archivo
            // cambió, y escribir sobre él lo dejaba a medias si
            // se cancelaba.
            remove(parcial);
            pn_constructor_progreso(ctx, 0, 0, "importando el juego a .nup");
            if (nximport_write_nup(parcial, entradas, 1, peticion->title_id,
                                   progreso_import, &progreso) != 0 ||
                rename(parcial, salida) != 0) {
                remove(parcial);
                char texto[512];
                snprintf(texto, sizeof texto, "no se pudo importar: %s",
                         &nximport_last_error ? nximport_last_error() : "?");
                poner_error(error, capacidad, texto);
                return PN_FALLO_ETAPA;
            }
            snprintf(efectiva, sizeof efectiva, "%s", salida);
        }
    } else {
        poner_error(error, capacidad,
                    "No reconozco el archivo del juego: se espera NSP, XCI, "
                    "NSZ, XCZ, un .nup o una carpeta de dump.");
        return PN_FALLO_ETAPA;
    }
    char registro[4096], contenido[8192];
    snprintf(registro, sizeof registro, "%s/importado.tsv",
             peticion->directorio_trabajo);
    snprintf(contenido, sizeof contenido, "ruta\t%s\ntitle_id\t%s\n",
             efectiva, peticion->title_id);
    escribir_archivo(registro, contenido);
    pn_constructor_progreso(ctx, 1, 1, "juego importado");
    return PN_CONSTRUCTOR_OK;
}

// ---------------------------------------------------------------- etapas

#define ETAPA_PYTHON(nombre, clave)                                     \
    static pn_constructor_resultado_t nombre(                           \
            void *usuario, const pn_constructor_peticion_t *peticion,   \
            pn_constructor_contexto_t *ctx, char *error,                \
            size_t capacidad) {                                         \
        (void)usuario;                                                  \
        return etapa_python(clave, peticion, ctx, error, capacidad);    \
    }

ETAPA_PYTHON(etapa_kit, "kit")
ETAPA_PYTHON(etapa_reescribir, "reescribir")
ETAPA_PYTHON(etapa_encontrar, "encontrar")
ETAPA_PYTHON(etapa_shaders, "shaders")
ETAPA_PYTHON(etapa_terminar, "terminar")

void pn_packer_registrar(void) {
    static const pn_constructor_backend_t backend = {
        .comprobar_kit = etapa_kit,
        .importar = etapa_importar,
        .reescribir = etapa_reescribir,
        .encontrar = etapa_encontrar,
        .shaders = etapa_shaders,
        .terminar = etapa_terminar,
        .usuario = NULL,
    };
    pn_constructor_registrar_backend(&backend);
}

__attribute__((constructor)) static void pn_packer_al_cargar(void) {
    pn_packer_registrar();
}
