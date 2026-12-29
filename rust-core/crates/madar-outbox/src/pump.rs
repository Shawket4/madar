//! The outbox pump: the ONE adapter every outbox send goes through (owner,
//! 2026-12-19: "make sure all requests flush through the same adapter").
//!
//! **Why.** The drain used to be a single pass run by whoever asked: about
//! twenty call sites, and `send_in_background` after each action. Two things
//! left an op queued with nothing on its way to send it:
//! - An action made on the UI thread (an FRB `#[frb(sync)]` call: adding,
//!   editing or attaching a customer) has no tokio runtime, so its background
//!   send was never spawned. The till read "1 queued" and "Not synced" until a
//!   sale or a manual sync drained the queue (the owner's report).
//! - A pass that could not finish an op (a network blip, a 5xx, a 429, a
//!   dependency still queued) gave it a later `next_attempt_at`, and nothing in
//!   the core woke for that time. Only the app's 60 s timer did, and only when
//!   it happened to be armed.
//!
//! **What.** One long-lived task per core ([`run`]) owns the drain, and nothing
//! else runs a pass: `MadarCore::drain_pass` is called from here only. It wakes
//! on:
//! - an `outbox` row committed by any path, from any thread (the store's SQLite
//!   hooks, [`crate::queue::install_outbox_hooks`]);
//! - a person's action (`MadarCore::send_in_background`), from any thread;
//! - the earliest pending `next_attempt_at` coming due;
//! - the till going online (`MadarCore::set_online`);
//! - a sign-in that un-parks a 401 (`MadarCore::unpark_outbox`);
//! - a caller that waits for a pass (`MadarCore::drain_outbox`).
//!
//! After a pass that acked or dead-lettered something it goes round again at
//! once, since that can free a dependant, until a pass makes no progress. Then
//! it sleeps until the next wake. It never busy-loops: an op that waits on a
//! dependency, a dead root, offline or a parked 401 sets no timer.
//!
//! **Who may send.**
//!
//! | Wake | Runs a pass |
//! |---|---|
//! | A caller waiting for the outcome | Always, as before |
//! | A person's action | Always, as before. Offline, its one try is also the evidence that brings a till back |
//! | Anything else (a write, a timer, a flip, a sign-in, a re-pass) | Only signed in, online, not parked, not under manual scheduling |
//!
//! So an offline till makes no request beyond what it made before (its
//! connectivity checks and a person's own action), and a parked queue waits
//! for a sign-in.
//!
//! **Unchanged:** the pass itself (FIFO per till, a close behind its till's
//! writes, dependencies never cascaded dead, the backoff and dead-letter rules,
//! `conflict_acks`, the 401 park, Dawam to `/staff/*`), its single flight
//! (`drain_lock`), and the LAN mirror published after the pass that might have
//! sent the op.

use std::cell::RefCell;
use std::collections::HashSet;
use std::future::Future;
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering::SeqCst};
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use tokio::sync::{watch, Notify};

/// The longest the pump sleeps while ops are pending, whatever their
/// `next_attempt_at` says: the longest backoff. It only matters when the
/// wall clock jumps back.
const MAX_SLEEP_MS: i64 = 300_000;

/// A core's own future, boxed: a pass reaches back into the pump (it may ask
/// for a drain), and a plain `impl Future` would be a type that holds itself.
pub type Work<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

/// What the pump needs from the core it sends for.
pub trait Core: Send + Sync + Sized + 'static {
    /// What a pass that failed says to a caller who waited for it.
    type Error: Clone + Send + Sync + 'static;

    /// This core's pump.
    fn pump(&self) -> &Arc<Pump<Self::Error>>;

    /// This core, for the pump's task: it holds no core between rounds.
    fn me(&self) -> Weak<Self>;

    /// ONE pass over the outbox. Called from this module only.
    fn drain_pass(&self) -> Work<'_, Result<PassReport, Self::Error>>;

    /// Offer a queued op to the LAN peers, after the pass that might have
    /// sent it.
    fn lan_mirror_publish<'a>(&'a self, op: &'a str) -> Work<'a, ()>;

    /// May the pump send on its own (a write, a timer, a flip, a re-pass)?
    fn may_send(&self) -> bool;

    /// The earliest pending op not due at `after_ms` (`Outbox::next_attempt_after`).
    fn next_attempt_after(&self, after_ms: i64) -> Option<i64>;
}

tokio::task_local! {
    /// Set while the pump runs a pass. The pass's own outbox writes are not a
    /// wake, and a pass that asks for a drain is already one.
    static IN_PASS: ();
}

