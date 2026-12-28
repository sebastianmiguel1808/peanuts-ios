// Constructor de juegos en el iPhone: máquina de estados, cola,
// permiso de kit, cancelación y progreso (ver ConstructorJuego.h).
// El trabajo pesado (importador C, CPython embebido con
// patch_nso.py --target apple, traductor C# NativeAOT, SPIRV-Cross)
// entra por el backend registrado; sin backend, cada etapa para el
// build con el motivo en español. Nada aquí toca la red ni ejecuta
// código del juego: construir no necesita JIT.

#include "ConstructorJuego.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Símbolos débiles de las piezas reales: presentes solo cuando CI las
// enlace en PeanutsMotor. pn_constructor_capacidades() dice la verdad
// en runtime (dirección NULL = pieza ausente).
// OJO Mach-O (CI #108 y #110): __attribute__((weak)) en una
// declaración externa NO crea una referencia débil en Darwin; ld64
// lo trata como indefinido fuerte y el enlace final cae. Y
// weak_import SOLO tampoco basta cuando el símbolo no está en
// ninguna librería enlazada (tanda 39 lo creyó y la CI #110 lo
// tumbó igual): con two-level namespace ld64 no sabe de qué dylib
// vendría y -undefined error manda. weak_import cubre «la dylib
// enlazada no trae el símbolo en esta versión» (bind débil ->
// NULL); el «nadie lo define» lo cubre -Wl,-U,_simbolo en
// OTHER_LDFLAGS (tools/generar_proyecto_motor.py, tanda 40):
// dynamic lookup por símbolo, NULL si no aparece, y la definición
// real gana en cuanto la pieza se enlace. En ELF weak sí basta.
// Mismo par weak_import + -U en probe.c/peanuts_graph.c/
// peanuts_shaderwatch.c.
// - nximport_keys: importador C (engine/peanuts/peanuts/import).
// - dmsh_xlate_main: traductor C# NativeAOT ios-arm64
//   (engine/traductor/, mismo export que libdmsh_xlate.so en Android).
// - Py_InitializeFromConfig: CPython embebido (XCFramework iOS).
#if defined(__APPLE__)
#define PN_DEBIL __attribute__((weak_import))
#else
#define PN_DEBIL __attribute__((weak))
#endif
extern int nximport_keys(const char *prod_keys_path) PN_DEBIL;
extern int dmsh_xlate_main(int argc, char **argv, const char *log)
    PN_DEBIL;
/* Py_InitializeFromConfig no devuelve int: devuelve PyStatus por
 * valor (Python.h; pack_worker.c lo usa así). Solo se toma su
 * dirección, pero la declaración debe ser la real: con int(void *)
 * cualquier llamada futura leería basura y un LTO que viera las dos
 * firmas lo marcaría. Espejo exacto de PyStatus sin arrastrar
 * Python.h (que no está en HEADER_SEARCH_PATHS). */
typedef struct {
    int type;
    const char *func;
    const char *err_msg;
    int exitcode;
} pn_py_status;
extern pn_py_status Py_InitializeFromConfig(const void *config)
    PN_DEBIL;

#define PN_COLA_MAX 16

struct pn_constructor_contexto {
    atomic_int *cancelado;
    pn_constructor_etapa_t etapa;
    void *trabajo;   /* trabajo_t dueño: un ctx viejo no escribe en el trabajo nuevo */
};

typedef struct {
    int id;
    pn_constructor_estado_t estado;
    pn_constructor_etapa_t etapa;
    int etapa_porcentaje; // -1 sin cuenta
    char *title_id, *nombre, *ruta_juego, *ruta_claves, *ruta_firmware;
    char *directorio_pack, *directorio_trabajo, *ruta_kit_local;
    pn_constructor_permiso_kit_t permiso_kit;
    char detalle[256];
    char error[256];
    atomic_int cancelado;
    // Respuesta al permiso de kit: -1 sin responder, 0 no, 1 sí.
    atomic_int respuesta_permiso;
} trabajo_t;

