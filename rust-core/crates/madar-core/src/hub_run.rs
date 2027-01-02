//! The branch hub running on this device (phase A3): this core's store, clock,
//! links and people around `madar-hub-run`, which has every rule.
//!
//! **Where the branch has no hub, none of this exists**: nothing here is made
//! before the server's signed list says the hub is on ([`MadarCore::hub_run_sync`]),
//! and every way in starts with [`MadarCore::hub_running`], which is then empty.
//!
//! - The till's queue is still the one place a person's act is written. What
//!   is queued is followed into the shop's log in the same order
//!   ([`MadarCore::hub_follow`]).
//! - What only the main device may decide (charging a bill, a till, a void, a
//!   refund) is asked first ([`MadarCore::hub_asked`]).
//! - Money already taken under a claim is booked whatever anyone says.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};
use std::time::Duration;

use madar_authz::{
    decide, guard, needs_a_manager, Cap, Decision, EffectiveSet, LimitKey, Request, RoleKind,
};
use madar_hub::charging::{Charging, WayOut};
use madar_hub::cloud::{HubAct, MailState, Moved};
use madar_hub::people::PersonRefusal;
use madar_hub::{
    Act, ApprovalId, AskAct, BillId, ClaimId, DeviceId, EventId, Generation, HubTimings, Limit,
    LineId, Op, OpBody, OpId, PaymentId, People, Person, PersonId, PinPurpose, PinResult, Profile,
    RefundId, Refusal, ReleaseReason, RequestId, Role, SaleId, Saved, SessionId, TillId,
};
use madar_hub_run::desk::{
    act_of, price_for, queued_as, Asker, Brought, NotWritten, Queued, Sheet,
};
use madar_hub_run::far::Far;
use madar_hub_run::said::Facts;
use madar_hub_run::{
    sqlite, App, Change, Clock, Disk, DiskError, Intent, Links as Ways, News, PinCheck, Run, Shared,
};
use madar_link::{LinkMsg, Pin};
use madar_time::ext::*;
use serde_json::Value;

use crate::approvals::ApprovalView;
use crate::error::{CoreError, CoreResult};
use crate::hub_ask::{Asked, Asking, Before, Gate, What};
use crate::hub_far::{Questions, ThroughServer};
use crate::hub_send::Sending;
use crate::store::{NewOutboxOp, OutboxItem, Store};
use crate::{changes, checkout, i18n, ledger, session, tickets, timefmt, MadarCore};

/// How often the running hub is told that time passes.
const TICK: Duration = Duration::from_millis(250);
/// How long time stands still after a tick that panicked: twice as long each
/// time in a row, at most this.
const TICK_AGAIN_MOST: Duration = Duration::from_secs(30);
/// How often the people and their rights are read again.
const PEOPLE_EVERY_MS: i64 = 30_000;
/// How long the bill's own copy is waited for before the cashier goes on with
/// the figure shown.
const READ_AGAIN_MS: i64 = 5_000;
/// How long a manager's word to charge without the main device stands, for a
/// sheet that went away without a word (the app was killed).
const ALONE_MS: i64 = 10 * 60_000;
/// How long an approval lives, and the PIN typed for it here.
const PIN_KEPT_MS: i64 = 10 * 60_000;
/// The last queue row in the log.
const K_FOLLOWED: &str = "hub:followed";
/// The session the shop's devices know this device's person by.
const K_SESSION: &str = "hub:session";
/// The hub was off here since it last ran.
const K_WAS_OFF: &str = "hub:was_off";
/// Who a manager is letting in, by the approval, until it is queued.
const K_LET_IN: &str = "hub:let_in:";
/// The branch whose log this device holds.
pub(crate) const K_BRANCH: &str = "hub:branch";
/// Where the branch's feed stood when its hub was switched on, by the server.
const K_PULL_PAST: &str = "hub:pull_past";
/// The claim this device took for a bill, until the bill is booked or let go:
/// the hub can lose it or give it away meanwhile, the money in hand cannot.
const K_TAKING: &str = "hub:taking:";
/// The claim whose money was taken here, says the cashier, though the bill was
/// closed somewhere else meanwhile.
const K_TOOK: &str = "hub:took:";
/// [`K_TOOK`] of money taken on a manager's word: there is no claim.
const TOOK_ALONE: &str = "alone";
/// When a queued row said it was done, for one sent from here before the log
/// had it.
const K_SAID_AT: &str = "hub:said_at:";
/// What was decided for a bill without the main device ([`past_hub`]), until it
/// is booked or let go.
const K_PAST: &str = "hub:past:";
/// What the till knows beside a queued row, until it is in the log.
pub(crate) const K_FACTS: &str = "hub:facts:";
/// The boot this device is in, and the last queue row from before it.
const K_BOOT: &str = "hub:boot";

/// What is only of the branch whose log this device holds: gone when it is put
/// in another one. A name that ends in a colon is all that begins with it.
/// Every `hub:` key is here or in [`OF_THE_DEVICE`] (a test sees to it).
const OF_THE_BRANCH: [&str; 15] = [
    K_FOLLOWED,
    K_SESSION,
    K_WAS_OFF,
    K_LET_IN,
    K_TAKING,
    K_TOOK,
    K_SAID_AT,
    K_PAST,
    K_FACTS,
    crate::hub_send::K_ANSWERED,
    crate::hub_send::K_OWNER_HAS,
    crate::hub_kept::K_NEVER,
    crate::hub_ask::K_ASKING,
    crate::hub_hear::K_ACT,
    crate::hub_hear::K_HEARD,
];
/// What stays: the name of the branch itself, which is written after, what the
/// server says of the branch it is in now, its key, what an old log still has to
/// send, and the boot.
#[cfg(test)]
const OF_THE_DEVICE: [&str; 5] = [
    K_BRANCH,
    K_PULL_PAST,
    K_BOOT,
    crate::branch_hub::K_SPOKE,
    crate::hub_send::K_AFTER,
];

/// `key`, or what begins it, is on one of the two lists.
#[cfg(test)]
pub(crate) fn is_key_dealt_with(key: &str) -> bool {
    let mut all = OF_THE_BRANCH.iter().chain(&OF_THE_DEVICE);
    all.any(|k| *k == key)
}

/// A till closed for someone else, as a queued act (only where a hub is on).
pub(crate) const FORCE_CLOSE_OP: &str = "force_close_till";
/// A person a manager let in, as a queued act (only where a hub is on).
pub(crate) const LET_IN_OP: &str = "record_let_in";
/// Two of [`HUB_REFUSED`]: a void the shop had, and one nobody confirmed.
const HUB_SALE_VOIDED: &str = "HUB_SALE_VOIDED";
const VOID_UNCONFIRMED: &str = "HUB_VOID_UNCONFIRMED";
/// How a refusal by the main device begins, for the app (`CoreError::Forbidden`).
pub const HUB_REFUSED: &str = "HUB_";

#[derive(serde::Serialize, serde::Deserialize)]
struct LetIn {
    op: NewOutboxOp,
    at_ms: i64,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// A bill whose lines are not the log's: the sheet's, the log's, and the last
/// pull there was when it was said.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Differs {
    shown: usize,
    log: usize,
    pull: Option<String>,
    at_ms: i64,
}

/// The running hub and what is remembered around it.
#[derive(Default)]
pub(crate) struct Running {
    run: Mutex<Option<Shared>>,
    /// The loop that moves time runs.
    ticking: AtomicBool,
    /// Ticks so far, and how many of the next ones panic.
    #[cfg(test)]
    pub(crate) ticks: [std::sync::atomic::AtomicU32; 2],
    /// One reader of the queue at a time: rows go in in order.
    following: Mutex<()>,
    /// PINs typed for an approval, until the act it is for is asked.
    pins: Mutex<BTreeMap<String, (Pin, i64)>>,
    /// What this device asks for (`hub_ask.rs`).
    pub(crate) asking: Asking,
    /// Bills whose lines differ from the shop's log: how, and since which pull.
    differs: Mutex<BTreeMap<BillId, Differs>>,
    /// When the people were last read.
    people_at_ms: AtomicI64,
    /// What the screens were last told.
    shown: Mutex<Option<(HubStatusView, Vec<HubBillView>, usize)>>,
    /// The shop's work to the server (`hub_send.rs`).
    sending: Sending,
    /// Bills asked for through the server (`hub_far.rs`).
    questions: Questions,
    /// What the other devices did, not on the screens yet (`hub_hear.rs`).
    news: Mutex<Vec<News>>,
    hearing: Mutex<()>,
    starting: Mutex<()>,
    /// Sales another device was allowed to void and never said it did, by their
    /// key: the void asked for here, and once the person asked the guest, whether
    /// they had their money back.
    unconfirmed: Mutex<BTreeMap<String, (EventId, Option<Overruled>)>>,
    /// The last queue row from before this boot, once looked up.
    boot_from: std::sync::OnceLock<i64>,
    /// What this device wrote down before it knew the time is put right.
    knows_time: AtomicBool,
}

/// A void another device was allowed and never confirmed.
#[derive(Clone, Debug)]
pub(crate) struct Theirs {
    /// The id of the void: what that device would send says the same.
    pub void: String,
    pub by: DeviceId,
    /// The drawer it handed the money from, when that is known.
    pub till: Option<TillId>,
    /// Its items and what they gave back without the tip; `None`: all of the
    /// sale.
    pub items: Option<(Vec<madar_hub::SaleUnits>, i64)>,
}

#[derive(Clone, Debug)]
struct Overruled {
    /// The guest had their money already.
    money_back: bool,
    /// The device that was allowed to void it.
    by: String,
}

/// The loop that moves time. However it ends, another may start: with its
/// runtime gone, nothing else would say so.
struct Ticks(Option<std::sync::Weak<MadarCore>>);

impl Drop for Ticks {
    fn drop(&mut self) {
        if let Some(core) = self.0.take().and_then(|c| c.upgrade()) {
            core.hub.running.ticking.store(false, Ordering::SeqCst);
        }
    }
}

impl Running {
    /// Read who may do what again at the next tick.
    fn read_people_again(&self) {
        let read = self.people_at_ms.load(Ordering::SeqCst);
        if read != i64::MAX {
            let _ = self
                .people_at_ms
                .compare_exchange(read, 0, Ordering::SeqCst, Ordering::SeqCst);
        }
    }
}

#[cfg(test)]
impl Running {
    /// The process ended: nothing in memory is left, the disk is as it was.
    pub(crate) fn killed(&self) {
        lock(&self.run).take();
        self.asking.clear();
        lock(&self.differs).clear();
        lock(&self.pins).clear();
        lock(&self.news).clear();
        lock(&self.unconfirmed).clear();
        self.knows_time.store(false, Ordering::SeqCst);
        *lock(&self.shown) = None;
        self.sending.stop();
        self.questions.stop();
    }

    pub(crate) fn pins_kept(&self) -> usize {
        lock(&self.pins).len()
    }

    /// A test sets the people itself from here on.
    pub(crate) fn stop_reading_people(&self) {
        self.people_at_ms.store(i64::MAX, Ordering::SeqCst);
    }
}

/// The main device, as every screen may show it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct HubStatusView {
    /// The branch has a hub and it runs here.
    pub is_on: bool,
    /// The main device's name, when one is in reach.
    pub main_device: Option<String>,
    /// It is this device.
    pub here: bool,
    /// It is ready: bills can be charged.
    pub ready: bool,
    /// What is wrong on this very device, in its language. Empty: nothing.
    pub problem: String,
}

/// A bill someone is charging, or whose payment has to be looked at.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct HubBillView {
    /// The bill, by its own key.
    pub bill_key: String,
    /// The bill, by the server's id when this device knows it.
    pub ticket_id: String,
    /// `free`, `being_paid`, `payment_unknown` or `check_first`. All the others
    /// are free. A round of it made here: `not_sent`, on this device only;
    /// `mail_waiting`, with the server until the main device fetches it;
    /// `mail_refused`, the main device will not have it. `from_server`: this
    /// device is out of the shop's reach and shows what the server last had.
    pub state: String,
    /// On this very device.
    pub here: bool,
    /// A card payment has started.
    pub card: bool,
    /// What a manager can do about it: `release`, `check_machine`, or nothing.
    pub way_out: Option<String>,
    /// What it says, in the device's language. Empty when free.
    pub words: String,
}

/// One payment of a bill that two tills were paid for.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
pub struct HubPaymentView {
    pub payment_id: String,
    /// The till that took it, as people call it.
    pub device: String,
    /// When, as the shop's screens write a time.
    pub time: String,
    pub amount_minor: i64,
    /// What was not given back yet.
    pub left_minor: i64,
    /// The sale is this one's. Of another only money can be given back, no items.
    pub is_sale: bool,
    /// How it was paid, as the settle said it; empty when nobody here knows.
    pub method: String,
    /// Whose drawer the money leaves: the till that took it while it is open,
    /// else this device's.
    pub drawer: String,
}

/// What a refund gives back ([`MadarCore::hub_payment_back`]).
pub(crate) struct PaymentBack {
    pub payment: PaymentId,
    /// The open till whose drawer the money leaves, when it is that payment's.
    pub till: Option<String>,
    /// A second payment of a bill: money in a drawer, and no sale of its own.
    pub extra: bool,
}

/// A refund, or the void of a sale, that the main device allowed and nobody
/// here heard of.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
pub struct HubUnfinishedView {
    /// For [`MadarCore::hub_finish`].
    pub key: String,
    /// The sale, by the id it was refunded or voided under.
    pub order_id: String,
    /// A refund's amount; the sale's, for a void.
    pub amount_minor: i64,
    /// The question, in the device's language.
    pub words: String,
}

/// A bill made by a round that came after its own bill was paid or voided.
pub(crate) struct LateBill {
    pub key: BillId,
    /// The rounds on it, by their keys.
    pub rounds: Vec<String>,
    pub table: Option<String>,
    /// The closed bill's number, when the server gave it one.
    pub came_after: Option<String>,
    /// It was voided, not paid.
    pub voided: bool,
}

// ── What this device brings ─────────────────────────────────────────────────

struct Here(Weak<MadarCore>);

impl Clock for Here {
    fn now_ms(&self) -> i64 {
        match self.0.upgrade() {
            Some(core) => core.corrected_now_ms(),
            None => madar_time::OffsetDateTime::now_utc().unix_millis(),
        }
    }

    fn up_ms(&self) -> i64 {
        #[cfg(test)]
        if let Some(core) = self.0.upgrade() {
            return up_ms() + core.hub.slept_ms.load(Ordering::Relaxed);
        }
        up_ms()
    }

    fn is_sure(&self) -> bool {
        self.0
            .upgrade()
            .is_some_and(|core| core.api.clock_is_sure())
    }
}

/// Ms since some moment in the past, the device's sleep counted. Nobody can set
/// this clock.
pub(crate) fn up_ms() -> i64 {
    #[cfg(unix)]
    {
        use rustix::time::{clock_gettime, ClockId};
        #[cfg(any(target_os = "linux", target_os = "android"))]
        let clock = ClockId::Boottime;
        // Apple's goes on while the device sleeps.
        #[cfg(not(any(target_os = "linux", target_os = "android")))]
        let clock = ClockId::Monotonic;
        let t = clock_gettime(clock);
        t.tv_sec * 1_000 + t.tv_nsec / 1_000_000
    }
    // Windows' goes on too.
    #[cfg(not(unix))]
    {
        static SINCE: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
        let since = SINCE.get_or_init(std::time::Instant::now);
        i64::try_from(since.elapsed().as_millis()).unwrap_or(i64::MAX)
    }
}

struct OnDisk(Arc<Store>);

fn disk_error(e: CoreError) -> DiskError {
    DiskError(e.to_string())
}

pub(crate) fn store_error(e: DiskError) -> CoreError {
    CoreError::Internal {
        detail: e.to_string(),
    }
}

impl Disk for OnDisk {
    fn load(&self) -> Result<Saved, DiskError> {
        self.0
            .with_conn(|c| sqlite::load(c).map_err(store_error))
            .map_err(disk_error)
    }
    fn keep(&self, change: &Change) -> Result<(), DiskError> {
        self.0
            .with_tx(|tx| sqlite::keep(tx, change).map_err(store_error))
            .map_err(disk_error)
    }
    fn intents(&self) -> Result<Vec<Intent>, DiskError> {
        self.0
            .with_conn(|c| sqlite::intents(c).map_err(store_error))
            .map_err(disk_error)
    }
    fn keep_intent(&self, intent: &Intent) -> Result<(), DiskError> {
        self.0
            .with_conn(|c| sqlite::keep_intent(c, intent).map_err(store_error))
            .map_err(disk_error)
    }
    fn drop_intent(&self, key: &str) -> Result<(), DiskError> {
        self.0
            .with_conn(|c| sqlite::drop_intent(c, key).map_err(store_error))
            .map_err(disk_error)
    }
}

impl Ways for Here {
    fn say(&self, to: &DeviceId, msg: LinkMsg) {
        if let Some(links) = self.0.upgrade().and_then(|c| c.hub_links_now()) {
            // Not sent: the rules send again.
            let _ = links.say(to, msg);
        }
    }
    fn say_all(&self, msg: LinkMsg) {
        let Some(links) = self.0.upgrade().and_then(|c| c.hub_links_now()) else {
            return;
        };
        for peer in links.up() {
            let _ = links.say(&peer, msg.clone());
        }
    }
    fn cloud(&self, generation: &Generation, ops: Vec<Op>) {
        if let Some(core) = self.0.upgrade() {
            core.hub_sending().give(generation, ops);
            core.wake_pump();
        }
    }
}

impl App for Here {
    fn told(&self, news: News) {
        let Some(core) = self.0.upgrade() else { return };
        match news {
            News::Hub(_) => core.store.emit_changes([changes::OPEN_TICKETS]),
            // Shown outside the rules, which this must not call back.
            News::Acts(_) | News::Said(_) => lock(&core.hub.running.news).push(news),
            News::Pin { .. } => {}
            News::Time { now_ms } => core.hub_told_time(now_ms),
        }
    }

