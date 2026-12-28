/* Arranque real del host en iOS: ver ArranqueHost.h.
 *
 * Equivalente fundido de dm/ios/Sources/main.m de nxnative (boot_env +
 * front_ios_boot + hilo de pila grande) y de GameActivity.start() +
 * nxlaunch.c de Peanuts Android (env en orden con rutas protegidas,
 * log, cwd, un juego por proceso). GPL-3.0 como el conjunto.
 *
 * También aporta las definiciones fuertes de front_ios_boot /
 * front_ios_boot_ok / front_ios_boot_message que front_ios.m espera
 * de su main.m; las débiles de front_adaptador.m (boot_ok = 0, «ningún
 * juego montado aún») quedan desplazadas por estas en cuanto este
 * archivo entra en el enlace, que es justo el cableado que faltaba.
 * front_ios_device_check sigue siendo la débil del adaptador (NULL =
 * compatible) salvo que VentanaJuego.swift aporte la suya con @_cdecl
 * (chequeo BC real, como main.m); front_ios_hud_enabled_from_saved_
 * choice sigue débil en false: no hay elección guardada de HUD en la
 * biblioteca, DM_METAL_HUD del env.txt manda vía front_hud_env().
 */
#include "ArranqueHost.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>  /* RLIMIT_NOFILE: subirlo antes de la precarga */
#include <sys/stat.h>
#include <time.h>   /* nanosleep/struct timespec de hilo_host: en Darwin
                     * ningún otro header de aquí lo declara (pthread/
                     * signal solo traen el tipo) y la declaración
                     * implícita es error con clang de Xcode */
#include <unistd.h>

extern char **environ;

/* Símbolos del motor/front que este arranque conecta de verdad.
 * Declarados a mano: incluir front.h aquí chocaría con el front.h de
 * Peanuts (mismo problema que documenta front_adaptador.m). */
int peanuts_host_main(int argc, char **argv);   /* host/main.c con -Dmain=peanuts_host_main */
void dm_host_preload_start(int argc, char **argv); /* host/main.c; front.h */
void *front_ios_root(void);                     /* front_ios.m: DmRootVC */
void front_ios_focus_event(int evento);         /* front_ios.m */
void front_ios_audio_session(void);             /* front_ios.m */
int front_screen_max_fps(void);                 /* front_ios.m */
void dm_host_shutdown(const char *why);         /* host/hle_lifecycle.c */

static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static pn_arranque_estado_t g_estado = PN_ARRANQUE_SIN_PREPARAR;
static char g_mensaje[512];
static char *g_argv[3];          /* {"peanuts", <pack>, NULL} */
static int g_codigo_salida;
static int g_ultimo_foco = -1;
static _Atomic int g_hilo_lanzado;
static _Atomic int g_preparando;   /* una preparación a la vez: dos llamadas
                                    * concurrentes pasaban ambas el chequeo de
                                    * estado y precargaban dos veces */

static void escribir_error(char *error, size_t capacidad, const char *texto) {
    if (error == NULL || capacidad == 0) return;
    size_t n = strlen(texto);
    if (n >= capacidad) n = capacidad - 1;
    memcpy(error, texto, n);
    error[n] = '\0';
}

static pn_arranque_resultado_t rechazar(pn_arranque_resultado_t codigo,
                                        const char *motivo,
                                        char *error, size_t capacidad) {
    pthread_mutex_lock(&g_mu);
    if (g_estado == PN_ARRANQUE_SIN_PREPARAR) g_estado = PN_ARRANQUE_ERROR;
    /* Con un juego preparado/en marcha el mensaje es suyo: un rechazo
     * posterior no debe convertirse en el aviso de front_ios. */
    if (g_estado == PN_ARRANQUE_ERROR)
        snprintf(g_mensaje, sizeof g_mensaje, "%s", motivo);
    pthread_mutex_unlock(&g_mu);
    fprintf(stderr, "[arranque] rechazado: %s\n", motivo);
    escribir_error(error, capacidad, motivo);
    return codigo;
}

static int vacio(const char *s) { return s == NULL || s[0] == '\0'; }

