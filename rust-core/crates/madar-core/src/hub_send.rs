//! What this device's queue becomes where the branch has a hub (phase A4):
//! the main device sends the shop's work to the server, and every device reads
//! how far its own rows have come in the shop's log.
//!
//! - **One sender still.** The posts are made inside the pump's pass
//!   ([`MadarCore::hub_pass`], called by `drain_pass`) and nowhere else. The
//!   rules (what goes in a post, how long to wait) are `madar_hub_run::post`'s.
//! - A row whose act is in the log is not sent from here: it waits until the
//!   server has it, by whichever device sent it, or refused it.
//! - A row the log could not take (a full disk, an envelope no hub reads), a
//!   punch, and everything once the hub is switched off goes as it always did.
//!   The server books an act once whatever road it comes by.
//!
//! **Where the branch never had a hub, none of this runs**: the first
//! [`MadarCore::hub_pass`] looks for one key, once, and writes nothing.
//!
//! A phone that cannot reach the main device leaves its rounds with the server
//! for it, and the main device fetches them (phase A5b): in the same pass, by
//! the rules of `madar_hub_run::mail`. The phone's own rows stay in its queue
//! until the shop's log ends them, whatever became of the letter.
//!
//! After a switch-off, for a week, the log's own rest is sent from every device
//! that could have been the hub (`madar_hub_run::after`).

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering::SeqCst};
use std::sync::{Mutex, MutexGuard, PoisonError};

use madar_hub::cloud::{
    ActAnswer, CollectAnswer, HubAct, HubMailAnswer, HubMailRequest, HubPush, HubPushAnswer,
    MailState,
};
use madar_hub::{BillId, Generation, Node, Op, OpId};
use madar_hub_run::after::After;
use madar_hub_run::mail::{Collecting, Letters};
use madar_hub_run::post::{heard, Failed, Fate, Post, Then};
use madar_hub_run::{sqlite, Change, Shared};
use madar_outbox::pump::PassReport;

use crate::error::CoreError;
use crate::hub_hear::K_ACT;
use crate::i18n;
use crate::store::OutboxItem;
use crate::{changes, net, outbox_words, till_review, MadarCore};

/// The answer a refused act already had here (its key, its number in it): the
/// same row queued again after that is a person's next try.
pub(crate) const K_ANSWERED: &str = "hub:answered:";
/// A queued row the server keeps for the owner to look at (its place in the
/// queue): it may still book it.
pub(crate) const K_OWNER_HAS: &str = "hub:owner_has:";
/// After it: the person at the till was told that the owner dealt with it.
pub(crate) const OWNER_DEALT: &str = ":told";
/// Since when the hub is off here, until its log is with the server.
pub(crate) const K_AFTER: &str = "hub:after";
/// Kept by the server for the owner to look at: never sent again.
const KEPT_FOR_REVIEW: &str = "KEPT_FOR_REVIEW";
/// Posts in one pass, so that a day's work does not hold a punch behind it.
const POSTS_A_PASS: usize = 10;

/// The main device's work to send, and what is known of the server.
#[derive(Default)]
pub(crate) struct Sending {
    /// What the server has not confirmed: the rules say it again every 2 s.
    out: Mutex<Option<(Generation, Vec<Op>)>>,
    post: Mutex<Post>,
    /// This device's own session, for posts only.
    token: Mutex<Option<String>>,
    /// A pass has something to do, signed in or not.
    wants: AtomicBool,
    /// What a hub that is off still has to send, once looked for.
    after: Mutex<Option<Leftover>>,
    /// How much of the log the server had, the last time a pass was asked for.
    confirmed: AtomicU64,
    /// What this device left with the server for the main device.
    letters: Mutex<Letters>,
    /// What the others left, on the main device.
    collecting: Mutex<Collecting>,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The act an answer is for, as the log names it.
fn act_note(no: &ActAnswer) -> OpId {
    OpId::new(format!("note:act:{}", no.act))
}

#[derive(serde::Deserialize)]
struct Session {
    token: String,
}

/// What this device's log has for the server after a switch-off.
enum Leftover {
    /// The branch never had a hub, or all of it is sent.
    None,
    Some(Box<After>),
}

/// `hub:after`, as kept on the disk.
#[derive(serde::Serialize, serde::Deserialize)]
struct Since {
    since_ms: i64,
    heard: bool,
    /// Nobody could tell the time then.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    unsure: bool,
}

impl Sending {
    /// The rules gave this to send. Never calls back into them.
    pub(crate) fn give(&self, generation: &Generation, ops: Vec<Op>) {
        *lock(&self.out) = Some((generation.clone(), ops));
        self.wants.store(true, SeqCst);
    }

