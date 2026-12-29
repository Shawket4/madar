//! What the kitchen has on paper (owner, 2026-12-28).
//!
//! A round printed from the device that sent it, and nothing remembered that:
//! an app closed between "saved" and "printed" left food nobody cooked, and a
//! dish taken off a bill stayed on the rail of a kitchen that has no screen.
//! Every chit is a [`Paper`] now. It is written with the round itself, so it is
//! there whatever happens next, and it says whether a printer took it.
//!
//! - The device that sent it prints it, once, by itself: only that device, and
//!   only within [`WAIT_MS`]. After that nothing prints on its own.
//! - A paper no printer took is offered ([`MadarCore::kitchen_papers_due`]) on
//!   the sender and on every till of the shop's network that can print it:
//!   "Table 5's round has not printed", **Print here**, or let it go.
//! - Where screens take the work, a round no screen can have seen is offered the
//!   same way ([`Screens`]): the kitchen cannot see it, so somebody must know.
//! - Printed here, it says REPRINT, or MAY BE A COPY, and the time: two people
//!   pressing at once on two tills cannot put two plain papers on the rail.
//! - A void prints CANCELLED for the dishes already on paper, where the paper
//!   is all the kitchen has (routing `till`). A dish not printed yet simply
//!   never prints. Where screens take the work, the board says it.
//!
//! Never a reason to stop a sale, a round or a void: every write here is best
//! effort. The shop's network carries papers as display events (`paper.*`),
//! which an older device ignores.

use std::sync::Mutex;

use madar_time::ext::*;
use serde::{Deserialize, Serialize};

use crate::kds::ChitPrinterTarget;
use crate::receipt::{CartLineChit, KitchenSlip, KitchenSlipItem, PrinterBrand};
use crate::{branch_reads, cart, changes, i18n, kds, lan_sync, ledger, store, tickets, timefmt};
use crate::{CoreError, MadarCore};

/// How long a paper may take before it is offered, and how long its own device
/// may still print it by itself.
pub const WAIT_MS: i64 = 20_000;
/// A paper older than this is history: the food was cooked or it was not.
const OFFER_FOR_MS: i64 = 3 * 3_600_000;
/// How long papers are remembered (a bill can stay open all evening).
const KEEP_MS: i64 = 12 * 3_600_000;
/// A sale voided later than this was eaten long ago: the kitchen is not told. Nor
/// of a bill's dish this device has no paper of, sent longer ago than this.
const SALE_VOID_MS: i64 = 2 * 3_600_000;
const K_PAPER: &str = "kitchen:paper:";
/// A change heard before its paper.
const K_EARLY: &str = "kitchen:paper-early:";
/// Characters across a kitchen chit's preview.
const WIDTH: u32 = 48;
const EV_WAITING: &str = "paper.waiting";
const EV_STATE: &str = "paper.state";

/// When this device last knew of a kitchen screen on the shop's network.
const K_SCREEN_ON_LAN: &str = "kitchen:screen-on-lan";
/// The server's last word on the branch's kitchen screens ([`ScreenSeen`]).
const K_SCREEN_SEEN: &str = "kitchen:screen-seen";
/// A screen that hears of a round asks for it at once; one whose live
/// connection is down asks at least once a minute.
const SCREEN_ASKS_MS: i64 = 75_000;
/// And one with nothing to do asks within three minutes all the same.
const SCREEN_IS_QUIET_MS: i64 = 240_000;
/// This device's idea of the server's clock is known to the second only, and a
/// screen asks half a second after the round: one that asked just "before" it
/// has it.
const CLOCK_SLACK_MS: i64 = 2_000;
/// How soon the server's word is looked for again.
const ASK_AGAIN_MS: i64 = 10_000;

/// When a kitchen screen last asked the server for its work, and when the
/// server said so. Milliseconds on its clock.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize)]
struct ScreenSeen {
    seen: i64,
    asked: i64,
}

/// What this device knows of the branch's kitchen screens.
struct Screens {
    on_lan: i64,
    server: Option<ScreenSeen>,
    /// Ops that still wait here: their rounds are on no server.
    unsent: Vec<String>,
}

/// Whether a screen can have seen a round.
#[derive(Debug, PartialEq, Eq)]
enum Sight {
    /// It has, or nobody can say.
    Fine,
    /// Too early to say, or the server has not been asked since: look again in
    /// this many milliseconds.
    Early(i64),
    /// None has.
    Unseen,
}