/* mkdir -p de una ruta absoluta o relativa, sin tocar lo que ya hay. */
static int crear_directorio(const char *ruta) {
    if (vacio(ruta)) return 0;
    char *copia = strdup(ruta);
    if (!copia) return -1;
    int rc = 0;
    for (char *p = copia + 1; *p; p++) {
        if (*p != '/') continue;
        *p = '\0';
        if (mkdir(copia, 0777) != 0 && errno != EEXIST) rc = -1;
        /* EEXIST no basta: si el componente es un archivo, mkdir lo
         * acepta y el env acababa apuntando a un archivo como carpeta,
         * con el fallo lejos y sin motivo. */
        if (!rc) { struct stat st; if (stat(copia, &st) != 0 || !S_ISDIR(st.st_mode)) rc = -1; }
        *p = '/';
        if (rc) break;
    }
    if (!rc && mkdir(copia, 0777) != 0 && errno != EEXIST) rc = -1;
    if (!rc) { struct stat st; if (stat(copia, &st) != 0 || !S_ISDIR(st.st_mode)) rc = -1; }
    free(copia);
    return rc;
}

static int es_directorio(const char *ruta) {
    struct stat st;
    return !vacio(ruta) && stat(ruta, &st) == 0 && S_ISDIR(st.st_mode);
}

static int es_archivo_no_vacio(const char *ruta) {
    struct stat st;
    return !vacio(ruta) && stat(ruta, &st) == 0 && S_ISREG(st.st_mode) && st.st_size > 0;
}

/* ¿Hay módulos reescritos en el pack? El loader lee
 * <pack>/<módulo>.patched.bin (loader.c map_image), o la subcarpeta
 * de la variante (<pack>/<variante>/main.patched.bin, variant_dir).
 * Sin main no hay juego: mejor decirlo en español aquí que morir en
 * die() dentro de la precarga. */
static int pack_tiene_main(const char *pack) {
    char ruta[1024];
    if (snprintf(ruta, sizeof ruta, "%s/main.patched.bin", pack) < (int)sizeof ruta &&
        es_archivo_no_vacio(ruta))
        return 1;
    /* Pack con variante: main vive en <pack>/<variante>/ y pack.tsv
     * lo declara; se acepta y el veredicto fino es del loader, cuyo
     * die() queda en el log. */
    if (snprintf(ruta, sizeof ruta, "%s/pack.tsv", pack) < (int)sizeof ruta &&
        es_archivo_no_vacio(ruta))
        return 1;
    return 0;
}

/* Rutas que solo pone el launcher: el env.txt del jugador no las pisa
 * (GameActivity.PROTECTED, más las del perfil/shaders/claves que en
 * iOS también son del launcher porque apuntan a archivos del pack y
 * del contenedor). Las claves online tampoco vienen de un archivo:
 * son del launcher o de nadie (nxlaunch.c drop_online_env). */
static int clave_protegida(const char *clave) {
    static const char *const protegidas[] = {
        "DM_SAVE", "DM_ROMFS", "DM_TEMP", "DM_ROOT", "DM_AOC_DIR",
        "DM_GUEST_VULKAN", "HOME",
        "DM_PROFILE_PATH", "DM_PROFILE_SEED", "DM_PROFILE_PAIRS",
        "DM_PROFILE_PROGRAMS", "DM_PROFILE_MANIFEST",
        "DM_NX_KEYS", "DM_MSL_DIR", "DM_NVN_SHMAP",
        /* DM_FONT_DIR no: en el original la línea del jugador gana a
         * la del launcher (GameFonts/GameActivity), y es su vía para
         * poner sus fuentes compartidas. */
        "TMPDIR",
    };
    for (size_t i = 0; i < sizeof protegidas / sizeof *protegidas; i++)
        if (strcmp(clave, protegidas[i]) == 0) return 1;
    return 0;
}

static int clave_online(const char *clave) {
    return strncmp(clave, "PN_ONLINE", 9) == 0 ||
           strncmp(clave, "PN_NEXTENDO_", 12) == 0;
}

/* Como log_env de nxlaunch.c: ninguna clave online llega al log. */
static void registrar_env(const char *clave, const char *valor) {
    if (clave_online(clave))
        fprintf(stderr, "[arranque] env %s=(oculto)\n", clave);
    else
        fprintf(stderr, "[arranque] env %s=%s\n", clave, valor);
}

