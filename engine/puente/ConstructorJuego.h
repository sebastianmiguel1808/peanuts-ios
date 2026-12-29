#ifndef CONSTRUCTOR_JUEGO_H
#define CONSTRUCTOR_JUEGO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// El target PeanutsMotor compila con -fvisibility=hidden; la API del
/// constructor se busca por dlsym desde Swift (como pnk_*), así que
/// estos símbolos van con visibilidad por defecto y raíz de enlace
/// -Wl,-u en ios/project.yml (tools/generar_proyecto_motor.py).
#define PN_CONSTRUCTOR_API __attribute__((visibility("default")))

/// Constructor de juegos en el propio iPhone (el «Build» del original
/// Android, dev.peanuts.build + ui/BuildSteps.java), en proceso y sin
/// JIT: construir es transformar datos con código firmado (importador
/// C, CPython embebido con patch_nso.py --target apple, traductor de
/// shaders C# NativeAOT y SPIRV-Cross -> MSL); el JIT de LiveContainer
/// solo hace falta para jugar, no para construir.
///
/// Etapas, en el orden y con los textos del original (BuildSteps.NAMES,
/// traducidos): importar -> reescribir el código -> encontrar los
/// shaders -> hacer los shaders para este iPhone (Metal) -> terminar.
/// La sexta etapa del original («Installing the companion») no existe
/// en iOS: el companion es un panel en el juego (decisión ya tomada).
///
/// Reglas del original, intactas:
/// - Un solo build a la vez; los demás esperan en cola (máx. 16).
/// - Nada se descarga sin permiso: si el kit del juego no está en
///   caché y el jugador no permitió descargar kits ni dio un kit
///   local, el build se para ANTES de escribir nada en estado
///   PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT, como la tarjeta del
///   original («Allow build kit downloads» / «Use a kit file…»).
/// - El kit que toma un build queda fijado durante todo el build.
/// - Claves y juegos nunca salen del iPhone: este puente no toca la
///   red; la única descarga posible es el kit (datos firmados) y la
///   hace el backend solo con el permiso registrado aquí.
/// - Cancelar deja lo ya construido en su sitio (reuse/keys del
///   original): reanudar sigue donde iba, no empieza de cero.
/// - Nada finge éxito: sin backend registrado para una etapa, el
///   build se para en esa etapa con el motivo en español.
///
/// El trabajo pesado lo hace un backend registrado con
/// pn_constructor_registrar_backend() (importador C / Python embebido /
/// traductor NativeAOT, ver audit/solucion-total/
/// 02-construccion-iphone.md). Este archivo es la máquina de estados,
/// la cola, el permiso, la cancelación y el progreso: real y probado
/// sin backend; con backend, las mismas etapas llaman al trabajo real.

typedef enum {
    PN_CONSTRUCTOR_ETAPA_KIT = 0,        ///< Comprobar el kit (antes de importar)
    PN_CONSTRUCTOR_ETAPA_IMPORTAR = 1,   ///< «Importing the game»
    PN_CONSTRUCTOR_ETAPA_REESCRIBIR = 2, ///< «Converting the game's code»
    PN_CONSTRUCTOR_ETAPA_ENCONTRAR = 3,  ///< «Finding the shaders»
    PN_CONSTRUCTOR_ETAPA_SHADERS = 4,    ///< «Making shaders for this phone»
    PN_CONSTRUCTOR_ETAPA_TERMINAR = 5,   ///< «Finishing up»
    PN_CONSTRUCTOR_ETAPAS = 6
} pn_constructor_etapa_t;

typedef enum {
    PN_CONSTRUCTOR_EN_COLA = 0,
    PN_CONSTRUCTOR_EN_MARCHA = 1,
    /// Parado antes de escribir nada: falta el kit y no hay permiso
    /// de descarga ni kit local. Responder con
    /// pn_constructor_responder_permiso_kit().
    PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT = 2,
    PN_CONSTRUCTOR_LISTO = 3,      ///< Pack terminado y usable
    PN_CONSTRUCTOR_CANCELADO = 4,  ///< Cancelado por el jugador; lo hecho queda
    PN_CONSTRUCTOR_ERROR = 5       ///< Parado con motivo en español
} pn_constructor_estado_t;