impl Screens {
    fn sight(&self, p: &Paper, now: i64) -> Sight {
        // A screen on the network since it was sent has it from there.
        if self.on_lan >= p.made {
            return Sight::Fine;
        }
        let waits = self
            .unsent
            .iter()
            .any(|id| *id == p.act || Some(id) == p.bill.as_ref());
        let wait = match self.server {
            _ if waits => WAIT_MS,
            None => return Sight::Fine,
            Some(s) if s.seen >= p.made - CLOCK_SLACK_MS => return Sight::Fine,
            Some(s) if p.made - s.seen > SCREEN_IS_QUIET_MS => WAIT_MS,
            Some(_) => SCREEN_ASKS_MS,
        };
        let left = p.made + wait - now;
        if left > 0 {
            return Sight::Early(left);
        }
        match self.server {
            Some(s) if !waits && s.asked < p.made + wait => Sight::Early(ASK_AGAIN_MS),
            _ => Sight::Unseen,
        }
    }
}

/// In the order they win: two devices that heard different things agree on the
/// later one, in whatever order they hear them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub(crate) enum State {
    #[default]
    Waiting,
    /// Somebody said it is not needed.
    LetGo,
    Printed,
    /// Its dish was taken off.
    Voided,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Kind {
    #[default]
    Make,
    Cancelled,
}

/// One chit for one printer.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub(crate) struct Paper {
    /// From what it is for, its line and its printer: the same on every device.
    id: String,
    /// What it belongs to: a round, a sale or a void. Offered as one.
    act: String,
    #[serde(default)]
    kind: Kind,
    #[serde(default)]
    bill: Option<String>,
    #[serde(default)]
    round: i32,
    /// The bill line it came from: its place in the round, item, size, count.
    #[serde(default)]
    line: usize,
    #[serde(default)]
    item_id: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    size: Option<String>,
    #[serde(default)]
    qty: i64,
    slip: KitchenSlip,
    target: ChitPrinterTarget,
    /// Paper is how this kitchen works, so a missing one is worth a word. Not
    /// where screens take the work and this is a till's extra copy.
    #[serde(default)]
    needed: bool,
    /// The device that sent it.
    #[serde(default)]
    by: String,
    /// Milliseconds on the server's clock.
    made: i64,
    #[serde(default)]
    state: State,
    /// How often a printer was asked, and when last.
    #[serde(default)]
    tries: u32,
    #[serde(default)]
    tried: i64,
}

/// A change heard before its paper.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize)]
struct Early {
    state: State,
    tries: u32,
    at: i64,
}

/// What `paper.state` says.
#[derive(Serialize, Deserialize)]
struct StateSaid {
    id: String,
    state: State,
    tries: u32,
    at: i64,
}

impl Paper {
    fn prints_on(&self, has_printer: bool) -> bool {
        has_printer || self.target.host.is_some()
    }
    /// Worth telling somebody about, on a device that could print it.
    /// in this many milliseconds (0 or less: now). `None`: never.
    /// A sale rung on a device without a printer is told to it all the same:
    /// its shop prints every sale's dishes, so somebody must carry the news.
    fn due_in(&self, now: i64, has_printer: bool, me: &str) -> Option<i64> {
        let mine = self.act.starts_with("sale:") && self.by == me;
        (self.needed
            && self.state == State::Waiting
            && now - self.made < OFFER_FOR_MS
            && (mine || self.prints_on(has_printer)))
        .then(|| self.made.max(self.tried) + WAIT_MS - now)
        // Sent "later than now": this device's clock was put back since. Its own
        // device no longer prints it by itself (`kitchen_papers_to_print`), so it
        // is asked about now and not hours from now.
        .map(|ms| if ms >= 2 * WAIT_MS { 0 } else { ms })
    }
    /// A screen is to take it, and this device would say so if none can: the one
    /// that sent it, or one that can print it.
    fn for_a_screen(&self, now: i64, has_printer: bool, me: &str) -> bool {
        !self.needed
            && self.kind == Kind::Make
            && self.state == State::Waiting
            && now - self.made < OFFER_FOR_MS
            && (self.by == me || self.prints_on(has_printer))
    }
    /// The kitchen may be cooking from it: it printed, somebody said it needed
    /// no paper, or a printer was asked and never answered.
    fn may_be_there(&self) -> bool {
        self.state != State::Waiting || self.tries > 0
    }
    fn hear(&mut self, state: State, tries: u32, at: i64) {
        self.state = self.state.max(state);
        self.tries = self.tries.max(tries);
        self.tried = self.tried.max(at);
    }
}

/// One paper to print now.
#[derive(Clone, Debug)]
pub struct KitchenPaperView {
    pub id: String,
    pub chit: CartLineChit,
}

/// What has not printed, as one line of the notice.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KitchenPapersDueView {
    /// Names it to print it here or to let it go.
    pub act: String,
    /// "Table 5's round has not printed", in the app's language.
    pub words: String,
    pub count: u32,
    /// This device can print some of it.
    pub can_print: bool,
}

/// The notice: what has not printed, and when to look again.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct KitchenPapersNotice {
    pub papers: Vec<KitchenPapersDueView>,
    /// Milliseconds until a paper still on its way would be worth a word.
    /// `None`: nothing is on its way, so the next change is soon enough.
    pub next_ms: Option<i64>,
}