    /// Slow on purpose (argon2), so on a thread of its own.
    fn check_pin(&self, check: PinCheck) {
        let core = self.0.clone();
        std::thread::spawn(move || {
            let Some(core) = core.upgrade() else { return };
            let who = session::bundle_person_by_pin(&core.store, check.attempt.pin.expose());
            let Some(hub) = core.hub_running() else {
                return;
            };
            match who {
                Ok((id, _)) => {
                    let id = PersonId::new(id.to_lowercase());
                    hub.with(|r| r.pin_checked(&check, Some(&id)));
                }
                Err(e) if crate::offline_pin::is_miss(&e) => {
                    hub.with(|r| r.pin_checked(&check, None));
                }
                // No list here, or a PIN two people share: nobody guessed wrong.
                Err(_) => hub.with(|r| r.pin_not_checked(&check)),
            }
        });
    }
}

// ── Starting and stopping ───────────────────────────────────────────────────

impl MadarCore {
    pub(crate) fn hub_news(&self) -> Vec<News> {
        std::mem::take(&mut *lock(&self.hub.running.news))
    }

    pub(crate) fn hub_hearing(&self) -> MutexGuard<'_, ()> {
        lock(&self.hub.running.hearing)
    }

    pub(crate) fn hub_sending(&self) -> &Sending {
        &self.hub.running.sending
    }

    pub(crate) fn hub_questions_asked(&self) -> &Questions {
        &self.hub.running.questions
    }

    /// The running hub; `None` where the branch has none.
    pub(crate) fn hub_running(&self) -> Option<Shared> {
        lock(&self.hub.running.run).clone()
    }

    /// Run the hub's rules here while the signed list says the hub is on, and
    /// stop when it does not. A list adopted since is told to the rules.
    pub(crate) fn hub_run_sync(&self) {
        let Some(own) = self.hub_own() else {
            return;
        };
        let list = own.directory();
        let me = list.device(list.me()).map(|d| d.profile());
        let Some(me) = me.filter(|_| list.hub_on()) else {
            let ran = self.hub_running().is_some() && list.device(list.me()).is_some();
            self.hub_run_stop();
            if ran {
                let _ = self.store.kv_put(K_WAS_OFF, "1");
                if !self.hub_carried() {
                    self.hub_left_off();
                }
            }
            return;
        };
        let devices: Vec<Profile> = list.devices().iter().map(|d| d.profile()).collect();
        let front = !self.hub_away();
        // One start at a time.
        let _one = lock(&self.hub.running.starting);
        if let Some(hub) = self.hub_running() {
            hub.with(|r| {
                r.set_listed(devices);
                r.set_in_front(front);
            });
            // The list comes with the people: someone new is known at once.
            self.hub.running.read_people_again();
            return;
        }
        // Bills from before the switch have no names the devices share until
        // they were pulled again.
        if !self.hub_pulled_enough() {
            return;
        }
        // The log of a branch it was in before says nothing here.
        let branch = list.branch().to_string();
        if self.store.kv_get(K_BRANCH).ok().flatten().as_deref() != Some(&branch) {
            self.hub_drop_cut_copies();
            let new = self.store.with_tx(|tx| {
                sqlite::forget(tx).map_err(store_error)?;
                for key in OF_THE_BRANCH {
                    tx.execute(
                        "DELETE FROM kv WHERE k = ?1 \
                         OR (?1 LIKE '%:' AND substr(k, 1, length(?1)) = ?1)",
                        [key],
                    )?;
                }
                Ok(())
            });
            if new.is_err() || self.store.kv_put(K_BRANCH, &branch).is_err() {
                return;
            }
        }
        self.hub_on_again();
        self.hub_boot_from();
        self.hub_sweep_said();
        // Weeks away: what it remembers of the shop is of no use.
        let now = self.corrected_now_ms();
        let _ = self.store.with_tx(|tx| {
            let saved = sqlite::load(tx).map_err(store_error)?;
            if madar_hub_run::after::is_spent(&saved, now) {
                sqlite::forget(tx).map_err(store_error)?;
            }
            Ok(())
        });
        let around = || Box::new(Here(self.me.clone()));
        let started = Shared::start(around(), |app| {
            Run::start(
                me,
                devices,
                HubTimings::default(),
                around(),
                Box::new(OnDisk(self.store.clone())),
                around(),
                app,
            )
        });
        match started {
            Ok(hub) => {
                hub.with(|r| r.set_in_front(front));
                *lock(&self.hub.running.run) = Some(hub);
                self.hub.running.people_at_ms.store(0, Ordering::SeqCst);
                self.hub_over_while_off();
                self.hub_heard_meanwhile();
                self.hub_tell_not_given();
                self.hub_tell_never();
                self.hub_read_feed();
                self.hub_tick();
                self.hub_keep_ticking();
            }
            Err(e) => crate::obs::capture_bg_error("hub.run", e.to_string()),
        }
    }

    /// The server said how far to pull before working with the hub.
    pub(crate) fn hub_pull_past(&self, seq: i64) {
        let _ = self.store.kv_put(K_PULL_PAST, &seq.to_string());
    }

    /// This device's rows are from after the switch. `false` too while the
    /// server has not said where that is.
    fn hub_pulled_enough(&self) -> bool {
        let number = |key: &str| {
            let raw = self.store.kv_get(key).ok().flatten();
            raw.and_then(|v| v.parse::<i64>().ok())
        };
        let (Some(past), Some(branch)) = (number(K_PULL_PAST), self.bound_branch()) else {
            return false;
        };
        number(&format!("{}{branch}", crate::sync_pull::K_NEXT)).unwrap_or(0) >= past
    }

    /// The branch has a hub and nothing runs here yet: try again. Called
    /// wherever something could have changed that (a pull, a pass, a start).
    pub(crate) fn hub_run_ensure(&self) {
        if self.hub_running().is_none() && self.hub_on() {
            self.hub_run_sync();
        } else if self.hub_running().is_some() {
            // Started where no timer could run, or its loop is gone.
            self.hub_keep_ticking();
        }
    }

    /// The hub is off for this branch, or the device left it. Its log stays.
    pub(crate) fn hub_run_stop(&self) {
        // What was allowed and not queued yet, while the log can say so.
        self.hub_follow();
        self.hub_finish_due();
        // Money that was allowed to go back, while the log can say so too.
        let kept = self.hub_keep_questions();
        if matches!(self.store.kv_get(K_PULL_PAST), Ok(Some(_))) {
            // The next switch-on says its own.
            let _ = self.store.kv_delete(K_PULL_PAST);
        }
        // Whoever is writing a row into the log finishes first.
        let _one = lock(&self.hub.running.following);
        let was = lock(&self.hub.running.run).take();
        let ran = was.is_some();
        if let Some(hub) = was {
            // A bill on an open sheet is anybody's now, and is not "being paid"
            // when the hub comes on again.
            hub.with(Run::let_go_all_claims);
        }
        {
            // And whoever is putting the others' work on the screens.
            let _one = self.hub_hearing();
            self.hub_news();
            self.hub_drop_cut_copies();
        }
        if !ran {
            return;
        }
        // Nobody is left to say yes to the rest: it is asked the server again.
        // Not where a question could not be written down: it stays for the next
        // start.
        if kept {
            let _ = self
                .store
                .with_conn(|c| sqlite::drop_intents(c).map_err(store_error));
        }
        self.hub.running.asking.clear();
        lock(&self.hub.running.differs).clear();
        lock(&self.hub.running.pins).clear();
        *lock(&self.hub.running.shown) = None;
        // The next start asks again what the log does not know yet.
        self.hub.running.knows_time.store(false, Ordering::SeqCst);
        self.hub_sending().stop();
        self.hub_questions_asked().stop();
        // What the log had not brought to the server goes from here again.
        self.wake_pump();
        self.store
            .emit_changes([changes::OPEN_TICKETS, changes::SYNC]);
    }

    /// Gone at once: the device left the branch. Whoever is in the middle of
    /// something with it ends by themselves.
    pub(crate) fn hub_run_drop(&self) {
        lock(&self.hub.running.run).take();
        self.hub_news();
        self.hub_drop_cut_copies();
        self.hub.running.asking.clear();
        lock(&self.hub.running.differs).clear();
        lock(&self.hub.running.pins).clear();
        *lock(&self.hub.running.shown) = None;
        // The next start asks again what the log does not know yet.
        self.hub.running.knows_time.store(false, Ordering::SeqCst);
        self.hub_sending().stop();
        self.hub_questions_asked().stop();
    }

    fn hub_keep_ticking(&self) {
        if self.scheduler.manual.load(Ordering::SeqCst)
            || self.hub.running.ticking.swap(true, Ordering::SeqCst)
        {
            return;
        }
        let Ok(handle) = tokio::runtime::Handle::try_current() else {
            self.hub.running.ticking.store(false, Ordering::SeqCst);
            return;
        };
        let ticks = Ticks(Some(self.me.clone()));
        let weak = self.me.clone();
        handle.spawn(async move {
            let mut ticks = ticks;
            let mut failed = 0u32;
            loop {
                let wait = match failed {
                    0 => TICK,
                    n => Duration::from_secs(1 << (n - 1).min(5)).min(TICK_AGAIN_MOST),
                };
                tokio::time::sleep(wait).await;
                let Some(core) = weak.upgrade() else { return };
                if core.hub_running().is_none() {
                    core.hub.running.ticking.store(false, Ordering::SeqCst);
                    // Started again between the two: this loop goes on.
                    if core.hub_running().is_none()
                        || core.hub.running.ticking.swap(true, Ordering::SeqCst)
                    {
                        // Another loop has the flag now, or nobody.
                        ticks.0.take();
                        return;
                    }
                }
                // Without time the hub answers nobody: a fault in one tick must
                // not be the last one.
                let tick = std::panic::AssertUnwindSafe(|| core.hub_tick());
                match std::panic::catch_unwind(tick) {
                    Ok(()) => failed = 0,
                    Err(why) => {
                        failed = failed.saturating_add(1);
                        let why = why
                            .downcast_ref::<String>()
                            .cloned()
                            .or_else(|| why.downcast_ref::<&str>().map(|w| w.to_string()))
                            .unwrap_or_default();
                        let said = format!("hub: the timer failed {failed} in a row: {why}");
                        core.push_diag("error", &*said);
                        crate::obs::capture_bg_error("hub.timer", said);
                    }
                }
            }
        });
    }

    /// Time passes: the rules, the queue's new rows, who is signed in, the
    /// people's rights, and the screens when something they show changed.
    pub(crate) fn hub_tick(&self) {
        let Some(hub) = self.hub_running() else {
            return;
        };
        #[cfg(test)]
        {
            let [ticks, panics] = &self.hub.running.ticks;
            ticks.fetch_add(1, Ordering::SeqCst);
            let less = |n: u32| n.checked_sub(1);
            let fails = panics.fetch_update(Ordering::SeqCst, Ordering::SeqCst, less);
            assert!(fails.is_err(), "a tick fails");
        }
        let now = self.corrected_now_ms();
        let read = self.hub.running.people_at_ms.load(Ordering::SeqCst);
        let fresh = now.saturating_sub(read) < PEOPLE_EVERY_MS;
        // A clock set back does not leave old rights standing for long.
        if read == 0 || !fresh || (now < read && read != i64::MAX) {
            self.hub.running.people_at_ms.store(now, Ordering::SeqCst);
            let people = self.hub_people();
            hub.with(|r| r.set_people(people));
        }
        hub.with(Run::tick);
        let sure = self.api.clock_is_sure();
        if self.hub.running.knows_time.swap(sure, Ordering::SeqCst) != sure && sure {
            // Once, the rows that are gone from the queue too: while the hub was
            // off they went from here, and the log's copies still wait for the
            // time, with all that comes after them.
            self.hub_mend_rows(&hub, self.store.queued_after(0, -1).unwrap_or_default());
        }
        let _ = self.hub_asker(&hub, false);
        lock(&self.hub.running.pins)
            .retain(|_, (_, at)| now >= *at && now.saturating_sub(*at) < PIN_KEPT_MS);
        let all = self.hub_follow();
        self.hub_finish_due();
        if all {
            // A payment may wait in the queue: only once all of it is read.
            hub.with(Run::let_go_left_claims);
        }
        self.hub_hear();
        self.hub_look_at_rows(&hub);
        self.hub_look_at_mail(&hub);
        self.hub_look_at_questions(&hub);
        self.hub_look_at_yes(&hub);
        let shown = Some((
            self.hub_status(),
            self.hub_bills(),
            hub.with(|r| r.unfinished().len()),
        ));
        let mut last = lock(&self.hub.running.shown);
        if *last != shown {
            *last = shown;
            drop(last);
            self.store
                .emit_changes([changes::OPEN_TICKETS, changes::SYNC]);
        }
    }

    /// A message from the device at the other end of a link.
    pub(crate) fn hub_said(&self, from: &DeviceId, msg: LinkMsg) {
        if let Some(hub) = self.hub_running() {
            hub.with(|r| r.heard(from, msg));
            self.hub_hear();
        }
    }

    // ── Who is signed in, and what each person may do ───────────────────────

    /// Who asks: the person signed in here, under the session the shop's
    /// devices know. Someone who just signed in gets one written down; the one
    /// before is signed out. `new`: the one held is not good any more.
    pub(crate) fn hub_asker(&self, hub: &Shared, new: bool) -> Option<Asker> {
        let person = self
            .current_session()
            .map(|s| PersonId::new(s.user_id.to_lowercase()));
        let held = self
            .store
            .kv_get(K_SESSION)
            .ok()
            .flatten()
            .and_then(|raw| serde_json::from_str::<(SessionId, PersonId)>(&raw).ok());
        if let (Some((session, whose)), Some(person), false) = (&held, &person, new) {
            if whose == person {
                return Some(Asker {
                    session: session.clone(),
                    person: person.clone(),
                });
            }
        }
        if let Some((session, whose)) = held {
            if person.as_ref() != Some(&whose) {
                // Typed for whoever was here before.
                lock(&self.hub.running.pins).clear();
            }
            let _ = self.store.kv_delete(K_SESSION);
            let _ = hub.with(|r| r.record(vec![OpBody::SignedOut { session }]));
        }
        let person = person?;
        let session = SessionId::new(uuid::Uuid::new_v4().to_string());
        self.hub_remember_session(&session, &person);
        let _ = hub.with(|r| {
            let device = r.node().device().clone();
            r.record(vec![OpBody::SignedIn {
                session: session.clone(),
                person: person.clone(),
                device,
            }])
        });
        Some(Asker { session, person })
    }

    fn hub_remember_session(&self, session: &SessionId, person: &PersonId) {
        if let Ok(raw) = serde_json::to_string(&(session, person)) {
            let _ = self.store.kv_put(K_SESSION, &raw);
        }
    }

    /// The branch's people and what each may ask the main device for, from the
    /// signed list of rights and the feed's rows, as an approval reads them.
    pub(crate) fn hub_people(&self) -> People {
        let Some(branch) = self.bound_branch() else {
            return People::default();
        };
        let rows = crate::sync_pull::rows_of_type(&self.store, &branch, "teller");
        let signed = self.verified_snapshot(&branch);
        let newest = rows
            .iter()
            .filter_map(|r| r.get("authz_epoch").and_then(Value::as_i64))
            .chain(signed.as_ref().map(|s| s.org_epoch))
            .max()
            .unwrap_or(0);
        let mut ids: BTreeSet<String> = rows
            .iter()
            .filter_map(|r| r.get("id").and_then(Value::as_str))
            .map(str::to_string)
            .collect();
        ids.extend(session::bundle_people(&self.store, &branch));
        let me = self.current_session().map(|s| s.user_id);
        let mut people = People {
            version: u64::try_from(newest).unwrap_or(0),
            ..People::default()
        };
        for id in ids {
            let mut person = self
                .grants_at(&branch, &id)
                .map(|g| person_of(&g))
                .unwrap_or_else(|| Person::may([Act::Floor]));
            // An older server names no rights in its rows: the person at this
            // device may what their own sign-in said.
            if me.as_deref() == Some(id.as_str()) {
                for (act, caps) in RIGHTS {
                    if caps.iter().any(|c| self.can(c.key().to_string())) {
                        person.may.insert(*act);
                    }
                }
            }
            people = people.with(id.to_lowercase(), person);
        }
        people
    }

    // ── The queue, followed into the shop's log ─────────────────────────────

    /// What the till knows beside the envelope it is about to queue as
    /// `op_id`. Nothing where the branch has no hub.
    pub(crate) fn hub_note(&self, op_id: &str, facts: impl FnOnce() -> Facts) {
        // Also while it does not run here yet: the row is read once it does.
        if !self.hub_on() {
            return;
        }
        if let Ok(raw) = serde_json::to_string(&facts()) {
            let _ = self.store.kv_put(&format!("{K_FACTS}{op_id}"), &raw);
        }
    }

    /// Write every row queued since the last time into the shop's log, in
    /// order. Reading one twice (cut short in between) changes nothing. `true`:
    /// every one of them is there.
    pub(crate) fn hub_follow(&self) -> bool {
        // What was done over is a new try only once the first one is off the log.
        if self.hub_running().is_none() || !self.hub_tell_never() {
            return false;
        }
        let _one = lock(&self.hub.running.following);
        let Some(hub) = self.hub_running() else {
            return false;
        };
        let held = self.store.kv_get(K_FOLLOWED).ok().flatten();
        let mut at = match held.and_then(|v| v.parse::<i64>().ok()) {
            Some(at) => at,
            None => match self.store.follow_from() {
                Ok(at) => at,
                Err(_) => return false,
            },
        };
        loop {
            let Ok(rows) = self.store.queued_after(at, 50) else {
                return false;
            };
            if rows.is_empty() {
                return true;
            }
            for row in rows {
                if let Some(queued) = self.hub_queued(&row) {
                    match hub.with(|r| r.follow(queued)) {
                        Ok(()) => {}
                        // The disk is full: the row waits, and those after it.
                        Err(NotWritten::Later(Refusal::NotSaved)) => return false,
                        Err(why) => self.push_diag("warn", format!("hub: {} {why:?}", row.op_type)),
                    }
                }
                at = row.seq;
                if self.store.kv_put(K_FOLLOWED, &at.to_string()).is_err() {
                    return false;
                }
                let _ = self.store.kv_delete(&format!("{K_FACTS}{}", row.id));
                let said = format!("{K_SAID_AT}{}", row.id);
                if matches!(self.store.kv_get(&said), Ok(Some(_))) {
                    let _ = self.store.kv_delete(&said);
                }
            }
        }
    }

    /// This device knows more than when it wrote its waiting acts into the log:
    /// the time, if nobody could tell it then, or the server's id of a sale. As
    /// without a hub, where a row is put right when it is sent.
    pub(crate) fn hub_mend(&self, hub: &Shared) {
        if !self.api.clock_is_sure() {
            return;
        }
        self.hub_mend_rows(hub, self.store.pending().unwrap_or_default());
    }

    fn hub_mend_rows(&self, hub: &Shared, rows: Vec<OutboxItem>) {
        for row in rows {
            let Some((act, envelope, at)) = self.hub_as_known(&row) else {
                continue;
            };
            if let Err(why) = hub.with(|r| r.mend(&act, &envelope, at)) {
                // Its disk is full: the next pass says it.
                self.push_diag("warn", format!("hub: {} not mended: {why:?}", row.op_type));
                return;
            }
        }
    }

    /// Row `row` as it would be sent now: its act, the envelope, and when it was
    /// done.
    pub(crate) fn hub_as_known(&self, row: &OutboxItem) -> Option<(String, Value, i64)> {
        if !self.hub_takes(row) {
            return None;
        }
        let (envelope, _) = self.replay_envelope(row).ok()?;
        let act = self.hub_act_id(row, &envelope)?;
        Some((act, envelope, self.hub_done_at(row)))
    }

    /// Another device of the shop knows the time, and this one does not.
    fn hub_told_time(&self, now_ms: i64) {
        let wall = madar_time::OffsetDateTime::now_utc().unix_millis();
        let skew = now_ms.saturating_sub(wall).div_euclid(1_000);
        self.api.clock_from_peer(skew);
        let _ = self.store.kv_put("clock_skew_secs", &skew.to_string());
    }

    /// The last queue row from before the boot the device is in. Where the
    /// system does not name its boot, from before the hub first ran in this
    /// process.
    fn hub_boot_from(&self) -> i64 {
        *self.hub.running.boot_from.get_or_init(|| {
            let last = self
                .store
                .with_conn(|c| {
                    Ok(
                        c.query_row("SELECT COALESCE(MAX(seq), 0) FROM outbox", [], |r| {
                            r.get::<_, i64>(0)
                        })?,
                    )
                })
                .unwrap_or(i64::MAX);
            let Ok(boot) = std::fs::read_to_string("/proc/sys/kernel/random/boot_id") else {
                return last;
            };
            let boot = boot.trim();
            let held = self.store.kv_get(K_BOOT).ok().flatten();
            let from = held.as_deref().and_then(|h| h.split_once('|'));
            if let Some(from) = from.filter(|(b, _)| *b == boot) {
                return from.1.parse().unwrap_or(last);
            }
            let _ = self.store.kv_put(K_BOOT, &format!("{boot}|{last}"));
            last
        })
    }

    /// `row` was queued since the device was switched on, for sure. Only looked
    /// at where the branch has a hub.
    pub(crate) fn hub_same_boot(&self, row: &OutboxItem) -> bool {
        self.hub_on() && row.seq > self.hub_boot_from()
    }

    /// The device was put in another branch since its log was written.
    pub(crate) fn hub_left_its_branch(&self) -> bool {
        let of = self.store.kv_get(K_BRANCH).ok().flatten();
        match (of, self.bound_branch()) {
            (Some(of), Some(now)) => !of.eq_ignore_ascii_case(&now),
            _ => false,
        }
    }

    /// Something else changes waiting rows of the queue: not while they are
    /// being read into the log.
    pub(crate) fn hub_not_following(&self) -> Option<MutexGuard<'_, ()>> {
        self.hub_on().then(|| lock(&self.hub.running.following))
    }

    /// The last row the log has, where the branch has a hub: what a row up to
    /// here says is said, and a change of it is an act of its own.
    pub(crate) fn hub_followed(&self) -> Option<i64> {
        if !self.hub_on() {
            return None;
        }
        let held = self.store.kv_get(K_FOLLOWED).ok().flatten();
        Some(held.and_then(|v| v.parse().ok()).unwrap_or(0))
    }

    /// What is kept of rows that are gone from the queue.
    fn hub_sweep_said(&self) {
        let _ = self.store.with_conn(|c| {
            for of in [K_SAID_AT, crate::hub_send::K_OWNER_HAS] {
                c.execute(
                    "DELETE FROM kv WHERE substr(k, 1, length(?1)) = ?1 AND substr(k, length(?1) + 1) \
                     NOT IN (SELECT id FROM outbox WHERE status <> 'acked')",
                    [of],
                )?;
            }
            Ok(())
        });
    }

    /// Whether a queued row is the shop's work: not a punch, nor a copy of
    /// another device's act.
    pub(crate) fn hub_takes(&self, row: &OutboxItem) -> bool {
        row.op_type != "lan_mirror"
            && !row.op_type.starts_with(crate::dawam::OP_PREFIX)
            && row.user_id.is_some()
    }

    /// A queued row as the log takes it; `None` for one that is not the shop's
    /// (a punch, a copy of another device's act).
    pub(crate) fn hub_queued(&self, row: &OutboxItem) -> Option<Queued> {
        if !self.hub_takes(row) {
            return None;
        }
        let person = PersonId::new(row.user_id.as_ref()?.to_lowercase());
        let (mut envelope, _) = self.replay_envelope(row).ok()?;
        let mut facts: Facts = self
            .store
            .kv_get(&format!("{K_FACTS}{}", row.id))
            .ok()
            .flatten()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();
        let payload: Value = serde_json::from_str(&row.payload).unwrap_or_default();
        if let Some(ticket) = payload.get("ticket_id").and_then(Value::as_str) {
            if facts.bill.is_none() {
                facts.bill = Some(self.hub_bill_key(ticket));
            }
            // A line goes by its round and place on the bill.
            if row.op_type == "void_ticket_line" {
                let item = payload.get("item_id").and_then(Value::as_str);
                if let Some(line) = item.and_then(|i| self.hub_line(ticket, i)) {
                    envelope["item_id"] = line.as_str().into();
                }
            }
        }
        let held = self
            .store
            .kv_get(K_SESSION)
            .ok()
            .flatten()
            .and_then(|raw| serde_json::from_str::<(SessionId, PersonId)>(&raw).ok());
        facts.made_ms = Some(made_ms(row));
        facts.said_ms = self.hub_said_at(row);
        let at_ms = self.hub_done_at(row);
        Some(Queued {
            key: row.idempotency_key.clone(),
            again: 0,
            session: held.filter(|(_, p)| *p == person).map(|(s, _)| s),
            person,
            at_ms,
            envelope,
            facts,
        })
    }

    /// An act this queue sends itself, on a device that knows a hub or knew one:
    /// it says which act it is and when it was done, as its copy in the shop's
    /// log does, so the server never does it twice. Nothing where the branch
    /// never had one.
    pub(crate) fn hub_name_act(&self, row: &OutboxItem, envelope: &mut Value) {
        if row.op_type == "lan_mirror" || !matches!(self.store.kv_get(K_BRANCH), Ok(Some(_))) {
            return;
        }
        let Some(act) = self.hub_act_id(row, envelope) else {
            return;
        };
        let logged = self
            .store
            .with_conn(|c| Ok(sqlite::act_at(c, &act, self.api.clock_is_sure())))
            .ok()
            .flatten();
        // Said once, it stays: a later answer of the server's clock must not make
        // two acts of one.
        let at = logged.or_else(|| self.hub_said_at(row)).unwrap_or_else(|| {
            let at = self.hub_done_at(row);
            if self.hub_on() || self.hub_was_on_lately() {
                let _ = self
                    .store
                    .kv_put(&format!("{K_SAID_AT}{}", row.id), &at.to_string());
            }
            at
        });
        if let Some(at) = madar_time::wire::from_unix_millis(at) {
            let at =
                madar_time::wire::rfc3339_opts(at, madar_time::wire::SecondsFormat::Millis, true);
            envelope["occurred_at"] = at.into();
        }
        envelope["act"] = act.into();
        if envelope.get("device_id").is_none_or(Value::is_null) {
            envelope["device_id"] = self.lan_device_id().into();
        }
    }

    fn hub_said_at(&self, row: &OutboxItem) -> Option<i64> {
        let raw = self
            .store
            .kv_get(&format!("{K_SAID_AT}{}", row.id))
            .ok()??;
        raw.parse().ok()
    }

    /// The act a queued row is, in the log and at the server.
    pub(crate) fn hub_act_id(&self, row: &OutboxItem, envelope: &Value) -> Option<String> {
        let me = DeviceId::new(self.lan_device_id());
        let act = act_of(&row.idempotency_key, envelope, &me, made_ms(row))?;
        Some(act.to_string())
    }

    /// When a queued row was done, by the shop's clock.
    fn hub_done_at(&self, row: &OutboxItem) -> i64 {
        madar_time::wire::parse_rfc3339(&row.event_at)
            .map(|t| t.to_offset(madar_time::UtcOffset::UTC).unix_millis())
            .map_or_else(
                || self.corrected_now_ms(),
                |t| t.saturating_add(self.rebase_delta_ms(row)),
            )
    }

    // ── A bill by the names the shop's devices use ──────────────────────────

    /// The server's own row of an open bill, whole: it names the bill, its
    /// rounds and its lines as the shop's devices do.
    pub(crate) fn hub_ticket_row(&self, ticket_id: &str) -> Option<Value> {
        let branch = self.bound_branch()?;
        let id = self.server_ticket_id(ticket_id);
        crate::sync_pull::row_of(&self.store, &branch, "open_ticket", &id)
    }

    /// The bill's own key: what the device that opened it called it.
    pub(crate) fn hub_bill_key(&self, ticket_id: &str) -> BillId {
        let said = self.hub_ticket_row(ticket_id).and_then(|row| {
            let key = row.get("client_key").and_then(Value::as_str);
            key.map(str::to_string)
        });
        let key = said
            .or_else(|| {
                self.store
                    .id_map_client("open_ticket", ticket_id)
                    .ok()
                    .flatten()
            })
            .unwrap_or_else(|| ticket_id.to_string());
        BillId::new(key.to_lowercase())
    }

    /// [`Self::hub_bill_key`], for something that cannot be taken back. A row
    /// from before the hub does not say what the others call the bill: it is
    /// read again first, or one bill would go by two names.
    fn hub_bill_named(&self, ticket_id: &str) -> Result<BillId, CoreError> {
        let row = self.hub_ticket_row(ticket_id);
        if row.is_some_and(|r| r.get("rounds").is_none()) {
            self.hub_read_again();
            return Err(self.hub_bill_changed());
        }
        Ok(self.hub_bill_key(ticket_id))
    }

    /// Bring what the server has, behind whatever the screen shows.
    fn hub_read_again(&self) {
        let (Some(core), Ok(handle)) = (self.me.upgrade(), tokio::runtime::Handle::try_current())
        else {
            return;
        };
        handle.spawn(async move {
            let _ = core.pull_incremental().await;
        });
    }

    /// An open bill as the server has it, for a log that does not know it.
    fn hub_brought(&self, ticket_id: &str) -> Option<Brought> {
        let row = self.hub_ticket_row(ticket_id)?;
        brought_from(&row, self.hub_bill_key(ticket_id))
    }

    /// The line `item_id` (the server's id) is, by its round and its place on
    /// the bill.
    fn hub_line(&self, ticket_id: &str, item_id: &str) -> Option<LineId> {
        line_of(&self.hub_ticket_row(ticket_id)?, item_id)
    }

    // ── Asking ──────────────────────────────────────────────────────────────

    /// Ask the main device, as the person signed in here. Nothing to ask where
    /// the branch has no hub. An error is the main device's no, in words.
    pub(crate) async fn hub_asked(
        &self,
        act: AskAct,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(());
        };
        self.hub_follow();
        let asked = self.hub_ask_as(&hub, act, approval).await?;
        asked.map_err(|why| self.hub_no(&why))
    }

    pub(crate) async fn hub_ask_as(
        &self,
        hub: &Shared,
        act: AskAct,
        approval: Option<&ApprovalView>,
    ) -> Result<Result<(), Refusal>, CoreError> {
        let approval = match approval {
            Some(a) => Some(self.hub_approval(hub, &act, a).await?),
            None => None,
        };
        let mut said = Err(Refusal::SignedOut);
        for new in [false, true] {
            let who = self
                .hub_asker(hub, new)
                .ok_or_else(|| CoreError::Unauthenticated {
                    detail: "not signed in".into(),
                })?;
            said = hub
                .asked(&who, request_id(), act.clone(), approval.clone())
                .await;
            // Its session is older than the log keeps: under a new one, once.
            if !matches!(
                said,
                Err(Refusal::UnknownSession | Refusal::SignedOut | Refusal::SessionMismatch)
            ) {
                break;
            }
        }
        Ok(said)
    }

    /// Keep an approver's PIN until the act it approves is asked: the main
    /// device checks it itself.
    pub(crate) fn hub_keep_pin(&self, approval: &str, pin: &str) {
        if self.hub_running().is_some() {
            let pin = (Pin::new(pin.trim()), self.corrected_now_ms());
            lock(&self.hub.running.pins).insert(approval.to_string(), pin);
        }
    }

    /// A manager's approval, given again to the main device for exactly this.
    async fn hub_approval(
        &self,
        hub: &Shared,
        act: &AskAct,
        approval: &ApprovalView,
    ) -> Result<ApprovalId, CoreError> {
        let needs = hub.with(|r| madar_hub::asks::needs(r.node().state(), act));
        self.hub_given(hub, needs, act.on(), approval).await
    }

    async fn hub_given(
        &self,
        hub: &Shared,
        act: Act,
        on: String,
        approval: &ApprovalView,
    ) -> Result<ApprovalId, CoreError> {
        let id = ApprovalId::new(approval.id.to_lowercase());
        let Some((pin, _)) = lock(&self.hub.running.pins).remove(&approval.id) else {
            // Given before (the act was asked and no answer came).
            return Ok(id);
        };
        let purpose = PinPurpose::Approve {
            approval: id.clone(),
            act,
            on,
        };
        let person = Some(PersonId::new(approval.approver_id.to_lowercase()));
        match hub.pin(request_id(), person, purpose, pin).await {
            Some(PinResult::Ok { .. }) => Ok(id),
            Some(PinResult::Wrong { wait_ms }) => {
                self.hub_wait(wait_ms);
                Err(CoreError::Unauthenticated {
                    detail: session::PIN_NOT_RECOGNIZED.into(),
                })
            }
            Some(PinResult::Wait { wait_ms }) => Err(self.hub_must_wait(wait_ms)),
            Some(PinResult::NotAllowed) => Err(CoreError::Forbidden {
                resource: "approval".into(),
                action: self.hub_words("approval.why_not_held", ""),
            }),
            Some(PinResult::CannotCheck | PinResult::NotHub) | None => {
                Err(self.hub_error("NO_PINS", "hub.cannot_check_pin", ""))
            }
        }
    }

    fn hub_wait(&self, wait_ms: i64) {
        if wait_ms > 0 {
            crate::offline_pin::server_wait(&self.store, wait_ms.saturating_add(999) / 1_000);
        }
    }

    fn hub_must_wait(&self, wait_ms: i64) -> CoreError {
        self.hub_wait(wait_ms);
        crate::offline_pin::gate(&self.store)
            .err()
            .unwrap_or_else(|| CoreError::Unauthenticated {
                detail: session::PIN_NOT_RECOGNIZED.into(),
            })
    }

    // ── Signing in with nobody online ───────────────────────────────────────

    /// Sign in by the main device's word: a phone holds no PINs, and a new
    /// person may be on its list and not on this one's. `None`: no main device
    /// to ask, or it cannot check PINs, so this device's own list decides.
    pub(crate) async fn hub_sign_in(
        &self,
        req: &session::LoginRequest,
    ) -> Option<Result<session::SessionSnapshot, CoreError>> {
        let hub = self.hub_running()?;
        // By name and PIN: only this device's own list tells two people with
        // one PIN apart.
        if req.name.as_deref().is_some_and(|n| !n.trim().is_empty()) {
            return None;
        }
        let (pin, branch) = (req.pin.as_deref()?, req.branch_id.as_deref()?);
        if let Err(wait) = crate::offline_pin::gate(&self.store) {
            return Some(Err(wait));
        }
        // Whoever was here before is signed out in the log first.
        let _ = self.hub_asker(&hub, false);
        let session = SessionId::new(uuid::Uuid::new_v4().to_string());
        let purpose = PinPurpose::SignIn {
            session: session.clone(),
        };
        let answer = hub
            .pin(request_id(), None, purpose, Pin::new(pin.trim()))
            .await;
        if !matches!(answer, Some(PinResult::Ok { .. })) {
            // The main device may have said yes and nobody heard it: that
            // session is nobody's.
            let _ = hub.with(|r| {
                r.record(vec![OpBody::SignedOut {
                    session: session.clone(),
                }])
            });
        }
        let answer = answer?;
        Some(match answer {
            PinResult::Ok { person } => {
                let state = session::session_of(&self.store, person.as_str(), branch)?;
                crate::offline_pin::cleared(&self.store);
                let _ = self.store.kv_delete(crate::K_SIGNED_OUT_NOTICE);
                let snapshot = self.install_unlocked(state, branch);
                self.hub_remember_session(&session, &person);
                Ok(snapshot)
            }
            PinResult::Wrong { wait_ms } => {
                self.hub_wait(wait_ms);
                Err(CoreError::Unauthenticated {
                    detail: session::PIN_NOT_RECOGNIZED.into(),
                })
            }
            PinResult::Wait { wait_ms } => Err(self.hub_must_wait(wait_ms)),
            PinResult::NotAllowed => Err(self.hub_error("PERSON", "hub.not_known", "")),
            PinResult::CannotCheck | PinResult::NotHub => return None,
        })
    }

    // ── Tills ───────────────────────────────────────────────────────────────

    /// The till the shop knows the signed-in person to have open, on whichever
    /// device: what stands behind "You already have a till open". Someone who
    /// may closes it from here (`force_close_till_approved`) and goes on.
    pub(crate) fn hub_till_of_mine(&self) -> Option<String> {
        let hub = self.hub_running()?;
        let me = PersonId::new(self.current_session()?.user_id.to_lowercase());
        hub.with(|r| {
            let tills = &r.node().state().tills;
            let mine = |t: &madar_hub::state::TillView| t.open && t.person.as_ref() == Some(&me);
            tills
                .iter()
                .find(|(_, t)| mine(t))
                .map(|(id, _)| id.to_string())
        })
    }

    /// A till is opened where the main device cannot be asked, because the hub
    /// does not run here: opened all the same, and recorded.
    pub(crate) fn hub_opens_alone(&self) -> bool {
        self.hub_on() && self.hub_running().is_none()
    }

    /// What a closing till says beside it, where the branch has a hub and this
    /// close is not a plain one: no main device in reach, or a payment in the
    /// till that is not finished. A close is never held back by either.
    pub(crate) fn hub_closes_past(&self, till_id: &str) -> Option<Value> {
        if !self.hub_on() {
            return None;
        }
        let Some(hub) = self.hub_running() else {
            return Some(past_hub("no_main_device", None, None));
        };
        let till = till_key(till_id);
        let (alone, card, bill) = hub.with(|r| {
            let n = r.node();
            let mut card = false;
            let mut bill = false;
            for b in n.state().bills.values() {
                for c in b.claims.values() {
                    if c.till.as_ref() == Some(&till) && !c.status.is_finished() {
                        bill = true;
                        card |= c.card_started;
                    }
                }
            }
            (n.hub().is_none(), card, bill)
        });
        let why = if card {
            "card_unknown"
        } else if bill {
            "other"
        } else if alone {
            "no_main_device"
        } else {
            return None;
        };
        Some(past_hub(why, None, None))
    }

    /// Close someone else's till through the shop's own devices: it needs no
    /// internet, and the server books it when it hears of it.
    pub(crate) async fn hub_force_close_till(
        &self,
        till_id: &str,
        reason: &str,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        let closed_at = self.corrected_now();
        // A till is closed for someone once.
        let id = format!("{till_id}:force-close");
        let mut payload = serde_json::json!({
            "till_id": till_id,
            "request": { "id": queued_as(&id).to_string(), "reason": reason,
                         "closed_at": crate::time_compat::serde_text(closed_at) },
        });
        if let Some(a) = approval {
            payload["approval"] = crate::approvals::approval_wire(a);
        }
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let asked = Asked {
            op: NewOutboxOp {
                id: id.clone(),
                op_type: FORCE_CLOSE_OP.into(),
                idempotency_key: id,
                payload: payload.to_string(),
                event_at: closed_at.rfc3339(),
                depends_on_seq: self.store.live_seq_of(till_id)?,
                user_id,
                clock_offset_ms,
                till_id: Some(till_id.to_string()),
                device_id: Some(self.lan_device_id()),
                ..Default::default()
            },
            facts: None,
            what: What::ForceCloseTill {
                till_id: till_id.to_string(),
            },
        };
        let act = AskAct::ForceCloseTill {
            till: till_key(till_id),
        };
        let key = format!("force-close:{till_id}");
        match self
            .hub_ask_first(&key, act, true, &asked, approval)
            .await?
        {
            Gate::Done => Ok(()),
            Gate::Go(going) => {
                self.hub_commit(&asked, going)?;
                self.force_closed_here(till_id)
            }
        }
    }

    // ── Voids and refunds ───────────────────────────────────────────────────

    /// Before a line comes off a shared bill: `asked` is the queued void.
    pub(crate) async fn hub_ask_void_line(
        &self,
        ticket_id: &str,
        item_id: &str,
        asked: &Asked,
        approval: Option<&ApprovalView>,
    ) -> Result<Gate, CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(Gate::Go(None));
        };
        let bill = self.hub_bill_named(ticket_id)?;
        self.hub_bring_in(&hub, ticket_id);
        let Some(line) = self.hub_line(ticket_id, item_id) else {
            return Err(self.hub_bill_changed());
        };
        let key = format!("void-line:{line}");
        let act = AskAct::VoidLine { bill, line };
        self.hub_ask_first(&key, act, false, asked, approval).await
    }

    /// Before a shared bill is voided.
    pub(crate) async fn hub_ask_void_bill(
        &self,
        ticket_id: &str,
        reason: &str,
        asked: &Asked,
        approval: Option<&ApprovalView>,
    ) -> Result<Gate, CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(Gate::Go(None));
        };
        let bill = self.hub_bill_named(ticket_id)?;
        self.hub_bring_in(&hub, ticket_id);
        let key = format!("void-bill:{bill}");
        let act = AskAct::VoidBill {
            void: self.hub_void_id(&hub, &key, &asked.op.id),
            bill,
            reason: reason.to_string(),
        };
        self.hub_ask_first(&key, act, true, asked, approval).await
    }

    /// This press of Void on a sale: the one asked for before with no answer, or
    /// a new one. Two tills never say the same: only one of them may hand the
    /// money back. The act that is queued says it too, so the log and the server
    /// know which void it is. `None`: it was allowed and queued since, and
    /// whoever pressed never heard.
    pub(crate) fn hub_sale_void_id(&self, okey: &str) -> Option<EventId> {
        if self.hub_running().is_none() {
            let own = madar_hub::cloud::void_name(okey, &self.lan_device_id());
            return Some(EventId::new(own));
        }
        let key = &*format!("void-sale:{okey}");
        match self.hub_before(key) {
            Before::Done => None,
            Before::Asked(AskAct::VoidSale { void, .. }) => Some(void),
            // Over the main device's no: the same, or a manager's word for it
            // would have to be given again.
            Before::Nothing if lock(&self.hub.running.unconfirmed).contains_key(key) => {
                let held = lock(&self.hub.running.unconfirmed);
                held.get(key).map(|(void, _)| void.clone())
            }
            _ => Some(EventId::new(uuid::Uuid::new_v4().to_string())),
        }
    }

    /// The id of this very void of a bill: the one asked for before with no
    /// answer; a new one when the shop has had this void and it is over (the
    /// bill was brought back).
    fn hub_void_id(&self, hub: &Shared, key: &str, op_id: &str) -> EventId {
        if let Before::Asked(AskAct::VoidBill { void, .. }) = self.hub_before(key) {
            return void;
        }
        let id = queued_as(op_id).to_string();
        let had = hub.with(|r| {
            let id = OpId::new(format!("bill-void:{id}"));
            r.node().ledger().get(&id).is_some()
        });
        EventId::new(if had {
            uuid::Uuid::new_v4().to_string()
        } else {
            id
        })
    }

    /// The bill was voided here before and brought back since: what its next
    /// void is queued under. The first one's row may still be in the queue.
    pub(crate) fn hub_void_again(&self, ticket_id: &str, op_id: String) -> String {
        let Some(hub) = self.hub_running() else {
            return op_id;
        };
        let bill = self.hub_bill_key(ticket_id);
        let id = OpId::new(format!("bill-void:{}", queued_as(&op_id)));
        let back = hub.with(|r| {
            let open = r.node().state().bill(&bill).is_some_and(|b| b.is_open());
            open && r.node().ledger().get(&id).is_some()
        });
        if back {
            format!("{op_id}:{}", uuid::Uuid::new_v4())
        } else {
            op_id
        }
    }

    /// Before a sale is voided; `okey` is the sale's own key.
    pub(crate) async fn hub_ask_void_sale(
        &self,
        okey: &str,
        void: EventId,
        reason: &str,
        asked: &Asked,
        approval: Option<&ApprovalView>,
    ) -> Result<Gate, CoreError> {
        self.hub_question_first(okey)?;
        if self.hub_or_wait()?.is_none() {
            return Ok(Gate::Go(None));
        }
        self.hub_follow();
        let key = format!("void-sale:{okey}");
        // A table's sale: the payment that goes back with it. A refund of the
        // same money is refused from then on.
        let made = self
            .hub_payments_of(okey)
            .into_iter()
            .find(|(_, sale)| *sale);
        let anyway = lock(&self.hub.running.unconfirmed)
            .get(&key)
            .is_some_and(|(_, over)| over.is_some());
        let act = AskAct::VoidSale {
            void: void.clone(),
            sale: SaleId::new(okey.to_lowercase()),
            reason: reason.to_string(),
            of: made.map(|(p, _)| (self.hub_bill_of_sale(okey), p.payment)),
            // What is about to leave: another till may have voided an item of it
            // that nobody here heard of. Nothing of it went back that is known.
            amount: self.whole_void_amount(okey)?,
            anyway,
        };
        let gate = self.hub_ask_first(&key, act, true, asked, approval).await;
        let mut held = lock(&self.hub.running.unconfirmed);
        match &gate {
            Err(CoreError::Forbidden { resource, .. }) if resource == VOID_UNCONFIRMED => {
                held.insert(key, (void, None));
            }
            // Not asked yet, or not heard: what the person said stands.
            Err(CoreError::Forbidden { resource, .. }) if resource != HUB_SALE_VOIDED => {}
            _ => {
                held.remove(&key);
            }
        }
        gate
    }

    /// Before units of a sale are voided: the right to void it, as for all of
    /// it. `units` is empty where its lines are not known here: all that is left.
    pub(crate) async fn hub_ask_void_lines(
        &self,
        key: &str,
        okey: &str,
        (void, till, amount): (&str, &str, i64),
        mut units: Vec<madar_hub::SaleUnits>,
        asked: &Asked,
        approval: Option<&ApprovalView>,
    ) -> Result<Gate, CoreError> {
        self.hub_question_first(okey)?;
        if self.hub_or_wait()?.is_none() {
            return Ok(Gate::Go(None));
        }
        self.hub_follow();
        let back = self.hub_payment_back(okey, None)?;
        if units.is_empty() {
            units.push(madar_hub::SaleUnits {
                line: madar_hub::SaleLineId::new("all"),
                quantity: 1,
                of: 1,
            });
        }
        let held_as = void_lines_of(okey);
        let anyway = lock(&self.hub.running.unconfirmed)
            .get(&held_as)
            .is_some_and(|(_, over)| over.is_some());
        let void = EventId::new(void.to_lowercase());
        let act = AskAct::VoidLines {
            void: void.clone(),
            sale: SaleId::new(okey.to_lowercase()),
            units,
            amount,
            till: Some(till_key(till)),
            of: back.map(|b| (self.hub_bill_of_sale(okey), b.payment)),
            anyway,
        };
        let gate = self.hub_ask_first(key, act, true, asked, approval).await;
        let mut held = lock(&self.hub.running.unconfirmed);
        match &gate {
            Err(CoreError::Forbidden { resource, .. }) if resource == VOID_UNCONFIRMED => {
                held.insert(held_as, (void, None));
            }
            // Not asked yet, or not heard: what the person said stands.
            Err(_) => {}
            Ok(_) => {
                held.remove(&held_as);
            }
        }
        gate
    }

    /// The person asked the guest about a void another device was allowed and
    /// never confirmed: what the envelope of the void made here says of it, for
    /// the owner.
    pub(crate) fn hub_overruled(&self, okey: &str) -> Option<Value> {
        self.hub_overruled_as(&format!("void-sale:{okey}"))
    }

    /// The same of a void of some of its items.
    pub(crate) fn hub_lines_overruled(&self, okey: &str) -> Option<Value> {
        self.hub_overruled_as(&void_lines_of(okey))
    }

    fn hub_overruled_as(&self, key: &str) -> Option<Value> {
        if !self.hub_on() {
            return None;
        }
        let by = lock(&self.hub.running.unconfirmed).get(key)?.1.clone()?.by;
        let words = self.hub_words("hub.void_no_money", &by);
        Some(past_hub("other", Some(words), None))
    }

    /// See [`MadarCore::hub_void_anyway`].
    fn hub_overrule(&self, okey: &str, money_back: bool) {
        let by = match self.hub_unconfirmed(okey, &[]) {
            Some(theirs) => self.hub_device_name(&theirs.by),
            None => self.hub_words("hub.another_device", ""),
        };
        let mut held = lock(&self.hub.running.unconfirmed);
        for key in [format!("void-sale:{okey}"), void_lines_of(okey)] {
            if let Some((_, over)) = held.get_mut(&key) {
                *over = Some(Overruled {
                    money_back,
                    by: by.clone(),
                });
            }
        }
    }

    /// The void of `okey` another device was allowed and never confirmed, as the
    /// shop's log has it: of the whole sale, or else of some items, of `picked`
    /// first.
    fn hub_unconfirmed(&self, okey: &str, picked: &[String]) -> Option<Theirs> {
        let now = self.corrected_now_ms();
        let sale = SaleId::new(okey.to_lowercase());
        let of = self
            .hub_payments_of(okey)
            .into_iter()
            .find(|(_, sale)| *sale)
            .map(|(p, _)| (self.hub_bill_of_sale(okey), p.payment));
        let theirs = |r: &madar_hub_run::Run| {
            let log = r.node().ledger();
            if let Some(by) = madar_hub::asks::unconfirmed(log, &sale, now) {
                let voids = log.ops().filter_map(|op| match &op.body {
                    OpBody::SaleVoided {
                        void,
                        sale: on,
                        by: Some(whose),
                        at,
                        ..
                    } if *on == sale && *whose == by => Some((*at, void)),
                    _ => None,
                });
                let (at, void) = voids.max()?;
                return Some(Theirs {
                    void: void.to_string(),
                    till: till_of(r, &by, at),
                    items: None,
                    by,
                });
            }
            let lost = madar_hub::parts::lost(log, &sale, of.as_ref(), now);
            let mut all = log.ops().filter_map(|op| match &op.body {
                OpBody::Refunded {
                    refund,
                    units,
                    amount,
                    void: Some(void),
                    ..
                }
                | OpBody::SaleRefunded {
                    refund,
                    units,
                    amount,
                    void: Some(void),
                    ..
                } if lost.contains_key(refund) => Some(Theirs {
                    void: refund.to_string(),
                    till: void.till.clone().or_else(|| till_of(r, &void.by, void.at)),
                    items: Some((units.clone(), *amount)),
                    by: void.by.clone(),
                }),
                _ => None,
            });
            let first = all.next()?;
            let same = |t: &Theirs| {
                let units = t.items.iter().flat_map(|(units, _)| units);
                let mut lines = units.map(|u| u.line.as_str());
                lines.any(|l| picked.iter().any(|p| p.eq_ignore_ascii_case(l)))
            };
            if same(&first) {
                return Some(first);
            }
            Some(all.find(|t| same(t)).unwrap_or(first))
        };
        self.hub_running()?.with(|r| theirs(r))
    }

    /// The guest had the money back from another device, the person says: that
    /// device's void is what is booked, by its own name and out of its own
    /// drawer, so that its late copy is the same act. `picked`: the items this
    /// press is about.
    pub(crate) fn hub_theirs(&self, okey: &str, picked: &[String]) -> Option<Theirs> {
        if !self.hub_on() {
            return None;
        }
        let had = {
            let held = lock(&self.hub.running.unconfirmed);
            [format!("void-sale:{okey}"), void_lines_of(okey)]
                .iter()
                .filter_map(|key| held.get(key)?.1.as_ref())
                .any(|over| over.money_back)
        };
        if !had {
            return None;
        }
        let theirs = self.hub_unconfirmed(okey, picked);
        if theirs.is_none() {
            // Confirmed meanwhile: this press is one like any other.
            self.hub_theirs_done(okey);
        }
        theirs
    }

    /// What the person said of a void nobody confirmed is dealt with.
    pub(crate) fn hub_theirs_done(&self, okey: &str) {
        let mut held = lock(&self.hub.running.unconfirmed);
        held.remove(&format!("void-sale:{okey}"));
        held.remove(&void_lines_of(okey));
    }

    /// What the owner reads beside a void booked for the device that never
    /// confirmed it: whose word it is, and what nobody could tell.
    pub(crate) fn hub_theirs_past(&self, theirs: &Theirs) -> Value {
        let by = self.hub_device_name(&theirs.by);
        let mut words = vec![self.hub_words("hub.void_had_money", &by)];
        words.push(match theirs.till {
            Some(_) => self.hub_words("hub.void_their_drawer", &by),
            None => self.hub_words("hub.void_drawer_unknown", &by),
        });
        if theirs.items.is_some() {
            words.push(self.hub_words("hub.void_ways_assumed", &by));
        }
        past_hub("other", Some(words.join(" ")), None)
    }

    /// The id of this very refund at an earlier press that was never answered:
    /// the same again, or the shop's log counts two. `None`: a new one.
    /// `Err(())`: it was allowed after all, and is queued.
    pub(crate) fn hub_refund_id(&self, key: &str) -> Result<Option<uuid::Uuid>, ()> {
        match self.hub_before(key) {
            Before::Done => Err(()),
            Before::Nothing => Ok(None),
            Before::Asked(AskAct::Refund { refund, .. } | AskAct::RefundSale { refund, .. }) => {
                Ok(uuid::Uuid::parse_str(refund.as_str()).ok())
            }
            Before::Asked(AskAct::VoidLines { void, .. }) => {
                Ok(uuid::Uuid::parse_str(void.as_str()).ok())
            }
            Before::Asked(_) => Ok(None),
        }
    }

    /// The bill a sale was made from, by the name the shop's log has for it. A
    /// sale with no bill is named as it is.
    pub(crate) fn hub_bill_of_sale(&self, okey: &str) -> BillId {
        let own = self.hub_bill_key(okey);
        let Some(hub) = self.hub_running() else {
            return own;
        };
        let row = self
            .store
            .with_conn(|c| ledger::local::stored_raw(c, ledger::T_ORDER, okey))
            .ok()
            .flatten()
            .unwrap_or_default();
        let mut names = vec![own.clone()];
        for named in ["open_ticket_key", "open_ticket_id"] {
            names.extend(ledger::s(&row, named).map(|k| self.hub_bill_key(k)));
        }
        names.retain(|b| hub.with(|r| r.node().state().bill(b).is_some()));
        names.into_iter().next().unwrap_or(own)
    }

    /// The payments of a sale, what is left of each, and whether it made the
    /// sale: a bill two tills were paid for has one sale, and what the other
    /// took is money in its drawer. The server decides it for good; the sale's
    /// own till is the best this device knows. The void of a sale gave its own
    /// payment back.
    fn hub_payments_of(&self, okey: &str) -> Vec<(madar_hub::PaymentLeft, bool)> {
        let Some(hub) = self.hub_running() else {
            return Vec::new();
        };
        self.hub_follow();
        let bill = self.hub_bill_of_sale(okey);
        let row = self
            .store
            .with_conn(|c| ledger::stored(c, ledger::T_ORDER, okey))
            .ok()
            .flatten();
        let voided = self.hub_sale_is_voided(okey);
        let sold_on = row
            .filter(|r| r.srv_raw.is_some())
            .and_then(|r| ledger::s(&r.raw, "till_id").map(till_key));
        hub.with(|r| {
            let Some(bill) = r.node().state().bill(&bill) else {
                return Vec::new();
            };
            let first = |on_its_till: bool| {
                let all = bill.payments.iter();
                all.filter(|(_, p)| !on_its_till || p.till == sold_on)
                    .min_by_key(|(id, p)| (p.at, (*id).clone()))
                    .map(|(id, _)| id.clone())
            };
            let made = sold_on
                .as_ref()
                .and_then(|_| first(true))
                .or_else(|| first(false));
            let left = bill.payments_left();
            let of = |id: &PaymentId| left.iter().find(|p| p.payment == *id).map_or(0, |p| p.left);
            bill.payments
                .iter()
                .map(|(id, view)| {
                    let sale = made.as_ref() == Some(id);
                    let payment = madar_hub::PaymentLeft {
                        payment: id.clone(),
                        view: view.clone(),
                        left: if sale && voided { 0 } else { of(id) },
                    };
                    (payment, sale)
                })
                .collect()
        })
    }

    pub(crate) fn hub_sale_is_voided(&self, okey: &str) -> bool {
        self.store
            .with_conn(|c| ledger::stored(c, ledger::T_ORDER, okey))
            .ok()
            .flatten()
            .is_some_and(|r| {
                ledger::s(&r.raw, "status") == Some("voided")
                    || ledger::s(&r.raw, "all_voided_at").is_some()
            })
    }

    /// The payment a refund of this sale gives back, and the drawer it leaves:
    /// the one there is, or the one the person picked (`named`). `None`: the
    /// shop's log has no payment of it, or the branch has no hub.
    pub(crate) fn hub_payment_back(
        &self,
        okey: &str,
        named: Option<&str>,
    ) -> Result<Option<PaymentBack>, CoreError> {
        if self.hub_or_wait()?.is_none() {
            return Ok(None);
        }
        let all = self.hub_payments_of(okey);
        let left = all.iter().filter(|(p, _)| p.left > 0).count();
        let several = all.len() > 1;
        // Of one with nothing left the main device says no; unless this very
        // refund was allowed and nobody here heard it.
        let picked = match named {
            Some(id) => all.into_iter().find(|(p, _)| p.payment.as_str() == id),
            None if left > 1 => {
                return Err(self.hub_error("PICK_PAYMENT", "hub.pick_payment", ""));
            }
            None => all.into_iter().max_by_key(|(p, _)| (p.left > 0, p.view.at)),
        };
        let Some((p, sale)) = picked else {
            return match named {
                Some(_) => Err(self.hub_bill_changed()),
                None => Ok(None),
            };
        };
        // The void gave it back already. The main device has no word for that:
        // it knows the bill's payments, not which of them the sale was.
        if sale && self.hub_sale_is_voided(okey) {
            return Err(self.hub_no(&Refusal::SaleVoided));
        }
        // One payment: the money leaves this till's drawer, as ever.
        let till = p.view.till.filter(|_| several || !sale);
        Ok(Some(PaymentBack {
            payment: p.payment,
            till: till
                .filter(|t| self.hub_till_is_open(t))
                .map(|t| t.to_string()),
            extra: !sale,
        }))
    }

    fn hub_till_is_open(&self, till: &TillId) -> bool {
        let hub = self.hub_running();
        hub.is_some_and(|hub| {
            hub.with(|r| r.node().state().tills.get(till).is_some_and(|t| t.open))
        })
    }

    /// How a payment was made, as the settle that took it said.
    fn hub_method_of(&self, payment: &PaymentId) -> Option<String> {
        self.hub_running()?.with(|r| {
            let acts = r.node().ledger().ops();
            acts.filter_map(|op| madar_hub::cloud::HubAct::of(&op.body))
                .filter(|act| act.payment.as_ref() == Some(payment))
                .find_map(|act| {
                    let method = act.envelope.get("request")?.get("payment_method")?;
                    method.as_str().map(str::to_string)
                })
        })
    }

    /// Before money is given back on a paid bill or a sale.
    pub(crate) async fn hub_ask_refund(
        &self,
        key: &str,
        okey: &str,
        back: Option<&PaymentBack>,
        (refund, amount): (&str, i64),
        asked: &Asked,
        approval: Option<&ApprovalView>,
    ) -> Result<Gate, CoreError> {
        self.hub_question_first(okey)?;
        if self.hub_or_wait()?.is_none() {
            return Ok(Gate::Go(None));
        }
        self.hub_follow();
        let refund = RefundId::new(refund.to_lowercase());
        let bill = self.hub_bill_of_sale(okey);
        // By line: which items, so that another till cannot give them back too.
        let picked = match &asked.what {
            crate::hub_ask::What::Refund { row } => row.get("lines"),
            crate::hub_ask::What::GiveBack { rows } => {
                rows.first().and_then(|(_, r)| r.get("lines"))
            }
            _ => None,
        };
        let units = match picked.and_then(Value::as_array) {
            Some(lines) if !lines.is_empty() => {
                let sale = ledger::views::order_full(&self.store, okey)?;
                let items = sale.map(|o| o.items).unwrap_or_default();
                sale_units(lines, |id| {
                    let sold = items.iter().find(|it| it.id.to_string() == id)?;
                    Some(i64::from(sold.quantity))
                })
            }
            _ => Vec::new(),
        };
        let act = match back.map(|b| b.payment.clone()) {
            Some(payment) => AskAct::Refund {
                refund,
                bill,
                payment,
                amount,
                units: units.clone(),
            },
            None => AskAct::RefundSale {
                refund,
                sale: SaleId::new(okey.to_lowercase()),
                amount,
                units,
            },
        };
        self.hub_ask_first(key, act, true, asked, approval).await
    }

    // ── Charging ────────────────────────────────────────────────────────────

    /// A bill opened before the shop had a hub, or that no device here sent, and
    /// what the server took off one.
    fn hub_bring_in(&self, hub: &Shared, ticket_id: &str) {
        self.hub_follow();
        if let Some(bill) = self.hub_brought(ticket_id) {
            if let Err(why) = hub.with(|r| r.bring_in(&bill)) {
                self.push_diag("warn", format!("hub: bring in {why:?}"));
            }
        }
        if let Some(row) = self.hub_ticket_row(ticket_id) {
            self.hub_lines_off(hub, &self.hub_bill_key(ticket_id), &row);
        }
    }

    /// The lines the server took off a bill, off the log's too.
    fn hub_lines_off(&self, hub: &Shared, bill: &BillId, row: &Value) {
        let off = voided_lines(row);
        if off.is_empty() {
            return;
        }
        let wrote = hub.with(|r| {
            let Some(b) = r.node().state().bill(bill) else {
                return Ok(());
            };
            let new: Vec<OpBody> = off
                .into_iter()
                .filter(|l| b.lines.get(l).is_some_and(|v| v.added && !v.cancelled))
                .map(|line| OpBody::LineOffByServer {
                    bill: bill.clone(),
                    line,
                })
                .collect();
            if new.is_empty() {
                Ok(())
            } else {
                r.record(new)
            }
        });
        if let Err(why) = wrote {
            self.push_diag("warn", format!("hub: lines off {why:?}"));
        }
    }

    /// What the server did by itself (from the dashboard, or by an old till),
    /// written into the shop's log: tills it closed and lines it took off, by
    /// the rows this device holds. After every pull, and at a start.
    pub(crate) fn hub_read_feed(&self) {
        let (Some(hub), Some(branch)) = (self.hub_running(), self.bound_branch()) else {
            return;
        };
        self.hub_follow();
        let (tills, bills) = hub.with(|r| {
            let s = r.node().state();
            let tills = s.tills.iter().filter(|(_, t)| t.open);
            let bills = s.bills.iter().filter(|(_, b)| b.is_open());
            (
                tills.map(|(id, _)| id.clone()).collect::<Vec<_>>(),
                bills.map(|(id, _)| id.clone()).collect::<Vec<_>>(),
            )
        });
        let over: Vec<OpBody> = tills
            .into_iter()
            .filter(|t| {
                let row = crate::sync_pull::row_of(&self.store, &branch, "till", t.as_str());
                let ended = |row: &Value| {
                    let set = |k: &str| row.get(k).is_some_and(|v| !v.is_null());
                    set("closed_at") || set("force_closed_at")
                };
                row.as_ref().is_some_and(ended)
            })
            .map(|till| OpBody::TillOverByServer { till })
            .collect();
        if !over.is_empty() {
            if let Err(why) = hub.with(|r| r.record(over)) {
                self.push_diag("warn", format!("hub: tills over {why:?}"));
            }
        }
        for bill in bills {
            if let Some(row) = self.hub_ticket_row(bill.as_str()) {
                self.hub_lines_off(&hub, &bill, &row);
            }
        }
    }

    /// Switched on again: the bills the log still has open and the server does
    /// not were closed while it was off. This device pulled past the switch,
    /// which sent every open bill once more. What is not sent yet stays.
    fn hub_over_while_off(&self) {
        if !matches!(self.store.kv_get(K_WAS_OFF), Ok(Some(_))) {
            return;
        }
        let Some(hub) = self.hub_running() else {
            return;
        };
        let waiting = self.store.pending().unwrap_or_default();
        let at = self.corrected_now_ms();
        let me = DeviceId::new(self.lan_device_id());
        let gone: Vec<OpBody> = hub.with(|r| {
            let saved = r.node().saved();
            let unsent: BTreeSet<&BillId> = saved
                .ledger
                .entries()
                .filter(|(id, op)| {
                    op.stamp.author != me
                        && !madar_hub::ledger::is_confirmed(id, op, &saved.cloud_confirmed)
                })
                .filter_map(|(_, op)| op.body.bill())
                .collect();
            let bills = r.node().state().bills.iter();
            bills
                .filter(|(id, b)| {
                    b.is_open()
                        && !unsent.contains(id)
                        && !waiting.iter().any(|row| row.payload.contains(id.as_str()))
                        && self.hub_ticket_row(id.as_str()).is_none()
                })
                .map(|(id, b)| OpBody::BillEnded {
                    bill: id.clone(),
                    rounds: b.rounds.iter().cloned().collect(),
                    at,
                })
                .collect()
        });
        if gone.is_empty() || hub.with(|r| r.record(gone)).is_ok() {
            let _ = self.store.kv_delete(K_WAS_OFF);
        }
    }

    /// The bill's lines on the sheet are not the log's. The first time it is
    /// read again; still the same after that, the cashier goes on with the
    /// figure shown, and it is recorded: they are standing in front of the
    /// guest, and nothing here can say who is right.
    fn hub_differs(&self, bill: &BillId, shown: usize, log: usize) -> Result<(), CoreError> {
        let pull = self.bound_branch().and_then(|b| {
            let key = format!("{}{b}", crate::sync_pull::K_LAST_OK);
            self.store.kv_get(&key).ok().flatten()
        });
        let now = Differs {
            shown,
            log,
            pull,
            at_ms: self.corrected_now_ms(),
        };
        let mut differs = lock(&self.hub.running.differs);
        let online = self.current_session().is_some_and(|s| s.online);
        // A server that is there and does not answer holds nobody up for long.
        let long_ago =
            |b: &Differs| !(0..READ_AGAIN_MS).contains(&now.at_ms.saturating_sub(b.at_ms));
        let read_since = differs.get(bill).is_some_and(|b| {
            let read = !online || b.pull != now.pull || long_ago(b);
            b.shown == shown && b.log == log && read
        });
        if read_since {
            return Ok(());
        }
        // Said again before the pull came: the first one stands.
        differs
            .entry(bill.clone())
            .and_modify(|b| {
                if (b.shown, b.log) != (shown, log) {
                    *b = now.clone();
                }
            })
            .or_insert(now);
        drop(differs);
        self.hub_read_again();
        Err(self.hub_bill_changed())
    }

    // ── Going on without the main device ────────────────────────────────────

    /// A phone: it leaves the shop, so it is never the last word on a bill.
    fn hub_carried(&self) -> bool {
        self.hub_own().is_some_and(|o| {
            let list = o.directory();
            list.device(list.me())
                .is_some_and(|d| d.standing == madar_hub::Standing::Carried)
        })
    }

    /// A phone with no answer says which till to use: those that are open in the
    /// shop, as far as it heard.
    fn hub_charge_elsewhere(&self) -> CoreError {
        let own = self.hub_own();
        let list = own.as_ref().map(|o| o.directory());
        let stays = |d: &DeviceId| {
            let listed = list.as_ref().and_then(|l| l.device(d));
            listed.is_some_and(|d| {
                d.standing != madar_hub::Standing::Carried && !d.name.trim().is_empty()
            })
        };
        let tills: BTreeSet<DeviceId> = self.hub_running().map_or_else(BTreeSet::new, |hub| {
            hub.with(|r| {
                let state = r.node().state();
                let open: BTreeSet<&PersonId> = state
                    .tills
                    .values()
                    .filter(|t| t.open)
                    .filter_map(|t| t.person.as_ref())
                    .collect();
                let on = state.sessions.values().filter(|s| open.contains(&s.person));
                on.map(|s| s.device.clone()).filter(stays).collect()
            })
        });
        if tills.is_empty() {
            return self.hub_error("PHONE", "hub.charge_on_a_till", "");
        }
        let names: Vec<String> = tills.iter().map(|d| self.hub_device_name(d)).collect();
        self.hub_error("PHONE", "hub.charge_on", &names.join(" · "))
    }

    pub(crate) fn hub_ready(&self) -> bool {
        self.hub_running().is_some_and(|hub| {
            hub.with(|r| {
                let n = r.node();
                n.hub().is_some() && matches!(n.role(), Role::Hub { .. } | Role::Client { .. })
            })
        })
    }

    /// A manager let this till charge the bill by itself, for this sheet.
    fn hub_alone(&self, ticket_id: &str) -> bool {
        let Some((past, at)) = self.hub_past_at(ticket_id) else {
            return false;
        };
        let now = self.corrected_now_ms();
        past["why"] == "no_main_device" && now >= at && now - at < ALONE_MS
    }

    /// The bill was to be charged on a manager's word, and a main device is
    /// there again: it is asked before any money is taken, unless the person
    /// said they have this guest's money already.
    fn hub_ask_after_all(&self, ticket_id: &str) -> bool {
        self.hub_alone(ticket_id)
            && self.hub_ready()
            && !self.hub_took_alone(&self.hub_bill_key(ticket_id))
    }

    /// The person has this bill's money already, on a manager's word.
    pub(crate) fn hub_has_it_alone(&self, ticket_id: &str) -> bool {
        self.hub_alone(ticket_id) && self.hub_took_alone(&self.hub_bill_key(ticket_id))
    }

    fn hub_took_alone(&self, bill: &BillId) -> bool {
        let took = self.store.kv_get(&format!("{K_TOOK}{bill}")).ok().flatten();
        took.as_deref() == Some(TOOK_ALONE)
    }

    /// What was decided for `ticket_id` without the main device, for its
    /// queued settle (`past_hub`).
    pub(crate) fn hub_past_of(&self, ticket_id: &str) -> Option<Value> {
        self.hub_past_at(ticket_id).map(|(past, _)| past)
    }

    /// The same, and when it was decided.
    fn hub_past_at(&self, ticket_id: &str) -> Option<(Value, i64)> {
        if !self.hub_on() {
            return None;
        }
        let key = format!("{K_PAST}{}", self.hub_bill_key(ticket_id));
        let raw = self.store.kv_get(&key).ok()??;
        serde_json::from_str(&raw).ok()
    }

    fn hub_keep_past(&self, bill: &BillId, past: &Value) -> CoreResult<()> {
        let kept = serde_json::to_string(&(past, self.corrected_now_ms()))?;
        self.store.kv_put(&format!("{K_PAST}{bill}"), &kept)
    }

    /// The person signed in here is not on the main device's list (new today,
    /// and the shop has no internet): a manager's PIN lets them work on this
    /// device, and it is recorded.
    pub(crate) async fn hub_vouch(
        &self,
        reason: String,
        approval: &ApprovalView,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(());
        };
        let sp = self.session_parts()?;
        let person = PersonId::new(sp.user_id.to_lowercase());
        let on = madar_hub::claims::vouch_on(&person);
        let at = self.corrected_now();
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let id = uuid::Uuid::new_v4().to_string();
        let op = NewOutboxOp {
            id: id.clone(),
            op_type: LET_IN_OP.into(),
            idempotency_key: id.clone(),
            payload: serde_json::json!({
                "branch_id": sp.branch_id,
                "request": { "id": id, "approved_by": approval.approver_id, "reason": reason.trim() },
            })
            .to_string(),
            event_at: at.rfc3339(),
            user_id,
            clock_offset_ms,
            device_id: Some(self.lan_device_id()),
            ..Default::default()
        };
        // On disk before the PIN goes: the shop may say yes and nobody here
        // live to hear it.
        let given = approval.id.to_lowercase();
        let kept = LetIn {
            op,
            at_ms: self.corrected_now_ms(),
        };
        let key = format!("{K_LET_IN}{given}");
        self.store.kv_put(&key, &serde_json::to_string(&kept)?)?;
        self.hub_given(&hub, Act::VouchPerson, on, approval).await?;
        self.hub_queue_let_in()?;
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// Queue who was let in, once the shop's log has the manager's word.
    pub(crate) fn hub_queue_let_in(&self) -> CoreResult<()> {
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        for (key, kept) in self.store.kv_list_prefix(K_LET_IN)? {
            let kept: Option<LetIn> = serde_json::from_str(&kept).ok();
            let given = ApprovalId::new(&key[K_LET_IN.len()..]);
            let said = hub.with(|r| r.node().state().approvals.contains_key(&given));
            // No answer comes for it any more.
            let over = kept
                .as_ref()
                .is_none_or(|k| self.corrected_now_ms() - k.at_ms > PIN_KEPT_MS);
            if !said && !over {
                continue;
            }
            self.store.with_tx(|tx| {
                if let Some(k) = kept.as_ref().filter(|_| said) {
                    crate::store::enqueue_on(tx, &k.op)?;
                }
                tx.execute("DELETE FROM kv WHERE k = ?1", [&key])?;
                Ok(())
            })?;
        }
        Ok(())
    }

    /// Claim a bill for `till_id` before any money is taken: `collect` is what
    /// the sheet asks the guest for.
    /// `None` where the branch has no hub.
    pub(crate) async fn hub_claim(
        &self,
        ticket_id: &str,
        till_id: &str,
        collect: &tickets::TicketBillView,
        checked: bool,
    ) -> Result<Option<ClaimId>, CoreError> {
        // A manager let this till go on by itself. A main device that is back is
        // asked first, and its no is said on the sheet. The money may be in the
        // drawer already: once the person says so, a no does not stop the
        // booking, and the server shows both.
        if self.hub_alone(ticket_id) {
            if !self.hub_ready() {
                return Ok(None);
            }
            let bill = self.hub_bill_key(ticket_id);
            let word = format!("{K_PAST}{bill}");
            let past = self.store.kv_get(&word)?;
            let took = self.hub_took_alone(&bill);
            let asked = Box::pin(self.hub_claim_now(ticket_id, till_id, collect, checked)).await;
            if let (Err(_), Some(past)) = (&asked, past) {
                // The manager's word stands as long as it did.
                self.store.kv_put(&word, &past)?;
                if took {
                    self.store.kv_put(&format!("{K_TOOK}{bill}"), TOOK_ALONE)?;
                }
                if took || !self.hub_ready() {
                    return Ok(None);
                }
            }
            return asked;
        }
        let claim = self
            .hub_claim_now(ticket_id, till_id, collect, checked)
            .await;
        // A phone with nobody to ask says where the bill can be charged.
        if let Err(CoreError::Forbidden { resource, .. }) = &claim {
            if resource == "HUB_NOT_READY"
                && self.hub_carried()
                && self.hub_starting_seconds().is_none()
            {
                return Err(self.hub_charge_elsewhere());
            }
        }
        claim
    }

    async fn hub_claim_now(
        &self,
        ticket_id: &str,
        till_id: &str,
        collect: &tickets::TicketBillView,
        checked: bool,
    ) -> Result<Option<ClaimId>, CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(None);
        };
        let hub = &hub;
        let bill = self.hub_bill_named(ticket_id)?;
        self.hub_bring_in(hub, ticket_id);
        let till = till_key(till_id);
        // A till opened before the shop had a hub is told to it now.
        // Its row is queued or booked already, so there is nothing to lose here.
        let open = hub.with(|r| r.node().state().tills.get(&till).is_some_and(|t| t.open));
        if !open {
            let act = AskAct::OpenTill { till: till.clone() };
            self.hub_asked(act, None).await?;
        }
        let (goods, lines) = hub.with(|r| {
            r.node().state().bill(&bill).map_or((0, 0), |b| {
                let live = |l: &&madar_hub::state::LineView| l.added && !l.cancelled && !l.late;
                // A line taken off before it was brought in is worth nothing.
                let priced = b.lines.values().filter(live).filter(|l| l.amount != 0);
                (b.goods, priced.count())
            })
        });
        let shown = self.cached_ticket(ticket_id).map(|(_, view)| {
            let live = view.lines.iter().filter(|l| !l.voided);
            live.filter(|l| l.line_total_minor != 0).count()
        });
        // The sheet was opened on other lines than the shop's log has: a round
        // or a void it has not seen. A price that moved is not that.
        let Some(shown) = shown else {
            return Err(self.hub_bill_changed());
        };
        let differ = shown != lines;
        if differ {
            self.hub_differs(&bill, shown, lines)?;
        } else {
            lock(&self.hub.running.differs).remove(&bill);
        }
        let on_top = if collect.tax_inclusive {
            0
        } else {
            collect.tax_minor
        };
        let price = (goods > 0).then(|| {
            price_for(
                goods,
                collect.service_charge_minor,
                on_top,
                collect.total_minor,
            )
        });
        let who = self
            .hub_asker(hub, false)
            .ok_or_else(|| CoreError::Unauthenticated {
                detail: "not signed in".into(),
            })?;
        let sheet = Sheet {
            bill,
            till,
            amount: collect.total_minor,
            price,
            checked,
        };
        let bill = sheet.bill.clone();
        // What is remembered of an earlier try is over: this one decides.
        if hub.held(&bill).is_none() {
            self.hub_forget_taking(&bill);
        }
        // Money allowed to go back on it, and nobody said yet that it did: the
        // guest may still have paid. The cashier looks, and may go on.
        let waits = hub.with(|r| refund_waits(r, &bill));
        let asked = checked || hub.held(&bill).is_some();
        if let (Some(amount), false) = (waits, asked) {
            return Err(CoreError::Forbidden {
                resource: format!("{HUB_REFUSED}CHECK_FIRST"),
                action: self.hub_refund_waits(amount),
            });
        }
        let new = ClaimId::new(uuid::Uuid::new_v4().to_string());
        let far = self
            .hub_carried()
            .then(|| ThroughServer::new(self, &sheet.bill));
        let far = far.as_ref().map(|f| f as &dyn Far);
        let claim = hub
            .charge_from(&who, &sheet, new, request_id(), far)
            .await
            .map_err(|why| self.hub_no(&why))?;
        self.hub_remember_taking(&bill, &claim, sheet.amount, false);
        let past = format!("{K_PAST}{bill}");
        if differ {
            let said = past_hub("other", Some("figure_shown".into()), None);
            let _ = self.hub_keep_past(&bill, &said);
        } else if let Some(amount) = waits {
            let said = self.hub_words("hub.charged_over_refund", "");
            let said = said.replace("{amount}", &self.hub_money(amount));
            let _ = self.hub_keep_past(&bill, &past_hub("other", Some(said), None));
        } else {
            let _ = self.store.kv_delete(&past);
        }
        Ok(Some(claim))
    }

    /// An amount in the shop's currency, as a sentence says it.
    fn hub_money(&self, minor: i64) -> String {
        let currency = self.current_session().map(|s| s.currency_code);
        crate::receipt::money(minor, &currency.unwrap_or_default())
    }

    fn hub_refund_waits(&self, amount: i64) -> String {
        self.hub_words("hub.refund_waits", "")
            .replace("{amount}", &self.hub_money(amount))
    }

    fn hub_remember_taking(&self, bill: &BillId, claim: &ClaimId, amount: i64, card: bool) {
        if let Ok(raw) = serde_json::to_string(&(claim, amount, card)) {
            let _ = self.store.kv_put(&format!("{K_TAKING}{bill}"), &raw);
        }
    }

    fn hub_forget_taking(&self, bill: &BillId) {
        let _ = self.store.kv_delete(&format!("{K_TAKING}{bill}"));
        let _ = self.store.kv_delete(&format!("{K_PAST}{bill}"));
        let _ = self.store.kv_delete(&format!("{K_TOOK}{bill}"));
    }

    /// What this device remembers of taking the bill's money, whatever the log
    /// says of the claim since.
    fn hub_remembered(&self, bill: &BillId) -> Option<(ClaimId, i64, bool)> {
        let raw = self.store.kv_get(&format!("{K_TAKING}{bill}")).ok()??;
        serde_json::from_str(&raw).ok()
    }

    /// What was taken here under this very claim, says the person or the card
    /// machine: it is booked, whatever became of the bill.
    fn hub_has_its_money(&self, bill: &BillId, claim: &ClaimId, card: bool) -> bool {
        let took = self.store.kv_get(&format!("{K_TOOK}{bill}")).ok().flatten();
        card || took.as_deref() == Some(claim.as_str())
    }

    /// The claim is over in the log and nobody here said that money was taken:
    /// it was let go, or the bill was closed by another device. The sheet has to
    /// ask again before it takes anything.
    fn hub_claim_ended(&self, bill: &BillId) -> bool {
        let Some(hub) = self.hub_running() else {
            return false;
        };
        let Some((claim, _, card)) = self.hub_remembered(bill) else {
            return false;
        };
        if self.hub_has_its_money(bill, &claim, card) {
            return false;
        }
        hub.with(|r| {
            let Some(b) = r.node().state().bill(bill) else {
                return false;
            };
            let over = b.claims.get(&claim).is_some_and(|c| c.status.is_finished());
            over && !b.payments.contains_key(&PaymentId::of(&claim))
        })
    }

    /// The bill was given to this device, and nobody can say that it still is:
    /// the main device is out of reach, its yes through the internet ran out, or
    /// this app was started again. It has to be asked for again before money is
    /// taken. A card in the machine, or money the person said they have, is not
    /// asked about.
    fn hub_yes_is_over(&self, bill: &BillId) -> bool {
        let held = self.hub_running().and_then(|hub| hub.held(bill));
        let Some((claim, _, card)) = held.or_else(|| self.hub_remembered(bill)) else {
            return false;
        };
        !self.hub_has_its_money(bill, &claim, card)
            && !self
                .hub_running()
                .is_some_and(|hub| hub.with(|r| r.stands(&claim)))
    }

    /// The bill was paid or closed on another device while it was on a sheet
    /// here. Only the cashier knows whether this guest's money was taken too.
    pub(crate) fn hub_paid_elsewhere(&self, ticket_id: &str) -> Option<CoreError> {
        if !self.hub_on() {
            return None;
        }
        let bill = self.hub_bill_key(ticket_id);
        if !self.hub_claim_ended(&bill) {
            return None;
        }
        let by = self.hub_running()?.with(|r| {
            let b = r.node().state().bill(&bill)?;
            if b.is_open() {
                return None;
            }
            let paid = b.payments.values().map(|p| p.device.clone()).next_back();
            Some(paid)
        })?;
        let device = match by {
            Some(device) => self.hub_device_name(&device),
            None => self.hub_words("hub.another_device", ""),
        };
        Some(self.hub_error("PAID_ELSEWHERE", "hub.paid_elsewhere", &device))
    }

    /// The claim this device took the money of `ticket_id` under, and how much:
    /// whatever else is so by now, it was taken and is booked. `shown`: what the
    /// sheet collected; a sheet that shows something else (a discount changed)
    /// has to ask again, unless the card machine already has the first amount.
    /// So has one whose yes is over.
    pub(crate) fn hub_taken(&self, ticket_id: &str, shown: Option<i64>) -> Option<(ClaimId, i64)> {
        if !self.hub_on() {
            return None;
        }
        let bill = self.hub_bill_key(ticket_id);
        let held = self.hub_running().and_then(|hub| hub.held(&bill));
        if held.is_none() && self.hub_claim_ended(&bill) {
            return None;
        }
        // At the moment the money is taken: nobody can vouch for it any more.
        if self.hub_yes_is_over(&bill) {
            return None;
        }
        let (claim, amount, card) = held.or_else(|| self.hub_remembered(&bill))?;
        (card || shown.is_none_or(|s| s == amount)).then_some((claim, amount))
    }

    /// The payment of a settle that waits here under `op_id`, refused or not
    /// sent, when it is the money `asked` says. Another amount under its name
    /// would be taken for the first one.
    pub(crate) fn hub_payment_of_row(
        &self,
        op_id: &str,
        asked: &madar_api::models::SettleOpenTicketRequest,
    ) -> Option<String> {
        let rows = self.store.list_active().ok()?;
        let row = rows.iter().find(|r| r.id == op_id)?;
        let first: Value = serde_json::from_str(&row.payload).ok()?;
        let asked = serde_json::to_value(asked).ok()?;
        let same = crate::refused_bill::same_money(&asked, &first["request"])
            && match (&asked["total_amount"], &first["request"]["total_amount"]) {
                // One of them says no figure: the bill was off the board.
                (Value::Null, _) | (_, Value::Null) => true,
                (one, two) => one == two,
            };
        payment_of(&row.payload).filter(|_| same)
    }

    /// Money was taken here for a bill this till has a payment of already, and
    /// it is not that payment: another claim's, or on another word of a manager.
    pub(crate) fn hub_took_again(
        &self,
        ticket_id: &str,
        claim: Option<&ClaimId>,
        on_word: bool,
    ) -> CoreResult<bool> {
        if !self.hub_on() || (claim.is_none() && !on_word) {
            return Ok(false);
        }
        let Some((_, first)) = self.payment_of(ticket_id)? else {
            return Ok(false);
        };
        Ok(match claim {
            Some(claim) => first["payment_id"] != PaymentId::of(claim).as_str(),
            None => {
                let word = self.hub_past_of(ticket_id).map(|past| past["id"].clone());
                word.is_none_or(|id| first["past_hub"]["id"] != id)
            }
        })
    }

    /// The settle of `ticket_id` is queued.
    pub(crate) fn hub_booked(&self, ticket_id: &str) {
        if self.hub_on() {
            self.hub_forget_taking(&self.hub_bill_key(ticket_id));
        }
    }

    // ── Words ───────────────────────────────────────────────────────────────

    pub(crate) fn hub_words(&self, key: &str, device: &str) -> String {
        i18n::tr(&self.current_locale(), key).replace("{device}", device)
    }

    pub(crate) fn hub_error(&self, code: &str, key: &str, device: &str) -> CoreError {
        CoreError::Forbidden {
            resource: format!("{HUB_REFUSED}{code}"),
            action: self.hub_words(key, device),
        }
    }

    fn hub_bill_changed(&self) -> CoreError {
        CoreError::Validation {
            field: "bill_changed".into(),
            detail: self.hub_words("checkout.bill_changed", ""),
        }
    }

    /// What people call a device of the shop.
    pub(crate) fn hub_device_name(&self, device: &DeviceId) -> String {
        self.hub_own()
            .and_then(|o| o.directory().device(device))
            .map(|d| d.name)
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| self.hub_words("hub.another_device", ""))
    }

    /// The main device's no, as the person reads it.
    pub(crate) fn hub_no(&self, why: &Refusal) -> CoreError {
        let named = |d: &Option<DeviceId>| match d {
            Some(d) => self.hub_device_name(d),
            None => self.hub_words("hub.another_device", ""),
        };
        match why {
            Refusal::NotSaved => self.hub_error("NOT_SAVED", "hub.not_saved", ""),
            Refusal::NoHub
            | Refusal::Unreachable
            | Refusal::NotHub
            | Refusal::WrongGeneration
            | Refusal::Gathering
            | Refusal::Busy => self.hub_error("NOT_READY", "hub.not_ready", ""),
            // A manager's PIN can approve it: the sheets ask for one.
            Refusal::Person {
                why: PersonRefusal::NotAllowed | PersonRefusal::OverLimit,
            }
            | Refusal::ApprovalNeeded => CoreError::Forbidden {
                resource: "approval".into(),
                action: self.hub_words("approval.why_not_held", ""),
            },
            Refusal::Person { .. } => self.hub_error("PERSON", "hub.not_known", ""),
            Refusal::UnknownSession | Refusal::SignedOut | Refusal::SessionMismatch => {
                self.hub_error("PERSON", "hub.sign_in_again", "")
            }
            Refusal::Claimed { by } => self.hub_error("BEING_PAID", "hub.being_paid", &named(by)),
            Refusal::PaymentUnknown => {
                self.hub_error("PAYMENT_UNKNOWN", "hub.payment_unknown_short", "")
            }
            Refusal::CheckFirst { device } => self.hub_error(
                "CHECK_FIRST",
                "hub.check_first",
                &self.hub_device_name(device),
            ),
            Refusal::VersionMismatch { .. }
            | Refusal::PriceNeeded
            | Refusal::BadPrice { .. }
            | Refusal::PriceDiffers { .. }
            | Refusal::OverTotal { .. }
            | Refusal::BadAmount
            | Refusal::NoSuchLine => self.hub_bill_changed(),
            Refusal::BillNotOpen | Refusal::NoSuchBill | Refusal::ClaimFinished => {
                self.hub_error("BILL_CLOSED", "hub.bill_closed", "")
            }
            Refusal::NeedsTill | Refusal::NoSuchTill => {
                self.hub_error("NEEDS_TILL", "hub.needs_till", "")
            }
            Refusal::TillOpen { .. } => self.hub_error("TILL_OPEN", "hub.till_open", ""),
            Refusal::TillIsCharging { .. } => {
                self.hub_error("TILL_CHARGING", "hub.till_charging", "")
            }
            Refusal::NotYourTill => self.hub_error("NOT_YOUR_TILL", "hub.not_your_till", ""),
            Refusal::CardStarted => self.hub_error("CARD_STARTED", "hub.card_started", ""),
            Refusal::ReferenceNeeded => self.hub_error("REFERENCE", "hub.reference_needed", ""),
            Refusal::DeviceStillHere => self.hub_error("DEVICE_HERE", "hub.device_here", ""),
            Refusal::BillPaid | Refusal::VoidBelowPaid => {
                self.hub_error("PAID", "hub.refund_first", "")
            }
            Refusal::RefundTooBig { left } => {
                let currency = self
                    .current_session()
                    .map(|s| s.currency_code)
                    .unwrap_or_default();
                let left = crate::receipt::money(*left, &currency);
                CoreError::Forbidden {
                    resource: format!("{HUB_REFUSED}REFUND_TOO_BIG"),
                    action: self
                        .hub_words("hub.refund_too_big", "")
                        .replace("{amount}", &left),
                }
            }
            Refusal::UnitsGone { by: Some(by), .. } => {
                self.hub_error("ITEM_GONE", "hub.item_gone_by", &self.hub_device_name(by))
            }
            Refusal::UnitsGone { by: None, .. } => self.hub_error("ITEM_GONE", "hub.item_gone", ""),
            Refusal::HubTooOld => self.hub_error("TOO_OLD", "hub.too_old", ""),
            Refusal::SaleRefunded => CoreError::Validation {
                field: "order_id".into(),
                detail: self.hub_words("sync.err_order_refunded", ""),
            },
            Refusal::SaleVoided => self.hub_error("SALE_VOIDED", "hub.sale_voided", ""),
            Refusal::VoidUnconfirmed { device } => self.hub_error(
                "VOID_UNCONFIRMED",
                "hub.void_unconfirmed",
                &self.hub_device_name(device),
            ),
            _ => self.hub_error("REFUSED", "hub.refused", ""),
        }
    }

    /// The id the screens have `bill` under. Where the main device sends for the
    /// shop no answer of the server ties its id to the bill's own key here: the
    /// feed's row says both. Neither: the key, as the bill goes by until then.
    fn hub_bill_on_screen(&self, bill: &BillId) -> String {
        let known = self.server_ticket_id(bill.as_str());
        if known != bill.as_str() {
            return known;
        }
        let Some(branch) = self.bound_branch() else {
            return known;
        };
        let said = self.store.with_conn(|c| {
            use rusqlite::OptionalExtension;
            let found = c
                .prepare_cached(
                    "SELECT id FROM sync_rows WHERE branch_id=?1 AND type='open_ticket'
                        AND lower(json_extract(data,'$.client_key'))=?2",
                )?
                .query_row([branch.as_str(), bill.as_str()], |r| r.get(0))
                .optional()?;
            Ok(found)
        });
        said.ok().flatten().unwrap_or(known)
    }

    fn hub_bill_view(&self, bill: &BillId, now: Charging) -> HubBillView {
        let way = |w: Option<WayOut>| {
            w.map(|w| match w {
                WayOut::Release => "release".to_string(),
                WayOut::CheckMachine => "check_machine".to_string(),
            })
        };
        let mut view = HubBillView {
            bill_key: bill.to_string(),
            ticket_id: self.hub_bill_on_screen(bill),
            state: "free".into(),
            ..Default::default()
        };
        match now {
            Charging::Free => {}
            Charging::BeingPaid {
                by,
                here,
                card,
                way_out,
                ..
            } => {
                view.state = "being_paid".into();
                view.here = here;
                view.card = card;
                view.way_out = way(way_out);
                let name = self.hub_device_name(&by);
                let far = self
                    .hub_running()
                    .and_then(|hub| hub.with(|r| r.node().gone_in_ms(&by)));
                view.words = match far {
                    _ if here => self.hub_words("hub.being_paid_here", ""),
                    Some(ms) => {
                        let minutes = ((ms + 59_999) / 60_000).max(1).to_string();
                        let words = self.hub_words("hub.being_paid_far", &name);
                        words.replace("{minutes}", &minutes)
                    }
                    None => self.hub_words("hub.being_paid", &name),
                };
            }
            Charging::PaymentUnknown {
                by, here, way_out, ..
            } => {
                view.state = "payment_unknown".into();
                view.here = here;
                view.card = true;
                view.way_out = way(way_out);
                view.words = match by {
                    Some(by) if !here => {
                        self.hub_words("hub.payment_unknown", &self.hub_device_name(&by))
                    }
                    _ => self.hub_words("hub.payment_unknown_short", ""),
                };
            }
            Charging::CheckFirst { device } => {
                view.state = "check_first".into();
                view.words = self.hub_words("hub.check_first", &self.hub_device_name(&device));
            }
        }
        view
    }

    /// The claim a manager acts on: one whose device is gone.
    fn hub_lost_claim(&self, hub: &Shared, bill: &BillId) -> Result<ClaimId, CoreError> {
        match hub.charging(bill) {
            Charging::BeingPaid { claim, .. } | Charging::PaymentUnknown { claim, .. } => Ok(claim),
            Charging::Free | Charging::CheckFirst { .. } => Err(self.hub_bill_changed()),
        }
    }
}

