// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 davdxpx

//! From the unpacked files of an older build kit (`kit-<title ID>-….zip`, the releases up to 0.2.2) to an unsigned
//! `.pnk` kit, which the app then imports like any other kit file (`OldKit`). Each file goes where peanuts-kits puts it
//! (its `kitctl import`), and `profile/runtime.toml` is made from the kit's game.tsv.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use pnk_format::{
    PnkError, TrustPolicy, build_pnk_zip, canonical_tree_digest, validate_zero_game_data,
};
use pnk_profile::RuntimeProfile;

/// The tables of the shader chain, which a kit carries in `shaders/base/` (PnkStore.SHADER_TABLES).
const SHADER_TABLES: [&str; 17] = [
    "shader_facts.tsv",
    "shader_facts_manual.tsv",
    "shader_map.tsv",
    "shader_map.tsv.conflicts.tsv",
    "shader_pairs.tsv",
    "shader_pairs_optional.tsv",
    "shader_files.tsv",
    "shader_optional.tsv",
    "pso_pairs.tsv",
    "pso_pairs_optional.tsv",
    "pso_manifest.tsv",
    "bf_want.tsv",
    "geo_mesh.tsv",
    "dual_want.tsv",
    "vk_delta.tsv",
    "vk_capture.tsv",
    "gl_capture.tsv",
];

/// Profile files that no build kit carries, old or new (build.gradle's nxKits leaves them out).
const LEFT_OUT: [&str; 4] = [
    "README.md",
    "vk_prewarm.bin",
    "vk_programs.bin",
    "pc_build.tsv",
];

/// A kit whose file names no version; every released version counts as newer.
const NO_VERSION: &str = "0.0.0";

fn not_kit() -> PnkError {
    PnkError::new("not_kit", "Este archivo no es un kit de construcción que esta app pueda leer.")
}

fn not_converted() -> PnkError {
    PnkError::new(
        "convert",
        "Este kit antiguo no se puede convertir para esta versión de la app.",
    )
}

fn io_error(e: io::Error) -> PnkError {
    PnkError::new("io", format!("No se pudo leer o guardar el kit: {e}"))
}

/// Abre sin seguir enlaces: walk() rechaza enlaces, pero un
/// archivo cambiado por un enlace entre el paseo y la lectura
/// metía en el .pnk convertido el contenido de fuera de la
/// carpeta (las claves del jugador bajo nombre de tabla).
pub(crate) fn abrir_sin_enlace(ruta: &Path) -> io::Result<fs::File> {
    #[cfg(any(target_os = "macos", target_os = "ios",
              target_os = "tvos", target_os = "watchos"))]
    const O_NOFOLLOW: i32 = 0x0100;
    #[cfg(any(target_os = "linux", target_os = "android"))]
    const O_NOFOLLOW: i32 = 0o400000;
    #[cfg(not(any(target_os = "macos", target_os = "ios",
                  target_os = "tvos", target_os = "watchos",
                  target_os = "linux", target_os = "android")))]
    const O_NOFOLLOW: i32 = 0;
    #[cfg(any(target_os = "macos", target_os = "ios",
              target_os = "tvos", target_os = "watchos"))]
    const O_NONBLOCK: i32 = 0x0004;
    #[cfg(any(target_os = "linux", target_os = "android"))]
    const O_NONBLOCK: i32 = 0o4000;
    #[cfg(not(any(target_os = "macos", target_os = "ios",
                  target_os = "tvos", target_os = "watchos",
                  target_os = "linux", target_os = "android")))]
    const O_NONBLOCK: i32 = 0;
    #[cfg(unix)]
    let archivo = {
        use std::os::unix::fs::OpenOptionsExt;
        fs::OpenOptions::new()
            .read(true)
            .custom_flags(O_NOFOLLOW | O_NONBLOCK)
            .open(ruta)?
    };
    #[cfg(not(unix))]
    let archivo = fs::File::open(ruta)?;
    // Un FIFO puesto en el sitio no cuelga ni se lee.
    if !archivo.metadata().is_ok_and(|m| m.is_file()) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "no es un archivo regular",
        ));
    }
    Ok(archivo)
}

/// Writes the unsigned `.pnk` of the older kit unpacked in `dir` to `out`, and answers
/// `{"ok":true,"title_id":…,"name":…,"version":…}` once the written file opens and holds every carried file unchanged.
/// On error a pre-existing `out` is left untouched: the conversion
/// writes a temporary sibling and renames it over `out` only once
/// verified (before, any failure deleted whatever file `out`
/// pointed at, including a file inside the kit folder itself).
pub fn pnk_from_folder(dir: &Path, out: &Path) -> Result<String, PnkError> {
    // Una salida que es un enlace no se sigue ni se borra: escribir
    // por él pisaba el archivo destino y el borrado de error se
    // llevaba el enlace, dejando el daño hecho.
    if fs::symlink_metadata(out).is_ok_and(|m| m.file_type().is_symlink()) {
        return Err(PnkError::new(
            "io",
            "El kit convertido no se puede guardar sobre un enlace.",
        ));
    }
    convert(dir, out)
}

