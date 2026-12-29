#include "PeanutsMotor.h"
#include "ArranqueHost.h"

#include <errno.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <libkern/OSCacheControl.h>
#include <mach/mach.h>
#if !TARGET_OS_OSX
#include <os/proc.h>   /* os_proc_available_memory: iOS/tvOS/watchOS/visionOS */
#endif
#endif

/*
 * Puente Swift<->motor (tandas 5-6, estado veraz y sonda después).
 *
 * El motor entero ya enlaza en el target PeanutsMotor (núcleo C de
 * Peanuts 0.2.3 + mitad Apple/Metal de nxnative + terceros, shim
 * gpb_*->mtl_* reconciliado con traductor de records). Lo que este
 * puente aún no hace es arrancar el host ni el packer desde la app:
 * eso exige cablear directorio_pack/env.txt al arranque real
 * (peanuts_host_main). Hasta entonces el estado es
 * ENLAZADO_SIN_ARRANQUE y construir/lanzar devuelven
 * PN_MOTOR_SIN_ARRANQUE con el motivo exacto, sin fingir resultados.
 * r27: pn_motor_aplicar_env se retiró (sin llamadores; solo guardaba
 * el env en la lista de ámbitos y decía que el arranque real no
 * estaba cableado, ya falso: el env.txt real entra por
 * pn_arranque_preparar). guardar_env queda para construir/lanzar.
 * Sí son reales: versión, estado, env guardado por ámbito (global y
 * por title ID, sin pisarse), registro y la sonda JIT/memoria.
 */

static const char *const kMotivoSinArranque =
    "El motor ya enlaza en la app, pero el arranque del host/packer "
    "desde este puente aún no está cableado (falta conectar el "
    "directorio del pack y el env.txt al arranque real). No se ha "
    "construido ni lanzado nada.";

/* env.txt por ámbito y registro. Todo bajo g_mu. */
static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;

struct env_ambito {
    char *title_id;   /* NULL = ámbito global */
    char *env;
    struct env_ambito *siguiente;
};
static struct env_ambito *g_envs;

static char g_registro[8192];
static size_t g_registro_n;

/* La línea se capa al tamaño del buffer antes de copiar: una línea
 * más larga que el registro entero entra truncada, nunca desborda. */
static void registrar(const char *linea) {
    if (!linea) return;
    size_t n = strlen(linea);
    if (n > sizeof g_registro - 1) n = sizeof g_registro - 1;
    pthread_mutex_lock(&g_mu);
    if (g_registro_n + n >= sizeof g_registro) g_registro_n = 0;
    memcpy(g_registro + g_registro_n, linea, n);
    g_registro_n += n;
    g_registro[g_registro_n] = '\0';
    pthread_mutex_unlock(&g_mu);
}

static int vacio(const char *texto) {
    return texto == NULL || texto[0] == '\0';
}

/* Guarda el env en su ámbito (global si title_id vacío); los demás
 * ámbitos no se tocan. env_txt NULL limpia solo ese ámbito. */
static void guardar_env(const char *title_id, const char *env_txt) {
    const char *clave = vacio(title_id) ? NULL : title_id;
    pthread_mutex_lock(&g_mu);
    struct env_ambito **p = &g_envs;
    while (*p) {
        int mismo = (clave == NULL && (*p)->title_id == NULL) ||
                    (clave != NULL && (*p)->title_id != NULL &&
                     strcmp(clave, (*p)->title_id) == 0);
        if (mismo) break;
        p = &(*p)->siguiente;
    }
    if (!*p) {
        *p = calloc(1, sizeof **p);
        if (!*p) { pthread_mutex_unlock(&g_mu); return; }
        (*p)->title_id = clave ? strdup(clave) : NULL;
        if (clave && !(*p)->title_id) {
            /* Sin duplicar la clave el nodo parecería el ámbito global
             * y pisaría su env: mejor no guardar nada. */
            free(*p); *p = NULL;
            pthread_mutex_unlock(&g_mu); return;
        }
    }
    if (env_txt) {
        char *copia = strdup(env_txt);
        if (!copia) { pthread_mutex_unlock(&g_mu); return; }  /* el anterior queda */
        free((*p)->env);
        (*p)->env = copia;
    } else {
        free((*p)->env);
        (*p)->env = NULL;
    }
    pthread_mutex_unlock(&g_mu);
}

