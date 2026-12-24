//! Windows over-the-air updates for the Flutter POS and the Flutter dashboard
//! (owner, 2026-12-05). Everything that decides or verifies lives here; the
//! host only draws (`packages/app_update`) and the helper
//! (`crates/madar-updater`) only swaps folders.
//!
//! 1. [`Updater::check`] reads `<base>/updates/<app>/windows/<channel>.json`
//!    from the DOWNLOADS host, never the API:
//!    `{ "release": "<release.json text>", "signature": "<hex ed25519>" }`.
//!    The signature over the exact release bytes is checked with
//!    [`UPDATE_PUBLIC_KEY`] before anything in it is believed. The channel
//!    file itself is untrusted: the box writes it, and the CI upload key can
//!    write anything under `files/`.
//! 2. A release newer than this build (version, then build number) is
//!    downloaded with resume and retries from the signed path under the
//!    configured base, its size and SHA-256 are checked, and it is unzipped
//!    into `<root>/staged`.
//! 3. [`Updater::apply`] copies the STAGED build's own helper to a fixed path
//!    and starts it; the host then exits. The NEW build's helper does the
//!    swap, so a swap bug is fixed by shipping the next release.
//!
//! Roll forward only: an equal or older release is never installed, and a
//! build the helper had to revert is never offered again (`bad-<v>+<b>`).
//! The network rule (madar/CLAUDE.md): this is the one timed network use
//! outside the sync engine, the downloads host only, at launch and every 6 h.
//!
//! **Never change the meaning of a field of `release.json` or of the helper's
//! arguments**: the build installed today reads them for every later update.
//! New fields are fine (unknown fields are ignored on both sides).

use madar_time::ext::*;
use std::fs;
use std::io::Write;
use std::path::{Component, Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use ed25519_dalek::{Signature, VerifyingKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::error;

/// The release-signing public key. Its private half is the GitHub secret
/// `UPDATE_SIGNING_KEY` on Shawket4/madar (backup: the owner's password
/// manager). Rotating it needs one release signed with the OLD key that
/// carries the NEW one.
pub const UPDATE_PUBLIC_KEY: [u8; 32] = [
    0xcb, 0x7d, 0xa5, 0xa0, 0xa7, 0x5c, 0xb9, 0xe5, 0x14, 0x57, 0x2a, 0x4c, 0x8b, 0x5d, 0x9c, 0x4c,
    0x9c, 0x92, 0xcd, 0x18, 0xde, 0x66, 0x05, 0x7e, 0xc2, 0x5b, 0x36, 0x07, 0x1c, 0x21, 0xc1, 0xd7,
];
/// Where releases are published.
pub const DEFAULT_BASE: &str = "https://downloads.madar-pos.cloud";
/// The helper every OTA build ships beside its exe.
pub const HELPER_EXE: &str = "madar-updater.exe";
/// The helper's argument contract (`crates/madar-updater`). Frozen: see the
/// module doc.
pub const CONTRACT: u32 = 1;
/// Points the updater at another server: an `https://` URL or a loopback
/// `http://127.0.0.1:<port>` (the Windows end-to-end test and the release gate).
pub const BASE_ENV: &str = "MADAR_UPDATE_BASE";
/// A hex public key trusted ONLY for a loopback base (tests sign with a
/// throwaway key; the real one never leaves CI).
pub const TEST_KEY_ENV: &str = "MADAR_UPDATE_TEST_PUBKEY";
/// The app argument the helper starts a new build with after an
/// install-at-close: start the core, write the boot marker, exit unseen.
pub const VERIFY_BOOT_ARG: &str = "--madar-verify-boot";
/// The app argument that runs one whole update with no window (check,
/// download, apply as at close). The release gate drives the PREVIOUS stable
/// build with it, so the update code that runs is the shipped one.
pub const SELFTEST_ARG: &str = "--madar-update-selftest";

const LOG_MAX: u64 = 512 * 1024;
const ATTEMPTS: u32 = 6;

/// The release notes, as written in `apps/<app>/release_notes/<version>.json`.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq, Default)]
pub struct Notes {
    #[serde(default)]
    pub en: String,
    #[serde(default)]
    pub ar: String,
}

/// The signed `release.json` CI writes beside each Windows zip.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct Release {
    pub schema: u32,
    pub app: String,
    pub platform: String,
    /// The pubspec version (`0.21.8`), what the build reports about itself.
    pub version: String,
    /// The CI run number the build was made with.
    pub build: u64,
    #[serde(default)]
    pub tag: String,
    #[serde(default)]
    pub prerelease: bool,
    /// `https://downloads.madar-pos.cloud/files/<app>/<folder>/<zip>`; only its
    /// path is used, under the configured base.
    pub url: String,
    pub sha256: String,
    pub size: u64,
    #[serde(default)]
    pub published_at: String,
    /// Builds below this version must update (a blocking screen once no
    /// order is in progress).
    #[serde(default)]
    pub min_supported_version: Option<String>,
    /// Every older build must update.
    #[serde(default)]
    pub mandatory: bool,
    #[serde(default)]
    pub notes: Notes,
}

#[derive(Deserialize)]
struct ChannelFile {
    release: String,
    signature: String,
}

/// What the host shows. `state`: `off` (not an OTA build: not Windows, not a
/// release build), `idle`, `checking`, `up_to_date`, `available`,
/// `downloading`, `ready` (staged, installs on Restart now or at close),
/// `error` (a refused release; `detail` says why).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct UpdateStatusView {
    pub state: String,
    pub current_version: String,
    pub current_build: i64,
    pub version: Option<String>,
    pub build: Option<i64>,
    /// The release notes in the active language.
    pub notes: String,
    /// The release must be installed (min_supported_version, the mandatory
    /// flag, or the server's `X-Madar-Upgrade: required`).
    pub mandatory: bool,
    /// The server refused this build as too old.
    pub server_requires: bool,
    pub downloaded: i64,
    pub total: i64,
    /// Why the last step failed: `offline`, `http_<code>`, `bad_signature`,
    /// `malformed`, `wrong_app`, `bad_url`, `sha_mismatch`, `size_mismatch`,
    /// `unzip_failed`, `no_exe_in_build`, `no_updater_in_build`,
    /// `unsafe_folder`, `no_exe`, `write_failed`, `helper_copy_failed`,
    /// `helper_start_failed`, `skipped_bad_build`.
    pub detail: Option<String>,
    /// What the last install attempt did, once (the helper's
    /// `last-result.json`): `updated`, `reverted`, `blocked`, `busy`,
    /// `failed`, `app_still_running`.
    pub last_result: Option<String>,
    /// The helper's reason for a failed attempt (an OS error).
    pub last_result_detail: Option<String>,
    pub last_checked_at: Option<String>,
    pub beta: bool,
}

