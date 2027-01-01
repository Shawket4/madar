//! Live acts sent and not yet answered.
//!
//! Each keeps the reference it went out with until the server answers it, so
//! the same tap after a lost answer (or after the app was closed) is the same
//! act and not a second one. Every kind of act has its own kv key, and the
//! stored shape is a released one: a pay-out fix left unanswered before an
//! update is still the same fix after it.

use std::collections::HashMap;

use serde_json::json;

use crate::error::CoreResult;
use crate::store::Store;

/// Subject (what the acts are about) → the act as sent → its `client_ref`.
type Attempts = HashMap<String, HashMap<String, String>>;

fn held(store: &Store, kv: &str) -> Attempts {
    store
        .kv_get(kv)
        .ok()
        .flatten()
        .and_then(|j| serde_json::from_str(&j).ok())
        .unwrap_or_default()
}

/// The reference this act goes out with, and whether it went out before.
pub(crate) fn act_ref(
    store: &Store,
    kv: &str,
    subject: &str,
    act: &str,
) -> CoreResult<(String, bool)> {
    let mut all = held(store, kv);
    let of = all.entry(subject.to_string()).or_default();
    if let Some(r) = of.get(act) {
        return Ok((r.clone(), true));
    }
    let new = uuid::Uuid::new_v4().to_string();
    of.insert(act.to_string(), new.clone());
    store.kv_put(kv, &serde_json::to_string(&all)?)?;
    Ok((new, false))
}

/// The acts of `subject` sent and not yet answered, as they were sent.
pub(crate) fn unanswered(store: &Store, kv: &str, subject: &str) -> Vec<String> {
    let of = held(store, kv).remove(subject).unwrap_or_default();
    of.into_keys().collect()
}

/// [`act_ref`] of an act that says the whole of what should stand, so it takes
/// the place of whatever was sent before it. Only the last one is asked again
/// under its own reference: an earlier one sent again after it is news.
pub(crate) fn last_ref(store: &Store, kv: &str, subject: &str, act: &str) -> CoreResult<String> {
    let mut all = held(store, kv);
    let of = all.entry(subject.to_string()).or_default();
    if let (Some(r), 1) = (of.get(act), of.len()) {
        return Ok(r.clone());
    }
    let new = uuid::Uuid::new_v4().to_string();
    *of = HashMap::from([(act.to_string(), new.clone())]);
    store.kv_put(kv, &serde_json::to_string(&all)?)?;
    Ok(new)
}

/// It was answered: whatever is asked of this subject next is a new act.
pub(crate) fn settle(store: &Store, kv: &str, subject: &str) {
    let mut all = held(store, kv);
    if all.remove(subject).is_some() {
        let _ = store.kv_put(kv, &json!(all).to_string());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The app may be closed between a lost answer and the second try.
    #[test]
    fn an_act_keeps_its_key_across_a_restart_until_it_is_answered() {
        let dir = std::env::temp_dir().join(format!("madar-attempts-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("till.db");
        let open = || Store::open(path.to_str().unwrap()).unwrap();
        let ask = |kv: &str, subject: &str, act: &str| act_ref(&open(), kv, subject, act).unwrap();
        let (key, again) = ask("counts", "count:1", "640");
        assert!(!again);
        assert_eq!(ask("counts", "count:1", "640"), (key.clone(), true));
        // Counted again, for someone else, or another kind of act.
        for (kv, subject, act) in [
            ("counts", "count:1", "600"),
            ("counts", "count:2", "640"),
            ("fixes", "count:1", "640"),
        ] {
            assert_ne!(ask(kv, subject, act).0, key);
        }
        settle(&open(), "counts", "count:1");
        assert_ne!(ask("counts", "count:1", "640").0, key);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
