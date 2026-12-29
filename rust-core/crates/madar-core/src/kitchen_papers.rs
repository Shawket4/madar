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
/// Where the branch has a hub, a paper older than this says when it was ordered:
/// its round may have been a long time on its way.
const ORDERED_AT_AFTER_MS: i64 = 15 * 60_000;
const K_PAPER: &str = "kitchen:paper:";
/// A change heard before its paper.
const K_EARLY: &str = "kitchen:paper-early:";
/// The last sale rung here, and what the kitchen was owed of its cart.
const K_SOLD: &str = "kitchen:sold";
/// What the app asks [`MadarCore::kitchen_papers_print_here`] for when a
/// whole-cart chit failed (`kFailedChit` in its `kitchen_papers.dart`).
const FAILED_CHIT: &str = "failed-chit";
/// The same when no printer was asked for the chit (`kUnsentChit` there).
const UNSENT_CHIT: &str = "unsent-chit";
/// In the id of a slip that says where the food of a chit still at the printer
/// goes now. It is for when that chit prints; the dishes' own papers, for when it
/// does not, name the table themselves.
const MOVED_CHIT: &str = ":moved-chit@";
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
    /// The bill line it came from: its place in the round, item, size, count
    /// (the whole line's, also where the kitchen had some of it before).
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
    /// The whole-cart chit that has this dish and was still at the printer when
    /// its order was sold or put on a bill: this one is for when that one fails.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    after: Option<String>,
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
    /// The kitchen may be cooking its dish: it printed, somebody said it needed
    /// no paper, or a printer was asked, for it or for an earlier paper of the
    /// dish (a changed note's, a chit's), and never answered.
    fn may_be_there(&self) -> bool {
        self.state != State::Waiting
            || self.tries > 0
            || self.slip.mark.is_some()
            || self.after.is_some()
    }
    /// See [`MOVED_CHIT`]; not one any more once the chit printed.
    fn waits_to_move(&self) -> bool {
        self.after.is_some() && self.id.contains(MOVED_CHIT)
    }
    /// Its own device is still to print it by itself.
    fn prints_itself(&self, now: i64, me: &str) -> bool {
        self.by == me
            && self.state == State::Waiting
            && self.tries == 0
            && (now - self.made).abs() < WAIT_MS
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

/// A line of an order as its papers have it: food still to be asked for, and
/// what the kitchen had before.
struct Part {
    /// Its line, and which part of that line it is.
    line: usize,
    part: usize,
    dish: cart::CartLineView,
    /// On paper, or on the screens: only a void speaks of it.
    had: bool,
    mark: Option<String>,
    after: Option<String>,
}

impl Part {
    /// A line in two parts has two papers for one printer.
    fn suffix(&self) -> String {
        match self.part {
            0 => String::new(),
            n => format!("+{n}"),
        }
    }
}

/// `changed`: how a paper says that only its note is new.
fn parts(lines: &[cart::CartLineView], owed: &cart::KitchenOwed, changed: &str) -> Vec<Part> {
    let mut out = Vec::new();
    for (line, l) in lines.iter().enumerate() {
        let new = |o: &cart::Owed| {
            o.new
                .get(&l.key)
                .copied()
                .unwrap_or(0)
                .clamp(0, l.qty.max(0))
        };
        let noted = |o: &cart::Owed| o.noted.get(&l.key).cloned();
        let now = new(&owed.now);
        let (chit, rest, note) = match &owed.after_chit {
            None => (None, now, noted(&owed.now)),
            // A note typed while the chit prints goes on a paper of its own, and
            // that one says the dish too, should the chit fail.
            Some((id, left)) => match noted(left) {
                Some(n) => (None, new(left).min(now), Some(n)),
                None => (Some(id), new(left).min(now), noted(&owed.now)),
            },
        };
        let mut had = l.qty;
        let mut part = 0;
        let mut add = |qty: i64, had: bool, note: Option<String>, after: Option<&String>| {
            if qty <= 0 {
                return;
            }
            let mut dish = l.clone();
            dish.qty = qty;
            let mark = note.is_some().then(|| changed.to_string());
            if note.is_some() {
                dish.kitchen_note = note;
            }
            let after = after.cloned();
            out.push(Part {
                line,
                part,
                dish,
                had,
                mark,
                after,
            });
            part += 1;
        };
        add(rest, false, None, None);
        had -= rest;
        if chit.is_some() {
            add(now - rest, false, None, chit);
            had -= now - rest;
        }
        if let Some((qty, note)) = note {
            let qty = qty.min(had);
            add(qty, false, Some(note), chit);
            had -= qty;
        }
        add(had, true, None, None);
    }
    out
}

impl MadarCore {
    /// Where a paper of this part starts out.
    fn part_state(&self, p: &Part) -> State {
        let printed = |chit: &String| cart::chit_printed(&self.store, chit);
        if p.had || p.after.as_ref().is_some_and(printed) {
            State::Printed
        } else {
            State::Waiting
        }
    }

    /// What the kitchen has not had of a cart about to be spent.
    fn owed_to_kitchen(&self, table_id: Option<&str>, paper: bool) -> cart::KitchenOwed {
        let (loc, again) = (self.current_locale(), self.chit_again());
        // Unreadable: all of it, twice rather than never.
        cart::kitchen_owed(&self.store, table_id, paper, &loc, &again).unwrap_or_else(|_| {
            let lines = cart::lines(&self.store, table_id).unwrap_or_default();
            cart::KitchenOwed {
                now: cart::Owed {
                    new: lines.into_iter().map(|l| (l.key, l.qty)).collect(),
                    ..Default::default()
                },
                after_chit: None,
            }
        })
    }

    fn note_changed_mark(&self) -> String {
        i18n::tr(&self.current_locale(), "kitchen.slip_note_changed")
            .replace("{time}", &self.chit_time())
    }

    /// The mark of a section's own paper for a dish the screens had and no paper:
    /// nobody here knows whether that section has a screen, and it may have made it.
    fn screens_had_mark(&self, p: &Part, line: &str, owed: &cart::KitchenOwed) -> Option<String> {
        let unseen = owed.now.new.get(line).copied().unwrap_or(0);
        (!p.had && p.mark.is_none() && p.dish.qty > unseen).then(|| {
            i18n::tr(&self.current_locale(), "kitchen.slip_maybe_copy")
                .replace("{time}", &self.chit_time())
        })
    }

    /// Remember what the kitchen is owed of a counter cart, as its sale spends it
    /// ([`Self::keep_sale_papers`]): at this till's printer, then at a section's own.
    pub(crate) fn note_owed_by_sale(&self, table_id: Option<&str>, order_id: &str) {
        let owed = [false, true].map(|own_printer| self.owed_to_kitchen(table_id, own_printer));
        put(&self.store, K_SOLD, "", &(order_id, owed));
    }

    /// The whole-cart chit `id` printed: the papers that waited for it are not
    /// needed any more, and a slip may say where its food goes now.
    pub(crate) fn chit_came_out(&self, id: &str) {
        {
            let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
            for mut p in read(&self.store) {
                if p.waits_to_move() && p.after.as_deref() == Some(id) && p.state == State::Waiting
                {
                    p.after = None;
                    p.made = self.corrected_now_ms();
                    put(&self.store, K_PAPER, &p.id, &p);
                }
            }
        }
        self.set_papers(
            |p| p.after.as_deref() == Some(id) && p.state == State::Waiting,
            State::Printed,
            false,
        );
    }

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
    ///
    /// Of a cart sent ahead, only what the kitchen has not had: a section's own
    /// printer is owed what no paper had, this till's what no screen had either.
    /// Food on paper already is not asked for again; one slip a printer says that
    /// it goes to this table now.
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
        let changed = self.note_changed_mark();
        let told = cart::table_on_paper(&self.store, table_id).ok().flatten();
        let chit_told = cart::table_on_chit(&self.store, table_id).ok().flatten();
        let mut out = Vec::new();
        let mut moved: Vec<Paper> = Vec::new();
        // Of food the screens had and no paper, no slip can say that it moved.
        let no_paper = self.owed_to_kitchen(table_id, true).now.new;
        let on_paper = |l: &cart::CartLineView| no_paper.get(&l.key).is_none_or(|n| *n < l.qty);
        let owed = [false, true].map(|own_printer| self.owed_to_kitchen(table_id, own_printer));
        for own_printer in [false, true] {
            for mut p in parts(lines, &owed[usize::from(own_printer)], &changed) {
                let l = &lines[p.line];
                if own_printer {
                    p.mark = self.screens_had_mark(&p, &l.key, &owed[0]).or(p.mark);
                }
                let dishes =
                    self.round_slips(p.dish.clone(), table_label.clone(), ticket_ref.clone());
                for (dish, (mut slip, target)) in dishes.into_iter().enumerate() {
                    if target.host.is_some() != own_printer {
                        continue;
                    }
                    slip.top_notes = notes.clone();
                    slip.mark.clone_from(&p.mark);
                    let printer = target.host.clone().unwrap_or_else(|| "till".into());
                    let paper = Paper {
                        id: format!("{round_id}:{}.{dish}{}@{printer}", p.line, p.suffix()),
                        act: round_id.to_string(),
                        kind: Kind::Make,
                        bill: Some(bill.to_string()),
                        round,
                        line: p.line,
                        item_id: l.item_id.clone(),
                        name: l.name.clone(),
                        size: l.size_label.clone(),
                        qty: l.qty,
                        needed: needed || target.host.is_some(),
                        slip,
                        target,
                        by: by.clone(),
                        made: now,
                        state: self.part_state(&p),
                        tries: 0,
                        tried: 0,
                        after: p.after.clone(),
                    };
                    let elsewhere = if p.had {
                        on_paper(l) && told != table_label
                    } else {
                        p.after.is_some() && chit_told != table_label
                    };
                    if elsewhere && paper.needed && table_label.is_some() {
                        let which = if p.had { ":moved@" } else { MOVED_CHIT };
                        let id = format!("{round_id}{which}{printer}");
                        match moved.iter_mut().find(|m| m.id == id) {
                            Some(m) => m.slip.items.extend(paper.slip.items.clone()),
                            None => {
                                let mut m = paper.clone();
                                m.id = id;
                                // Not a dish: no void looks for it.
                                m.bill = None;
                                m.state = State::Waiting;
                                m.slip.mark = Some(
                                    i18n::tr(&self.current_locale(), "kitchen.slip_moved")
                                        .replace("{table}", table_label.as_deref().unwrap_or("")),
                                );
                                moved.push(m);
                            }
                        }
                    }
                    out.push(paper);
                }
            }
        }
        out.extend(moved);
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
        if self.hub_tells(&msg_id, "kitchen", event, &data) {
            return;
        }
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
    /// and an app opened again later prints nothing: it offers them instead. Not
    /// the ones that wait for a whole-cart chit
    /// ([`Self::kitchen_papers_print_here`]).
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
            .filter(|p| p.prints_itself(now, &me) && p.prints_on(has_printer))
            .filter(|p| p.after.is_none())
            .collect();
        self.take(mine, width, till_brand, false)
    }

    /// **Print here**: what did not print of `act`, for this device's printer,
    /// or the section's own when this device has none. Every one of them says so:
    /// REPRINT and the time when a printer was asked for it before, MAY BE A COPY
    /// and the time when nobody knows of one that was.
    ///
    /// `act` [`FAILED_CHIT`]: the whole-cart chit this device was printing failed,
    /// and its order was taken meanwhile. The dishes of it, as a REPRINT, each at
    /// its own printer; the rest of the order prints by itself
    /// ([`Self::kitchen_papers_to_print`]). [`UNSENT_CHIT`]: the same where no
    /// printer was asked for the chit, so they are no reprint.
    pub fn kitchen_papers_print_here(
        &self,
        act: String,
        width: u32,
        till_brand: PrinterBrand,
        has_printer: bool,
    ) -> Vec<KitchenPaperView> {
        let (now, me) = (self.corrected_now_ms(), self.lan_device_id());
        let _taking = TAKING.lock().unwrap_or_else(|e| e.into_inner());
        let chit = act == FAILED_CHIT || act == UNSENT_CHIT;
        let asked = |p: &Paper| {
            if chit {
                p.after.is_some() && p.prints_itself(now, &me)
            } else {
                p.act == act && p.state == State::Waiting
            }
        };
        let mut rows: Vec<Paper> = read(&self.store)
            .into_iter()
            .filter(|p| asked(p) && p.prints_on(has_printer))
            .collect();
        let moves: Vec<String> = rows
            .iter()
            .filter(|p| p.waits_to_move())
            .map(|p| p.id.clone())
            .collect();
        rows.retain(|p| !p.waits_to_move());
        self.set_papers(|p| moves.contains(&p.id), State::LetGo, false);
        if has_printer && !chit {
            for p in &mut rows {
                p.target = ChitPrinterTarget::till();
            }
        }
        self.take(rows, width, till_brand, act != UNSENT_CHIT)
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
        let (now, hub_on) = (self.corrected_now_ms(), self.hub_on());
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
                    let key = if p.tries > 0 || p.after.is_some() {
                        "kitchen.slip_reprint"
                    } else {
                        "kitchen.slip_maybe_copy"
                    };
                    marks.push(i18n::tr(&loc, key).replace("{time}", &time));
                }
                let late = p.kind == Kind::Make && now - p.made > ORDERED_AT_AFTER_MS;
                if let Some(words) = (hub_on && late)
                    .then(|| madar_time::wire::from_unix_millis(p.made))
                    .flatten()
                    .and_then(|at| self.kitchen_ordered_at(&at.rfc3339()))
                {
                    marks.push(words);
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

    /// "Ordered at 2:05 PM", for a kitchen screen or paper that shows it once the
    /// order is old. `None` where the branch has no hub.
    pub fn kitchen_ordered_at(&self, created_at: &str) -> Option<String> {
        if !self.hub_on() {
            return None;
        }
        let loc = self.current_locale();
        let time = timefmt::format(&self.store, created_at, timefmt::TimeStyle::Time, &loc);
        Some(i18n::tr(&loc, "kitchen.ordered_at").replace("{time}", &time))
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
    /// some of, or had with another note, `unsent` has that part alone. What was
    /// noted as the sale spent the cart wins over it. A section's own printer is
    /// owed what no paper had, as a round's is ([`Self::round_papers`]). Empty when
    /// this till prints no chits by itself.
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
        // As it was when the sale spent the cart: the chit may have printed since
        // the caller read it.
        let sold = get::<(String, [cart::KitchenOwed; 2])>(&self.store, K_SOLD, "");
        let owed = match sold.filter(|(id, _)| *id == order_id) {
            Some((_, owed)) => owed,
            None => {
                // Not food: it is there already, with another note.
                let noted = |u: &cart::CartLineView| {
                    let sold = lines.iter().find(|l| l.key == u.key);
                    sold.is_some_and(|l| l.kitchen_note != u.kitchen_note)
                };
                let (noted, new) = unsent.into_iter().partition(noted);
                let owed = cart::KitchenOwed {
                    now: cart::Left { new, noted }.into(),
                    after_chit: None,
                };
                [owed.clone(), owed]
            }
        };
        let changed = self.note_changed_mark();
        let all = [false, true].into_iter().flat_map(|own_printer| {
            let of = parts(&lines, &owed[usize::from(own_printer)], &changed);
            of.into_iter().map(move |p| (own_printer, p))
        });
        for (own_printer, mut p) in all {
            let l = &lines[p.line];
            if own_printer {
                p.mark = self.screens_had_mark(&p, &l.key, &owed[0]).or(p.mark);
            }
            let chits = self.auto_kitchen_chits(
                vec![p.dish.clone()],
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
                if c.target.host.is_some() != own_printer {
                    continue;
                }
                let printer = c.target.host.as_deref().unwrap_or("till");
                let mut slip = c.chit;
                slip.mark.clone_from(&p.mark);
                new.push(Paper {
                    id: format!("{act}:{}.{dish}{}@{printer}", p.line, p.suffix()),
                    act: act.clone(),
                    kind: Kind::Make,
                    bill: None,
                    round: 0,
                    line: p.line,
                    item_id: l.item_id.clone(),
                    name: l.name.clone(),
                    size: l.size_label.clone(),
                    qty: l.qty,
                    slip,
                    target: c.target,
                    needed: true,
                    by: by.clone(),
                    made: now,
                    state: self.part_state(&p),
                    tries: 0,
                    tried: 0,
                    after: p.after.clone(),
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
                after: None,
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
        // And the slip that says where food sent ahead goes now.
        let ids: Vec<String> = gone.iter().map(|p| p.id.clone()).collect();
        let whole = |p: &Paper| item_id.is_none() && gone.iter().any(|g| g.act == p.act);
        self.set_papers(|p| ids.contains(&p.id) || whole(p), State::Voided, false);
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
            .filter(Paper::may_be_there)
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
