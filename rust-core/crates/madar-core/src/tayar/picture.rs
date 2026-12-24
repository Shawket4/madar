//! From the last answer and the words that wait to what the screens show: every
//! label, figure and time of Tayar. Nothing here keeps, asks or changes
//! anything.

use std::collections::BTreeMap;

use madar_delivery::api::RiderStopCustomer;
use madar_delivery::app::{counts_from, AppCount, AppMethod, AppOrder, AppState, DoorWord};
use madar_delivery::carry::{self, Paid};
use madar_delivery::door::{self, Opens, Outcome, Said, Unanswered};
use madar_time::{OffsetDateTime, Tz};
use uuid::Uuid;

use super::{Took, Waiting};
use crate::{customers, display, i18n};

// ── What the app draws ──────────────────────────────────────────────────────

/// How an order in the list stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TayarStopState {
    ToDo,
    Delivered,
    NotDelivered,
    Cancelled,
}

/// One line of the bag.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TayarBagLine {
    pub qty: i64,
    pub name: String,
}

/// What the rider said at a door, worded.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TayarSaid {
    pub delivered: bool,
    /// The method's wire name; `None` when it was paid before it left.
    pub method: Option<String>,
    pub method_label: Option<String>,
    /// The part in cash beside a method that is not cash.
    pub cash_minor: Option<i64>,
    /// `no_answer` | `refused` | `wrong_address` | `other`.
    pub reason: Option<String>,
    pub reason_label: Option<String>,
    pub at: String,
    /// The shop has it. `false`: kept here until there is signal.
    pub sent: bool,
}

/// What the rider says at a door.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct TayarWord {
    pub delivered: bool,
    pub method: Option<String>,
    pub cash_minor: Option<i64>,
    pub reason: Option<String>,
}

/// One order the rider has, or has to bring back.
#[derive(Clone, Debug, PartialEq)]
pub struct TayarStop {
    pub id: String,
    /// The number on the bag: `D42`.
    pub number: String,
    pub state: TayarStopState,
    pub name: Option<String>,
    /// As it is dialled: `01001234567`.
    pub phone: Option<String>,
    /// One line, every part named.
    pub address: Option<String>,
    pub landmark: Option<String>,
    pub note: Option<String>,
    /// Both or neither.
    pub lat: Option<f64>,
    pub lng: Option<f64>,
    pub lines: Vec<TayarBagLine>,
    /// The bill, paid already or not.
    pub total_minor: i64,
    /// What to take at the door; 0 when it is paid.
    pub collect_minor: i64,
    pub collect_label: String,
    pub paid: bool,
    /// How it was paid, or how the customer said they would pay.
    pub said_method: Option<String>,
    pub said_label: Option<String>,
    pub left_at: String,
    pub word: Option<TayarSaid>,
}

/// A way this branch takes money.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TayarMethod {
    pub name: String,
    pub label: String,
    pub is_cash: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TayarBringKind {
    /// Cash for the cashier. These lines add up to [`TayarPicture::bring_minor`].
    Cash,
    /// Paid another way: nothing to bring.
    NotCash,
    /// The bag itself.
    Bag,
    /// Nothing was said about it yet: its money is still at the door.
    StillOut,
}

/// One line of what to bring the cashier.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TayarBringLine {
    pub order_id: String,
    pub number: String,
    pub kind: TayarBringKind,
    pub what: String,
    /// Empty for a bag.
    pub amount_label: String,
}

/// A count the cashier took.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TayarCount {
    pub id: String,
    pub title: String,
    pub detail: String,
    /// Why it was short, when it was.
    pub short: Option<String>,
}

/// Everything the app draws.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct TayarPicture {
    /// A rider is connected, or the demo is on. `false`: the scan screen.
    pub connected: bool,
    pub demo: bool,
    /// Why the phone was disconnected, for the scan screen.
    pub ended: Option<String>,
    pub rider: String,
    pub shop: String,
    pub shop_phone: Option<String>,
    /// Both or neither.
    pub shop_lat: Option<f64>,
    pub shop_lng: Option<f64>,
    /// The last ask got an answer.
    pub online: bool,
    /// When the list was last right.
    pub checked_at: Option<String>,
    /// Why the list may be old, or what waits here is not safe: the line over
    /// it. `None` while all is well.
    pub note: Option<String>,
    /// Money in the rider's pocket that no list asks for any more.
    pub notices: Vec<String>,
    /// Words kept here and not sent yet.
    pub unsent: i64,
    /// Cancelled first; then to do, in the order they left; then what was said.
    pub stops: Vec<TayarStop>,
    /// The cash for the cashier, by what was said at the doors.
    pub bring_label: String,
    pub bring_minor: i64,
    pub bring: Vec<TayarBringLine>,
    /// The cash still at the doors nothing was said about.
    pub still_label: String,
    pub still_minor: i64,
    /// Orders delivered today, counted and not.
    pub done_today: i64,
    pub counts: Vec<TayarCount>,
    pub methods: Vec<TayarMethod>,
    /// The branch's map on this phone.
    pub map_path: Option<String>,
    /// Where to get a newer Tayar, when this one is too old.
    pub newer: Option<String>,
}

