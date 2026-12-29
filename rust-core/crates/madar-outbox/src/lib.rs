//! The outbox and the pump that empties it: everything a device sends to the
//! server is a row here first, and one task sends the rows.
//!
//! - [`queue`]: the `outbox` table, what waits for what, and how a row ends.
//! - [`pump`]: the one task that sends (who may send, when it looks again).
//!
//! What an op means and how it is sent stays in the core
//! (`MadarCore::drain_pass`), behind [`pump::Core`]. So does the store: this
//! crate borrows its connection through [`queue::Db`].

pub mod pump;
pub mod queue;

pub use queue::{NewOutboxOp, Outbox, OutboxItem};

use madar_time::ext::*;

pub(crate) fn now_iso() -> String {
    madar_time::OffsetDateTime::now_utc().rfc3339()
}

/// Epoch milliseconds — the unit of `next_attempt_at` / `synced_at` (matches the
/// Flutter outbox so backoff/retention windows are identical).
pub(crate) fn now_ms() -> i64 {
    madar_time::OffsetDateTime::now_utc().unix_millis()
}

/// Milliseconds since the device booted, counting deep sleep: `CLOCK_BOOTTIME`
/// on Android and Linux, `CLOCK_MONOTONIC` on Apple (which keeps counting
/// asleep), `GetTickCount64` on Windows (below). A queued punch is dated by it
/// (CL-11) and only goes live when it says moments ago (STAFF-7), so it must
/// be the machine's clock on every platform the core ships for: a process
/// clock makes every restart of the app read as a reboot, and each punch
/// queued before it lose its elapsed time and go unverified.
#[cfg(not(windows))]
pub fn boot_ms() -> i64 {
    #[cfg(any(target_os = "linux", target_os = "android"))]
    const CLOCK: libc::clockid_t = libc::CLOCK_BOOTTIME;
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    const CLOCK: libc::clockid_t = libc::CLOCK_MONOTONIC;
    #[cfg(any(
        target_os = "linux",
        target_os = "android",
        target_os = "macos",
        target_os = "ios"
    ))]
    {
        let mut ts = libc::timespec {
            tv_sec: 0,
            tv_nsec: 0,
        };
        // SAFETY: `ts` is a valid out-pointer for the duration of the call.
        if unsafe { libc::clock_gettime(CLOCK, &mut ts) } == 0 {
            // 32-bit Android has a 32-bit `time_t`.
            #[allow(clippy::unnecessary_cast)]
            return ts.tv_sec as i64 * 1000 + ts.tv_nsec as i64 / 1_000_000;
        }
    }
    // Any other target (none ships today): process uptime, so a restart
    // reads as a reboot and a punch from an earlier run goes stamped.
    static START: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
    START
        .get_or_init(std::time::Instant::now)
        .elapsed()
        .as_millis() as i64
}

/// Windows (the desktop till and the host tests): `GetTickCount64`, the
/// milliseconds since the system started, sleep and hibernation included,
/// like the phones' boot clocks. It used to be the process's uptime: every
/// restart of the app read as a reboot, and the host tests, which forge a
/// punch queued at boot time 0, saw it go live in the run's first 30 s.
#[cfg(windows)]
pub fn boot_ms() -> i64 {
    #[link(name = "kernel32")]
    extern "system" {
        fn GetTickCount64() -> u64;
    }
    // SAFETY: takes no arguments and touches no memory of ours; it cannot fail.
    unsafe { GetTickCount64() as i64 }
}
