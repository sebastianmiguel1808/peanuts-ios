//! La librería Rust de kits de la app iOS, `libpeanuts_kits.a`: lee,
//! comprueba e instala kits `.pnk` (pnk-kits.md del original) a través de
//! los crates `pnk`. Fork de `crates/android-pack-jni` de Peanuts Native
//! 0.2.3-1 sin la capa JNI: la lógica (`trust`, `oldkit`, `feed` y las
//! funciones de este módulo) es la del original y la frontera con Swift es
//! la C ABI de `ffi.rs` / `include/PeanutsKits.h`, con los mismos JSON de
//! entrada y salida que `PnkNative` en Android:
//! `{"ok":false,"code":…,"error":…}` cuando algo falla.
//!
//! Reglas del original, intactas: un kit es solo datos, nunca código (un
//! `.py` dentro = kit rechazado, aunque venga firmado); `patches.tsv` solo
//! lo cambia un kit firmado; un kit sin firmar (tier 2) solo se instala con
//! el «sí» explícito del jugador; y nada se descarga aquí dentro — esta
//! librería no toca la red, solo archivos que la app ya tiene en local
//! porque el jugador permitió bajarlos o los importó a mano.

pub mod feed;
pub mod ffi;
pub mod oldkit;
pub mod trust;

use std::path::Path;

use pnk::AppSupport;
use pnk::ops::{self as kit_ops, to_json_string};
use pnk_format::{BaselineWindow, PnkError, TrustPolicy};

/// La versión de la librería: la del workspace (`engine/kits/Cargo.toml`).
pub fn pack_version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

/// La ventana de baselines de la app `[F .. E]` (`packer/env_switches.py`
/// `window()` del original): F la época más nueva de un default gate
/// retirado, E la más nueva de cualquiera. Un kit con `engine_baseline`
/// sobre E necesita una app más nueva; bajo F cuenta con defaults que ya no
/// existen. Los mismos valores que Android 0.2.3-1: la época es del motor y
/// de los perfiles, no de la plataforma.
pub const EPOCH_FLOOR: u32 = 0;
pub const EPOCH_CURRENT: u32 = 3;

/// Lo que esta app sabe hacer y un kit puede pedir en su `[abi] needs`. Un
/// kit que nombre algo que no está aquí espera a una app más nueva, se llame
/// como se llame esta versión; un nombre nunca se quita ni cambia de
/// significado (pnk-kits.md, «What a kit needs of the app»).
///
/// Adaptación iOS (audit/kits-packer.md §2 y §6): se heredan las dos del
/// original y se declaran los equivalentes de plataforma — gráficos Metal
/// (no Vulkan/Turnip) y companion como panel dentro del juego (no segunda
/// pantalla). LSFG no tiene equivalente iOS y queda fuera. Un kit que pida
/// `gfx.vulkan`, `driver.turnip`, `gfx.lsfg` o `companion.second-screen`
/// sale en `missing` al verificar y no se instala: se rechaza explicando
/// qué falta, no se finge que funciona.
pub const FEATURES: &[&str] = &[
    "kit.options",
    "kit.recommend",
    "gfx.metal",
    "companion.panel",
];

/// Lo que el original Android puede declarar y esta app no: se nombra para
/// que la ficha del kit explique el rechazo en español, no para aceptarlo.
pub const FEATURES_NO_IOS: &[&str] = &[
    "gfx.vulkan",
    "driver.turnip",
    "gfx.lsfg",
    "companion.second-screen",
];

fn app_support() -> AppSupport<'static> {
    AppSupport::new(EPOCH_FLOOR, EPOCH_CURRENT, FEATURES)
}

pub(crate) fn app_baseline_window() -> BaselineWindow {
    BaselineWindow::new(EPOCH_FLOOR, EPOCH_CURRENT)
}

/// `{"ok":true,…}`: los campos del resultado `pnk` tras la bandera que la
/// app lee primero.
pub(crate) fn with_ok(json: String) -> String {
    match json.strip_prefix('{') {
        Some("}") => "{\"ok\":true}".to_string(),
        Some(rest) => format!("{{\"ok\":true,{rest}"),
        None => json,
    }
}