fn convert(dir: &Path, out: &Path) -> Result<String, PnkError> {
    // La salida dentro de la carpeta del kit se leería como un
    // archivo más del kit y, si algo falla, se borraría a sí misma
    // (o al kit.tsv si apuntaba ahí).
    let dir_canon = fs::canonicalize(dir).map_err(|_| not_kit())?;
    let out_abs = if out.is_absolute() {
        out.to_path_buf()
    } else {
        std::env::current_dir().map_err(io_error)?.join(out)
    };
    // La salida por un enlace de carpeta también entra: se
    // canonicaliza el padre si existe.
    let out_canon = out_abs
        .parent()
        .and_then(|padre| fs::canonicalize(padre).ok())
        .map(|padre| padre.join(out_abs.file_name().unwrap_or_default()))
        .unwrap_or_else(|| out_abs.clone());
    if out_abs.starts_with(&dir_canon) || out_canon.starts_with(&dir_canon) {
        return Err(PnkError::new(
            "io",
            "El kit convertido no se puede guardar dentro de la carpeta del kit antiguo.",
        ));
    }
    // kit.tsv acotado y archivo regular: sin tope, un kit.tsv de
    // gigabytes se leía entero antes de poder rechazarlo.
    let kit_tsv = dir.join("kit.tsv");
    let meta = fs::symlink_metadata(&kit_tsv).map_err(|_| not_kit())?;
    if !meta.is_file() || meta.len() > (1 << 20) {
        return Err(not_kit());
    }
    let head = {
        use io::Read;
        let mut texto = String::new();
        abrir_sin_enlace(&kit_tsv)
            .and_then(|f| f.take((1 << 20) + 1).read_to_string(&mut texto))
            .map_err(|_| not_kit())?;
        if texto.len() > (1 << 20) {
            return Err(not_kit());
        }
        texto
    };
    // Una fila repetida no se resuelve quedándose con la primera:
    // un kit.tsv con dos title_id/format convertía como el primero
    // y el segundo (otro juego, otro formato) no lo miraba nadie.
    for key in ["format", "title_id", "kind", "version"] {
        if head
            .lines()
            .filter_map(|l| l.split_once('\t'))
            .filter(|(k, _)| *k == key)
            .count()
            > 1
        {
            return Err(not_kit());
        }
    }
    let row = |key: &str| {
        let mut rows = head.lines().filter_map(|l| l.split_once('\t'));
        rows.find(|(k, _)| *k == key).map(|(_, v)| v.trim())
    };
    let id = row("title_id")
        .filter(|t| is_title_id(t))
        .ok_or_else(not_kit)?;
    // a mod kit has a kit.tsv too, with a kind row
    if row("format") != Some("1") || row("kind").is_some() {
        return Err(not_kit());
    }
    let version = row("version")
        .filter(|v| is_semver(v))
        .unwrap_or(NO_VERSION);

    let mut files = BTreeMap::new();
    let mut vistos = std::collections::HashSet::new();
    // Duplicado en APFS también con acentos: café NFC y café NFD
    // (o É/é) son el mismo archivo al instalar y to_ascii_lowercase
    // los dejaba pasar como dos entradas del .pnk.
    let mut total: u64 = 0;
    for (rel, path) in walk(dir).map_err(io_error)? {
        if let Some(to) = place(&rel, id)? {
            if !vistos.insert(clave_ruta(&to)) {
                return Err(other_game());
            }
            // Tope por archivo según destino, como el
            // contenedor .pnk: un game.tsv de 200 MB se parseaba
            // entero para morir al final, y una tabla de más de
            // 64 MB no cabe en el .pnk que se está haciendo.
            let tope_archivo: u64 = if to == "profile/game.tsv"
                || to == "profile/patches.tsv"
            {
                16 * 1024 * 1024
            } else if to.starts_with("shaders/base/") {
                64 * 1024 * 1024
            } else {
                256 * 1024 * 1024
            };
            if fs::symlink_metadata(&path).map_err(io_error)?.len() > tope_archivo {
                return Err(PnkError::new(
                    "size",
                    "Este kit antiguo trae un archivo demasiado grande.",
                ));
            }
            if total + fs::symlink_metadata(&path).map_err(io_error)?.len()
                > 256 * 1024 * 1024
            {
                return Err(PnkError::new(
                    "size",
                    "Este kit antiguo descomprime a más de 256 MB.",
                ));
            }
            // Acotado al leer y contado por lo leído: si crece entre
            // el stat y la lectura, el total de metadata no lo veía
            // y el mapa se comía más de 256 MB en RAM.
            use std::io::Read;
            let mut datos = Vec::new();
            abrir_sin_enlace(&path)
                .map_err(io_error)?
                // Solo lo que queda del tope total y del de
                // este archivo: crecer tras el stat pasaba el
                // tope por archivo aunque el total cupiera.
                .take((256 * 1024 * 1024 + 1 - total)
                    .min(tope_archivo + 1))
                .read_to_end(&mut datos)
                .map_err(io_error)?;
            if datos.len() as u64 > tope_archivo {
                return Err(PnkError::new(
                    "size",
                    "Este kit antiguo trae un archivo demasiado grande.",
                ));
            }
            total += datos.len() as u64;
            if total > 256 * 1024 * 1024 {
                return Err(PnkError::new(
                    "size",
                    "Este kit antiguo descomprime a más de 256 MB.",
                ));
            }
            files.insert(to, datos);
        }
    }
    let seed = "seeds/vk_prewarm.bin";
    if files.get(seed).is_some_and(Vec::is_empty) {
        files.remove(seed); // an old kit of a game without a seed has an empty one
    }
    let game_tsv = files.get("profile/game.tsv").ok_or_else(not_kit)?;
    let profile = pnk_profile::convert_game_tsv(id, game_tsv)
        .map_err(|_| not_converted())?
        .runtime;
    let meta = &profile.metadata;
    if meta.title_id != id || !(meta.program_id.is_empty() || meta.program_id == id) {
        return Err(other_game());
    }
    let runtime = pnk_profile::serialize_runtime_toml(&profile).map_err(|_| not_converted())?;
    // Un runtime.toml ya en el kit viejo se pisaba en silencio con
    // el generado y la verificacion comparaba contra el mapa ya
    // pisado: el archivo llevado no era el del kit. Con otra caja
    // (Runtime.toml) la guarda exacta no lo veía y solo lo paraba
    // el duplicado del vendor, con el código genérico de
    // conversión en vez de other_game: en APFS es el mismo
    // archivo que el generado, así que se compara por clave_ruta.
    let clave_runtime = clave_ruta("profile/runtime.toml");
    if files.keys().any(|p| clave_ruta(p) == clave_runtime) {
        return Err(other_game());
    }
    files.insert("profile/runtime.toml".into(), runtime.into_bytes());

    let name = sanear_texto_kit(&meta.name);
    // Nombre sin tope: un game.tsv plantado con un nombre de
    // megabytes generaba un kit.toml que el verificador luego
    // rechazaba sin decir por qué; mejor no convertir con motivo.
    if name.len() > 512 {
        return Err(not_converted());
    }
    let kit_toml = kit_toml(id, &name, version, &profile, &files)?;
    let entries: Vec<(&str, &[u8], bool)> = files
        .iter()
        .map(|(p, b)| (p.as_str(), b.as_slice(), true))
        .collect();
    // La carpeta no cambió a mitad: kit.tsv leído al empezar
    // y archivos de después mezclaban título/versión de un
    // kit con el perfil de otro si se actualizaba convirtiendo.
    let head_ahora = {
        use io::Read;
        let mut texto = String::new();
        abrir_sin_enlace(&kit_tsv)
            .and_then(|f| f.take((1 << 20) + 1).read_to_string(&mut texto))
            .ok()
            .map(|_| texto)
    };
    if head_ahora.as_deref() != Some(head.as_str()) {
        return Err(PnkError::new(
            "io",
            "El kit antiguo cambió mientras se convertía. Inténtalo otra vez.",
        ));
    }
    let pnk = build_pnk_zip(kit_toml.as_bytes(), None, &entries).map_err(|_| not_converted())?;
    // El contenedor admite 64 MiB: convertir un kit viejo de
    // 100 MB incompresibles daba por bueno un .pnk que luego
    // verificar/instalar rechazaban por tamano.
    if pnk.len() > pnk_format::MAX_ARCHIVE_BYTES {
        return Err(PnkError::new(
            "size",
            "Este kit antiguo convertido pasa de 64 MB y no cabe como kit .pnk.",
        ));
    }
    // A un temporal hermano y rename al final: un fallo no borra
    // ni pisa el archivo que hubiera en `out`.
    static SECUENCIA: std::sync::atomic::AtomicU64 =
        std::sync::atomic::AtomicU64::new(0);
    let padre = out
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    crate::podar_temporales(padre, ".pnk-convertido-");
    let mut temporal = None;
    for _ in 0..16 {
        let candidato = padre.join(format!(
            ".pnk-convertido-{}-{}",
            std::process::id(),
            SECUENCIA.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
        ));
        use std::io::Write;
        match fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&candidato)
        {
            Ok(mut f) => {
                // sync antes del rename: sin él un corte dejaba en
                // `out` un .pnk truncado dado por convertido.
                if let Err(e) = f.write_all(&pnk).and_then(|()| f.sync_all()) {
                    let _ = fs::remove_file(&candidato);
                    return Err(io_error(e));
                }
                temporal = Some(candidato);
                break;
            }
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(io_error(e)),
        }
    }
    let temporal = temporal.ok_or_else(|| {
        io_error(io::Error::new(
            io::ErrorKind::AlreadyExists,
            "sin nombre temporal libre",
        ))
    })?;
    let temporal_identidad = crate::identidad_temporal(&temporal);
    let verificar = (|| -> Result<(), PnkError> {
        // Desde los bytes ya en memoria, no releyendo el
        // temporal: era otra copia entera del .pnk (hasta
        // 256 MB) junto al mapa de archivos y el zip.
        let kit = pnk::load(&pnk, &TrustPolicy::default()).map_err(|_| not_converted())?;
        if files
            .iter()
            .any(|(path, bytes)| kit.container.get(path) != Some(bytes))
        {
            return Err(PnkError::new(
                "io",
                "El kit convertido no se guardó bien. Inténtalo otra vez.",
            ));
        }
        // El temporal sigue siendo el que se escribió, no un
        // enlace puesto en su sitio antes del rename.
        // Por contenido tambien: escrito en el sitio (mismo
        // inodo) el rename dejaba un .pnk no verificado.
        let contenido_ok = abrir_sin_enlace(&temporal)
            .and_then(|f| {
                use io::Read;
                let mut datos = Vec::new();
                f.take(pnk.len() as u64 + 1)
                    .read_to_end(&mut datos)
                    .map(|_| datos)
            })
            .is_ok_and(|datos| datos == pnk);
        if !crate::temporal_intacto(&temporal, temporal_identidad) || !contenido_ok {
            return Err(PnkError::new(
                "io",
                "El kit convertido cambió mientras se guardaba. Inténtalo otra vez.",
            ));
        }
        fs::rename(&temporal, out).map_err(io_error)?;
        // fsync de la carpeta tras el rename: sin él un corte
        // resucitaba el .pnk anterior (o ninguno) aunque el
        // temporal estuviera sincronizado. Si el fsync falla,
        // el .pnk nuevo ya está puesto y verificado: devolver
        // error hacía reintentar la conversión entera o dar
        // por malo lo que ya vale.
        #[cfg(unix)]
        {
            let padre = out
                .parent()
                .filter(|p| !p.as_os_str().is_empty())
                .unwrap_or_else(|| Path::new("."));
            if let Ok(d) = fs::File::open(padre) {
                let _ = d.sync_all();
            }
        }
        Ok(())
    })();
    if verificar.is_err() {
        let _ = fs::remove_file(&temporal);
    }
    verificar?;
    let answer = serde_json::json!({"title_id": id, "name": name, "version": version});
    Ok(crate::with_ok(answer.to_string()))
}

