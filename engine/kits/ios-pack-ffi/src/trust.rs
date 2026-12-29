// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 davdxpx

//! The app's `.pnk` trust: the bundled root keys and the root-signed `delegations.toml` / `revocations.toml`
//! (pnk-format `delegation.rs`), turned into a [`TrustPolicy`] for each kit and active feed signing keys.
//! Loaded through `nativeSetTrust`; without root keys every call keeps `TrustPolicy::default()` (signed kits stay tier 2).

use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::Path;
use std::sync::{PoisonError, RwLock};
use std::time::{SystemTime, UNIX_EPOCH};

use pnk::ops::{ProbeKitResult, probe_kit_bytes as pnk_probe_kit_bytes, to_json_string};
use pnk_format::{
    DelegationEntry, DelegationRole, MAX_ARCHIVE_BYTES, PnkError, TrustPolicy, TrustTier,
    check_date_window, check_serial_not_rolled_back, open_container, parse_and_verify_delegations,
    parse_and_verify_revocations, parse_kit_manifest, parse_root_keys_bytes,
};

/// Verified trust documents; a kit's policy is cut from them per title and per day ([`TrustStore::policy_for`]).
#[derive(Debug, Clone)]
pub struct TrustStore {
    root_keys: HashMap<String, [u8; 32]>,
    delegations: Vec<DelegationEntry>,
    delegations_root: String,
    revoked: HashSet<String>,
    pub delegations_serial: u64,
    pub revocations_serial: u64,
}

impl TrustStore {
    /// Verifies the documents against `root_keys_toml`. A document is refused (`rollback`) when its serial is below
    /// the highest one the app accepted before; a missing document counts as serial 0.
    pub fn load(
        root_keys_toml: &[u8],
        delegations: Option<&[u8]>,
        revocations: Option<&[u8]>,
        min_delegations_serial: u64,
        min_revocations_serial: u64,
    ) -> Result<Self, PnkError> {
        let root_keys = parse_root_keys_bytes(root_keys_toml)?;
        // Tope de raíces: un documento de 4 MiB con miles de
        // claves se clonaba en cada política y verificar el
        // feed probaba miles de claves. El empaquetado trae una.
        if root_keys.len() > 64 {
            return Err(PnkError::new(
                "size",
                "demasiadas claves raíz en el documento de confianza",
            ));
        }
        let revocations = revocations
            .map(|b| parse_and_verify_revocations(b, &root_keys, &HashSet::new()))
            .transpose()?;
        let revocations_serial = revocations.as_ref().map_or(0, |d| d.serial);
        check_serial_not_rolled_back(
            revocations_serial,
            min_revocations_serial,
            "revocations.toml",
        )?;
        let revoked = revocations
            .as_ref()
            .map(|d| d.key_id_set())
            .unwrap_or_default();
        // The list was checked against no revocations; a list whose only signers it revokes cannot vouch for itself.
        // Note: with a single bundled root key this blocks self-revocation; if a second root key is added later,
        // tighten this check to require at least one unrevoked root signer.
        if let Some(d) = &revocations
            && d.signed_by_root_key_ids
                .iter()
                .all(|id| revoked.contains(id))
        {
            return Err(PnkError::new(
                "revoked",
                "revocations.toml solo lo firman claves raíz que él mismo revoca",
            ));
        }

        let delegations = delegations
            .map(|b| parse_and_verify_delegations(b, &root_keys, &revoked))
            .transpose()?;
        let delegations_serial = delegations.as_ref().map_or(0, |d| d.serial);
        check_serial_not_rolled_back(
            delegations_serial,
            min_delegations_serial,
            "delegations.toml",
        )?;
        // Topes de confianza: los documentos admiten 4 MiB y
        // decenas de miles de revocaciones/delegaciones se
        // clonaban en cada policy_for (cada verificación de kit
        // en el hilo principal). Ninguna confianza real se
        // acerca a estos números.
        if revoked.len() > 10_000 {
            return Err(PnkError::new(
                "size",
                "demasiadas revocaciones en el documento de confianza",
            ));
        }
        if let Some(d) = &delegations
            && (d.entries.len() > 10_000
                || d.entries
                    .iter()
                    .any(|e| e.scope_title_ids.len() > 1000))
        {
            return Err(PnkError::new(
                "size",
                "demasiadas delegaciones en el documento de confianza",
            ));
        }
        let (delegations, delegations_root) = delegations
            .map(|d| {
                (
                    d.entries,
                    d.signed_by_root_key_ids
                        .into_iter()
                        .next()
                        .unwrap_or_default(),
                )
            })
            .unwrap_or_default();

        Ok(Self {
            root_keys,
            delegations,
            delegations_root,
            revoked,
            delegations_serial,
            revocations_serial,
        })
    }

    /// Root key IDs, sorted.
    pub fn root_key_ids(&self) -> Vec<String> {
        let mut ids: Vec<String> = self.root_keys.keys().cloned().collect();
        ids.sort();
        ids
    }

    /// Hex-encoded Ed25519 public keys authorized to sign the global kit feed on `today`:
    /// unrevoked root keys plus unrevoked, unexpired `official_catalog` / `trusted_ci` delegated keys
    /// (unscoped or global scope).
    pub fn feed_pubkeys_hex(&self, today: &str) -> Vec<String> {
        // Reloj no válido (centinela): ninguna delegación vale,
        // ni siquiera una con valid_from futuro lejano que el
        // centinela pondría en ventana. Quedan las raíces.
        let mut keys = Vec::new();
        let mut vistas = HashSet::new();
        let mut root_ids: Vec<&String> = self.root_keys.keys().collect();
        root_ids.sort();
        for id in root_ids {
            if !self.revoked.contains(id) {
                let hex = bytes_to_hex(&self.root_keys[id]);
                if vistas.insert(hex.clone()) {
                    keys.push(hex);
                }
            }
        }
        for e in &self.delegations {
            if today == RELOJ_NO_VALIDO {
                break;
            }
            if !matches!(
                e.role,
                DelegationRole::OfficialCatalog | DelegationRole::TrustedCi
            ) {
                continue;
            }
            if !e.scope_title_ids.is_empty() {
                continue;
            }
            if self.revoked.contains(&e.key_id) {
                continue;
            }
            if check_date_window(
                e.valid_from.as_deref(),
                e.expires_at.as_deref(),
                Some(today),
                "delegation",
            )
            .is_err()
            {
                continue;
            }
            let hex = bytes_to_hex(&e.pubkey);
            if !vistas.contains(&hex) {
                vistas.insert(hex.clone());
                keys.push(hex);
            }
        }
        keys
    }

