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
use madar_hub::people::PersonRefusal;
use madar_hub::{
    Act, ApprovalId, AskAct, BillId, ClaimId, DeviceId, EventId, Generation, HubTimings, Limit,
    LineId, Op, OpBody, PaymentId, People, Person, PersonId, PinPurpose, PinResult, Profile,
    RefundId, Refusal, ReleaseReason, RequestId, Role, SaleId, Saved, SessionId, TillId,
};
use madar_hub_run::desk::{price_for, queued_as, Asker, Brought, NotWritten, Queued, Sheet};
use madar_hub_run::said::Facts;
use madar_hub_run::{
    sqlite, App, Change, Clock, Disk, DiskError, Links as Ways, News, PinCheck, Run, Shared,
};
use madar_link::{LinkMsg, Pin};
use madar_time::ext::*;
use serde_json::Value;

use crate::approvals::ApprovalView;
use crate::error::{CoreError, CoreResult};
use crate::hub_send::Sending;
use crate::store::{NewOutboxOp, OutboxItem, Store};
use crate::{changes, checkout, i18n, session, tickets, MadarCore};

/// How often the running hub is told that time passes.
const TICK: Duration = Duration::from_millis(250);
/// How often the people and their rights are read again.
const PEOPLE_EVERY_MS: i64 = 30_000;
/// The last queue row in the log.
const K_FOLLOWED: &str = "hub:followed";
/// The session the shop's devices know this device's person by.
const K_SESSION: &str = "hub:session";
/// The branch whose log this device holds.
const K_BRANCH: &str = "hub:branch";
/// The claim this device took for a bill, until the bill is booked or let go:
/// the hub can lose it or give it away meanwhile, the money in hand cannot.
const K_TAKING: &str = "hub:taking:";
/// What the till knows beside a queued row, until it is in the log.
const K_FACTS: &str = "hub:facts:";
/// A till closed for someone else, as a queued act (only where a hub is on).
pub(crate) const FORCE_CLOSE_OP: &str = "force_close_till";
/// How a refusal by the main device begins, for the app (`CoreError::Forbidden`).
pub const HUB_REFUSED: &str = "HUB_";

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The running hub and what is remembered around it.
#[derive(Default)]
pub(crate) struct Running {
    run: Mutex<Option<Shared>>,
    /// The loop that moves time runs.
    ticking: AtomicBool,
    /// One reader of the queue at a time: rows go in in order.
    following: Mutex<()>,
    /// PINs typed for an approval, until the act it is for is asked.
    pins: Mutex<BTreeMap<String, Pin>>,
    /// When the people were last read.
    people_at_ms: AtomicI64,
    /// What the screens were last told.
    shown: Mutex<Option<(HubStatusView, Vec<HubBillView>)>>,
    /// The shop's work to the server (`hub_send.rs`).
    sending: Sending,
    /// What the other devices did, not on the screens yet (`hub_hear.rs`).
    news: Mutex<Vec<News>>,
    hearing: Mutex<()>,
}

#[cfg(test)]
impl Running {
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
    pub on: bool,
    /// The main device's name, when one is in reach.
    pub main_device: Option<String>,
    /// It is this device.
    pub here: bool,
    /// It is ready: bills can be charged.
    pub ready: bool,
}

/// A bill someone is charging, or whose payment has to be looked at.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct HubBillView {
    /// The bill, by its own key.
    pub bill_key: String,
    /// The bill, by the server's id when this device knows it.
    pub ticket_id: String,
    /// `free`, `being_paid`, `payment_unknown` or `check_first`; `not_sent`: free,
    /// and a round of it made here has not reached the main device.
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
}

struct OnDisk(Arc<Store>);

fn disk_error(e: CoreError) -> DiskError {
    DiskError(e.to_string())
}