/// Clave de duplicado en APFS: minúsculas Unicode y letra latina
/// acentuada descompuesta en base + marca combinante, para que
/// NFC y NFD casen. Sin crate de normalización en el árbol.
fn clave_ruta(ruta: &str) -> String {
    let mut clave = String::with_capacity(ruta.len());
    for c in ruta.chars().flat_map(char::to_lowercase) {
        // Griega con tonos/diéresis y cirílica compuesta: la
        // tabla latina de abajo no las descomponía y ώ/ω+U+0301
        // (o й/и+U+0306) entraban como dos archivos del .pnk
        // que en APFS son el mismo al instalar. Espejo de
        // clave_ruta_apfs del constructor C.
        match c {
            '\u{3ac}' => { clave.push_str("\u{3b1}\u{301}"); continue; }
            '\u{3ad}' => { clave.push_str("\u{3b5}\u{301}"); continue; }
            '\u{3ae}' => { clave.push_str("\u{3b7}\u{301}"); continue; }
            '\u{3af}' => { clave.push_str("\u{3b9}\u{301}"); continue; }
            '\u{3cc}' => { clave.push_str("\u{3bf}\u{301}"); continue; }
            '\u{3cd}' => { clave.push_str("\u{3c5}\u{301}"); continue; }
            '\u{3ce}' => { clave.push_str("\u{3c9}\u{301}"); continue; }
            '\u{3ca}' => { clave.push_str("\u{3b9}\u{308}"); continue; }
            '\u{3cb}' => { clave.push_str("\u{3c5}\u{308}"); continue; }
            '\u{390}' => { clave.push_str("\u{3b9}\u{308}\u{301}"); continue; }
            '\u{3b0}' => { clave.push_str("\u{3c5}\u{308}\u{301}"); continue; }
            '\u{450}' => { clave.push_str("\u{435}\u{300}"); continue; }
            '\u{451}' => { clave.push_str("\u{435}\u{308}"); continue; }
            '\u{453}' => { clave.push_str("\u{433}\u{301}"); continue; }
            '\u{457}' => { clave.push_str("\u{456}\u{308}"); continue; }
            '\u{45c}' => { clave.push_str("\u{43a}\u{301}"); continue; }
            '\u{45d}' => { clave.push_str("\u{438}\u{300}"); continue; }
            '\u{45e}' => { clave.push_str("\u{443}\u{306}"); continue; }
            '\u{439}' => { clave.push_str("\u{438}\u{306}"); continue; }
            _ => {}
        }
        // Hangul: sílaba y jamo sueltos, el mismo archivo en
        // APFS; descomposición algorítmica U+AC00..D7A3.
        if ('\u{ac00}'..='\u{d7a3}').contains(&c) {
            let sidx = c as u32 - 0xac00;
            clave.push(char::from_u32(0x1100 + sidx / 588).unwrap_or(c));
            clave.push(char::from_u32(0x1161 + (sidx % 588) / 28).unwrap_or(c));
            if sidx % 28 != 0 {
                clave.push(char::from_u32(0x11a7 + sidx % 28).unwrap_or(c));
            }
            continue;
        }
        let (base, marca) = match c {
            'à' => ('a', '\u{300}'), 'á' => ('a', '\u{301}'),
            'â' => ('a', '\u{302}'), 'ã' => ('a', '\u{303}'),
            'ä' => ('a', '\u{308}'), 'å' => ('a', '\u{30a}'),
            'ç' => ('c', '\u{327}'),
            'è' => ('e', '\u{300}'), 'é' => ('e', '\u{301}'),
            'ê' => ('e', '\u{302}'), 'ë' => ('e', '\u{308}'),
            'ì' => ('i', '\u{300}'), 'í' => ('i', '\u{301}'),
            'î' => ('i', '\u{302}'), 'ï' => ('i', '\u{308}'),
            'ñ' => ('n', '\u{303}'),
            'ò' => ('o', '\u{300}'), 'ó' => ('o', '\u{301}'),
            'ô' => ('o', '\u{302}'), 'õ' => ('o', '\u{303}'),
            'ö' => ('o', '\u{308}'), 'ø' => ('o', '\u{338}'),
            'ù' => ('u', '\u{300}'), 'ú' => ('u', '\u{301}'),
            'û' => ('u', '\u{302}'), 'ü' => ('u', '\u{308}'),
            'ý' => ('y', '\u{301}'), 'ÿ' => ('y', '\u{308}'),
            'ā' => ('a', '\u{304}'), 'ă' => ('a', '\u{306}'),
            'ą' => ('a', '\u{328}'), 'ć' => ('c', '\u{301}'),
            'ĉ' => ('c', '\u{302}'), 'ċ' => ('c', '\u{307}'),
            'č' => ('c', '\u{30c}'), 'ď' => ('d', '\u{30c}'),
            'ē' => ('e', '\u{304}'), 'ĕ' => ('e', '\u{306}'),
            'ė' => ('e', '\u{307}'), 'ę' => ('e', '\u{328}'),
            'ě' => ('e', '\u{30c}'), 'ĝ' => ('g', '\u{302}'),
            'ğ' => ('g', '\u{306}'), 'ġ' => ('g', '\u{307}'),
            'ģ' => ('g', '\u{327}'), 'ĥ' => ('h', '\u{302}'),
            'ĩ' => ('i', '\u{303}'), 'ī' => ('i', '\u{304}'),
            'ĭ' => ('i', '\u{306}'), 'į' => ('i', '\u{328}'),
            'ĵ' => ('j', '\u{302}'), 'ķ' => ('k', '\u{327}'),
            'ĺ' => ('l', '\u{301}'), 'ļ' => ('l', '\u{327}'),
            'ľ' => ('l', '\u{30c}'), 'ń' => ('n', '\u{301}'),
            'ņ' => ('n', '\u{327}'), 'ň' => ('n', '\u{30c}'),
            'ō' => ('o', '\u{304}'), 'ŏ' => ('o', '\u{306}'),
            'ő' => ('o', '\u{30b}'), 'ŕ' => ('r', '\u{301}'),
            'ŗ' => ('r', '\u{327}'), 'ř' => ('r', '\u{30c}'),
            'ś' => ('s', '\u{301}'), 'ŝ' => ('s', '\u{302}'),
            'ş' => ('s', '\u{327}'), 'š' => ('s', '\u{30c}'),
            'ţ' => ('t', '\u{327}'), 'ť' => ('t', '\u{30c}'),
            'ũ' => ('u', '\u{303}'), 'ū' => ('u', '\u{304}'),
            'ŭ' => ('u', '\u{306}'), 'ů' => ('u', '\u{30a}'),
            'ű' => ('u', '\u{30b}'), 'ų' => ('u', '\u{328}'),
            'ŵ' => ('w', '\u{302}'), 'ŷ' => ('y', '\u{302}'),
            'ź' => ('z', '\u{301}'), 'ż' => ('z', '\u{307}'),
            'ž' => ('z', '\u{30c}'),
            // APFS también pliega ſ/ς/µ (como clave_ruta_apfs
            // del constructor C): to_lowercase los dejaba y
            // dualſcreen/dualscreen no colisionaban.
            'ſ' => ('s', '\0'), 'ς' => ('σ', '\0'),
            'µ' => ('μ', '\0'),
            _ => (c, '\0'),
        };
        clave.push(base);
        if marca != '\0' {
            clave.push(marca);
        }
    }
    clave
}

/// Texto del kit viejo que entra en kit.toml/respuesta:
/// sin controles, bidi ni invisibles de formato que
/// falsifiquen la ficha (name/marker ya; builds no).
fn sanear_texto_kit(texto: &str) -> String {
    texto.replace(
        |c: char| {
            c.is_control()
                || ('\u{200b}'..='\u{200f}').contains(&c)
                || matches!(c, '\u{00ad}' | '\u{180e}' | '\u{2060}' | '\u{feff}')
                || ('\u{202a}'..='\u{202e}').contains(&c)
                || ('\u{2066}'..='\u{2069}').contains(&c)
                // r50: ALM bidi, invisibles U+2061-2064,
                // formato obsoleto U+206A-206F, tags
                // U+E0001/E0020-E007F y demás invisibles
                // que escapaban a la lista común.
                || ('\u{180b}'..='\u{180d}').contains(&c)
                || ('\u{2061}'..='\u{2064}').contains(&c)
                || ('\u{206a}'..='\u{206f}').contains(&c)
                || ('\u{fff9}'..='\u{fffb}').contains(&c)
                || ('\u{e0020}'..='\u{e007f}').contains(&c)
                || matches!(c, '\u{034f}' | '\u{061c}' | '\u{115f}'
                | '\u{1160}' | '\u{17b4}' | '\u{17b5}'
                | '\u{3164}' | '\u{ffa0}' | '\u{e0001}')
                || c == '\u{2028}' || c == '\u{2029}'
        },
        " ",
    )
}

fn other_game() -> PnkError {
    PnkError::new(
        "other_game",
        "Este kit trae archivos que no son de su juego.",
    )
}

fn is_title_id(s: &str) -> bool {
    s.len() == 16
        && s.bytes()
            .all(|b| b.is_ascii_digit() || (b'A'..=b'F').contains(&b))
}

/// `X.Y.Z`, with a pre-release or build part or without.
fn is_semver(v: &str) -> bool {
    if v.len() > 64 {
        return false;
    }
    // Build tras el primer '+': otro '+' dentro, segmentos
    // vacíos o prerelease numérico con ceros a la izquierda
    // («1.2.3+build+extra», «1.2.3-01») no son semver y el
    // .pnk convertido moría al abrir en vez de caer a 0.0.0.
    let (sin_build, build) = match v.split_once('+') {
        Some((a, b)) => (a, Some(b)),
        None => (v, None),
    };
    let ids_ok = |parte: &str, numerico_sin_ceros: bool| {
        !parte.is_empty()
            && parte.split('.').all(|id| {
                !id.is_empty()
                    && id.bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b == b'-')
                    && !(numerico_sin_ceros
                        && id.bytes().all(|b| b.is_ascii_digit())
                        && id.len() > 1
                        && id.starts_with('0'))
            })
    };
    if build.is_some_and(|b| !ids_ok(b, false)) {
        return false;
    }
    let (nucleo, pre) = match sin_build.split_once('-') {
        Some((a, b)) => (a, Some(b)),
        None => (sin_build, None),
    };
    if pre.is_some_and(|p| !ids_ok(p, true)) {
        return false;
    }
    let core: Vec<&str> = nucleo.split('.').collect();
    core.len() == 3
        && core.iter().all(|n| {
            // Semver de verdad: sin ceros a la izquierda en
            // el nucleo («01.2.3» no abria como version).
            !n.is_empty()
                && n.bytes().all(|b| b.is_ascii_digit())
                && (n.len() == 1 || !n.starts_with('0'))
        })
        && v.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b".-+".contains(&b))
        // Prerelease/build no vacíos ni con segmentos vacíos:
        // «1.2.3-» pasaba y el .pnk convertido no abría.
        && !v.ends_with(['-', '+', '.'])
        && !v.contains("..")
        && !v.contains("-.")
        && !v.contains(".-")
        && !v.contains("-+")
        && !v.contains("+-")
        && !v.contains("+.")
        && !v.contains(".+")
}