static void fijar_env(const char *clave, const char *valor) {
    if (vacio(valor)) return;
    setenv(clave, valor, 1);
    registrar_env(clave, valor);
}

/* Las claves online que el proceso ya traiga se tiran antes de
 * aplicar las nuestras: solo las del launcher valen (nxlaunch.c). */
static void tirar_env_online_previo(void) {
    for (int encontrado = 1; encontrado;) {
        encontrado = 0;
        for (char **e = environ; e && *e; e++) {
            if (!clave_online(*e)) continue;
            const char *eq = strchr(*e, '=');
            size_t n = eq ? (size_t)(eq - *e) : strlen(*e);
            char *clave = strndup(*e, n);
            if (!clave) return;
            fprintf(stderr, "[arranque] env %s ya estaba en el proceso: "
                            "tirado (las claves online son del launcher)\n", clave);
            int rc = unsetenv(clave);
            free(clave);
            if (rc) return;
            encontrado = 1;
            break;   /* unsetenv mueve environ: buscar de nuevo */
        }
    }
}

/* env.txt del jugador: KEY=VALUE por línea, # comenta, la última
 * gana (setenv con overwrite, como nxlaunch.c). Protegidas y online
 * se saltan con nota en el log, nunca en silencio. */
static void aplicar_env_txt(const char *env_txt) {
    if (vacio(env_txt)) return;
    char *copia = strdup(env_txt);
    if (!copia) return;
    char *save = NULL;
    for (char *linea = strtok_r(copia, "\n", &save); linea;
         linea = strtok_r(NULL, "\n", &save)) {
        while (*linea == ' ' || *linea == '\t' || *linea == '\r') linea++;
        size_t n = strlen(linea);
        while (n && (linea[n - 1] == '\r' || linea[n - 1] == ' ' || linea[n - 1] == '\t'))
            linea[--n] = '\0';
        if (!*linea || *linea == '#') continue;
        char *eq = strchr(linea, '=');
        if (!eq || eq == linea) {
            fprintf(stderr, "[arranque] env.txt: línea sin KEY=VALUE, saltada: %s\n", linea);
            continue;
        }
        *eq = '\0';
        const char *clave = linea, *valor = eq + 1;
        if (clave_online(clave)) {
            fprintf(stderr, "[arranque] env.txt: %s no se toma de un archivo "
                            "(las claves online son del launcher)\n", clave);
            continue;
        }
        if (clave_protegida(clave)) {
            fprintf(stderr, "[arranque] env.txt: %s lo pone el launcher, "
                            "la línea del jugador no lo pisa\n", clave);
            continue;
        }
        setenv(clave, valor, 1);
        registrar_env(clave, valor);
    }
    free(copia);
}

/* Log del host a archivo, como main.m (freopen a Documents/log.txt,
 * line-buffered) y nxlaunch.c (dup2 a 1 y 2): nada se pierde si el
 * proceso muere, y el log sobrevive para compartirlo. Una sola vez. */
static int abrir_registro(const char *ruta) {
    static _Atomic int abierto;
    if (atomic_load(&abierto)) return 0;
    /* El anterior se guarda como .prev, como log.prev.txt de main.m. */
    char prev[1024];
    if (snprintf(prev, sizeof prev, "%s.prev", ruta) < (int)sizeof prev) {
        unlink(prev);
        rename(ruta, prev);
    }
    int fd = open(ruta, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND | O_CLOEXEC, 0644);
    /* Si open falla no se marca abierto: un reintento tras crear la
     * carpeta del log debe poder abrirlo (antes el primer fallo
     * envenenaba el log para todo el proceso). */
    if (fd < 0) return -1;
    fflush(stdout);
    fflush(stderr);
    if (dup2(fd, 1) < 0 || dup2(fd, 2) < 0) {
        if (fd > 2) close(fd);
        return -1;
    }
    atomic_store(&abierto, 1);
    if (fd > 2) close(fd);
    setvbuf(stdout, NULL, _IOLBF, 0);
    setvbuf(stderr, NULL, _IOLBF, 0);
    return 0;
}

