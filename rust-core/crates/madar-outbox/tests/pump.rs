//! The pump against a core that only counts: who may send, when it looks
//! again, and that nothing is sent beside it. The core's `pump_tests.rs` runs
//! the same pump against a stub server.
#![cfg(feature = "testing")]

use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering::SeqCst};
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use madar_outbox::pump::{self, in_pass, PassReport, Pump};
use tokio::sync::Notify;

struct Till {
    me: Weak<Till>,
    pump: Arc<Pump<String>>,
    /// Signed in, online and not parked.
    open: AtomicBool,
    /// When the next op comes due (0: none).
    due: AtomicI64,
    /// What the next passes do; past the end, nothing.
    script: Mutex<VecDeque<Result<PassReport, String>>>,
    log: Mutex<Vec<String>>,
}

impl pump::Core for Till {
    type Error = String;
    fn pump(&self) -> &Arc<Pump<String>> {
        &self.pump
    }
    fn me(&self) -> Weak<Self> {
        self.me.clone()
    }
    fn drain_pass(&self) -> pump::Work<'_, Result<PassReport, String>> {
        Box::pin(self.pass())
    }
    fn lan_mirror_publish<'a>(&'a self, op: &'a str) -> pump::Work<'a, ()> {
        Box::pin(async move { self.say(&format!("lan {op}")) })
    }
    fn may_send(&self) -> bool {
        self.open.load(SeqCst) && !self.pump.held()
    }
    fn next_attempt_after(&self, after_ms: i64) -> Option<i64> {
        Some(self.due.load(SeqCst)).filter(|d| *d > after_ms)
    }
}

impl Till {
    async fn pass(&self) -> Result<PassReport, String> {
        self.say(if in_pass() { "pass" } else { "in place" });
        // A pass that asks for a drain is already one.
        if in_pass() {
            assert_eq!(pump::drain(self).await, Ok(()));
        }
        let due_at = self.pump.clock.now_ms();
        let next = self.script.lock().unwrap().pop_front();
        next.unwrap_or(Ok(PassReport::default()))
            .map(|r| PassReport { due_at, ..r })
    }
    fn new(open: bool) -> Arc<Till> {
        Arc::new_cyclic(|me| Till {
            me: me.clone(),
            pump: Pump::new(Arc::new(Notify::new())),
            open: AtomicBool::new(open),
            due: AtomicI64::new(0),
            script: Mutex::default(),
            log: Mutex::default(),
        })
    }
    fn say(&self, what: &str) {
        self.log.lock().unwrap().push(what.into());
    }
    fn log(&self) -> Vec<String> {
        std::mem::take(&mut *self.log.lock().unwrap())
    }
    fn next(&self, pass: Result<PassReport, String>) {
        self.script.lock().unwrap().push_back(pass);
    }
}

impl Drop for Till {
    fn drop(&mut self) {
        self.pump.close();
    }
}

async fn settle() {
    for _ in 0..50 {
        tokio::task::yield_now().await;
    }
}

fn acked(n: u32) -> PassReport {
    PassReport {
        acked: n,
        ..Default::default()
    }
}

#[tokio::test]
async fn offline_only_a_person_or_a_waiting_caller_gets_a_pass() {
    let t = Till::new(false);
    pump::wake(&*t);
    settle().await;
    assert!(t.log().is_empty(), "a write or a timer sends nothing");
    pump::nudge(&*t, vec!["op1".into()]);
    settle().await;
    assert_eq!(t.log(), ["pass", "lan op1"], "one try, then the peers");
    pump::drain(&*t).await.unwrap();
    assert_eq!(t.log(), ["pass"]);
}

#[tokio::test]
async fn a_waiting_caller_hears_its_own_pass_fail() {
    let t = Till::new(true);
    pump::drain(&*t).await.unwrap();
    t.next(Err("no network".into()));
    assert_eq!(pump::drain(&*t).await, Err("no network".to_string()));
    assert_eq!(pump::drain(&*t).await, Ok(()));
}

#[tokio::test]
async fn it_goes_round_again_only_while_something_lands() {
    let t = Till::new(true);
    pump::drain(&*t).await.unwrap(); // started
    t.log();
    t.next(Ok(acked(2)));
    t.next(Ok(PassReport {
        dead: 1,
        ..Default::default()
    }));
    pump::wake(&*t);
    settle().await;
    assert_eq!(t.log(), ["pass"; 3]);
    t.next(Ok(PassReport {
        stopped: true,
        ..acked(1)
    }));
    pump::wake(&*t);
    settle().await;
    assert_eq!(
        t.log(),
        ["pass"],
        "a pass that stopped early is not repeated"
    );
}

#[tokio::test]
async fn it_looks_again_when_the_next_op_comes_due_and_not_before() {
    let t = Till::new(true);
    let clock = t.pump.use_manual_clock();
    let now = clock.now_ms();
    t.due.store(now + 15_000, SeqCst);
    pump::wake(&*t);
    settle().await;
    t.log();
    clock.advance(14_999);
    settle().await;
    assert!(t.log().is_empty());
    clock.advance(1);
    settle().await;
    assert_eq!(t.log(), ["pass"]);
    clock.advance(600_000);
    settle().await;
    assert!(t.log().is_empty(), "nothing due: no timer");
}

/// A wake from the UI thread (no runtime there) is kept for the pump.
#[test]
fn a_wake_without_a_runtime_is_kept() {
    let t = Till::new(false);
    let ui = t.clone();
    std::thread::spawn(move || pump::nudge(&*ui, vec![]))
        .join()
        .unwrap();
    assert!(!t.pump.running());
    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    rt.block_on(async {
        pump::wake(&*t);
        settle().await;
    });
    assert_eq!(t.log(), ["pass"]);
    // Its runtime gone, the pump is started afresh on the next one.
    drop(rt);
    assert!(!t.pump.running());
    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    rt.block_on(pump::drain(&*t)).unwrap();
    assert_eq!(t.log(), ["pass"]);
}

#[tokio::test]
async fn a_closing_core_runs_the_pass_in_place() {
    let t = Till::new(true);
    pump::drain(&*t).await.unwrap();
    t.pump.close();
    settle().await;
    assert!(!t.pump.running());
    t.log();
    pump::drain(&*t).await.unwrap();
    assert_eq!(t.log(), ["in place"]);
}

#[tokio::test]
async fn the_task_keeps_no_core_alive() {
    let t = Till::new(true);
    pump::drain(&*t).await.unwrap();
    let me = t.me.clone();
    let pump = t.pump.clone();
    drop(t);
    assert!(me.upgrade().is_none());
    tokio::time::sleep(Duration::from_millis(5)).await;
    assert!(!pump.running());
}

#[test]
fn an_op_is_live_while_its_person_waits() {
    let t = Till::new(true);
    t.pump.note_if_live("before");
    let ((), guard) = t.pump.queue_live(|| t.pump.note_if_live("punch"));
    assert!(t.pump.is_live("punch") && !t.pump.is_live("before"));
    drop(guard);
    assert!(!t.pump.is_live("punch"));
}