    /// Whether a pass has something to do for the hub.
    pub(crate) fn wants(&self) -> bool {
        self.wants.load(SeqCst)
    }

    /// The hub stopped here.
    pub(crate) fn stop(&self) {
        *lock(&self.out) = None;
        *lock(&self.post) = Post::default();
        *lock(&self.token) = None;
        self.wants.store(false, SeqCst);
        self.confirmed.store(0, SeqCst);
        *lock(&self.letters) = Letters::default();
        *lock(&self.collecting) = Collecting::default();
    }

    /// The bills with a round no main device is known to have, and how far it
    /// got through the server.
    pub(crate) fn unsent(
        &self,
        node: &Node,
    ) -> std::collections::BTreeMap<BillId, Option<MailState>> {
        lock(&self.letters).bills(node)
    }
}

impl MadarCore {
    /// The server has more of the log than the last time: rows here may be
    /// done. Called as time passes.
    pub(crate) fn hub_look_at_rows(&self, hub: &Shared) {
        let now = hub.with(|r| r.node().confirmed_news());
        if self.hub_sending().confirmed.swap(now, SeqCst) != now {
            self.hub_sending().wants.store(true, SeqCst);
            self.wake_pump();
        }
    }

    /// It is time to look for rounds left with the server, or to leave some
    /// there. Called as time passes.
    pub(crate) fn hub_look_at_mail(&self, hub: &Shared) {
        let now = self.corrected_now_ms();
        let due = hub.with(|r| {
            let node = r.node();
            if node.collects_mail() {
                lock(&self.hub_sending().collecting).is_time(now)
            } else {
                let ops = node.for_the_mail();
                lock(&self.hub_sending().letters).next(now, &ops).is_some()
            }
        });
        if due {
            self.hub_sending().wants.store(true, SeqCst);
            self.wake_pump();
        }
    }

    /// The hub's part of a pass, before anything that needs a person signed in:
    /// post what the main device has to send, then let go of the rows that are
    /// done. `false`: the branch has no hub, and nothing happened.
    pub(crate) async fn hub_pass(&self, report: &mut PassReport) -> Result<bool, CoreError> {
        if self.hub_running().is_none() {
            self.hub_post_after().await;
            return Ok(false);
        }
        self.hub_sending().wants.store(false, SeqCst);
        if let Some(hub) = self.hub_running() {
            self.hub_mend(&hub);
        }
        self.hub_post().await;
        self.hub_mail().await;
        let Some(hub) = self.hub_running() else {
            return Ok(false);
        };
        for row in self.store.pending()? {
            self.hub_end_row(&hub, &row, report)?;
        }
        // A copy this queue sent itself while the hub was off, and was told no:
        // what it shows goes when the log has the answer.
        for row in self.store.list_active_of_types(&["lan_mirror"])? {
            if row.status == "dead" && self.hub_copy_of(&row).is_some() {
                self.hub_end_row(&hub, &row, report)?;
            }
        }
        Ok(true)
    }

    /// The act this row is in the shop's log, when it is there: then the main
    /// device sends it, not this queue.
    pub(crate) fn hub_sends(&self, row: &OutboxItem) -> bool {
        let Some(hub) = self.hub_running() else {
            return false;
        };
        if self.hub_copy_of(row).is_some() {
            return true;
        }
        self.hub_act_of(row)
            .is_some_and(|act| hub.with(|r| r.fate(&act)) != Fate::Unknown)
    }

