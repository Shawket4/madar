//! Diagnostics dumps for a device that cannot work or sync.
//!
//! The local store's raw files are copied byte for byte (never through SQLite,
//! so a broken file stays exactly as broken), sealed into one age-encrypted
//! file to the owner's public keys, and uploaded in resumable chunks to an
//! upload the owner opened. Nothing here needs `madar-core`: the diagnostic
//! mode runs it while the core is dead.
//!
//! Plaintext layout (a zip): `manifest.json`, `db/<store file>`,
//! `preboot/<store file>` (the snapshot taken before a suspicious boot) and
//! `log.txt` (the live diagnostic ring, when there is one).

use std::collections::BTreeMap;
use std::fs::File;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

use serde::Serialize;
use sha2::{Digest, Sha256};

pub mod boot;
pub mod recipients;
mod seal;
mod upload;

pub use seal::{seal, Sealed};
pub use upload::{upload, Auth, Claims, UploadError};

/// The dump format version, written into every manifest.
pub const FORMAT: u32 = 1;
/// The largest dump the server takes. Save to file has no cap.
pub const MAX_DUMP_BYTES: u64 = 64 * 1024 * 1024;
/// How many times a cold copy is taken when the copy fails its check.
const COLD_ATTEMPTS: u32 = 3;
const NO_DB: &str = "not_run: no madar.db";

#[derive(Debug, thiserror::Error)]
pub enum DiagError {
    #[error("file error: {0}")]
    Io(String),
    #[error("no diagnostics key is configured")]
    NoRecipients,
    #[error("encryption failed: {0}")]
    Encrypt(String),
    #[error("packing failed: {0}")]
    Zip(String),
}

impl From<std::io::Error> for DiagError {
    fn from(e: std::io::Error) -> Self {
        DiagError::Io(e.to_string())
    }
}

/// The configured recipients, as owned strings.
pub fn recipients() -> Vec<String> {
    recipients::RECIPIENTS
        .iter()
        .map(|s| s.to_string())
        .collect()
}

/// One copied file.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct StoreFile {
    pub name: String,
    pub bytes: u64,
    /// Lowercase hex SHA-256 of the bytes copied.
    pub sha256: String,
}

/// Who the store says this device is. Claims only: the server files a dump
/// under the org and branch the owner chose, never these.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct Identity {
    pub device_id: Option<String>,
    pub device_code: Option<String>,
    pub org_id: Option<String>,
    pub branch_id: Option<String>,
    pub branch_name: Option<String>,
}

/// What a look at the scratch copy found. Never an error: problems are values.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct StoreReport {
    /// `ok`, the first problem SQLite reported, or `not_run: <why>`.
    pub quick_check: String,
    pub user_version: Option<i64>,
    /// Outbox rows per status.
    pub outbox: BTreeMap<String, i64>,
    /// kv `store:integrity`, the core's last integrity outcome.
    pub integrity: Option<String>,
    pub identity: Identity,
}

/// A store copied for a dump.
#[derive(Debug, Clone)]
pub struct Captured {
    /// The byte-exact copies (`<work_dir>/db`).
    pub dir: PathBuf,
    pub files: Vec<StoreFile>,
    pub report: StoreReport,
    pub attempts: u32,
    /// The store was in use while it was copied: the caller holds it open, or a
    /// re-copy was needed because the first copy failed its check.
    pub copied_live: bool,
}

/// Where and how the dump was made. Every field is plain text for the manifest.
#[derive(Debug, Clone, Default)]
pub struct Meta {
    /// `shortcut` | `gesture` | `boot_failure` | `crash_loop` (the screen, cold
    /// copies) or `remote` (the core, a live copy).
    pub capture: String,
    pub app: String,
    pub app_version: String,
    pub build: String,
    pub platform: String,
    pub os_version: String,
    pub device_model: String,
    pub install_id: String,
}

/// The store's file names worth a dump: the database, its WAL sidecars, the
/// integrity check's outbox export and the reconfigure-wipe marker. Nothing
/// else, and never a path.
pub fn is_store_file(name: &str) -> bool {
    match name {
        "madar.db" | "madar.db-wal" | "madar.db-shm" | "madar.db.reconfigure-wipe" => true,
        _ => name
            .strip_prefix("madar.db.outbox-")
            .and_then(|rest| rest.strip_suffix(".json"))
            .is_some_and(|digits| !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit())),
    }
}

/// The allowlisted regular files directly in `dir`, sorted by name.
fn store_names(dir: &Path) -> std::io::Result<Vec<String>> {
    let mut names = Vec::new();
    let entries = match std::fs::read_dir(dir) {
        Ok(e) => e,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(names),
        Err(e) => return Err(e),
    };
    for entry in entries {
        let entry = entry?;
        let Ok(name) = entry.file_name().into_string() else {
            continue;
        };
        // symlink_metadata: a link named like a store file is never followed.
        if is_store_file(&name) && entry.path().symlink_metadata()?.is_file() {
            names.push(name);
        }
    }
    names.sort();
    Ok(names)
}

/// Copy `src` to `dest` byte for byte, hashing what was read.
fn copy_hashing(src: &Path, dest: &Path) -> std::io::Result<(u64, String)> {
    let mut input = File::open(src)?;
    let mut output = File::create(dest)?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 64 * 1024];
    let mut total = 0u64;
    loop {
        let n = input.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        output.write_all(&buf[..n])?;
        total += n as u64;
    }
    output.sync_all()?;
    Ok((total, hex(&hasher.finalize())))
}

