//! Release-size link plumbing: export ONLY the flutter_rust_bridge surface
//! from the cdylib. The UniFFI scaffolding (the archived Kotlin/Swift
//! natives' FFI) would otherwise pin megabytes of dead code as exported
//! symbols; hidden, the linker garbage-collects it.

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var_os("CARGO_FEATURE_EDITION").is_some() {
        edition_bridge();
    }
    let target_os = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let dir = std::env::var("CARGO_MANIFEST_DIR").expect("manifest dir");
    match target_os.as_str() {
        "android" | "linux" => {
            println!("cargo:rustc-link-arg-cdylib=-Wl,--version-script={dir}/exports.map");
            println!("cargo:rustc-link-arg-cdylib=-Wl,--gc-sections");
        }
        "macos" => {
            println!(
                "cargo:rustc-link-arg-cdylib=-Wl,-exported_symbols_list,{dir}/exports_apple.txt"
            );
            println!("cargo:rustc-link-arg-cdylib=-Wl,-dead_strip");
        }
        // iOS links a STATICLIB into the app; export control happens at the
        // app link (Xcode's dead-strip), not here.
        _ => {}
    }
    println!("cargo:rerun-if-changed=exports.map");
    println!("cargo:rerun-if-changed=exports_apple.txt");
}

/// The generated bridge with only the functions `edition.txt` names. Function
/// ids and the content hash stay as generated, so the same Dart bindings work;
/// a dropped function's id answers as an unknown one does.
fn edition_bridge() {
    println!("cargo:rerun-if-changed=edition.txt");
    println!("cargo:rerun-if-changed=src/frb_generated.rs");
    let listed = std::fs::read_to_string("edition.txt").expect("edition.txt");
    let mut kept: std::collections::BTreeSet<&str> = listed
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect();
    let allowed = kept.clone();
    // `wire__crate__api__<module>__[MadarBridge_]<name>_impl` -> `<name>`.
    let name_of = |line: &str| -> Option<String> {
        let at = line.find("wire__crate__api__")? + "wire__crate__api__".len();
        let full = line[at..].split("_impl(").next()?;
        let name = full.split_once("__")?.1;
        Some(name.trim_start_matches("MadarBridge_").to_string())
    };
    let source = std::fs::read_to_string("src/frb_generated.rs").expect("frb_generated.rs");
    let lines: Vec<&str> = source.lines().collect();
    let is_arm = |l: &str| {
        l.strip_prefix("        ")
            .and_then(|r| r.split_once(" => "))
            .is_some_and(|(id, _)| id == "_" || id.parse::<u32>().is_ok())
    };
    let mut out = String::with_capacity(source.len());
    let mut i = 0;
    while i < lines.len() {
        let line = lines[i];
        // The crate attributes are given where this file is included.
        let end = if line.starts_with("#![allow(") {
            (i..lines.len()).find(|&j| lines[j] == ")]")
        } else if line.starts_with("fn wire__crate__api__") {
            let name = name_of(line).expect("a wire function's name");
            kept.remove(name.as_str());
            (!allowed.contains(name.as_str()))
                .then(|| (i..lines.len()).find(|&j| lines[j] == "}"))
                .flatten()
        } else if is_arm(line) && !line.trim_start().starts_with('_') {
            let next = (i + 1..lines.len())
                .find(|&j| is_arm(lines[j]))
                .expect("a dispatcher ends with its `_` arm");
            let name = lines[i..next].iter().find_map(|l| name_of(l));
            name.is_some_and(|n| !allowed.contains(n.as_str()))
                .then_some(next - 1)
        } else {
            None
        };
        match end {
            Some(end) => i = end + 1,
            None => {
                out.push_str(line);
                out.push('\n');
                i += 1;
            }
        }
    }
    assert!(
        kept.is_empty(),
        "edition.txt names bridge functions that do not exist: {kept:?}"
    );
    let dir = std::env::var("OUT_DIR").expect("OUT_DIR");
    std::fs::write(format!("{dir}/frb_generated.rs"), out).expect("write the bridge");
}