// ── What the screens call ───────────────────────────────────────────────────

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// The main device now. All empty where the branch has no hub.
    pub fn hub_status(&self) -> HubStatusView {
        let Some(hub) = self.hub_running() else {
            if !self.hub_on() {
                return HubStatusView::default();
            }
            // Never as if there were none: bills are not charged as usual.
            return HubStatusView {
                is_on: true,
                problem: self.hub_words("hub.not_running", ""),
                ..Default::default()
            };
        };
        let (main, here, ready) = hub.with(|r| {
            let n = r.node();
            let main = n.hub().cloned();
            let here = main.as_ref() == Some(n.device());
            let ready =
                main.is_some() && matches!(n.role(), Role::Hub { .. } | Role::Client { .. });
            (main, here, ready)
        });
        HubStatusView {
            is_on: true,
            main_device: main.map(|d| self.hub_device_name(&d)),
            here,
            ready,
            problem: if self.device_credential().is_none() {
                self.hub_words("hub.no_credential", "")
            } else {
                String::new()
            },
        }
    }

    /// Seconds until this device has a main device or is it itself, for a
    /// countdown; `None` when it waits for nothing.
    pub fn hub_starting_seconds(&self) -> Option<u32> {
        let hub = self.hub_running()?;
        let ms = hub.with(|r| r.node().starting_ms())?;
        u32::try_from(ms.saturating_add(999) / 1_000).ok()
    }

    /// The open bills made by a round that came after its own bill was closed.
    pub(crate) fn hub_late_bills(&self) -> Vec<LateBill> {
        let Some(hub) = self.hub_running() else {
            return Vec::new();
        };
        let late = hub.with(|r| {
            let state = r.node().state();
            let open = state.bills.iter().filter(|(_, b)| b.is_open());
            let mut late = Vec::new();
            for (key, b) in open {
                let Some(after) = &b.after else { continue };
                late.push((
                    LateBill {
                        key: key.clone(),
                        rounds: b.rounds.iter().map(ToString::to_string).collect(),
                        table: b.table.as_ref().map(ToString::to_string),
                        came_after: None,
                        voided: state.bill(after).is_some_and(|b| b.void.is_some()),
                    },
                    after.clone(),
                ));
            }
            late
        });
        late.into_iter()
            .map(|(bill, after)| LateBill {
                came_after: self
                    .hub_ticket_row(after.as_str())
                    .and_then(|row| row.get("ticket_ref")?.as_str().map(str::to_string)),
                ..bill
            })
            .collect()
    }

    /// The open bills as the server last had them, for a device that is out of
    /// the shop's reach: each says when it last changed there, since the shop
    /// may know more. Nothing for a row that does not say.
    fn hub_bills_from_server(&self) -> Vec<HubBillView> {
        let Some(branch) = self.bound_branch() else {
            return Vec::new();
        };
        let locale = self.current_locale();
        crate::sync_pull::rows_of_type(&self.store, &branch, "open_ticket")
            .iter()
            .filter(|row| row["status"] == "open")
            .filter_map(|row| {
                let id = row.get("id")?.as_str()?;
                let at = row.get("updated_at")?.as_str()?;
                let time = timefmt::format(&self.store, at, timefmt::TimeStyle::Time, &locale);
                Some(HubBillView {
                    bill_key: row["client_key"].as_str().unwrap_or(id).to_string(),
                    ticket_id: id.to_string(),
                    state: "from_server".into(),
                    words: self
                        .hub_words("hub.last_updated", "")
                        .replace("{time}", &time),
                    ..Default::default()
                })
            })
            .collect()
    }

    /// Every bill someone is charging or whose payment must be looked at, and
    /// every one with a round nobody else has yet.
    pub fn hub_bills(&self) -> Vec<HubBillView> {
        let Some(hub) = self.hub_running() else {
            return Vec::new();
        };
        let (busy, waits, unsent, far) = hub.with(|r| {
            let n = r.node();
            let open = n.state().bills.iter().filter(|(_, b)| b.is_open());
            let (free, busy): (Vec<_>, Vec<_>) = open
                .map(|(id, _)| (id.clone(), n.charging(id)))
                .partition(|(_, c)| *c == Charging::Free);
            let waits = free.into_iter();
            let waits: Vec<(BillId, i64)> = waits
                .filter_map(|(id, _)| refund_waits(r, &id).map(|amount| (id, amount)))
                .collect();
            (busy, waits, self.hub_sending().unsent(n), n.out_of_reach())
        });
        let mut views: Vec<HubBillView> = Vec::new();
        for (id, letter) in unsent {
            let (state, words) = match letter {
                None => ("not_sent", "hub.not_sent"),
                Some(MailState::Waiting) => ("mail_waiting", "hub.mail_waiting"),
                Some(MailState::Refused) => ("mail_refused", "hub.mail_refused"),
                // The main device has it.
                Some(MailState::Taken) => continue,
            };
            // Who is charging it comes first.
            let said = busy.iter().map(|(b, _)| b);
            if said.chain(waits.iter().map(|(b, _)| b)).all(|b| *b != id) {
                let mut view = self.hub_bill_view(&id, Charging::Free);
                view.state = state.into();
                view.here = true;
                view.words = self.hub_words(words, "");
                views.push(view);
            }
        }
        if far {
            let said: BTreeSet<String> = views
                .iter()
                .map(|v| v.bill_key.clone())
                .chain(busy.iter().map(|(b, _)| b.to_string()))
                .chain(waits.iter().map(|(b, _)| b.to_string()))
                .collect();
            let old = self.hub_bills_from_server();
            views.extend(old.into_iter().filter(|v| !said.contains(&v.bill_key)));
        }
        views.extend(busy.into_iter().map(|(id, c)| self.hub_bill_view(&id, c)));
        views.extend(waits.into_iter().map(|(id, amount)| {
            let mut view = self.hub_bill_view(&id, Charging::Free);
            view.state = "check_first".into();
            view.words = self.hub_refund_waits(amount);
            view
        }));
        views
    }

    /// The Charge sheet opened: nobody else can charge this bill until it is
    /// paid or let go. The same figures the settle gets. `checked`: the cashier
    /// looked, after "may have taken payment". Nothing where there is no hub.
    /// `Some`: it is theirs, and this is to be read before the money is taken (a
    /// phone out of reach may have more for the bill).
    #[allow(clippy::too_many_arguments)]
    pub async fn hub_charge(
        &self,
        ticket_id: String,
        till_id: String,
        loyalty_redemptions: Vec<checkout::CheckoutRedemption>,
        discount_type: Option<String>,
        discount_value: Option<f64>,
        waive_service: bool,
        checked: bool,
    ) -> Result<Option<String>, CoreError> {
        if !self.hub_on() {
            return Ok(None);
        }
        if let Some(ended) = self.hub_paid_elsewhere(&ticket_id) {
            return Err(ended);
        }
        if self.cached_ticket(&ticket_id).is_none() {
            return Err(self.hub_bill_changed());
        }
        let collect = self
            .bill_with_rewards(
                ticket_id.clone(),
                loyalty_redemptions,
                discount_type.clone(),
                discount_value,
                waive_service,
            )?
            .unwrap_or_else(|| {
                self.estimated_bill(
                    &ticket_id,
                    discount_type.as_deref(),
                    discount_value,
                    waive_service,
                )
            });
        let claim = self
            .hub_claim(&ticket_id, &till_id, &collect, checked)
            .await;
        claim?;
        let Some(hub) = self.hub_running() else {
            return Ok(None);
        };
        let away = hub.may_be_missing(&self.hub_bill_key(&ticket_id));
        if away.is_empty() {
            return Ok(None);
        }
        let names: Vec<String> = away.iter().map(|d| self.hub_device_name(d)).collect();
        Ok(Some(
            self.hub_words("hub.may_have_more", &names.join(" · ")),
        ))
    }

    /// Charge a shared bill on this fixed till with no main device possible:
    /// "Another till may have taken this money." A manager's PIN and a reason,
    /// recorded; if another till did take it, both are booked and flagged. A
    /// phone never can: where to charge it instead is in the words.
    pub fn hub_charge_alone(
        &self,
        ticket_id: String,
        reason: String,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        if !self.hub_on() {
            return Ok(());
        }
        if self.hub_carried() {
            return Err(self.hub_charge_elsewhere());
        }
        // One came back, or is on its way: it decides.
        if self.hub_ready() || self.hub_starting_seconds().is_some() {
            return Err(self.hub_error("NOT_READY", "hub.not_ready", ""));
        }
        let reason = reason.trim().to_string();
        if reason.is_empty() {
            return Err(CoreError::Validation {
                field: "reason".into(),
                detail: self.hub_words("hub.say_why", ""),
            });
        }
        let cap = Cap::TillForceClose.key();
        let by = match &approval {
            Some(a) if a.capability == cap => Some(a.approver_id.clone()),
            _ if self.can(cap.to_string()) => self.current_session().map(|s| s.user_id),
            _ => {
                return Err(CoreError::Forbidden {
                    resource: "approval".into(),
                    action: self.hub_words("approval.why_not_held", ""),
                })
            }
        };
        let bill = self.hub_bill_key(&ticket_id);
        let past = past_hub("no_main_device", Some(reason), by);
        self.hub_keep_past(&bill, &past)
    }

    /// The bill on an open Charge sheet is still this device's to charge. `false`:
    /// its claim ended (a manager let it go, or another device closed the bill),
    /// and the sheet asks again before it takes anything. `true` where the
    /// branch has no hub.
    pub fn hub_still_mine(&self, ticket_id: String) -> bool {
        if !self.hub_on() {
            return true;
        }
        if self.hub_alone(&ticket_id) {
            return !self.hub_ask_after_all(&ticket_id);
        }
        let bill = self.hub_bill_key(&ticket_id);
        !self.hub_claim_ended(&bill) && !self.hub_yes_is_over(&bill)
    }

    /// The bill was given to this device and that is over, with nobody to ask:
    /// another till may have taken this guest's money since. What to say, and
    /// the person can answer that they have it already ([`Self::hub_took_it`]).
    /// `None` otherwise, and always where the branch has no hub.
    pub fn hub_ran_out(&self, ticket_id: String) -> Option<String> {
        if !self.hub_on() {
            return None;
        }
        if self.hub_alone(&ticket_id) {
            return self
                .hub_ask_after_all(&ticket_id)
                .then(|| self.hub_words("hub.ran_out", ""));
        }
        let bill = self.hub_bill_key(&ticket_id);
        (!self.hub_claim_ended(&bill) && self.hub_yes_is_over(&bill))
            .then(|| self.hub_words("hub.ran_out", ""))
    }

    /// The bill on an open Charge sheet is being asked for through the server:
    /// what to say meanwhile. The sheet can be left at any time. `None`
    /// otherwise, and where the branch has no hub.
    pub fn hub_asking(&self, ticket_id: String) -> Option<String> {
        self.hub_running()?;
        let bill = self.hub_bill_key(&ticket_id);
        self.hub_questions_asked()
            .is_asking(&bill)
            .then(|| self.hub_words("hub.asking_far", ""))
    }

    /// The bill on an open Charge sheet was given to this phone through the
    /// server: seconds left to take its money without asking again. It asks
    /// again by itself before that. `None`: no clock runs, and always where the
    /// branch has no hub.
    pub fn hub_yes_seconds(&self, ticket_id: String) -> Option<u32> {
        let hub = self.hub_running()?;
        let bill = self.hub_bill_key(&ticket_id);
        let ms = hub.with(|r| r.far_left_ms(&bill))?;
        u32::try_from(ms / 1_000).ok()
    }

    /// Two tills were paid for this sale's bill: which payment is given back?
    /// Shown as till, time and amount. One, once the sale's own is given back or
    /// the sale is voided: the other till's money is still in its drawer.
    /// Empty: there is nothing to pick, and always where the branch has no hub.
    pub fn hub_payments(&self, order_id: String) -> Vec<HubPaymentView> {
        if self.hub_running().is_none() {
            return Vec::new();
        }
        let okey = self.sale_key(&order_id);
        let mut left = self.hub_payments_of(&okey);
        left.retain(|(p, _)| p.left > 0);
        left.sort_by_key(|(p, _)| p.view.at);
        if left.len() < 2 && left.iter().all(|(_, sale)| *sale) {
            return Vec::new();
        }
        let locale = self.current_locale();
        left.into_iter()
            .map(|(p, sale)| {
                let at = madar_time::wire::from_unix_millis(p.view.at)
                    .unwrap_or(madar_time::OffsetDateTime::UNIX_EPOCH);
                let theirs = p.view.till.as_ref();
                let theirs = theirs.is_some_and(|t| self.hub_till_is_open(t));
                let drawer = if theirs {
                    p.view.device.clone()
                } else {
                    DeviceId::new(self.lan_device_id())
                };
                HubPaymentView {
                    method: self.hub_method_of(&p.payment).unwrap_or_default(),
                    drawer: self.hub_device_name(&drawer),
                    payment_id: p.payment.to_string(),
                    device: self.hub_device_name(&p.view.device),
                    time: timefmt::format(
                        &self.store,
                        &at.rfc3339(),
                        timefmt::TimeStyle::Time,
                        &locale,
                    ),
                    amount_minor: p.view.amount,
                    left_minor: p.left,
                    is_sale: sale,
                }
            })
            .collect()
    }

    /// More money was given back on this sale than was paid, or more was paid
    /// than the bill came to: two tills that did not hear each other, or a
    /// refund that was not given after all. What to tell the person, who can
    /// give what is too much back from here ([`Self::hub_payments`]). `None` otherwise, and
    /// always where the branch has no hub.
    pub fn hub_sale_warning(&self, order_id: String) -> Option<String> {
        let hub = self.hub_running()?;
        let okey = self.sale_key(&order_id);
        let bill = self.hub_bill_of_sale(&okey);
        let (twice, over) = hub.with(|r| {
            let state = r.node().state();
            let of_table = state.bill(&bill);
            let over = of_table.map_or(0, |b| match b.flags.contains(&madar_hub::Flag::OverPaid) {
                true => b.paid.saturating_sub(b.total),
                false => 0,
            });
            // A sale at the counter has no bill to flag.
            let counter = state.kitchen.sales.get(&SaleId::new(okey.to_lowercase()));
            let twice = of_table
                .is_some_and(|b| b.flags.contains(&madar_hub::Flag::GivenBackTwice))
                || counter.is_some_and(madar_hub::kitchen::SaleView::undone_twice);
            (twice, over)
        });
        if !twice && over > 0 && !self.hub_sale_is_voided(&okey) {
            let words = self.hub_words("hub.paid_too_much", "");
            return Some(words.replace("{amount}", &self.hub_money(over)));
        }
        twice.then(|| self.hub_words("hub.given_back_twice", ""))
    }

    /// "Till 2 was allowed to void this sale and hasn't confirmed it. Did the
    /// guest get the money back?" (`HUB_VOID_UNCONFIRMED`), answered. The next
    /// void of the sale goes over the main device's no, is booked, and the owner
    /// is told which it was.
    pub fn hub_void_anyway(&self, order_id: String, money_back: bool) {
        self.hub_overrule(&self.sale_key(&order_id), money_back);
    }

    /// "Paid on Till 2. Did you take this money too?" Yes: it is booked as it was
    /// taken, a second payment, and flagged.
    pub fn hub_took_it(&self, ticket_id: String) -> Result<(), CoreError> {
        if !self.hub_on() {
            return Ok(());
        }
        let bill = self.hub_bill_key(&ticket_id);
        if let (true, Some(past)) = (self.hub_alone(&ticket_id), self.hub_past_of(&ticket_id)) {
            // On a manager's word, which stands from now: it is booked with it.
            self.hub_keep_past(&bill, &past)?;
            return self.store.kv_put(&format!("{K_TOOK}{bill}"), TOOK_ALONE);
        }
        match self.hub_remembered(&bill) {
            Some((claim, ..)) => {
                if self.hub_ran_out(ticket_id).is_some() {
                    // Nobody could be asked: the server hears that too.
                    let said = past_hub("other", Some("yes_ran_out".into()), None);
                    self.hub_keep_past(&bill, &said)?;
                }
                self.store
                    .kv_put(&format!("{K_TOOK}{bill}"), claim.as_str())
            }
            None => Err(self.hub_bill_changed()),
        }
    }

    /// Money the main device allowed to go back, with nobody here to hear it:
    /// did they give it? Never booked before someone answers.
    pub fn hub_unfinished(&self) -> Vec<HubUnfinishedView> {
        self.hub_questions()
    }

    /// The answer to one of [`Self::hub_unfinished`]. `gave`: the money went
    /// back, so it is booked; `false`: it never did, and counts for nothing.
    pub fn hub_finish(&self, key: String, gave: bool) -> Result<(), CoreError> {
        self.hub_answer_question(&key, gave)
    }

    /// The guest's card is going into the machine. Refused when nobody can say
    /// any more that the bill is this device's: it asks again first.
    pub fn hub_card_started(&self, ticket_id: String) -> Result<(), CoreError> {
        // On a manager's word, with no main device: there is no claim to mark.
        if self.hub_alone(&ticket_id) {
            // Unless one is back: it is asked first.
            return if self.hub_ask_after_all(&ticket_id) {
                Err(self.hub_no(&Refusal::Unreachable))
            } else {
                Ok(())
            };
        }
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        let bill = self.hub_bill_key(&ticket_id);
        // The person has this money already: nothing to hold the bill for.
        if let Some((claim, _, card)) = self.hub_remembered(&bill) {
            if self.hub_has_its_money(&bill, &claim, card) && hub.held(&bill).is_none_or(|h| !h.2) {
                return Ok(());
            }
        }
        hub.card_started(&bill).map_err(|why| self.hub_no(&why))?;
        if let Some((claim, amount, card)) = hub.held(&bill) {
            self.hub_remember_taking(&bill, &claim, amount, card);
        }
        Ok(())
    }

    /// The sheet closed with nothing taken; `declined`: the card machine said
    /// no.
    pub fn hub_let_go(&self, ticket_id: String, declined: bool) -> Result<(), CoreError> {
        let Some(hub) = self.hub_running() else {
            if self.hub_on() {
                let key = format!("{K_PAST}{}", self.hub_bill_key(&ticket_id));
                let _ = self.store.kv_delete(&key);
            }
            return Ok(());
        };
        let why = if declined {
            ReleaseReason::Declined
        } else {
            ReleaseReason::Cancelled
        };
        let bill = self.hub_bill_key(&ticket_id);
        // Asked for through the server and not answered yet: nobody waits.
        self.hub_questions_asked().leave(&bill);
        match hub.let_go(&bill, why) {
            // Nothing was held: the main device had said no.
            Ok(()) | Err(Refusal::NoSuchClaim) => {
                self.hub_forget_taking(&bill);
                Ok(())
            }
            Err(why) => Err(self.hub_no(&why)),
        }
    }

    /// A manager lets a bill go whose device is gone, before any card payment.
    pub async fn hub_release_bill(
        &self,
        ticket_id: String,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(());
        };
        let claim = self.hub_lost_claim(&hub, &self.hub_bill_key(&ticket_id))?;
        self.hub_asked(AskAct::ReleaseClaim { claim }, approval.as_ref())
            .await
    }

    /// A manager looked at the card machine of a device that is gone.
    /// `reference`: the machine took the money, under this number of its own;
    /// `None`: it took nothing, and the bill is free again.
    pub async fn hub_resolve_payment(
        &self,
        ticket_id: String,
        payment_method_id: String,
        reference: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(());
        };
        let bill = self.hub_bill_key(&ticket_id);
        let claim = self.hub_lost_claim(&hub, &bill)?;
        let reference = reference.map(|r| r.trim().to_string());
        if reference
            .as_deref()
            .is_some_and(|r| r.is_empty() || r.chars().count() > 64)
        {
            return Err(self.hub_no(&Refusal::ReferenceNeeded));
        }
        let act = AskAct::ResolvePayment {
            claim: claim.clone(),
            found: reference.clone(),
        };
        // The machine took nothing: nothing to book, and asking again is
        // harmless.
        let Some(reference) = reference else {
            return self.hub_asked(act, approval.as_ref()).await;
        };
        let method = checkout::raw_payment_method(&self.store, &payment_method_id)?
            .filter(|m| !m.is_cash)
            .ok_or_else(|| CoreError::Validation {
                field: "payment_method".into(),
                detail: "unknown payment method".into(),
            })?
            .name;
        // Whose till it was taken in, and how much: the dead till's own claim.
        let (amount, till) = hub
            .with(|r| {
                let c = r.node().state().bill(&bill)?.claims.get(&claim)?;
                Some((c.amount, c.till.clone()?))
            })
            .ok_or_else(|| self.hub_bill_changed())?;
        let asked =
            self.hub_marked_payment(&ticket_id, &claim, &till, method, reference, amount)?;
        // The main device writes the payment; this is what the server books.
        let key = format!("resolve:{claim}");
        if let Gate::Go(going) = self
            .hub_ask_first(&key, act, false, &asked, approval.as_ref())
            .await?
        {
            self.hub_commit(&asked, going)?;
        }
        self.hub_follow();
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// The till that stands behind "You already have a till open", wherever it
    /// is: a manager's PIN closes it (`force_close_till_approved`), and the
    /// person goes on. `None`: none is known, or the branch has no hub.
    pub fn hub_my_open_till(&self) -> Option<String> {
        self.hub_till_of_mine()
    }

    /// Someone new whom the main device's list lacks (`HUB_PERSON`): a manager's
    /// PIN lets them work on this device until the list has them.
    pub async fn hub_let_me_in(
        &self,
        reason: String,
        approval: ApprovalView,
    ) -> Result<(), CoreError> {
        self.hub_vouch(reason, &approval).await
    }

    /// [`Self::force_close_till`] with a manager's PIN, for someone who may not
    /// do it alone.
    pub async fn force_close_till_approved(
        &self,
        till_id: String,
        reason: String,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        self.force_close_till_as(till_id, reason, approval).await
    }
}