static pn_arranque_resultado_t preparar_interno(const pn_arranque_params_t *p,
                                                char *error, size_t capacidad_error) {
    char motivo[512];
    if (!p)
        return rechazar(PN_ARRANQUE_ARGUMENTO_INVALIDO,
                        "Faltan los datos del juego que se quiere lanzar.",
                        error, capacidad_error);
    pthread_mutex_lock(&g_mu);
    pn_arranque_estado_t estado = g_estado;
    pthread_mutex_unlock(&g_mu);
    /* TERMINADO también: el host no se rearranca en el mismo proceso
     * (estado residual de módulos/env/señales entre títulos); el hilo
     * del host sale del proceso tras terminar, pero entre el retorno
     * y el _exit no debe colarse una segunda preparación. */
    if (estado == PN_ARRANQUE_PREPARADO || estado == PN_ARRANQUE_EN_MARCHA ||
        estado == PN_ARRANQUE_TERMINADO)
        return rechazar(PN_ARRANQUE_YA_PREPARADO,
                        "Ya hay un juego preparado en este proceso: el host "
                        "corre un juego por proceso, como en Android. Cierra "
                        "la app para lanzar otro.",
                        error, capacidad_error);
    if (vacio(p->title_id) || vacio(p->directorio_pack) ||
        vacio(p->romfs) || vacio(p->ruta_perfil))
        return rechazar(PN_ARRANQUE_ARGUMENTO_INVALIDO,
                        "Falta el title ID, la carpeta del pack construido, "
                        "el RomFS o el perfil del juego.",
                        error, capacidad_error);
    /* Validación antes de comprometer el proceso: lo que falte se
     * dice aquí en español, no con un die() en la precarga. */
    if (!es_directorio(p->directorio_pack)) {
        snprintf(motivo, sizeof motivo,
                 "La carpeta del pack construido no existe: %s. Construye "
                 "el juego antes de jugar.", p->directorio_pack);
        return rechazar(PN_ARRANQUE_FALTA_ARCHIVO, motivo, error, capacidad_error);
    }
    if (!pack_tiene_main(p->directorio_pack)) {
        snprintf(motivo, sizeof motivo,
                 "El pack no trae main.patched.bin ni pack.tsv: %s no es "
                 "un juego construido para iOS (un pack de Android no "
                 "vale: el rewriter es --target apple).", p->directorio_pack);
        return rechazar(PN_ARRANQUE_FALTA_ARCHIVO, motivo, error, capacidad_error);
    }
    if (!es_archivo_no_vacio(p->ruta_perfil)) {
        snprintf(motivo, sizeof motivo,
                 "Falta el perfil del juego (%s): sin DM_PROFILE_PATH el "
                 "host genérico no arranca. Llega con el kit/construcción.",
                 p->ruta_perfil);
        return rechazar(PN_ARRANQUE_FALTA_ARCHIVO, motivo, error, capacidad_error);
    }
    /* DM_ROMFS puede ser especificación (nup:/nsp:/…:), no ruta. */
    if (!strchr(p->romfs, ':') && !es_directorio(p->romfs) &&
        !es_archivo_no_vacio(p->romfs)) {
        snprintf(motivo, sizeof motivo,
                 "El RomFS del juego no existe: %s.", p->romfs);
        return rechazar(PN_ARRANQUE_FALTA_ARCHIVO, motivo, error, capacidad_error);
    }
    if (!vacio(p->ruta_claves) && !es_archivo_no_vacio(p->ruta_claves)) {
        snprintf(motivo, sizeof motivo,
                 "Las claves (prod.keys) no están en %s.", p->ruta_claves);
        return rechazar(PN_ARRANQUE_FALTA_ARCHIVO, motivo, error, capacidad_error);
    }
    if (!vacio(p->ruta_mapa_shaders) && !es_archivo_no_vacio(p->ruta_mapa_shaders))
        fprintf(stderr, "[arranque] aviso: DM_NVN_SHMAP apunta a un archivo "
                        "que no existe (%s); el backend Metal lo dirá al "
                        "cargar shaders\n", p->ruta_mapa_shaders);

    /* Carpetas del juego, como boot_env/GameActivity (mkdirs). */
    const char *carpetas[] = {p->directorio_guardado, p->directorio_temporal,
                              p->directorio_raiz, p->directorio_aoc,
                              p->directorio_msl};
    for (size_t i = 0; i < sizeof carpetas / sizeof *carpetas; i++) {
        if (vacio(carpetas[i])) continue;
        if (crear_directorio(carpetas[i]) != 0) {
            snprintf(motivo, sizeof motivo,
                     "No se pudo crear la carpeta %s (%s).",
                     carpetas[i], strerror(errno));
            return rechazar(PN_ARRANQUE_FALTA_ARCHIVO, motivo, error, capacidad_error);
        }
    }

    /* Límite de descriptores: iOS arranca en 256 y el host lo sube a
     * 4096 en peanuts_host_main, pero la precarga (que abre módulos,
     * RomFS y cachés) corre antes que main: sin esto la precarga y el
     * packer comparten los 256 con la biblioteca. Mismo tope que main. */
    {
        struct rlimit rl;
        if (!getrlimit(RLIMIT_NOFILE, &rl) && rl.rlim_cur < 4096) {
            rl.rlim_cur = rl.rlim_max < 4096 ? rl.rlim_max : 4096;
            if (setrlimit(RLIMIT_NOFILE, &rl) != 0)
                fprintf(stderr, "[arranque] aviso: no se pudo subir el límite de descriptores (%s)\n",
                        strerror(errno));
        }
    }

    /* Log primero: todo lo que sigue queda registrado. */
    if (!vacio(p->ruta_registro) && abrir_registro(p->ruta_registro) != 0)
        fprintf(stderr, "[arranque] aviso: no se pudo abrir el log %s (%s); "
                        "el host escribe en la consola\n",
                p->ruta_registro, strerror(errno));
    fprintf(stderr, "[arranque] juego %s, pack %s\n", p->title_id, p->directorio_pack);

    tirar_env_online_previo();

    /* Rutas del launcher primero… */
    fijar_env("DM_ROMFS", p->romfs);
    fijar_env("DM_SAVE", p->directorio_guardado);
    fijar_env("DM_TEMP", p->directorio_temporal);
    fijar_env("DM_ROOT", p->directorio_raiz);
    fijar_env("DM_AOC_DIR", p->directorio_aoc);
    fijar_env("DM_PROFILE_PATH", p->ruta_perfil);
    /* Android pasa DM_PROFILE_SEED="" cuando no hay semilla: el host
     * lo distingue de no fijado solo en el log; se hace igual. */
    setenv("DM_PROFILE_SEED", p->ruta_semilla ? p->ruta_semilla : "", 1);
    registrar_env("DM_PROFILE_SEED", p->ruta_semilla ? p->ruta_semilla : "");
    fijar_env("DM_NX_KEYS", p->ruta_claves);
    fijar_env("DM_MSL_DIR", p->directorio_msl);
    fijar_env("DM_NVN_SHMAP", p->ruta_mapa_shaders);
    fijar_env("DM_FONT_DIR", p->directorio_fuentes);
    fijar_env("HOME", p->directorio_casa);
    fijar_env("TMPDIR", p->directorio_tmp);

    /* …y el env.txt del jugador al final, que gana salvo protegidas.
     * Ahí van los DM_* de ajustes (fps, present, thermal cap del
     * perfil ya fusionado por Swift): 120 Hz solo si el perfil/ajuste
     * lo pide (DM_PRESENT_HZ=120 + DM_VSYNC_HZ=120, como fpsModeEnv
     * de Android), nunca forzado aquí. */
    aplicar_env_txt(p->env_txt);

    if (p->hz_pantalla > 0) {
        const char *present = getenv("DM_PRESENT_HZ");
        int hz = present ? atoi(present) : 60;
        fprintf(stderr, "[arranque] pantalla %d Hz, DM_PRESENT_HZ=%d%s\n",
                p->hz_pantalla, hz,
                hz > p->hz_pantalla
                    ? " (por encima de la pantalla: el display link manda)"
                    : "");
    }

    if (!vacio(p->directorio_trabajo) && chdir(p->directorio_trabajo) != 0)
        fprintf(stderr, "[arranque] aviso: chdir %s: %s\n",
                p->directorio_trabajo, strerror(errno));

    /* strdup antes de comprometer el estado: si falla, el estado no
     * debe quedar PREPARADO con argv a NULL (front_ios_boot_ok diría
     * que sí y el host arrancaría con un argumento nulo). */
    char *argv0 = strdup("peanuts"), *argv1 = strdup(p->directorio_pack);
    if (!argv0 || !argv1) {
        free(argv0); free(argv1);
        return rechazar(PN_ARRANQUE_ARGUMENTO_INVALIDO,
                        "Sin memoria para preparar el arranque.",
                        error, capacidad_error);
    }
    pthread_mutex_lock(&g_mu);
    /* El argv anterior NO se libera: si un intento anterior llegó a
     * precargar y luego quedó en ERROR (p. ej. falló crear el hilo),
     * su hilo de precarga puede seguir leyendo esas cadenas; liberarlas
     * era un use-after-free en el reintento. Son dos cadenas por
     * proceso, como el resto del estado de un juego por proceso. */
    g_argv[0] = argv0;
    g_argv[1] = argv1;
    g_argv[2] = NULL;
    g_estado = PN_ARRANQUE_PREPARADO;
    g_mensaje[0] = '\0';
    pthread_mutex_unlock(&g_mu);

    /* Precarga en segundo plano con los mismos argumentos que luego
     * recibe peanuts_host_main (main.c lo exige item a item): carga
     * de módulos en paralelo con presentar la ventana, como main.m.
     * El entorno ya está fijado, que es lo que la precarga lee. */
    dm_host_preload_start(2, g_argv);
    fprintf(stderr, "[arranque] precarga del host en marcha; "
                    "presenta la ventana del juego\n");
    escribir_error(error, capacidad_error, "");
    return PN_ARRANQUE_OK;
}