    /// The delegated keys that may sign `title_id` on `today` (unrevoked, in their date window, in their scope).
    fn delegations_for<'a>(
        &'a self,
        title_id: &'a str,
        today: &'a str,
    ) -> impl Iterator<Item = &'a DelegationEntry> {
        self.delegations.iter().filter(move |e| {
            today != RELOJ_NO_VALIDO
                && !self.revoked.contains(&e.key_id)
                && check_date_window(
                    e.valid_from.as_deref(),
                    e.expires_at.as_deref(),
                    Some(today),
                    "delegation",
                )
                .is_ok()
                && (e.scope_title_ids.is_empty()
                    || e.scope_title_ids
                        .iter()
                        .any(|t| t.eq_ignore_ascii_case(title_id)))
        })
    }

    /// The policy for one kit: official_catalog / trusted_ci keys as official, maintainer keys as trusted creators.
    pub fn policy_for(&self, title_id: &str, today: &str) -> TrustPolicy {
        let mut policy = TrustPolicy::default();
        // Con el reloj fuera de rango no hay fecha que a la vez
        // caduque lo caducado y no active lo futuro: el
        // centinela pondría en ventana un certificado de kit
        // con valid_from lejano. Sin claves, el kit queda
        // tier 2 hasta que el reloj vuelva a ser creíble.
        if today != RELOJ_NO_VALIDO {
            policy.root_keys = self.root_keys.clone();
        }
        policy.revoked_key_ids = self.revoked.clone();
        policy.now_utc_date = Some(today.to_string());
        for e in self.delegations_for(title_id, today) {
            let keys = match e.role.tier() {
                TrustTier::Official => &mut policy.official_keys,
                TrustTier::TrustedCreator => &mut policy.trusted_creator_keys,
                _ => continue, // a role this app does not know trusts nothing
            };
            keys.insert(e.key_id.clone(), e.pubkey);
        }
        policy
    }

    /// Names the root and role behind a kit verified through `delegations.toml`.
    fn annotate(&self, res: &mut ProbeKitResult, today: &str) {
        if res.delegated_by_root.is_some() {
            return;
        }
        let entry = self
            .delegations_for(&res.title_id, today)
            .find(|e| res.verified_key_ids.contains(&e.key_id));
        if let Some(e) = entry {
            res.delegated_by_root = Some(self.delegations_root.clone());
            res.delegation_role = Some(e.role.as_str().to_string());
        }
    }
}

fn bytes_to_hex(bytes: &[u8; 32]) -> String {
    let mut out = String::with_capacity(64);
    for b in bytes {
        use std::fmt::Write;
        let _ = write!(&mut out, "{b:02x}");
    }
    out
}

static ACTIVE: RwLock<Option<TrustStore>> = RwLock::new(None);
/// Lo más nuevo aceptado en este proceso, aunque la confianza se
/// limpie después: limpiar y cargar otra raíz (o seriales más
/// viejos) saltaba el anti-rollback y el cambio de raíz de R10.
static MEMORIA: RwLock<Option<TrustStore>> = RwLock::new(None);