impl MadarCore {
    fn hub_marked_payment(
        &self,
        ticket_id: &str,
        claim: &ClaimId,
        till: &TillId,
        method: String,
        reference: String,
        amount: i64,
    ) -> CoreResult<Asked> {
        let till_id = uuid::Uuid::parse_str(till.as_str()).map_err(|_| CoreError::Validation {
            field: "till_id".into(),
            detail: "bad shift id".into(),
        })?;
        let paid_at = self.corrected_now();
        let mut request = madar_api::models::SettleOpenTicketRequest::new(method, till_id);
        request.total_amount = Some(Some(checkout::wire_money(amount, "total_amount")?));
        request.settled_at = Some(Some(crate::time_compat::serde_text(paid_at)));
        let cmd = tickets::SettleTicketCommand {
            ticket_id: ticket_id.to_string(),
            request,
            approval: None,
            card_reference: Some(reference),
        };
        // Its own row: the dead till may still come back with the same payment.
        let op_id = format!("{ticket_id}:settle:{claim}");
        let facts = Facts {
            claim: Some(claim.clone()),
            payment_written: true,
            amount: Some(amount),
            ..Facts::default()
        };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        Ok(Asked {
            op: NewOutboxOp {
                id: op_id.clone(),
                op_type: "settle_open_ticket".into(),
                idempotency_key: op_id,
                payload: beside(
                    serde_json::to_string(&cmd)?,
                    "payment_id",
                    Some(PaymentId::of(claim).as_str().into()),
                ),
                event_at: paid_at.rfc3339(),
                depends_on_seq: self.store.live_seq_of(ticket_id)?,
                user_id,
                clock_offset_ms,
                till_id: None,
                ..Default::default()
            },
            facts: Some(facts),
            what: What::MarkedPayment,
        })
    }
}