fn store_error(e: DiskError) -> CoreError {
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
            self.hub_run_stop();
            return;
        };
        let devices: Vec<Profile> = list.devices().iter().map(|d| d.profile()).collect();
        let front = !self.hub_away();
        if let Some(hub) = self.hub_running() {
            hub.with(|r| {
                r.set_listed(devices);
                r.set_in_front(front);
            });
            return;
        }
        // The log of a branch it was in before says nothing here.
        let branch = list.branch().to_string();
        if self.store.kv_get(K_BRANCH).ok().flatten().as_deref() != Some(&branch) {
            let new = self.store.with_tx(|tx| {
                sqlite::forget(tx).map_err(store_error)?;
                tx.execute(
                    "DELETE FROM kv WHERE k LIKE 'hub:taking:%' OR k LIKE 'hub:facts:%' \
                     OR k LIKE 'hub:answered:%' \
                     OR k LIKE 'hub:act:%' \
                     OR k IN (?1, ?2)",
                    [K_FOLLOWED, K_SESSION],
                )?;
                Ok(())
            });
            if new.is_err() || self.store.kv_put(K_BRANCH, &branch).is_err() {
                return;
            }
        }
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
                self.hub_tick();
                self.hub_keep_ticking();
            }
            Err(e) => crate::obs::capture_bg_error("hub.run", e.to_string()),
        }
    }

    /// The hub is off for this branch, or the device left it. Its log stays.
    pub(crate) fn hub_run_stop(&self) {
        // Whoever is writing a row into the log finishes first.
        let _one = lock(&self.hub.running.following);
        let ran = lock(&self.hub.running.run).take().is_some();
        {
            // And whoever is putting the others' work on the screens.
            let _one = self.hub_hearing();
            self.hub_news();
            self.hub_drop_cut_copies();
        }
        if !ran {
            return;
        }
        lock(&self.hub.running.pins).clear();
        *lock(&self.hub.running.shown) = None;
        self.hub_sending().stop();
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
        lock(&self.hub.running.pins).clear();
        *lock(&self.hub.running.shown) = None;
        self.hub_sending().stop();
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
        let weak = self.me.clone();
        handle.spawn(async move {
            loop {
                tokio::time::sleep(TICK).await;
                let Some(core) = weak.upgrade() else { return };
                if core.hub_running().is_none() {
                    core.hub.running.ticking.store(false, Ordering::SeqCst);
                    // Started again between the two: this loop goes on.
                    if core.hub_running().is_none()
                        || core.hub.running.ticking.swap(true, Ordering::SeqCst)
                    {
                        return;
                    }
                }
                core.hub_tick();
            }
        });
    }

    /// Time passes: the rules, the queue's new rows, who is signed in, the
    /// people's rights, and the screens when something they show changed.
    pub(crate) fn hub_tick(&self) {
        let Some(hub) = self.hub_running() else {
            return;
        };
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
        let _ = self.hub_asker(&hub, false);
        self.hub_follow();
        self.hub_hear();
        self.hub_look_at_rows(&hub);
        let shown = Some((self.hub_status(), self.hub_bills()));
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
    fn hub_asker(&self, hub: &Shared, new: bool) -> Option<Asker> {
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
        if let Some((session, _)) = held {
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
        if self.hub_running().is_none() {
            return;
        }
        if let Ok(raw) = serde_json::to_string(&facts()) {
            let _ = self.store.kv_put(&format!("{K_FACTS}{op_id}"), &raw);
        }
    }

    /// Write every row queued since the last time into the shop's log, in
    /// order. Reading one twice (cut short in between) changes nothing.
    pub(crate) fn hub_follow(&self) {
        if self.hub_running().is_none() {
            return;
        }
        let _one = lock(&self.hub.running.following);
        let Some(hub) = self.hub_running() else {
            return;
        };
        let held = self.store.kv_get(K_FOLLOWED).ok().flatten();
        let mut at = match held.and_then(|v| v.parse::<i64>().ok()) {
            Some(at) => at,
            None => match self.store.follow_from() {
                Ok(at) => at,
                Err(_) => return,
            },
        };
        loop {
            let Ok(rows) = self.store.queued_after(at, 50) else {
                return;
            };
            if rows.is_empty() {
                return;
            }
            for row in rows {
                if let Some(queued) = self.hub_queued(&row) {
                    match hub.with(|r| r.follow(queued)) {
                        Ok(()) => {}
                        // The disk is full: the row waits, and those after it.
                        Err(NotWritten::Later(Refusal::NotSaved)) => return,
                        Err(why) => self.push_diag("warn", format!("hub: {} {why:?}", row.op_type)),
                    }
                }
                at = row.seq;
                if self.store.kv_put(K_FOLLOWED, &at.to_string()).is_err() {
                    return;
                }
                let _ = self.store.kv_delete(&format!("{K_FACTS}{}", row.id));
            }
        }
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
        let at_ms = madar_time::wire::parse_rfc3339(&row.event_at)
            .map(|t| t.to_offset(madar_time::UtcOffset::UTC).unix_millis())
            .map_or_else(
                || self.corrected_now_ms(),
                |t| t.saturating_add(self.rebase_delta_ms(row)),
            );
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

    // ── A bill by the names the shop's devices use ──────────────────────────

    /// The server's own row of an open bill, whole: it names the bill, its
    /// rounds and its lines as the shop's devices do.
    pub(crate) fn hub_ticket_row(&self, ticket_id: &str) -> Option<Value> {
        let branch = self.bound_branch()?;
        let id = self.server_ticket_id(ticket_id);
        self.store
            .with_conn(|c| {
                use rusqlite::OptionalExtension;
                Ok(c.query_row(
                    "SELECT data FROM sync_rows WHERE branch_id=?1 AND type='open_ticket' AND id=?2",
                    [&branch, &id],
                    |r| r.get::<_, String>(0),
                )
                .optional()?)
            })
            .ok()
            .flatten()
            .and_then(|raw| serde_json::from_str(&raw).ok())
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
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        self.hub_follow();
        let asked = self.hub_ask_as(&hub, act, approval).await?;
        asked.map_err(|why| self.hub_no(&why))
    }

    /// [`Self::hub_asked`], where the thing may be older than the hub: what the
    /// shop's log never heard of goes to the server as it always did.
    async fn hub_asked_if_known(
        &self,
        act: AskAct,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        self.hub_follow();
        match self.hub_ask_as(&hub, act, approval).await? {
            Ok(())
            | Err(
                Refusal::NoSuchTill
                | Refusal::NoSuchBill
                | Refusal::NoSuchSale
                | Refusal::NoSuchPayment
                | Refusal::NoSuchLine,
            ) => Ok(()),
            Err(why) => Err(self.hub_no(&why)),
        }
    }

    async fn hub_ask_as(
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
            lock(&self.hub.running.pins).insert(approval.to_string(), Pin::new(pin.trim()));
        }
    }

    /// A manager's approval, given again to the main device for exactly this.
    async fn hub_approval(
        &self,
        hub: &Shared,
        act: &AskAct,
        approval: &ApprovalView,
    ) -> Result<ApprovalId, CoreError> {
        let id = ApprovalId::new(approval.id.to_lowercase());
        let Some(pin) = lock(&self.hub.running.pins).remove(&approval.id) else {
            // Given before (the act was asked and no answer came).
            return Ok(id);
        };
        let purpose = PinPurpose::Approve {
            approval: id.clone(),
            act: hub.with(|r| madar_hub::asks::needs(r.node().state(), act)),
            on: act.on(),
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
            .await?;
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

    /// Before a till is opened: one open till per person in the whole shop.
    pub(crate) async fn hub_may_open_till(&self, till_id: &str) -> Result<(), CoreError> {
        self.hub_asked(
            AskAct::OpenTill {
                till: till_key(till_id),
            },
            None,
        )
        .await
    }

    /// Before a person's own till is closed.
    pub(crate) async fn hub_may_close_till(&self, till_id: &str) -> Result<(), CoreError> {
        self.hub_asked_if_known(
            AskAct::CloseTill {
                till: till_key(till_id),
            },
            None,
        )
        .await
    }

    /// Close someone else's till through the shop's own devices: it needs no
    /// internet, and the server books it when it hears of it.
    pub(crate) async fn hub_force_close_till(
        &self,
        till_id: &str,
        reason: &str,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        self.hub_asked_if_known(
            AskAct::ForceCloseTill {
                till: till_key(till_id),
            },
            approval,
        )
        .await?;
        let closed_at = self.corrected_now();
        let id = uuid::Uuid::new_v4().to_string();
        let mut payload = serde_json::json!({
            "till_id": till_id,
            "request": { "id": id, "reason": reason, "closed_at": crate::time_compat::serde_text(closed_at) },
        });
        if let Some(a) = approval {
            payload["approval"] = crate::approvals::approval_wire(a);
        }
        let (user_id, clock_offset_ms) = self.outbox_meta();
        self.store.enqueue(&NewOutboxOp {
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
        })?;
        Ok(())
    }

    // ── Voids and refunds ───────────────────────────────────────────────────

    /// Before a line comes off a shared bill.
    pub(crate) async fn hub_may_void_line(
        &self,
        ticket_id: &str,
        item_id: &str,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        let bill = self.hub_bill_key(ticket_id);
        self.hub_bring_in(&hub, ticket_id);
        let Some(line) = self.hub_line(ticket_id, item_id) else {
            return Err(self.hub_bill_changed());
        };
        self.hub_asked(AskAct::VoidLine { bill, line }, approval)
            .await
    }

    /// Before a shared bill is voided; `op_id` is the queued void's.
    pub(crate) async fn hub_may_void_bill(
        &self,
        ticket_id: &str,
        op_id: &str,
        reason: &str,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        self.hub_bring_in(&hub, ticket_id);
        self.hub_asked_if_known(
            AskAct::VoidBill {
                void: EventId::new(queued_as(op_id).to_string()),
                bill: self.hub_bill_key(ticket_id),
                reason: reason.to_string(),
            },
            approval,
        )
        .await
    }

    /// Before a sale is voided; `okey` is the sale's own key.
    pub(crate) async fn hub_may_void_sale(
        &self,
        okey: &str,
        op_id: &str,
        reason: &str,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        self.hub_asked_if_known(
            AskAct::VoidSale {
                void: EventId::new(queued_as(op_id).to_string()),
                sale: SaleId::new(okey.to_lowercase()),
                reason: reason.to_string(),
            },
            approval,
        )
        .await
    }

    /// Before money is given back on a paid bill or a sale.
    pub(crate) async fn hub_may_refund(
        &self,
        okey: &str,
        refund: &str,
        amount: i64,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        self.hub_follow();
        let refund = RefundId::new(refund.to_lowercase());
        let bill = self.hub_bill_key(okey);
        // The payment with the most left to give back.
        let payment = hub.with(|r| {
            let bill = r.node().state().bill(&bill)?;
            let given = |p: &PaymentId| -> i64 {
                let of = bill.refunds.values().filter(|(on, _)| on == p);
                of.map(|(_, amount)| *amount).sum()
            };
            let left = bill
                .payments
                .iter()
                .map(|(id, p)| (p.amount - given(id), id));
            left.max().map(|(_, id)| id.clone())
        });
        let act = match payment {
            Some(payment) => AskAct::Refund {
                refund,
                bill,
                payment,
                amount,
            },
            None => AskAct::RefundSale {
                refund,
                sale: SaleId::new(okey.to_lowercase()),
                amount,
            },
        };
        self.hub_asked_if_known(act, approval).await
    }

    // ── Charging ────────────────────────────────────────────────────────────

    /// A bill opened before the shop had a hub, or that no device here sent.
    fn hub_bring_in(&self, hub: &Shared, ticket_id: &str) {
        self.hub_follow();
        if let Some(bill) = self.hub_brought(ticket_id) {
            if let Err(why) = hub.with(|r| r.bring_in(&bill)) {
                self.push_diag("warn", format!("hub: bring in {why:?}"));
            }
        }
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
        let Some(hub) = self.hub_running() else {
            return Ok(None);
        };
        let hub = &hub;
        self.hub_bring_in(hub, ticket_id);
        let bill = self.hub_bill_key(ticket_id);
        let till = till_key(till_id);
        // A till opened before the shop had a hub is told to it now.
        let known = hub.with(|r| r.node().state().tills.contains_key(&till));
        if !known {
            self.hub_may_open_till(till_id).await?;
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
        if shown != Some(lines) {
            return Err(self.hub_bill_changed());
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
        let new = ClaimId::new(uuid::Uuid::new_v4().to_string());
        let claim = hub
            .charge(&who, &sheet, new, request_id())
            .await
            .map_err(|why| self.hub_no(&why))?;
        self.hub_remember_taking(&bill, &claim, sheet.amount, false);
        Ok(Some(claim))
    }

    fn hub_remember_taking(&self, bill: &BillId, claim: &ClaimId, amount: i64, card: bool) {
        if let Ok(raw) = serde_json::to_string(&(claim, amount, card)) {
            let _ = self.store.kv_put(&format!("{K_TAKING}{bill}"), &raw);
        }
    }

    fn hub_forget_taking(&self, bill: &BillId) {
        let _ = self.store.kv_delete(&format!("{K_TAKING}{bill}"));
    }

    /// The claim this device took the money of `ticket_id` under, and how much:
    /// whatever else is so by now, it was taken and is booked. `shown`: what the
    /// sheet collected; a sheet that shows something else (a discount changed)
    /// has to ask again, unless the card machine already has the first amount.
    pub(crate) fn hub_taken(&self, ticket_id: &str, shown: Option<i64>) -> Option<(ClaimId, i64)> {
        let hub = self.hub_running()?;
        let bill = self.hub_bill_key(ticket_id);
        let (claim, amount, card) = hub.held(&bill).or_else(|| {
            let raw = self.store.kv_get(&format!("{K_TAKING}{bill}")).ok()??;
            serde_json::from_str(&raw).ok()
        })?;
        (card || shown.is_none_or(|s| s == amount)).then_some((claim, amount))
    }

    /// The settle of `ticket_id` is queued.
    pub(crate) fn hub_booked(&self, ticket_id: &str) {
        if self.hub_running().is_some() {
            self.hub_forget_taking(&self.hub_bill_key(ticket_id));
        }
    }

    // ── Words ───────────────────────────────────────────────────────────────

    fn hub_words(&self, key: &str, device: &str) -> String {
        i18n::tr(&self.current_locale(), key).replace("{device}", device)
    }

    fn hub_error(&self, code: &str, key: &str, device: &str) -> CoreError {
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
    fn hub_device_name(&self, device: &DeviceId) -> String {
        self.hub_own()
            .and_then(|o| o.directory().device(device))
            .map(|d| d.name)
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| self.hub_words("hub.another_device", ""))
    }

    /// The main device's no, as the person reads it.
    fn hub_no(&self, why: &Refusal) -> CoreError {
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
            Refusal::RefundTooBig { .. } => {
                self.hub_error("REFUND_TOO_BIG", "hub.refund_too_big", "")
            }
            _ => self.hub_error("REFUSED", "hub.refused", ""),
        }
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
            ticket_id: self.server_ticket_id(bill.as_str()),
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
                view.words = if here {
                    self.hub_words("hub.being_paid_here", "")
                } else {
                    self.hub_words("hub.being_paid", &self.hub_device_name(&by))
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
            return HubStatusView::default();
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
            on: true,
            main_device: main.map(|d| self.hub_device_name(&d)),
            here,
            ready,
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

    /// Every bill someone is charging or whose payment must be looked at, and
    /// every one with a round nobody else has yet.
    pub fn hub_bills(&self) -> Vec<HubBillView> {
        let Some(hub) = self.hub_running() else {
            return Vec::new();
        };
        let (busy, unsent) = hub.with(|r| {
            let n = r.node();
            let open = n.state().bills.iter().filter(|(_, b)| b.is_open());
            let busy: Vec<(BillId, Charging)> = open
                .map(|(id, _)| (id.clone(), n.charging(id)))
                .filter(|(_, c)| *c != Charging::Free)
                .collect();
            (busy, n.bills_not_sent())
        });
        let mut views: Vec<HubBillView> = Vec::new();
        for id in unsent {
            // Who is charging it comes first.
            if busy.iter().all(|(b, _)| *b != id) {
                let mut view = self.hub_bill_view(&id, Charging::Free);
                view.state = "not_sent".into();
                view.here = true;
                view.words = self.hub_words("hub.not_sent", "");
                views.push(view);
            }
        }
        views.extend(busy.into_iter().map(|(id, c)| self.hub_bill_view(&id, c)));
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
        let Some(hub) = self.hub_running() else {
            return Ok(None);
        };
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
        self.hub_claim(&ticket_id, &till_id, &collect, checked)
            .await?;
        let away = hub.may_be_missing(&self.hub_bill_key(&ticket_id));
        if away.is_empty() {
            return Ok(None);
        }
        let names: Vec<String> = away.iter().map(|d| self.hub_device_name(d)).collect();
        Ok(Some(
            self.hub_words("hub.may_have_more", &names.join(" · ")),
        ))
    }

    /// The guest's card is going into the machine.
    pub fn hub_card_started(&self, ticket_id: String) -> Result<(), CoreError> {
        let Some(hub) = self.hub_running() else {
            return Ok(());
        };
        let bill = self.hub_bill_key(&ticket_id);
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
            return Ok(());
        };
        let why = if declined {
            ReleaseReason::Declined
        } else {
            ReleaseReason::Cancelled
        };
        let bill = self.hub_bill_key(&ticket_id);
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
        let Some(hub) = self.hub_running() else {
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
        let Some(hub) = self.hub_running() else {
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
        // Whose till it was taken in, and how much: the dead till's own claim.
        let taken = hub.with(|r| {
            let c = r.node().state().bill(&bill)?.claims.get(&claim)?.clone();
            Some((c.amount, c.till?))
        });
        let method = match &reference {
            Some(_) => Some(
                checkout::raw_payment_method(&self.store, &payment_method_id)?
                    .filter(|m| !m.is_cash)
                    .ok_or_else(|| CoreError::Validation {
                        field: "payment_method".into(),
                        detail: "unknown payment method".into(),
                    })?
                    .name,
            ),
            None => None,
        };
        self.hub_asked(
            AskAct::ResolvePayment {
                claim: claim.clone(),
                found: reference.clone(),
            },
            approval.as_ref(),
        )
        .await?;
        let (Some(reference), Some(method)) = (reference, method) else {
            return Ok(());
        };
        // The main device wrote the payment; this is what the server books.
        let (amount, till) = taken.ok_or_else(|| self.hub_bill_changed())?;
        self.hub_queue_marked_payment(&ticket_id, &claim, &till, method, reference, amount)?;
        self.hub_follow();
        self.send_in_background(Vec::new());
        Ok(())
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
    fn hub_queue_marked_payment(
        &self,
        ticket_id: &str,
        claim: &ClaimId,
        till: &TillId,
        method: String,
        reference: String,
        amount: i64,
    ) -> CoreResult<()> {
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
        self.hub_note(&op_id, || Facts {
            claim: Some(claim.clone()),
            payment_written: true,
            amount: Some(amount),
            ..Facts::default()
        });
        let (user_id, clock_offset_ms) = self.outbox_meta();
        self.store.enqueue(&NewOutboxOp {
            id: op_id.clone(),
            op_type: "settle_open_ticket".into(),
            idempotency_key: op_id,
            payload: serde_json::to_string(&cmd)?,
            event_at: paid_at.rfc3339(),
            depends_on_seq: self.store.live_seq_of(ticket_id)?,
            user_id,
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        })?;
        Ok(())
    }
}

// ── Pure helpers ────────────────────────────────────────────────────────────

fn request_id() -> RequestId {
    RequestId::new(uuid::Uuid::new_v4().to_string())
}

fn till_key(till_id: &str) -> TillId {
    TillId::new(till_id.to_lowercase())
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
