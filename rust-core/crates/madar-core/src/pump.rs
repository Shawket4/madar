//! The core's side of the outbox pump: the ONE adapter every outbox send goes
//! through (owner, 2026-12-19: "make sure all requests flush through the same
//! adapter"). Why it is built the way it is, what wakes it and who may send:
//! `madar_outbox::pump`, which owns the task. Here is what it asks of the core,
//! and the core's own names for asking the pump.
//!
//! Nothing but the pump runs a pass: `MadarCore::drain_pass` is called from
//! this file only, for it.

use std::sync::atomic::Ordering::SeqCst;
use std::sync::{Arc, Weak};

use madar_outbox::pump;
pub(crate) use madar_outbox::pump::{in_pass, LiveGuard, PassReport};

use crate::error::CoreError;
use crate::MadarCore;

pub(crate) type Pump = pump::Pump<CoreError>;

impl pump::Core for MadarCore {
    type Error = CoreError;

    fn pump(&self) -> &Arc<Pump> {
        &self.pump
    }

    fn me(&self) -> Weak<Self> {
        self.me.clone()
    }

    fn drain_pass(&self) -> pump::Work<'_, Result<PassReport, CoreError>> {
        Box::pin(MadarCore::drain_pass(self))
    }

    fn lan_mirror_publish<'a>(&'a self, op: &'a str) -> pump::Work<'a, ()> {
        Box::pin(MadarCore::lan_mirror_publish(self, op))
    }

    fn may_send(&self) -> bool {
        self.pump_may_send()
    }

    fn next_attempt_after(&self, after_ms: i64) -> Option<i64> {
        self.store.next_attempt_after(after_ms).ok().flatten()
    }
}

impl MadarCore {
    /// Start the pump if it is not running and a tokio runtime is at hand.
    /// Cheap; called by every wake. `false` when it cannot run (no runtime
    /// here, or the core is closing): a wake from a thread without a runtime
    /// (the UI thread) is still kept by the notify for when it starts.
    pub(crate) fn ensure_pump(&self) -> bool {
        pump::ensure(self)
    }

    /// Wake the pump: it runs a pass if the gate is open
    /// ([`Self::pump_may_send`]). From any thread.
    pub(crate) fn wake_pump(&self) {
        pump::wake(self);
    }

    /// A 401-parked queue resumes: a sign-in, or proof the token is good.
    pub(crate) fn unpark_outbox(&self) {
        self.auth_paused
            .store(false, std::sync::atomic::Ordering::Relaxed);
        self.wake_pump();
    }

    /// Send what a person just did WITHOUT making them wait for it. The action
    /// is already committed locally with its outbox row, so the screen can close
    /// now; the pump sends it, and offers `lan_ops` to the LAN peers after that
    /// pass. Works from any thread: an FRB `#[frb(sync)]` call on the UI thread
    /// has no runtime to spawn on, and its send used to be lost (owner,
    /// 2026-12-19). Like before, this pass runs offline too: it is the one try
    /// a person's action makes.
    pub(crate) fn send_in_background(&self, lan_ops: Vec<String>) {
        self.hub_follow();
        pump::nudge(self, lan_ops);
    }

    /// Ask the pump for a pass that starts after this call, and wait for it
    /// ([`pump::drain`]). It runs whatever the gate says (someone asked). A
    /// caller that must not wait bounds it (`send_soon`'s `K_SEND_SOON_WAIT`).
    pub(crate) async fn drain_outbox(&self) -> Result<(), CoreError> {
        pump::drain(self).await
    }

    /// May the pump send on its own (a write, a timer, a flip, a re-pass)?
    /// Signed in, online, not parked, not under manual scheduling. A caller
    /// waiting for a pass and a person's action do not ask.
    pub(crate) fn pump_may_send(&self) -> bool {
        use std::sync::atomic::Ordering::Relaxed;
        !self.scheduler.manual.load(SeqCst)
            && !self.pump.held()
            // The shop's work goes out whoever is signed in (`hub_send.rs`);
            // never so where the branch has no hub.
            && (self.hub_sending().wants()
                || !self.auth_paused.load(Relaxed)
                    && self
                        .session
                        .read()
                        .unwrap_or_else(|e| e.into_inner())
                        .as_ref()
                        .is_some_and(|s| s.snapshot.online))
    }

    /// Run `f`, which queues the punch a person is waiting on, with every op it
    /// queues marked live until the guard drops.
    pub(crate) fn queue_live<T>(&self, f: impl FnOnce() -> T) -> (T, LiveGuard) {
        self.pump.queue_live(f)
    }

    /// Called by the queueing code right before an op's row is written: inside
    /// [`Self::queue_live`], the op is live.
    pub(crate) fn note_if_live(&self, id: &str) {
        self.pump.note_if_live(id);
    }
}

#[cfg(test)]
pub(crate) use madar_outbox::pump::ManualClock;

#[cfg(test)]
impl MadarCore {
    /// Put a hand-moved clock in the pump's place (starting at the wall
    /// clock) and wake the pump to read it.
    pub(crate) fn pump_manual_clock(&self) -> Arc<ManualClock> {
        let clock = self.pump.use_manual_clock();
        self.wake_pump();
        clock
    }

    /// Run `f` with the pump's own wakes held: a test that
    /// fabricates history in the outbox (a row "queued earlier", then edited
    /// or marked refused) must not have it sent half-made. A waiting caller and
    /// a person's action still run a pass. For a
    /// current-thread runtime (no pass runs beside `f`); on a multi-threaded
    /// one use [`Self::hold_pump_settled`].
    pub(crate) fn hold_pump<T>(&self, f: impl FnOnce() -> T) -> T {
        let was = self.pump.hold(true);
        let out = f();
        self.pump.hold(was);
        out
    }

    /// [`Self::hold_pump`] for a test on a multi-threaded runtime: hold the
    /// pump's own wakes, then wait out a pass that passed its gate just before
    /// the hold (on another thread it could list a row `f` is still making,
    /// and send it half-made: CI, `a_refusal_waits_for_its_own_person`), run
    /// `f`, let go. The pass waited on is a drain with nothing new to send.
    pub(crate) async fn hold_pump_settled<T>(&self, f: impl FnOnce() -> T) -> T {
        let was = self.pump.hold(true);
        let _ = self.drain_outbox().await;
        let out = f();
        self.pump.hold(was);
        out
    }

    /// Hold the pump's own wakes for the rest of a test that scripts every
    /// drain itself (its sends happen only when it asks, as before the pump),
    /// settled: a pass already under way is waited out first. On a slow
    /// runner a background pass between two scripted steps sends what the
    /// test is still arranging (CI on Windows, 2026-12-19).
    pub(crate) async fn hold_pump_for_good(&self) {
        self.pump.hold(true);
        let _ = self.drain_outbox().await;
    }

    /// Passes the pump has run.
    pub(crate) fn pump_passes(&self) -> u64 {
        self.pump.passes()
    }

    /// The pump's task is alive.
    pub(crate) fn pump_running(&self) -> bool {
        self.pump.running()
    }
}
