//! One encrypted file per dump: a zip of the manifest and the copied files,
//! streamed through an age writer sealed to the owner's X25519 public keys.

use std::fs::File;
use std::io::{BufWriter, Read, Write};
use std::path::{Path, PathBuf};

use sha2::{Digest, Sha256};
use zip::write::SimpleFileOptions;

use crate::{hex, is_store_file, Captured, DiagError, Identity, Meta, StoreFile, FORMAT};

/// A sealed dump on disk.
#[derive(Debug, Clone)]
pub struct Sealed {
    pub path: PathBuf,
    /// Bytes of the ENCRYPTED file (what the upload sends).
    pub size: u64,
    /// Lowercase hex SHA-256 of the encrypted file.
    pub sha256: String,
    pub identity: Identity,
    pub manifest: serde_json::Value,
}

fn zip_err(e: zip::result::ZipError) -> DiagError {
    DiagError::Zip(e.to_string())
}

/// An age public key: post-quantum hybrid (`age1pq1…`, what madar-admin
/// makes) or classic X25519 (`age1…`). Both of one dump's keys must be the
/// same kind; age refuses to mix them.
fn parse_recipient(s: &str) -> Option<Box<dyn age::Recipient>> {
    let s = s.trim();
    if s.starts_with("age1pq1") {
        return s
            .parse::<age::pq::Recipient>()
            .ok()
            .map(|r| Box::new(r) as Box<dyn age::Recipient>);
    }
    // Classic X25519 still reads everywhere; age 0.13 only steers new keys to pq.
    #[allow(deprecated)]
    let classic = s.parse::<age::x25519::Recipient>().ok();
    classic.map(|r| Box::new(r) as Box<dyn age::Recipient>)
}

/// The zip writer over the age writer over the output file.
type Packer = zip::ZipWriter<zip::write::StreamWriter<age::stream::StreamWriter<BufWriter<File>>>>;

/// Stream one file into the zip as `entry`, hashing what was read.
fn add_file(zip: &mut Packer, entry: &str, path: &Path) -> Result<StoreFile, DiagError> {
    let opts = SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated)
        .large_file(true);
    zip.start_file(entry, opts).map_err(zip_err)?;
    let mut input = File::open(path)?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 64 * 1024];
    let mut bytes = 0u64;
    loop {
        let n = input.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        zip.write_all(&buf[..n])?;
        bytes += n as u64;
    }
    let name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or_default()
        .to_string();
    Ok(StoreFile {
        name,
        bytes,
        sha256: hex(&hasher.finalize()),
    })
}

/// Seal `captured` (plus the pre-boot snapshot in `preboot_dir` and the live
/// log, when given) into one age file at `out_path`, encrypted to `recipients`
/// (age public keys, see [`parse_recipient`]). Written to `<out_path>.tmp` and
/// renamed, so a half-written dump never sits at `out_path`.
pub fn seal(
    captured: &Captured,
    preboot_dir: Option<&Path>,
    log: Option<&str>,
    meta: &Meta,
    recipients: &[String],
    out_path: &Path,
) -> Result<Sealed, DiagError> {
    let parsed = recipients
        .iter()
        .map(|r| parse_recipient(r))
        .collect::<Option<Vec<_>>>();
    let parsed = parsed
        .filter(|p| !p.is_empty())
        .ok_or(DiagError::NoRecipients)?;
    let encryptor = age::Encryptor::with_recipients(parsed.iter().map(|r| r.as_ref()))
        .map_err(|e| DiagError::Encrypt(e.to_string()))?;

    if let Some(parent) = out_path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let tmp = PathBuf::from(format!("{}.tmp", out_path.display()));
    let written = write_dump(encryptor, &tmp, captured, preboot_dir, log, meta);
    let manifest = match written.and_then(|m| Ok(std::fs::rename(&tmp, out_path).map(|_| m)?)) {
        Ok(m) => m,
        Err(e) => {
            let _ = std::fs::remove_file(&tmp);
            return Err(e);
        }
    };
    let (size, sha256) = hash_file(out_path)?;
    Ok(Sealed {
        path: out_path.to_path_buf(),
        size,
        sha256,
        identity: captured.report.identity.clone(),
        manifest,
    })
}

/// The zip, through the age writer, into `tmp`. Returns the manifest written.
fn write_dump(
    encryptor: age::Encryptor,
    tmp: &Path,
    captured: &Captured,
    preboot_dir: Option<&Path>,
    log: Option<&str>,
    meta: &Meta,
) -> Result<serde_json::Value, DiagError> {
    let out = BufWriter::new(File::create(tmp)?);
    let sealed = encryptor
        .wrap_output(out)
        .map_err(|e| DiagError::Encrypt(e.to_string()))?;
    let mut zip = zip::ZipWriter::new_stream(sealed);

    for f in &captured.files {
        add_file(
            &mut zip,
            &format!("db/{}", f.name),
            &captured.dir.join(&f.name),
        )?;
    }
    let mut preboot = Vec::new();
    if let Some(dir) = preboot_dir.filter(|d| d.is_dir()) {
        let mut names: Vec<String> = std::fs::read_dir(dir)?
            .filter_map(|e| e.ok())
            .filter(|e| e.path().symlink_metadata().is_ok_and(|m| m.is_file()))
            .filter_map(|e| e.file_name().into_string().ok())
            .filter(|n| is_store_file(n))
            .collect();
        names.sort();
        for name in names {
            preboot.push(add_file(
                &mut zip,
                &format!("preboot/{name}"),
                &dir.join(&name),
            )?);
        }
    }
    let opts = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
    if let Some(log) = log {
        zip.start_file("log.txt", opts).map_err(zip_err)?;
        zip.write_all(log.as_bytes())?;
    }
    let report = &captured.report;
    let manifest = serde_json::json!({
        "format": FORMAT,
        "captured_at": madar_time::wire::rfc3339_opts(madar_time::OffsetDateTime::now_utc(), madar_time::wire::SecondsFormat::Secs, true),
        "capture": meta.capture,
        "app": meta.app,
        "app_version": meta.app_version,
        "build": meta.build,
        "platform": meta.platform,
        "os_version": meta.os_version,
        "device_model": meta.device_model,
        "install_id": meta.install_id,
        "identity": report.identity,
        "store": {
            "files": captured.files,
            "quick_check": report.quick_check,
            "user_version": report.user_version,
            "outbox": report.outbox,
            "integrity": report.integrity,
            "attempts": captured.attempts,
            "copied_live": captured.copied_live,
        },
        "preboot": preboot,
        "has_log": log.is_some(),
    });
    // Last, so it can list the pre-boot files hashed on the way in.
    zip.start_file("manifest.json", opts).map_err(zip_err)?;
    zip.write_all(
        serde_json::to_string_pretty(&manifest)
            .unwrap_or_default()
            .as_bytes(),
    )?;

    let sealed = zip.finish().map_err(zip_err)?.into_inner();
    let mut out = sealed.finish()?;
    out.flush()?;
    out.into_inner()
        .map_err(|e| DiagError::Io(e.to_string()))?
        .sync_all()?;
    Ok(manifest)
}

/// Size and SHA-256 of a file on disk.
pub(crate) fn hash_file(path: &Path) -> std::io::Result<(u64, String)> {
    let mut input = File::open(path)?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 64 * 1024];
    let mut size = 0u64;
    loop {
        let n = input.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        size += n as u64;
    }
    Ok((size, hex(&hasher.finalize())))
}