/// Where this install lives and where its update files go.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Paths {
    /// The folder the running exe is in (`%USERPROFILE%\Desktop\Madar`).
    pub install_dir: PathBuf,
    pub exe_name: String,
    /// `%LOCALAPPDATA%\Madar\<app>`: staged build, download, previous build,
    /// the fixed helper path, the log and the markers. Never under the
    /// Desktop, so nothing syncs to OneDrive or clutters it.
    pub root: PathBuf,
}

impl Paths {
    /// This process's install. The root is on the install folder's volume, so
    /// the helper's renames never copy: `%LOCALAPPDATA%` when it is, else a
    /// hidden sibling of the install folder.
    pub fn detect(app: &str, data_dir: &Path) -> Option<Self> {
        let exe = std::env::current_exe().ok()?;
        let install_dir = exe.parent()?.to_path_buf();
        let exe_name = exe.file_name()?.to_str()?.to_string();
        let local = std::env::var_os("LOCALAPPDATA")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute());
        let root = match local {
            Some(l) if same_volume(&l, &install_dir) => l.join("Madar").join(app),
            _ => match install_dir.parent() {
                Some(p) => p.join(format!(".madar-{app}-update")),
                None => data_dir.join("updates"),
            },
        };
        Some(Self {
            install_dir,
            exe_name,
            root,
        })
    }

    pub fn staged(&self) -> PathBuf {
        self.root.join("staged")
    }
    fn staging_tmp(&self) -> PathBuf {
        self.root.join("staged.tmp")
    }
    fn download_dir(&self) -> PathBuf {
        self.root.join("download")
    }
    /// One fixed path, so a Controlled Folder Access allow rule for it sticks.
    pub fn helper(&self) -> PathBuf {
        self.root.join("updater").join(HELPER_EXE)
    }
    pub fn log_file(&self) -> PathBuf {
        self.root.join("update.log")
    }
    pub fn boot_ok(&self) -> PathBuf {
        self.root.join("boot-ok")
    }
    fn staged_json(&self) -> PathBuf {
        self.root.join("staged.json")
    }
    pub fn last_result(&self) -> PathBuf {
        self.root.join("last-result.json")
    }
    pub fn bad_marker(&self, version: &str, build: u64) -> PathBuf {
        self.root.join(format!("bad-{version}+{build}"))
    }
}

#[cfg(windows)]
fn same_volume(a: &Path, b: &Path) -> bool {
    let vol = |p: &Path| match p.components().next() {
        Some(Component::Prefix(x)) => Some(x.as_os_str().to_string_lossy().to_lowercase()),
        _ => None,
    };
    vol(a).is_some() && vol(a) == vol(b)
}

#[cfg(not(windows))]
fn same_volume(_: &Path, _: &Path) -> bool {
    true
}

/// `a.b.c` (a pre-release or build suffix is ignored), or `None`.
pub fn parse_version(v: &str) -> Option<(u64, u64, u64)> {
    let core = v.trim().split(['-', '+']).next()?;
    let mut it = core.split('.');
    let a = it.next()?.parse().ok()?;
    let b = it.next().unwrap_or("0").parse().ok()?;
    let c = it.next().unwrap_or("0").parse().ok()?;
    if it.next().is_some() {
        return None;
    }
    Some((a, b, c))
}

/// Strictly newer than the running build: the version, then the build number.
pub fn is_newer(r: &Release, version: &str, build: u64) -> bool {
    let cur = parse_version(version).unwrap_or((0, 0, 0));
    parse_version(&r.version).is_some_and(|v| (v, r.build) > (cur, build))
}

/// Whether the running build must take `r`.
pub fn is_mandatory(r: &Release, version: &str, server_requires: bool) -> bool {
    let cur = parse_version(version).unwrap_or((0, 0, 0));
    r.mandatory
        || server_requires
        || r.min_supported_version
            .as_deref()
            .and_then(parse_version)
            .is_some_and(|m| cur < m)
}