/// Installs the process-wide trust (`nativeSetTrust`). Without root keys trust is cleared (every kit tier 2).
/// A refused update leaves the previously accepted store untouched so a bad remote refresh cannot downgrade trust;
/// if no store was loaded yet, trust remains empty.
pub fn set_trust(
    root_keys_toml: Option<&[u8]>,
    delegations: Option<&[u8]>,
    revocations: Option<&[u8]>,
    min_delegations_serial: u64,
    min_revocations_serial: u64,
) -> Result<String, PnkError> {
    if root_keys_toml.is_none() && (delegations.is_some() || revocations.is_some()) {
        // Sin claves raíz los documentos se ignoraban en silencio
        // y la confianza quedaba limpia fingiendo haber cargado.
        return Err(PnkError::new(
            "argumento",
            "documentos de confianza sin claves raíz: no se cargan",
        ));
    }
    let mut loaded = root_keys_toml
        .map(|r| {
            TrustStore::load(
                r,
                delegations,
                revocations,
                min_delegations_serial,
                min_revocations_serial,
            )
        })
        .transpose();
    let mut slot = ACTIVE.write().unwrap_or_else(PoisonError::into_inner);
    // Anti-rollback tambien dentro del proceso: cargar documentos
    // mas viejos que los ya aceptados (serial menor) no rebaja la
    // confianza aunque el llamante pase min_serial 0; el suelo es
    // el store activo. Limpiar (sin claves raiz) sigue valiendo.
    // Cambiar las claves raiz en proceso tampoco vale, aunque
    // el serial sea el mismo: un store firmado por otra raiz
    // sustituia la confianza aceptada sin bajar seriales. Se
    // compara el material, no solo los id (truncados a 64
    // bits). La rotacion de raiz llega con la app.
    let mut memoria = MEMORIA.write().unwrap_or_else(PoisonError::into_inner);
    let suelo = memoria.as_ref().or(slot.as_ref());
    if let (Ok(Some(nuevo)), Some(activo)) = (&loaded, suelo)
        && nuevo.root_keys != activo.root_keys
    {
        return Err(PnkError::new(
            "rollback",
            "claves raiz distintas de las ya aceptadas: no se cargan",
        ));
    }
    // Sin documento no hay rollback que valga: cargar solo la
    // raíz deja las delegaciones fuera (fail-closed). Con
    // documento, un serial menor que el ya aceptado sí es
    // rollback aunque la confianza se hubiera limpiado.
    if let (Ok(Some(nuevo)), Some(activo)) = (&loaded, suelo)
        && ((delegations.is_some()
             && nuevo.delegations_serial < activo.delegations_serial)
            || (revocations.is_some()
                && nuevo.revocations_serial < activo.revocations_serial))
    {
        return Err(PnkError::new(
            "rollback",
            "documentos de confianza mas viejos que los ya aceptados: no se cargan",
        ));
    }
    // El mismo serial con otro contenido tampoco sustituye:
    // una revocacion desaparecia o una delegacion cambiaba
    // sin subir el serial, y el anti-rollback no lo veia.
    // Cambiar el contenido exige un serial mayor.
    if let (Ok(Some(nuevo)), Some(activo)) = (&loaded, suelo)
        && ((delegations.is_some()
             && nuevo.delegations_serial == activo.delegations_serial
             && (nuevo.delegations != activo.delegations
                 || nuevo.delegations_root != activo.delegations_root))
            || (revocations.is_some()
                && nuevo.revocations_serial == activo.revocations_serial
                && nuevo.revoked != activo.revoked))
    {
        return Err(PnkError::new(
            "rollback",
            "documentos de confianza con el mismo serial y otro contenido: no se cargan",
        ));
    }
    // Y las delegaciones de esa recarga se verificaron en
    // load() sin revocaciones (el documento no venía): si las
    // firma solo una raíz que las revocaciones recordadas
    // revocan, la carga completa las rechazaba y la parcial
    // las concedía con las revocaciones restauradas debajo.
    // Se reverifican contra el conjunto recordado.
    if revocations.is_none()
        && let Some(bytes) = delegations
        && let Some(activo) = suelo
        && !activo.revoked.is_empty()
        && let Ok(Some(nuevo)) = &mut loaded
    {
        match parse_and_verify_delegations(
            bytes,
            &nuevo.root_keys,
            &activo.revoked,
        ) {
            Ok(doc) => {
                nuevo.delegations_root = doc
                    .signed_by_root_key_ids
                    .into_iter()
                    .next()
                    .unwrap_or_default();
            }
            Err(e) => return Err(e),
        }
    }
    // Omitir revocaciones en una recarga parcial no las retira:
    // cargar solo delegaciones nuevas dejaba el store activo sin
    // revocaciones y una clave revocada volvía a ser de confianza
    // hasta la siguiente carga completa. Retirarlas exige un
    // documento de revocaciones con serial mayor (o limpiar la
    // confianza entera). Omitir delegaciones sí es fail-closed.
    // También tras limpiar: la memoria recuerda las
    // revocaciones aunque el store activo esté vacío, y cargar
    // solo delegaciones tras un clear las perdía igual que la
    // recarga parcial de R14 (clave revocada de confianza).
    if revocations.is_none()
        && let Ok(Some(nuevo)) = &mut loaded
        && let Some(activo) = suelo
        && (activo.revocations_serial > 0 || !activo.revoked.is_empty())
    {
        nuevo.revoked = activo.revoked.clone();
        nuevo.revocations_serial = activo.revocations_serial;
    }
    match loaded {
        Ok(store) => {
            let json = serde_json::json!({
                "ok": true,
                "root_key_ids": store.as_ref().map(TrustStore::root_key_ids).unwrap_or_default(),
                "delegations_serial": store.as_ref().map_or(0, |s| s.delegations_serial),
                "revocations_serial": store.as_ref().map_or(0, |s| s.revocations_serial),
            });
            // Memoria por documento: cargar solo delegaciones
            // nuevas (sin revocaciones) no actualizaba la
            // memoria entera y, tras limpiar, las delegaciones
            // anteriores volvían como si nunca hubiera habido
            // unas más nuevas (rollback entre documentos).
            if let Some(nuevo) = &store {
                match memoria.as_mut() {
                    None => *memoria = Some(nuevo.clone()),
                    Some(m) => {
                        if delegations.is_some()
                            && nuevo.delegations_serial
                                >= m.delegations_serial
                        {
                            m.delegations = nuevo.delegations.clone();
                            m.delegations_root =
                                nuevo.delegations_root.clone();
                            m.delegations_serial =
                                nuevo.delegations_serial;
                        }
                        if revocations.is_some()
                            && nuevo.revocations_serial
                                >= m.revocations_serial
                        {
                            m.revoked = nuevo.revoked.clone();
                            m.revocations_serial =
                                nuevo.revocations_serial;
                        }
                    }
                }
            }
            *slot = store;
            Ok(json.to_string())
        }
        Err(e) => Err(e),
    }
}

/// Active hex-encoded Ed25519 public keys authorized to verify the global kit feed right now.
pub fn active_feed_pubkeys_hex() -> Vec<String> {
    let guard = ACTIVE.read().unwrap_or_else(PoisonError::into_inner);
    let today = today_utc();
    guard
        .as_ref()
        .map(|s| s.feed_pubkeys_hex(&today))
        .unwrap_or_default()
}

/// Fecha centinela de reloj no válido: ninguna delegación ni
/// certificado fechado vale con ella (ver `policy_for`).
pub(crate) const RELOJ_NO_VALIDO: &str = "9999-12-31";

/// Today's UTC date as `YYYY-MM-DD` from the device clock.
/// Un reloj fuera de [2026-01-01, 2100-01-01) no es una fecha en
/// la que confiar: antes de la época daba 1970-01-01 y una
/// delegación caducada sin valid_from volvía a valer atrasando
/// el reloj. Fuera de rango se responde el centinela y quien lo
/// recibe no concede delegaciones ni certificados (una fecha
/// lejana activaría lo que tiene valid_from futuro).
pub fn today_utc() -> String {
    fecha_utc(SystemTime::now().duration_since(UNIX_EPOCH).ok()
        .map(|d| d.as_secs() / 86_400))
}

fn fecha_utc(days: Option<u64>) -> String {
    // 2026-01-01 = día 20454; 2100-01-01 = día 47482.
    match days {
        Some(d) if (20_454..47_482).contains(&d) => {
            civil_date(d as i64)
        }
        _ => RELOJ_NO_VALIDO.to_string(),
    }
}

/// Days since 1970-01-01 to `YYYY-MM-DD` (proleptic Gregorian, civil_from_days).
fn civil_date(days: i64) -> String {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}")
}