pub(crate) fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Copy every store file in `src_dir` into `dest_dir` as raw bytes, never
/// opening the database. Store files already in `dest_dir` are removed first,
/// so a stale sidecar from an earlier copy never ships.
pub fn copy_store(src_dir: &Path, dest_dir: &Path) -> Result<Vec<StoreFile>, DiagError> {
    std::fs::create_dir_all(dest_dir)?;
    for old in store_names(dest_dir)? {
        std::fs::remove_file(dest_dir.join(old))?;
    }
    let mut files = Vec::new();
    for name in store_names(src_dir)? {
        let (bytes, sha256) = copy_hashing(&src_dir.join(&name), &dest_dir.join(&name))?;
        files.push(StoreFile {
            name,
            bytes,
            sha256,
        });
    }
    Ok(files)
}

/// The pre-boot snapshot: the store as it was before a boot that may not finish.
pub fn snapshot(src_dir: &Path, dest_dir: &Path) -> Result<Vec<StoreFile>, DiagError> {
    copy_store(src_dir, dest_dir)
}

/// Look inside a SCRATCH copy of the store (it is opened read-write, so SQLite
/// folds the WAL into the copy and never into the original).
pub fn inspect(copy_dir: &Path) -> StoreReport {
    let db = copy_dir.join("madar.db");
    if !db.is_file() {
        return StoreReport {
            quick_check: NO_DB.into(),
            ..Default::default()
        };
    }
    let conn = match rusqlite::Connection::open(&db) {
        Ok(c) => c,
        Err(e) => {
            return StoreReport {
                quick_check: format!("not_run: {e}"),
                ..Default::default()
            }
        }
    };
    let quick_check = conn
        .query_row("PRAGMA quick_check(1)", [], |r| r.get::<_, String>(0))
        .unwrap_or_else(|e| format!("not_run: {e}"));
    let user_version = conn
        .query_row("PRAGMA user_version", [], |r| r.get::<_, i64>(0))
        .ok();
    let outbox = conn
        .prepare("SELECT status, count(*) FROM outbox GROUP BY status")
        .and_then(|mut st| {
            st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)))?
                .collect::<Result<BTreeMap<_, _>, _>>()
        })
        .unwrap_or_default();
    let kv = |k: &str| -> Option<String> {
        conn.query_row("SELECT v FROM kv WHERE k = ?1", [k], |r| {
            r.get::<_, String>(0)
        })
        .ok()
    };
    let json = |k: &str| kv(k).and_then(|v| serde_json::from_str::<serde_json::Value>(&v).ok());
    let field = |v: &Option<serde_json::Value>, f: &str| {
        v.as_ref()
            .and_then(|v| v.get(f))
            .and_then(|x| x.as_str())
            .map(str::to_string)
    };
    let device_config = json("device_config");
    let org_config = json("org_config");
    let identity = Identity {
        device_id: kv("lan_device_id"),
        device_code: kv("device_code"),
        org_id: field(&org_config, "org_id"),
        branch_id: field(&device_config, "branch_id"),
        branch_name: field(&device_config, "branch_name"),
    };
    StoreReport {
        quick_check,
        user_version,
        outbox,
        integrity: kv("store:integrity"),
        identity,
    }
}

/// Copy the store in `src_dir` for a dump: the byte-exact copy goes to
/// `<work_dir>/db`, and a second scratch copy is inspected and deleted.
///
/// `live`: the caller holds the store's only connection locked (the core's
/// path), so one copy is consistent. Otherwise (the cold path, maybe with
/// another instance still writing) a copy that fails its check is taken again,
/// up to three times; a store that is really damaged ships as it is.
pub fn capture(src_dir: &Path, work_dir: &Path, live: bool) -> Result<Captured, DiagError> {
    let dir = work_dir.join("db");
    let scratch = work_dir.join("inspect");
    let mut attempts = 0;
    loop {
        attempts += 1;
        let files = copy_store(src_dir, &dir)?;
        copy_store(&dir, &scratch)?;
        let report = inspect(&scratch);
        let _ = std::fs::remove_dir_all(&scratch);
        // A torn copy reads as a failed check or a malformed file; no file at
        // all is not something a re-copy can fix.
        let ok = report.quick_check == "ok" || report.quick_check == NO_DB;
        if live || ok || attempts >= COLD_ATTEMPTS {
            return Ok(Captured {
                dir,
                files,
                report,
                attempts,
                copied_live: live || attempts > 1,
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_allowlist_takes_store_files_only() {
        for ok in [
            "madar.db",
            "madar.db-wal",
            "madar.db-shm",
            "madar.db.reconfigure-wipe",
            "madar.db.outbox-1764900000000.json",
            "madar.db.outbox-7.json",
        ] {
            assert!(is_store_file(ok), "{ok}");
        }
        for bad in [
            "madar.db.outbox-.json",
            "madar.db.outbox-12a.json",
            "madar.db.outbox-12.json.tmp",
            "madar.dbx",
            "madar.db-journal",
            "images",
            "../madar.db",
            "db/madar.db",
            "/madar.db",
            "madar.db/",
            "",
            "MADAR.DB",
        ] {
            assert!(!is_store_file(bad), "{bad}");
        }
    }
}
