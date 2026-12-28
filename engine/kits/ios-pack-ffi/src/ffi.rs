//! La C ABI que sustituye al JNI de Android (`include/PeanutsKits.h`):
//! mismas operaciones y mismos JSON que `PnkNative`, para llamarla desde
//! Swift. Ninguna función descarga nada ni toca la red: trabaja sobre
//! archivos locales que el jugador ya permitió bajar o importó a mano.
//! Un kit es solo datos, nunca código; eso lo impone el verificador
//! `pnk-format`, no esta capa.
//!
//! Contrato de memoria: cada función que devuelve `char *` entrega una
//! cadena UTF-8 terminada en NUL que el llamante libera con `pnk_liberar`.
//! La única excepción es `pnk_version`, que apunta a texto estático y no se
//! libera. Ninguna función retiene los punteros recibidos tras volver, y un
//! pánico nunca cruza la frontera: se responde
//! `{"ok":false,"code":"panic",…}`.

use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int, c_longlong};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;

use pnk::ops::error_json;
use pnk_format::PnkError;

use crate::{
    caracteristicas_json, compile_profile_file, diferencia_kit, instalar_kit, oldkit, pack_version,
    trust, verificar_kit, verify_and_filter_feed_trusted, with_ok,
};

const MAX_TRUST_FILE_BYTES: usize = 4 << 20;

fn error_answer(code: &str, error: &str) -> String {
    serde_json::json!({"ok": false, "code": code, "error": error}).to_string()
}

/// Entrega el JSON como `char *` propio del llamante (liberar con
/// `pnk_liberar`). El JSON nunca lleva un NUL interior (serde lo escapa);
/// si aun así no cupiera, se responde el error fijo.
fn entregar(json: String) -> *mut c_char {
    match CString::new(json) {
        Ok(s) => s.into_raw(),
        Err(_) => CString::new(error_answer("json", "la respuesta no es texto válido"))
            .expect("fixed text has no NUL")
            .into_raw(),
    }
}

/// Una llamada de kit y su JSON; un pánico responde error, no cruza a Swift.
fn json_call(call: impl FnOnce() -> Result<String, PnkError>) -> *mut c_char {
    let json = catch_unwind(AssertUnwindSafe(|| {
        call().unwrap_or_else(|e| error_json(&e))
    }))
    .unwrap_or_else(|_| error_answer("panic", "fallo interno de la librería de kits"));
    entregar(json)
}

/// El texto de un argumento `const char *` UTF-8.
///
/// # Safety
/// `s` es NULL o apunta a una cadena UTF-8 terminada en NUL válida durante
/// la llamada, como declara `PeanutsKits.h`.
unsafe fn texto(s: *const c_char, nombre: &str) -> Result<String, PnkError> {
    if s.is_null() {
        return Err(PnkError::new(
            "argumento",
            format!("falta el argumento {nombre}"),
        ));
    }
    unsafe { CStr::from_ptr(s) }
        .to_str()
        .map(str::to_string)
        .map_err(|e| PnkError::new("argumento", format!("{nombre} no es texto UTF-8 válido: {e}")))
}

/// Copia un documento de confianza opcional (NULL = ausente), con el mismo
/// tope de 4 MiB que el `byte[]` del JNI original.
///
/// # Safety
/// `datos` es NULL o apunta a `len` bytes válidos durante la llamada.
unsafe fn documento(
    datos: *const u8,
    len: usize,
    nombre: &str,
) -> Result<Option<Vec<u8>>, PnkError> {
    if datos.is_null() {
        if len == 0 {
            return Ok(None);
        }
        return Err(PnkError::new(
            "argumento",
            format!("{nombre} viene vacío pero con longitud"),
        ));
    }
    if len > MAX_TRUST_FILE_BYTES {
        return Err(PnkError::new("size", "el documento de confianza pasa de 4 MiB"));
    }
    Ok(Some(unsafe { std::slice::from_raw_parts(datos, len) }.to_vec()))
}

/// La versión de la librería (texto estático, no liberar).
#[unsafe(no_mangle)]
pub extern "C" fn pnk_version() -> *const c_char {
    const VERSION: &str = concat!(env!("CARGO_PKG_VERSION"), "\0");
    VERSION.as_ptr() as *const c_char
}