static void escribir_error(char *error, size_t capacidad, const char *texto) {
    if (error == NULL || capacidad == 0) {
        return;
    }
    size_t longitud = strlen(texto);
    if (longitud >= capacidad) {
        longitud = capacidad - 1;
    }
    memcpy(error, texto, longitud);
    error[longitud] = '\0';
}

const char *pn_motor_version_original(void) {
    return "0.2.3-1";
}

const char *pn_motor_version_puente(void) {
    return "2";
}

pn_motor_estado_t pn_motor_estado(void) {
    /* El arranque ya está cableado (ArranqueHost): el estado es el
     * del host, no un «enlazado sin arranque» fijo. */
    switch (pn_arranque_estado()) {
        case PN_ARRANQUE_EN_MARCHA: return PN_MOTOR_ESTADO_EN_MARCHA;
        case PN_ARRANQUE_ERROR: return PN_MOTOR_ESTADO_ERROR;
        case PN_ARRANQUE_PREPARADO:
        case PN_ARRANQUE_TERMINADO:
        case PN_ARRANQUE_SIN_PREPARAR:
        default: return PN_MOTOR_ESTADO_LISTO;
    }
}

const char *pn_motor_estado_texto(void) {
    if (pn_arranque_estado() == PN_ARRANQUE_SIN_PREPARAR)
        return "Motor enlazado y listo para jugar";
    return pn_arranque_estado_texto();
}

pn_motor_resultado_t pn_motor_construir(const char *title_id,
                                        const char *directorio_pack,
                                        const char *env_txt,
                                        char *error,
                                        size_t capacidad_error) {
    (void)directorio_pack;
    guardar_env(title_id, env_txt);
    char linea[160];
    snprintf(linea, sizeof linea,
             "[puente] construir pedido (%s); arranque aún no cableado\n",
             vacio(title_id) ? "todo" : title_id);
    registrar(linea);
    escribir_error(error, capacidad_error, kMotivoSinArranque);
    return PN_MOTOR_SIN_ARRANQUE;
}

pn_motor_resultado_t pn_motor_lanzar(const char *title_id,
                                     const char *directorio_pack,
                                     const char *env_txt,
                                     char *error,
                                     size_t capacidad_error) {
    (void)directorio_pack;
    /* Validar antes de guardar: un lanzamiento sin title ID no pisa
     * el env guardado de ningún ámbito. */
    if (vacio(title_id)) {
        registrar("[puente] lanzar rechazado: falta el title ID\n");
        escribir_error(error, capacidad_error,
                       "Falta el title ID del juego que se quiere lanzar.");
        return PN_MOTOR_ARGUMENTO_INVALIDO;
    }
    guardar_env(title_id, env_txt);
    /* Lanzar de verdad exige RomFS, perfil y rutas del contenedor,
     * que esta firma no trae: la vía real es pn_arranque_preparar
     * (VentanaJuego.swift) y presentar la ventana del juego. Aquí no
     * se finge un lanzamiento con solo el title ID. */
    char linea[160];
    snprintf(linea, sizeof linea,
             "[puente] lanzar pedido (%s) sin rutas: falta preparar el arranque\n",
             title_id);
    registrar(linea);
    escribir_error(error, capacidad_error,
                   "Para jugar hay que preparar el arranque con el pack, "
                   "el RomFS y el perfil del juego (botón Jugar de la "
                   "página del juego).");
    return PN_MOTOR_SIN_ARRANQUE;
}

pn_motor_resultado_t pn_motor_parar(char *error, size_t capacidad_error) {
    /* Parada segura real: salida limpia del host (no vuelve si hay
     * juego en marcha, como en el original). */
    registrar("[puente] parar pedido\n");
    pn_arranque_resultado_t r = pn_arranque_parar(error, capacidad_error);
    return r == PN_ARRANQUE_OK ? PN_MOTOR_OK : PN_MOTOR_NO_EN_MARCHA;
}

size_t pn_motor_registro(char *buffer, size_t capacidad) {
    pthread_mutex_lock(&g_mu);
    size_t longitud = g_registro_n;
    if (buffer != NULL && capacidad > 0) {
        size_t copiar = longitud;
        if (copiar >= capacidad) copiar = capacidad - 1;
        memcpy(buffer, g_registro, copiar);
        buffer[copiar] = '\0';
    }
    pthread_mutex_unlock(&g_mu);
    return longitud;
}