// ── Pure helpers ────────────────────────────────────────────────────────────

/// The moment a queued row itself has, as it was written: the one thing about it
/// no later answer of the server's clock moves.
fn made_ms(row: &OutboxItem) -> i64 {
    madar_time::wire::parse_rfc3339(&row.event_at)
        .map_or(0, |t| t.to_offset(madar_time::UtcOffset::UTC).unix_millis())
}

fn request_id() -> RequestId {
    RequestId::new(uuid::Uuid::new_v4().to_string())
}

/// The lines of a refund's or a void's row as the main device counts them;
/// `sold`: how many the sale has of one. One that is not known is not said.
pub(crate) fn sale_units(
    lines: &[Value],
    sold: impl Fn(&str) -> Option<i64>,
) -> Vec<madar_hub::SaleUnits> {
    lines
        .iter()
        .filter_map(|l| {
            let id = l["order_item_id"].as_str()?;
            Some(madar_hub::SaleUnits {
                line: madar_hub::SaleLineId::new(id.to_lowercase()),
                quantity: u32::try_from(l["quantity"].as_i64()?).ok()?,
                of: u32::try_from(sold(id)?).ok()?,
            })
        })
        .collect()
}

/// The money of `bill` that was allowed to go back and that no device wrote
/// down yet as given or as not given. `None`: there is none.
fn refund_waits(r: &madar_hub_run::Run, bill: &BillId) -> Option<i64> {
    let log = r.node().ledger();
    let view = r.node().state().bill(bill)?;
    if view.refunds.is_empty() && view.sale_voids.is_empty() {
        return None;
    }
    let moved = Moved::all(log);
    let waits = log.ops().filter_map(|op| match &op.body {
        OpBody::Refunded {
            refund,
            bill: on,
            amount,
            ..
        } if on == bill && view.refunds.contains_key(refund) => {
            moved.said(&op.id()).is_none().then_some(*amount)
        }
        OpBody::SaleVoided {
            void,
            sale,
            of: Some(of),
            by: Some(by),
            ..
        } if of.bill == *bill => {
            let voids = view.sale_voids.get(&of.payment);
            let stands = voids.is_some_and(|v| v.contains(void));
            let said = moved.said(&op.id());
            let said =
                said.or_else(|| Moved::unasked(log, sale.as_str(), by).map(|(stands, _)| stands));
            (stands && said.is_none()).then_some(of.amount)
        }
        _ => None,
    });
    let waits: i64 = waits.sum();
    (waits > 0).then_some(waits)
}