typedef enum {
    PN_CONSTRUCTOR_OK = 0,
    PN_CONSTRUCTOR_ARGUMENTO_INVALIDO = -1,
    PN_CONSTRUCTOR_COLA_LLENA = -2,
    PN_CONSTRUCTOR_SIN_TRABAJO = -3,   ///< No hay build al que responder/cancelar
    PN_CONSTRUCTOR_SIN_BACKEND = -4    ///< Etapa sin backend registrado (no se fingió)
} pn_constructor_resultado_t;

/// Qué permitió el jugador para el kit de este build.
typedef enum {
    /// Sin permiso: solo vale un kit ya en caché o local.
    PN_CONSTRUCTOR_KIT_SIN_PERMISO = 0,
    /// «Permitir descargar kits de construcción»: el backend puede
    /// bajar el manifiesto firmado y el kit, comprobando SHA-256.
    PN_CONSTRUCTOR_KIT_DESCARGA_PERMITIDA = 1,
    /// «Usar un archivo de kit…»: ruta_kit_local manda; no se descarga.
    PN_CONSTRUCTOR_KIT_LOCAL = 2
} pn_constructor_permiso_kit_t;

/// Petición de construcción. Las cadenas se copian; el llamante puede
/// liberar las suyas al volver. Rutas = archivos locales del jugador
/// (dump, prod.keys, firmware) dentro del contenedor o con bookmark
/// de seguridad ya resuelto por Swift; nunca salen del iPhone.
typedef struct {
    const char *title_id;        ///< 16 hex; obligatorio
    const char *nombre;          ///< Nombre para mostrar (puede ser NULL)
    const char *ruta_juego;      ///< NSP/XCI/NSZ/XCZ, carpeta de dump o .nup
    const char *ruta_claves;     ///< prod.keys del jugador (puede ser NULL si ya importadas)
    const char *ruta_firmware;   ///< Dump de firmware (puede ser NULL si ya importado)
    const char *directorio_pack; ///< Donde queda el pack (obligatorio)
    const char *directorio_trabajo; ///< Caché/reuse/kit fijado (obligatorio)
    pn_constructor_permiso_kit_t permiso_kit;
    const char *ruta_kit_local;  ///< Solo con PN_CONSTRUCTOR_KIT_LOCAL
} pn_constructor_peticion_t;

/// Contexto que recibe el backend en cada etapa: progreso, detalle en
/// español y cancelación cooperativa (el backend la consulta entre
/// módulos/shaders/archivos; nadie mata un hilo a mitad de escritura).
typedef struct pn_constructor_contexto pn_constructor_contexto_t;

/// Informa avance de la etapa actual: hechos/total (total 0 = sin
/// cuenta, como el original) y detalle opcional en español.
PN_CONSTRUCTOR_API void pn_constructor_progreso(pn_constructor_contexto_t *ctx,
                             long long hechos, long long total,
                             const char *detalle_es);

/// 1 si el jugador canceló: el backend para limpio y devuelve
/// PN_CONSTRUCTOR_OK con *cancelado=1, o PN_CONSTRUCTOR_ERROR.
PN_CONSTRUCTOR_API int pn_constructor_cancelado(const pn_constructor_contexto_t *ctx);

/// Una etapa del backend. Devuelve PN_CONSTRUCTOR_OK si la etapa
/// terminó, PN_CONSTRUCTOR_SIN_BACKEND si esa pieza aún no está
/// enlazada, u otro código con el motivo en español en `error`.
/// `peticion` trae las rutas ya copiadas por el puente.
typedef pn_constructor_resultado_t (*pn_constructor_etapa_fn)(
    void *usuario,
    const pn_constructor_peticion_t *peticion,
    pn_constructor_contexto_t *ctx,
    char *error, size_t capacidad_error);

/// Backend por etapas. Cualquier puntero puede ser NULL: esa etapa
/// parará el build con «aún no está enlazado», sin fingir.
/// - comprobar_kit: deja el kit fijado en directorio_trabajo; si el
///   kit no está y hace falta descargarlo, devuelve
///   PN_CONSTRUCTOR_SIN_BACKEND NO: devuelve el código especial
///   PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT (2, positivo) y el puente
///   para el build a esperar el permiso del jugador.
/// - importar: nximport C (NSP/XCI -> .nup o modo directo).
/// - reescribir: CPython embebido, patch_nso.py --target apple.
/// - encontrar: CPython embebido, shader_split.py + formats/.
/// - shaders: dmsh_xlate NativeAOT (NVN -> SPIR-V) + SPIRV-Cross
///   -> MSL; la compilación MSL->Metal es al jugar/prewarm, en
///   proceso (newLibraryWithSource), nunca xcrun en el teléfono.
/// - terminar: pack_ios (gemelo de pack_android.py --in-process),
///   profile.bin vía kits Rust, pack.tsv; el RomFS no va en el pack.
typedef struct {
    pn_constructor_etapa_fn comprobar_kit;
    pn_constructor_etapa_fn importar;
    pn_constructor_etapa_fn reescribir;
    pn_constructor_etapa_fn encontrar;
    pn_constructor_etapa_fn shaders;
    pn_constructor_etapa_fn terminar;
    void *usuario;
} pn_constructor_backend_t;