/// Each paper is its own row, so a round's write never carries an old copy of
/// another device's news. A change to one is read and written under this.
static ONE: Mutex<()> = Mutex::new(());
/// Picking papers to print and marking them asked for is one step: two calls at
/// the same moment never both get one. Taken before [`ONE`], never after.
static TAKING: Mutex<()> = Mutex::new(());

fn read(store: &store::Store) -> Vec<Paper> {
    let mut all: Vec<Paper> = store
        .kv_list_prefix(K_PAPER)
        .unwrap_or_default()
        .iter()
        .filter_map(|(_, j)| serde_json::from_str(j).ok())
        .collect();
    all.sort_by(|a, b| (a.made, &a.id).cmp(&(b.made, &b.id)));
    all
}

fn put<T: Serialize>(store: &store::Store, prefix: &str, id: &str, v: &T) {
    if let Ok(json) = serde_json::to_string(v) {
        let _ = store.kv_put(&format!("{prefix}{id}"), &json);
    }
}

fn get<T: serde::de::DeserializeOwned>(store: &store::Store, prefix: &str, id: &str) -> Option<T> {
    serde_json::from_str(&store.kv_get(&format!("{prefix}{id}")).ok()??).ok()
}

/// Forget what is too old to matter.
fn prune(store: &store::Store, now: i64) {
    for p in read(store).iter().filter(|p| now - p.made >= KEEP_MS) {
        let _ = store.kv_delete(&format!("{K_PAPER}{}", p.id));
    }
    for (key, j) in store.kv_list_prefix(K_EARLY).unwrap_or_default() {
        if serde_json::from_str::<Early>(&j).map_or(true, |e| now - e.at >= KEEP_MS) {
            let _ = store.kv_delete(&key);
        }
    }
}

/// Add papers not known yet, with what was already heard about them.
fn add(store: &store::Store, new: &[Paper]) {
    let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
    for p in new {
        if get::<Paper>(store, K_PAPER, &p.id).is_some() {
            continue;
        }
        let mut p = p.clone();
        if let Some(e) = get::<Early>(store, K_EARLY, &p.id) {
            p.hear(e.state, e.tries, e.at);
            let _ = store.kv_delete(&format!("{K_EARLY}{}", p.id));
        }
        put(store, K_PAPER, &p.id, &p);
    }
}

/// A `paper.*` event from the shop's network. `true` when it was one.
pub(crate) fn hear(store: &store::Store, event: &str, data: &str, now: i64) -> bool {
    match event {
        EV_WAITING => {
            prune(store, now);
            if let Ok(new) = serde_json::from_str::<Vec<Paper>>(data) {
                add(store, &new);
            }
        }
        EV_STATE => {
            if let Ok(s) = serde_json::from_str::<StateSaid>(data) {
                let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
                if let Some(mut p) = get::<Paper>(store, K_PAPER, &s.id) {
                    p.hear(s.state, s.tries, s.at);
                    put(store, K_PAPER, &s.id, &p);
                } else {
                    let mut e: Early = get(store, K_EARLY, &s.id).unwrap_or_default();
                    e.state = e.state.max(s.state);
                    e.tries = e.tries.max(s.tries);
                    e.at = e.at.max(s.at);
                    put(store, K_EARLY, &s.id, &e);
                }
            }
        }
        _ => return false,
    }
    store.emit_changes([changes::KITCHEN]);
    true
}

impl MadarCore {
    fn kitchen_paper_mode(&self) -> Option<String> {
        self.branch_field::<String>(branch_reads::F_ROUTING)
            .ok()
            .and_then(|s| s.value())
    }

    /// The kitchen is meant to read screens and this branch has none: never set
    /// up, or removed. Paper is all it gets then. `false` while this device has
    /// not heard which devices the branch has.
    fn screens_are_missing(&self, mode: Option<&str>) -> bool {
        if !matches!(mode, Some("kds") | Some("both")) {
            return false;
        }
        self.session_branch_id().is_ok_and(|b| {
            !crate::sync_pull::rows_of_type(&self.store, &b, "device").is_empty()
                && !self.branch_has_kitchen_screen(&b)
        })
    }