thread_local! {
    /// The ops queued inside [`Pump::queue_live`] on this thread.
    static MAKING_LIVE: RefCell<Option<Vec<String>>> = const { RefCell::new(None) };
}

/// Is this code running inside the pump's pass?
pub fn in_pass() -> bool {
    IN_PASS.try_with(|_| ()).is_ok()
}

/// What one pass did (`MadarCore::drain_pass`).
#[derive(Debug, Clone, Copy, Default)]
pub struct PassReport {
    /// The clock when the pass took its list of due ops.
    pub due_at: i64,
    /// Ops the server took.
    pub acked: u32,
    /// Ops dead-lettered (refused, or out of retries).
    pub dead: u32,
    /// It stopped early: the network, a pacing server, a 401, no credential.
    pub stopped: bool,
}

impl PassReport {
    fn progressed(&self) -> bool {
        self.acked + self.dead > 0
    }
}

/// What a waiting caller reads once a pass is over.
#[derive(Clone)]
struct Served<E> {
    /// The highest request ticket a finished pass covered.
    ticket: u64,
    /// That pass's error.
    error: Option<E>,
    /// The task is gone (its runtime shut down): a caller drains in place.
    gone: bool,
}

impl<E> Default for Served<E> {
    fn default() -> Self {
        Served {
            ticket: 0,
            error: None,
            gone: false,
        }
    }
}

/// The pump's state, kept on the core and shared with its task.
pub struct Pump<E> {
    /// The one wake: the store's hooks and every request ring it.
    wake: Arc<Notify>,
    /// Tickets handed to callers that wait for a pass.
    asked: AtomicU64,
    served: watch::Sender<Served<E>>,
    /// A person's action asked for a pass (it runs whatever the gate says).
    nudged: AtomicBool,
    /// The task is alive.
    running: AtomicBool,
    /// The core is gone: the task stops.
    closed: AtomicBool,
    /// Ops to offer the LAN peers once the pass that might send them is over
    /// (`MadarCore::lan_mirror_publish` offers only what is still queued).
    lan: Mutex<Vec<String>>,
    /// Dawam punches a person is waiting on (`dawam_refusal` says their
    /// refusal on that person's screen, in the server's words).
    live: Arc<Mutex<HashSet<String>>>,
    pub clock: Clock,
    /// Passes run (the tests).
    passes: AtomicU64,
    /// A test holds the pump's own wakes (`hold_pump*`): only a waiting caller
    /// and a person's action run a pass. Nothing else (nudges, polls) changes.
    #[cfg(any(test, feature = "testing"))]
    held: AtomicBool,
}

impl<E> Pump<E> {
    /// The pump of a core whose store rings `wake`.
    pub fn new(wake: Arc<Notify>) -> Arc<Pump<E>> {
        Arc::new(Pump {
            wake,
            asked: AtomicU64::new(0),
            served: watch::Sender::new(Served::default()),
            nudged: AtomicBool::new(false),
            running: AtomicBool::new(false),
            closed: AtomicBool::new(false),
            lan: Mutex::new(Vec::new()),
            live: Arc::default(),
            clock: Clock::default(),
            passes: AtomicU64::new(0),
            #[cfg(any(test, feature = "testing"))]
            held: AtomicBool::new(false),
        })
    }

    /// The core is being dropped: stop the task.
    pub fn close(&self) {
        self.closed.store(true, SeqCst);
        self.wake.notify_one();
    }

    /// A test holds the pump's own wakes.
    pub fn held(&self) -> bool {
        #[cfg(any(test, feature = "testing"))]
        let held = self.held.load(SeqCst);
        #[cfg(not(any(test, feature = "testing")))]
        let held = false;
        held
    }

    /// Is this queued Dawam op the punch a person is waiting on?
    pub fn is_live(&self, id: &str) -> bool {
        self.live
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .contains(id)
    }
}

/// Marks the task dead when it ends, however it ends (a runtime that shuts
/// down drops it without a word).
struct Alive<E>(Arc<Pump<E>>);

impl<E> Drop for Alive<E> {
    fn drop(&mut self) {
        self.0.running.store(false, SeqCst);
        self.0.served.send_modify(|s| s.gone = true);
    }
}

/// The ops [`Pump::queue_live`] marked live; unmarked when dropped.
pub struct LiveGuard {
    live: Arc<Mutex<HashSet<String>>>,
    ids: Vec<String>,
}

