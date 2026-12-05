//! Sealing: what the owner decrypts is exactly what was copied.

use std::fs;
use std::io::{Cursor, Read};
use std::path::Path;

use madar_diag::{capture, seal, Captured, DiagError, Meta};

fn small_store(dir: &Path) {
    fs::create_dir_all(dir).unwrap();
    let c = rusqlite::Connection::open(dir.join("madar.db")).unwrap();
    c.pragma_update(None, "journal_mode", "WAL").unwrap();
    c.execute_batch(
        "CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at TEXT NOT NULL);
         INSERT INTO kv VALUES ('lan_device_id', 'dev-9', 'now');",
    )
    .unwrap();
}

fn meta() -> Meta {
    Meta {
        capture: "cold".into(),
        app: "pos".into(),
        app_version: "0.21.8".into(),
        build: "1234".into(),
        platform: "android".into(),
        os_version: "14".into(),
        device_model: "Lenovo Tab".into(),
        install_id: "inst-1".into(),
    }
}

/// Decrypt with `identity` and return every zip entry's bytes by name.
fn open(path: &Path, identity: &dyn age::Identity) -> std::collections::BTreeMap<String, Vec<u8>> {
    let bytes = fs::read(path).unwrap();
    assert!(bytes.starts_with(b"age-encryption.org/v1\n"), "an age file");
    let mut plain = Vec::new();
    age::Decryptor::new(&bytes[..])
        .unwrap()
        .decrypt(std::iter::once(identity))
        .unwrap()
        .read_to_end(&mut plain)
        .unwrap();
    let mut zip = zip::ZipArchive::new(Cursor::new(plain)).unwrap();
    (0..zip.len())
        .map(|i| {
            let mut f = zip.by_index(i).unwrap();
            let mut b = Vec::new();
            f.read_to_end(&mut b).unwrap();
            (f.name().unwrap().to_string(), b)
        })
        .collect()
}

fn captured(tmp: &Path) -> Captured {
    small_store(&tmp.join("src"));
    capture(&tmp.join("src"), &tmp.join("work"), false).unwrap()
}

#[test]
fn a_sealed_dump_opens_with_the_owners_key_and_holds_the_exact_files() {
    let tmp = tempfile::tempdir().unwrap();
    let cap = captured(tmp.path());
    let pre = tmp.path().join("preboot");
    fs::create_dir_all(&pre).unwrap();
    fs::write(pre.join("madar.db"), b"before the boot").unwrap();
    fs::write(pre.join("notes.txt"), b"never shipped").unwrap();
    let key = age::pq::Identity::generate();
    let backup = age::pq::Identity::generate();
    let out = tmp.path().join("out/dump.age");

    let sealed = seal(
        &cap,
        Some(&pre),
        Some("12:00 sync failed"),
        &meta(),
        &[key.to_public().to_string(), backup.to_public().to_string()],
        &out,
    )
    .unwrap();

    assert_eq!(sealed.path, out);
    assert_eq!(sealed.size, fs::metadata(&out).unwrap().len());
    assert!(!tmp.path().join("out/dump.age.tmp").exists());
    assert_eq!(sealed.identity.device_id.as_deref(), Some("dev-9"));
    for k in [&key, &backup] {
        let entries = open(&out, k);
        for f in &cap.files {
            assert_eq!(
                entries[&format!("db/{}", f.name)],
                fs::read(cap.dir.join(&f.name)).unwrap()
            );
        }
        assert_eq!(entries["preboot/madar.db"], b"before the boot");
        assert!(!entries.contains_key("preboot/notes.txt"));
        assert_eq!(entries["log.txt"], b"12:00 sync failed");
        let m: serde_json::Value = serde_json::from_slice(&entries["manifest.json"]).unwrap();
        assert_eq!(m, sealed.manifest);
        assert_eq!(m["format"], 1);
        assert_eq!(m["capture"], "cold");
        assert_eq!(m["app_version"], "0.21.8");
        assert_eq!(m["identity"]["device_id"], "dev-9");
        assert_eq!(m["store"]["quick_check"], "ok");
        assert_eq!(
            m["store"]["files"].as_array().unwrap().len(),
            cap.files.len()
        );
        assert_eq!(m["preboot"][0]["name"], "madar.db");
        assert_eq!(m["has_log"], true);
    }
    // A stranger's key opens nothing.
    let stranger = age::pq::Identity::generate();
    let bytes = fs::read(&out).unwrap();
    assert!(age::Decryptor::new(&bytes[..])
        .unwrap()
        .decrypt(std::iter::once(&stranger as &dyn age::Identity))
        .is_err());
}

#[test]
#[allow(deprecated)] // classic X25519 keys still seal; age 0.13 only steers NEW keys to pq
fn classic_x25519_keys_seal_too() {
    let tmp = tempfile::tempdir().unwrap();
    let cap = captured(tmp.path());
    let key = age::x25519::Identity::generate();
    let out = tmp.path().join("dump.age");
    seal(
        &cap,
        None,
        None,
        &meta(),
        &[key.to_public().to_string()],
        &out,
    )
    .unwrap();
    let entries = open(&out, &key);
    assert!(entries.contains_key("manifest.json"));
    assert!(!entries.contains_key("log.txt"));
}

#[test]
fn no_usable_key_means_no_dump() {
    let tmp = tempfile::tempdir().unwrap();
    let cap = captured(tmp.path());
    let out = tmp.path().join("dump.age");
    for keys in [
        vec![],
        vec!["not a key".to_string()],
        vec!["AGE-SECRET-KEY-1QQQ".to_string()],
    ] {
        assert!(matches!(
            seal(&cap, None, None, &meta(), &keys, &out),
            Err(DiagError::NoRecipients)
        ));
    }
    assert!(!out.exists());
    assert!(
        madar_diag::recipients()
            .iter()
            .all(|r| r.starts_with("age1")),
        "only public keys are committed"
    );
}