pub(crate) fn read_kit(path: &Path) -> Result<Vec<u8>, PnkError> {
    use std::io::Read;
    // Sin la ruta en el error: sale en JSON a Swift y puede
    // enseñarse/compartirse con el contenedor entero.
    let io = |e: std::io::Error| {
        PnkError::new("io", format!("no se pudo leer el kit: {e}"))
    };
    // Sin seguir enlaces, como el packer y oldkit: un kit
    // por enlace se verificaba/instalaba como el destino
    // aunque el registrado era otro archivo.
    let meta = fs::symlink_metadata(path).map_err(io)?;
    // Un FIFO/dispositivo bloqueaba la lectura para siempre y una
    // carpeta no es un kit: solo archivo regular.
    if !meta.is_file() {
        return Err(PnkError::new(
            "io",
            "el kit no es un archivo".to_string(),
        ));
    }
    if meta.len() > MAX_ARCHIVE_BYTES as u64 {
        return Err(PnkError::new(
            "size",
            format!("el kit pasa de {MAX_ARCHIVE_BYTES} bytes"),
        ));
    }
    // Acotado al leer, no solo al medir: si el archivo crece entre
    // el stat y la lectura, fs::read se lo comía entero.
    let mut bytes = Vec::new();
    // Sin bloquear al abrir: entre el stat y el open, el archivo
    // podía cambiarse por un FIFO y la lectura colgaba para
    // siempre. O_NONBLOCK y fstat sobre el descriptor abierto.
    #[cfg(any(target_os = "macos", target_os = "ios",
              target_os = "tvos", target_os = "watchos"))]
    const O_NONBLOCK: i32 = 0x0004;
    #[cfg(any(target_os = "linux", target_os = "android"))]
    const O_NONBLOCK: i32 = 0o4000;
    #[cfg(not(any(target_os = "macos", target_os = "ios",
                  target_os = "tvos", target_os = "watchos",
                  target_os = "linux", target_os = "android")))]
    const O_NONBLOCK: i32 = 0;
    #[cfg(any(target_os = "macos", target_os = "ios",
              target_os = "tvos", target_os = "watchos"))]
    const O_NOFOLLOW: i32 = 0x0100;
    #[cfg(any(target_os = "linux", target_os = "android"))]
    const O_NOFOLLOW: i32 = 0o400000;
    #[cfg(not(any(target_os = "macos", target_os = "ios",
                  target_os = "tvos", target_os = "watchos",
                  target_os = "linux", target_os = "android")))]
    const O_NOFOLLOW: i32 = 0;
    #[cfg(unix)]
    let archivo = {
        use std::os::unix::fs::OpenOptionsExt;
        fs::OpenOptions::new()
            .read(true)
            .custom_flags(O_NONBLOCK | O_NOFOLLOW)
            .open(path)
            .map_err(io)?
    };
    #[cfg(not(unix))]
    let archivo = fs::File::open(path).map_err(io)?;
    if !archivo.metadata().map_err(io)?.is_file() {
        return Err(PnkError::new(
            "io",
            "el kit no es un archivo".to_string(),
        ));
    }
    archivo
        .take(MAX_ARCHIVE_BYTES as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(io)?;
    if bytes.len() > MAX_ARCHIVE_BYTES {
        return Err(PnkError::new(
            "size",
            format!("el kit pasa de {MAX_ARCHIVE_BYTES} bytes"),
        ));
    }
    Ok(bytes)
}

/// Prevalidación de nombres del .pnk en nuestra capa
/// (r90, residual de r89): el guard del vendor
/// (pnk-format/guard.rs) mira el nombre final exacto o
/// el sufijo, así que «profile/prod.keys.txt»,
/// «profile/prod.keys/datos», «profile/juego.nsp.txt»
/// y hasta «profile/evil.py» verificaban e instalaban
/// y quedaban en el árbol instalado, aunque el packer
/// ya no los colocara. Corregirlo en vendor rompe el
/// checksum de cargo vendoring; aquí se miran solo los
/// nombres del directorio central (sin descomprimir
/// otra vez el kit entero) con la misma regla por
/// componente de oldkit/packer. Un contenedor
/// malformado no se juzga aquí: devuelve Ok y el
/// vendor da su error, como antes.
pub(crate) fn revisar_nombres_kit(bytes: &[u8]) -> Result<(), PnkError> {
    let le16 = |b: &[u8], en: usize| -> Option<usize> {
        b.get(en..en + 2)
            .map(|s| u16::from_le_bytes([s[0], s[1]]) as usize)
    };
    let le32 = |b: &[u8], en: usize| -> Option<usize> {
        b.get(en..en + 4)
            .map(|s| u32::from_le_bytes([s[0], s[1], s[2], s[3]]) as usize)
    };
    // EOCD exacto al final y sin comentario, como el
    // vendor: con otra forma no es un .pnk que él acepte.
    let Some(eocd) = bytes.len().checked_sub(22) else {
        return Ok(());
    };
    if &bytes[eocd..eocd + 4] != b"PK\x05\x06" || bytes[eocd + 20..] != [0, 0] {
        return Ok(());
    }
    let (Some(total), Some(cd_tam), Some(cd_off)) = (
        le16(bytes, eocd + 10),
        le32(bytes, eocd + 12),
        le32(bytes, eocd + 16),
    ) else {
        return Ok(());
    };
    if cd_off.checked_add(cd_tam) != Some(eocd) {
        return Ok(());
    }
    let mut pos = cd_off;
    for _ in 0..total {
        if pos.checked_add(46).is_none_or(|fin| fin > eocd)
            || &bytes[pos..pos + 4] != b"PK\x01\x02"
        {
            return Ok(());
        }
        let (Some(nombre_len), Some(extra_len), Some(comentario_len)) = (
            le16(bytes, pos + 28),
            le16(bytes, pos + 30),
            le16(bytes, pos + 32),
        ) else {
            return Ok(());
        };
        let nombre_ini = pos + 46;
        let Some(nombre_fin) = nombre_ini.checked_add(nombre_len) else {
            return Ok(());
        };
        let Some(siguiente) = nombre_fin
            .checked_add(extra_len)
            .and_then(|n| n.checked_add(comentario_len))
        else {
            return Ok(());
        };
        if siguiente > eocd {
            return Ok(());
        }
        if let Ok(nombre) = std::str::from_utf8(&bytes[nombre_ini..nombre_fin])
            && crate::oldkit::nombre_prohibido(
                &crate::oldkit::plegar_caso_apfs(nombre),
            )
        {
            return Err(PnkError::new(
                "code",
                "Este kit trae código o archivos del juego, y un kit no puede traerlos.",
            ));
        }
        pos = siguiente;
    }
    Ok(())
}

fn kit_title_id(bytes: &[u8]) -> String {
    open_container(bytes)
        .and_then(|c| parse_kit_manifest(c.kit_toml()))
        .map(|m| m.title_id)
        .unwrap_or_default()
}

/// The active policy for an in-memory kit (`TrustPolicy::default()` when no trust is loaded).
pub fn policy_for_kit_bytes(bytes: &[u8]) -> TrustPolicy {
    let guard = ACTIVE.read().unwrap_or_else(PoisonError::into_inner);
    guard.as_ref().map_or_else(TrustPolicy::default, |s| {
        s.policy_for(&kit_title_id(bytes), &today_utc())
    })
}