    /// The papers of a round about to be saved. Built before the write that
    /// saves it, which stores them with it ([`Self::keep_papers`]). `notes`: the
    /// round's own, as it is saved, on every paper of it ([`receipt::top_notes`]).
    #[allow(clippy::too_many_arguments, reason = "one caller shape, twice")]
    pub(crate) fn round_papers(
        &self,
        round_id: &str,
        bill: &str,
        round: i32,
        lines: &[cart::CartLineView],
        table_id: Option<&str>,
        ticket_ref: Option<String>,
        notes: Vec<String>,
    ) -> Vec<Paper> {
        let mode = self.kitchen_paper_mode();
        let needed =
            kds::till_shows_kitchen(mode.as_deref()) || self.screens_are_missing(mode.as_deref());
        let (now, by) = (self.corrected_now_ms(), self.lan_device_id());
        let table_label = crate::held::table_label(&self.store, table_id);
        let mut out = Vec::new();
        for (line, l) in lines.iter().enumerate() {
            let dishes = self.round_slips(l.clone(), table_label.clone(), ticket_ref.clone());
            for (dish, (mut slip, target)) in dishes.into_iter().enumerate() {
                slip.top_notes = notes.clone();
                let printer = target.host.as_deref().unwrap_or("till");
                out.push(Paper {
                    id: format!("{round_id}:{line}.{dish}@{printer}"),
                    act: round_id.to_string(),
                    kind: Kind::Make,
                    bill: Some(bill.to_string()),
                    round,
                    line,
                    item_id: l.item_id.clone(),
                    name: l.name.clone(),
                    size: l.size_label.clone(),
                    qty: l.qty,
                    needed: needed || target.host.is_some(),
                    slip,
                    target,
                    by: by.clone(),
                    made: now,
                    state: State::Waiting,
                    tries: 0,
                    tried: 0,
                });
            }
        }
        out
    }

    /// Remember papers, inside the write that made them (`Store::kv_atomic`):
    /// the round and its papers are saved together or not at all.
    pub(crate) fn keep_papers(&self, new: &[Paper]) {
        add(&self.store, new);
    }

    /// Tell the shop's network about them, once they are saved.
    pub(crate) fn say_papers(&self, new: &[Paper]) {
        let Some(act) = new.first().map(|p| p.act.clone()) else {
            return;
        };
        // Whether a kitchen screen has it is known only by asking the server
        // later ([`Screens::sight`]). Asked for here: the notice is read from a
        // thread that can start nothing.
        if self.screen_on_lan() + crate::lan::PEER_TTL_MS < new[0].made
            && new.iter().any(|p| p.kind == Kind::Make && !p.needed)
        {
            for ms in [WAIT_MS, SCREEN_ASKS_MS] {
                self.nudge_sync_after(std::time::Duration::from_millis(ms.unsigned_abs() + 1_000));
            }
        }
        self.store.emit_changes([changes::KITCHEN]);
        if let Ok(data) = serde_json::to_string(new) {
            self.say_paper_event(format!("paper:{act}"), EV_WAITING, data);
        }
    }

    fn say_paper_event(&self, msg_id: String, event: &'static str, data: String) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let at = self.corrected_now_ms();
        let entry = lan_sync::LogEntry {
            key: msg_id.clone(),
            topic: "kitchen".into(),
            event_type: event.into(),
            data: data.clone(),
            replay_op: None,
            origin: self.lan_device_id(),
            sent_at_ms: at,
        };
        let logged = self
            .store
            .with_conn(|c| lan_sync::log_insert(c, &branch, &entry, at))
            .unwrap_or(false);
        let relay = self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone();
        // A screen's tap may come from outside the runtime; catch-up still
        // carries what is logged.
        if let (true, Some(relay), Ok(rt)) = (logged, relay, tokio::runtime::Handle::try_current())
        {
            rt.spawn(async move {
                relay
                    .publish_with_id(msg_id, "kitchen", event, data, None, at)
                    .await;
            });
        }
    }

    /// Change the papers `pick` names and say so.
    fn set_papers(&self, pick: impl Fn(&Paper) -> bool, state: State, tried: bool) -> u32 {
        let now = self.corrected_now_ms();
        let mut said = Vec::new();
        {
            let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
            for mut p in read(&self.store).into_iter().filter(|p| pick(p)) {
                p.hear(
                    state,
                    p.tries + u32::from(tried),
                    if tried { now } else { 0 },
                );
                put(&self.store, K_PAPER, &p.id, &p);
                said.push(StateSaid {
                    id: p.id,
                    state: p.state,
                    tries: p.tries,
                    at: p.tried.max(p.made),
                });
            }
        }
        let n = said.len() as u32;
        for s in said {
            let key = format!("paper:{}:{:?}:{}", s.id, s.state, s.tries);
            if let Ok(data) = serde_json::to_string(&s) {
                self.say_paper_event(key, EV_STATE, data);
            }
        }
        if n > 0 {
            self.store.emit_changes([changes::KITCHEN]);
        }
        n
    }