/// Las características de `needs` que esta app no tiene.
fn missing_features(needs: &[String]) -> Vec<String> {
    let lacks = |n: &&String| !FEATURES.contains(&n.as_str());
    needs.iter().filter(lacks).cloned().collect()
}

/// Qué declara esta app: versión, ventana de baselines y FEATURES, para la
/// ficha de kits y para explicar un rechazo sin adivinar.
pub fn caracteristicas_json() -> String {
    serde_json::json!({
        "ok": true,
        "version": pack_version(),
        "epoch_floor": EPOCH_FLOOR,
        "epoch_current": EPOCH_CURRENT,
        "features": FEATURES,
        "features_no_ios": FEATURES_NO_IOS,
    })
    .to_string()
}

/// Qué es un kit `.pnk` y qué puede hacer (nivel de confianza, capacidades,
/// módulos, baseline), leído y comprobado sin instalarlo, bajo la confianza
/// activa. Añade `missing`: lo que el kit pide en `[abi] needs` y esta app
/// no tiene (en Android ese campo solo salía sin confianza cargada; aquí
/// sale siempre, para que la ficha pueda decir la verdad).
pub fn verificar_kit(pnk_path: &Path) -> Result<String, PnkError> {
    let json = trust::probe_kit_file_trusted(pnk_path)?;
    let mut answer: serde_json::Value =
        serde_json::from_str(&json).map_err(|e| PnkError::new("json", e.to_string()))?;
    let needs: Vec<String> = answer
        .get("needs")
        .and_then(|n| n.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(str::to_string))
                .collect()
        })
        .unwrap_or_default();
    answer["missing"] = missing_features(&needs).into();
    to_json_string(&answer)
}

/// Lo mismo sin confianza cargada (todo kit es tier 2), como el
/// `probe_kit_file` del original; lo usan los tests y el ejemplo.
pub fn probe_kit_file(pnk_path: &Path, policy: &TrustPolicy) -> Result<String, PnkError> {
    let probe = kit_ops::probe_kit_file(pnk_path, policy, Some(app_baseline_window()))?;
    let missing = missing_features(&probe.needs);
    let mut answer =
        serde_json::to_value(&probe).map_err(|e| PnkError::new("json", e.to_string()))?;
    answer["missing"] = missing.into();
    to_json_string(&answer).map(with_ok)
}

/// Comprueba y desempaqueta el kit en `dest_dir` y compila su
/// `profile.bin`; un kit tier 2 (local o sin firmar) solo con
/// `allow_tier2`, que es el «sí» del jugador en su ficha. Un kit que pida
/// una característica que esta app no tiene no se instala aunque el jugador
/// diga que sí a sus datos: el sí es para datos, no para fingir funciones.
pub fn instalar_kit(
    pnk_path: &Path,
    dest_dir: &Path,
    allow_tier2: bool,
) -> Result<String, PnkError> {
    // Una sola lectura y una copia de trabajo junto al destino:
    // verificar el archivo y luego instalarlo por ruta dejaba una
    // ventana para que cambiara entre medias (otro kit, con otras
    // funciones pedidas, instalado con el visto bueno del primero).
    let bytes = trust::read_kit(pnk_path)?;
    let padre = dest_dir
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    std::fs::create_dir_all(padre).map_err(|e| {
        PnkError::new("io", format!("no se pudo preparar la instalación: {e}"))
    })?;
    static SECUENCIA: std::sync::atomic::AtomicU64 =
        std::sync::atomic::AtomicU64::new(0);
    let copia = padre.join(format!(
        ".pnk-copia-{}-{}",
        std::process::id(),
        SECUENCIA.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
    ));
    let resultado = (|| {
        std::fs::write(&copia, &bytes).map_err(|e| {
            PnkError::new("io", format!("no se pudo preparar la instalación: {e}"))
        })?;
        let probe_json = verificar_kit(&copia)?;
        let probe: serde_json::Value = serde_json::from_str(&probe_json)
            .map_err(|e| PnkError::new("json", e.to_string()))?;
        let missing: Vec<String> = probe
            .get("missing")
            .and_then(|m| m.as_array())
            .map(|a| {
                a.iter()
                    .filter_map(|v| v.as_str().map(str::to_string))
                    .collect()
            })
            .unwrap_or_default();
        if !missing.is_empty() {
            return Err(PnkError::new(
                "needs_newer_app",
                format!(
                    "este kit necesita funciones que esta app no tiene: {}",
                    missing.join(", ")
                ),
            ));
        }
        let policy = trust::policy_for_kit_bytes(&bytes);
        install_kit_file(&copia, dest_dir, &policy, allow_tier2)
    })();
    let _ = std::fs::remove_file(&copia);
    resultado
}