/// Every file below `dir`, by its path relative to `dir` with `/` separators.
fn walk(dir: &Path) -> io::Result<Vec<(String, PathBuf)>> {
    let (mut out, mut dirs) = (Vec::new(), vec![(String::new(), dir.to_path_buf())]);
    let mut carpetas = 0usize;
    while let Some((prefix, d)) = dirs.pop() {
        carpetas += 1;
        // Sin tope de carpetas, un millón de carpetas vacías
        // retenían la conversión; el de archivos no las contaba.
        if carpetas > 4096 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "demasiadas carpetas en el kit",
            ));
        }
        for entry in fs::read_dir(d)? {
            let entry = entry?;
            // Nombre no UTF-8: lossy lo renombraba y podía colisionar
            // con otro archivo o colocar mal el suyo.
            let nombre = entry.file_name().into_string().map_err(|_| {
                io::Error::new(io::ErrorKind::InvalidData, "nombre no UTF-8 en el kit")
            })?;
            // Controles/bidi en el nombre: entraban en el
            // .pnk y al instalar creaban archivos que
            // falsifican listas (pack_ios los rechaza).
            if nombre.chars().any(|c| {
                c.is_control()
                    || ('\u{200b}'..='\u{200f}').contains(&c)
                    || matches!(c, '\u{00ad}' | '\u{180e}' | '\u{2060}' | '\u{feff}')
                    || ('\u{202a}'..='\u{202e}').contains(&c)
                    || ('\u{2066}'..='\u{2069}').contains(&c)
                    // r50: ALM bidi, invisibles U+2061-2064,
                    // formato obsoleto U+206A-206F, tags
                    // U+E0001/E0020-E007F y demás invisibles
                    // que escapaban a la lista común.
                    || ('\u{180b}'..='\u{180d}').contains(&c)
                    || ('\u{2061}'..='\u{2064}').contains(&c)
                    || ('\u{206a}'..='\u{206f}').contains(&c)
                    || ('\u{fff9}'..='\u{fffb}').contains(&c)
                    || ('\u{e0020}'..='\u{e007f}').contains(&c)
                    || matches!(c, '\u{034f}' | '\u{061c}' | '\u{115f}'
                    | '\u{1160}' | '\u{17b4}' | '\u{17b5}'
                    | '\u{3164}' | '\u{ffa0}' | '\u{e0001}')
                    || c == '\u{2028}' || c == '\u{2029}'
            }) {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "nombre con controles en el kit",
                ));
            }
            let rel = format!("{prefix}{nombre}");
            let tipo = entry.file_type()?;
            // Un enlace se leía siguiendo su destino fuera de la
            // carpeta, y un FIFO bloqueaba la lectura para siempre.
            if tipo.is_symlink() || (!tipo.is_dir() && !tipo.is_file()) {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "enlace o archivo especial en el kit",
                ));
            }
            if rel.len() > 512 {
                // Ruta imposible en el .pnk (512 bytes): sin
                // tope, un árbol profundo construía prefijos
                // cada vez más largos (cuadrático en memoria).
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "ruta demasiado larga en el kit",
                ));
            }
            if tipo.is_dir() {
                // La cola también cuenta: un millón de carpetas
                // en una sola se encolaban enteras antes de que
                // el tope de carpetas mirara ninguna.
                if dirs.len() + carpetas > 4096 {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidData,
                        "demasiadas carpetas en el kit",
                    ));
                }
                dirs.push((rel + "/", entry.path()));
            } else {
                out.push((rel, entry.path()));
                if out.len() > 4096 {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidData,
                        "demasiadas entradas en el kit",
                    ));
                }
            }
        }
    }
    Ok(out)
}

/// Minúsculas con el plegado APFS que to_lowercase no hace
/// (ſ->s, ς->σ, µ->μ): evil.ſo/prod.keyſ son evil.so/
/// prod.keys en el iPhone y la guarda ASCII los dejaba pasar
/// a profile/ del .pnk convertido.
pub(crate) fn plegar_caso_apfs(s: &str) -> String {
    s.chars()
        .flat_map(char::to_lowercase)
        .map(|c| match c {
            'ſ' => 's',
            'ς' => 'σ',
            'µ' => 'μ',
            _ => c,
        })
        .collect()
}