static pthread_mutex_t g_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_cond = PTHREAD_COND_INITIALIZER;
static trabajo_t *g_cola[PN_COLA_MAX];
static int g_en_cola = 0;
static trabajo_t *g_actual = NULL;   // en marcha o esperando permiso
static trabajo_t *g_ultimo = NULL;   // último terminado (para la foto)
static int g_siguiente_id = 1;
static int g_hilo_vivo = 0;
static pn_constructor_backend_t g_backend;
static int g_hay_backend = 0;

static const char *const kEtapaTexto[PN_CONSTRUCTOR_ETAPAS] = {
    "Comprobando el kit de construcción",
    "Importando el juego",
    "Convirtiendo el código del juego",
    "Encontrando los shaders",
    "Haciendo los shaders para este iPhone",
    "Terminando",
};
static const char *const kEtapaClave[PN_CONSTRUCTOR_ETAPAS] = {
    "kit", "importar", "reescribir", "encontrar", "shaders", "terminar",
};
// Peso de cada etapa en el porcentaje total (referencia del original:
// rewrite y shaders dominan; con reuse todo baja a ~1 min).
static const int kEtapaPeso[PN_CONSTRUCTOR_ETAPAS] = {2, 18, 30, 10, 35, 5};

const char *pn_constructor_etapa_texto(pn_constructor_etapa_t etapa) {
    if (etapa < 0 || etapa >= PN_CONSTRUCTOR_ETAPAS) return "";
    return kEtapaTexto[etapa];
}

static char *duplicar(const char *s) {
    if (!s) return NULL;
    size_t n = strlen(s) + 1;
    char *p = malloc(n);
    if (p) memcpy(p, s, n);
    return p;
}

static void liberar_trabajo(trabajo_t *t) {
    if (!t) return;
    free(t->title_id); free(t->nombre); free(t->ruta_juego);
    free(t->ruta_claves); free(t->ruta_firmware);
    free(t->directorio_pack); free(t->directorio_trabajo);
    free(t->ruta_kit_local);
    free(t);
}

static void poner_error(char *error, size_t capacidad, const char *texto) {
    if (error && capacidad > 0)
        snprintf(error, capacidad, "%s", texto ? texto : "");
}

void pn_constructor_progreso(pn_constructor_contexto_t *ctx,
                             long long hechos, long long total,
                             const char *detalle_es) {
    if (!ctx) return;
    pthread_mutex_lock(&g_mutex);
    if (g_actual && ctx->trabajo == (void *)g_actual) {
        if (total > 0) {
            if (hechos > total) hechos = total;   /* hechos*100 desbordaba con cuentas enormes */
            if (hechos < 0) hechos = 0;
            long long pct = hechos * 100 / total;
            if (pct < 0) pct = 0;
            if (pct > 100) pct = 100;
            g_actual->etapa_porcentaje = (int)pct;
        } else {
            g_actual->etapa_porcentaje = -1;
        }
        if (detalle_es)
            snprintf(g_actual->detalle, sizeof g_actual->detalle, "%s",
                     detalle_es);
    }
    pthread_mutex_unlock(&g_mutex);
}

int pn_constructor_cancelado(const pn_constructor_contexto_t *ctx) {
    return ctx && ctx->cancelado && atomic_load(ctx->cancelado) != 0;
}

void pn_constructor_registrar_backend(const pn_constructor_backend_t *backend) {
    pthread_mutex_lock(&g_mutex);
    if (backend) {
        g_backend = *backend;
        g_hay_backend = 1;
    } else {
        memset(&g_backend, 0, sizeof g_backend);
        g_hay_backend = 0;
    }
    pthread_mutex_unlock(&g_mutex);
}