pub(super) fn said_text(s: &str) -> Option<String> {
    let s = s.trim();
    (!s.is_empty()).then(|| s.to_string())
}

pub(super) fn fill(words: &str, blanks: &[(&str, &str)]) -> String {
    blanks.iter().fold(words.to_string(), |w, (name, value)| {
        w.replace(&format!("{{{name}}}"), value)
    })
}

// ── How it is drawn ─────────────────────────────────────────────────────────────

/// One order's word, wherever it is.
pub(super) struct Spoken<'a> {
    pub(super) word: &'a DoorWord,
    outcome: Outcome,
    at: OffsetDateTime,
    sent: bool,
}

/// An answer, the words that wait, and what is needed to say them.
pub(super) struct Draw<'a> {
    pub(super) state: &'a AppState,
    words: &'a BTreeMap<Uuid, Waiting>,
    pub(super) now: OffsetDateTime,
    lang: &'a str,
    tz: Tz,
}

impl<'a> Draw<'a> {
    pub(super) fn new(
        state: &'a AppState,
        words: &'a BTreeMap<Uuid, Waiting>,
        now: OffsetDateTime,
        lang: &'a str,
    ) -> Self {
        let tz = madar_time::zone_or_default(Some(&state.timezone)).tz;
        Draw {
            state,
            words,
            now,
            lang,
            tz,
        }
    }

    pub(super) fn tr(&self, key: &str) -> String {
        i18n::tr(self.lang, key)
    }

    pub(super) fn money(&self, minor: i64) -> String {
        display::format_money(minor, &self.state.currency, self.lang, false)
    }

    /// On the branch's clock; with the day when it was not today.
    fn time(&self, at: OffsetDateTime) -> String {
        let local = |t| madar_time::local_datetime(self.tz, t);
        display::format_stamp(local(at), local(self.now), self.lang)
    }

    /// Words somebody typed, inside a sentence of ours.
    fn typed(&self, words: &str) -> String {
        display::typed(words, i18n::is_arabic(self.lang))
    }