/// Where a file of the older kit goes in the `.pnk`, or None when no `.pnk` carries it. Its compiled profile.bin stays
/// behind, as the app compiles its own, and so do the shader programs, which the app brings.
/// Claves/código/datos por componente (r89): «prod.keys »,
/// «prod.keys.», «prod.keys/datos», «prod.keys.txt» y
/// «evil.py » pasaban el ends_with exacto y entraban en
/// profile/ del .pnk convertido. Prefijos por punto,
/// como _nombre_prohibido_kit del packer. La tilde de
/// backup tampoco disfraza (r90): «prod.keys~» y
/// «evil.py~» pasaban aquí y en el packer. La usa
/// también la prevalidación de entradas .pnk de
/// trust.rs, porque el guard del vendor es exacto.
pub(crate) fn nombre_prohibido(lower: &str) -> bool {
    // Barra invertida como separador, como el packer:
    // «profile\main» o «profile\romfs\datos.bin» no
    // casaban por componentes aquí (r95).
    let lower = &lower.replace('\\', "/");
    // Particiones de firmware sin extensión (r95).
    const NOMBRES: &[&str] = &[
        "prod.keys", "title.keys", "dev.keys", "main.npdm",
        "package1", "package2", "boot0", "boot1", "prodinfo",
        "cal0", "rawnand", "bct", "firmware.bin",
        // Secretos/carpetas de credenciales y build sin
        // extensión (r96, espejo del packer): .env,
        // id_rsa, credentials.json o .ssh/config
        // entraban en profile/ del .pnk convertido y,
        // vía trust, en el árbol instalado.
        ".env", "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa",
        "credentials", "authorized_keys", "known_hosts",
        ".netrc", ".npmrc", ".pypirc", ".git-credentials",
        ".htpasswd", "wallet", "cookies", "token.json",
        "auth.json", ".ssh", ".git", ".aws", ".gnupg",
        ".kube", "makefile", "dockerfile", "gemfile",
        "rakefile", "justfile", "cmakelists", "package.json",
        // Secretos sin extension (r98, espejo del
        // packer): shadow/passwd, .pgpass,
        // .gitmodules, kubeconfig o .envrc entraban
        // en profile/ del .pnk convertido y, via
        // trust, en el arbol instalado.
        "shadow", "passwd", "gshadow", ".pgpass",
        ".gitmodules", ".gitconfig", ".dockercfg",
        ".terraformrc", ".my.cnf", "kubeconfig", ".envrc",
        // Historial/navegador/clave (r99, espejo
        // del packer): history, logins.json,
        // deploy_key, password o .codex/config
        // entraban en profile/ del .pnk y, via
        // trust, en el arbol instalado.
        "history", "bookmarks", "logins.json", "login data", "deploy_key",
        "privkey", "signing-key", "password", "secret", "id_ed25519_sk",
        "id_ecdsa_sk", "id_xmss", ".codex", ".claude", ".vault-token",
        ".bash_history", ".python_history", ".zsh_history",
    ];
    // Claves sin extensión o con sufijo (r95).
    const PREFIJOS: &[&str] = &[
        "master_key", "masterkey", "master-key", "titlekey",
        "title_key", "keyblob", "tsec_key", "biskey",
        "bis_key", "console_key", "device_key",
    ];
    // Como _nombre_prohibido_kit (r91): la lista del
    // vendor dejaba pasar ticket/cert/nacp/cnmt/npdm
    // (datos y clave del juego) y elf/ips/dll/exe/kip
    // y pyw/pyd/pth (código) al .pnk convertido y, vía
    // trust::revisar_nombres_kit, al árbol instalado.
    // Como _nombre_prohibido_kit (r94): contenedores/
    // imágenes del juego (.img/.sarc/.pack…), scripts
    // (.sh/.wasm/.jar…) y archivos anidados (.zip/
    // .pnk… con claves/código/datos dentro) pasaban
    // al .pnk convertido y, vía trust, al instalado.
    // El .gz a secas no: el pso_manifest.tsv.gz del
    // perfil es legítimo.
    // Como _nombre_prohibido_kit (r95): juego de otra
    // consola, contenedor de clave, anidado comprimido
    // o código de otro lenguaje pasaban el .pnk y
    // oldkit aunque el empaquetador ya vetaba casi
    // todos en tools.zip.
    const EXT: &[&str] = &[
        ".nsp", ".nsz", ".xci", ".xcz", ".nca", ".ncz", ".nso", ".nro",
        ".nup", ".keys", ".key", ".pem", ".p12", ".minisign", ".py",
        ".pyc", ".so", ".dylib", ".tik", ".cert", ".nacp", ".cnmt",
        ".npdm", ".kip", ".elf", ".ips", ".ips32", ".dll", ".exe",
        ".pyw", ".pyd", ".pth", ".img", ".iso", ".rom", ".wad",
        ".pak", ".nrr", ".sarc", ".pack", ".sh", ".command", ".bat",
        ".cmd", ".ps1", ".wasm", ".jar", ".zip", ".tar", ".tgz",
        ".7z", ".rar", ".pnk", ".apk", ".ipa", ".3ds", ".3dsx",
        ".cia", ".cci", ".cxi", ".nds", ".dsi", ".gb", ".gba",
        ".gbc", ".nes", ".sfc", ".smc", ".n64", ".z64", ".v64",
        ".wbfs", ".rvz", ".gcm", ".gcz", ".cso", ".chd", ".nkit",
        ".wud", ".wux", ".rpx", ".dol", ".self", ".sprx", ".vpk",
        ".pbp", ".ciso", ".wia", ".pfx", ".gpg", ".pgp", ".asc",
        ".crt", ".cer", ".der", ".jks", ".keystore", ".ppk",
        ".ovpn", ".kdbx", ".age", ".bks", ".p7b", ".pkcs12",
        ".keytab", ".krb5cc", ".jwk", ".xz", ".bz2", ".zst",
        ".lz4", ".cab", ".dmg", ".deb", ".rpm", ".msi",
        ".appimage", ".crx", ".whl", ".egg", ".gem", ".nupkg",
        ".aab", ".xapk", ".apks", ".snap", ".flatpak", ".tbz2",
        ".txz", ".br", ".sz", ".zpaq", ".lzh", ".arj", ".ace",
        ".zoo", ".arc", ".sit", ".hqx", ".js", ".mjs", ".cjs",
        ".ts", ".tsx", ".jsx", ".rb", ".pl", ".pm", ".lua",
        ".php", ".vbs", ".wsf", ".hta", ".scpt", ".applescript",
        ".psm1", ".psd1", ".zsh", ".fish", ".ksh", ".csh",
        ".bash", ".cs", ".swift", ".kt", ".kts", ".java",
        ".class", ".dex", ".aar", ".a", ".o", ".obj", ".lib",
        ".res", ".tlb", ".ocx", ".cpl", ".drv", ".efi", ".sys",
        ".com", ".scr", ".lnk", ".url", ".desktop", ".service",
        ".workflow", ".action",
        // Fuente nativa, bundles Apple y resto de otra
        // consola/licencia (r96, espejo del packer): el
        // .c/.rs/.go/.metal, un evil.app/…/evil, un
        // .pkg/.rap/.cue o un pickle/.db/.token pasaban
        // el .pnk y oldkit aunque .js/.lua ya caían.
        ".c", ".h", ".cpp", ".cc", ".cxx", ".c++", ".hpp",
        ".hh", ".hxx", ".h++", ".inc", ".inl", ".ipp", ".tpp",
        ".m", ".mm", ".rs", ".go", ".asm", ".s", ".cu", ".cuh",
        ".zig", ".nim", ".d", ".scala", ".sc", ".groovy",
        ".gradle", ".hs", ".lhs", ".ml", ".mli", ".clj",
        ".cljs", ".cljc", ".ex", ".exs", ".erl", ".hrl",
        ".jl", ".r", ".v", ".sv", ".vhdl", ".vhd", ".f90",
        ".f95", ".for", ".pas", ".dpr", ".metal", ".glsl",
        ".hlsl", ".wgsl", ".vert", ".frag", ".geom", ".tesc",
        ".tese", ".pyx", ".pxd", ".pxi", ".ipynb", ".cmake",
        ".mk", ".bc", ".ll", ".def", ".exp", ".pdb", ".ko",
        ".vxd", ".app", ".framework", ".kext", ".xpc",
        ".appex", ".plugin", ".bundle", ".prefpane",
        ".qlgenerator", ".saver", ".component", ".driver",
        ".dext", ".systemextension", ".wdgt", ".xcodeproj",
        ".xcworkspace", ".playground", ".xcplayground",
        ".pkg", ".pup", ".rap", ".rif", ".cetk", ".sfo",
        ".xex", ".xbe", ".cue", ".ccd", ".mds", ".dsk",
        ".adf", ".atr", ".gdi", ".cdi", ".nrg", ".smdh",
        ".mai", ".xcp", ".odex", ".vdex", ".art", ".apkm",
        ".appx", ".msix", ".mpkg", ".edat", ".sdat", ".psarc",
        ".pk3", ".pk4", ".bsp", ".uasset", ".umap", ".unity",
        ".prefab", ".assets", ".pickle", ".pkl", ".joblib",
        ".npy", ".npz", ".db", ".sqlite", ".sqlite3", ".sql",
        ".duckdb", ".mdb", ".accdb", ".onnx", ".pt", ".ckpt",
        ".safetensors", ".gguf", ".env", ".token", ".agekey",
        ".mobileprovision", ".provisionprofile", ".keychain",
        ".keychain-db", ".cred", ".credentials", ".secret",
        ".secrets", ".passwd", ".auth", ".cookie", ".cookies",
        ".session", ".otp", ".totp", ".mnemonic", ".bip39",
        ".xprv", ".wif", ".keyfile", ".keyring", ".jceks",
        ".cacerts", ".truststore", ".p8", ".p10", ".csr",
        ".crl", ".srl", ".rnd", ".lha", ".lz", ".lzo", ".zz",
        ".z01", ".par2", ".torrent", ".aria2", ".crdownload",
        ".download", ".part", ".sparseimage", ".qcow",
        ".qcow2", ".vdi", ".vhd", ".vhdx", ".vmdk", ".ova",
        ".ovf", ".box", ".hdd", ".pvm", ".utm",
        // Activos del juego, media, guardado y config
        // ejecutable (r97, espejo del packer): el
        // .bfres/.bntx/.szs, la media .png/.wav/.mp4,
        // el guardado .sav/.state, el .plist/
        // .mobileconfig/.terminal o el .pdf/.fbx
        // entraban en profile/ del .pnk convertido
        // y, via trust, en el arbol instalado.
        ".bfres", ".bntx", ".szs", ".byaml", ".byml", ".msbt",
        ".msbp", ".bflim", ".bfstm", ".bcstm", ".bfsar", ".bfarc",
        ".bars", ".bwav", ".lopus", ".rstb", ".bftex", ".g1t",
        ".g1m", ".bfcha", ".bfcln", ".bffnt", ".bfrsd", ".yaz0",
        ".tex", ".anim", ".png", ".jpg", ".jpeg", ".gif",
        ".webp", ".bmp", ".tga", ".dds", ".ktx", ".astc",
        ".wav", ".mp3", ".ogg", ".flac", ".aac", ".opus",
        ".m4a", ".mp4", ".mov", ".mkv", ".webm", ".avi",
        ".wmv", ".mpg", ".mpeg", ".mid", ".midi", ".ttf",
        ".otf", ".woff", ".woff2", ".sav", ".srm", ".state",
        ".save", ".slot", ".dsv", ".duc", ".m3u", ".cht",
        ".eep", ".mpk", ".mcr", ".gci", ".plist", ".mobileconfig",
        ".terminal", ".webloc", ".inetloc", ".wflow", ".alfredworkflow", ".xml",
        ".yaml", ".yml", ".ini", ".cfg", ".conf", ".properties",
        ".reg", ".inf", ".pdf", ".doc", ".docx", ".docm",
        ".xls", ".xlsx", ".xlsm", ".ppt", ".pptx", ".pptm",
        ".odt", ".epub", ".mobi", ".azw3", ".cbz", ".cbr",
        ".psd", ".ai", ".blend", ".fbx", ".gltf", ".glb",
        ".usdz", ".swf", ".air", ".appxbundle", ".msixbundle", ".eappx",
        ".xap", ".unity3d", ".pck",
        // Layout/audio que quedaba, web ejecutable,
        // motor ajeno, retro, archivo, firmware y
        // media/documento que quedaba (r98, espejo
        // del packer): el .bflyt/.acb/.wem, la
        // pagina .html/.svg, el atajo .shortcut, el
        // .utoc/.rpa/.rgssad, la ROM .d64/.a26, el
        // .cpio/.wim, el firmware .hex/.dfu, el
        // volcado .dmp/.har, la foto .heic, el
        // correo .eml/.pst o el 3D .stl entraban en
        // profile/ del .pnk convertido y, via
        // trust, en el arbol instalado.
        ".bflyt", ".bflan", ".bfma", ".bgsh", ".acb",
        ".awb", ".hca", ".adx", ".vag", ".at3", ".xma",
        ".wem", ".bnk", ".fsb", ".scd", ".strm",
        ".brstm", ".brsar", ".brfnt", ".tpl", ".bti",
        ".bmd", ".bdl", ".gtx", ".gsh", ".nut", ".pvr",
        ".pkm", ".etc2", ".html", ".htm", ".xhtml",
        ".svg", ".css", ".scss", ".sass", ".less",
        ".vue", ".svelte", ".astro", ".shortcut",
        ".scptd", ".service", ".socket", ".timer",
        ".mount", ".automount", ".swap", ".target",
        ".path", ".slice", ".scope", ".device",
        ".nspawn", ".container", ".volume", ".network",
        ".kube", ".quadlet", ".directory", ".link",
        ".node", ".wat", ".wast", ".wit", ".xaml",
        ".axml", ".storyboard", ".xib", ".entitlements",
        ".apns", ".tscn", ".tres", ".rpy", ".gd",
        ".qml", ".ui", ".utoc", ".ucas", ".upk",
        ".rpa", ".rpyc", ".rgssad", ".rgss2a",
        ".rgss3a", ".rvdata2", ".obb", ".tipa",
        ".cpio", ".xar", ".wim", ".esd", ".swm",
        ".shar", ".sitx", ".sea", ".s19", ".dfu",
        ".ota", ".nand", ".emmc", ".hex", ".srec",
        ".fw", ".dump", ".dmp", ".core", ".mdmp",
        ".hprof", ".har", ".pcap", ".pcapng", ".etl",
        ".evtx", ".crash", ".trace", ".t64", ".a26",
        ".a52", ".a78", ".j64", ".mx1", ".mx2", ".ws",
        ".ngc", ".arduboy", ".fds", ".unf", ".unif",
        ".swc", ".fig", ".mgd", ".agb", ".32x", ".gen",
        ".smd", ".d64", ".prg", ".tzx", ".pce", ".lnx",
        ".jag", ".tap", ".sna", ".z80", ".trd", ".scl",
        ".fdi", ".hdf", ".adz", ".ipf", ".dms", ".wsc",
        ".ngp", ".vb", ".sms", ".gg", ".heic", ".heif",
        ".avif", ".icns", ".ico", ".cur", ".ani",
        ".flv", ".3gp", ".m4v", ".wma", ".aiff", ".aif",
        ".caf", ".amr", ".dts", ".eac3", ".ac3", ".ape",
        ".wv", ".dsf", ".dff", ".mka", ".ogv", ".eml",
        ".mbox", ".msg", ".ics", ".vcf", ".vcs", ".pst",
        ".ost", ".olm", ".emlx", ".rtf", ".ods", ".ots",
        ".ott", ".pages", ".numbers", ".keynote",
        ".wpd", ".lwp", ".sxw", ".abw", ".hwp", ".hwpx",
        ".stl", ".dae", ".dwg", ".dxf", ".step", ".stp",
        ".iges", ".igs", ".3mf", ".amf", ".gcode",
        ".scad", ".skp", ".max", ".lwo", ".lws", ".ply",
        ".x3d", ".wrl", ".vrml", ".3dm", ".rvt", ".ifc",
        ".tfstate", ".tfvars", ".tfplan", ".bak",
        ".swp", ".tmp", ".sig", ".minisig", ".parquet",
        ".arrow", ".avro", ".orc", ".feather", ".h5",
        ".hdf5", ".tflite", ".mlmodel", ".mlpackage",
        ".coreml", ".ggml", ".litertlm", ".jsonl",
        ".geojson", ".kml", ".gpx", ".log",
        // Nintendo/media/secreto/codigo que
        // quedaba (r99, espejo del packer): el
        // .brres/.bcsar/.sharc/.tmd/.wup, el
        // .ktx2/.exr/.bik/.srt/.mod, el
        // .bios/.enc/.kdb/.wal/.vault y el
        // .awk/.coffee/.php3/.sln/.patch/.ear/
        // .chm/.usd entraban en profile/ del
        // .pnk convertido y, via trust, en el
        // arbol instalado.
        ".bfgrp", ".sharc", ".sharcb", ".bphcl", ".ainb", ".baev", ".bxml",
        ".brres", ".bres", ".brmdl", ".brtex", ".brlan", ".brlyt",
        ".brseq", ".brbnk", ".brwar", ".rwav", ".rseq", ".rbnk", ".rwar",
        ".rlyt", ".rlan", ".rfnt", ".rres", ".rmdl", ".rtex", ".szp",
        ".yaz", ".tmd", ".icn", ".bnr", ".bcsar", ".bcfnt", ".bclim",
        ".bcres", ".bctex", ".bclyt", ".bclan", ".cfa", ".3dz", ".wua",
        ".wuhb", ".wup", ".rpl", ".zso", ".trp", ".xdbf", ".gpd", ".stfs",
        ".xiso", ".ktx2", ".basis", ".exr", ".hdr", ".tiff", ".tif",
        ".jp2", ".jxl", ".qoi", ".pcx", ".xbm", ".xpm", ".ppm", ".pgm",
        ".pbm", ".pnm", ".dng", ".cr2", ".nef", ".arw", ".psb", ".xcf",
        ".kra", ".ora", ".sai", ".bik", ".bk2", ".roq", ".mve", ".pss",
        ".sfd", ".fev", ".aax", ".m4b", ".m4p", ".ra", ".rm", ".voc",
        ".gsm", ".mmf", ".srt", ".ass", ".vtt", ".f4v", ".m2ts", ".mts",
        ".vob", ".asf", ".rmvb", ".mod", ".xm", ".it", ".s3m", ".spc",
        ".bios", ".enc", ".encrypted", ".kdb", ".wal", ".shm", ".journal",
        ".ldf", ".mdf", ".ndf", ".dd", ".mem", ".sst", ".ldb", ".sdf",
        ".dbf", ".ccache", ".1pux", ".psafe3", ".kirbi", ".vault",
        ".wallet", ".apikey", ".creds", ".hmac", ".rsa", ".ecdsa",
        ".ed25519", ".priv", ".private", ".p7", ".p7c", ".p7m", ".p7r",
        ".p7s", ".pkcs7", ".pkcs8", ".x509", ".certificate", ".snk",
        ".mar", "history", ".awk", ".bas", ".coffee", ".php3", ".php4",
        ".php5", ".phps", ".phtml", ".jsp", ".asp", ".aspx", ".erb",
        ".ejs", ".sln", ".slnx", ".xcconfig", ".ninja", ".ld", ".patch",
        ".diff", ".map", ".dwp", ".ear", ".war", ".zipx", ".uha", ".pea",
        ".dar", ".lzx", ".kgb", ".alz", ".gadget", ".scf", ".shb", ".shs",
        ".vbe", ".jse", ".wsh", ".application", ".xbap", ".vsix",
        ".snupkg", ".chm", ".lit", ".opf", ".fb2", ".djvu", ".xps",
        ".oxps", ".prc", ".azw", ".cbt", ".usd", ".shp", ".shx", ".prj",
        ".eot", ".ttc", ".dfont", ".fon", ".fnt", ".bdf", ".pcf", ".props",
        ".targets", ".fsx", ".fsi", ".fsproj", ".vbproj",
        // Evento Nintendo, firmware Apple, disco,
        // extension, playlist, documento y proyecto
        // (r100, espejo del packer).
        ".bfevfl", ".bfevtm", ".blarc", ".bfseq", ".gma", ".vdf", ".grf", ".dem", ".ipsw", ".ipcc", ".sparsebundle", ".daa", ".uif", ".toast", ".cdr", ".xpi", ".safariextz", ".oex", ".nex", ".msp", ".mst", ".msm", ".m3u8", ".pls", ".idx", ".sub", ".nfo", ".diz", ".rmd", ".qmd", ".org", ".adoc", ".rst", ".sty", ".cls", ".bib", ".dtx", ".cts", ".tf", ".hcl", ".nix", ".lock", ".opvault", ".agilekeychain", ".vcxproj", ".wixproj", ".wxs", ".wxi", ".suo", ".ipch", ".tlog", ".pch", ".gch", ".ilk", ".rc",
    ];
    // Módulos exefs sin extensión (r92): main/rtld/sdk/
    // subsdkN son el código NSO del juego y la guarda por
    // extensión no los veía; entraban en profile/ del .pnk
    // convertido y, vía trust, en el árbol instalado.
    // Solo el componente final: sdk/ o main/ con tablas
    // dentro es carpeta de perfil, no un módulo.
    let ultimo = lower
        .split('/')
        .filter(|c| !c.is_empty())
        .last()
        .unwrap_or("")
        .trim_end_matches([' ', '.', '~']);
    if matches!(ultimo, "main" | "rtld" | "sdk")
        || ultimo
            .strip_prefix("subsdk")
            .is_some_and(|n| {
                !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit())
            })
    {
        return true;
    }
    lower.split('/').any(|comp| {
        let pelada = comp.trim_end_matches([' ', '.', '~']);
        let mut prefijos: Vec<&str> = pelada
            .char_indices()
            .filter(|(_, c)| *c == '.')
            .map(|(i, _)| &pelada[..i])
            .collect();
        prefijos.push(pelada);
        // romfs/exefs/firmware a secas, no por prefijo
        // de punto: romfs.tsv es del perfil (r95).
        matches!(pelada, "romfs" | "exefs" | "firmware")
            || PREFIJOS.iter().any(|p| pelada.starts_with(p))
            || prefijos.iter().any(|x| {
                NOMBRES.contains(x)
                    || EXT.iter().any(|e| x.ends_with(e))
            })
    })
}