/// Registra (o sustituye) el backend. NULL lo retira: todo build
/// parará en la etapa del kit diciendo que no hay backend.
PN_CONSTRUCTOR_API void pn_constructor_registrar_backend(const pn_constructor_backend_t *backend);

/// Capacidades reales detectadas en el binario (símbolos débiles):
/// bit 0 importador C enlazado, bit 1 traductor C# NativeAOT
/// enlazado (dmsh_xlate_main), bit 2 CPython embebido enlazado,
/// bit 3 backend registrado con las 6 etapas. Para decir la verdad
/// en la UI antes de prometer un build.
PN_CONSTRUCTOR_API uint32_t pn_constructor_capacidades(void);

/// Encola un build y arranca el hilo constructor si estaba parado.
/// Devuelve el id del trabajo (>0) o un código negativo.
PN_CONSTRUCTOR_API int pn_constructor_encolar(const pn_constructor_peticion_t *peticion,
                           char *error, size_t capacidad_error);

/// Responde a PN_CONSTRUCTOR_ESPERANDO_PERMISO_KIT del trabajo
/// `id` (el que devolvió pn_constructor_encolar y enseña el JSON
/// de estado): permitir != 0 = «Permitir descargar kits de
/// construcción» (se reintenta la etapa del kit con descarga
/// permitida); permitir == 0 = no descargar: el build se cancela
/// sin haber escrito nada, como el original. El id manda: si ese
/// trabajo ya terminó y el siguiente de la cola espera permiso,
/// se responde PN_CONSTRUCTOR_SIN_TRABAJO y no se concede el
/// permiso al siguiente (sin id, la respuesta tardía actuaba
/// sobre el trabajo que hubiera en ese momento). La primera
/// respuesta manda: repetirla es idempotente y la contraria
/// devuelve PN_CONSTRUCTOR_SIN_TRABAJO, aunque el hilo aún no
/// haya despertado y el estado siga esperando permiso.
PN_CONSTRUCTOR_API pn_constructor_resultado_t pn_constructor_responder_permiso_kit(int id, int permitir);

/// Cancela el trabajo `id` si es el que está en marcha (o el que
/// espera permiso). Lo ya construido queda para reanudar
/// (reuse). Los de la cola siguen. Con otro id (ese trabajo ya
/// terminó y arrancó el siguiente) devuelve
/// PN_CONSTRUCTOR_SIN_TRABAJO y no cancela al siguiente.
PN_CONSTRUCTOR_API pn_constructor_resultado_t pn_constructor_cancelar(int id);

/// Vacía la cola (no toca el build en marcha).
PN_CONSTRUCTOR_API void pn_constructor_vaciar_cola(void);

/// Foto del build actual (o del último) en JSON, para Swift sin
/// depender del layout de structs:
/// {"ok":true,"id":1,"estado":"en_marcha","etapa":"reescribir",
///  "etapa_texto":"Convirtiendo el código del juego","porcentaje":42,
///  "etapa_porcentaje":55,"title_id":"…","nombre":"…",
///  "detalle":"…","error":"","en_cola":0,
///  "etapas":[{"clave":"importar","texto":"Importando el juego",
///             "estado":"listo|en_marcha|pendiente|error"},…]}
/// Sin ningún build: {"ok":true,"estado":"sin_trabajo",…}.
/// Copia como máximo capacidad-1 bytes + NUL; devuelve los bytes que
/// harían falta sin el NUL (pedir tamaño con (NULL, 0)).
PN_CONSTRUCTOR_API size_t pn_constructor_estado_json(char *buffer, size_t capacidad);

/// Texto de etapa en español, como el original traducido.
PN_CONSTRUCTOR_API const char *pn_constructor_etapa_texto(pn_constructor_etapa_t etapa);

#ifdef __cplusplus
}
#endif

#endif /* CONSTRUCTOR_JUEGO_H */