/// La instalación del original, con la política ya cortada para el kit.
pub fn install_kit_file(
    pnk_path: &Path,
    dest_dir: &Path,
    policy: &TrustPolicy,
    allow_tier2: bool,
) -> Result<String, PnkError> {
    to_json_string(&kit_ops::install_kit_file(
        pnk_path,
        dest_dir,
        policy,
        allow_tier2,
    )?)
    .map(with_ok)
}

/// Compila el `profile/runtime.toml` de un kit a `profile.bin`.
pub fn compile_profile_file(
    runtime_toml: &Path,
    out_profile_bin: &Path,
) -> Result<String, PnkError> {
    to_json_string(&kit_ops::compile_profile_file(
        runtime_toml,
        out_profile_bin,
        None,
    )?)
    .map(with_ok)
}

/// Qué cambia instalar el kit sobre el ya desempaquetado en
/// `current_pack_dir`: solo jugar, o los shaders o el código a reconstruir.
pub fn diff_kit_impact_files(
    pnk_path: &Path,
    current_pack_dir: &Path,
    policy: &TrustPolicy,
) -> Result<String, PnkError> {
    to_json_string(&kit_ops::diff_kit_impact_files(
        pnk_path,
        current_pack_dir,
        policy,
    )?)
    .map(with_ok)
}

/// La diferencia bajo la confianza activa, como hacía el JNI del original.
pub fn diferencia_kit(pnk_path: &Path, current_pack_dir: &Path) -> Result<String, PnkError> {
    let policy = trust::policy_for_kit_file(pnk_path)?;
    diff_kit_impact_files(pnk_path, current_pack_dir, &policy)
}

/// La GPU bajo los nombres que usan los informes de prueba. En iOS el
/// driver es Metal y el grupo es Apple: no hay Turnip ni drivers de terceros
/// que nombrar, y decir otra cosa sería mentir en el informe.
fn gpu_metal_json(name: &str) -> String {
    serde_json::json!({"gpu": name, "group": "apple", "driver": "metal"}).to_string()
}

/// Verifica y filtra un feed JSON contra una clave pública explícita o
/// (si viene vacía) contra todas las claves de feed de confianza activas
/// cargadas con `pnk_fijar_confianza`. Verificar el feed no descarga nada:
/// el JSON ya lo trajo la app con permiso del jugador.
pub fn verify_and_filter_feed_trusted(
    feed_json: &str,
    sig_hex: &str,
    pubkey_hex: &str,
    installed_json: &str,
) -> String {
    let trimmed = pubkey_hex.trim();
    if !trimmed.is_empty() {
        return verify_and_filter_feed_with_keys(
            feed_json,
            sig_hex,
            &[trimmed.to_string()],
            installed_json,
        );
    }
    let keys = trust::active_feed_pubkeys_hex();
    verify_and_filter_feed_with_keys(feed_json, sig_hex, &keys, installed_json)
}