fn place(rel: &str, id: &str) -> Result<Option<String>, PnkError> {
    let lower = plegar_caso_apfs(rel);
    // .so/.dylib y barra invertida también: el .pnk convertido
    // los llevaba y el packer lo rechazaba entero al colocarlo
    // (un kit es solo datos, como el zip local).
    if nombre_prohibido(&lower)
        || rel.contains('\\')
        || validate_zero_game_data(&lower).is_err()
    {
        return Err(PnkError::new(
            "code",
            "Este kit trae código o archivos del juego, y un kit no puede traerlos.",
        ));
    }
    if rel == "kit.tsv" {
        return Ok(None);
    }
    if let Some(play) = rel.strip_prefix(&format!("profiles/{id}.")) {
        return match plegar_caso_apfs(play).as_str() {
            "seed" => Ok(Some("seeds/vk_prewarm.bin".into())), // the profile's vk_prewarm.bin, byte for byte
            "profile.bin" | "programs" => Ok(None),
            _ => Err(other_game()),
        };
    }
    let sub = rel
        .strip_prefix(&format!("dm/games/{id}/"))
        .ok_or_else(other_game)?;
    let base = plegar_caso_apfs(sub.rsplit('/').next().unwrap_or(sub));
    if sub.contains(':')
        || ((base == "game.tsv" || base == "patches.tsv") && sub != base)
    {
        return Err(other_game());
    }
    // Sin caso en lo que se deja fuera o va a shaders/base:
    // en APFS VK_PREWARM.BIN/Shader_Map.tsv/pc_build.tsv son
    // el archivo que el host/packer abre por el nombre en
    // minúsculas, y con la comparación exacta entraban como
    // profile/ saltándose el «se queda fuera» del original.
    let sub_lower = plegar_caso_apfs(sub);
    let build_output = |p: &str| {
        ["__pycache__", ".ds_store", "bin", "obj"]
            .contains(&plegar_caso_apfs(p).as_str())
    };
    Ok(
        if LEFT_OUT
            .iter()
            .any(|f| plegar_caso_apfs(f) == sub_lower)
            || sub_lower.starts_with("mod_ports/")
            || sub.split('/').any(build_output)
        {
            None
        } else if SHADER_TABLES.contains(&sub_lower.as_str()) {
            Some(format!("shaders/base/{sub_lower}"))
        } else {
            Some(format!("profile/{sub}"))
        },
    )
}

/// Text as a TOML string: JSON's escapes are TOML's too, and `s` has no control characters (DEL is the one that differs).
fn toml_str(s: &str) -> String {
    // JSON deja DEL (0x7F) crudo y TOML lo prohíbe en una cadena
    // básica: un display/main con DEL daba un kit.toml que no abre.
    serde_json::Value::from(s)
        .to_string()
        .replace('\u{7f}', "\\u007F")
}