uint32_t pn_constructor_capacidades(void) {
    uint32_t bits = 0;
    if (&nximport_keys) bits |= 1u << 0;
    if (&dmsh_xlate_main) bits |= 1u << 1;
    if (&Py_InitializeFromConfig) bits |= 1u << 2;
    pthread_mutex_lock(&g_mutex);
    if (g_hay_backend && g_backend.comprobar_kit && g_backend.importar &&
        g_backend.reescribir && g_backend.encontrar && g_backend.shaders &&
        g_backend.terminar)
        bits |= 1u << 3;
    pthread_mutex_unlock(&g_mutex);
    return bits;
}

static pn_constructor_etapa_fn fn_de_etapa(const pn_constructor_backend_t *b,
                                           pn_constructor_etapa_t etapa) {
    switch (etapa) {
    case PN_CONSTRUCTOR_ETAPA_KIT: return b->comprobar_kit;
    case PN_CONSTRUCTOR_ETAPA_IMPORTAR: return b->importar;
    case PN_CONSTRUCTOR_ETAPA_REESCRIBIR: return b->reescribir;
    case PN_CONSTRUCTOR_ETAPA_ENCONTRAR: return b->encontrar;
    case PN_CONSTRUCTOR_ETAPA_SHADERS: return b->shaders;
    case PN_CONSTRUCTOR_ETAPA_TERMINAR: return b->terminar;
    default: return NULL;
    }
}

static const char *falta_de_etapa(pn_constructor_etapa_t etapa) {
    switch (etapa) {
    case PN_CONSTRUCTOR_ETAPA_KIT:
        return "El comprobador de kits de construcción aún no está "
               "enlazado en la app, así que no se ha descargado ni "
               "escrito nada.";
    case PN_CONSTRUCTOR_ETAPA_IMPORTAR:
        return "El importador de juegos aún no está cableado en la "
               "app (importador C sin llamante); no se ha importado nada.";
    case PN_CONSTRUCTOR_ETAPA_REESCRIBIR:
        return "El reescritor de código aún no está en la app: falta "
               "el Python embebido que corre patch_nso.py para Apple.";
    case PN_CONSTRUCTOR_ETAPA_ENCONTRAR:
        return "El buscador de shaders aún no está en la app: falta "
               "el Python embebido que corre shader_split.py.";
    case PN_CONSTRUCTOR_ETAPA_SHADERS:
        return "El traductor de shaders aún no está enlazado en la "
               "app (traductor C# NativeAOT para iOS sin probar en CI).";
    case PN_CONSTRUCTOR_ETAPA_TERMINAR:
        return "El empaquetador final aún no está en la app "
               "(pack_ios, gemelo del pack_android del original).";
    default:
        return "Etapa desconocida.";
    }
}