impl Drop for LiveGuard {
    fn drop(&mut self) {
        let mut live = self.live.lock().unwrap_or_else(|e| e.into_inner());
        for id in &self.ids {
            live.remove(id);
        }
    }
}

/// The pump's clock: the wall clock `next_attempt_at` is written in. The tests
/// put a hand-moved clock in its place, so a 15 s retry takes no 15 s.
#[derive(Default)]
pub struct Clock {
    #[cfg(any(test, feature = "testing"))]
    manual: Mutex<Option<Arc<ManualClock>>>,
}

impl Clock {
    /// Now, in the milliseconds `next_attempt_at` is written in.
    pub fn now_ms(&self) -> i64 {
        #[cfg(any(test, feature = "testing"))]
        if let Some(c) = self.manual() {
            return c.now_ms();
        }
        crate::now_ms()
    }

    async fn sleep_until(&self, at_ms: i64) {
        #[cfg(any(test, feature = "testing"))]
        if let Some(c) = self.manual() {
            return c.sleep_until(at_ms).await;
        }
        let wait = (at_ms - self.now_ms()).clamp(0, MAX_SLEEP_MS) as u64;
        tokio::time::sleep(Duration::from_millis(wait)).await;
    }

    #[cfg(any(test, feature = "testing"))]
    fn manual(&self) -> Option<Arc<ManualClock>> {
        self.manual
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }
}

/// A clock the test moves by hand.
#[cfg(any(test, feature = "testing"))]
pub struct ManualClock {
    now: watch::Sender<i64>,
}

#[cfg(any(test, feature = "testing"))]
impl ManualClock {
    pub fn now_ms(&self) -> i64 {
        *self.now.borrow()
    }

    /// Move the clock on; a pump waiting for that time wakes.
    pub fn advance(&self, ms: i64) {
        self.now.send_modify(|t| *t += ms);
    }

    async fn sleep_until(&self, at_ms: i64) {
        let mut rx = self.now.subscribe();
        let _ = rx.wait_for(|t| *t >= at_ms).await;
    }
}

/// The pump's task: sleep until a wake or the next op coming due, then run a
/// round. It holds the core only while a round runs.
async fn run<C: Core>(core: Weak<C>, pump: Arc<Pump<C::Error>>) {
    // A round first: a pump (re)started with work already due.
    let mut due = match core.upgrade() {
        Some(core) => round(&*core, &pump).await,
        None => return,
    };
    loop {
        match due {
            Some(at) => {
                tokio::select! {
                    _ = pump.wake.notified() => {}
                    _ = pump.clock.sleep_until(at) => {}
                }
            }
            None => pump.wake.notified().await,
        }
        if pump.closed.load(SeqCst) {
            return;
        }
        let Some(core) = core.upgrade() else { return };
        due = round(&*core, &pump).await;
    }
}

/// Start the pump if it is not running and a tokio runtime is at hand.
/// Cheap; called by every wake. `false` when it cannot run (no runtime
/// here, or the core is closing): a wake from a thread without a runtime
/// (the UI thread) is still kept by the notify for when it starts.
pub fn ensure<C: Core>(core: &C) -> bool {
    let pump = core.pump();
    if pump.closed.load(SeqCst) {
        return false;
    }
    if pump.running.load(SeqCst) {
        return true;
    }
    let Ok(rt) = tokio::runtime::Handle::try_current() else {
        return false;
    };
    if pump.running.swap(true, SeqCst) {
        return true;
    }
    pump.served.send_modify(|s| s.gone = false);
    let alive = Alive(pump.clone());
    let (me, task_pump) = (core.me(), pump.clone());
    rt.spawn(async move {
        let _alive = alive;
        run(me, task_pump).await;
    });
    true
}

/// Wake the pump: it runs a pass if the gate is open ([`Core::may_send`]).
/// From any thread.
pub fn wake<C: Core>(core: &C) {
    core.pump().wake.notify_one();
    ensure(core);
}

/// A person's action: a pass whatever the gate says, `lan_ops` offered to the
/// LAN peers after it.
pub fn nudge<C: Core>(core: &C, lan_ops: Vec<String>) {
    let pump = core.pump();
    if !lan_ops.is_empty() {
        pump.lan
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .extend(lan_ops);
    }
    pump.nudged.store(true, SeqCst);
    wake(core);
}

