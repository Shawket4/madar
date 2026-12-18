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
//
// The device's wall clock is the staff's to change, so it never counts the
// wait down (review round 1, S1). Time passes by the process's MONOTONIC
// clock; the wall clock may only slow that (a wall clock set back stalls the
// wait), never speed it up or reset the run. A restart cannot be measured, so
// the wait still owed carries over whole. Nothing owed is ever above the
// server's longest step plus its margin (330 s), and the server's own wait
// (a 429 on an online PIN) feeds the same run, grow-only.

/// The run, JSON: misses, the wait still owed and the quiet time since the
/// last miss, as of where the clocks stood when it was written.
const K_OFFLINE_PIN_RUN: &str = "auth:offline_pin_run";
const FREE_ATTEMPTS: i64 = 4;
const DECAY_SECONDS: i64 = 15 * 60;
/// The server's longest step (300 s) plus a margin: the PIN pad's ceiling.
pub(crate) const CEILING_SECONDS: i64 = 330;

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

/// Where the clocks stand: the wall clock, and the monotonic clock of THIS
/// process (`epoch` names the process, so a reading from before a restart is
/// never compared with one after it).
#[derive(Clone, Debug)]
pub(crate) struct Clocks {
    pub wall: i64,
    pub epoch: String,
    pub mono: i64,
}