// Ejecuta un trabajo entero en el hilo constructor. Con el mutex
// soltado durante cada etapa; solo se toma para publicar estado.
static void ejecutar(trabajo_t *t) {
    pn_constructor_peticion_t peticion = {
        .title_id = t->title_id,
        .nombre = t->nombre,
        .ruta_juego = t->ruta_juego,
        .ruta_claves = t->ruta_claves,
        .ruta_firmware = t->ruta_firmware,
        .directorio_pack = t->directorio_pack,
        .directorio_trabajo = t->directorio_trabajo,
        .permiso_kit = t->permiso_kit,
        .ruta_kit_local = t->ruta_kit_local,
    };

    for (int e = 0; e < PN_CONSTRUCTOR_ETAPAS; e++) {
        pn_constructor_etapa_t etapa = (pn_constructor_etapa_t)e;
        if (atomic_load(&t->cancelado)) {
            pthread_mutex_lock(&g_mutex);
            t->estado = PN_CONSTRUCTOR_CANCELADO;
            snprintf(t->detalle, sizeof t->detalle,
                     "Cancelado. Lo ya construido queda guardado: al "
                     "volver a construir se reutiliza y sigue donde iba.");
            pthread_mutex_unlock(&g_mutex);
            return;
        }

        pthread_mutex_lock(&g_mutex);
        t->etapa = etapa;
        t->estado = PN_CONSTRUCTOR_EN_MARCHA;
        t->etapa_porcentaje = -1;
        snprintf(t->detalle, sizeof t->detalle, "%s", kEtapaTexto[e]);
        pn_constructor_backend_t backend = g_backend;
        int hay_backend = g_hay_backend;
        pthread_mutex_unlock(&g_mutex);

        pn_constructor_etapa_fn fn =
            hay_backend ? fn_de_etapa(&backend, etapa) : NULL;
        char error[256] = "";
        pn_constructor_resultado_t r;
        if (!fn) {
            r = PN_CONSTRUCTOR_SIN_BACKEND;
            poner_error(error, sizeof error, falta_de_etapa(etapa));
        } else {
            pn_constructor_contexto_t ctx = {&t->cancelado, etapa, t};
            r = fn(backend.usuario, &peticion, &ctx, error, sizeof error);
        }

        // La etapa del kit pide permiso: parar antes de escribir
        // nada y esperar la respuesta del jugador (sin descargar).
        if (etapa == PN_CONSTRUCTOR_ETAPA_KIT &&
            r == (pn_constructor_resultado_t)PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT &&
            t->permiso_kit == PN_CONSTRUCTOR_KIT_SIN_PERMISO) {
            pthread_mutex_lock(&g_mutex);
            t->estado = PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT;
            snprintf(t->detalle, sizeof t->detalle,
                     "No se ha descargado nada, así que no se ha "
                     "empezado. Toca «Permitir descargar kits de "
                     "construcción» o usa un archivo de kit.");
            atomic_store(&t->respuesta_permiso, -1);
            while (atomic_load(&t->respuesta_permiso) < 0 &&
                   !atomic_load(&t->cancelado))
                pthread_cond_wait(&g_cond, &g_mutex);
            int respuesta = atomic_load(&t->respuesta_permiso);
            pthread_mutex_unlock(&g_mutex);
            if (respuesta == 1 && !atomic_load(&t->cancelado)) {
                // Permiso dado: reintentar la etapa del kit, ahora
                // con descarga permitida y el kit fijado al bajar.
                t->permiso_kit = PN_CONSTRUCTOR_KIT_DESCARGA_PERMITIDA;
                peticion.permiso_kit = t->permiso_kit;
                e = -1;
                continue;
            }
            pthread_mutex_lock(&g_mutex);
            t->estado = PN_CONSTRUCTOR_CANCELADO;
            snprintf(t->detalle, sizeof t->detalle,
                     "Sin permiso de descarga no se construye: no se "
                     "ha descargado ni escrito nada.");
            pthread_mutex_unlock(&g_mutex);
            return;
        }

        if (r != PN_CONSTRUCTOR_OK) {
            pthread_mutex_lock(&g_mutex);
            if (atomic_load(&t->cancelado)) {
                t->estado = PN_CONSTRUCTOR_CANCELADO;
                snprintf(t->detalle, sizeof t->detalle,
                         "Cancelado. Lo ya construido queda guardado "
                         "para reanudar.");
            } else {
                t->estado = PN_CONSTRUCTOR_ERROR;
                snprintf(t->error, sizeof t->error, "%s",
                         error[0] ? error : falta_de_etapa(etapa));
                snprintf(t->detalle, sizeof t->detalle, "%s", t->error);
            }
            pthread_mutex_unlock(&g_mutex);
            return;
        }
    }

    pthread_mutex_lock(&g_mutex);
    t->estado = PN_CONSTRUCTOR_LISTO;
    t->etapa_porcentaje = 100;
    snprintf(t->detalle, sizeof t->detalle,
             "Listo: el juego quedó construido en este iPhone.");
    pthread_mutex_unlock(&g_mutex);
}