/* ---- Sonda JIT/memoria ----
 * mmap RW -> escribir una función generada (mov w0,#42; ret) ->
 * mprotect RX -> invalidar icache -> ejecutarla y comprobar el 42;
 * aparte, alias vm_remap RW del mismo contenido. Cada paso deja
 * veredicto: si mprotect se deniega no se ejecuta nada, y la
 * ejecución va tras sigsetjmp con manejadores de SIGBUS/SIGSEGV para
 * que un fallo al ejecutar sea un veredicto, no la muerte del proceso
 * (un SIGKILL de firma de código no se puede interceptar, pero ese
 * camino lo corta antes el mprotect denegado). La sonda se serializa
 * con su propio mutex por los manejadores de señal, y su resultado
 * ejecutable se cachea: repetirla con el juego en marcha sustituiría
 * los manejadores de crash/dirty del host durante la ventana de la
 * prueba, y un fallo de otro hilo caería en el manejador de la sonda.
 * La memoria sí se remide en cada llamada. */
static pthread_mutex_t g_sonda_mu = PTHREAD_MUTEX_INITIALIZER;
static sigjmp_buf g_sonda_salto;
static volatile sig_atomic_t g_sonda_armada;
/* Hilo dueño y manejadores previos: la ventana de la sonda sustituye
 * SIGBUS/SIGSEGV de todo el proceso, y un fallo de OTRO hilo en esa
 * ventana no debe saltar al sigjmp_buf de la sonda (UB: saltaría en el
 * hilo ajeno con la pila de este) ni morir en _exit tapando la cadena
 * crash/dirty del host. Solo el hilo sonda salta; el resto se entrega
 * al manejador previo como si la sonda no estuviera. */
static pthread_t g_sonda_hilo;
static struct sigaction g_sonda_previa_bus, g_sonda_previa_segv;

static void sonda_manejador(int sig, siginfo_t *info, void *ctx) {
    if (g_sonda_armada && pthread_equal(pthread_self(), g_sonda_hilo))
        siglongjmp(g_sonda_salto, 1);
    const struct sigaction *previa =
        sig == SIGBUS ? &g_sonda_previa_bus : &g_sonda_previa_segv;
    /* r83: SIG_DFL/SIG_IGN viven en la misma unión que sa_sigaction y
     * pueden venir con SA_SIGINFO puesto: mirando la bandera primero,
     * un previo SIG_DFL se tragaba el fallo ajeno (el hilo volvía a
     * la instrucción que falló y re-fallaba en bucle) y un SIG_IGN se
     * llamaba como función en la dirección 1. */
    if (previa->sa_handler == SIG_IGN) return;
    if ((previa->sa_flags & SA_SIGINFO) && previa->sa_sigaction) {
        previa->sa_sigaction(sig, info, ctx);
        return;
    }
    if (previa->sa_handler && previa->sa_handler != SIG_DFL) {
        previa->sa_handler(sig);
        return;
    }
    /* Sin manejador previo: restaurar el defecto y re-disparar, para
     * que el fallo ajeno muera como habría muerto sin sonda. */
    signal(sig, SIG_DFL);
    raise(sig);
    _exit(128 + sig);
}

static void sonda_detalle(pn_motor_sonda_t *s, const char *motivo) {
    snprintf(s->detalle, sizeof s->detalle,
             "JIT ejecutable: %s; alias RW: %s; memoria disponible: "
             "%llu MiB; huella física: %llu MiB%s%s",
             s->ejecutar ? "sí" : "no",
             s->alias_rw ? "sí" : "no",
             (unsigned long long)(s->memoria_disponible >> 20),
             (unsigned long long)(s->huella_fisica >> 20),
             motivo && *motivo ? ". " : "",
             motivo ? motivo : "");
}

static int g_sonda_cache_ok;
static pn_motor_sonda_t g_sonda_cache;
static char g_sonda_cache_motivo[160];