fn hex_decode(s: &str) -> Option<Vec<u8>> {
    let s = s.trim();
    if !s.len().is_multiple_of(2) {
        return None;
    }
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(s.get(i..i + 2)?, 16).ok())
        .collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// The release a channel file carries, once its signature checks out.
pub fn verify_channel(body: &[u8], key: &[u8; 32]) -> Result<Release, &'static str> {
    let f: ChannelFile = serde_json::from_slice(body).map_err(|_| "malformed")?;
    let sig: [u8; 64] = hex_decode(&f.signature)
        .and_then(|v| v.try_into().ok())
        .ok_or("bad_signature")?;
    let vk = VerifyingKey::from_bytes(key).map_err(|_| "bad_signature")?;
    vk.verify_strict(f.release.as_bytes(), &Signature::from_bytes(&sig))
        .map_err(|_| "bad_signature")?;
    serde_json::from_str(&f.release).map_err(|_| "malformed")
}

fn base_is_loopback(base: &str) -> bool {
    ["http://127.0.0.1", "http://localhost"].iter().any(|p| {
        base.strip_prefix(p)
            .is_some_and(|rest| rest.is_empty() || rest.starts_with(':') || rest.starts_with('/'))
    })
}

fn valid_base(base: &str) -> bool {
    base.starts_with("https://") || base_is_loopback(base)
}

/// The host's base, or [`BASE_ENV`] when it is a valid one.
pub fn resolve_base(host_base: &str) -> String {
    std::env::var(BASE_ENV)
        .ok()
        .filter(|b| valid_base(b))
        .unwrap_or_else(|| host_base.to_string())
        .trim_end_matches('/')
        .to_string()
}

/// The release's file under `base`: the signed URL's path, which must sit
/// under `/files/` and never climb.
pub fn download_url(base: &str, signed_url: &str) -> Option<String> {
    let rest = signed_url
        .strip_prefix("https://")
        .or_else(|| signed_url.strip_prefix("http://"))?;
    let path = &rest[rest.find('/')?..];
    let ok = path.starts_with("/files/")
        && !path.split('/').any(|s| s == ".." || s == ".")
        && !path.contains(['\\', '?', '#']);
    ok.then(|| format!("{}{path}", base.trim_end_matches('/')))
}

/// Why this install cannot be swapped in place, if it cannot: no exe beside
/// it, a drive root, or a user's shell folder itself (the app unzipped
/// loose onto the Desktop): swapping that would move the user's files.
pub fn install_problem_in(p: &Paths, shell_folders: &[PathBuf]) -> Option<&'static str> {
    if !p.install_dir.join(&p.exe_name).is_file() {
        return Some("no_exe");
    }
    if !p
        .install_dir
        .components()
        .any(|c| matches!(c, Component::Normal(_)))
    {
        return Some("unsafe_folder");
    }
    let norm = |p: &Path| {
        p.to_string_lossy()
            .trim_end_matches(['\\', '/'])
            .to_lowercase()
    };
    let me = norm(&p.install_dir);
    if shell_folders.iter().any(|f| norm(f) == me) {
        return Some("unsafe_folder");
    }
    None
}

/// [`install_problem_in`] against this user's shell folders.
pub fn install_problem(p: &Paths) -> Option<&'static str> {
    let mut folders = Vec::new();
    for var in [
        "USERPROFILE",
        "OneDrive",
        "OneDriveConsumer",
        "OneDriveCommercial",
        "PUBLIC",
    ] {
        if let Some(base) = std::env::var_os(var).map(PathBuf::from) {
            for sub in ["Desktop", "Documents", "Downloads"] {
                folders.push(base.join(sub));
            }
            folders.push(base);
        }
    }
    install_problem_in(p, &folders)
}

/// Unzip `zip` into `dest`, refusing any entry that would land outside it.
/// Both separators are accepted (PowerShell's Compress-Archive has written
/// backslashes in some versions).
pub fn unzip(zip: &Path, dest: &Path) -> Result<(), String> {
    let _ = fs::remove_dir_all(dest);
    fs::create_dir_all(dest).map_err(|e| e.to_string())?;
    let file = fs::File::open(zip).map_err(|e| e.to_string())?;
    let mut archive = ::zip::ZipArchive::new(file).map_err(|e| e.to_string())?;
    for i in 0..archive.len() {
        let mut entry = archive.by_index(i).map_err(|e| e.to_string())?;
        let name = entry.name().map_err(|e| e.to_string())?.replace('\\', "/");
        let mut out = dest.to_path_buf();
        for part in name.split('/') {
            match part {
                "" | "." => {}
                ".." => return Err(format!("unsafe path: {name}")),
                p if p.contains(':') => return Err(format!("unsafe path: {name}")),
                p => out.push(p),
            }
        }
        if out == dest {
            continue;
        }
        if name.ends_with('/') {
            fs::create_dir_all(&out).map_err(|e| e.to_string())?;
            continue;
        }
        if let Some(parent) = out.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let mut w = fs::File::create(&out).map_err(|e| e.to_string())?;
        std::io::copy(&mut entry, &mut w).map_err(|e| e.to_string())?;
    }
    Ok(())
}