/// The till `device` had open at `at`, by what it wrote into the log itself.
fn till_of(r: &madar_hub_run::Run, device: &DeviceId, at: i64) -> Option<TillId> {
    let acts = r
        .node()
        .ledger()
        .ops()
        .filter_map(|op| HubAct::of(&op.body));
    let opened = acts
        .filter(|a| a.device == *device && a.at_ms <= at && a.envelope["op"] == "open_till")
        .max_by_key(|a| a.at_ms)?;
    let till = till_key(opened.envelope["request"]["id"].as_str()?);
    let closed = r.node().state().tills.get(&till)?.closed_at;
    closed.is_none_or(|c| c >= at).then_some(till)
}

/// Where a void of some items waits for the person's word about another one.
fn void_lines_of(okey: &str) -> String {
    format!("void-items:{okey}")
}

pub(crate) fn till_key(till_id: &str) -> TillId {
    TillId::new(till_id.to_lowercase())
}

/// A decision taken without the main device, or over its word, as the act's
/// envelope carries it: booked as always, and flagged for the owner once.
pub(crate) fn past_hub(why: &str, reason: Option<String>, approved_by: Option<String>) -> Value {
    serde_json::json!({
        "id": uuid::Uuid::new_v4().to_string(),
        "why": why,
        "reason": reason,
        "approved_by": approved_by,
    })
}