static void *hilo_constructor(void *arg) {
    (void)arg;
    for (;;) {
        pthread_mutex_lock(&g_mutex);
        if (g_en_cola == 0) {
            g_hilo_vivo = 0;
            pthread_mutex_unlock(&g_mutex);
            return NULL;
        }
        trabajo_t *t = g_cola[0];
        memmove(&g_cola[0], &g_cola[1],
                sizeof g_cola[0] * (size_t)(g_en_cola - 1));
        g_en_cola--;
        g_actual = t;
        pthread_mutex_unlock(&g_mutex);

        ejecutar(t);

        pthread_mutex_lock(&g_mutex);
        g_actual = NULL;
        liberar_trabajo(g_ultimo);
        g_ultimo = t;
        pthread_mutex_unlock(&g_mutex);
    }
}

int pn_constructor_encolar(const pn_constructor_peticion_t *peticion,
                           char *error, size_t capacidad_error) {
    if (!peticion || !peticion->title_id || !peticion->title_id[0] ||
        !peticion->ruta_juego || !peticion->directorio_pack ||
        !peticion->directorio_trabajo) {
        poner_error(error, capacidad_error,
                    "Faltan datos para construir: juego, carpeta del "
                    "pack o carpeta de trabajo.");
        return PN_CONSTRUCTOR_ARGUMENTO_INVALIDO;
    }
    if (peticion->permiso_kit == PN_CONSTRUCTOR_KIT_LOCAL &&
        !peticion->ruta_kit_local) {
        poner_error(error, capacidad_error,
                    "Elegiste usar un archivo de kit, pero no hay "
                    "ningún archivo elegido.");
        return PN_CONSTRUCTOR_ARGUMENTO_INVALIDO;
    }
    trabajo_t *t = calloc(1, sizeof *t);
    if (!t) {
        poner_error(error, capacidad_error, "Sin memoria para encolar.");
        return PN_CONSTRUCTOR_ARGUMENTO_INVALIDO;
    }
    t->title_id = duplicar(peticion->title_id);
    t->nombre = duplicar(peticion->nombre);
    t->ruta_juego = duplicar(peticion->ruta_juego);
    t->ruta_claves = duplicar(peticion->ruta_claves);
    t->ruta_firmware = duplicar(peticion->ruta_firmware);
    t->directorio_pack = duplicar(peticion->directorio_pack);
    t->directorio_trabajo = duplicar(peticion->directorio_trabajo);
    t->ruta_kit_local = duplicar(peticion->ruta_kit_local);
    if (!t->title_id || !t->ruta_juego || !t->directorio_pack ||
        !t->directorio_trabajo ||
        (peticion->nombre && !t->nombre) ||
        (peticion->ruta_claves && !t->ruta_claves) ||
        (peticion->ruta_firmware && !t->ruta_firmware) ||
        (peticion->ruta_kit_local && !t->ruta_kit_local)) {
        liberar_trabajo(t);
        poner_error(error, capacidad_error, "Sin memoria para encolar.");
        return PN_CONSTRUCTOR_ARGUMENTO_INVALIDO;
    }
    t->permiso_kit = peticion->permiso_kit;
    t->estado = PN_CONSTRUCTOR_EN_COLA;
    t->etapa_porcentaje = -1;
    atomic_init(&t->cancelado, 0);
    atomic_init(&t->respuesta_permiso, -1);
    snprintf(t->detalle, sizeof t->detalle, "En cola.");

    pthread_mutex_lock(&g_mutex);
    if (g_en_cola >= PN_COLA_MAX) {
        pthread_mutex_unlock(&g_mutex);
        liberar_trabajo(t);
        poner_error(error, capacidad_error,
                    "La cola de construcción está llena (16 juegos).");
        return PN_CONSTRUCTOR_COLA_LLENA;
    }
    t->id = g_siguiente_id++;
    g_cola[g_en_cola++] = t;
    if (!g_hilo_vivo) {
        pthread_t hilo;
        if (pthread_create(&hilo, NULL, hilo_constructor, NULL) == 0) {
            pthread_detach(hilo);
            g_hilo_vivo = 1;
        } else {
            // Sin hilo no hay build: fuera de la cola y error veraz,
            // no un trabajo encolado para siempre.
            g_en_cola--;
            pthread_mutex_unlock(&g_mutex);
            liberar_trabajo(t);
            poner_error(error, capacidad_error,
                        "No se pudo arrancar el hilo de construcción.");
            return PN_CONSTRUCTOR_ARGUMENTO_INVALIDO;
        }
    }
    int id = t->id;
    pthread_mutex_unlock(&g_mutex);
    return id;
}