pn_arranque_resultado_t pn_arranque_preparar(const pn_arranque_params_t *p,
                                             char *error, size_t capacidad_error) {
    if (atomic_exchange(&g_preparando, 1))
        return rechazar(PN_ARRANQUE_YA_PREPARADO,
                        "Ya se está preparando un juego en este proceso.",
                        error, capacidad_error);
    pn_arranque_resultado_t r = preparar_interno(p, error, capacidad_error);
    atomic_store(&g_preparando, 0);
    return r;
}

pn_arranque_estado_t pn_arranque_estado(void) {
    pthread_mutex_lock(&g_mu);
    pn_arranque_estado_t e = g_estado;
    pthread_mutex_unlock(&g_mu);
    return e;
}

const char *pn_arranque_estado_texto(void) {
    switch (pn_arranque_estado()) {
        case PN_ARRANQUE_SIN_PREPARAR: return "Sin juego preparado";
        case PN_ARRANQUE_PREPARADO:    return "Juego preparado, cargando";
        case PN_ARRANQUE_EN_MARCHA:    return "Juego en marcha";
        case PN_ARRANQUE_TERMINADO:    return "El juego terminó";
        case PN_ARRANQUE_ERROR:        return "No se pudo preparar el juego";
    }
    return "Estado desconocido";
}