/// `payload` with the decision beside it, for `replay_envelope` to put on the
/// envelope. Without one, the very same text.
pub(crate) fn with_past_hub(payload: String, past: Option<Value>) -> String {
    beside(payload, "past_hub", past)
}

/// The payment a queued settle names ([`beside`]); none where the branch has no
/// hub.
pub(crate) fn payment_of(payload: &str) -> Option<String> {
    if !payload.contains("\"payment_id\"") {
        return None;
    }
    let payload: Value = serde_json::from_str(payload).ok()?;
    payload.get("payment_id")?.as_str().map(str::to_string)
}

/// A queued refund gives back a second payment of a bill, not the sale's.
pub(crate) fn is_payment_extra(payload: &str) -> bool {
    payload.contains("\"payment_extra\":true")
}

/// `payload` with `key` beside the command. Without a value, the very same text.
pub(crate) fn beside(payload: String, key: &str, value: Option<Value>) -> String {
    let Some(value) = value else {
        return payload;
    };
    match serde_json::from_str::<Value>(&payload) {
        Ok(mut v) if v.is_object() => {
            v[key] = value;
            v.to_string()
        }
        _ => payload,
    }
}

/// What a cart's or a round's lines are to the shop's devices: each line's
/// amount, and how many dishes the kitchen makes of it (a combo: its parts).
pub(crate) fn lines_of(lines: &[crate::cart::CartLineView]) -> Vec<(i64, usize)> {
    lines
        .iter()
        .map(|l| {
            let dishes = if l.kind == crate::menu::KIND_COMBO {
                l.parts.len()
            } else {
                1
            };
            (l.line_total_minor, dishes)
        })
        .collect()
}

