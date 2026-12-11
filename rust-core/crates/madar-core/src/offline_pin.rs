//! The till's half of offline PIN checks (sweep 2026-12-11).
//!
//! **The per-device verifier (AUTH-3).** A bundle from a current server no
//! longer carries anyone's stored verifier. For each person it carries one only
//! THIS device can use (`offline_pin_v2`):
//!
//! ```text
//! raw1 = argon2id(pin, pre)                     pre: the person's parameters + salt
//! ok   = argon2id(raw1, phc.salt, secret = K_D) == phc.hash   (m=19 MiB, t=1)
//! K_D  = HMAC-SHA256(SHA-256(device credential), "madar/offline-pin/v2")
//! ```
//!
//! The server derives the same thing (MadarRust `auth::offline`); both sides
//! pin one test vector. A bundle from an older server still carries
//! `offline_pin_hash` and is checked as before.
//!
//! **The offline wrong-PIN wait (CORE-W2-4).** Going offline used to skip the
//! server's growing wait: every PIN went to the local verifiers with no count.
//! Misses on this device now count here with the server's own curve (four free,
//! then 5 s, 15 s, 45 s, 2 min, 5 min, forgotten after 15 quiet minutes) into
//! the same "wait until" the PIN pad already counts down, for an offline
//! unlock and for a manager's PIN checked offline alike. A right PIN clears it.

use hmac::{Hmac, KeyInit, Mac};
use sha2::{Digest, Sha256};

use crate::error::{CoreError, CoreResult};
use crate::store::Store;

const DEVICE_KEY_LABEL: &[u8] = b"madar/offline-pin/v2";

/// The device's key from its credential (`K_D`).
pub(crate) fn device_key(credential: &str) -> [u8; 32] {
    let hashed = Sha256::digest(credential.trim().as_bytes());
    let mut mac =
        <Hmac<Sha256> as KeyInit>::new_from_slice(&hashed).expect("HMAC takes any key length");
    mac.update(DEVICE_KEY_LABEL);
    mac.finalize().into_bytes().into()
}

/// This device's key, when it holds a credential.
pub(crate) fn this_device_key(store: &Store) -> Option<[u8; 32]> {
    store
        .kv_get(crate::K_DEVICE_CREDENTIAL)
        .ok()
        .flatten()
        .filter(|c| !c.trim().is_empty())
        .map(|c| device_key(&c))
}

/// Does `pin` open this device's verifier for a person?
pub(crate) fn verify_v2(pin: &str, pre: &str, phc: &str, key: &[u8; 32]) -> bool {
    use argon2::password_hash::{PasswordHash, PasswordHasher, PasswordVerifier};
    use argon2::{Algorithm, Argon2, Params, Version};
    let Ok(pre_hash) = PasswordHash::new(pre) else {
        return false;
    };
    let (Some(salt), Ok(params)) = (pre_hash.salt, Params::try_from(&pre_hash)) else {
        return false;
    };
    let Ok(raw1) = Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password(pin.as_bytes(), salt)
    else {
        return false;
    };
    let Some(raw1) = raw1.hash else { return false };
    let Ok(phc) = PasswordHash::new(phc) else {
        return false;
    };
    let Ok(layer2) =
        Argon2::new_with_secret(key, Algorithm::Argon2id, Version::V0x13, Params::default())
    else {
        return false;
    };
    layer2.verify_password(raw1.as_bytes(), &phc).is_ok()
}

// ── The offline wrong-PIN wait ──────────────────────────────────────────────

/// `"<misses>:<last miss, unix seconds>"`.
const K_OFFLINE_PIN_RUN: &str = "auth:offline_pin_run";
const FREE_ATTEMPTS: i64 = 4;
const DECAY_SECONDS: i64 = 15 * 60;

