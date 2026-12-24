//! The update path, end to end against a local HTTP server: the signature,
//! the version rule, the download (resumed after a cut-off), the checks and
//! the staging. The folder swap itself is the helper's (`crates/madar-updater`,
//! with Windows-only tests on a windows-2025 runner).

use super::*;
use ed25519_dalek::{Signer, SigningKey};
use std::collections::HashMap;
use std::io::Read;
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

const KEY_SEED: [u8; 32] = [9; 32];

fn signer() -> SigningKey {
    SigningKey::from_bytes(&KEY_SEED)
}

fn test_key() -> [u8; 32] {
    signer().verifying_key().to_bytes()
}

fn temp(name: &str) -> PathBuf {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let d = std::env::temp_dir().join(format!("madar-ota-{name}-{}-{nanos}", std::process::id()));
    fs::create_dir_all(&d).unwrap();
    d
}

/// A zip like CI's: the Release folder's files at the top.
fn zip_of(files: &[(&str, &[u8])]) -> Vec<u8> {
    let mut w = ::zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
    for (name, body) in files {
        w.start_file(*name, ::zip::write::SimpleFileOptions::default())
            .unwrap();
        w.write_all(body).unwrap();
    }
    w.finish().unwrap().into_inner()
}

/// Bytes that do not compress (a cut-off must land mid-file).
fn noise(n: usize) -> Vec<u8> {
    let mut x: u32 = 0x1234_5678;
    (0..n)
        .map(|_| {
            x ^= x << 13;
            x ^= x >> 17;
            x ^= x << 5;
            x as u8
        })
        .collect()
}

fn good_build() -> Vec<u8> {
    let app = noise(50_000);
    zip_of(&[
        ("madar.exe", b"new exe".as_slice()),
        ("madar_frb.dll", b"new core".as_slice()),
        ("madar-updater.exe", b"helper".as_slice()),
        ("data/app.so", &app),
        (
            "data/flutter_assets/AssetManifest.bin",
            b"assets".as_slice(),
        ),
    ])
}

fn release(version: &str, build: u64, zip: &[u8]) -> Release {
    Release {
        schema: 1,
        app: "pos".into(),
        platform: "windows".into(),
        version: version.into(),
        build,
        tag: format!("v{version}"),
        prerelease: false,
        url: format!(
            "https://downloads.madar-pos.cloud/files/pos/{version}/Madar-POS-{version}-windows.zip"
        ),
        sha256: hex(&Sha256::digest(zip)),
        size: zip.len() as u64,
        published_at: "2026-12-06T10:00:00Z".into(),
        min_supported_version: None,
        mandatory: false,
        notes: Notes {
            en: "Faster checkout".into(),
            ar: "دفع أسرع".into(),
        },
    }
}

fn channel(r: &Release, key: &SigningKey) -> Vec<u8> {
    let text = serde_json::to_string(r).unwrap();
    let sig = key.sign(text.as_bytes());
    serde_json::json!({ "release": text, "signature": hex(&sig.to_bytes()) })
        .to_string()
        .into_bytes()
}

/// A tiny HTTP/1.1 server: fixed routes, `Range: bytes=N-`, and optionally
/// the first answer for `cut_path` cut off after `cut_after` bytes.
struct Server {
    base: String,
    ranges: Arc<AtomicUsize>,
    seen: Arc<Mutex<Vec<String>>>,
}

fn serve(routes: HashMap<String, Vec<u8>>, cut: Option<(&str, usize)>) -> Server {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let routes = Arc::new(routes);
    let ranges = Arc::new(AtomicUsize::new(0));
    let seen = Arc::new(Mutex::new(Vec::new()));
    let cut = cut.map(|(p, n)| (p.to_string(), n));
    let cut_done = Arc::new(AtomicBool::new(false));
    let (r2, s2) = (ranges.clone(), seen.clone());
    std::thread::spawn(move || {
        for conn in listener.incoming().flatten() {
            let (routes, ranges, seen, cut, cut_done) = (
                routes.clone(),
                r2.clone(),
                s2.clone(),
                cut.clone(),
                cut_done.clone(),
            );
            std::thread::spawn(move || answer(conn, &routes, &ranges, &seen, cut, &cut_done));
        }
    });
    Server { base, ranges, seen }
}