/// kit.toml as peanuts-kits writes it for the same profile, without what the older file does not say: no authors, licence,
/// release date or source.
fn kit_toml(
    id: &str,
    name: &str,
    version: &str,
    profile: &RuntimeProfile,
    files: &BTreeMap<String, Vec<u8>>,
) -> Result<String, PnkError> {
    let meta = &profile.metadata;
    let mut t = format!(
        "format = \"pnk/1\"\nid = \"peanuts/{}\"\ntitle_id = \"{id}\"\nname = {}\nversion = \"{version}\"\n\n\
         [abi]\ncore_api = 2\nmin_app = \"0.2.3\"\nprofile_schema = 8\nshader_chain = 2\n",
        id.to_ascii_lowercase(),
        toml_str(name),
    );
    if meta.baseline > 0 {
        t += &format!("engine_baseline = {}\n", meta.baseline);
    }
    let engine = match profile.engine.family.as_str() {
        "nintendo_sead" => "nintendo",
        "ue4" => "ue4",
        "ue5" => "ue5",
        f if f.starts_with("unity") => "unity",
        _ => "custom",
    };
    t += &format!("\n[game]\nprogram_id = \"{id}\"\nengine = \"{engine}\"\n");
    if !meta.romfs_marker.is_empty() {
        let marker = sanear_texto_kit(&meta.romfs_marker);
        if marker.len() > 512 {
            return Err(not_converted());
        }
        t += &format!("romfs_marker = {}\n", toml_str(&marker));
    }
    // Builds acotados: miles de filas build con la misma
    // display hacían crecer la clave generada sin tope
    // (cuadrático) y el kit.toml resultante no abría.
    if meta.builds.len() > 1024 {
        return Err(not_converted());
    }
    let mut seen = BTreeSet::new();
    let mut seen_keys = BTreeSet::new();
    for build in &meta.builds {
        let cols: Vec<&str> = build.split('\t').collect();
        let tag_saneado = sanear_texto_kit(cols[0]);
        let tag = tag_saneado.as_str();
        let display_saneado =
            sanear_texto_kit(cols.get(1).copied().unwrap_or(""));
        let display = display_saneado.as_str();
        let col = |p: &str| cols.iter().find_map(|c| c.strip_prefix(p));
        let main_saneado =
            sanear_texto_kit(col("main=").ok_or_else(not_converted)?);
        let main = main_saneado.as_str();
        if tag.len() > 256 || display.len() > 256 || main.len() > 256 {
            return Err(not_converted());
        }
        // a display version two builds share (or none) is told apart by the build's own tag
        let mut key = if display.is_empty() || !seen.insert(display.to_string()) {
            format!("{display} ({tag})").trim().to_string()
        } else {
            display.to_string()
        };
        // Una display literal «1.0.0 (1)» chocaba con la clave
        // generada para la segunda «1.0.0»: [builds] duplicado y
        // el kit convertido no abría.
        while !seen_keys.insert(key.clone()) {
            key = format!("{key} ({tag})");
            // Tope de clave: 1024 builds con la misma display
            // la hacían crecer cuadrática hasta MiB.
            if key.len() > 512 {
                return Err(not_converted());
            }
        }
        t += &format!("\n[builds.{}]\nmain = {}\n", toml_str(&key), toml_str(main));
        if let Some(sdk) = col("sdk=") {
            if sdk.len() > 256 {
                return Err(not_converted());
            }
            t += &format!("sdk = {}\n", toml_str(&sanear_texto_kit(sdk)));
        }
        t += "status = \"supported\"\nshaders = \"base\"\n";
    }
    t += "\n[capabilities]\nruntime_tuning = true\n\n[modules]\n";
    let refs: Vec<(&str, &[u8])> = files
        .iter()
        .map(|(p, b)| (p.as_str(), b.as_slice()))
        .collect();
    for (module, digest) in canonical_tree_digest(&refs).map_err(|_| not_converted())? {
        let impact = match module.as_str() {
            "profile" => "code",
            "shaders" => "shaders",
            _ => "play", // seeds
        };
        t += &format!("{module} = {{ sha256 = \"{digest}\", impact = \"{impact}\" }}\n");
    }
    Ok(t)
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "0100000000010000";
    const GAME_TSV: &str = "title_id\t0100000000010000\nname\tA \"Test\" Game\npackage\ttest\nbaseline\t2\n\
        romfs_marker\tSoundData/a.aras\nbuild\t0\t1.0.0\tmain=aa11\tsdk=bb22\nbuild\t1\t1.0.0\tmain=cc33\n";

    /// An older kit's folder with one file more or changed, and the `.pnk` path beside it; both go with the value.
    struct Kit(PathBuf);

    impl Kit {
        fn new(test: &str, extra: &[(&str, &str)]) -> Self {
            let root =
                std::env::temp_dir().join(format!("pn-oldkit-{}-{test}", std::process::id()));
            let _ = fs::remove_dir_all(&root);
            let kit = Self(root);
            kit.put(
                "kit.tsv",
                &format!("format\t1\ntitle_id\t{ID}\nversion\t1.2.3\n"),
            );
            kit.put(&format!("dm/games/{ID}/game.tsv"), GAME_TSV);
            kit.put(&format!("dm/games/{ID}/shader_map.tsv"), "a\tb\n");
            kit.put(&format!("dm/games/{ID}/speedfix/a.bin"), "\0\r\n");
            kit.put(&format!("profiles/{ID}.profile.bin"), "compiled");
            kit.put(&format!("profiles/{ID}.seed"), "seed");
            for (rel, text) in extra {
                kit.put(rel, text);
            }
            kit
        }
        fn put(&self, rel: &str, text: &str) {
            let p = self.0.join("kit").join(rel);
            fs::create_dir_all(p.parent().unwrap()).unwrap();
            fs::write(p, text).unwrap();
        }
        fn out(&self) -> PathBuf {
            self.0.join("out.pnk")
        }
        fn convert(&self) -> Result<String, PnkError> {
            fs::write(self.out(), "an earlier file").unwrap();
            pnk_from_folder(&self.0.join("kit"), &self.out())
        }
        /// The code it is refused with; the file that was at `out`
        /// before must be left exactly as it was.
        fn refused(&self) -> String {
            let code = self.convert().unwrap_err().code;
            assert_eq!(fs::read_to_string(self.out()).unwrap(), "an earlier file");
            code
        }
    }

    impl Drop for Kit {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[cfg(unix)]
    #[test]
    fn abrir_sin_enlace_rechaza_enlace_a_fuera() {
        let dir = std::env::temp_dir().join(format!(
            "pnk-oldkit-enlace-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("prod.keys"), b"secreto").unwrap();
        std::os::unix::fs::symlink(
            dir.join("prod.keys"),
            dir.join("shader_map.tsv"),
        )
        .unwrap();
        assert!(abrir_sin_enlace(&dir.join("shader_map.tsv")).is_err());
        assert!(abrir_sin_enlace(&dir.join("prod.keys")).is_ok());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn extremos_de_carpeta_se_rechazan() {
        // Miles de carpetas en una sola: la cola cuenta, no
        // solo las ya paseadas.
        let kit = Kit::new("muchas", &[]);
        let base = kit.0.join("kit").join("dm/games").join(ID);
        for i in 0..4200 {
            fs::create_dir(base.join(format!("d{i}"))).unwrap();
        }
        assert!(walk(&kit.0.join("kit")).is_err());
        // Versión imposible de larga no es semver.
        assert!(!is_semver(&format!("1.2.{}", "3".repeat(100))));
        assert!(is_semver("1.2.3"));
        // Variantes de caso de lo que se queda fuera / va a
        // shaders/base: en APFS son el mismo archivo.
        for rel in ["VK_PREWARM.BIN", "pc_build.TSV", "BIN/x.tsv",
                    "MOD_PORTS/x.tsv", "readme.md",
                    // ſ es s en APFS: lo que se queda fuera con
                    // grafía larga también se queda fuera.
                    "pc_build.t\u{17f}v", "vk_program\u{17f}.bin",
                    "mod_port\u{17f}/x.tsv", ".d\u{17f}_store/x.tsv"] {
            assert_eq!(
                place(&format!("dm/games/{ID}/{rel}"), ID).unwrap(),
                None,
                "{rel}"
            );
        }
        assert_eq!(
            place(&format!("dm/games/{ID}/Shader_Map.tsv"), ID)
                .unwrap()
                .as_deref(),
            Some("shaders/base/shader_map.tsv")
        );
        assert_eq!(
            place(&format!("dm/games/{ID}/\u{17f}hader_map.tsv"), ID)
                .unwrap()
                .as_deref(),
            Some("shaders/base/shader_map.tsv")
        );
    }

    #[test]
    fn toml_str_escapa_del() {
        assert_eq!(toml_str("a\u{7f}b"), "\"a\\u007Fb\"");
    }

    #[test]
    fn an_older_kit_becomes_an_unsigned_pnk() {
        let kit = Kit::new("round", &[]);
        let answer: serde_json::Value = serde_json::from_str(&kit.convert().unwrap()).unwrap();
        assert_eq!(
            answer,
            serde_json::json!({"ok": true, "title_id": ID, "name": "A \"Test\" Game", "version": "1.2.3"})
        );
        let pnk = pnk::load(&fs::read(kit.out()).unwrap(), &TrustPolicy::default()).unwrap();
        let paths: Vec<&str> = pnk.container.entries.keys().map(String::as_str).collect();
        assert_eq!(
            paths,
            [
                "kit.toml",
                "profile/game.tsv",
                "profile/runtime.toml",
                "profile/speedfix/a.bin",
                "seeds/vk_prewarm.bin",
                "shaders/base/shader_map.tsv"
            ]
        );
        assert_eq!(
            pnk.container.get("profile/speedfix/a.bin"),
            Some(&b"\0\r\n"[..])
        );
        assert_eq!(pnk.verification.state, pnk_format::SignatureState::Unsigned);
        assert_eq!(pnk.manifest.abi.engine_baseline, 2);
        assert_eq!(pnk.manifest.source, None);
        let builds: Vec<&str> = pnk.manifest.builds.keys().map(String::as_str).collect();
        assert_eq!(builds, ["1.0.0", "1.0.0 (1)"]);
    }

    #[test]
    fn a_display_that_looks_generated_does_not_duplicate_builds() {
        let rel = format!("dm/games/{ID}/game.tsv");
        let text = format!("{GAME_TSV}build\t2\t1.0.0 (1)\tmain=dd44\n");
        let kit = Kit::new("builds", &[(&rel, &text)]);
        kit.convert().unwrap();
        let pnk = pnk::load(&fs::read(kit.out()).unwrap(), &TrustPolicy::default()).unwrap();
        let builds: Vec<&str> = pnk.manifest.builds.keys().map(String::as_str).collect();
        assert_eq!(builds, ["1.0.0", "1.0.0 (1)", "1.0.0 (1) (2)"]);
    }

    #[test]
    fn a_kit_without_version_or_seed_has_none() {
        let seed = format!("profiles/{ID}.seed");
        let tsv = format!("format\t1\ntitle_id\t{ID}\nversion\t1.2.3 unsigned\n");
        let kit = Kit::new("bare", &[("kit.tsv", &tsv), (&seed, "")]);
        assert!(kit.convert().unwrap().contains("\"version\":\"0.0.0\""));
        let pnk = pnk::load(&fs::read(kit.out()).unwrap(), &TrustPolicy::default()).unwrap();
        assert_eq!(pnk.container.get("seeds/vk_prewarm.bin"), None);
    }

    #[test]
    fn a_runtime_toml_already_there_is_refused() {
        // También con otra caja: en APFS Runtime.toml es el
        // runtime.toml generado, y el rechazo debe ser el mismo
        // (other_game), no el genérico del duplicado del vendor.
        for name in ["runtime.toml", "Runtime.toml", "RUNTIME.TOML"] {
            let rel = format!("dm/games/{ID}/{name}");
            assert_eq!(
                Kit::new("runtime", &[(&rel, "format = \"pnk-runtime/1\"\n")]).refused(),
                "other_game",
                "{name}"
            );
        }
    }

    #[test]
    fn code_and_game_files_are_refused() {
        for name in [
            "patches.py",
            "__pycache__/patches.pyc",
            "main.nso",
            "evil.so",
            "evil.dylib",
            // Grafía larga: en APFS son evil.so/prod.keys/juego.nsp.
            "evil.\u{17f}o",
            "prod.key\u{17f}",
            "juego.n\u{17f}p",
            "sub\\evil.tsv",
            // Espacio/punto final, carpeta y doble
            // extensión no disfrazan (r89).
            "prod.keys ",
            "prod.keys.",
            "prod.keys/datos",
            "prod.keys.txt",
            "evil.py ",
            "juego.nsp ",
            // Tilde de backup tampoco disfraza (r90).
            "prod.keys~",
            "evil.py~",
            "juego.nsp~",
            // Datos/clave y código fuera de la lista del
            // vendor (r91).
            "title.tik",
            "title.cert",
            "control.nacp",
            "meta.cnmt",
            "otro.npdm",
            "evil.elf",
            "evil.ips",
            "evil.dll",
            "evil.pyw",
            "evil.pth",
            // Módulos exefs sin extensión (r92).
            "main",
            "rtld",
            "sdk",
            "subsdk0",
            "subsdk12",
            "MAIN",
            "main ",
            "subsdk1~",
            // Contenedores del juego, scripts y
            // anidados (r94).
            "romfs.img",
            "juego.iso",
            "main.nrr",
            "ui.sarc",
            "ui.pack",
            "evil.sh",
            "evil.command",
            "evil.ps1",
            "evil.wasm",
            "evil.jar",
            "anidado.zip",
            "anidado.pnk",
            "evil.apk",
            "evil.ipa",
            // Divergencia y firmware (r95).
            "juego.3ds",
            "juego.cia",
            "clave.pfx",
            "clave.kdbx",
            "anidado.xz",
            "anidado.dmg",
            "evil.js",
            "evil.lua",
            "evil.class",
            "master_key_00",
            "titlekey",
            "keyblob",
            "package1",
            "boot0",
            "prodinfo",
            "romfs/datos.bin",
            "exefs/datos.bin",
            "firmware/datos.bin",
            // Fuente nativa, bundle, secreto y otra
            // consola (r96).
            "evil.c",
            "evil.rs",
            "evil.go",
            "evil.metal",
            "Makefile",
            "evil.app/Contents/MacOS/evil",
            "evil.framework/evil",
            ".env",
            "id_rsa",
            "credentials.json",
            ".ssh/config",
            "juego.pkg",
            "licencia.rap",
            "disco.cue",
            "evil.pickle",
            "evil.db",
            "secreto.token",
            // Activo/media/guardado/config (r97).
            "modelo.bfres", "textura.bntx", "ui.szs",
            "datos.byaml", "texto.msbt", "audio.bfstm",
            "foto.png", "musica.wav", "video.mp4",
            "fuente.ttf", "partida.sav", "partida.state",
            "config.plist", "perfil.mobileconfig",
            "evil.terminal", "datos.xml", "doc.pdf",
            "modelo.fbx", "evil.swf", "evil.pck",
            // Layout/audio, web, motor ajeno, retro,
            // archivo, firmware y secreto (r98).
            "ui.bflyt", "audio.acb", "audio.wem",
            "pagina.html", "icono.svg", "evil.shortcut",
            "juego.utoc", "juego.rpa", "juego.rgssad",
            "juego.d64", "juego.a26", "anidado.cpio",
            "anidado.wim", "firmware.hex", "volcado.dmp",
            "foto.heic", "correo.eml", "buzon.pst",
            "modelo.stl", "shadow", ".gitmodules",
            "kubeconfig", "estado.tfstate",
            // Nintendo/media/secreto/codigo (r99).
            "modelo.brres", "audio.bcsar",
            "datos.sharc", "control.tmd",
            "juego.wup", "juego.rpl",
            "textura.ktx2", "foto.exr",
            "video.bik", "subs.srt", "musica.mod",
            "bios.bios", "clave.enc", "bd.kdb",
            "bd.wal", "vault.1pux", "history",
            "logins.json", "deploy_key",
            ".codex/config.toml", "evil.awk",
            "evil.coffee", "evil.php3",
            "evil.phtml", "proyecto.sln",
            "cambio.patch", "anidado.ear",
            "doc.chm", "modelo.usd", "fuente.eot",
            // Evento/firmware/disco/extension (r100).
            "evento.bfevfl", "datos.blarc", "mod.gma",
            "firmware.ipsw", "disco.daa", "ext.xpi",
            "lista.m3u8", "subs.idx", "doc.rst",
            "evil.cts", "infra.tf", "proyecto.vcxproj",
        ] {
            let rel = format!("dm/games/{ID}/{name}");
            assert_eq!(Kit::new("code", &[(&rel, "x")]).refused(), "code", "{name}");
        }
    }

    #[test]
    fn files_of_another_game_are_refused() {
        let other = GAME_TSV.replace(ID, "0100000000020000");
        let own = format!("dm/games/{ID}/game.tsv");
        for (rel, text) in [
            ("dm/games/0100000000020000/game.tsv", GAME_TSV),
            ("profiles/0100000000020000.seed", "x"),
            (own.as_str(), other.as_str()),
        ] {
            assert_eq!(
                Kit::new("other", &[(rel, text)]).refused(),
                "other_game",
                "{rel}"
            );
        }
    }

    #[test]
    fn unicode_duplicates_are_refused() {
        // café NFC y café NFD: dos archivos en Linux, el mismo
        // en APFS al instalar el .pnk convertido.
        let kit = Kit::new(
            "unicode",
            &[
                (&format!("dm/games/{ID}/caf\u{e9}.tsv"), "x"),
                (&format!("dm/games/{ID}/cafe\u{301}.tsv"), "y"),
            ],
        );
        assert_eq!(kit.refused(), "other_game");
        // dualſcreen/dualscreen: el mismo archivo en APFS.
        let kit = Kit::new(
            "unicode2",
            &[
                (&format!("dm/games/{ID}/dual\u{17f}creen.tsv"), "x"),
                (&format!("dm/games/{ID}/dualscreen.tsv"), "y"),
            ],
        );
        assert_eq!(kit.refused(), "other_game");
        // Griego/hangul/cirílico compuestos contra su forma
        // descompuesta: la misma clave APFS (r83).
        assert_eq!(clave_ruta("\u{38f}.tsv"), clave_ruta("\u{3ce}.tsv"));
        assert_eq!(
            clave_ruta("\u{3ce}.tsv"),
            clave_ruta("\u{3c9}\u{301}.tsv")
        );
        assert_eq!(
            clave_ruta("\u{390}.tsv"),
            clave_ruta("\u{3b9}\u{308}\u{301}.tsv")
        );
        assert_eq!(
            clave_ruta("\u{ac00}.tsv"),
            clave_ruta("\u{1100}\u{1161}.tsv")
        );
        assert_eq!(
            clave_ruta("\u{439}.tsv"),
            clave_ruta("\u{438}\u{306}.tsv")
        );
    }

    #[test]
    fn semver_de_verdad_o_no_version() {
        assert!(is_semver("1.2.3"));
        assert!(is_semver("1.2.3-alpha.1+build.5"));
        assert!(!is_semver("1.2.3+build+extra"));
        assert!(!is_semver("1.2.3-01"));
        assert!(!is_semver("1.2.3-alpha..1"));
        assert!(!is_semver("01.2.3"));
    }

    #[test]
    fn what_is_no_kit_is_refused() {
        for tsv in [
            "",
            "format\t2\ntitle_id\t0100000000010000\n",
            "format\t1\ntitle_id\t../../x\n",
            "format\t1\nkind\tmod\ntitle_id\t0100000000010000\n",
            "format\t1\ntitle_id\t0100000000010000\ntitle_id\t0100000000020000\n",
            "format\t1\nformat\t2\ntitle_id\t0100000000010000\n",
        ] {
            assert_eq!(
                Kit::new("not", &[("kit.tsv", tsv)]).refused(),
                "not_kit",
                "{tsv}"
            );
        }
        for gone in ["kit.tsv".to_string(), format!("dm/games/{ID}/game.tsv")] {
            let kit = Kit::new("gone", &[]);
            fs::remove_file(kit.0.join("kit").join(&gone)).unwrap();
            assert_eq!(kit.refused(), "not_kit", "{gone}");
        }
    }

    #[test]
    fn settings_that_do_not_convert_are_refused() {
        let rel = format!("dm/games/{ID}/game.tsv");
        for row in ["no_such_key\t1\n", "build\t2\t1.1.0\tsdk=aa\n"] {
            let text = format!("{GAME_TSV}{row}");
            assert_eq!(
                Kit::new("convert", &[(&rel, &text)]).refused(),
                "convert",
                "{row}"
            );
        }
    }
}
