//! Where a computer keeps the secret that opens its device key (branch hub,
//! phase A2). Phones, tablets and Macs use the system's key storage from the
//! app; Windows and Linux keep it here, beside the database:
//!
//! - **Windows**: encrypted for this Windows user by the system (DPAPI).
//! - **Linux**: a file only this user can read. There is no key storage that is
//!   sure to be there on a till without a desktop session's keyring.
//!
//! A read that FAILS is an error, never "there is none": the caller must not
//! make a new secret over one that is only out of reach for a moment.

use std::io::{ErrorKind, Read, Write};
use std::path::{Path, PathBuf};

use madar_link::WrapSecret;

/// The file beside the database at `db_path`.
fn file(db_path: &str) -> Option<PathBuf> {
    if db_path.is_empty() {
        return None;
    }
    Some(Path::new(db_path).parent()?.join("hub.secret"))
}

/// The secret kept beside `db_path`, made on the first call.
pub(crate) fn kept(db_path: &str) -> Result<WrapSecret, String> {
    let path = file(db_path).ok_or("no folder to keep the secret in")?;
    match std::fs::File::open(&path) {
        Ok(mut f) => {
            let mut raw = Vec::new();
            f.read_to_end(&mut raw).map_err(|e| e.to_string())?;
            let text = String::from_utf8(sys::open(&raw)?).map_err(|_| "not a secret")?;
            WrapSecret::from_hex(&text).map_err(|e| e.to_string())
        }
        Err(e) if e.kind() == ErrorKind::NotFound => {
            let secret = WrapSecret::generate().map_err(|e| e.to_string())?;
            let raw = sys::seal(secret.to_hex().as_bytes())?;
            // Whole or not there: a half-written secret would lose the key.
            let half = path.with_extension("secret.new");
            let _ = std::fs::remove_file(&half);
            let mut f = sys::private(&half).map_err(|e| e.to_string())?;
            f.write_all(&raw)
                .and_then(|()| f.sync_all())
                .and_then(|()| std::fs::rename(&half, &path))
                .map_err(|e| e.to_string())?;
            Ok(secret)
        }
        Err(e) => Err(e.to_string()),
    }
}

#[cfg(not(windows))]
mod sys {
    pub(super) fn seal(plain: &[u8]) -> Result<Vec<u8>, String> {
        Ok(plain.to_vec())
    }
    pub(super) fn open(kept: &[u8]) -> Result<Vec<u8>, String> {
        Ok(kept.to_vec())
    }
    /// A new file only this user can read, from its first moment.
    pub(super) fn private(path: &std::path::Path) -> std::io::Result<std::fs::File> {
        use std::os::unix::fs::OpenOptionsExt;
        std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(path)
    }
}

#[cfg(windows)]
mod sys {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    fn blob(bytes: &[u8]) -> Result<CRYPT_INTEGER_BLOB, String> {
        Ok(CRYPT_INTEGER_BLOB {
            cbData: u32::try_from(bytes.len()).map_err(|_| "too long")?,
            pbData: bytes.as_ptr().cast_mut(),
        })
    }

    /// Copy out what the system allocated, and give it back.
    fn taken(out: CRYPT_INTEGER_BLOB) -> Vec<u8> {
        // SAFETY: called only after the system said it filled `out`: `pbData`
        // then points at `cbData` bytes it allocated with LocalAlloc.
        unsafe {
            let bytes = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
            LocalFree(out.pbData.cast());
            bytes
        }
    }

    pub(super) fn seal(plain: &[u8]) -> Result<Vec<u8>, String> {
        let data = blob(plain)?;
        let mut out = CRYPT_INTEGER_BLOB::default();
        // SAFETY: `data` borrows `plain`, which outlives the call and is only
        // read; the optional pointers may be null; `out` is ours.
        let ok = unsafe {
            CryptProtectData(
                &data,
                std::ptr::null(),
                std::ptr::null(),
                std::ptr::null(),
                std::ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if ok == 0 {
            return Err(std::io::Error::last_os_error().to_string());
        }
        Ok(taken(out))
    }

    pub(super) fn open(kept: &[u8]) -> Result<Vec<u8>, String> {
        let data = blob(kept)?;
        let mut out = CRYPT_INTEGER_BLOB::default();
        // SAFETY: as in `seal`.
        let ok = unsafe {
            CryptUnprotectData(
                &data,
                std::ptr::null_mut(),
                std::ptr::null(),
                std::ptr::null(),
                std::ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if ok == 0 {
            return Err(std::io::Error::last_os_error().to_string());
        }
        Ok(taken(out))
    }

    /// In the user's own app folder; what is written is sealed for that user.
    pub(super) fn private(path: &std::path::Path) -> std::io::Result<std::fs::File> {
        std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder() -> PathBuf {
        let d = std::env::temp_dir().join(format!("hub-secret-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn the_secret_is_made_once_and_only_its_user_reads_it() {
        let d = folder();
        let db = d.join("madar.db").to_string_lossy().into_owned();
        let first = kept(&db).unwrap();
        assert_eq!(*first.to_hex(), *kept(&db).unwrap().to_hex());
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(d.join("hub.secret"))
                .unwrap()
                .permissions();
            assert_eq!(mode.mode() & 0o777, 0o600);
        }
        std::fs::remove_dir_all(d).unwrap();
    }

    #[test]
    fn a_damaged_secret_is_an_error_and_is_not_written_over() {
        let d = folder();
        let db = d.join("madar.db").to_string_lossy().into_owned();
        std::fs::write(d.join("hub.secret"), b"half").unwrap();
        assert!(kept(&db).is_err());
        assert_eq!(std::fs::read(d.join("hub.secret")).unwrap(), b"half");
        assert!(kept("").is_err(), "nowhere to keep it");
        std::fs::remove_dir_all(d).unwrap();
    }
}