fn verify_and_filter_feed_with_keys(
    feed_json: &str,
    sig_hex: &str,
    keys: &[String],
    installed_json: &str,
) -> String {
    if keys.is_empty() {
        return serde_json::json!({
            "ok": false,
            "error": "no hay claves de confianza del feed cargadas",
            "signature_verified": false,
            "channel": "",
            "generated_at": "",
            "entries": []
        })
        .to_string();
    }
    let mut last_err =
        "la firma del feed no verifica con ninguna clave de confianza activa".to_string();
    for key in keys {
        let res =
            feed::verify_and_evaluate_feed(feed_json, sig_hex, key, installed_json, &app_support());
        if res.signature_verified {
            return serde_json::to_string(&res).unwrap_or_else(|e| {
                serde_json::json!({
                    "ok": false,
                    "error": format!("no se pudo escribir la respuesta: {e}"),
                    "signature_verified": false,
                    "channel": "",
                    "generated_at": "",
                    "entries": []
                })
                .to_string()
            });
        }
        if let Some(err) = res.error {
            last_err = err;
        }
    }
    serde_json::json!({
        "ok": false,
        "error": last_err,
        "signature_verified": false,
        "channel": "",
        "generated_at": "",
        "entries": []
    })
    .to_string()
}
#[cfg(test)]
mod tests {
    use super::*;
    use pnk::ops::error_json;

    #[test]
    fn la_gpu_ios_es_metal_y_apple() {
        assert_eq!(
            gpu_metal_json("Apple A19 Pro"),
            r#"{"driver":"metal","gpu":"Apple A19 Pro","group":"apple"}"#
        );
    }

    #[test]
    fn las_features_ios_no_declaran_vulkan_turnip_lsfg_ni_segunda_pantalla() {
        for no in FEATURES_NO_IOS {
            assert!(!FEATURES.contains(no), "{no}");
            assert_eq!(missing_features(&[no.to_string()]), [*no]);
        }
        let v: serde_json::Value = serde_json::from_str(&caracteristicas_json()).unwrap();
        assert_eq!(v["ok"], true);
        assert_eq!(v["epoch_current"], EPOCH_CURRENT);
    }