    /// The papers this device should print now, by itself: its own, never
    /// tried, and just made. Asking takes them, so asking twice prints once,
    /// and an app opened again later prints nothing: it offers them instead.
    pub fn kitchen_papers_to_print(
        &self,
        width: u32,
        till_brand: PrinterBrand,
        has_printer: bool,
    ) -> Vec<KitchenPaperView> {
        let (now, me) = (self.corrected_now_ms(), self.lan_device_id());
        let _taking = TAKING.lock().unwrap_or_else(|e| e.into_inner());
        prune(&self.store, now);
        let mine: Vec<Paper> = read(&self.store)
            .into_iter()
            .filter(|p| {
                p.by == me
                    && p.state == State::Waiting
                    && p.tries == 0
                    && (now - p.made).abs() < WAIT_MS
                    && p.prints_on(has_printer)
            })
            .collect();
        self.take(mine, width, till_brand, false)
    }

    /// **Print here**: what did not print of `act`, for this device's printer,
    /// or the section's own when this device has none. Every one of them says so:
    /// REPRINT and the time when a printer was asked for it before, MAY BE A COPY
    /// and the time when nobody knows of one that was.
    pub fn kitchen_papers_print_here(
        &self,
        act: String,
        width: u32,
        till_brand: PrinterBrand,
        has_printer: bool,
    ) -> Vec<KitchenPaperView> {
        let _taking = TAKING.lock().unwrap_or_else(|e| e.into_inner());
        let rows: Vec<Paper> = read(&self.store)
            .into_iter()
            .filter(|p| p.act == act && p.state == State::Waiting && p.prints_on(has_printer))
            .map(|mut p| {
                if has_printer {
                    p.target = ChitPrinterTarget::till();
                }
                p
            })
            .collect();
        self.take(rows, width, till_brand, true)
    }

    fn take(
        &self,
        rows: Vec<Paper>,
        width: u32,
        till_brand: PrinterBrand,
        again: bool,
    ) -> Vec<KitchenPaperView> {
        if rows.is_empty() {
            return vec![];
        }
        let loc = self.current_locale();
        let time = timefmt::format(
            &self.store,
            &self.corrected_now().rfc3339(),
            timefmt::TimeStyle::Time,
            &loc,
        );
        let ids: Vec<String> = rows.iter().map(|p| p.id.clone()).collect();
        let out = rows
            .into_iter()
            .map(|p| {
                let mut slip = p.slip;
                let mut marks: Vec<String> = slip.mark.take().into_iter().collect();
                if p.kind == Kind::Cancelled {
                    marks.push(i18n::tr(&loc, "kitchen.slip_cancelled"));
                }
                // Never tried as far as this device knows. The one that sent it may
                // have died with the paper out, and two tills are offered it at
                // once: the cook is told to look for the other one.
                if again {
                    let key = if p.tries > 0 {
                        "kitchen.slip_reprint"
                    } else {
                        "kitchen.slip_maybe_copy"
                    };
                    marks.push(i18n::tr(&loc, key).replace("{time}", &time));
                }
                slip.mark = (!marks.is_empty()).then(|| marks.join(" · "));
                KitchenPaperView {
                    chit: self.routed_slip(slip, p.target, width, till_brand),
                    id: p.id,
                }
            })
            .collect();
        self.set_papers(|p| ids.contains(&p.id), State::Waiting, true);
        out
    }

    /// A printer took it.
    pub fn kitchen_paper_printed(&self, id: String) {
        self.set_papers(|p| p.id == id, State::Printed, false);
    }

    /// Not needed: the kitchen was told, or it is on the pass already. Nobody
    /// is asked about it again, on any device.
    pub fn kitchen_papers_let_go(&self, act: String) -> bool {
        self.set_papers(
            |p| p.act == act && p.state == State::Waiting,
            State::LetGo,
            false,
        ) > 0
    }

    /// Keep the server's word on when a kitchen screen last asked for its work.
    /// Read apart from the generated model, as `server_features` is.
    pub(crate) fn remember_kitchen_seen(&self, body: &str) {
        #[derive(Deserialize)]
        struct Said {
            server_time: String,
            #[serde(default)]
            kitchen_seen_at: Option<String>,
        }
        let ms = |at: &str| Some(crate::time_compat::api_instant(at)?.unix_millis());
        let said = serde_json::from_str::<Said>(body).ok().and_then(|s| {
            Some(ScreenSeen {
                seen: ms(s.kitchen_seen_at.as_deref()?)?,
                asked: ms(&s.server_time)?,
            })
        });
        if let Some(said) = said {
            put(&self.store, K_SCREEN_SEEN, "", &said);
        }
    }

    /// When a kitchen screen was last heard on the shop's network, as of now.
    fn screen_on_lan(&self) -> i64 {
        let relay = self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone();
        // Not "now": one switched off a moment ago is still on the list.
        if let Some(ago) = relay.and_then(|r| r.kitchen_screen_heard_ago()) {
            let heard = self.corrected_now_ms() - ago;
            put(&self.store, K_SCREEN_ON_LAN, "", &heard);
            return heard;
        }
        get(&self.store, K_SCREEN_ON_LAN, "").unwrap_or_default()
    }