fn sha256_file(path: &Path) -> std::io::Result<String> {
    use std::io::Read;
    let mut f = fs::File::open(path)?;
    let mut h = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Ok(hex(&h.finalize()))
}

fn now_iso() -> String {
    madar_time::OffsetDateTime::now_utc().rfc3339_opts(madar_time::wire::SecondsFormat::Secs, true)
}

/// Write `text` to `path` through a temp file and a rename.
fn write_atomic(path: &Path, text: &str) -> std::io::Result<()> {
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, text)?;
    fs::rename(&tmp, path)
}

// ── the server's word (X-Madar-Upgrade / 426) ──────────────────────────────

static SERVER: Mutex<Option<String>> = Mutex::new(None);

/// The API said this build is too old (`net.rs`): a 426 or
/// `X-Madar-Upgrade: required`. `min` is the version it named, when it did.
pub(crate) fn note_server_upgrade(min: Option<String>) {
    let mut s = SERVER.lock().unwrap_or_else(|e| e.into_inner());
    if min.is_some() || s.is_none() {
        *s = Some(min.unwrap_or_default());
    }
}

pub fn server_requires() -> bool {
    SERVER.lock().unwrap_or_else(|e| e.into_inner()).is_some()
}

// ── the updater ─────────────────────────────────────────────────────────────

/// What the host told the core about itself.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Host {
    pub app: String,
    pub version: String,
    pub build: u64,
    pub base: String,
    pub beta: bool,
}

#[derive(Default)]
struct State {
    host: Option<Host>,
    paths: Option<Paths>,
    phase: &'static str,
    release: Option<Release>,
    downloaded: u64,
    detail: Option<String>,
    last_checked: Option<String>,
    last_result: Option<(String, Option<String>)>,
}

/// One per process (a field of `MadarCore`).
pub struct Updater {
    st: Mutex<State>,
    busy: tokio::sync::Mutex<()>,
    key: [u8; 32],
    http: Mutex<Option<reqwest::Client>>,
    /// This build opened a store a NEWER build wrote ([`Self::set_newer_store`]).
    newer_store: std::sync::atomic::AtomicBool,
}

impl Default for Updater {
    fn default() -> Self {
        Self::with_key(UPDATE_PUBLIC_KEY)
    }
}

#[derive(Deserialize)]
struct LastResult {
    result: String,
    #[serde(default)]
    detail: Option<String>,
}

impl Updater {
    /// An updater trusting `key` (tests pass a throwaway one).
    pub fn with_key(key: [u8; 32]) -> Self {
        Self {
            st: Mutex::new(State {
                phase: "off",
                ..Default::default()
            }),
            busy: tokio::sync::Mutex::new(()),
            key,
            http: Mutex::new(None),
            newer_store: std::sync::atomic::AtomicBool::new(false),
        }
    }

    /// This build is running on a store a newer build migrated, so it opened
    /// it read-only: no till can be opened and no sale rung. A newer build
    /// whose verify start failed after its migration left the store that way
    /// (sweep CORE-W2-2), and its bad marker kept it from ever being offered
    /// again. While this holds, `check` offers it anyway: only a build that
    /// knows the store can write it, and a second try (its migration already
    /// done) usually boots.
    pub fn set_newer_store(&self, yes: bool) {
        self.newer_store
            .store(yes, std::sync::atomic::Ordering::SeqCst);
    }

    fn st(&self) -> std::sync::MutexGuard<'_, State> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Set who this build is. `paths` is `None` for a build that never
    /// updates itself (every platform but Windows, a debug build): state
    /// `off`. Picks up a build staged by an earlier run and the helper's
    /// result of the last attempt.
    pub fn configure(&self, host: Host, paths: Option<Paths>) {
        let mut st = self.st();
        st.phase = if paths.is_some() { "idle" } else { "off" };
        st.release = None;
        st.detail = None;
        if let Some(p) = &paths {
            st.last_result = fs::read_to_string(p.last_result())
                .ok()
                .and_then(|t| serde_json::from_str::<LastResult>(&t).ok())
                .map(|r| (r.result, r.detail));
            let staged = fs::read_to_string(p.staged_json())
                .ok()
                .and_then(|t| serde_json::from_str::<Release>(&t).ok());
            match staged {
                Some(r)
                    if is_newer(&r, &host.version, host.build)
                        && !self.unwanted_beta(&host, &r)
                        && p.staged().join(&p.exe_name).is_file()
                        && !p.bad_marker(&r.version, r.build).exists() =>
                {
                    st.phase = "ready";
                    st.downloaded = r.size;
                    st.release = Some(r);
                }
                _ => clear_staged(p),
            }
        }
        st.host = Some(host.clone());
        st.paths = paths.clone();
        drop(st);
        self.log(&format!(
            "start {}+{} beta={}",
            host.version, host.build, host.beta
        ));
    }

    pub fn set_beta(&self, beta: bool) {
        if let Some(h) = self.st().host.as_mut() {
            h.beta = beta;
        }
        self.drop_unwanted_beta();
    }

