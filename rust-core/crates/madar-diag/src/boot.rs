//! Boots that never finished, counted in a file beside the store: after three
//! in a row the diagnostic screen opens by itself, and after the first the
//! store is snapshotted (once) before the next boot touches it again.
use std::path::{Path, PathBuf};

const COUNTER: &str = "diag-boot-attempts";
const PREBOOT: &str = "diag-preboot";
/// After this many unfinished boots in a row the next launch opens the
/// diagnostic screen by itself.
pub const CRASH_LOOP: u32 = 3;

/// A boot starts: count it, and return how many boots right before it did
/// not finish. A boot after an unfinished one first keeps a snapshot of the
/// store, unless one is already kept: the first is the one from before the
/// trouble.
pub fn begin(store_dir: &Path) -> u32 {
    let counter = store_dir.join(COUNTER);
    let unfinished = std::fs::read_to_string(&counter)
        .ok()
        .and_then(|s| s.trim().parse::<u32>().ok())
        .unwrap_or(0);
    if unfinished >= 1 && preboot_dir(store_dir).is_none() {
        // Best effort: a store that cannot be copied still boots.
        let _ = crate::snapshot(store_dir, &store_dir.join(PREBOOT));
    }
    let _ = std::fs::write(&counter, unfinished.saturating_add(1).to_string());
    unfinished
}

/// The boot finished: the count and the snapshot go.
pub fn finished(store_dir: &Path) {
    let _ = std::fs::remove_file(store_dir.join(COUNTER));
    let _ = std::fs::remove_dir_all(store_dir.join(PREBOOT));
}

/// The kept pre-boot snapshot, when there is one.
pub fn preboot_dir(store_dir: &Path) -> Option<PathBuf> {
    let dir = store_dir.join(PREBOOT);
    dir.join("madar.db").is_file().then_some(dir)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unfinished_boots_count_up_and_keep_the_first_snapshot() {
        let dir = tempfile::tempdir().unwrap();
        let store = dir.path();
        std::fs::write(store.join("madar.db"), b"before").unwrap();

        assert_eq!(begin(store), 0);
        assert!(
            preboot_dir(store).is_none(),
            "a first boot is not suspicious"
        );

        // The first boot never finished and changed the store.
        std::fs::write(store.join("madar.db"), b"after one").unwrap();
        assert_eq!(begin(store), 1);
        let kept = preboot_dir(store).expect("snapshot before the second boot");
        assert_eq!(std::fs::read(kept.join("madar.db")).unwrap(), b"after one");

        std::fs::write(store.join("madar.db"), b"after two").unwrap();
        assert_eq!(begin(store), 2);
        assert_eq!(begin(store), CRASH_LOOP);
        assert_eq!(
            std::fs::read(kept.join("madar.db")).unwrap(),
            b"after one",
            "the first snapshot is kept"
        );

        finished(store);
        assert!(preboot_dir(store).is_none());
        assert_eq!(begin(store), 0);
    }

    #[test]
    fn a_garbled_counter_counts_from_zero() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join(COUNTER), "x").unwrap();
        assert_eq!(begin(dir.path()), 0);
    }
}