    /// `None` where no kitchen screen takes the work.
    fn screens(&self) -> Option<Screens> {
        let branch = self.session_branch_id().ok()?;
        if self.kitchen_paper_mode().as_deref() != Some("kds")
            || !self.branch_has_kitchen_screen(&branch)
        {
            return None;
        }
        let waiting = self.store.list_active().unwrap_or_default();
        Some(Screens {
            on_lan: self.screen_on_lan(),
            // With no live stream (the Free plan) a screen asks every few
            // minutes at best: its silence says nothing.
            server: (!self.stream_less_plan())
                .then(|| get(&self.store, K_SCREEN_SEEN, ""))
                .flatten(),
            unsent: waiting.into_iter().map(|i| i.id).collect(),
        })
    }

    /// What has not printed [`WAIT_MS`] after it was sent, oldest first, and
    /// what no kitchen screen can have seen.
    /// `has_printer`: this device prints. One that does not is told only of
    /// papers for a section's own printer, which it can still reach.
    pub fn kitchen_papers_due(&self, has_printer: bool) -> KitchenPapersNotice {
        let (now, loc) = (self.corrected_now_ms(), self.current_locale());
        let me = self.lan_device_id();
        let mut out: Vec<KitchenPapersDueView> = Vec::new();
        let mut next_ms: Option<i64> = None;
        let papers = read(&self.store);
        let screens = papers
            .iter()
            .any(|p| p.for_a_screen(now, has_printer, &me))
            .then(|| self.screens())
            .flatten();
        for mut p in papers {
            let mut unseen = false;
            if let Some(screens) = screens
                .as_ref()
                .filter(|_| p.for_a_screen(now, has_printer, &me))
            {
                match screens.sight(&p, now) {
                    Sight::Fine => continue,
                    Sight::Early(ms) => {
                        next_ms = Some(next_ms.map_or(ms, |n| n.min(ms)));
                        continue;
                    }
                    Sight::Unseen => {
                        unseen = true;
                        p.needed = true;
                        // It goes away by itself once a screen has the round.
                        next_ms = Some(next_ms.map_or(ASK_AGAIN_MS, |n| n.min(ASK_AGAIN_MS)));
                    }
                }
            }
            match p.due_in(now, has_printer || (unseen && p.by == me), &me) {
                None => continue,
                Some(ms) if ms > 0 => {
                    next_ms = Some(next_ms.map_or(ms, |n| n.min(ms)));
                    continue;
                }
                Some(_) => {}
            }
            if let Some(d) = out.iter_mut().find(|d| d.act == p.act) {
                d.count += 1;
                d.can_print |= p.prints_on(has_printer);
                continue;
            }
            let filled = |s: &Option<String>| s.clone().filter(|s| !s.trim().is_empty());
            let key = |place: &str| match p.kind {
                Kind::Make if unseen => format!("kitchen.not_seen_{place}"),
                Kind::Make => format!("kitchen.not_printed_{place}"),
                Kind::Cancelled => format!("kitchen.cancel_not_printed_{place}"),
            };
            let words = match (filled(&p.slip.table_label), filled(&p.slip.ticket_ref)) {
                (Some(t), _) => i18n::tr(&loc, &key("table")).replace("{table}", t.trim()),
                (None, Some(r)) => i18n::tr(&loc, &key("order")).replace("{ref}", r.trim()),
                (None, None) => i18n::tr(&loc, &key("any")),
            };
            out.push(KitchenPapersDueView {
                can_print: p.prints_on(has_printer),
                act: p.act,
                words,
                count: 1,
            });
        }
        KitchenPapersNotice {
            papers: out,
            next_ms,
        }
    }