/// Qué declara esta app (versión, baselines, FEATURES iOS) en JSON.
#[unsafe(no_mangle)]
pub extern "C" fn pnk_caracteristicas() -> *mut c_char {
    json_call(|| Ok(caracteristicas_json()))
}

/// `PnkNative.nativeProbeKit`: qué es este `.pnk` y si se puede usar,
/// sin instalarlo. Incluye `missing` contra las FEATURES iOS.
///
/// # Safety
/// Como [`texto`]: `ruta_pnk` es NULL o UTF-8 terminado en NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_verificar(ruta_pnk: *const c_char) -> *mut c_char {
    json_call(|| {
        let ruta = unsafe { texto(ruta_pnk, "ruta_pnk")? };
        verificar_kit(Path::new(&ruta))
    })
}

/// `PnkNative.nativeInstallKit`: comprueba y desempaqueta el kit en
/// `directorio_destino`. `permitir_sin_firmar` distinto de 0 es el «sí»
/// explícito del jugador a un kit tier 2; sin él, un kit sin firmar se
/// rechaza. Nunca descarga: `ruta_pnk` ya está en local.
///
/// # Safety
/// Como [`texto`] para las dos rutas.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_instalar(
    ruta_pnk: *const c_char,
    directorio_destino: *const c_char,
    permitir_sin_firmar: c_int,
) -> *mut c_char {
    json_call(|| {
        let ruta = unsafe { texto(ruta_pnk, "ruta_pnk")? };
        let destino = unsafe { texto(directorio_destino, "directorio_destino")? };
        instalar_kit(
            Path::new(&ruta),
            Path::new(&destino),
            permitir_sin_firmar != 0,
        )
    })
}

/// `PnkNative.nativeCompileProfile`: `profile/runtime.toml` -> `profile.bin`.
///
/// # Safety
/// Como [`texto`] para las dos rutas.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_compilar_perfil(
    ruta_runtime_toml: *const c_char,
    ruta_profile_bin: *const c_char,
) -> *mut c_char {
    json_call(|| {
        let rt = unsafe { texto(ruta_runtime_toml, "ruta_runtime_toml")? };
        let out = unsafe { texto(ruta_profile_bin, "ruta_profile_bin")? };
        compile_profile_file(Path::new(&rt), Path::new(&out))
    })
}

/// `PnkNative.nativeDiffKitImpact`: qué pasos de build pediría este kit
/// sobre el pack ya desempaquetado en `directorio_pack_actual`.
///
/// # Safety
/// Como [`texto`] para las dos rutas.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_diferencia(
    ruta_pnk: *const c_char,
    directorio_pack_actual: *const c_char,
) -> *mut c_char {
    json_call(|| {
        let ruta = unsafe { texto(ruta_pnk, "ruta_pnk")? };
        let actual = unsafe { texto(directorio_pack_actual, "directorio_pack_actual")? };
        diferencia_kit(Path::new(&ruta), Path::new(&actual))
    })
}

/// `PnkNative.nativePnkFromFolder`: un kit zip viejo ya desempaquetado se
/// convierte en un `.pnk` sin firmar en el propio dispositivo.
///
/// # Safety
/// Como [`texto`] para las dos rutas.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_desde_carpeta(
    directorio: *const c_char,
    ruta_salida: *const c_char,
) -> *mut c_char {
    json_call(|| {
        let dir = unsafe { texto(directorio, "directorio")? };
        let out = unsafe { texto(ruta_salida, "ruta_salida")? };
        oldkit::pnk_from_folder(Path::new(&dir), Path::new(&out))
    })
}