/// Política y ficha de un kit bajo UNA sola foto de la
/// confianza activa: pedirlas por separado dejaba una ventana
/// para que una revocación cargada entre medias juzgara la
/// ficha con la confianza nueva e instalara con la política
/// vieja (clave revocada todavía oficial al instalar).
pub fn policy_y_probe_kit_bytes(
    bytes: &[u8],
) -> (TrustPolicy, Result<String, PnkError>) {
    let guard = ACTIVE.read().unwrap_or_else(PoisonError::into_inner);
    let today = today_utc();
    let policy = guard.as_ref().map_or_else(TrustPolicy::default, |s| {
        s.policy_for(&kit_title_id(bytes), &today)
    });
    let probe = revisar_nombres_kit(bytes).and_then(|()| {
        pnk_probe_kit_bytes(bytes, &policy, Some(crate::app_baseline_window()))
            .and_then(|mut res| {
                if let Some(store) = guard.as_ref() {
                    store.annotate(&mut res, &today);
                }
                to_json_string(&res).map(crate::with_ok)
            })
    });
    (policy, probe)
}

/// [`policy_for_kit_bytes`] for a kit file.
pub fn policy_for_kit_file(path: &Path) -> Result<TrustPolicy, PnkError> {
    let guard = ACTIVE.read().unwrap_or_else(PoisonError::into_inner);
    let Some(store) = guard.as_ref() else {
        return Ok(TrustPolicy::default());
    };
    Ok(store.policy_for(&kit_title_id(&read_kit(path)?), &today_utc()))
}

/// `nativeProbeKit` under the active trust, naming the root behind a `delegations.toml` key.
pub fn probe_kit_file_trusted(path: &Path) -> Result<String, PnkError> {
    probe_kit_bytes_trusted(&read_kit(path)?)
}