    /// A counter sale's papers, once it has landed. `lines` are the whole sale;
    /// what is not in `unsent` the kitchen already had ("Send to kitchen"), so it
    /// is remembered as printed and only a void speaks of it. Of a line it had
    /// some of, or had with another note, `unsent` has that part alone. Empty
    /// when this till prints no chits by itself.
    #[allow(
        clippy::too_many_arguments,
        reason = "mirrored 1:1 by the generated host bindings"
    )]
    pub fn keep_sale_papers(
        &self,
        order_id: String,
        order_ref: Option<String>,
        lines: Vec<cart::CartLineView>,
        unsent: Vec<cart::CartLineView>,
        table_label: Option<String>,
        dine_in: bool,
        order_note: Option<String>,
        kitchen_note: Option<String>,
        sold_by: Option<String>,
    ) -> Result<(), CoreError> {
        let act = self.sale_act(&order_id);
        let (now, by) = (self.corrected_now_ms(), self.lan_device_id());
        let mut new = Vec::new();
        let changed = i18n::tr(&self.current_locale(), "kitchen.slip_note_changed")
            .replace("{time}", &self.chit_time());
        let mut parts = Vec::new();
        for (line, l) in lines.into_iter().enumerate() {
            let left: Vec<_> = unsent.iter().filter(|u| u.key == l.key).cloned().collect();
            let mut had = l.clone();
            had.qty -= left.iter().map(|u| u.qty).sum::<i64>();
            for u in left {
                // Not food: it is there already, with another note.
                let mark = (u.kitchen_note != l.kitchen_note).then(|| changed.clone());
                parts.push((line, u, false, mark));
            }
            if had.qty > 0 {
                parts.push((line, had, true, None));
            }
        }
        let mut last = None;
        let mut part = 0;
        for (line, l, printed, mark) in parts {
            part = if last == Some(line) { part + 1 } else { 0 };
            last = Some(line);
            let (item_id, name, size, qty) = (
                l.item_id.clone(),
                l.name.clone(),
                l.size_label.clone(),
                l.qty,
            );
            let chits = self.auto_kitchen_chits(
                vec![l],
                table_label.clone(),
                order_ref.clone(),
                dine_in,
                order_note.clone(),
                kitchen_note.clone(),
                WIDTH,
                PrinterBrand::Epson,
                sold_by.clone(),
                false,
            )?;
            for (dish, c) in chits.into_iter().enumerate() {
                let printer = c.target.host.as_deref().unwrap_or("till");
                // A line in two parts has two papers for one printer.
                let of = if part == 0 {
                    String::new()
                } else {
                    format!("+{part}")
                };
                let mut slip = c.chit;
                slip.mark.clone_from(&mark);
                new.push(Paper {
                    id: format!("{act}:{line}.{dish}{of}@{printer}"),
                    act: act.clone(),
                    kind: Kind::Make,
                    bill: None,
                    round: 0,
                    line,
                    item_id: item_id.clone(),
                    name: name.clone(),
                    size: size.clone(),
                    qty,
                    slip,
                    target: c.target,
                    needed: true,
                    by: by.clone(),
                    made: now,
                    state: if printed {
                        State::Printed
                    } else {
                        State::Waiting
                    },
                    tries: 0,
                    tried: 0,
                });
            }
        }
        self.keep_papers(&new);
        self.say_papers(&new);
        Ok(())
    }

    fn sale_act(&self, order_id: &str) -> String {
        let key = self
            .store
            .with_conn(|c| ledger::order_key_for(c, order_id))
            .ok()
            .flatten()
            .unwrap_or_else(|| order_id.to_string());
        format!("sale:{key}")
    }

    /// Papers that say CANCELLED for `gone` (already on paper) and `unknown`
    /// (dishes this device has no word on: another device sent them, before it
    /// was here or off its network). One slip per printer. Nothing where the
    /// kitchen reads screens, and has one.
    fn cancel_papers(
        &self,
        act: String,
        table_label: Option<String>,
        ticket_ref: Option<String>,
        dishes: Vec<(ChitPrinterTarget, Vec<KitchenSlipItem>)>,
    ) {
        let mode = self.kitchen_paper_mode();
        let on_paper = mode.as_deref() == Some("till") || self.screens_are_missing(mode.as_deref());
        if dishes.is_empty() || !on_paper {
            return;
        }
        let loc = self.current_locale();
        let at = timefmt::format(
            &self.store,
            &self.corrected_now().rfc3339(),
            timefmt::TimeStyle::Time,
            &loc,
        );
        let mut slips: Vec<(ChitPrinterTarget, Vec<KitchenSlipItem>)> = Vec::new();
        for (target, items) in dishes {
            match slips.iter_mut().find(|(t, _)| t.host == target.host) {
                Some((_, all)) => all.extend(items),
                None => slips.push((target, items)),
            }
        }
        let new: Vec<Paper> = slips
            .into_iter()
            .enumerate()
            .map(|(i, (target, items))| Paper {
                id: format!("{act}:{i}@{}", target.host.as_deref().unwrap_or("till")),
                act: act.clone(),
                kind: Kind::Cancelled,
                bill: None,
                round: 0,
                line: i,
                item_id: String::new(),
                name: String::new(),
                size: None,
                qty: 0,
                slip: KitchenSlip {
                    table_label: table_label.clone(),
                    ticket_ref: ticket_ref.clone(),
                    at: at.clone(),
                    teller: self.chit_teller(None),
                    top_notes: vec![],
                    items,
                    service_mode: None,
                    mark: None,
                },
                target,
                needed: true,
                by: self.lan_device_id(),
                made: self.corrected_now_ms(),
                state: State::Waiting,
                tries: 0,
                tried: 0,
            })
            .collect();
        self.keep_papers(&new);
        self.say_papers(&new);
    }

    /// A bill, or some of its `lines`, was called off. Read `bill` before the
    /// void is queued: afterwards its lines read as voided.
    pub(crate) fn cancel_bill_papers(
        &self,
        bill: Option<&tickets::TicketView>,
        ticket_id: &str,
        item_id: Option<&str>,
    ) {
        let same = |b: &str| {
            b == ticket_id || self.server_ticket_id(b) == self.server_ticket_id(ticket_id)
        };
        let mut all: Vec<Paper> = read(&self.store)
            .into_iter()
            .filter(|p| p.kind == Kind::Make && p.bill.as_deref().is_some_and(same))
            .collect();
        // The rounds this device holds the papers of, called off ones included.
        let known: Vec<i32> = all.iter().map(|p| p.round).collect();
        all.retain(|p| p.state != State::Voided);
        let now = self.corrected_now_ms();
        let recent = |fired: &str| {
            madar_time::wire::parse_rfc3339(fired)
                .is_none_or(|t| now - t.unix_millis() < SALE_VOID_MS)
        };
        let mut gone: Vec<Paper> = Vec::new();
        let mut unknown = Vec::new();
        match (bill, item_id) {
            // The whole bill, papers of rounds still on their way included.
            (_, None) => gone.clone_from(&all),
            (None, Some(_)) => return,
            (Some(_), Some(_)) => {}
        }
        for l in bill.iter().flat_map(|b| &b.lines).filter(|l| !l.voided) {
            if item_id.is_some_and(|i| i != l.id) {
                continue;
            }
            let of_round = |p: &&Paper| p.round == l.round_number;
            if known.contains(&l.round_number) {
                if item_id.is_some() {
                    let is_it = |p: &&Paper| {
                        of_round(p)
                            && p.qty == i64::from(l.qty)
                            && (l.menu_item_id.as_deref() == Some(p.item_id.as_str())
                                || p.name == l.name)
                            && (p.size == l.size_label || l.is_combo)
                    };
                    // One of two equal lines: either, they are the same dish.
                    if let Some(first) = all.iter().find(is_it).map(|p| (p.act.clone(), p.line)) {
                        gone.extend(
                            all.iter()
                                .filter(|p| (p.act.clone(), p.line) == first)
                                .cloned(),
                        );
                    }
                }
                continue;
            }
            // Its papers were forgotten long ago, and so was the dish.
            if recent(&l.round_fired_at) {
                unknown.push(l.clone());
            }
        }
        let ids: Vec<String> = gone.iter().map(|p| p.id.clone()).collect();
        self.set_papers(|p| ids.contains(&p.id), State::Voided, false);
        let mut dishes: Vec<_> = gone
            .into_iter()
            .filter(Paper::may_be_there)
            .map(|p| (p.target, p.slip.items))
            .collect();
        dishes.extend(unknown.into_iter().map(|l| {
            let target = self.dish_target(l.menu_item_id.as_deref().unwrap_or_default());
            let item = KitchenSlipItem {
                item: l.name,
                qty: i64::from(l.qty),
                size_label: l.size_label,
                modifiers: l.modifiers,
                note: l.note,
                combo: None,
                recipe: vec![],
                steps: vec![],
            };
            (target, vec![item])
        }));
        let act = match item_id {
            Some(i) => format!("void:{i}"),
            None => format!("void:{}", self.server_ticket_id(ticket_id)),
        };
        self.cancel_papers(
            act,
            bill.and_then(|b| crate::held::table_label(&self.store, b.table_id.as_deref()))
                .or_else(|| all.iter().find_map(|p| p.slip.table_label.clone())),
            bill.and_then(|b| b.ticket_ref.clone())
                .or_else(|| all.iter().find_map(|p| p.slip.ticket_ref.clone())),
            dishes,
        );
    }

    /// A paid sale was voided: a dish still being made for it stops.
    pub(crate) fn cancel_sale_papers(&self, order_id: &str) {
        let (act, now) = (self.sale_act(order_id), self.corrected_now_ms());
        let gone: Vec<Paper> = read(&self.store)
            .into_iter()
            .filter(|p| p.act == act && p.kind == Kind::Make && p.state != State::Voided)
            .collect();
        self.set_papers(
            |p| p.act == act && p.kind == Kind::Make,
            State::Voided,
            false,
        );
        let first = gone.first().map(|p| p.slip.clone());
        let dishes = gone
            .into_iter()
            .filter(|p| now - p.made < SALE_VOID_MS)
            // A changed note's paper is about a dish that was sent ahead: it is
            // there whether this one printed or not.
            .filter(|p| p.may_be_there() || p.slip.mark.is_some())
            .map(|p| (p.target, p.slip.items))
            .collect();
        self.cancel_papers(
            format!("void:{act}"),
            first.as_ref().and_then(|s| s.table_label.clone()),
            first.and_then(|s| s.ticket_ref),
            dishes,
        );
    }
}

#[cfg(test)]
#[path = "kitchen_papers_tests.rs"]
mod tests;