/// `PnkNative.nativeSetTrust`: carga las claves raíz empaquetadas y los
/// documentos firmados de delegaciones/revocaciones. Sin esto, todo kit es
/// tier 2 y pide el «sí» del jugador, como en el original. Cada documento
/// es NULL (ausente) o bytes con su longitud, máximo 4 MiB.
///
/// # Safety
/// Como [`documento`] para los tres documentos.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_fijar_confianza(
    claves_raiz: *const u8,
    claves_raiz_len: usize,
    delegaciones: *const u8,
    delegaciones_len: usize,
    revocaciones: *const u8,
    revocaciones_len: usize,
    min_serial_delegaciones: c_longlong,
    min_serial_revocaciones: c_longlong,
) -> *mut c_char {
    json_call(|| {
        let root = unsafe { documento(claves_raiz, claves_raiz_len, "claves_raiz")? };
        let del = unsafe { documento(delegaciones, delegaciones_len, "delegaciones")? };
        let rev = unsafe { documento(revocaciones, revocaciones_len, "revocaciones")? };
        // Un serial negativo no es 0: recortarlo desactivaba la
        // protección anti-rollback sin decir nada.
        if min_serial_delegaciones < 0 || min_serial_revocaciones < 0 {
            return Err(PnkError::new(
                "argumento",
                "el serial mínimo de confianza no puede ser negativo",
            ));
        }
        trust::set_trust(
            root.as_deref(),
            del.as_deref(),
            rev.as_deref(),
            min_serial_delegaciones as u64,
            min_serial_revocaciones as u64,
        )
    })
}

/// `PnkNative.nativeVerifyAndFilterFeed`: verifica la firma del feed ya
/// descargado (con permiso del jugador) y lo filtra contra las FEATURES
/// iOS y la ventana de baselines. No descarga nada.
///
/// # Safety
/// Como [`texto`] para los cuatro argumentos.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_verificar_feed(
    feed_json: *const c_char,
    firma_hex: *const c_char,
    clave_publica_hex: *const c_char,
    instalados_json: *const c_char,
) -> *mut c_char {
    json_call(|| {
        let feed = unsafe { texto(feed_json, "feed_json")? };
        let sig = unsafe { texto(firma_hex, "firma_hex")? };
        let pubkey = unsafe { texto(clave_publica_hex, "clave_publica_hex")? };
        let installed = unsafe { texto(instalados_json, "instalados_json")? };
        Ok(verify_and_filter_feed_trusted(
            &feed, &sig, &pubkey, &installed,
        ))
    })
}

/// `PnkNative.nativeGpu`, adaptado: la GPU Apple y Metal, sin driver de
/// terceros que nombrar.
///
/// # Safety
/// Como [`texto`]: `nombre_gpu` es NULL o UTF-8 terminado en NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_gpu_metal(nombre_gpu: *const c_char) -> *mut c_char {
    json_call(|| {
        let nombre = unsafe { texto(nombre_gpu, "nombre_gpu")? };
        Ok(with_ok(crate::gpu_metal_json(&nombre)))
    })
}

/// Libera un JSON devuelto por cualquier `pnk_*` (nunca `pnk_version`).
/// NULL no hace nada.
///
/// # Safety
/// `json` es NULL o un puntero devuelto por esta librería y aún no liberado.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pnk_liberar(json: *mut c_char) {
    if !json.is_null() {
        drop(unsafe { CString::from_raw(json) });
    }
}

/// La versión también como texto Rust, para tests del propio crate.
pub fn version() -> &'static str {
    pack_version()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn la_c_abi_responde_json_y_se_libera() {
        let v = unsafe { CStr::from_ptr(pnk_version()) }.to_str().unwrap();
        assert_eq!(v, pack_version());
        let json = pnk_caracteristicas();
        assert!(!json.is_null());
        let text = unsafe { CStr::from_ptr(json) }.to_str().unwrap().to_string();
        assert!(text.contains("\"gfx.metal\""), "{text}");
        assert!(text.contains("\"companion.panel\""), "{text}");
        unsafe { pnk_liberar(json) };
        unsafe { pnk_liberar(std::ptr::null_mut()) };
    }

    #[test]
    fn un_argumento_nulo_es_error_json_no_crash() {
        let json = unsafe { pnk_verificar(std::ptr::null()) };
        let text = unsafe { CStr::from_ptr(json) }.to_str().unwrap().to_string();
        assert!(text.starts_with("{\"ok\":false,"), "{text}");
        unsafe { pnk_liberar(json) };
    }
}