const char *pn_arranque_mensaje(void) {
    /* Copia por hilo bajo el mutex: devolver g_mensaje tal cual dejaba
     * al llamante leyendo la cadena mientras rechazar() la reescribe
     * en otro hilo (lectura rasgada). El puntero vale hasta la
     * siguiente llamada en este hilo. */
    static _Thread_local char copia[512];
    pthread_mutex_lock(&g_mu);
    snprintf(copia, sizeof copia, "%s", g_mensaje);
    pthread_mutex_unlock(&g_mu);
    return copia;
}

int pn_arranque_codigo_salida(void) {
    pthread_mutex_lock(&g_mu);
    int rc = g_codigo_salida;
    pthread_mutex_unlock(&g_mu);
    return rc;
}

void *pn_arranque_vista_raiz(void) {
    if (pn_arranque_estado() == PN_ARRANQUE_SIN_PREPARAR ||
        pn_arranque_estado() == PN_ARRANQUE_ERROR)
        return NULL;
    return front_ios_root();
}

void pn_arranque_evento_foco(int evento) {
    pthread_mutex_lock(&g_mu);
    g_ultimo_foco = evento;
    pthread_mutex_unlock(&g_mu);
    /* front_ios_focus_event ignora hasta que hay capa Metal; el
     * evento queda registrado arriba para el log de la UI. */
    front_ios_focus_event(evento);
}

void pn_arranque_nota(const char *linea) {
    if (linea) fprintf(stderr, "[arranque] %s\n", linea);
}