pn_constructor_resultado_t pn_constructor_responder_permiso_kit(int permitir) {
    pthread_mutex_lock(&g_mutex);
    if (!g_actual ||
        g_actual->estado != PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT) {
        pthread_mutex_unlock(&g_mutex);
        return PN_CONSTRUCTOR_SIN_TRABAJO;
    }
    atomic_store(&g_actual->respuesta_permiso, permitir ? 1 : 0);
    pthread_cond_broadcast(&g_cond);
    pthread_mutex_unlock(&g_mutex);
    return PN_CONSTRUCTOR_OK;
}

pn_constructor_resultado_t pn_constructor_cancelar(void) {
    pthread_mutex_lock(&g_mutex);
    if (!g_actual) {
        pthread_mutex_unlock(&g_mutex);
        return PN_CONSTRUCTOR_SIN_TRABAJO;
    }
    atomic_store(&g_actual->cancelado, 1);
    pthread_cond_broadcast(&g_cond);
    pthread_mutex_unlock(&g_mutex);
    return PN_CONSTRUCTOR_OK;
}

void pn_constructor_vaciar_cola(void) {
    pthread_mutex_lock(&g_mutex);
    for (int i = 0; i < g_en_cola; i++) liberar_trabajo(g_cola[i]);
    g_en_cola = 0;
    pthread_mutex_unlock(&g_mutex);
}

static int porcentaje_total(const trabajo_t *t) {
    if (t->estado == PN_CONSTRUCTOR_LISTO) return 100;
    int suma = 0;
    for (int e = 0; e < (int)t->etapa && e < PN_CONSTRUCTOR_ETAPAS; e++)
        suma += kEtapaPeso[e];
    if (t->etapa_porcentaje > 0)
        suma += kEtapaPeso[t->etapa] * t->etapa_porcentaje / 100;
    return suma > 100 ? 100 : suma;
}

static const char *estado_clave(pn_constructor_estado_t estado) {
    switch (estado) {
    case PN_CONSTRUCTOR_EN_COLA: return "en_cola";
    case PN_CONSTRUCTOR_EN_MARCHA: return "en_marcha";
    case PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT: return "esperando_permiso_kit";
    case PN_CONSTRUCTOR_LISTO: return "listo";
    case PN_CONSTRUCTOR_CANCELADO: return "cancelado";
    case PN_CONSTRUCTOR_ERROR: return "error";
    }
    return "error";
}

