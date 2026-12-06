//! Copying the store: byte-exact, allowlisted, and readable through its WAL.

use std::fs;
use std::io::Read;
use std::path::Path;

use madar_diag::{capture, copy_store, inspect, snapshot};
use sha2::{Digest, Sha256};

fn sha(path: &Path) -> String {
    let mut bytes = Vec::new();
    fs::File::open(path)
        .unwrap()
        .read_to_end(&mut bytes)
        .unwrap();
    Sha256::digest(&bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

/// A store like the core's: WAL, no checkpoint, so the rows live in `-wal`.
fn wal_store(dir: &Path) -> rusqlite::Connection {
    let c = rusqlite::Connection::open(dir.join("madar.db")).unwrap();
    c.pragma_update(None, "journal_mode", "WAL").unwrap();
    c.pragma_update(None, "wal_autocheckpoint", 0).unwrap();
    c.execute_batch(
        "CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at TEXT NOT NULL);
         CREATE TABLE outbox (seq INTEGER PRIMARY KEY, id TEXT NOT NULL, status TEXT NOT NULL);
         PRAGMA user_version = 7;
         INSERT INTO kv VALUES ('lan_device_id', 'dev-1', 'now'), ('device_code', 'POS3', 'now'),
           ('device_config', '{\"branch_id\":\"br-1\",\"branch_name\":\"Maadi\"}', 'now'),
           ('org_config', '{\"org_id\":\"org-1\",\"currency_code\":\"EGP\"}', 'now'),
           ('store:integrity', 'ok 1', 'now');
         INSERT INTO outbox (id, status) VALUES ('a', 'pending'), ('b', 'pending'), ('c', 'dead');",
    )
    .unwrap();
    c
}

#[test]
fn a_wal_store_copies_byte_for_byte_and_reads_through_its_wal() {
    let tmp = tempfile::tempdir().unwrap();
    let (src, work) = (tmp.path().join("src"), tmp.path().join("work"));
    fs::create_dir_all(&src).unwrap();
    let conn = wal_store(&src);
    // A write that has not committed must not show in the copy's reading.
    conn.execute_batch("BEGIN; INSERT INTO outbox (id, status) VALUES ('d', 'pending');")
        .unwrap();
    assert!(
        src.join("madar.db-wal").metadata().unwrap().len() > 0,
        "rows are in the WAL"
    );

    let cap = capture(&src, &work, false).unwrap();

    let names: Vec<_> = cap.files.iter().map(|f| f.name.as_str()).collect();
    assert_eq!(names, ["madar.db", "madar.db-shm", "madar.db-wal"]);
    for f in &cap.files {
        assert_eq!(
            f.sha256,
            sha(&src.join(&f.name)),
            "{} shipped exactly",
            f.name
        );
        assert_eq!(f.sha256, sha(&cap.dir.join(&f.name)));
        assert_eq!(f.bytes, src.join(&f.name).metadata().unwrap().len());
    }
    let r = &cap.report;
    assert_eq!(r.quick_check, "ok");
    assert_eq!(r.user_version, Some(7));
    assert_eq!(
        r.outbox.get("pending"),
        Some(&2),
        "the open transaction is not read"
    );
    assert_eq!(r.outbox.get("dead"), Some(&1));
    assert_eq!(r.integrity.as_deref(), Some("ok 1"));
    assert_eq!(r.identity.device_id.as_deref(), Some("dev-1"));
    assert_eq!(r.identity.device_code.as_deref(), Some("POS3"));
    assert_eq!(r.identity.org_id.as_deref(), Some("org-1"));
    assert_eq!(r.identity.branch_id.as_deref(), Some("br-1"));
    assert_eq!(r.identity.branch_name.as_deref(), Some("Maadi"));
    assert_eq!((cap.attempts, cap.copied_live), (1, false));
    assert!(!work.join("inspect").exists(), "the scratch copy is gone");
    conn.execute_batch("ROLLBACK").unwrap();
    // The original was only ever read.
    for f in &cap.files {
        assert_eq!(f.sha256, sha(&src.join(&f.name)));
    }
}

#[test]
fn only_store_files_are_copied_and_stale_ones_go() {
    let tmp = tempfile::tempdir().unwrap();
    let (src, dest) = (tmp.path().join("src"), tmp.path().join("dest"));
    fs::create_dir_all(src.join("images")).unwrap();
    for (name, body) in [
        ("madar.db", "db"),
        ("madar.db.outbox-1764900000000.json", "[]"),
        ("madar.db.reconfigure-wipe", "{}"),
        ("madar.db-journal", "no"),
        ("other.txt", "no"),
        ("images/madar.db", "no"),
    ] {
        fs::write(src.join(name), body).unwrap();
    }
    fs::create_dir_all(&dest).unwrap();
    fs::write(dest.join("madar.db-wal"), "stale").unwrap();
    fs::write(dest.join("keep.txt"), "mine").unwrap();

    let files = copy_store(&src, &dest).unwrap();

    let names: Vec<_> = files.iter().map(|f| f.name.as_str()).collect();
    assert_eq!(
        names,
        [
            "madar.db",
            "madar.db.outbox-1764900000000.json",
            "madar.db.reconfigure-wipe"
        ]
    );
    let mut there: Vec<_> = fs::read_dir(&dest)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    there.sort();
    assert_eq!(
        there,
        [
            "keep.txt",
            "madar.db",
            "madar.db.outbox-1764900000000.json",
            "madar.db.reconfigure-wipe"
        ]
    );
    assert_eq!(fs::read_to_string(dest.join("madar.db")).unwrap(), "db");

    // A snapshot of a store with no files at all leaves none behind.
    let empty = tmp.path().join("empty");
    fs::create_dir_all(&empty).unwrap();
    assert!(snapshot(&empty, &dest).unwrap().is_empty());
    assert!(!dest.join("madar.db").exists());
    assert!(dest.join("keep.txt").exists());
}

#[test]
fn a_missing_or_damaged_store_is_reported_not_raised() {
    let tmp = tempfile::tempdir().unwrap();
    assert_eq!(inspect(tmp.path()).quick_check, "not_run: no madar.db");

    // No store at all: one attempt (a re-copy cannot help), nothing shipped.
    let cap = capture(&tmp.path().join("nothing"), &tmp.path().join("w1"), false).unwrap();
    assert!(cap.files.is_empty());
    assert_eq!(cap.attempts, 1);

    // Garbage where the database should be: copied three times, shipped as it is.
    let src = tmp.path().join("bad");
    fs::create_dir_all(&src).unwrap();
    fs::write(src.join("madar.db"), vec![0x42u8; 8192]).unwrap();
    let cap = capture(&src, &tmp.path().join("w2"), false).unwrap();
    assert_ne!(cap.report.quick_check, "ok");
    assert_eq!((cap.attempts, cap.copied_live), (3, true));
    assert_eq!(
        fs::read(cap.dir.join("madar.db")).unwrap(),
        vec![0x42u8; 8192]
    );

    // The core holds the store: one copy, flagged live.
    let cap = capture(&src, &tmp.path().join("w3"), true).unwrap();
    assert_eq!((cap.attempts, cap.copied_live), (1, true));
}