impl Clocks {
    fn now() -> Self {
        use std::sync::OnceLock;
        use std::time::Instant;
        static START: OnceLock<(Instant, String)> = OnceLock::new();
        let (start, epoch) =
            START.get_or_init(|| (Instant::now(), uuid::Uuid::new_v4().to_string()));
        Clocks {
            wall: madar_time::OffsetDateTime::now_utc().unix_timestamp(),
            epoch: epoch.clone(),
            mono: i64::try_from(start.elapsed().as_secs()).unwrap_or(i64::MAX),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
struct Run {
    misses: i64,
    owed: i64,
    quiet: i64,
    wall: i64,
    epoch: String,
    mono: i64,
}

impl Run {
    fn load(store: &Store) -> Run {
        store
            .kv_get(K_OFFLINE_PIN_RUN)
            .ok()
            .flatten()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default()
    }

    fn save(&self, store: &Store) {
        if let Ok(s) = serde_json::to_string(self) {
            let _ = store.kv_put(K_OFFLINE_PIN_RUN, &s);
        }
    }

    /// The run as it stands at `now`: the time that passed is the monotonic
    /// clock's, slowed (never sped up) by the wall clock's, and none at all
    /// across a restart.
    fn at(mut self, now: &Clocks) -> Run {
        let passed = if self.epoch == now.epoch {
            (now.mono - self.mono)
                .max(0)
                .min((now.wall - self.wall).max(0))
        } else {
            0
        };
        self.owed = (self.owed - passed).clamp(0, CEILING_SECONDS);
        self.quiet = self.quiet.saturating_add(passed);
        if self.quiet >= DECAY_SECONDS {
            self.misses = 0;
            self.owed = 0;
        }
        self.wall = now.wall;
        self.epoch = now.epoch.clone();
        self.mono = now.mono;
        self
    }
}

/// Refused with the wait still owed, the same refusal the server's wait is,
/// so the PIN pad counts it down the same way.
pub(crate) fn gate(store: &Store) -> CoreResult<()> {
    gate_at(store, &Clocks::now())
}

fn gate_at(store: &Store, now: &Clocks) -> CoreResult<()> {
    let run = Run::load(store).at(now);
    run.save(store);
    if run.owed > 0 {
        return Err(CoreError::Server {
            status: 429,
            code: crate::net::PIN_THROTTLED.into(),
            detail: run.owed.to_string(),
        });
    }
    Ok(())
}

/// One more wrong PIN on this device, checked offline.
pub(crate) fn missed(store: &Store) {
    missed_at(store, &Clocks::now());
}

fn missed_at(store: &Store, now: &Clocks) {
    let mut run = Run::load(store).at(now);
    run.misses += 1;
    run.quiet = 0;
    run.owed = run.owed.max(delay_after(run.misses)).min(CEILING_SECONDS);
    run.save(store);
}

/// The server asked for a wait (a 429 on an online PIN): this device owes at
/// least that much too, offline included. Grow-only, capped.
pub(crate) fn server_wait(store: &Store, seconds: i64) {
    let mut run = Run::load(store).at(&Clocks::now());
    run.owed = run.owed.max(seconds.clamp(0, CEILING_SECONDS));
    run.save(store);
}

/// Seconds before this device may try a PIN again, for the PIN pad's countdown.
pub(crate) fn wait_left(store: &Store) -> u32 {
    u32::try_from(Run::load(store).at(&Clocks::now()).owed).unwrap_or(0)
}

/// A right PIN: the run is over.
pub(crate) fn cleared(store: &Store) {
    let _ = store.kv_delete(K_OFFLINE_PIN_RUN);
}

/// Is this refusal of a PIN checked on the device a WRONG PIN (one that
/// counts)? Only "not recognised" and "no such name" are (N2): no list on the
/// device, a person who never signed in online here, or a PIN two people share
/// says nothing about a guess.
pub(crate) fn is_miss(e: &CoreError) -> bool {
    matches!(e, CoreError::Unauthenticated { detail }
        if detail == crate::session::PIN_NOT_RECOGNIZED
            || detail.starts_with(crate::session::NO_SUCH_NAME))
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

    fn clocks(wall: i64, mono: i64) -> Clocks {
        Clocks {
            wall,
            epoch: "p1".into(),
            mono,
        }
    }

    fn owed(store: &Store, now: &Clocks) -> i64 {
        match gate_at(store, now) {
            Ok(()) => 0,
            Err(e) => crate::net::pin_throttle_seconds(&e).unwrap(),
        }
    }

    #[test]
    fn misses_build_a_wait_the_gate_enforces_and_a_right_pin_ends_the_run() {
        let store = Store::open("").unwrap();
        let t = clocks(1_000, 10);
        for _ in 0..4 {
            missed_at(&store, &t);
            assert_eq!(owed(&store, &t), 0, "four misses are free");
        }
        missed_at(&store, &t);
        assert_eq!(owed(&store, &t), 5);
        assert_eq!(owed(&store, &clocks(1_003, 13)), 2, "it counts down");
        assert_eq!(owed(&store, &clocks(1_005, 15)), 0);
        cleared(&store);
        assert!(store.kv_get(K_OFFLINE_PIN_RUN).unwrap().is_none());
    }

    #[test]
    fn a_clock_set_back_neither_locks_the_till_out_nor_ends_the_wait() {
        let store = Store::open("").unwrap();
        // The reviewer's lock-out: the misses happen while the wall clock is
        // a day ahead; then it is put right.
        let ahead = 86_400 * 2;
        for _ in 0..5 {
            missed_at(&store, &clocks(ahead, 10));
        }
        assert_eq!(owed(&store, &clocks(ahead, 10)), 5);
        // Put right: the wall clock went back a day. No day-long wait, and
        // the wall clock going back does not count as time passed either.
        assert_eq!(owed(&store, &clocks(86_400, 11)), 5, "stalled, not reset");
        assert_eq!(
            owed(&store, &clocks(86_405, 16)),
            0,
            "then it counts down by the steady clock"
        );
    }

    #[test]
    fn a_clock_set_forward_neither_ends_the_wait_nor_resets_the_count() {
        let store = Store::open("").unwrap();
        let t = clocks(1_000, 10);
        for _ in 0..4 {
            missed_at(&store, &t);
        }
        // The reviewer's bypass: 16 minutes on the wall clock, one second
        // really. The run is not forgotten: the next miss is the fifth.
        let later = clocks(1_000 + 16 * 60, 11);
        missed_at(&store, &later);
        assert_eq!(owed(&store, &later), 5);
        // And a wait is not skipped by jumping the wall clock either.
        assert_eq!(owed(&store, &clocks(1_000 + 60 * 60, 12)), 4);
    }

    #[test]
    fn a_restart_carries_the_wait_whole() {
        let store = Store::open("").unwrap();
        for _ in 0..6 {
            missed_at(&store, &clocks(1_000, 10));
        }
        assert_eq!(owed(&store, &clocks(1_000, 10)), 15);
        // A new process: its steady clock starts again, and the time the app
        // was closed cannot be measured, so nothing is taken off.
        let after = Clocks {
            wall: 5_000,
            epoch: "p2".into(),
            mono: 0,
        };
        assert_eq!(owed(&store, &after), 15);
        let on = Clocks {
            wall: 5_015,
            epoch: "p2".into(),
            mono: 15,
        };
        assert_eq!(owed(&store, &on), 0);
    }

    #[test]
    fn quiet_time_on_both_clocks_forgets_the_run() {
        let store = Store::open("").unwrap();
        for _ in 0..4 {
            missed_at(&store, &clocks(1_000, 10));
        }
        let quiet = clocks(1_000 + DECAY_SECONDS, 10 + DECAY_SECONDS);
        missed_at(&store, &quiet);
        assert_eq!(owed(&store, &quiet), 0, "a new run: its first miss is free");
    }

    #[test]
    fn no_wait_is_ever_above_the_ceiling() {
        let store = Store::open("").unwrap();
        for _ in 0..40 {
            missed_at(&store, &clocks(1_000, 10));
        }
        assert_eq!(owed(&store, &clocks(1_000, 10)), 300);
        store
            .kv_put(
                K_OFFLINE_PIN_RUN,
                r#"{"misses":9,"owed":99999,"quiet":0,"wall":1000,"epoch":"p1","mono":10}"#,
            )
            .unwrap();
        assert_eq!(owed(&store, &clocks(1_000, 10)), CEILING_SECONDS);
    }

    #[test]
    fn only_a_wrong_pin_or_an_unknown_name_counts() {
        let e = |d: &str| CoreError::Unauthenticated { detail: d.into() };
        assert!(is_miss(&e(crate::session::PIN_NOT_RECOGNIZED)));
        assert!(is_miss(&e(&format!(
            "{} “Sara” on this device.",
            crate::session::NO_SUCH_NAME
        ))));
        assert!(!is_miss(&e(crate::session::PIN_NOT_UNIQUE_OFFLINE)));
        assert!(!is_miss(&e(
            "no offline bundle cached — sign in online once first"
        )));
        assert!(!is_miss(&CoreError::Server {
            status: 500,
            code: String::new(),
            detail: String::new()
        }));
    }
}