    pub(super) fn order(&self, id: &str) -> Option<&'a AppOrder> {
        let same = |o: &&AppOrder| o.stop.order_id.to_string() == id;
        self.state.orders.iter().find(same)
    }

    fn method(&self, name: &str) -> Option<&'a AppMethod> {
        self.state.methods.iter().find(|m| m.name == name)
    }

    /// Whether the shop takes it, and whether it is cash.
    fn takes(&self, name: &str) -> Option<bool> {
        self.method(name).map(|m| m.is_cash)
    }

    fn label_of(&self, name: &str, en: Option<&String>, ar: Option<&String>) -> String {
        let (own, other) = if i18n::is_arabic(self.lang) {
            (ar, en)
        } else {
            (en, ar)
        };
        if let Some(said) = [own, other]
            .into_iter()
            .flatten()
            .find_map(|w| said_text(w))
        {
            return said;
        }
        let key = format!("tayar.method.{name}");
        let word = self.tr(&key);
        if word != key {
            return word;
        }
        let spaced = name.replace('_', " ");
        let mut letters = spaced.chars();
        let first = letters.next().map(|c| c.to_uppercase().to_string());
        first.unwrap_or_default() + letters.as_str()
    }

    fn label(&self, name: &str) -> String {
        let m = self.method(name);
        self.label_of(
            name,
            m.and_then(|m| m.en.as_ref()),
            m.and_then(|m| m.ar.as_ref()),
        )
    }

    /// `cash` where there is one, else the first that is not an aggregator's:
    /// the till's rule.
    fn cash(&self) -> &'a str {
        let mut cash = self.state.methods.iter().filter(|m| m.is_cash);
        cash.clone()
            .find(|m| m.name == "cash")
            .or_else(|| cash.find(|m| !m.name.starts_with("talabat")))
            .map_or("cash", |m| m.name.as_str())
    }

    /// How it is paid if everything goes as said.
    fn as_said(&self, o: &'a AppOrder) -> &'a str {
        let takes = |m: &str| self.takes(m).is_some();
        carry::pays_by(o.prepaid.as_deref(), o.said.as_deref(), self.cash(), takes)
    }

    /// The number of the next word about this order: one more than the shop has
    /// had, and than the one that waits here.
    pub(super) fn next_n(&self, o: &AppOrder) -> i64 {
        let waits = self.words.get(&o.stop.order_id).map_or(0, |w| w.n);
        o.door_n.max(waits) + 1
    }

    /// What was said about this order: what waits here, else what the server
    /// has. An outcome a newer server knows and this build does not is no word.
    pub(super) fn spoken(&self, o: &'a AppOrder) -> Option<Spoken<'a>> {
        let (word, at, sent) = match self.words.get(&o.stop.order_id) {
            Some(w) => (w.word.as_ref()?, w.tapped, false),
            None => (o.door.as_ref()?, o.door_at.unwrap_or(o.out_at), true),
        };
        Some(Spoken {
            word,
            outcome: Outcome::parse(&word.outcome)?,
            at,
            sent,
        })
    }

    fn reason(&self, code: Option<&str>) -> String {
        let code = code.filter(|c| door::REASONS.contains(c));
        self.tr(&format!("tayar.door.{}", code.unwrap_or("other")))
    }

    fn address(&self, c: &RiderStopCustomer) -> Option<String> {
        let said = |part: &Option<String>| {
            let words = said_text(part.as_ref()?)?;
            Some(self.typed(&words))
        };
        let named = |key: &str, part: &Option<String>| {
            Some(fill(&self.tr(key), &[("number", &said(part)?)]))
        };
        let street = said(&c.address_line);
        // In a mall it is a shop's number, not a flat's.
        let unit = match street {
            Some(_) => "tayar.order.flat",
            None => "tayar.order.unit",
        };
        let parts: Vec<String> = [
            said(&c.place_name),
            street,
            named("tayar.order.floor", &c.floor),
            named(unit, &c.unit_number),
        ]
        .into_iter()
        .flatten()
        .collect();
        let comma = self.tr("tayar.comma");
        (!parts.is_empty()).then(|| parts.join(&comma))
    }

    fn said(&self, s: &Spoken<'_>) -> TayarSaid {
        let delivered = s.outcome == Outcome::Delivered;
        TayarSaid {
            delivered,
            method: s.word.method.clone(),
            method_label: s.word.method.as_deref().map(|m| self.label(m)),
            cash_minor: s.word.cash,
            reason: s.word.reason.clone(),
            reason_label: (!delivered).then(|| self.reason(s.word.reason.as_deref())),
            at: self.time(s.at),
            sent: s.sent,
        }
    }

    fn stop(&self, o: &'a AppOrder) -> TayarStop {
        let spoken = self.spoken(o);
        let c = o.stop.customer.as_ref();
        let pin = c.and_then(|c| c.lat.zip(c.lng));
        let by = o.prepaid.as_deref().or(o.said.as_deref());
        // The order carries its own words for the method, for one the shop has
        // switched off since.
        let own = o.stop.pays_by.as_ref().filter(|p| Some(&*p.name) == by);
        TayarStop {
            id: o.stop.order_id.to_string(),
            number: o.stop.number.clone(),
            state: match &spoken {
                _ if o.stop.cancelled => TayarStopState::Cancelled,
                None => TayarStopState::ToDo,
                Some(s) if s.outcome == Outcome::Delivered => TayarStopState::Delivered,
                Some(_) => TayarStopState::NotDelivered,
            },
            name: c.and_then(|c| said_text(&c.name)),
            phone: c
                .and_then(|c| said_text(&c.phone))
                .map(|p| customers::dialled(&p)),
            address: c.and_then(|c| self.address(c)),
            landmark: c.and_then(|c| said_text(c.landmark.as_ref()?)),
            note: c.and_then(|c| said_text(c.note.as_ref()?)),
            lat: pin.map(|p| p.0),
            lng: pin.map(|p| p.1),
            lines: o
                .stop
                .lines
                .iter()
                .map(|l| TayarBagLine {
                    qty: l.qty,
                    name: l.name.clone(),
                })
                .collect(),
            total_minor: o.total,
            collect_minor: o.stop.collect,
            collect_label: self.money(o.stop.collect),
            paid: o.prepaid.is_some() || o.stop.collect == 0,
            said_method: by.map(str::to_string),
            said_label: by.map(|name| match own {
                Some(p) => self.label_of(name, p.en.as_ref(), p.ar.as_ref()),
                None => self.label(name),
            }),
            left_at: self.time(o.out_at),
            word: spoken.map(|s| self.said(&s)),
        }
    }

    /// Cancelled first, then to do, then what was said; within each, in the
    /// order they left, which is the server's.
    pub(super) fn stops(&self) -> Vec<TayarStop> {
        let mut stops: Vec<TayarStop> = self.state.orders.iter().map(|o| self.stop(o)).collect();
        stops.sort_by_key(|s| match s.state {
            TayarStopState::Cancelled => 0,
            TayarStopState::ToDo => 1,
            TayarStopState::Delivered | TayarStopState::NotDelivered => 2,
        });
        stops
    }

    /// The cash in the rider's pocket by this word about this order.
    pub(super) fn cash_of(&self, o: &AppOrder, w: &DoorWord) -> i64 {
        if Outcome::parse(&w.outcome) != Some(Outcome::Delivered) {
            return 0;
        }
        match w.method.as_deref().and_then(|m| self.takes(m)) {
            Some(true) => o.total,
            Some(false) => w.cash.unwrap_or(0),
            None => 0,
        }
    }

    /// Money nobody will ask for, in words.
    pub(super) fn took(&self, t: &Took) -> String {
        let key = match (t.cancelled, t.amount) {
            (true, 0) => "tayar.took.delivered",
            (true, _) => "tayar.took.cancelled",
            (false, _) => "tayar.took.gone",
        };
        self.took_words(key, t.amount, &t.number)
    }

    pub(super) fn took_words(&self, key: &str, amount: i64, number: &str) -> String {
        let blanks = [("amount", &*self.money(amount)), ("number", number)];
        fill(&self.tr(key), &blanks)
    }

    /// What one order brings to the cashier, by the rider's word about it.
    fn opens(&self, o: &'a AppOrder, s: &Spoken<'a>) -> Opens<'a> {
        let as_said = self.as_said(o);
        let order = Unanswered {
            total: o.total,
            out_at: Some(o.out_at),
            said: Some(Said {
                outcome: s.outcome,
                method: s.word.method.as_deref(),
                cash: s.word.cash,
                reason: s.word.reason.as_deref(),
                at: s.at,
                by: Uuid::nil(),
            }),
            as_said,
            prepaid: o.prepaid.as_deref(),
        };
        door::opens(&order, false, self.now, |m| self.takes(m))
    }

    /// What to bring, line by line, and the two figures over it: the cash they
    /// said they took, and what is still at the doors.
    fn bring(&self, stops: &[TayarStop]) -> (Vec<TayarBringLine>, i64, i64) {
        let mut paid: Vec<Paid> = Vec::new();
        let mut still: Vec<Paid> = Vec::new();
        let mut lines = Vec::new();
        for s in stops {
            let Some(o) = self.order(&s.id) else {
                continue;
            };
            let mut line = |kind, what: String, amount: Option<i64>| {
                lines.push(TayarBringLine {
                    order_id: s.id.clone(),
                    number: s.number.clone(),
                    kind,
                    what,
                    amount_label: amount.map(|a| self.money(a)).unwrap_or_default(),
                });
            };
            if o.stop.cancelled {
                line(TayarBringKind::Bag, self.tr("tayar.order.cancelled"), None);
                continue;
            }
            let Some(spoken) = self.spoken(o) else {
                if o.stop.collect == 0 {
                    line(TayarBringKind::StillOut, self.tr("tayar.order.paid"), None);
                    continue;
                }
                let method = self.as_said(o);
                still.push(Paid {
                    total: o.stop.collect,
                    is_cash: self.takes(method) == Some(true),
                    cash: None,
                });
                let how = self.label(method);
                line(TayarBringKind::StillOut, how, Some(o.stop.collect));
                continue;
            };
            match self.opens(o, &spoken) {
                Opens::Delivered { method, cash } => {
                    let p = Paid {
                        total: o.total,
                        is_cash: self.takes(method) == Some(true),
                        cash,
                    };
                    let in_cash = p.in_cash();
                    paid.push(p);
                    if p.is_cash {
                        line(TayarBringKind::Cash, self.label(method), Some(in_cash));
                    } else if in_cash > 0 {
                        let rest = [("method", &*self.label(method))];
                        let what = fill(&self.tr("tayar.cash.part"), &rest);
                        line(TayarBringKind::Cash, what, Some(in_cash));
                    } else if o.prepaid.is_some() {
                        let what = self.tr("tayar.cash.paid");
                        line(TayarBringKind::NotCash, what, Some(o.total));
                    } else {
                        line(TayarBringKind::NotCash, self.label(method), Some(o.total));
                    }
                }
                Opens::Back | Opens::StillOut => {
                    let why = s.word.as_ref().and_then(|w| w.reason_label.clone());
                    line(TayarBringKind::Bag, why.unwrap_or_default(), None);
                }
            }
        }
        (lines, carry::owed(&paid), carry::owed(&still))
    }

    fn count(&self, c: &AppCount) -> TayarCount {
        // A reason this build does not know shows no words.
        let why = match c.short.as_deref() {
            Some("owes") => Some("tayar.cash.owes"),
            Some("pay") => Some("tayar.cash.pay"),
            _ => None,
        };
        let short = why.map(|key| {
            let missing = self.money(c.cash_expected.saturating_sub(c.cash_counted));
            fill(&self.tr(key), &[("amount", &missing)])
        });
        let orders = i18n::tr_count(self.lang, "tayar.orders.count", c.orders);
        let orders = fill(&orders, &[("count", &c.orders.to_string())]);
        TayarCount {
            id: c.id.to_string(),
            title: fill(
                &self.tr("tayar.cash.took"),
                &[
                    ("amount", &self.money(c.cash_counted)),
                    ("name", &self.typed(&c.by)),
                ],
            ),
            detail: format!("{orders} · {}", self.time(c.at)),
            short,
        }
    }

    pub(super) fn picture(&self, p: &mut TayarPicture) {
        let s = self.state;
        // An evening kept from yesterday brings yesterday's counts.
        let from = counts_from(self.tz, self.now);
        let today: Vec<&AppCount> = s.counts.iter().filter(|c| c.at >= from).collect();
        p.rider = s.rider_name.clone();
        p.shop = [&s.shop_name, &s.branch_name]
            .into_iter()
            .filter_map(|n| said_text(n))
            .collect::<Vec<_>>()
            .join(" · ");
        p.shop_phone = s
            .shop_phone
            .as_deref()
            .and_then(said_text)
            .map(|n| customers::dialled(&n));
        let shop = s.shop_lat.zip(s.shop_lng);
        p.shop_lat = shop.map(|at| at.0);
        p.shop_lng = shop.map(|at| at.1);
        p.checked_at = Some(self.time(s.server_time));
        p.unsent = self.words.len() as i64;
        p.stops = self.stops();
        (p.bring, p.bring_minor, p.still_minor) = self.bring(&p.stops);
        p.bring_label = self.money(p.bring_minor);
        p.still_label = self.money(p.still_minor);
        p.newer = s.newer.clone();
        // Paid at the door after all, and to the shop as well.
        for o in s.orders.iter().filter(|o| o.prepaid.is_some()) {
            let took = self.spoken(o).map_or(0, |said| self.cash_of(o, said.word));
            if took > 0 && !o.stop.cancelled {
                let words = self.took_words("tayar.took.paid", took, &o.stop.number);
                p.notices.push(words);
            }
        }
        let here = |o: &&TayarStop| o.state == TayarStopState::Delivered;
        p.done_today = today.iter().map(|c| c.orders).sum::<i64>()
            + p.stops.iter().filter(here).count() as i64;
        p.counts = today.iter().map(|c| self.count(c)).collect();
        p.methods = s
            .methods
            .iter()
            .map(|m| TayarMethod {
                name: m.name.clone(),
                label: self.label(&m.name),
                is_cash: m.is_cash,
            })
            .collect();
        p.methods.sort_by_key(|m| !m.is_cash);
    }

    /// The word as it goes to the server, or the key of why not.
    pub(super) fn checked(&self, o: &'a AppOrder, w: &TayarWord) -> Result<DoorWord, &'static str> {
        if !w.delivered {
            let known = |r: &&str| door::REASONS.contains(r);
            return Ok(DoorWord {
                outcome: Outcome::NotDelivered.as_str().into(),
                method: None,
                cash: None,
                reason: Some(w.reason.as_deref().filter(known).unwrap_or("other").into()),
            });
        }
        let word = |method: Option<&str>, cash| DoorWord {
            outcome: Outcome::Delivered.as_str().into(),
            method: method.map(str::to_string),
            cash,
            reason: None,
        };
        if o.prepaid.is_some() {
            return Ok(word(None, None));
        }
        // Nothing to take: nobody was asked how they paid.
        if o.stop.collect == 0 && w.method.is_none() {
            return Ok(word(Some(self.as_said(o)), None));
        }
        let method = w.method.as_deref().ok_or("tayar.err.how_paid")?;
        match (
            self.takes(method).ok_or("tayar.err.how_paid")?,
            w.cash_minor,
        ) {
            (true, _) | (false, None) => Ok(word(Some(method), None)),
            (false, Some(c)) if carry::is_a_part(c, o.total) => Ok(word(Some(method), Some(c))),
            (false, Some(_)) => Err("tayar.err.part"),
        }
    }
}
