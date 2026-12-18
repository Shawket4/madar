//! Diagnostics dumps (`madar-diag`). The free functions need no core: the
//! diagnostic screen runs them when the core never started (a crash loop, a
//! failed migration). The two methods hand the running core its part, the
//! remote request a pull brings.
use std::path::{Path, PathBuf};

use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

/// Who and what this build is, for the dump's manifest and claims.
pub struct DiagMeta {
    pub app: String,
    pub app_version: String,
    pub build: String,
    pub platform: String,
    pub os_version: String,
    pub device_model: String,
    pub install_id: String,
}

impl DiagMeta {
    fn into_meta(self, capture: String) -> madar_diag::Meta {
        madar_diag::Meta {
            capture,
            app: self.app,
            app_version: self.app_version,
            build: self.build,
            platform: self.platform,
            os_version: self.os_version,
            device_model: self.device_model,
            install_id: self.install_id,
        }
    }
}

/// A sealed dump on disk, ready to save or send.
pub struct DiagDump {
    pub path: String,
    pub size: u64,
    pub sha256: String,
    /// SQLite's `quick_check` on a scratch copy: `ok`, a problem, or `not_run: …`.
    pub quick_check: String,
    /// Within the server's cap: sending is offered.
    pub sendable: bool,
    /// Who the store says this device is (claims; a branch request matches
    /// a tokenless device by them).
    pub device_id: Option<String>,
    pub device_code: Option<String>,
    pub org_id: Option<String>,
    pub branch_id: Option<String>,
}

/// How a send ended: the server's dump id, or an error code
/// (`not_configured`, `no_request`, `too_large`, `server_full`, `quota`,
/// `offline`, `refused`) with its detail.
pub struct DiagSendResult {
    pub dump_id: Option<String>,
    pub error: Option<String>,
    pub detail: Option<String>,
}

/// The diagnostic screen's words, from the core's table without a core.
#[frb(sync)]
pub fn diag_tr(locale: String, key: String) -> String {
    madar_core::i18n::tr(&locale, &key)
}

/// This build can seal a dump (the owner's keys are in it).
#[frb(sync)]
pub fn diag_available() -> bool {
    !madar_diag::recipients().is_empty()
}

/// A launch's boot starts: how many boots right before it did not finish
/// (from `diag_crash_loop()` on, the diagnostic screen opens by itself).
#[frb(sync)]
pub fn diag_boot_begin(store_dir: String) -> u32 {
    madar_diag::boot::begin(Path::new(&store_dir))
}

/// The boot finished: the count and the pre-boot snapshot go.
#[frb(sync)]
pub fn diag_boot_finished(store_dir: String) {
    madar_diag::boot::finished(Path::new(&store_dir))
}

#[frb(sync)]
pub fn diag_crash_loop() -> u32 {
    madar_diag::boot::CRASH_LOOP
}

/// Copy the store in `store_dir` (cold: the core is not running) and seal it,
/// with the pre-boot snapshot when one is kept, to `<work_dir>/madar-diagnostics.age`.
/// `capture`: `shortcut` | `gesture` | `boot_failure` | `crash_loop`. Never a
/// live copy: a core that may be running is not holding its connection for
/// us, so a torn copy is taken again (`madar_diag::capture`).
pub fn diag_seal(
    store_dir: String,
    work_dir: String,
    capture: String,
    meta: DiagMeta,
) -> Result<DiagDump, MadarError> {
    let (store, work) = (PathBuf::from(store_dir), PathBuf::from(work_dir));
    let internal = |e: madar_diag::DiagError| MadarError::Internal {
        detail: e.to_string(),
    };
    let captured = madar_diag::capture(&store, &work.join("copy"), false).map_err(internal)?;
    let preboot = madar_diag::boot::preboot_dir(&store);
    let meta = meta.into_meta(capture);
    let out = work.join("madar-diagnostics.age");
    let sealed = madar_diag::seal(
        &captured,
        preboot.as_deref(),
        None,
        &meta,
        &madar_diag::recipients(),
        &out,
    );
    let _ = std::fs::remove_dir_all(work.join("copy"));
    let sealed = sealed.map_err(internal)?;
    Ok(DiagDump {
        path: sealed.path.to_string_lossy().into_owned(),
        size: sealed.size,
        sha256: sealed.sha256,
        quick_check: captured.report.quick_check,
        sendable: sealed.size <= madar_diag::MAX_DUMP_BYTES,
        device_id: sealed.identity.device_id,
        device_code: sealed.identity.device_code,
        org_id: sealed.identity.org_id,
        branch_id: sealed.identity.branch_id,
    })
}

/// Send a sealed dump into a request the owner opened. A tokenless device
/// matches a request opened for its branch or for anyone.
pub async fn diag_send(
    dump: DiagDump,
    base_url: String,
    release_secret: String,
    capture: String,
    meta: DiagMeta,
) -> DiagSendResult {
    use madar_diag::UploadError as E;
    let meta = meta.into_meta(capture);
    let identity = madar_diag::Identity {
        device_id: dump.device_id.clone(),
        device_code: dump.device_code,
        org_id: dump.org_id,
        branch_id: dump.branch_id,
        branch_name: None,
    };
    let claims = madar_diag::Claims::from(&meta, &identity);
    let auth = madar_diag::Auth {
        device_id: dump.device_id,
        ..Default::default()
    };
    let result = madar_diag::upload(
        Path::new(&dump.path),
        &base_url,
        &release_secret,
        &auth,
        &claims,
        None,
        &|_, _| {},
    )
    .await;
    let (code, detail) = match result {
        Ok(id) => {
            return DiagSendResult {
                dump_id: Some(id),
                error: None,
                detail: None,
            }
        }
        Err(E::NotConfigured) => ("not_configured", None),
        Err(E::NoRequest) => ("no_request", None),
        Err(E::TooLarge) => ("too_large", None),
        Err(E::ServerFull) => ("server_full", None),
        Err(E::Quota) => ("quota", None),
        Err(E::Offline(d)) => ("offline", Some(d)),
        Err(E::Refused(d)) => ("refused", Some(d)),
    };
    DiagSendResult {
        dump_id: None,
        error: Some(code.into()),
        detail,
    }
}

impl MadarBridge {
    /// This build's release secret and who it is, once after boot, so the core
    /// can answer a request the owner opened for this device. Empty secret: never.
    #[frb(sync)]
    pub fn diag_configure(&self, release_secret: String, meta: DiagMeta) {
        self.inner
            .diag_configure(release_secret, meta.into_meta(String::new()))
    }

    /// A request answered in the background, worded once; `None` when nothing new.
    #[frb(sync)]
    pub fn diag_take_notice(&self) -> Option<String> {
        self.inner.diag_take_notice()
    }
}