    #[test]
    fn version_is_three_numbers() {
        let parts: Vec<&str> = pack_version().split('.').collect();
        assert_eq!(parts.len(), 3, "{}", pack_version());
        assert!(
            parts
                .iter()
                .all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit())),
            "{}",
            pack_version()
        );
    }

    #[test]
    fn answers_put_ok_first() {
        assert_eq!(with_ok("{}".into()), "{\"ok\":true}");
        assert_eq!(with_ok("{\"a\":1}".into()), "{\"ok\":true,\"a\":1}");
    }

    #[test]
    fn features_are_names_and_a_kit_learns_what_is_missing() {
        let own: Vec<String> = FEATURES.iter().map(|f| f.to_string()).collect();
        pnk_format::check_needs(&own).unwrap();
        assert!(missing_features(&own).is_empty());
        assert_eq!(
            missing_features(&["kit.options".into(), "kit.next".into()]),
            ["kit.next"]
        );
    }

    #[test]
    fn a_missing_kit_is_an_error_answer() {
        let err = probe_kit_file(Path::new("no/such.pnk"), &TrustPolicy::default()).unwrap_err();
        assert!(
            error_json(&err).starts_with("{\"ok\":false,"),
            "{}",
            error_json(&err)
        );
    }

    #[test]
    fn verify_and_filter_feed_trusted_enforces_active_keys_and_accepts_fixes_size() {
        use base64::Engine;
        use ed25519_dalek::{Signer, SigningKey};
        use pnk_format::{
            DelegationEntry, DelegationRole, RevocationEntry, format_delegations_toml,
            format_revocations_toml, key_id_hex, sign_signed_toml,
        };

        fn pk(seed: &[u8; 32]) -> [u8; 32] {
            SigningKey::from_bytes(seed).verifying_key().to_bytes()
        }
        fn b64(b: &[u8]) -> String {
            base64::engine::general_purpose::STANDARD.encode(b)
        }
        fn hex_bytes(b: &[u8]) -> String {
            let mut s = String::with_capacity(b.len() * 2);
            for x in b {
                use std::fmt::Write;
                let _ = write!(&mut s, "{x:02x}");
            }
            s
        }
        fn sig_hex(seed: &[u8; 32], msg: &[u8]) -> String {
            let sig = SigningKey::from_bytes(seed).sign(msg);
            hex_bytes(&sig.to_bytes())
        }
        fn del_entry(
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

        let root_seed = [0x11u8; 32];
        let official_seed = [0x22u8; 32];
        let ci_seed = [0x33u8; 32];
        let maint_seed = [0x44u8; 32];
        let scoped_seed = [0x55u8; 32];
        let expired_seed = [0x66u8; 32];
        let revoked_seed = [0x77u8; 32];

        let root_pk = pk(&root_seed);
        let root_toml = format!(
            "[root_keys]\n{} = \"{}\"\n",
            key_id_hex(&root_pk),
            b64(&root_pk)
        );
        let del_entries = [
            del_entry(&official_seed, DelegationRole::OfficialCatalog, &[], None),
            del_entry(&ci_seed, DelegationRole::TrustedCi, &[], None),
            del_entry(&maint_seed, DelegationRole::Maintainer, &[], None),
            del_entry(
                &scoped_seed,
                DelegationRole::OfficialCatalog,
                &["01000000000abc10"],
                None,
            ),
            del_entry(
                &expired_seed,
                DelegationRole::OfficialCatalog,
                &[],
                Some("2020-01-01"),
            ),
            del_entry(&revoked_seed, DelegationRole::OfficialCatalog, &[], None),
        ];
        let del_toml = sign_signed_toml(
            &root_seed,
            format_delegations_toml(1, &del_entries).as_bytes(),
        )
        .unwrap();
        let rev_toml = sign_signed_toml(
            &root_seed,
            format_revocations_toml(1, &[RevocationEntry::new(key_id_hex(&pk(&revoked_seed)))])
                .as_bytes(),
        )
        .unwrap();

        let store =
            trust::TrustStore::load(root_toml.as_bytes(), Some(&del_toml), Some(&rev_toml), 0, 0)
                .unwrap();
        let active_keys = store.feed_pubkeys_hex("2026-12-20");

        let feed = serde_json::json!({
            "version": 1,
            "channel": "stable",
            "generated_at": "2026-12-20T12:00:00Z",
            "kits": [
                {
                    "title_id": "fixes",
                    "name": "Fixes",
                    "kit_version": "1.0.0",
                    "tier": "official",
                    "engine_baseline": 1,
                    "core_api": 2,
                    "sha256": "a".repeat(64),
                    "download_url": "https://example.com/fixes.pnk",
                    "size": 12345
                }
            ]
        })
        .to_string();

        // Authorized signers: root, unscoped official_catalog, unscoped trusted_ci.
        for seed in [&root_seed, &official_seed, &ci_seed] {
            let out = verify_and_filter_feed_with_keys(
                &feed,
                &sig_hex(seed, feed.as_bytes()),
                &active_keys,
                "[]",
            );
            let v: serde_json::Value = serde_json::from_str(&out).unwrap();
            assert_eq!(v["ok"], true, "expected ok: {out}");
            assert_eq!(v["signature_verified"], true, "expected verified: {out}");
            assert_eq!(v["entries"][0]["title_id"], "fixes");
            assert_eq!(v["entries"][0]["size"], 12345);
        }

        // Rejected signers: maintainer, title-scoped, expired, revoked.
        for seed in [&maint_seed, &scoped_seed, &expired_seed, &revoked_seed] {
            let out = verify_and_filter_feed_with_keys(
                &feed,
                &sig_hex(seed, feed.as_bytes()),
                &active_keys,
                "[]",
            );
            let v: serde_json::Value = serde_json::from_str(&out).unwrap();
            assert_eq!(v["ok"], false, "expected rejection: {out}");
            assert_eq!(v["signature_verified"], false, "expected unverified: {out}");
        }

        // Empty active key list fails closed.
        let out_empty = verify_and_filter_feed_with_keys(
            &feed,
            &sig_hex(&root_seed, feed.as_bytes()),
            &[],
            "[]",
        );
        let v_empty: serde_json::Value = serde_json::from_str(&out_empty).unwrap();
        assert_eq!(v_empty["ok"], false);
        assert_eq!(v_empty["signature_verified"], false);
    }
}