    /// A beta on a till that does not ask for betas. There is no downgrade, so
    /// it must not be installed; except where only a newer build can write the
    /// store ([`Self::set_newer_store`]).
    fn unwanted_beta(&self, host: &Host, r: &Release) -> bool {
        r.prerelease && !host.beta && !self.newer_store.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// Let go of a beta found or downloaded before the switch went off. One
    /// still downloading is let go when it is done ([`Self::download`]).
    fn drop_unwanted_beta(&self) {
        let mut st = self.st();
        let (Some(host), Some(paths), Some(r)) = (&st.host, &st.paths, &st.release) else {
            return;
        };
        if st.phase == "downloading" || !self.unwanted_beta(host, r) {
            return;
        }
        clear_staged(paths);
        st.phase = "idle";
        st.release = None;
    }

    pub fn paths(&self) -> Option<Paths> {
        self.st().paths.clone()
    }

    pub fn status(&self, arabic: bool) -> UpdateStatusView {
        let st = self.st();
        let host = st.host.clone();
        let server = server_requires();
        let r = st.release.as_ref();
        UpdateStatusView {
            state: st.phase.to_string(),
            current_version: host.as_ref().map(|h| h.version.clone()).unwrap_or_default(),
            current_build: host.as_ref().map(|h| h.build as i64).unwrap_or(0),
            version: r.map(|r| r.version.clone()),
            build: r.map(|r| r.build as i64),
            notes: r
                .map(|r| {
                    if arabic && !r.notes.ar.trim().is_empty() {
                        r.notes.ar.clone()
                    } else {
                        r.notes.en.clone()
                    }
                })
                .unwrap_or_default(),
            mandatory: match (r, &host) {
                (Some(r), Some(h)) => is_mandatory(r, &h.version, server),
                _ => false,
            },
            server_requires: server,
            downloaded: st.downloaded as i64,
            total: r.map(|r| r.size as i64).unwrap_or(0),
            detail: st.detail.clone(),
            last_result: st.last_result.as_ref().map(|r| r.0.clone()),
            last_result_detail: st.last_result.as_ref().and_then(|r| r.1.clone()),
            last_checked_at: st.last_checked.clone(),
            beta: host.is_some_and(|h| h.beta),
        }
    }

    /// The one-shot result has been shown: forget it.
    pub fn ack_result(&self) {
        let paths = {
            let mut st = self.st();
            st.last_result = None;
            st.paths.clone()
        };
        if let Some(p) = paths {
            let _ = fs::remove_file(p.last_result());
        }
    }

    fn client(&self) -> Result<reqwest::Client, String> {
        let mut c = self.http.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(c) = c.as_ref() {
            return Ok(c.clone());
        }
        let built = reqwest::Client::builder()
            .use_preconfigured_tls(crate::net::default_tls_config())
            .connect_timeout(Duration::from_secs(10))
            .read_timeout(Duration::from_secs(60))
            .user_agent(format!("madar-updater/{}", env!("CARGO_PKG_VERSION")))
            .build()
            .map_err(|e| e.to_string())?;
        *c = Some(built.clone());
        Ok(built)
    }

    /// The key a manifest from `base` is checked with: the real one, or the
    /// test key, from a loopback base only.
    fn key_for(&self, base: &str) -> [u8; 32] {
        let test: Option<[u8; 32]> = base_is_loopback(base)
            .then(|| std::env::var(TEST_KEY_ENV).ok())
            .flatten()
            .and_then(|h| hex_decode(&h))
            .and_then(|v| v.try_into().ok());
        test.unwrap_or(self.key)
    }

    /// Ask the downloads host for this channel's newest release. Silent when
    /// offline: the state goes back to `idle` with `detail = offline`.
    pub async fn check(&self) -> UpdateStatusView {
        let Ok(_busy) = self.busy.try_lock() else {
            return self.status(false);
        };
        let (host, paths, was) = {
            let st = self.st();
            (st.host.clone(), st.paths.clone(), st.phase)
        };
        let (Some(host), Some(paths)) = (host, paths) else {
            return self.status(false);
        };
        self.set(|st| st.phase = if was == "ready" { "ready" } else { "checking" });
        let base = resolve_base(&host.base);
        let channel = if host.beta { "beta" } else { "stable" };
        let url = format!("{base}/updates/{}/windows/{channel}.json", host.app);
        let outcome = self.fetch_release(&url, &base).await;
        let now = now_iso();
        match outcome {
            Ok(None) => self.settle(was, "up_to_date", None),
            Ok(Some(r)) if r.app != host.app || r.platform != "windows" => {
                self.settle(was, "error", Some("wrong_app"))
            }
            Ok(Some(r)) if !is_newer(&r, &host.version, host.build) => {
                self.settle(was, "up_to_date", None)
            }
            Ok(Some(r))
                if paths.bad_marker(&r.version, r.build).exists()
                    && !self.newer_store.load(std::sync::atomic::Ordering::SeqCst) =>
            {
                self.settle(was, "up_to_date", Some("skipped_bad_build"))
            }
            Ok(Some(r)) => {
                if paths.bad_marker(&r.version, r.build).exists() {
                    self.log(&format!(
                        "offering {}+{} again although it was reverted: this build cannot write the store a newer build left",
                        r.version, r.build
                    ));
                }
                let same = self
                    .st()
                    .release
                    .as_ref()
                    .is_some_and(|s| s.version == r.version && s.build == r.build);
                if !(was == "ready" && same) {
                    self.log(&format!(
                        "available {}+{} ({} bytes)",
                        r.version, r.build, r.size
                    ));
                    self.set(|st| {
                        st.phase = "available";
                        st.downloaded = 0;
                        st.detail = None;
                        st.release = Some(r);
                    });
                }
            }
            Err(code) => {
                self.log(&format!("check {url}: {code}"));
                let refused = matches!(code.as_str(), "bad_signature" | "malformed");
                self.settle(was, if refused { "error" } else { "idle" }, Some(&code));
            }
        }
        self.set(|st| st.last_checked = Some(now));
        self.drop_unwanted_beta();
        self.status(false)
    }

    /// After a check: keep a staged build staged, else take `phase`.
    fn settle(&self, was: &'static str, phase: &'static str, detail: Option<&str>) {
        self.set(|st| {
            let staged = was == "ready" && st.release.is_some();
            st.phase = if staged { "ready" } else { phase };
            st.detail = detail.map(str::to_string);
            if st.phase != "ready" {
                st.release = None;
            }
        });
    }

    fn set(&self, f: impl FnOnce(&mut State)) {
        f(&mut self.st());
    }

    async fn fetch_release(&self, url: &str, base: &str) -> Result<Option<Release>, String> {
        let client = self.client()?;
        let resp = client
            .get(url)
            .timeout(Duration::from_secs(20))
            .send()
            .await
            .map_err(|_| "offline".to_string())?;
        match resp.status().as_u16() {
            404 => return Ok(None),
            200 => {}
            s => return Err(format!("http_{s}")),
        }
        let body = resp.bytes().await.map_err(|_| "offline".to_string())?;
        verify_channel(&body, &self.key_for(base))
            .map(Some)
            .map_err(str::to_string)
    }

    /// Download, check and stage the available release. Resumes a cut-off
    /// download; a refusal (size, SHA-256) deletes it.
    pub async fn download(&self) -> UpdateStatusView {
        let Ok(_busy) = self.busy.try_lock() else {
            return self.status(false);
        };
        let (host, paths, release, phase) = {
            let st = self.st();
            (
                st.host.clone(),
                st.paths.clone(),
                st.release.clone(),
                st.phase,
            )
        };
        let (Some(host), Some(paths), Some(r)) = (host, paths, release) else {
            return self.status(false);
        };
        if phase == "ready" {
            return self.status(false);
        }
        if let Some(problem) = install_problem(&paths) {
            return self.fail("error", problem);
        }
        let base = resolve_base(&host.base);
        let Some(url) = download_url(&base, &r.url) else {
            return self.fail("error", "bad_url");
        };
        let dir = paths.download_dir();
        if fs::create_dir_all(&dir).is_err() {
            return self.fail("available", "write_failed");
        }
        let part = dir.join(format!("{}-{}+{}.zip.part", host.app, r.version, r.build));
        // Only this release's part is kept: an older one is dead weight.
        if let Ok(entries) = fs::read_dir(&dir) {
            for e in entries.flatten() {
                if e.path() != part {
                    let _ = fs::remove_file(e.path());
                }
            }
        }
        let have = fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
        self.log(&format!(
            "download {}+{} from {url} (have {have})",
            r.version, r.build
        ));
        self.set(|st| {
            st.phase = "downloading";
            st.detail = None;
            st.downloaded = have;
        });
        let client = match self.client() {
            Ok(c) => c,
            Err(_) => return self.fail("available", "offline"),
        };
        if let Err(code) = fetch_resumable(&client, &url, &part, r.size, &|n| {
            self.set(|st| st.downloaded = n)
        })
        .await
        {
            self.log(&format!("download stopped: {code}"));
            if code == "size_mismatch" {
                let _ = fs::remove_file(&part);
                return self.fail("error", "size_mismatch");
            }
            return self.fail("available", &code);
        }
        let (paths2, r2) = (paths.clone(), r.clone());
        let staged = tokio::task::spawn_blocking(move || stage(&paths2, &part, &r2))
            .await
            .unwrap_or_else(|_| Err("unzip_failed".into()));
        match staged {
            Ok(()) => {
                self.log(&format!("staged {}+{}", r.version, r.build));
                self.set(|st| {
                    st.phase = "ready";
                    st.downloaded = r.size;
                });
                self.drop_unwanted_beta();
            }
            Err(code) => {
                self.log(&format!("stage refused: {code}"));
                return self.fail("error", &code);
            }
        }
        self.status(false)
    }

    fn fail(&self, phase: &'static str, detail: &str) -> UpdateStatusView {
        self.set(|st| {
            st.phase = phase;
            st.detail = Some(detail.to_string());
        });
        self.status(false)
    }

    /// Hand the staged build to its helper. The host exits right after this
    /// returns `Ok` (`restart`: the helper starts the new build; else it only
    /// verifies it, unseen).
    pub fn apply(&self, restart: bool) -> Result<(), String> {
        let (paths, r) = {
            let st = self.st();
            match (st.paths.clone(), st.release.clone(), st.phase) {
                (Some(p), Some(r), "ready") => (p, r),
                _ => return Err("not_ready".into()),
            }
        };
        if let Some(problem) = install_problem(&paths) {
            return Err(problem.into());
        }
        let src = paths.staged().join(HELPER_EXE);
        if !src.is_file() {
            return Err("no_updater_in_build".into());
        }
        let helper = paths.helper();
        let copied = helper
            .parent()
            .map(fs::create_dir_all)
            .unwrap_or(Ok(()))
            .and_then(|()| fs::copy(&src, &helper));
        if let Err(e) = copied {
            self.log(&format!("helper copy failed: {e}"));
            return Err("helper_copy_failed".into());
        }
        let mode = if restart { "restart" } else { "close" };
        let mut cmd = std::process::Command::new(&helper);
        cmd.arg("--contract")
            .arg(CONTRACT.to_string())
            .arg("--pid")
            .arg(std::process::id().to_string())
            .arg("--install")
            .arg(&paths.install_dir)
            .arg("--exe")
            .arg(&paths.exe_name)
            .arg("--root")
            .arg(&paths.root)
            .arg("--expect")
            .arg(format!("{}+{}", r.version, r.build))
            .arg("--mode")
            .arg(mode)
            .current_dir(&paths.root)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null());
        match spawn_detached(&mut cmd) {
            Ok(pid) => {
                self.log(&format!(
                    "helper {pid} started ({mode}) for {}+{}",
                    r.version, r.build
                ));
                Ok(())
            }
            Err(e) => {
                // An antivirus that quarantined the copy lands here too.
                self.log(&format!("helper start failed: {e}"));
                Err("helper_start_failed".into())
            }
        }
    }