fn answer(
    mut conn: TcpStream,
    routes: &HashMap<String, Vec<u8>>,
    ranges: &AtomicUsize,
    seen: &Mutex<Vec<String>>,
    cut: Option<(String, usize)>,
    cut_done: &AtomicBool,
) {
    let mut buf = Vec::new();
    let mut byte = [0u8; 1];
    while !buf.ends_with(b"\r\n\r\n") {
        match conn.read(&mut byte) {
            Ok(1) => buf.push(byte[0]),
            _ => return,
        }
    }
    let head = String::from_utf8_lossy(&buf).to_string();
    seen.lock().unwrap().push(head.clone());
    let path = head.split_whitespace().nth(1).unwrap_or("/").to_string();
    let range = head
        .lines()
        .find_map(|l| {
            l.to_ascii_lowercase()
                .strip_prefix("range: bytes=")
                .map(|r| r.trim_end_matches('-').to_string())
        })
        .and_then(|n| n.parse::<usize>().ok());
    let Some(body) = routes.get(&path) else {
        let _ = conn
            .write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        return;
    };
    if let Some(from) = range {
        ranges.fetch_add(1, Ordering::SeqCst);
        let part = &body[from.min(body.len())..];
        let head = format!(
            "HTTP/1.1 206 Partial Content\r\nContent-Length: {}\r\nContent-Range: bytes {from}-{}/{}\r\nConnection: close\r\n\r\n",
            part.len(),
            body.len().saturating_sub(1),
            body.len()
        );
        let _ = conn.write_all(head.as_bytes());
        let _ = conn.write_all(part);
        return;
    }
    let head = format!(
        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let _ = conn.write_all(head.as_bytes());
    match cut {
        Some((p, n)) if p == path && !cut_done.swap(true, Ordering::SeqCst) => {
            let _ = conn.write_all(&body[..n]);
            let _ = conn.flush();
            let _ = conn.shutdown(std::net::Shutdown::Both);
        }
        _ => {
            let _ = conn.write_all(body);
        }
    }
}

struct Rig {
    updater: Updater,
    paths: Paths,
}

fn make_rig(name: &str, base: &str, version: &str, build: u64) -> Rig {
    let dir = temp(name);
    let install = dir.join("Desktop").join("Madar");
    fs::create_dir_all(&install).unwrap();
    fs::write(install.join("madar.exe"), b"old exe").unwrap();
    let paths = Paths {
        install_dir: install,
        exe_name: "madar.exe".into(),
        root: dir.join("LocalAppData").join("Madar").join("pos"),
    };
    let updater = Updater::with_key(test_key());
    updater.configure(
        Host {
            app: "pos".into(),
            version: version.into(),
            build,
            base: base.into(),
            beta: false,
        },
        Some(paths.clone()),
    );
    Rig { updater, paths }
}

fn routes_for(r: &Release, zip: &[u8], channel_body: Vec<u8>) -> HashMap<String, Vec<u8>> {
    let mut m = HashMap::new();
    m.insert("/updates/pos/windows/stable.json".to_string(), channel_body);
    m.insert(
        r.url
            .trim_start_matches("https://downloads.madar-pos.cloud")
            .to_string(),
        zip.to_vec(),
    );
    m
}

#[test]
fn a_signed_release_is_believed_and_a_tampered_one_is_not() {
    let zip = good_build();
    let r = release("0.22.0", 40, &zip);
    let key = test_key();
    assert_eq!(verify_channel(&channel(&r, &signer()), &key).unwrap(), r);

    // The release text changed after signing (a newer version claimed).
    let text = serde_json::to_string(&r).unwrap();
    let sig = hex(&signer().sign(text.as_bytes()).to_bytes());
    let forged = text.replace("0.22.0", "9.9.9");
    let body = serde_json::json!({ "release": forged, "signature": sig }).to_string();
    assert_eq!(verify_channel(body.as_bytes(), &key), Err("bad_signature"));

    // Signed by someone else's key.
    let other = SigningKey::from_bytes(&[3; 32]);
    assert_eq!(
        verify_channel(&channel(&r, &other), &key),
        Err("bad_signature")
    );

    // No signature, an empty one, a short one, garbage.
    let missing = serde_json::json!({ "release": text }).to_string();
    assert_eq!(verify_channel(missing.as_bytes(), &key), Err("malformed"));
    let empty = serde_json::json!({ "release": text, "signature": "" }).to_string();
    assert_eq!(verify_channel(empty.as_bytes(), &key), Err("bad_signature"));
    let short = serde_json::json!({ "release": text, "signature": "abcd" }).to_string();
    assert_eq!(verify_channel(short.as_bytes(), &key), Err("bad_signature"));
    assert_eq!(
        verify_channel(b"<html>captive portal</html>", &key),
        Err("malformed")
    );

    // The production key is not the test key: a test-signed release is refused.
    assert_eq!(
        verify_channel(&channel(&r, &signer()), &UPDATE_PUBLIC_KEY),
        Err("bad_signature")
    );
}

#[test]
fn unknown_fields_are_ignored_so_later_releases_still_parse() {
    let zip = good_build();
    let r = release("0.22.0", 40, &zip);
    let mut v = serde_json::to_value(&r).unwrap();
    v["delta_from"] = serde_json::json!("0.21.9");
    let text = v.to_string();
    let sig = hex(&signer().sign(text.as_bytes()).to_bytes());
    let body =
        serde_json::json!({ "release": text, "signature": sig, "generated": "x" }).to_string();
    assert_eq!(verify_channel(body.as_bytes(), &test_key()).unwrap(), r);
}

#[test]
fn only_a_newer_build_is_offered() {
    let r = release("0.22.0", 40, b"z");
    assert!(is_newer(&r, "0.21.9", 99));
    assert!(is_newer(&r, "0.22.0", 39), "same version, later build");
    assert!(!is_newer(&r, "0.22.0", 40), "the same build");
    assert!(
        !is_newer(&r, "0.22.0", 41),
        "an older build of the same version"
    );
    assert!(!is_newer(&r, "0.22.1", 1), "a downgrade");
    assert!(!is_newer(&r, "1.0.0", 1), "a downgrade");
    assert!(
        is_newer(&r, "0.21.10", 1),
        "numbers, not text: 0.21.10 is older than 0.22.0"
    );
    assert!(
        is_newer(&release("0.21.10", 1, b"z"), "0.21.9", 99),
        "0.21.10 is newer than 0.21.9"
    );
    assert!(
        is_newer(&release("0.22.0-beta.1", 41, b"z"), "0.22.0", 40),
        "the suffix is ignored, the build decides"
    );
    assert!(
        !is_newer(&release("garbage", 99, b"z"), "0.1.0", 1),
        "an unreadable version is never newer"
    );
    assert_eq!(parse_version("0.21.7"), Some((0, 21, 7)));
    assert_eq!(parse_version("1.2"), Some((1, 2, 0)));
    assert_eq!(parse_version("1.2.3.4"), None);
}

#[test]
fn min_supported_and_the_flag_make_it_mandatory() {
    let mut r = release("0.22.0", 40, b"z");
    assert!(!is_mandatory(&r, "0.21.9", false));
    assert!(
        is_mandatory(&r, "0.21.9", true),
        "the server refused this build"
    );
    r.min_supported_version = Some("0.22.0".into());
    assert!(is_mandatory(&r, "0.21.9", false));
    assert!(
        !is_mandatory(&r, "0.22.0", false),
        "at the minimum is supported"
    );
    r.min_supported_version = None;
    r.mandatory = true;
    assert!(is_mandatory(&r, "0.21.9", false));
}

#[test]
fn the_file_comes_from_the_configured_base_under_files_only() {
    let url = "https://downloads.madar-pos.cloud/files/pos/0.22.0/Madar-POS-0.22.0-windows.zip";
    assert_eq!(
        download_url("http://127.0.0.1:9000", url).as_deref(),
        Some("http://127.0.0.1:9000/files/pos/0.22.0/Madar-POS-0.22.0-windows.zip")
    );
    assert_eq!(
        download_url("https://downloads.madar-pos.cloud/", url).as_deref(),
        Some(url)
    );
    assert_eq!(
        download_url("https://x", "https://evil.example/etc/passwd"),
        None
    );
    assert_eq!(
        download_url("https://x", "https://h/files/../../etc/passwd"),
        None
    );
    assert_eq!(download_url("https://x", "https://h/files/a\\..\\b"), None);
    assert_eq!(download_url("https://x", "ftp://h/files/a.zip"), None);
    assert_eq!(download_url("https://x", "https://h"), None);
}

#[test]
fn https_or_loopback_bases_only() {
    assert!(valid_base("https://downloads.madar-pos.cloud"));
    assert!(valid_base("http://127.0.0.1:8123"));
    assert!(valid_base("http://localhost:8123"));
    assert!(!valid_base("http://downloads.madar-pos.cloud"));
    assert!(!valid_base("http://127.0.0.1.evil.example"));
    assert!(!valid_base("http://localhost.evil.example"));
    assert!(!base_is_loopback("https://127.0.0.1"));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_whole_update_downloads_resumes_after_a_cut_and_stages() {
    let zip = good_build();
    let r = release("0.22.0", 40, &zip);
    let zip_path = r
        .url
        .trim_start_matches("https://downloads.madar-pos.cloud")
        .to_string();
    let srv = serve(
        routes_for(&r, &zip, channel(&r, &signer())),
        Some((zip_path.as_str(), zip.len() / 2)),
    );
    let rig = make_rig("whole", &srv.base, "0.21.9", 30);

    let s = rig.updater.check().await;
    assert_eq!(s.state, "available", "{s:?}");
    assert_eq!(s.version.as_deref(), Some("0.22.0"));
    assert_eq!(s.build, Some(40));
    assert_eq!(rig.updater.status(true).notes, "دفع أسرع");
    assert_eq!(rig.updater.status(false).notes, "Faster checkout");

    let s = rig.updater.download().await;
    assert_eq!(s.state, "ready", "{s:?}");
    assert_eq!(s.downloaded, zip.len() as i64);
    assert!(
        srv.ranges.load(Ordering::SeqCst) >= 1,
        "the cut-off download was resumed with Range"
    );
    let staged = rig.paths.staged();
    assert_eq!(fs::read(staged.join("madar.exe")).unwrap(), b"new exe");
    assert_eq!(
        fs::read(staged.join("madar_frb.dll")).unwrap(),
        b"new core",
        "the Rust core DLL is replaced too"
    );
    assert!(staged.join("madar-updater.exe").is_file());
    assert_eq!(fs::read(staged.join("data/app.so")).unwrap().len(), 50_000);
    assert!(rig.paths.staged_json().is_file());
    assert_eq!(
        fs::read_dir(rig.paths.download_dir()).unwrap().count(),
        0,
        "the zip is gone once staged"
    );
    assert_eq!(
        fs::read(rig.paths.install_dir.join("madar.exe")).unwrap(),
        b"old exe",
        "the install is untouched"
    );

    // The app restarts before installing: the staged build is still ready.
    let again = Updater::with_key(test_key());
    again.configure(
        Host {
            app: "pos".into(),
            version: "0.21.9".into(),
            build: 30,
            base: srv.base.clone(),
            beta: false,
        },
        Some(rig.paths.clone()),
    );
    assert_eq!(again.status(false).state, "ready");
    // A check that finds the same release keeps it staged.
    assert_eq!(again.check().await.state, "ready");

    let log = fs::read_to_string(rig.paths.log_file()).unwrap();
    assert!(
        log.contains("available 0.22.0+40") && log.contains("staged 0.22.0+40"),
        "{log}"
    );
}

/// Only a till with Beta updates on takes a beta, and there is no downgrade: one
/// downloaded before the switch went off is let go, now and at the next start.
#[tokio::test(flavor = "multi_thread")]
async fn a_downloaded_beta_is_dropped_when_beta_updates_goes_off() {
    let zip = good_build();
    let mut r = release("0.22.0", 41, &zip);
    r.prerelease = true;
    let mut routes = routes_for(&r, &zip, channel(&release("0.21.9", 30, &zip), &signer()));
    routes.insert(
        "/updates/pos/windows/beta.json".into(),
        channel(&r, &signer()),
    );
    let srv = serve(routes, None);
    let rig = make_rig("beta-off", &srv.base, "0.21.9", 30);
    let till = &rig.updater;
    let start = |beta: bool| {
        till.configure(
            Host {
                app: "pos".into(),
                version: "0.21.9".into(),
                build: 30,
                base: srv.base.clone(),
                beta,
            },
            Some(rig.paths.clone()),
        );
        till.status(false).state
    };
    let stage = async || {
        till.set_beta(true);
        till.check().await;
        assert_eq!(till.download().await.state, "ready");
    };

    stage().await;
    assert_eq!(till.check().await.state, "ready", "wanted: it stays");
    till.set_beta(false);
    assert!(!rig.paths.staged_json().exists());
    assert_eq!(till.check().await.state, "up_to_date");

    stage().await;
    assert_eq!(start(true), "ready");
    assert_eq!(start(false), "idle", "switched off, then closed");
    assert!(!rig.paths.staged_json().exists());

    // A store only a newer build can write: this till needs it to sell at all.
    stage().await;
    till.set_newer_store(true);
    till.set_beta(false);
    assert_eq!(start(false), "ready");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_wrong_sha_is_refused_and_nothing_is_staged() {
    let zip = good_build();
    let mut r = release("0.22.0", 40, &zip);
    r.sha256 = "0".repeat(64);
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("sha", &srv.base, "0.21.9", 30);
    assert_eq!(rig.updater.check().await.state, "available");
    let s = rig.updater.download().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("error", Some("sha_mismatch"))
    );
    assert!(!rig.paths.staged().exists());
    assert_eq!(
        fs::read_dir(rig.paths.download_dir()).unwrap().count(),
        0,
        "the bad download is deleted"
    );
    assert!(rig.updater.apply(false).is_err());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_file_bigger_than_signed_is_refused() {
    let zip = good_build();
    let mut r = release("0.22.0", 40, &zip);
    r.size -= 10;
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("size", &srv.base, "0.21.9", 30);
    assert_eq!(rig.updater.check().await.state, "available");
    let s = rig.updater.download().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("error", Some("size_mismatch"))
    );
    assert!(!rig.paths.staged().exists());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_downgrade_or_the_same_build_is_not_offered() {
    let zip = good_build();
    let r = release("0.21.5", 99, &zip);
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("down", &srv.base, "0.21.9", 30);
    let s = rig.updater.check().await;
    assert_eq!(s.state, "up_to_date");
    assert_eq!(s.version, None);
    assert_eq!(
        rig.updater.download().await.state,
        "up_to_date",
        "nothing to download"
    );

    let same = release("0.21.9", 30, &zip);
    let srv = serve(routes_for(&same, &zip, channel(&same, &signer())), None);
    let rig = make_rig("same", &srv.base, "0.21.9", 30);
    assert_eq!(rig.updater.check().await.state, "up_to_date");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_reverted_build_is_never_offered_again() {
    let zip = good_build();
    let r = release("0.22.0", 40, &zip);
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("bad", &srv.base, "0.21.9", 30);
    fs::create_dir_all(&rig.paths.root).unwrap();
    fs::write(rig.paths.bad_marker("0.22.0", 40), b"reverted").unwrap();
    let s = rig.updater.check().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("up_to_date", Some("skipped_bad_build"))
    );
}

/// Sweep CORE-W2-2: a build reverted AFTER it migrated the store leaves the
/// older build on a store it can only open read-only (no till, no sale), and
/// the bad marker kept the one build that can write it from being offered
/// again. On a newer store the reverted build is offered after all.
#[tokio::test(flavor = "multi_thread")]
async fn a_build_left_on_a_newer_store_is_offered_the_reverted_build_again() {
    let zip = good_build();
    let r = release("0.22.0", 40, &zip);
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("newer-store", &srv.base, "0.21.9", 30);
    fs::create_dir_all(&rig.paths.root).unwrap();
    fs::write(rig.paths.bad_marker("0.22.0", 40), b"reverted").unwrap();
    rig.updater.set_newer_store(true);
    let s = rig.updater.check().await;
    assert_eq!(s.state, "available", "{:?}", s.detail);
    assert_eq!(s.version.as_deref(), Some("0.22.0"));

    // A store this build wrote itself: the reverted build stays skipped.
    rig.updater.set_newer_store(false);
    let rig2 = make_rig("own-store", &srv.base, "0.21.9", 30);
    fs::create_dir_all(&rig2.paths.root).unwrap();
    fs::write(rig2.paths.bad_marker("0.22.0", 40), b"reverted").unwrap();
    let s = rig2.updater.check().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("up_to_date", Some("skipped_bad_build"))
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn no_channel_file_is_up_to_date_and_offline_is_silent() {
    let srv = serve(HashMap::new(), None);
    let rig = make_rig("none", &srv.base, "0.21.9", 30);
    let s = rig.updater.check().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("up_to_date", None)
    );
    assert!(s.last_checked_at.is_some());

    // Nothing listens on this port.
    let port = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let rig = make_rig("offline", &format!("http://127.0.0.1:{port}"), "0.21.9", 30);
    let s = rig.updater.check().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("idle", Some("offline"))
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn a_badly_signed_channel_offers_nothing() {
    let zip = good_build();
    let r = release("0.22.0", 40, &zip);
    let srv = serve(
        routes_for(&r, &zip, channel(&r, &SigningKey::from_bytes(&[4; 32]))),
        None,
    );
    let rig = make_rig("badsig", &srv.base, "0.21.9", 30);
    let s = rig.updater.check().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("error", Some("bad_signature"))
    );
    assert_eq!(s.version, None);
    assert_eq!(
        rig.updater.download().await.state,
        "error",
        "nothing is downloaded"
    );
    let seen = srv.seen.lock().unwrap();
    assert!(
        seen.iter().all(|h| !h.contains(".zip")),
        "the zip was never requested"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn a_release_for_another_app_is_refused() {
    let zip = good_build();
    let mut r = release("0.22.0", 40, &zip);
    r.app = "dashboard".into();
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("app", &srv.base, "0.21.9", 30);
    let s = rig.updater.check().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("error", Some("wrong_app"))
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn a_build_without_its_helper_is_refused() {
    let zip = zip_of(&[
        ("madar.exe", b"x".as_slice()),
        ("madar_frb.dll", b"y".as_slice()),
    ]);
    let r = release("0.22.0", 40, &zip);
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("nohelper", &srv.base, "0.21.9", 30);
    rig.updater.check().await;
    let s = rig.updater.download().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("error", Some("no_updater_in_build"))
    );
    assert!(!rig.paths.staged().exists());

    let zip = zip_of(&[
        ("other.exe", b"x".as_slice()),
        ("madar-updater.exe", b"y".as_slice()),
    ]);
    let r = release("0.22.0", 41, &zip);
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("noexe", &srv.base, "0.21.9", 30);
    rig.updater.check().await;
    let s = rig.updater.download().await;
    assert_eq!(
        (s.state.as_str(), s.detail.as_deref()),
        ("error", Some("no_exe_in_build"))
    );
}

#[test]
fn a_zip_in_one_top_folder_is_accepted() {
    let dir = temp("top");
    let zip = zip_of(&[
        ("Madar/madar.exe", b"x".as_slice()),
        ("Madar/madar-updater.exe", b"y".as_slice()),
        ("Madar/data/app.so", b"z".as_slice()),
    ]);
    let part = dir.join("b.zip.part");
    fs::write(&part, &zip).unwrap();
    let paths = Paths {
        install_dir: dir.join("Madar"),
        exe_name: "madar.exe".into(),
        root: dir.join("root"),
    };
    stage(&paths, &part, &release("0.22.0", 40, &zip)).unwrap();
    assert!(paths.staged().join("madar.exe").is_file());
    assert!(paths.staged().join("data").join("app.so").is_file());
}

#[test]
fn unzip_refuses_a_path_that_climbs_out() {
    let dir = temp("slip");
    for evil in [
        "../escape.txt",
        "data/../../escape.txt",
        "C:/Windows/evil.dll",
        "data\\..\\..\\escape.txt",
    ] {
        let zip = zip_of(&[("madar.exe", b"x".as_slice()), (evil, b"evil".as_slice())]);
        let z = dir.join("evil.zip");
        fs::write(&z, &zip).unwrap();
        assert!(unzip(&z, &dir.join("out")).is_err(), "{evil} was unzipped");
        assert!(!dir.join("escape.txt").exists());
    }
    // Backslash names (old Compress-Archive) land in folders.
    let zip = zip_of(&[("data\\flutter_assets\\a.bin", b"a".as_slice())]);
    let z = dir.join("bs.zip");
    fs::write(&z, &zip).unwrap();
    unzip(&z, &dir.join("bs")).unwrap();
    assert!(dir
        .join("bs")
        .join("data")
        .join("flutter_assets")
        .join("a.bin")
        .is_file());
}

#[test]
fn shell_folders_roots_and_a_missing_exe_are_never_swapped() {
    let dir = temp("guard");
    let desktop = dir.join("Users").join("till").join("Desktop");
    let madar = desktop.join("Madar");
    fs::create_dir_all(&madar).unwrap();
    fs::write(madar.join("madar.exe"), b"x").unwrap();
    fs::write(desktop.join("madar.exe"), b"x").unwrap();
    let shell = vec![desktop.clone(), dir.join("Users").join("till")];
    let p = |d: &Path| Paths {
        install_dir: d.to_path_buf(),
        exe_name: "madar.exe".into(),
        root: dir.join("root"),
    };
    assert_eq!(
        install_problem_in(&p(&madar), &shell),
        None,
        "Desktop\\Madar is the real layout"
    );
    assert_eq!(
        install_problem_in(&p(&desktop), &shell),
        Some("unsafe_folder"),
        "unzipped loose onto the Desktop"
    );
    let upper = PathBuf::from(desktop.to_string_lossy().to_uppercase());
    let shell_upper = vec![upper];
    assert_eq!(
        install_problem_in(&p(&desktop), &shell_upper),
        Some("unsafe_folder"),
        "case does not matter"
    );
    assert_eq!(
        install_problem_in(&p(&dir.join("empty")), &shell),
        Some("no_exe")
    );
    let root = Path::new(if cfg!(windows) { "C:\\" } else { "/" });
    let root_paths = Paths {
        install_dir: root.to_path_buf(),
        exe_name: "madar.exe".into(),
        root: dir.join("root"),
    };
    assert!(install_problem_in(&root_paths, &shell).is_some());
}

#[tokio::test(flavor = "multi_thread")]
async fn an_older_staged_build_is_cleared_at_start() {
    let zip = good_build();
    let r = release("0.22.0", 40, &zip);
    let srv = serve(routes_for(&r, &zip, channel(&r, &signer())), None);
    let rig = make_rig("stale", &srv.base, "0.21.9", 30);
    rig.updater.check().await;
    assert_eq!(rig.updater.download().await.state, "ready");
    // The app now runs 0.22.0 (the swap happened): the staged copy is stale.
    let after = Updater::with_key(test_key());
    after.configure(
        Host {
            app: "pos".into(),
            version: "0.22.0".into(),
            build: 40,
            base: srv.base.clone(),
            beta: false,
        },
        Some(rig.paths.clone()),
    );
    assert_eq!(after.status(false).state, "idle");
    assert!(!rig.paths.staged().exists());
}

#[test]
fn apply_needs_a_ready_build_and_its_helper() {
    let dir = temp("apply");
    let install = dir.join("Madar");
    fs::create_dir_all(&install).unwrap();
    fs::write(install.join("madar.exe"), b"x").unwrap();
    let paths = Paths {
        install_dir: install,
        exe_name: "madar.exe".into(),
        root: dir.join("root"),
    };
    let u = Updater::with_key(test_key());
    u.configure(
        Host {
            app: "pos".into(),
            version: "0.21.9".into(),
            build: 1,
            base: "https://x".into(),
            beta: false,
        },
        Some(paths.clone()),
    );
    assert_eq!(u.apply(true), Err("not_ready".into()));
    // Staged without a helper (a hand-copied folder): refused.
    fs::create_dir_all(paths.staged()).unwrap();
    fs::write(paths.staged().join("madar.exe"), b"x").unwrap();
    let r = release("0.22.0", 2, b"zip");
    fs::write(paths.staged_json(), serde_json::to_string(&r).unwrap()).unwrap();
    u.configure(
        Host {
            app: "pos".into(),
            version: "0.21.9".into(),
            build: 1,
            base: "https://x".into(),
            beta: false,
        },
        Some(paths.clone()),
    );
    assert_eq!(u.status(false).state, "ready");
    assert_eq!(u.apply(false), Err("no_updater_in_build".into()));
}

#[test]
fn off_builds_do_nothing() {
    let u = Updater::with_key(test_key());
    u.configure(
        Host {
            app: "pos".into(),
            version: "0.21.9".into(),
            build: 1,
            base: DEFAULT_BASE.into(),
            beta: false,
        },
        None,
    );
    assert_eq!(u.status(false).state, "off");
    assert_eq!(u.apply(true), Err("not_ready".into()));
    u.note_boot_ok();
    u.log("nothing to write to");
}

#[test]
fn the_boot_marker_names_the_running_build() {
    let dir = temp("boot");
    let paths = Paths {
        install_dir: dir.join("Madar"),
        exe_name: "madar.exe".into(),
        root: dir.join("root"),
    };
    let u = Updater::with_key(test_key());
    u.configure(
        Host {
            app: "pos".into(),
            version: "0.22.0".into(),
            build: 40,
            base: DEFAULT_BASE.into(),
            beta: false,
        },
        Some(paths.clone()),
    );
    u.note_boot_ok();
    assert_eq!(fs::read_to_string(paths.boot_ok()).unwrap(), "0.22.0+40");
}

#[test]
fn the_helpers_result_is_shown_once() {
    let dir = temp("result");
    let paths = Paths {
        install_dir: dir.join("Madar"),
        exe_name: "madar.exe".into(),
        root: dir.join("root"),
    };
    fs::create_dir_all(&paths.root).unwrap();
    fs::write(paths.last_result(), r#"{"result":"blocked","detail":"Access is denied. (os error 5)","from":"0.21.9+1","to":"0.22.0+2"}"#).unwrap();
    let u = Updater::with_key(test_key());
    u.configure(
        Host {
            app: "pos".into(),
            version: "0.21.9".into(),
            build: 1,
            base: DEFAULT_BASE.into(),
            beta: false,
        },
        Some(paths.clone()),
    );
    let s = u.status(false);
    assert_eq!(s.last_result.as_deref(), Some("blocked"));
    assert_eq!(
        s.last_result_detail.as_deref(),
        Some("Access is denied. (os error 5)")
    );
    u.ack_result();
    assert_eq!(u.status(false).last_result, None);
    assert!(!paths.last_result().exists());
}

#[test]
fn the_server_refusing_this_build_makes_the_update_mandatory() {
    let e = crate::net::status_to_error(
        426,
        r#"{"error":"too old","code":"CLIENT_UPGRADE_REQUIRED","min_supported":"0.22.0"}"#,
    );
    match e {
        crate::error::CoreError::Server {
            status,
            code,
            detail,
        } => {
            assert_eq!(
                (status, code.as_str(), detail.as_str()),
                (426, "CLIENT_UPGRADE_REQUIRED", "0.22.0")
            );
        }
        other => panic!("{other:?}"),
    }
    assert!(server_requires());
}

#[tokio::test(flavor = "multi_thread")]
async fn an_ota_build_declares_the_capability_on_every_api_call() {
    let mut routes = HashMap::new();
    routes.insert("/health".to_string(), b"ok".to_vec());
    let srv = serve(routes, None);
    let api = crate::net::ApiClient::with_device(
        srv.base.clone(),
        Arc::new(std::sync::atomic::AtomicI64::new(0)),
        Some("dev-1".into()),
        Some("0.22.0"),
    )
    .unwrap();
    api.request_client()
        .get(format!("{}/health", srv.base))
        .send()
        .await
        .unwrap();
    api.set_upgrade_capable(true).unwrap();
    api.request_client()
        .get(format!("{}/health", srv.base))
        .send()
        .await
        .unwrap();
    let seen = srv.seen.lock().unwrap();
    let has = |h: &String| {
        h.to_ascii_lowercase()
            .contains("x-madar-capabilities: upgrade-required")
    };
    assert!(
        !has(&seen[0]),
        "not before the app says it shows the screen"
    );
    assert!(has(&seen[1]), "{}", seen[1]);
    assert!(
        seen[1].contains("X-Madar-Device")
            || seen[1].to_ascii_lowercase().contains("x-madar-device")
    );
}