// Escapa una cadena para JSON (UTF-8 pasa tal cual; se escapan
// comillas, barra y controles). Devuelve bytes escritos sin NUL.
static size_t json_escapar(char *dst, size_t capacidad, const char *src) {
    size_t n = 0;
    if (!src) src = "";
    for (const unsigned char *p = (const unsigned char *)src; *p; p++) {
        char tmp[8];
        const char *s = tmp;
        if (*p == '"' || *p == '\\') snprintf(tmp, sizeof tmp, "\\%c", *p);
        else if (*p == '\n') s = "\\n";
        else if (*p < 0x20) snprintf(tmp, sizeof tmp, "\\u%04x", *p);
        else snprintf(tmp, sizeof tmp, "%c", *p);
        size_t len = strlen(s);
        if (dst && n + len < capacidad) memcpy(dst + n, s, len);
        n += len;
    }
    if (dst && capacidad > 0) {
        size_t fin = n < capacidad ? n : capacidad - 1;
        /* No partir un carácter UTF-8 al truncar: el JSON quedaba con
         * bytes inválidos y Swift lo leía vacío/reemplazado. Se retrocede
         * hasta el inicio del carácter incompleto. */
        if (fin < n) {
            size_t i = fin;
            while (i > 0 && (dst[i - 1] & 0xC0) == 0x80) i--;
            if (i > 0 && (dst[i - 1] & 0xC0) == 0xC0) {
                unsigned char lead = (unsigned char)dst[i - 1];
                size_t espera = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : 2;
                if (fin - (i - 1) < espera) fin = i - 1;
            }
        }
        dst[fin] = '\0';
    }
    return n;
}

size_t pn_constructor_estado_json(char *buffer, size_t capacidad) {
    char json[4096];
    uint32_t capacidades = pn_constructor_capacidades();
    pthread_mutex_lock(&g_mutex);
    trabajo_t *t = g_actual ? g_actual : g_ultimo;
    if (!t && g_en_cola > 0) t = g_cola[0];
    if (!t) {
        snprintf(json, sizeof json,
                 "{\"ok\":true,\"estado\":\"sin_trabajo\",\"en_cola\":0,"
                 "\"capacidades\":%u}",
                 capacidades);
    } else {
        char title[128], nombre[384], detalle[768], error[768];
        json_escapar(title, sizeof title, t->title_id);
        json_escapar(nombre, sizeof nombre, t->nombre);
        json_escapar(detalle, sizeof detalle, t->detalle);
        json_escapar(error, sizeof error, t->error);
        char etapas[1024] = "";
        size_t usado = 0;
        for (int e = 0; e < PN_CONSTRUCTOR_ETAPAS; e++) {
            const char *estado = "pendiente";
            if (t->estado == PN_CONSTRUCTOR_LISTO || e < (int)t->etapa)
                estado = "listo";
            else if (e == (int)t->etapa &&
                     t->estado == PN_CONSTRUCTOR_ERROR)
                estado = "error";
            else if (e == (int)t->etapa &&
                     (t->estado == PN_CONSTRUCTOR_EN_MARCHA ||
                      t->estado == PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT))
                estado = "en_marcha";
            int w = snprintf(etapas + usado, sizeof etapas - usado,
                             "%s{\"clave\":\"%s\",\"texto\":\"%s\","
                             "\"estado\":\"%s\"}",
                             e ? "," : "", kEtapaClave[e], kEtapaTexto[e],
                             estado);
            if (w < 0 || (size_t)w >= sizeof etapas - usado) break;
            usado += (size_t)w;
        }
        snprintf(json, sizeof json,
                 "{\"ok\":true,\"id\":%d,\"estado\":\"%s\",\"etapa\":\"%s\","
                 "\"etapa_texto\":\"%s\",\"porcentaje\":%d,"
                 "\"etapa_porcentaje\":%d,\"title_id\":\"%s\","
                 "\"nombre\":\"%s\",\"detalle\":\"%s\",\"error\":\"%s\","
                 "\"en_cola\":%d,\"capacidades\":%u,\"etapas\":[%s]}",
                 t->id, estado_clave(t->estado), kEtapaClave[t->etapa],
                 kEtapaTexto[t->etapa], porcentaje_total(t),
                 t->etapa_porcentaje, title, nombre, detalle, error,
                 g_en_cola, capacidades, etapas);
    }
    pthread_mutex_unlock(&g_mutex);

    size_t necesarios = strlen(json);
    if (buffer && capacidad > 0) {
        size_t copiar = necesarios < capacidad - 1 ? necesarios
                                                   : capacidad - 1;
        memcpy(buffer, json, copiar);
        buffer[copiar] = '\0';
    }
    return necesarios;
}