    /// This build started (its core is up): the helper's signal that the
    /// swap worked.
    pub fn note_boot_ok(&self) {
        let (host, paths) = {
            let st = self.st();
            (st.host.clone(), st.paths.clone())
        };
        if let (Some(h), Some(p)) = (host, paths) {
            let _ = fs::create_dir_all(&p.root);
            let _ = write_atomic(&p.boot_ok(), &format!("{}+{}", h.version, h.build));
        }
    }

    /// One line in `<root>/update.log` (kept under ~512 KB, one old copy).
    pub fn log(&self, line: &str) {
        let Some(p) = self.st().paths.clone() else {
            return;
        };
        let file = p.log_file();
        let _ = fs::create_dir_all(&p.root);
        if fs::metadata(&file)
            .map(|m| m.len() > LOG_MAX)
            .unwrap_or(false)
        {
            let _ = fs::rename(&file, p.root.join("update.log.1"));
        }
        if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&file) {
            let _ = writeln!(f, "{} core {line}", now_iso());
        }
    }
}

fn clear_staged(p: &Paths) {
    let _ = fs::remove_dir_all(p.staged());
    let _ = fs::remove_dir_all(p.staging_tmp());
    let _ = fs::remove_file(p.staged_json());
}

/// Check the downloaded zip, unzip it and stage it.
fn stage(p: &Paths, part: &Path, r: &Release) -> Result<(), String> {
    let sum = sha256_file(part).map_err(|_| "write_failed".to_string())?;
    if !sum.eq_ignore_ascii_case(r.sha256.trim()) {
        let _ = fs::remove_file(part);
        return Err("sha_mismatch".into());
    }
    clear_staged(p);
    let tmp = p.staging_tmp();
    unzip(part, &tmp).map_err(|_| "unzip_failed".to_string())?;
    // The zip's files sit at its top (Compress-Archive of the Release folder);
    // a single top folder holding the exe is accepted too.
    let mut top = tmp.clone();
    if !top.join(&p.exe_name).is_file() {
        let dirs: Vec<PathBuf> = fs::read_dir(&tmp)
            .map_err(|_| "unzip_failed".to_string())?
            .flatten()
            .map(|e| e.path())
            .filter(|x| x.is_dir())
            .collect();
        match dirs.as_slice() {
            [only] if only.join(&p.exe_name).is_file() => top = only.clone(),
            _ => {
                let _ = fs::remove_dir_all(&tmp);
                return Err("no_exe_in_build".into());
            }
        }
    }
    if !top.join(HELPER_EXE).is_file() {
        let _ = fs::remove_dir_all(&tmp);
        return Err("no_updater_in_build".into());
    }
    fs::rename(&top, p.staged()).map_err(|_| "write_failed".to_string())?;
    let _ = fs::remove_dir_all(&tmp);
    let json = serde_json::to_string(r).map_err(|_| "write_failed".to_string())?;
    write_atomic(&p.staged_json(), &json).map_err(|_| "write_failed".to_string())?;
    let _ = fs::remove_file(part);
    Ok(())
}

