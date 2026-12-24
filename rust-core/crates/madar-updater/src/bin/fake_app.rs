//! A stand-in for madar.exe in the swap tests. `fake.json` beside it:
//! `{ "root": "<R>", "version": "0.22.0+40", "behavior": "ok" | "stay" |
//! "crash" | "hang" | "wrong", "stay_secs": 5 }`. Like the real app, a
//! `--madar-verify-boot` start writes the marker and exits.

use std::time::Duration;

fn main() {
    let exe = std::env::current_exe().expect("own path");
    let dir = exe.parent().expect("own folder");
    let cfg = std::fs::read_to_string(dir.join("fake.json")).unwrap_or_default();
    let v: serde_json::Value = serde_json::from_str(&cfg).unwrap_or_default();
    let behavior = v["behavior"].as_str().unwrap_or("ok");
    let verify = std::env::args().any(|a| a == "--madar-verify-boot");
    match behavior {
        "crash" => std::process::exit(3),
        "hang" => loop {
            std::thread::sleep(Duration::from_secs(1));
        },
        _ => {}
    }
    if let Some(root) = v["root"].as_str() {
        let version = if behavior == "wrong" {
            "0.0.0+0"
        } else {
            v["version"].as_str().unwrap_or("0.0.0+0")
        };
        let root = std::path::Path::new(root);
        let _ = std::fs::create_dir_all(root);
        // The real app reads the last result before it writes the marker.
        let _ = std::fs::copy(
            root.join("last-result.json"),
            root.join("read-at-start.json"),
        );
        let _ = std::fs::write(root.join("boot-ok"), version);
    }
    if verify || behavior != "stay" {
        return;
    }
    std::thread::sleep(Duration::from_secs(v["stay_secs"].as_u64().unwrap_or(30)));
}