    /// Whether the main device has row `id`, given a moment for it. Never waits
    /// for the internet, nor when no main device is in reach.
    pub(crate) async fn hub_gets(&self, id: &str, most: std::time::Duration) -> bool {
        self.hub_follow();
        let until = tokio::time::Instant::now() + most;
        loop {
            let Some(hub) = self.hub_running() else {
                return false;
            };
            let rows = self.store.list_active().unwrap_or_default();
            // Gone from the queue: the server has it.
            let Some(row) = rows.iter().find(|r| r.id == id) else {
                return true;
            };
            let act = self.hub_act_of(row).unwrap_or_default();
            match hub.with(|r| r.fate(&act)) {
                Fate::WithHub | Fate::Booked => return true,
                Fate::Refused(_) => return false,
                Fate::Here | Fate::Unknown => {}
            }
            let alone = hub.with(|r| r.node().hub().is_none());
            if alone || tokio::time::Instant::now() >= until {
                return false;
            }
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
    }

    pub(crate) fn hub_act_of(&self, row: &OutboxItem) -> Option<String> {
        if !self.hub_takes(row) {
            return None;
        }
        let (envelope, _) = self.replay_envelope(row).ok()?;
        self.hub_act_id(row, &envelope)
    }

    /// Let go of a row the server has, or say why it will not have it.
    fn hub_end_row(
        &self,
        hub: &Shared,
        row: &OutboxItem,
        report: &mut PassReport,
    ) -> Result<(), CoreError> {
        if let Some((act, cut)) = self.hub_copy_of(row) {
            match hub.with(|r| r.fate(&act)) {
                Fate::Here | Fate::WithHub => {}
                Fate::Booked => {
                    self.store.mark_acked(row.seq, None)?;
                    let _ = self.store.kv_delete(&format!("{K_ACT}{}", row.id));
                    report.acked += 1;
                    self.store
                        .emit_changes(changes::lan_mirror_tables(&crate::discard_op_of(
                            &row.op_type,
                            &row.payload,
                        )));
                }
                // The device it was done on says so, and who deals with it.
                Fate::Refused(_) => self.hub_undo_copy(row)?,
                // Gone from the log, so the server has it.
                Fate::Unknown if cut => self.hub_end_copy(row),
                Fate::Unknown => {
                    self.store.mark_acked(row.seq, None)?;
                    let _ = self.store.kv_delete(&format!("{K_ACT}{}", row.id));
                }
            }
            return Ok(());
        }
        let Some(act) = self.hub_act_of(row) else {
            return Ok(());
        };
        let answered = format!("{K_ANSWERED}{act}");
        match hub.with(|r| r.fate(&act)) {
            Fate::Unknown | Fate::Here | Fate::WithHub => {}
            // The pull brings the server's row, which the ledger keys onto the
            // one here.
            Fate::Booked => {
                self.store.mark_acked(row.seq, None)?;
                let _ = self.store.kv_delete(&answered);
                report.acked += 1;
                self.store
                    .emit_changes(changes::tables_for_op(&row.op_type));
            }
            Fate::Refused(no) => {
                let had = self.store.kv_get(&answered)?;
                let again = had.as_deref() == Some(no.act.as_str());
                let kept = no.code.as_deref() == Some(KEPT_FOR_REVIEW);
                // Thrown away, whoever by: this row is what did happen.
                if hub.with(|r| r.was_thrown_away(&no.act)) || (again && !kept) {
                    // Someone sent it again, perhaps with a manager's word.
                    self.hub_try_again(hub, row, &act);
                    return Ok(());
                }
                // First: stopped between the two, it goes once more by itself.
                // The other way round, a person's next try would only show
                // this refusal again.
                self.store.kv_put(&answered, &no.act)?;
                self.hub_refused(row, &no)?;
                report.dead += 1;
            }
        }
        Ok(())
    }

    fn hub_try_again(&self, hub: &Shared, row: &OutboxItem, act: &str) {
        let Some(mut queued) = self.hub_queued(row) else {
            return;
        };
        queued.again = hub.with(|r| r.next_try(act));
        if let Err(why) = hub.with(|r| r.follow(queued)) {
            self.push_diag("warn", format!("hub: {} again: {why:?}", row.op_type));
        }
    }

    /// The server keeps this refused row for the owner, and may still book it:
    /// its money is not taken or given back again here.
    pub(crate) fn owner_has(&self, id: &str) -> Result<bool, CoreError> {
        let Some(at) = self.store.kv_get(&format!("{K_OWNER_HAS}{id}"))? else {
            return Ok(false);
        };
        let kept = self.store.dead_unanswered()?;
        let at = at.trim_end_matches(OWNER_DEALT);
        Ok(kept.iter().any(|r| r.id == id && r.seq.to_string() == at))
    }

    /// The act of row `row` is in the shop's log on this disk.
    pub(crate) fn hub_log_has(&self, row: &OutboxItem) -> bool {
        if !matches!(self.store.kv_get(crate::hub_run::K_BRANCH), Ok(Some(_))) {
            return false;
        }
        let Some(act) = self.hub_act_of(row) else {
            return false;
        };
        let at = |c: &rusqlite::Connection| Ok(sqlite::act_at(c, &act, false).is_some());
        self.store.with_conn(at).unwrap_or(false)
    }

    /// The names under which the server keeps this row for the owner: none, for a
    /// row it does not keep.
    ///
    /// One the shop's log has is named too: refused plainly when it went from
    /// here after a switch-off, it may have got there, or still get there, from
    /// any device's log, and is kept or booked then.
    pub(crate) fn kept_names(&self, row: &OutboxItem) -> Result<Vec<String>, CoreError> {
        if !self.owner_has(&row.id)? && !self.hub_log_has(row) {
            return Ok(Vec::new());
        }
        let act = self.replay_envelope(row).ok();
        let act = act.and_then(|(said, _)| self.hub_act_id(row, &said));
        let Some(act) = act else {
            return Ok(Vec::new());
        };
        // The first try, and the last one it answered.
        let last = self.store.kv_get(&format!("{K_ANSWERED}{act}"))?;
        let mut names = vec![act.clone()];
        names.extend(last.filter(|l| *l != act));
        Ok(names.iter().map(|n| format!("note:act:{n}")).collect())
    }

    /// As a row the server refused when it was sent from here (`drain_pass`).
    fn hub_refused(&self, row: &OutboxItem, no: &ActAnswer) -> Result<(), CoreError> {
        let body = no.body.clone().unwrap_or_else(|| {
            serde_json::json!({ "error": "", "code": no.code.as_deref().unwrap_or("") }).to_string()
        });
        let locale = self.current_locale();
        let mut words = outbox_words::refusal(&locale, &row.op_type, no.status, &body);
        if crate::hub_kept::is_by_hand(row) {
            words = format!("{words} {}", i18n::tr(&locale, "sync.word_only_here"));
        }
        // The server may still book it, by itself or on the owner's word: what it
        // says happened stands here, as of one that never got an answer.
        if no.code.as_deref() == Some(KEPT_FOR_REVIEW) {
            self.store
                .kv_put(&format!("{K_OWNER_HAS}{}", row.id), &row.seq.to_string())?;
            self.store.note_failing(row.seq, self.corrected_now_ms())?;
        }
        let cap = (no.status == 403)
            .then(|| till_review::capability_for_op(&row.op_type, &row.payload))
            .flatten();
        match cap {
            Some(cap) => self.store.mark_dead_refused(row.seq, &words, cap)?,
            None => self.store.mark_dead(row.seq, &words)?,
        }
        // The settle carries the customer anyway.
        if row.op_type == "set_ticket_customer" {
            self.store.discard_dead(&row.id)?;
        }
        self.store
            .emit_changes(changes::tables_for_op(&row.op_type));
        self.push_diag(
            "error",
            format!("{} refused: {} {body}", row.op_type, no.status),
        );
        if crate::refused_for_good(no.status) {
            self.retract_kitchen_projection(row);
        }
        Ok(())
    }

    // ── The main device's posts ─────────────────────────────────────────────

    async fn hub_post(&self) {
        for _ in 0..POSTS_A_PASS {
            let Some(hub) = self.hub_running() else {
                return;
            };
            let Some((generation, mut ops)) = lock(&self.hub_sending().out).take() else {
                return;
            };
            // The server's time first: what was done here while nobody could tell
            // it goes with the right one.
            if !self.api.clock_is_sure() && self.probe_connectivity().await {
                self.hub_mend(&hub);
            }
            let now = self.pump.clock.now_ms();
            let next = {
                let mut post = lock(&self.hub_sending().post);
                let ready = hub.with(|r| post.ready(now, r.node().saved(), ops.clone()));
                post.next(now, &generation, &ready)
            };
            // Not yet: the rules say it all again.
            let Some(push) = next else {
                return;
            };
            match self.hub_push(&push).await {
                Ok(answer) => {
                    self.note_connectivity(true);
                    let said = heard(&push, &answer);
                    hub.with(|r| r.posted(&generation, &said));
                    let now = self.pump.clock.now_ms();
                    lock(&self.hub_sending().post).answered(now, &said);
                    ops.retain(|op| !said.confirmed.contains(&op.id()));
                }
                Err(why) => {
                    match why {
                        Failed::Network => self.note_connectivity(false),
                        // Nothing was sent: it says nothing of the internet.
                        Failed::NoCredential => {
                            self.push_diag("warn", "hub: this device has no credential");
                        }
                        Failed::Status { .. } => self.note_connectivity(true),
                    }
                    let now = self.pump.clock.now_ms();
                    let then = lock(&self.hub_sending().post).failed(now, &push, &why);
                    match then {
                        Then::Wait => {}
                        Then::NewSession => *lock(&self.hub_sending().token) = None,
                        Then::NewList => {
                            self.hub_refresh_list().await;
                        }
                    }
                }
            }
            if ops.is_empty() {
                return;
            }
            // Unless the rules said something newer meanwhile.
            lock(&self.hub_sending().out).get_or_insert((generation, ops));
        }
        // More than one pass's worth: the pump comes round again.
        self.hub_sending().wants.store(true, SeqCst);
        self.wake_pump();
    }

    // ── Rounds that go through the server ───────────────────────────────────

    /// The main device fetches what was left for it; a device that cannot reach
    /// one leaves its rounds. What does not fit in one pass goes in the next.
    async fn hub_mail(&self) {
        for _ in 0..POSTS_A_PASS {
            let Some(hub) = self.hub_running() else {
                return;
            };
            let now = self.corrected_now_ms();
            let (collects, ops) = hub.with(|r| (r.node().collects_mail(), r.node().for_the_mail()));
            let heard = if collects {
                self.hub_collect(&hub, now).await
            } else {
                let next = lock(&self.hub_sending().letters).next(now, &ops);
                match next {
                    Some(letters) => Some(self.hub_leave(&letters).await),
                    None => return,
                }
            };
            let then = match heard {
                None => return,
                Some(Ok(())) => {
                    self.note_connectivity(true);
                    continue;
                }
                Some(Err((why, then))) => {
                    match why {
                        Failed::Network => self.note_connectivity(false),
                        Failed::NoCredential => {}
                        Failed::Status { .. } => self.note_connectivity(true),
                    }
                    then
                }
            };
            match then {
                Then::Wait => {}
                Then::NewSession => *lock(&self.hub_sending().token) = None,
                Then::NewList => {
                    self.hub_refresh_list().await;
                }
            }
        }
    }

    /// `None`: not yet.
    async fn hub_collect(&self, hub: &Shared, now: i64) -> Option<Result<(), (Failed, Then)>> {
        let ask = {
            let collecting = lock(&self.hub_sending().collecting);
            collecting.is_time(now).then(|| collecting.request())?
        };
        let said = self
            .hub_says("/devices/me/hub-mail/collect", &ask)
            .await
            .and_then(|text| read::<CollectAnswer>(&text));
        let now = self.corrected_now_ms();
        Some(match said {
            Ok(answer) => {
                // Written down here before the server is told that it was.
                let dealt = hub.with(|r| r.mail_came(&answer));
                lock(&self.hub_sending().collecting).answered(now, dealt);
                self.hub_hear();
                Ok(())
            }
            Err(why) => {
                let then = lock(&self.hub_sending().collecting).failed(now, &why);
                Err((why, then))
            }
        })
    }

    async fn hub_leave(&self, letters: &HubMailRequest) -> Result<(), (Failed, Then)> {
        let said = self
            .hub_says_as_device("/devices/me/hub-mail", letters)
            .await
            .and_then(|text| read::<HubMailAnswer>(&text));
        let now = self.corrected_now_ms();
        let mut mine = lock(&self.hub_sending().letters);
        match said {
            Ok(answer) => {
                mine.answered(now, &answer);
                Ok(())
            }
            Err(why) => {
                let then = mine.failed(now, letters, &why);
                Err((why, then))
            }
        }
    }

    // ── After the switch-off ────────────────────────────────────────────────

    /// The hub was switched off here: for a week, what the log has and the
    /// server lacks is this device's to send, the dead main device's own words
    /// too. A phone's copies are not whole: never from there.
    pub(crate) fn hub_left_off(&self) {
        let since = Since {
            since_ms: self.corrected_now_ms(),
            heard: false,
            unsure: !self.api.clock_is_sure(),
        };
        let _ = self
            .store
            .kv_put(K_AFTER, &serde_json::json!(since).to_string());
        *lock(&self.hub_sending().after) = None;
        self.hub_sending().wants.store(true, SeqCst);
        self.wake_pump();
    }

    /// The branch has a hub again: it sends what is left.
    pub(crate) fn hub_on_again(&self) {
        *lock(&self.hub_sending().after) = None;
        if matches!(self.store.kv_get(K_AFTER), Ok(Some(_))) {
            let _ = self.store.kv_delete(K_AFTER);
        }
    }

    /// The hub was switched off here and the log is still brought to the server.
    pub(crate) fn hub_was_on_lately(&self) -> bool {
        matches!(self.store.kv_get(K_AFTER), Ok(Some(_)))
    }

    /// Read once: where the branch never had a hub there is nothing, for good.
    fn hub_leftover(&self) -> Leftover {
        let raw = self.store.kv_get(K_AFTER).ok().flatten();
        let since = raw.and_then(|v| serde_json::from_str::<Since>(&v).ok());
        let Some(since) = since else {
            return Leftover::None;
        };
        match self
            .store
            .with_conn(|c| sqlite::load(c).map_err(crate::hub_run::store_error))
        {
            Ok(saved) => Leftover::Some(Box::new(After::new(saved, since.since_ms, since.heard))),
            Err(_) => Leftover::None,
        }
    }

    async fn hub_post_after(&self) {
        if self.hub_on() {
            return;
        }
        // The log is of the branch it was made in. A device that moved keeps it
        // to itself: another shop's server must not get it.
        let of = self.store.kv_get(crate::hub_run::K_BRANCH).ok().flatten();
        let Some(of) = of else { return };
        if !self
            .bound_branch()
            .is_some_and(|b| b.eq_ignore_ascii_case(&of))
        {
            return;
        }
        // The server's time first, as [`Self::hub_post`] does.
        let on_lately = self.hub_was_on_lately();
        if on_lately && !self.api.clock_is_sure() {
            self.probe_connectivity().await;
        }
        if on_lately && self.api.clock_is_sure() {
            self.hub_off_since_then();
        }
        for _ in 0..POSTS_A_PASS {
            let now = self.corrected_now_ms();
            let push = {
                let mut after = lock(&self.hub_sending().after);
                let after = after.get_or_insert_with(|| self.hub_leftover());
                let Leftover::Some(left) = after else {
                    return;
                };
                if left.is_done(now) {
                    let _ = self.store.kv_delete(K_AFTER);
                    *after = Leftover::None;
                    self.hub_sending().wants.store(false, SeqCst);
                    return;
                }
                // Until it is done, signed in or not.
                self.hub_sending().wants.store(true, SeqCst);
                left.next(now)
            };
            let Some(mut push) = push else {
                return;
            };
            self.hub_put_right(&mut push);
            let said = self.hub_push(&push).await;
            let now = self.corrected_now_ms();
            let mut after = lock(&self.hub_sending().after);
            // Switched on again meanwhile.
            let Some(Leftover::Some(left)) = after.as_mut() else {
                return;
            };
            match said {
                Ok(answer) => {
                    self.note_connectivity(true);
                    let said = heard(&push, &answer);
                    // What it refused stays open in the log: with the hub on
                    // again it is asked once more, and then the log has the
                    // answer, which only a main device may write there.
                    let no: Vec<_> = said.refused.iter().map(act_note).collect();
                    let change = Change {
                        confirmed: said
                            .confirmed
                            .iter()
                            .filter(|id| !no.contains(id))
                            .map(|id| (id.clone(), push.generation.clone()))
                            .collect(),
                        ..Change::default()
                    };
                    let since = Since {
                        since_ms: left.since_ms(),
                        heard: true,
                        unsure: false,
                    };
                    let _ = self.store.with_tx(|tx| {
                        sqlite::keep(tx, &change).map_err(crate::hub_run::store_error)?;
                        crate::sync_pull::put_kv(tx, K_AFTER, &serde_json::to_string(&since)?)
                    });
                    left.answered(now, &push, &said);
                }
                Err(why) => {
                    if matches!(why, Failed::Network) {
                        self.note_connectivity(false);
                    }
                    if left.failed(now, &push, &why) == Then::NewSession {
                        *lock(&self.hub_sending().token) = None;
                    }
                    return;
                }
            }
        }
        self.wake_pump();
    }

    /// The time is known now, and was not when the hub was switched off: the
    /// minutes its acts are left to the devices they were done on start here.
    fn hub_off_since_then(&self) {
        let raw = self.store.kv_get(K_AFTER).ok().flatten();
        let since = raw.and_then(|v| serde_json::from_str::<Since>(&v).ok());
        let Some(mut since) = since.filter(|s| s.unsure) else {
            return;
        };
        since.unsure = false;
        since.since_ms = self.corrected_now_ms();
        let kept = self
            .store
            .kv_put(K_AFTER, &serde_json::json!(since).to_string());
        if kept.is_ok() {
            *lock(&self.hub_sending().after) = None;
        }
    }

    /// This device's own acts that the log has with a time nobody could tell:
    /// they go as their rows would, now that it is known.
    fn hub_put_right(&self, push: &mut HubPush) {
        if !self.api.clock_is_sure() {
            return;
        }
        let me = self.lan_device_id();
        let mine = |op: &Op| {
            let act = HubAct::of(&op.body)?;
            (act.unsure && act.device.as_str().eq_ignore_ascii_case(&me)).then_some(act)
        };
        if !push.ops.iter().any(|op| mine(op).is_some()) {
            return;
        }
        let rows = self.store.queued_after(0, -1).unwrap_or_default();
        let known: Vec<_> = rows.iter().filter_map(|r| self.hub_as_known(r)).collect();
        for op in &mut push.ops {
            let Some(mut act) = mine(op) else { continue };
            let Some((_, envelope, at)) = known.iter().find(|(id, ..)| *id == act.act) else {
                continue;
            };
            if let Some(word) = act.word(0, envelope, *at) {
                act.mend(&word);
            }
            if let Ok(body) = act.noted() {
                op.body = body;
            }
        }
    }

    async fn hub_push(&self, push: &HubPush) -> Result<HubPushAnswer, Failed> {
        let text = self.hub_says("/sync/hub", push).await?;
        read(&text)
    }

    /// The one held is not good any more: the next post asks for another.
    pub(crate) fn hub_new_session(&self) {
        *lock(&self.hub_sending().token) = None;
    }

    /// Say something to the server as the shop's main device, with this
    /// device's own session for that.
    pub(crate) async fn hub_says<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
    ) -> Result<String, Failed> {
        let credential = self.device_credential().ok_or(Failed::NoCredential)?;
        let device = self.lan_device_id();
        let me = [
            (net::header::DEVICE, device.as_str()),
            (net::header::DEVICE_TOKEN, credential.as_str()),
        ];
        let held = lock(&self.hub_sending().token).clone();
        let token = match held {
            Some(t) => t,
            None => {
                let none = serde_json::json!({});
                let text = self
                    .hub_said_by_server("/devices/me/hub-session", &none, None, &me)
                    .await?;
                let new: Session = read(&text)?;
                *lock(&self.hub_sending().token) = Some(new.token.clone());
                new.token
            }
        };
        self.hub_said_by_server(path, body, Some(&token), &me).await
    }

    pub(crate) async fn hub_said_by_server<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
        token: Option<&str>,
        headers: &[(&str, &str)],
    ) -> Result<String, Failed> {
        match self.api.post_as(path, body, token, headers).await {
            Err(_) => Err(Failed::Network),
            Ok((status, text)) if (200..300).contains(&status) => Ok(text),
            Ok((status, text)) => {
                let code = net::extract_error_code(&text);
                // A Wi-Fi's own sign-in page is not the server's no.
                if status == 401 && net::extract_error_message(&text).is_none() {
                    return Err(Failed::Network);
                }
                Err(Failed::Status { status, code })
            }
        }
    }
}

pub(crate) fn read<T: serde::de::DeserializeOwned>(text: &str) -> Result<T, Failed> {
    serde_json::from_str(text).map_err(|_| Failed::Status {
        status: 200,
        code: None,
    })
}