/// GET `url` into `part` until it holds `size` bytes, resuming with `Range`
/// after a cut-off, retrying a flaky line with backoff.
async fn fetch_resumable(
    client: &reqwest::Client,
    url: &str,
    part: &Path,
    size: u64,
    progress: &(dyn Fn(u64) + Sync),
) -> Result<(), String> {
    let mut last = String::from("offline");
    for attempt in 0..ATTEMPTS {
        if attempt > 0 {
            tokio::time::sleep(Duration::from_millis(500 * (1u64 << attempt.min(6)))).await;
        }
        let have = fs::metadata(part).map(|m| m.len()).unwrap_or(0);
        if have > size {
            let _ = fs::remove_file(part);
            return Err("size_mismatch".into());
        }
        if have == size {
            return Ok(());
        }
        let mut req = client.get(url);
        if have > 0 {
            req = req.header(reqwest::header::RANGE, format!("bytes={have}-"));
        }
        let mut resp = match req.send().await {
            Ok(r) => r,
            Err(_) => {
                last = "offline".into();
                continue;
            }
        };
        let status = resp.status().as_u16();
        let (file, mut got) = match status {
            206 if have > 0 => (fs::OpenOptions::new().append(true).open(part), have),
            200 | 206 => (fs::File::create(part), 0),
            416 => {
                let _ = fs::remove_file(part);
                last = "http_416".into();
                continue;
            }
            s if s >= 500 || s == 429 || s == 408 => {
                last = format!("http_{s}");
                continue;
            }
            s => return Err(format!("http_{s}")),
        };
        let mut file = file.map_err(|_| "write_failed".to_string())?;
        loop {
            match resp.chunk().await {
                Ok(Some(c)) => {
                    got += c.len() as u64;
                    if got > size {
                        drop(file);
                        let _ = fs::remove_file(part);
                        return Err("size_mismatch".into());
                    }
                    file.write_all(&c).map_err(|_| "write_failed".to_string())?;
                    progress(got);
                }
                Ok(None) => break,
                Err(_) => {
                    last = "interrupted".into();
                    break;
                }
            }
        }
        let _ = file.flush();
        if got == size {
            return Ok(());
        }
    }
    Err(last)
}