int pn_arranque_hz_pantalla(void) { return front_screen_max_fps(); }

pn_arranque_resultado_t pn_arranque_parar(char *error, size_t capacidad_error) {
    if (pn_arranque_estado() != PN_ARRANQUE_EN_MARCHA &&
        pn_arranque_estado() != PN_ARRANQUE_PREPARADO) {
        escribir_error(error, capacidad_error,
                       "No hay ningún juego en marcha que parar.");
        return PN_ARRANQUE_NO_PREPARADO;
    }
    fprintf(stderr, "[arranque] parada pedida: salida limpia del host\n");
    fflush(stderr);
    dm_host_shutdown("parada desde la biblioteca");   /* no vuelve: _exit(0) */
    return PN_ARRANQUE_OK;                            /* inalcanzable */
}

/* ---- Lo que front_ios.m espera de su main.m (definiciones fuertes) ---- */

int front_ios_boot_ok(void) {
    pn_arranque_estado_t e = pn_arranque_estado();
    return e == PN_ARRANQUE_PREPARADO || e == PN_ARRANQUE_EN_MARCHA;
}

const char *front_ios_boot_message(void) {
    const char *m = pn_arranque_mensaje();
    return m[0] ? m : NULL;
}

static void *hilo_host(void *arg) {
    (void)arg;
    /* Pila alterna de señales para que el crash se imprima también
     * en este hilo (main.m boot_thread). */
    static char alt[65536];
    stack_t ss = {.ss_sp = alt, .ss_size = sizeof alt};
    sigaltstack(&ss, NULL);
    fprintf(stderr, "[arranque] peanuts_host_main en su hilo (64 MiB de pila)\n");
    int rc = peanuts_host_main(2, g_argv);
    fprintf(stderr, "[arranque] peanuts_host_main volvió con %d: el juego terminó\n", rc);
    pthread_mutex_lock(&g_mu);
    g_codigo_salida = rc;
    g_estado = PN_ARRANQUE_TERMINADO;
    pthread_mutex_unlock(&g_mu);
    /* Como nxlaunch.c: el host no se puede arrancar dos veces en un
     * proceso; al terminar el juego, el proceso termina con él. Se
     * da un margen al log antes de salir. */
    struct timespec ts = {0, 300000000};
    nanosleep(&ts, NULL);
    _exit(rc);
    return NULL;
}

/* Llamado por DmRootVC.startGame cuando la ventana y la capa Metal ya
 * existen (front_ios.m): sesión de audio corta y a jugar, como
 * main.m. Una sola vez por proceso. */
void front_ios_boot(void) {
    if (!front_ios_boot_ok()) {
        fprintf(stderr, "[arranque] front_ios_boot sin juego preparado: "
                        "el host no arranca\n");
        return;
    }
    if (atomic_exchange(&g_hilo_lanzado, 1)) return;
    front_ios_audio_session();
    /* EN_MARCHA antes de crear el hilo: un host que terminara al
     * instante ponía TERMINADO y este hilo lo pisaba a EN_MARCHA. */
    pthread_mutex_lock(&g_mu);
    g_estado = PN_ARRANQUE_EN_MARCHA;
    pthread_mutex_unlock(&g_mu);
    pthread_attr_t a;
    pthread_attr_init(&a);
    pthread_attr_setstacksize(&a, 64u << 20);   /* el guest corre en este hilo */
    pthread_t t;
    int rc = pthread_create(&t, &a, hilo_host, NULL);
    pthread_attr_destroy(&a);
    if (rc != 0) {
        fprintf(stderr, "[arranque] no se pudo crear el hilo del host: %s\n",
                strerror(rc));
        pthread_mutex_lock(&g_mu);
        g_estado = PN_ARRANQUE_ERROR;
        snprintf(g_mensaje, sizeof g_mensaje,
                 "No se pudo crear el hilo del juego (%s).", strerror(rc));
        pthread_mutex_unlock(&g_mu);
        /* Sin esto, un reintento que preparara bien nunca arrancaba:
         * g_hilo_lanzado quedaba a 1 y front_ios_boot volvía en
         * silencio con el juego preparado para siempre. */
        atomic_store(&g_hilo_lanzado, 0);
        return;
    }
    pthread_detach(t);
}