/// Lo mismo desde los bytes ya leídos: instalar leía el kit,
/// escribía la copia y lo releía entero para verificarlo.
pub fn probe_kit_bytes_trusted(bytes: &[u8]) -> Result<String, PnkError> {
    revisar_nombres_kit(bytes)?;
    let guard = ACTIVE.read().unwrap_or_else(PoisonError::into_inner);
    let today = today_utc();
    let policy = guard.as_ref().map_or_else(TrustPolicy::default, |s| {
        s.policy_for(&kit_title_id(bytes), &today)
    });
    let mut res = pnk_probe_kit_bytes(bytes, &policy, Some(crate::app_baseline_window()))?;
    if let Some(s) = guard.as_ref() {
        s.annotate(&mut res, &today);
    }
    to_json_string(&res).map(crate::with_ok)
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::Engine;
    use ed25519_dalek::SigningKey;
    use pnk_format::{
        RevocationEntry, build_pnk_zip_with_cert, canonical_module_digest, format_delegations_toml,
        format_revocations_toml, key_id_hex, sign_kit_cert, sign_kit_toml, sign_signed_toml,
    };

    const TITLE: &str = "01000000000abc10";
    const OTHER: &str = "01000000000abc20";
    const TODAY: &str = "2026-12-17";
    const ROOT: [u8; 32] = [0x11; 32];
    const OFFICIAL: [u8; 32] = [0x22; 32];
    const MAINTAINER: [u8; 32] = [0x33; 32];
    const SCOPED: [u8; 32] = [0x44; 32];
    const EXPIRED: [u8; 32] = [0x55; 32];

    fn pk(seed: &[u8; 32]) -> [u8; 32] {
        SigningKey::from_bytes(seed).verifying_key().to_bytes()
    }

    fn root_keys_toml() -> Vec<u8> {
        let pk = pk(&ROOT);
        format!(
            "[root_keys]\n{} = \"{}\"\n",
            key_id_hex(&pk),
            base64_std(&pk)
        )
        .into_bytes()
    }

    fn base64_std(b: &[u8]) -> String {
        base64::engine::general_purpose::STANDARD.encode(b)
    }

    fn entry(
        seed: &[u8; 32],
        role: DelegationRole,
        scope: &[&str],
        expires_at: Option<&str>,
    ) -> DelegationEntry {
        let mut e = DelegationEntry::new(pk(seed), role);
        e.scope_title_ids = scope.iter().map(|s| s.to_string()).collect();
        e.expires_at = expires_at.map(str::to_string);
        e
    }

    fn delegations(serial: u64) -> Vec<u8> {
        let entries = [
            entry(&OFFICIAL, DelegationRole::OfficialCatalog, &[], None),
            entry(&MAINTAINER, DelegationRole::Maintainer, &[], None),
            entry(&SCOPED, DelegationRole::TrustedCi, &[TITLE], None),
            entry(
                &EXPIRED,
                DelegationRole::OfficialCatalog,
                &[],
                Some("2026-01-01"),
            ),
        ];
        sign_signed_toml(&ROOT, format_delegations_toml(serial, &entries).as_bytes()).unwrap()
    }

    fn revocations(serial: u64, seeds: &[&[u8; 32]]) -> Vec<u8> {
        let entries: Vec<RevocationEntry> = seeds
            .iter()
            .map(|s| RevocationEntry::new(key_id_hex(&pk(s))))
            .collect();
        sign_signed_toml(&ROOT, format_revocations_toml(serial, &entries).as_bytes()).unwrap()
    }

    fn kit(title_id: &str, signer: &[u8; 32], cert: Option<&[u8]>) -> Vec<u8> {
        let rt = b"format = \"pnk-runtime/1\"\n[engine]\nfamily = \"custom\"\npreset = \"custom_v1\"\n[metadata]\nbaseline = 1\n";
        let sha = canonical_module_digest(&[("profile/runtime.toml", rt)]);
        let kit_toml = format!(
            "format = \"pnk/1\"\nid = \"peanuts/{title_id}\"\ntitle_id = \"{title_id}\"\nname = \"Test\"\nversion = \"1.0.0\"\n\
             signers = [\"{}\"]\n[abi]\ncore_api = 2\nmin_app = \"0.3.0\"\nprofile_schema = 8\nshader_chain = 2\nengine_baseline = 1\n\
             [game]\nprogram_id = \"{title_id}\"\nengine = \"custom\"\n[capabilities]\nruntime_tuning = true\n\
             [modules]\nprofile = {{ sha256 = \"{sha}\", impact = \"play\" }}\n",
            base64_std(&pk(signer))
        );
        let sig = sign_kit_toml(signer, kit_toml.as_bytes());
        build_pnk_zip_with_cert(
            kit_toml.as_bytes(),
            Some(&sig),
            cert,
            &[("profile/runtime.toml", rt, false)],
        )
        .unwrap()
    }

    fn tier(store: &TrustStore, kit: &[u8]) -> Result<TrustTier, PnkError> {
        let title = parse_kit_manifest(open_container(kit).unwrap().kit_toml())
            .unwrap()
            .title_id;
        pnk::load(kit, &store.policy_for(&title, TODAY)).map(|k| k.verification.tier)
    }

    fn store(revoked: &[&[u8; 32]]) -> TrustStore {
        TrustStore::load(
            &root_keys_toml(),
            Some(&delegations(2)),
            Some(&revocations(1, revoked)),
            0,
            0,
        )
        .unwrap()
    }

    #[test]
    fn delegated_keys_give_official_and_trusted_creator_tiers() {
        let s = store(&[]);
        assert_eq!(s.root_key_ids(), vec![key_id_hex(&pk(&ROOT))]);
        assert_eq!(
            tier(&s, &kit(TITLE, &OFFICIAL, None)).unwrap(),
            TrustTier::Official
        );
        assert_eq!(
            tier(&s, &kit(TITLE, &MAINTAINER, None)).unwrap(),
            TrustTier::TrustedCreator
        );
        assert_eq!(
            tier(&s, &kit(TITLE, &[0x66; 32], None)).unwrap(),
            TrustTier::LocalUnsigned
        );

        let mut res = pnk_probe_kit_bytes(
            &kit(TITLE, &OFFICIAL, None),
            &s.policy_for(TITLE, TODAY),
            None,
        )
        .unwrap();
        s.annotate(&mut res, TODAY);
        assert_eq!(
            res.delegated_by_root.as_deref(),
            Some(key_id_hex(&pk(&ROOT)).as_str())
        );
        assert_eq!(res.delegation_role.as_deref(), Some("official_catalog"));
    }

    #[test]
    fn feed_pubkeys_include_root_and_unscoped_official_only() {
        let s = store(&[]);
        let keys = s.feed_pubkeys_hex(TODAY);
        assert!(keys.contains(&bytes_to_hex(&pk(&ROOT))));
        assert!(keys.contains(&bytes_to_hex(&pk(&OFFICIAL))));
        assert!(!keys.contains(&bytes_to_hex(&pk(&MAINTAINER))));
        assert!(!keys.contains(&bytes_to_hex(&pk(&SCOPED))));
        assert!(!keys.contains(&bytes_to_hex(&pk(&EXPIRED))));

        let revoked_store = store(&[&OFFICIAL]);
        let rkeys = revoked_store.feed_pubkeys_hex(TODAY);
        assert!(rkeys.contains(&bytes_to_hex(&pk(&ROOT))));
        assert!(!rkeys.contains(&bytes_to_hex(&pk(&OFFICIAL))));
    }

    #[test]
    fn a_delegation_scope_holds_and_an_expired_delegation_lapses() {
        let s = store(&[]);
        assert_eq!(
            tier(&s, &kit(TITLE, &SCOPED, None)).unwrap(),
            TrustTier::Official
        );
        assert_eq!(
            tier(&s, &kit(&TITLE.to_ascii_uppercase(), &SCOPED, None)).unwrap(),
            TrustTier::Official
        );
        assert_eq!(
            tier(&s, &kit(OTHER, &SCOPED, None)).unwrap(),
            TrustTier::LocalUnsigned
        );
        assert_eq!(
            tier(&s, &kit(TITLE, &EXPIRED, None)).unwrap(),
            TrustTier::LocalUnsigned
        );
        assert!(
            s.policy_for(TITLE, "2025-12-31")
                .official_keys
                .contains_key(&key_id_hex(&pk(&EXPIRED)))
        );
    }

    #[test]
    fn a_revoked_delegated_key_is_refused() {
        let s = store(&[&OFFICIAL]);
        assert_eq!(
            tier(&s, &kit(TITLE, &OFFICIAL, None)).unwrap_err().code,
            "revoked"
        );
        assert_eq!(
            tier(&s, &kit(TITLE, &MAINTAINER, None)).unwrap(),
            TrustTier::TrustedCreator
        );
    }

    #[test]
    fn kit_cert_scope_and_root_come_from_the_bundled_root() {
        let s = TrustStore::load(&root_keys_toml(), None, None, 0, 0).unwrap();
        let signer = [0x77; 32];
        let cert = sign_kit_cert(
            &ROOT,
            &pk(&signer),
            DelegationRole::Maintainer,
            &[TITLE],
            None,
            Some("2027-01-01"),
        )
        .unwrap();
        assert_eq!(
            tier(&s, &kit(TITLE, &signer, Some(&cert))).unwrap(),
            TrustTier::TrustedCreator
        );
        assert_eq!(
            tier(&s, &kit(OTHER, &signer, Some(&cert)))
                .unwrap_err()
                .code,
            "scope"
        );
        let kit = kit(TITLE, &signer, Some(&cert));
        assert_eq!(
            pnk::load(&kit, &TrustPolicy::default())
                .unwrap()
                .verification
                .tier,
            TrustTier::LocalUnsigned
        );
    }

    #[test]
    fn older_documents_and_foreign_signatures_are_refused() {
        let root = root_keys_toml();
        let d = delegations(2);
        let r = revocations(1, &[]);
        let s = TrustStore::load(&root, Some(&d), Some(&r), 2, 1).unwrap();
        assert_eq!((s.delegations_serial, s.revocations_serial), (2, 1));
        assert_eq!(
            TrustStore::load(&root, Some(&d), Some(&r), 3, 0)
                .unwrap_err()
                .code,
            "rollback"
        );
        assert_eq!(
            TrustStore::load(&root, Some(&d), Some(&r), 0, 2)
                .unwrap_err()
                .code,
            "rollback"
        );
        assert_eq!(
            TrustStore::load(&root, None, Some(&r), 1, 0)
                .unwrap_err()
                .code,
            "rollback"
        );

        let self_revoking = revocations(3, &[&ROOT]);
        assert_eq!(
            TrustStore::load(&root, None, Some(&self_revoking), 0, 0)
                .unwrap_err()
                .code,
            "revoked"
        );

        let foreign =
            sign_signed_toml(&[0x99; 32], format_delegations_toml(5, &[]).as_bytes()).unwrap();
        assert_eq!(
            TrustStore::load(&root, Some(&foreign), None, 0, 0)
                .unwrap_err()
                .code,
            "signature"
        );
        let mut tampered = d.clone();
        tampered[30] ^= 1;
        assert!(TrustStore::load(&root, Some(&tampered), None, 0, 0).is_err());
    }

    #[test]
    fn reloj_no_valido_no_activa_delegaciones_ni_certificados() {
        // Delegación con valid_from futuro lejano y sin caducidad:
        // el centinela la pondría en ventana si solo se mirara la
        // fecha. Sin reloj creíble no vale ninguna delegación y
        // la política va sin claves (certificado futuro tampoco).
        let mut futura = entry(&OFFICIAL, DelegationRole::OfficialCatalog, &[], None);
        futura.valid_from = Some("9000-01-01".to_string());
        let doc = sign_signed_toml(
            &ROOT,
            format_delegations_toml(7, &[futura]).as_bytes(),
        )
        .unwrap();
        let s = TrustStore::load(&root_keys_toml(), Some(&doc), None, 0, 0).unwrap();
        let feed = s.feed_pubkeys_hex(RELOJ_NO_VALIDO);
        assert!(feed.contains(&bytes_to_hex(&pk(&ROOT))));
        assert!(!feed.contains(&bytes_to_hex(&pk(&OFFICIAL))));
        let policy = s.policy_for(TITLE, RELOJ_NO_VALIDO);
        assert!(policy.root_keys.is_empty());
        assert!(policy.official_keys.is_empty());
        assert!(policy.trusted_creator_keys.is_empty());
    }

    #[test]
    fn read_kit_no_ensena_la_ruta_en_el_error() {
        let ruta = Path::new("/private/var/mobile/Containers/secreto/kit.pnk");
        let error = read_kit(ruta).unwrap_err();
        assert!(!error.message.contains("/private"), "{}", error.message);
        assert!(!error.message.contains("secreto"), "{}", error.message);
    }

    #[test]
    fn set_trust_preserves_valid_store_on_refusal_and_clears_when_none() {
        let json = set_trust(Some(&root_keys_toml()), Some(&delegations(2)), None, 0, 0).unwrap();
        assert!(json.contains("\"delegations_serial\":2"), "{json}");
        assert!(
            !policy_for_kit_bytes(&kit(TITLE, &OFFICIAL, None))
                .official_keys
                .is_empty()
        );
        assert!(set_trust(Some(&root_keys_toml()), Some(&delegations(2)), None, 3, 0).is_err());
        // Rollback dentro del proceso: serial 1 tras el 2 aceptado
        // no rebaja la confianza aunque min_serial sea 0.
        assert_eq!(
            set_trust(Some(&root_keys_toml()), Some(&delegations(1)), None, 0, 0)
                .unwrap_err()
                .code,
            "rollback"
        );
        // El mismo serial con otro contenido tampoco sustituye.
        let vacias =
            sign_signed_toml(&ROOT, format_delegations_toml(2, &[]).as_bytes()).unwrap();
        assert_eq!(
            set_trust(Some(&root_keys_toml()), Some(&vacias), None, 0, 0)
                .unwrap_err()
                .code,
            "rollback"
        );
        assert!(
            !policy_for_kit_bytes(&kit(TITLE, &OFFICIAL, None))
                .official_keys
                .is_empty()
        );
        set_trust(None, None, None, 0, 0).unwrap();
        assert!(
            policy_for_kit_bytes(&kit(TITLE, &OFFICIAL, None))
                .root_keys
                .is_empty()
        );
        // Otra raiz con el mismo serial no sustituye la aceptada.
        set_trust(Some(&root_keys_toml()), None, None, 0, 0).unwrap();
        let otra = pk(&[0x99; 32]);
        let otra_toml = format!(
            "[root_keys]\n{} = \"{}\"\n",
            key_id_hex(&otra),
            base64_std(&otra)
        );
        assert_eq!(
            set_trust(Some(otra_toml.as_bytes()), None, None, 0, 0)
                .unwrap_err()
                .code,
            "rollback"
        );
        // Limpiar no olvida: tras el clear, otra raíz o un
        // serial viejo siguen siendo rollback en este proceso.
        set_trust(None, None, None, 0, 0).unwrap();
        assert_eq!(
            set_trust(Some(otra_toml.as_bytes()), None, None, 0, 0)
                .unwrap_err()
                .code,
            "rollback"
        );
        assert_eq!(
            set_trust(Some(&root_keys_toml()), Some(&delegations(1)), None, 0, 0)
                .unwrap_err()
                .code,
            "rollback"
        );
        // Avanzar solo un documento también se recuerda: con
        // delegaciones 3 y sin revocaciones, limpiar y volver
        // a las 2 es rollback aunque la memoria guardara un
        // serial de revocaciones mayor que el del store nuevo.
        set_trust(
            Some(&root_keys_toml()),
            Some(&delegations(2)),
            Some(&revocations(1, &[])),
            0,
            0,
        )
        .unwrap();
        set_trust(Some(&root_keys_toml()), Some(&delegations(3)), None, 0, 0).unwrap();
        set_trust(None, None, None, 0, 0).unwrap();
        assert_eq!(
            set_trust(Some(&root_keys_toml()), Some(&delegations(2)), None, 0, 0)
                .unwrap_err()
                .code,
            "rollback"
        );
        // Recarga parcial sin revocaciones: las revocadas no
        // vuelven a ser de confianza por omitir el documento.
        set_trust(
            Some(&root_keys_toml()),
            Some(&delegations(3)),
            Some(&revocations(2, &[&OFFICIAL])),
            0,
            0,
        )
        .unwrap();
        let json =
            set_trust(Some(&root_keys_toml()), Some(&delegations(4)), None, 0, 0).unwrap();
        assert!(json.contains("\"revocations_serial\":2"), "{json}");
        assert!(
            !policy_for_kit_bytes(&kit(TITLE, &OFFICIAL, None))
                .official_keys
                .contains_key(&key_id_hex(&pk(&OFFICIAL)))
        );
        // Y tras limpiar: cargar solo delegaciones nuevas no
        // resucita la clave revocada que la memoria recuerda.
        set_trust(None, None, None, 0, 0).unwrap();
        let json =
            set_trust(Some(&root_keys_toml()), Some(&delegations(5)), None, 0, 0).unwrap();
        assert!(json.contains("\"revocations_serial\":2"), "{json}");
        assert!(
            !policy_for_kit_bytes(&kit(TITLE, &OFFICIAL, None))
                .official_keys
                .contains_key(&key_id_hex(&pk(&OFFICIAL)))
        );
        set_trust(None, None, None, 0, 0).unwrap();
    }

    #[test]
    fn the_bundled_root_key_file_loads() {
        let bundled = include_bytes!("../../trust/root_keys.toml");
        let s = TrustStore::load(bundled, None, None, 0, 0).unwrap();
        assert_eq!(s.root_key_ids(), vec!["4a264e92aec74b19".to_string()]);
    }

    #[cfg(unix)]
    #[test]
    fn read_kit_rechaza_un_fifo_sin_colgarse() {
        let dir = std::env::temp_dir().join(format!(
            "pnk-read-kit-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let fifo = dir.join("kit.pnk");
        assert!(std::process::Command::new("mkfifo")
            .arg(&fifo)
            .status()
            .unwrap()
            .success());
        assert_eq!(read_kit(&fifo).unwrap_err().code, "io");
        let regular = dir.join("regular.pnk");
        fs::write(&regular, b"kit").unwrap();
        assert_eq!(read_kit(&regular).unwrap(), b"kit");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn nombres_disfrazados_del_pnk_se_rechazan_en_nuestra_capa() {
        // El guard del vendor es exacto/sufijo (r89/r90):
        // estos verificaban e instalaban y quedaban en
        // el árbol instalado. build_pnk_zip los acepta
        // igual que el vendor al abrirlos.
        for nombre in [
            "profile/prod.keys.txt",
            "profile/prod.keys/datos",
            "profile/juego.nsp.txt",
            "profile/evil.py",
            "profile/evil.py/datos",
            // Fuera de la lista del vendor (r91): ticket
            // y nacp verificaban e instalaban igual.
            "profile/title.tik",
            "profile/control.nacp",
            // Módulo exefs sin extensión (r92).
            "profile/main",
            "profile/subsdk0",
            // Contenedor del juego, script y anidado
            // (r94): verificaban e instalaban igual.
            "profile/romfs.img",
            "profile/evil.sh",
            "profile/anidado.zip",
            // Divergencia y firmware (r95).
            "profile/juego.3ds",
            "profile/clave.pfx",
            "profile/anidado.xz",
            "profile/evil.js",
            "profile/master_key_00",
            "profile/package1",
            "profile/romfs/datos.bin",
            // Fuente nativa, bundle Apple, secreto sin
            // extensión y otra consola (r96).
            "profile/evil.c",
            "profile/evil.rs",
            "profile/evil.metal",
            "profile/evil.app/Contents/MacOS/evil",
            "profile/.env",
            "profile/id_rsa",
            "profile/credentials.json",
            "profile/.ssh/config",
            "profile/juego.pkg",
            "profile/licencia.rap",
            "profile/evil.pickle",
            "profile/secreto.token",
            // Activo/media/guardado/config (r97).
            "profile/modelo.bfres",
            "profile/textura.bntx",
            "profile/foto.png",
            "profile/video.mp4",
            "profile/partida.sav",
            "profile/config.plist",
            "profile/evil.terminal",
            "profile/doc.pdf",
            "profile/evil.pck",
            // Layout/audio, web, motor ajeno, retro,
            // archivo, firmware y secreto (r98).
            "profile/ui.bflyt",
            "profile/audio.acb",
            "profile/pagina.html",
            "profile/evil.shortcut",
            "profile/juego.utoc",
            "profile/juego.rpa",
            "profile/juego.d64",
            "profile/anidado.cpio",
            "profile/firmware.hex",
            "profile/foto.heic",
            "profile/correo.eml",
            "profile/modelo.stl",
            "profile/shadow",
            "profile/.gitmodules",
            // Nintendo/media/secreto/codigo (r99).
            "profile/modelo.brres",
            "profile/audio.bcsar",
            "profile/datos.sharc",
            "profile/juego.wup",
            "profile/textura.ktx2",
            "profile/video.bik",
            "profile/musica.mod",
            "profile/bios.bios",
            "profile/clave.enc",
            "profile/bd.wal",
            "profile/history",
            "profile/logins.json",
            "profile/.codex/config.toml",
            "profile/evil.awk",
            "profile/evil.php3",
            "profile/cambio.patch",
            "profile/anidado.ear",
            "profile/doc.chm",
            "profile/modelo.usd",
            // Evento/firmware/disco/extension (r100).
            "profile/evento.bfevfl",
            "profile/firmware.ipsw",
            "profile/ext.xpi",
            "profile/lista.m3u8",
            "profile/evil.cts",
        ] {
            let pnk = build_pnk_zip_with_cert(
                b"format = \"pnk/1\"\n",
                None,
                None,
                &[(nombre, b"x", false)],
            )
            .unwrap();
            assert_eq!(
                revisar_nombres_kit(&pnk).unwrap_err().code,
                "code",
                "{nombre}"
            );
            assert_eq!(
                probe_kit_bytes_trusted(&pnk).unwrap_err().code,
                "code",
                "{nombre}"
            );
        }
        for nombre in [
            "profile/game.tsv",
            "profile/patches.tsv",
            "shaders/base/shader_map.tsv",
            "seeds/vk_prewarm.bin",
            // Carpeta sdk/ con tabla: dato, no módulo (r92).
            "profile/sdk/datos.tsv",
            "profile/main.tsv",
            // El manifiesto .tsv.gz es legítimo (r94).
            "profile/pso_manifest.tsv.gz",
            // romfs.tsv es tabla del perfil, no la
            // carpeta romfs/ del juego (r95).
            "profile/romfs.tsv",
        ] {
            let pnk = build_pnk_zip_with_cert(
                b"format = \"pnk/1\"\n",
                None,
                None,
                &[(nombre, b"x", false)],
            )
            .unwrap();
            assert!(revisar_nombres_kit(&pnk).is_ok(), "{nombre}");
        }
        // Malformado: no se juzga aquí, el vendor da su error.
        assert!(revisar_nombres_kit(b"no es un zip").is_ok());
    }

    #[test]
    fn civil_dates() {
        assert_eq!(civil_date(0), "1970-01-01");
        assert_eq!(civil_date(11_016), "2000-02-29");
        assert_eq!(civil_date(19_723), "2024-01-01");
        assert_eq!(civil_date(20_804), "2026-12-17");
        assert_eq!(today_utc().len(), 10);
        // Reloj atrasado/adelantado: centinela que caduca, no 1970.
        assert_eq!(fecha_utc(None), "9999-12-31");
        assert_eq!(fecha_utc(Some(0)), "9999-12-31");
        assert_eq!(fecha_utc(Some(20_453)), "9999-12-31");
        assert_eq!(fecha_utc(Some(20_454)), "2026-01-01");
        assert_eq!(fecha_utc(Some(47_482)), "9999-12-31");
    }
}
