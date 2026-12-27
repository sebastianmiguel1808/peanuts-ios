#ifndef PEANUTS_MOTOR_H
#define PEANUTS_MOTOR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Puente Swift <-> motor de Peanuts Native para iOS.
///
/// Esta cabecera es la frontera estable entre la app (SwiftUI, en español)
/// y el motor reunido (núcleo C de Peanuts 0.2.3 + mitad Apple/Metal de
/// nxnative). El motor entero ya enlaza en la app; lo que aún no está
/// cableado es el arranque del host/packer desde este puente, así que el
/// estado veraz es PN_MOTOR_ESTADO_ENLAZADO_SIN_ARRANQUE (enlazado sí,
/// en marcha no) y construir/lanzar/parar/aplicar env.txt devuelven
/// PN_MOTOR_SIN_ARRANQUE con el motivo en español, sin fingir resultados.
/// Versión, estado, env guardado por ámbito, registro y la sonda
/// JIT/memoria sí son reales.
///
/// Convenciones:
/// - Las cadenas son UTF-8 terminadas en NUL.
/// - `error`/`capacidad_error`: si no son NULL/0, reciben el motivo en
///   español (siempre terminado en NUL si capacidad_error > 0).
/// - Ninguna función retiene los punteros recibidos tras volver.
/// - Las claves internas DM_* y el formato env.txt son los del original.
/// - El env.txt se guarda por ámbito: global (title_id NULL o vacío) y
///   uno por title ID; guardar en un ámbito no pisa los demás. Un
///   env_txt NULL limpia solo su ámbito.

typedef enum {
    PN_MOTOR_ESTADO_NO_ENLAZADO = 0,
    PN_MOTOR_ESTADO_LISTO = 1,
    PN_MOTOR_ESTADO_EN_MARCHA = 2,
    PN_MOTOR_ESTADO_ERROR = 3,
    /// Motor enlazado en la app, pero el arranque del host/packer
    /// desde el puente aún no está cableado.
    PN_MOTOR_ESTADO_ENLAZADO_SIN_ARRANQUE = 4
} pn_motor_estado_t;

typedef enum {
    PN_MOTOR_OK = 0,
    /// Ya no se devuelve (el motor enlaza); se conserva por ABI.
    PN_MOTOR_NO_ENLAZADO = -1,
    PN_MOTOR_ARGUMENTO_INVALIDO = -2,
    PN_MOTOR_NO_EN_MARCHA = -3,
    /// Enlazado, pero sin arranque cableado: no se ha hecho el trabajo.
    PN_MOTOR_SIN_ARRANQUE = -4
} pn_motor_resultado_t;

/// Versión del original que se está traduciendo ("0.2.3-1").
const char *pn_motor_version_original(void);

/// Versión de esta frontera Swift<->motor (no del original).
const char *pn_motor_version_puente(void);

/// Estado actual del motor enlazado en la app.
pn_motor_estado_t pn_motor_estado(void);

/// Estado en palabras, en español, listo para mostrar.
const char *pn_motor_estado_texto(void);

/// Construir un juego en el propio iPhone (importar -> reescribir ->
/// shaders Metal -> pack), como el Build del original.
/// `title_id` NULL o vacío significa «Construir todo» (Build all) y el
/// env_txt se guarda en el ámbito global; con title_id, en el suyo.
/// `directorio_pack` puede ser NULL mientras el arranque no esté
/// cableado; con el arranque real será la carpeta del pack.
pn_motor_resultado_t pn_motor_construir(const char *title_id,
                                        const char *directorio_pack,
                                        const char *env_txt,
                                        char *error,
                                        size_t capacidad_error);

/// Lanzar un juego ya construido. `title_id` es obligatorio y se
/// valida antes de guardar el env_txt (un lanzamiento inválido no
/// pisa el env guardado de ningún ámbito).
pn_motor_resultado_t pn_motor_lanzar(const char *title_id,
                                     const char *directorio_pack,
                                     const char *env_txt,
                                     char *error,
                                     size_t capacidad_error);

/// Parar el juego en marcha (Stop del menú de sesión).
pn_motor_resultado_t pn_motor_parar(char *error, size_t capacidad_error);

/// Aplicar el env.txt (interruptores DM_* fijados) al motor/juego.
/// `title_id` NULL o vacío = ámbito global.
pn_motor_resultado_t pn_motor_aplicar_env(const char *title_id,
                                          const char *env_txt,
                                          char *error,
                                          size_t capacidad_error);

/// Registro del motor en español/inglés tal cual lo emite el host.
/// Copia como máximo capacidad-1 bytes y termina en NUL si capacidad > 0.
/// Devuelve los bytes que harían falta sin el NUL final, para poder
/// pedir el tamaño con pn_motor_registro(NULL, 0).
size_t pn_motor_registro(char *buffer, size_t capacidad);

/// Sonda JIT/memoria: prueba de verdad, sin matar el proceso si algo
/// falla (cada paso deja su veredicto y el motivo en `detalle`).
typedef struct {
    int mmap_rw;            ///< mmap RW de una página y escritura: 1 si sí
    int mprotect_rx;        ///< mprotect a RX de esa página: 1 si sí
    int ejecutar;           ///< el `ret` escrito se ejecutó y volvió: 1 si sí
    int alias_rw;           ///< alias vm_remap RW del mismo contenido: 1 si sí
    uint64_t memoria_disponible;  ///< os_proc_available_memory (0 si no aplica)
    uint64_t huella_fisica;       ///< phys_footprint del proceso (0 si no se pudo leer)
    char detalle[256];            ///< veredicto en español, listo para mostrar
} pn_motor_sonda_t;

/// Rellena `salida` con la sonda. Devuelve PN_MOTOR_OK si la sonda se
/// hizo (aunque el JIT falle: eso va en los campos), o
/// PN_MOTOR_ARGUMENTO_INVALIDO si `salida` es NULL.
pn_motor_resultado_t pn_motor_sonda(pn_motor_sonda_t *salida);

#ifdef __cplusplus
}
#endif

#endif /* PEANUTS_MOTOR_H */