/// The rights behind what a person may ask the main device for. Any of them.
const RIGHTS: &[(Act, &[Cap])] = &[
    (Act::Charge, &[Cap::PaymentsTake, Cap::TillOpen]),
    (Act::OpenTill, &[Cap::PaymentsTake, Cap::TillOpen]),
    (Act::CloseTill, &[Cap::PaymentsTake, Cap::TillOpen]),
    (Act::Void, &[Cap::TicketsVoid]),
    (Act::RestoreBill, &[Cap::TicketsVoid]),
    (Act::MovePaidRound, &[Cap::TicketsVoid]),
    (Act::MoveRound, &[Cap::TicketsEdit]),
    (Act::VoidSale, &[Cap::OrdersVoid]),
    (Act::Refund, &[Cap::RefundsCreate]),
    (Act::ForceCloseTill, &[Cap::TillForceClose]),
    (Act::ReleaseClaim, &[Cap::TillForceClose]),
    (Act::ResolvePayment, &[Cap::TillForceClose]),
    (Act::VouchPerson, &[Cap::TillForceClose]),
];

/// A person's rights as the main device checks them. "Only their own" is
/// checked where it was asked, which knows whose it is.
fn person_of(grants: &EffectiveSet) -> Person {
    let mut person = Person::may([Act::Floor]);
    for (act, caps) in RIGHTS {
        for cap in *caps {
            let mut req = Request::of(*cap);
            req.own = Some(true);
            if decide(grants, &req) != Decision::Allow {
                continue;
            }
            person.may.insert(*act);
            let limits = grants.limits_of(*cap);
            let limit = Limit {
                max_amount: limits.get(LimitKey::MaxAmount),
                max_age_ms: limits
                    .get(LimitKey::MaxAgeMinutes)
                    .map(|m| m.saturating_mul(60_000)),
            };
            if limit != Limit::default() {
                person.limits.insert(*act, limit);
            }
            if needs_a_manager(*cap)
                && guard::rank(grants) < guard::kind_rank(RoleKind::BranchManager)
            {
                person.approves_not.insert(*act);
            }
        }
    }
    person
}

/// The key a round of the server's row goes by.
fn round_key(row: &Value, number: i64) -> Option<uuid::Uuid> {
    let round = row
        .get("rounds")?
        .as_array()?
        .iter()
        .find(|r| r.get("number").and_then(Value::as_i64) == Some(number))?;
    let key = round.get("client_key").and_then(Value::as_str);
    uuid::Uuid::parse_str(key.or_else(|| round.get("id")?.as_str())?).ok()
}

/// The lines of the server's row, each with its round and its place in it.
fn placed(row: &Value) -> Vec<(i64, i64, &Value)> {
    let mut next: BTreeMap<i64, i64> = BTreeMap::new();
    let items = row.get("items").and_then(Value::as_array);
    items
        .into_iter()
        .flatten()
        .map(|item| {
            let round = item
                .get("round_number")
                .and_then(Value::as_i64)
                .unwrap_or(1);
            let next = next.entry(round).or_default();
            let place = item.get("line_no").and_then(Value::as_i64).unwrap_or(*next);
            *next = place + 1;
            (round, place, item)
        })
        .collect()
}

/// The lines of the server's row that were taken off, by the shop's names.
fn voided_lines(row: &Value) -> Vec<LineId> {
    placed(row)
        .into_iter()
        .filter(|(_, _, i)| i.get("voided").and_then(Value::as_bool) == Some(true))
        .filter_map(|(_, _, i)| line_of(row, i.get("id")?.as_str()?))
        .collect()
}

pub(crate) fn brought_from(row: &Value, bill: BillId) -> Option<Brought> {
    if row.get("status").and_then(Value::as_str) != Some("open") {
        return None;
    }
    let mut rounds: BTreeMap<i64, Vec<(i64, usize)>> = BTreeMap::new();
    for (round, place, item) in placed(row) {
        let place = usize::try_from(place).ok()?;
        let lines = rounds.entry(round).or_default();
        if lines.len() <= place {
            lines.resize(place + 1, (0, 1));
        }
        let voided = item.get("voided").and_then(Value::as_bool) == Some(true);
        let amount = item.get("line_total").and_then(Value::as_i64).unwrap_or(0);
        if let Some(line) = lines.get_mut(place) {
            line.0 = if voided { 0 } else { amount };
        }
    }
    Some(Brought {
        bill,
        table: row
            .get("table_id")
            .and_then(Value::as_str)
            .map(|t| t.to_lowercase().into()),
        rounds: rounds
            .into_iter()
            .map(|(number, lines)| Some((round_key(row, number)?, lines)))
            .collect::<Option<_>>()?,
    })
}

pub(crate) fn line_of(row: &Value, item_id: &str) -> Option<LineId> {
    use madar_sync::kitchen::{derive_kitchen_item_id, derive_kitchen_ticket_id};
    let (round, place, _) = placed(row)
        .into_iter()
        .find(|(_, _, i)| i.get("id").and_then(Value::as_str) == Some(item_id))?;
    let ticket = derive_kitchen_ticket_id(round_key(row, round)?);
    let place = usize::try_from(place).ok()?;
    Some(LineId::new(
        derive_kitchen_item_id(ticket, place).to_string(),
    ))
}