/// The server's curve (MadarRust `auth::pin_throttle::delay_seconds`).
pub(crate) fn delay_after(misses: i64) -> i64 {
    match misses - FREE_ATTEMPTS {
        i if i <= 0 => 0,
        1 => 5,
        2 => 15,
        3 => 45,
        4 => 120,
        _ => 300,
    }
}

fn now() -> i64 {
    madar_time::OffsetDateTime::now_utc().unix_timestamp()
}

/// Refused with the wait still owed, the same refusal the server's wait is,
/// so the PIN pad counts it down the same way.
pub(crate) fn gate(store: &Store) -> CoreResult<()> {
    let until = store
        .kv_get(crate::K_PIN_BLOCKED_UNTIL)?
        .and_then(|s| s.trim().parse::<i64>().ok());
    match until {
        Some(u) if u > now() => Err(CoreError::Server {
            status: 429,
            code: crate::net::PIN_THROTTLED.into(),
            detail: (u - now()).to_string(),
        }),
        _ => Ok(()),
    }
}

/// One more wrong PIN on this device, checked offline.
pub(crate) fn missed(store: &Store) {
    let t = now();
    let (misses, last) = store
        .kv_get(K_OFFLINE_PIN_RUN)
        .ok()
        .flatten()
        .and_then(|s| {
            let (a, b) = s.split_once(':')?;
            Some((a.parse::<i64>().ok()?, b.parse::<i64>().ok()?))
        })
        .unwrap_or((0, t));
    let misses = if t - last > DECAY_SECONDS {
        1
    } else {
        misses + 1
    };
    let _ = store.kv_put(K_OFFLINE_PIN_RUN, &format!("{misses}:{t}"));
    let wait = delay_after(misses);
    if wait > 0 {
        let _ = store.kv_put(crate::K_PIN_BLOCKED_UNTIL, &(t + wait).to_string());
    }
}

/// A right PIN: the run is over.
pub(crate) fn cleared(store: &Store) {
    let _ = store.kv_delete(K_OFFLINE_PIN_RUN);
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The vector MadarRust pins in `auth::offline` (`V2_VECTOR_PHC`): PIN
    /// `1234` under madar-shared's `TEST_PHC` salt, credential `cred-1`.
    const PRE: &str = "$argon2id$v=19$m=19456,t=2,p=1$bWFkYXItc2hhcmVkLXBpbg";
    const PHC: &str =
        "$argon2id$v=19$m=19456,t=1,p=1$djItdGVzdC1zYWx0LTE2Yg$BD+DSUKFuB3tZLNr85RMV+2r8LIUjdgznABIhJAXj6E";

    #[test]
    fn the_servers_device_verifier_opens_here_only_with_this_devices_key() {
        assert_eq!(madar_authz::pin::TEST_PIN, "1234", "the vector's PIN");
        let key = device_key("cred-1");
        assert!(verify_v2("1234", PRE, PHC, &key));
        assert!(!verify_v2("1235", PRE, PHC, &key));
        assert!(!verify_v2("1234", PRE, PHC, &device_key("cred-2")));
        assert!(!verify_v2("1234", "garbage", PHC, &key));
    }

    #[test]
    fn the_wait_is_the_servers_curve() {
        for n in 0..=4 {
            assert_eq!(delay_after(n), 0);
        }
        assert_eq!(
            [5, 6, 7, 8, 9, 50].map(delay_after),
            [5, 15, 45, 120, 300, 300]
        );
    }

    #[test]
    fn misses_build_a_wait_the_gate_enforces_and_a_right_pin_ends_the_run() {
        let store = Store::open("").unwrap();
        for _ in 0..4 {
            missed(&store);
            assert!(gate(&store).is_ok(), "four misses are free");
        }
        missed(&store);
        let e = gate(&store).unwrap_err();
        assert!(
            crate::net::pin_throttle_seconds(&e).is_some_and(|s| s > 0 && s <= 5),
            "{e:?}"
        );
        cleared(&store);
        assert!(store.kv_get(K_OFFLINE_PIN_RUN).unwrap().is_none());
    }
}