/// Ask the pump for a pass and wait for it: a pass that STARTS after this
/// call, so it sees whatever the caller just queued. It runs whatever the
/// gate says (someone asked). A caller that must not wait bounds it
/// (`send_soon`'s `K_SEND_SOON_WAIT`); the pass itself carries on.
///
/// Never drains here: only when the pump cannot run at all (its runtime is
/// gone) does the caller run the pass in its place, under the same single
/// flight. Inside the pump's own pass it returns at once: that pass is the
/// drain asked for.
pub async fn drain<C: Core>(core: &C) -> Result<(), C::Error> {
    if in_pass() {
        return Ok(());
    }
    let pump = core.pump().clone();
    if ensure(core) {
        let mut rx = pump.served.subscribe();
        let ticket = pump.asked.fetch_add(1, SeqCst) + 1;
        pump.wake.notify_one();
        loop {
            {
                let s = rx.borrow_and_update();
                if s.ticket >= ticket {
                    return s.error.clone().map_or(Ok(()), Err);
                }
                if s.gone {
                    break;
                }
            }
            if rx.changed().await.is_err() {
                break;
            }
        }
    }
    core.drain_pass().await.map(|_| ())
}

/// One round: passes until one makes no progress (an ack or a dead op can
/// free a dependant), the LAN offers, the waiting callers answered. Returns
/// when to look again: the earliest pending op not yet due, or `None` to
/// wait for a wake (nothing pending on a clock, or the gate is shut).
async fn round<C: Core>(core: &C, pump: &Pump<C::Error>) -> Option<i64> {
    loop {
        let serving = pump.asked.load(SeqCst);
        let waiting = serving > pump.served.borrow().ticket;
        let nudged = pump.nudged.swap(false, SeqCst);
        let lan = std::mem::take(&mut *pump.lan.lock().unwrap_or_else(|e| e.into_inner()));
        let outcome = if waiting || nudged || core.may_send() {
            pump.passes.fetch_add(1, SeqCst);
            Some(IN_PASS.scope((), core.drain_pass()).await)
        } else {
            None
        };
        for op in lan {
            core.lan_mirror_publish(&op).await;
        }
        let error = match &outcome {
            Some(Err(e)) => Some(e.clone()),
            _ => None,
        };
        pump.served.send_modify(|s| {
            s.ticket = s.ticket.max(serving);
            s.error = error;
        });
        let report = outcome.and_then(Result::ok);
        if !core.may_send() {
            return None;
        }
        if report.is_some_and(|r| r.progressed() && !r.stopped) {
            continue;
        }
        let now = pump.clock.now_ms();
        let after = report.map_or(now, |r| r.due_at);
        let next = core.next_attempt_after(after)?;
        return Some(next.min(now + MAX_SLEEP_MS));
    }
}

impl<E> Pump<E> {
    /// Run `f`, which queues the punch a person is waiting on, with every op it
    /// queues marked live: registered BEFORE its row is written, so even the
    /// pass that write wakes says the refusal on the person's screen. Live
    /// until the guard drops (it replaces a task-local the drain read, which a
    /// pass running in the pump's task could not see).
    pub fn queue_live<T>(&self, f: impl FnOnce() -> T) -> (T, LiveGuard) {
        MAKING_LIVE.with(|m| *m.borrow_mut() = Some(Vec::new()));
        let out = f();
        let ids = MAKING_LIVE
            .with(|m| m.borrow_mut().take())
            .unwrap_or_default();
        (
            out,
            LiveGuard {
                live: self.live.clone(),
                ids,
            },
        )
    }

    /// Called by the queueing code right before an op's row is written: inside
    /// [`Self::queue_live`], the op is live.
    pub fn note_if_live(&self, id: &str) {
        let marked = MAKING_LIVE.with(|m| match m.borrow_mut().as_mut() {
            Some(ids) => {
                ids.push(id.to_string());
                true
            }
            None => false,
        });
        if marked {
            self.live
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(id.to_string());
        }
    }
}

#[cfg(any(test, feature = "testing"))]
impl<E> Pump<E> {
    /// Put a hand-moved clock in place of the wall clock, starting at it.
    pub fn use_manual_clock(&self) -> Arc<ManualClock> {
        let clock = Arc::new(ManualClock {
            now: watch::Sender::new(crate::now_ms()),
        });
        *self.clock.manual.lock().unwrap_or_else(|e| e.into_inner()) = Some(clock.clone());
        clock
    }

    /// Hold the pump's own wakes (or let them go); answers how it was.
    pub fn hold(&self, held: bool) -> bool {
        self.held.swap(held, SeqCst)
    }

    /// Passes the pump has run.
    pub fn passes(&self) -> u64 {
        self.passes.load(SeqCst)
    }

    /// The pump's task is alive.
    pub fn running(&self) -> bool {
        self.running.load(SeqCst)
    }
}
