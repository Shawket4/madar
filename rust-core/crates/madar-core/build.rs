//! Bakes `.env` values into the library at build time via `cargo:rustc-env`,
//! so `option_env!("MADAR_BASE_URL")` resolves at compile time and the host
//! apps never carry base-url/environment knowledge (per the rebuild brief).
//!
//! Looks for `.env` at the workspace root (../../.env) first, then crate-local.

use std::fs;
use std::path::PathBuf;

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var_os("CARGO_FEATURE_EDITION").is_some() {
        edition_words();
    }
    let manifest = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let candidates = [
        manifest.join("../../.env"), // rust-core/.env (workspace root)
        manifest.join(".env"),       // crate-local override
    ];

    for path in candidates {
        let Ok(contents) = fs::read_to_string(&path) else {
            continue;
        };
        println!("cargo:rerun-if-changed={}", path.display());
        for line in contents.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            if let Some((key, value)) = line.split_once('=') {
                let key = key.trim();
                let value = value.trim().trim_matches('"');
                // Only pass through our own namespaced keys.
                if key.starts_with("MADAR_") {
                    println!("cargo:rustc-env={key}={value}");
                }
            }
        }
    }
}

/// `i18n.rs` as the edition says it: `edition/words.txt` names what is dropped,
/// what is worded differently and what may never be said. A text that breaks
/// the last rule stops the build, so a new string cannot slip in unseen.
fn edition_words() {
    println!("cargo:rerun-if-changed=edition/words.txt");
    println!("cargo:rerun-if-changed=src/i18n.rs");
    let rules = fs::read_to_string("edition/words.txt").expect("edition/words.txt");
    let named = |kind: &str| -> Vec<&str> {
        rules
            .lines()
            .filter_map(|l| l.strip_prefix(kind)?.strip_prefix(' '))
            .map(str::trim)
            .collect()
    };
    let (drops, parts, never) = (named("drop"), named("part"), named("never"));
    let worded = |kind: &str| -> std::collections::BTreeMap<&str, (&str, &str)> {
        named(kind)
            .into_iter()
            .map(|line| {
                let f: Vec<&str> = line.split(" | ").collect();
                assert_eq!(f.len(), 3, "{kind} <key> | <EN> | <AR>: {line}");
                (f[0], (f[1], f[2]))
            })
            .collect()
    };
    let (says, adds) = (worded("say"), worded("add"));
    let dropped = |key: &str| {
        drops
            .iter()
            .any(|d| key.starts_with(d) && (d.contains('.') || key[d.len()..].starts_with('.')))
            || key.split(['.', '_']).any(|p| parts.contains(&p))
    };

    let source = fs::read_to_string("src/i18n.rs").expect("i18n.rs");
    // The tables only: the ordinary build runs the tests.
    let source = source.split("\n#[cfg(test)]").next().expect("a first part");
    let (mut out, mut said) = (String::new(), std::collections::BTreeSet::new());
    let mut wrong = Vec::new();
    let (mut arabic, mut in_table) = (false, false);
    let lines: Vec<&str> = source.lines().collect();
    let mut i = 0;
    while i < lines.len() {
        let line = lines[i];
        i += 1;
        if line.trim_start().starts_with("//") {
            continue;
        }
        if line.starts_with("fn ") {
            in_table = line.starts_with("fn en(") || line.starts_with("fn ar(");
            arabic = line.starts_with("fn ar(");
        }
        let counted = line
            .strip_prefix("    (\"")
            .and_then(|r| r.split('"').next());
        if counted.is_some_and(dropped) {
            continue;
        }
        let key = in_table
            .then(|| line.strip_prefix("        \"")?.split('"').next())
            .flatten();
        let Some(key) = key else {
            if in_table && line.starts_with("        _") {
                for (key, (en, ar)) in &adds {
                    let text = if arabic { ar } else { en };
                    out.push_str(&format!("        {key:?} => {text:?},\n"));
                }
            }
            out.push_str(line);
            out.push('\n');
            continue;
        };
        let mut arm = format!("{line}\n");
        while i < lines.len()
            && !lines[i].starts_with("        \"")
            && !lines[i].starts_with("        _")
        {
            if !lines[i].trim_start().starts_with("//") {
                arm.push_str(lines[i]);
                arm.push('\n');
            }
            i += 1;
        }
        if dropped(key) {
            continue;
        }
        if let Some((en, ar)) = says.get(key) {
            said.insert(key);
            arm = format!("        {key:?} => {:?},\n", if arabic { ar } else { en });
        }
        let lower = arm.split_once("=>").expect("an arm").1.to_lowercase();
        if let Some(word) = never.iter().find(|w| lower.contains(&w.to_lowercase())) {
            wrong.push(format!("{key}: {word}"));
        }
        out.push_str(&arm);
    }
    assert!(
        wrong.is_empty(),
        "edition/words.txt: drop these keys or give them edition words: {wrong:#?}"
    );
    assert_eq!(
        said.len(),
        says.len(),
        "edition/words.txt words a key that is gone"
    );
    let dir = std::env::var("OUT_DIR").expect("OUT_DIR");
    fs::write(format!("{dir}/i18n.rs"), out).expect("write the words");
}