/// Start the helper so it outlives this process (no console, its own group,
/// out of a job object when allowed).
fn spawn_detached(cmd: &mut std::process::Command) -> std::io::Result<u32> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const DETACHED_PROCESS: u32 = 0x0000_0008;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
        const CREATE_BREAKAWAY_FROM_JOB: u32 = 0x0100_0000;
        cmd.creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_BREAKAWAY_FROM_JOB);
        if let Ok(child) = cmd.spawn() {
            return Ok(child.id());
        }
        // A job that forbids breakaway refuses the flag: start inside it.
        cmd.creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP);
    }
    cmd.spawn().map(|c| c.id())
}

// ── MadarCore surface ───────────────────────────────────────────────────────

const K_BETA: &str = "update:beta";

impl crate::MadarCore {
    fn update_arabic(&self) -> bool {
        self.locale().starts_with("ar")
    }

    /// Tell the core who this build is, once after boot. `enabled`: a
    /// Windows release build (the host knows); anything else stays `off`.
    /// An enabled build also tells the API it understands "update required"
    /// (`X-Madar-Capabilities`), so the server may refuse it with a 426.
    pub fn update_configure(
        &self,
        app: String,
        version: String,
        build: i64,
        enabled: bool,
    ) -> UpdateStatusView {
        let data_dir = Path::new(&self.config.db_path)
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_default();
        let paths = if enabled && cfg!(windows) {
            Paths::detect(&app, &data_dir)
        } else {
            None
        };
        let beta = self
            .store
            .kv_get(K_BETA)
            .ok()
            .flatten()
            .is_some_and(|v| v == "true");
        let on = paths.is_some();
        self.updates.set_newer_store(self.store.future_schema());
        self.updates.configure(
            Host {
                app,
                version,
                build: build.max(0) as u64,
                base: DEFAULT_BASE.to_string(),
                beta,
            },
            paths,
        );
        if on {
            let _ = self.api.set_upgrade_capable(true);
        }
        self.update_status()
    }

    pub fn update_status(&self) -> UpdateStatusView {
        self.updates.status(self.update_arabic())
    }

    /// The downloads host only (the network rule's one timed exception).
    pub async fn update_check(&self) -> UpdateStatusView {
        self.updates.check().await;
        self.update_status()
    }

    pub async fn update_download(&self) -> UpdateStatusView {
        self.updates.download().await;
        self.update_status()
    }

    /// Start the helper; the host exits right after `Ok`.
    pub fn update_apply(&self, restart: bool) -> error::CoreResult<()> {
        self.updates
            .apply(restart)
            .map_err(|detail| error::CoreError::Validation {
                field: "update".into(),
                detail,
            })
    }

    pub fn update_note_boot_ok(&self) {
        self.updates.note_boot_ok();
    }

    pub fn update_ack_result(&self) {
        self.updates.ack_result();
    }

    /// The per-till beta switch (pre-release tags), kept in the store.
    pub fn update_set_beta(&self, beta: bool) -> UpdateStatusView {
        let _ = self
            .store
            .kv_put(K_BETA, if beta { "true" } else { "false" });
        self.updates.set_beta(beta);
        self.updates
            .log(&format!("channel {}", if beta { "beta" } else { "stable" }));
        self.update_status()
    }

    /// A line from the host (a prompt shown, Later pressed) in the update log.
    pub fn update_log(&self, line: String) {
        self.updates.log(&format!("app {line}"));
    }

    /// A sale is being rung up: some cart (the walk-in one or a table's)
    /// holds lines.
    pub fn update_order_in_progress(&self) -> bool {
        self.store
            .kv_list_prefix(crate::cart::K_CART)
            .map(|rows| {
                rows.iter().any(|(_, v)| {
                    serde_json::from_str::<Vec<serde_json::Value>>(v).is_ok_and(|l| !l.is_empty())
                })
            })
            .unwrap_or(false)
    }

    /// "Restart now" may be offered: no order in progress and no till open
    /// on this device.
    pub fn update_safe_to_restart(&self) -> bool {
        let till_open = crate::till::current(&self.store)
            .ok()
            .flatten()
            .is_some_and(|t| t.is_open);
        !till_open && !self.update_order_in_progress()
    }
}

#[cfg(test)]
mod tests;