pn_motor_resultado_t pn_motor_sonda(pn_motor_sonda_t *salida) {
    if (!salida) return PN_MOTOR_ARGUMENTO_INVALIDO;
    memset(salida, 0, sizeof *salida);
    char motivo[160] = "";

    pthread_mutex_lock(&g_sonda_mu);

    long pg = sysconf(_SC_PAGESIZE);
    size_t pagina = pg > 0 ? (size_t)pg : 16384;

    if (g_sonda_cache_ok) {
        /* Solo se cachea el veredicto ejecutable (JIT + alias): la
         * memoria de abajo se remide siempre. */
        salida->mmap_rw = g_sonda_cache.mmap_rw;
        salida->mprotect_rx = g_sonda_cache.mprotect_rx;
        salida->ejecutar = g_sonda_cache.ejecutar;
        salida->alias_rw = g_sonda_cache.alias_rw;
        snprintf(motivo, sizeof motivo, "%s", g_sonda_cache_motivo);
        goto memoria;
    }

    /* 1) mmap RW + función generada + mprotect RX + icache + ejecutar
     * y comprobar su retorno: un `ret` pelado también «funcionaría»
     * si la página contuviera ceros interpretados o no se hubiera
     * escrito de verdad; el 42 prueba escritura, sellado e icache. */
    uint8_t *p = mmap(NULL, pagina, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) {
        snprintf(motivo, sizeof motivo, "mmap RW denegado (%s)",
                 strerror(errno));
    } else {
        salida->mmap_rw = 1;
#if defined(__aarch64__)
        uint32_t fn[2] = {0x52800540u, 0xd65f03c0u};   /* mov w0,#42; ret */
        memcpy(p, fn, sizeof fn);
#elif defined(__x86_64__)
        uint8_t fn[6] = {0xb8, 42, 0, 0, 0, 0xc3};     /* mov eax,42; ret */
        memcpy(p, fn, sizeof fn);
#else
        snprintf(motivo, sizeof motivo,
                 "arquitectura sin `ret` conocido para la sonda");
#endif
#if defined(__aarch64__) || defined(__x86_64__)
        if (mprotect(p, pagina, PROT_READ | PROT_EXEC) != 0) {
            snprintf(motivo, sizeof motivo,
                     "mprotect RX denegado (%s): sin JIT ejecutable",
                     strerror(errno));
        } else {
            salida->mprotect_rx = 1;
#if defined(__APPLE__)
            sys_icache_invalidate(p, pagina);
#else
            __builtin___clear_cache((char *)p, (char *)p + pagina);
#endif
            struct sigaction sa, vieja_bus, vieja_segv;
            memset(&sa, 0, sizeof sa);
            sa.sa_sigaction = sonda_manejador;
            sa.sa_flags = SA_SIGINFO;
            sigemptyset(&sa.sa_mask);
            g_sonda_hilo = pthread_self();
            /* Previas consultadas ANTES de instalar: instalando y
             * copiando después había una ventana con el manejador de
             * la sonda puesto y g_sonda_previa_* aún con el valor de
             * la sonda anterior (o cero): un fallo de otro hilo ahí
             * se entregaba a un manejador que ya no era el vigente. */
            sigaction(SIGBUS, NULL, &vieja_bus);
            sigaction(SIGSEGV, NULL, &vieja_segv);
            g_sonda_previa_bus = vieja_bus;
            g_sonda_previa_segv = vieja_segv;
            if (sigaction(SIGBUS, &sa, NULL) != 0 ||
                sigaction(SIGSEGV, &sa, NULL) != 0) {
                /* Sin manejadores no se ejecuta: sería morir, no veredicto.
                 * Restaurar solo el que quedó nuestro, como abajo: el
                 * otro pudo cambiarlo el host entre medias. */
                struct sigaction actual;
                if (sigaction(SIGBUS, NULL, &actual) == 0 &&
                    (actual.sa_flags & SA_SIGINFO) &&
                    actual.sa_sigaction == sonda_manejador)
                    sigaction(SIGBUS, &vieja_bus, NULL);
                if (sigaction(SIGSEGV, NULL, &actual) == 0 &&
                    (actual.sa_flags & SA_SIGINFO) &&
                    actual.sa_sigaction == sonda_manejador)
                    sigaction(SIGSEGV, &vieja_segv, NULL);
                snprintf(motivo, sizeof motivo,
                         "no se pudieron instalar los manejadores de la sonda");
                munmap(p, pagina);
                goto alias;
            }
            g_sonda_armada = 1;
            if (sigsetjmp(g_sonda_salto, 1) == 0) {
                int valor = ((int (*)(void))(void *)p)();
                salida->ejecutar = valor == 42;
                if (!salida->ejecutar)
                    snprintf(motivo, sizeof motivo,
                             "la función generada devolvió %d, no 42: "
                             "la página RX no contiene lo escrito", valor);
            } else {
                snprintf(motivo, sizeof motivo,
                         "ejecutar la página RX falló con señal: "
                         "sin JIT ejecutable");
            }
            g_sonda_armada = 0;
            /* Restaurar solo si sigue siendo el nuestro: si el host
             * instaló su cadena durante la ventana, restaurar la
             * previa la borraba (crash/dirty sin manejador). */
            struct sigaction actual;
            if (sigaction(SIGBUS, NULL, &actual) == 0 &&
                (actual.sa_flags & SA_SIGINFO) &&
                actual.sa_sigaction == sonda_manejador)
                sigaction(SIGBUS, &vieja_bus, NULL);
            if (sigaction(SIGSEGV, NULL, &actual) == 0 &&
                (actual.sa_flags & SA_SIGINFO) &&
                actual.sa_sigaction == sonda_manejador)
                sigaction(SIGSEGV, &vieja_segv, NULL);
        }
#endif
        munmap(p, pagina);
    }

alias:
    /* 2) Alias vm_remap RW: escribir por el alias se ve en el origen. */
#if defined(__APPLE__)
    uint8_t *origen = mmap(NULL, pagina, PROT_READ | PROT_WRITE,
                           MAP_PRIVATE | MAP_ANON, -1, 0);
    if (origen != MAP_FAILED) {
        vm_address_t alias = 0;
        vm_prot_t cur = 0, max = 0;
        kern_return_t kr = vm_remap(mach_task_self(), &alias,
                                    (vm_size_t)pagina, 0,
                                    VM_FLAGS_ANYWHERE, mach_task_self(),
                                    (vm_address_t)origen, FALSE,
                                    &cur, &max, VM_INHERIT_NONE);
        if (kr == KERN_SUCCESS &&
            vm_protect(mach_task_self(), alias, (vm_size_t)pagina, FALSE,
                       VM_PROT_READ | VM_PROT_WRITE) == KERN_SUCCESS) {
            /* Por vm_write, no desreferenciando el alias: si el alias
             * no fuera escribible de verdad, el toque directo era un
             * SIGBUS sin manejador (muerte) en vez de un veredicto. */
            uint8_t marca = 0x5a;
            if (vm_write(mach_task_self(), alias, (vm_offset_t)&marca, 1)
                    == KERN_SUCCESS)
                salida->alias_rw = origen[0] == 0x5a;
        }
        if (alias) vm_deallocate(mach_task_self(), alias, (vm_size_t)pagina);
        munmap(origen, pagina);
    }
    if (!salida->alias_rw && !*motivo)
        snprintf(motivo, sizeof motivo, "alias vm_remap RW no disponible");
#endif

    /* Solo se cachea el éxito (o el fallo con el juego ya en marcha,
     * cuando repetir pisaría la cadena de señales del host): un fallo
     * antes de arrancar puede ser JIT aún no adjunto por LiveContainer,
     * y cachearlo condenaba el proceso a «sin JIT» para siempre aunque
     * el JIT llegara después. */
    if (salida->ejecutar && salida->alias_rw) {
        g_sonda_cache = *salida;
        snprintf(g_sonda_cache_motivo, sizeof g_sonda_cache_motivo, "%s", motivo);
        g_sonda_cache_ok = 1;
    } else if (pn_arranque_estado() == PN_ARRANQUE_EN_MARCHA ||
               pn_arranque_estado() == PN_ARRANQUE_PREPARADO) {
        g_sonda_cache = *salida;
        snprintf(g_sonda_cache_motivo, sizeof g_sonda_cache_motivo, "%s", motivo);
        g_sonda_cache_ok = 1;
    }

memoria:
    /* 3) Memoria: disponible antes de que el sistema mate el proceso
     * y huella física actual. */
#if defined(__APPLE__) && !TARGET_OS_OSX
    salida->memoria_disponible = (uint64_t)os_proc_available_memory();
#endif
#if defined(__APPLE__)
    task_vm_info_data_t info;
    mach_msg_type_number_t cnt = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO,
                  (task_info_t)&info, &cnt) == KERN_SUCCESS)
        salida->huella_fisica = (uint64_t)info.phys_footprint;
#endif

    sonda_detalle(salida, motivo);
    pthread_mutex_unlock(&g_sonda_mu);

    char linea[320];
    snprintf(linea, sizeof linea, "[puente] sonda: %s\n", salida->detalle);
    registrar(linea);
    return PN_MOTOR_OK;
}
