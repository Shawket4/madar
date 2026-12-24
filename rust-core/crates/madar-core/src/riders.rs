//! The shop's own riders: who has what, sending orders with one, and taking
//! the cash when they come back.
//!
//! The list and the orders are local rows (the `branch_settings` and `delivery`
//! feed types); sending, counting and changing the list need the server. The
//! rules are `madar_delivery`'s, run by the server too: who has an order now and
//! what they owe (`carry`), and how a count opens by what the rider said at the
//! door (`door`). The figures are worked out here; a screen adds nothing.

use std::collections::HashMap;
use std::time::Duration;

use madar_api::models::DeliveryOrder;
use madar_delivery::api;
use madar_delivery::carry::{self, Counted, Paid};
use madar_delivery::door::{self, Opens, Outcome, Said, Unanswered};
use madar_time::OffsetDateTime;
use reqwest::Method;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use uuid::Uuid;

use crate::branch_reads::F_DELIVERY;
use crate::delivery::DeliveryOrderView;
use crate::error::{CoreError, CoreResult};
use crate::menu::CachedPaymentMethod;
use crate::reservations::parse_uuid;
use crate::store::Store;
use crate::time_compat::{api_instant, OwnOffset};
use crate::{
    api_raw, attempts, changes, delivery, feed_reads, i18n, net, sync_pull, till, MadarCore,
};

/// The `client_ref` of every act sent and not yet answered ([`attempts`]).
const K_ATTEMPTS: &str = "riders:attempts";
/// The counts sent and not yet answered, by rider ([`KeptCount`]).
const K_COUNTS: &str = "riders:counts";
/// How long an act waits for the pull that redraws the screen.
const PULL_WAIT: Duration = Duration::from_secs(5);

const DELIVERED: &str = "delivered";
const BACK: &str = "back";
const STILL_OUT: &str = "still_out";

/// A rider, and what they have now.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RiderView {
    pub id: String,
    pub name: String,
    pub phone: Option<String>,
    /// `false`: stopped since, but still has orders.
    pub on_list: bool,
    pub orders_out: i64,
    /// When the earliest of their orders left.
    pub out_since: Option<String>,
    /// What they bring: as they said at each door, the rest as the customers
    /// said.
    pub cash_minor: i64,
    /// Delivered today at this branch: what a shop pays riders by.
    pub today_orders: i64,
    pub today_fees_minor: i64,
    /// A count was sent and never answered; their pane opens with it.
    pub unsaved: bool,
    /// Of the orders they have, how many they said the end of.
    pub done: Option<i64>,
    /// And of those, how many were not handed over.
    pub coming_back: Option<i64>,
    /// A phone with Tayar, the riders' app, is connected to them. `None`: an
    /// older server, which connects none.
    pub app: Option<bool>,
}

/// What became of one order, as the teller says it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CountLine {
    pub order_id: String,
    /// `delivered` | `back` | `still_out`.
    pub outcome: String,
    /// The method's NAME, when delivered.
    pub method: Option<String>,
    /// The part in cash beside a method that is not cash.
    pub cash_minor: Option<i64>,
    /// The order's "already paid" mark as this line was drawn. The core
    /// compares it with the order's own; a screen only hands it back.
    pub prepaid: Option<String>,
    /// The teller tapped this row, so it stands. `false`: the core filled it
    /// in, and does so again at every redraw. Absent: the teller's.
    #[serde(default)]
    pub touched: Option<bool>,
}

/// One order of the count, ready to draw.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CountRow {
    pub line: CountLine,
    pub order: DeliveryOrderView,
    pub method_label: Option<String>,
    /// How the customer said they would pay.
    pub said: Option<String>,
    /// What the rider said at the door, as a sentence, where it is not what
    /// the customer said or not what this row says ("Ahmed said InstaPay").
    pub rider_said: Option<String>,
    /// When they said it.
    pub door_at: Option<String>,
}

/// A method an order may be paid with here: its wire name, and its word in the
/// till's language.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CountMethod {
    pub name: String,
    pub label: String,
    pub is_cash: bool,
    pub icon: String,
    pub color: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CountTotal {
    pub label: String,
    pub amount_minor: i64,
}

/// The whole count, redrawn by every edit.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RiderCountView {
    pub rider: RiderView,
    pub rows: Vec<CountRow>,
    pub methods: Vec<CountMethod>,
    pub expected_minor: i64,
    pub counted_minor: i64,
    pub short_minor: i64,
    pub over_minor: i64,
    /// Paid another way, by method: check it arrived.
    pub other: Vec<CountTotal>,
    pub delivered: i64,
    pub back: i64,
    pub still_out: i64,
    /// Why the bar is off, in words.
    pub block: Option<String>,
}

/// A count the server booked.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RiderTakenView {
    pub rider_name: String,
    pub taken_minor: i64,
    pub short_minor: i64,
    pub warnings: Vec<String>,
}

/// The address of a rider's page, as a code to scan: Tayar reads the key in it
/// and connects, a phone's own camera opens the page. Never printed, never
/// logged.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RiderLinkView {
    /// The QR, as `order_flow::qr_rows` draws it.
    pub rows: Vec<String>,
    pub ends_at: String,
}

// ── A count sent and not answered ───────────────────────────────────────────

/// A count that may or may not be booked: nobody knows until it is answered,
/// so the pane opens with it, after a restart too.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct KeptCount {
    /// The key it went out with, which is the count's own id once booked.
    key: String,
    lines: Vec<CountLine>,
    expected_minor: i64,
    counted_minor: i64,
    /// Order → when it had left. One that came back and left again since is
    /// another trip, and this count says nothing of it.
    left_at: HashMap<String, String>,
}

impl KeptCount {
    /// What it says became of this order, while the order is still on that
    /// trip. Of one it left on the road it says nothing: when only those are
    /// left, the rest was booked, and the count is not waiting any more.
    fn line(&self, o: &DeliveryOrderView) -> Option<&CountLine> {
        (self.left_at.get(&o.id) == Some(o.out_at.as_ref()?))
            .then(|| self.lines.iter().find(|l| l.order_id == o.id))
            .flatten()
            .filter(|l| l.outcome != STILL_OUT)
    }
}

fn load<T: serde::de::DeserializeOwned + Default>(store: &Store, key: &str) -> T {
    store
        .kv_get(key)
        .ok()
        .flatten()
        .and_then(|j| serde_json::from_str(&j).ok())
        .unwrap_or_default()
}

fn keep_count(store: &Store, rider_id: &str, count: Option<&KeptCount>) {
    let mut all: HashMap<String, KeptCount> = load(store, K_COUNTS);
    match count {
        Some(c) => {
            all.insert(rider_id.to_string(), c.clone());
        }
        None if all.remove(rider_id).is_none() => return,
        None => {}
    }
    let _ = store.kv_put(K_COUNTS, &json!(all).to_string());
}

// ── The live calls ──────────────────────────────────────────────────────────

/// A live act that did not go through.
pub(crate) struct Refused {
    pub error: CoreError,
    pub code: Option<String>,
    /// The server said no. Otherwise it may have done it, or never heard.
    pub answered: bool,
}

impl From<CoreError> for Refused {
    fn from(error: CoreError) -> Self {
        Refused {
            error,
            code: None,
            answered: false,
        }
    }
}

/// Refusals that mean what is on screen is old.
fn is_stale(status: u16, code: Option<&str>) -> bool {
    match code {
        Some(c) => matches!(
            c,
            "RIDER_ORDER_MOVED"
                | "HAND_IN_CHANGED"
                | "ALREADY_SAVED"
                | "RIDER_NOT_HERE"
                | "RIDER_EXISTS"
                | "PHONE_ORDERS_OFF"
                | "DELIVERY_ZONE_NOT_FOUND"
        ),
        None => status == 409,
    }
}

impl MadarCore {
    /// One live act: riders, phone orders, "already paid". A refusal comes back
    /// worded in the till's language, its code beside it. `offline`: the words
    /// for when there is no connection; `name`: whom a refusal is about, where
    /// the server does not say.
    pub(crate) async fn live_act(
        &self,
        method: Method,
        path: &str,
        body: Option<&Value>,
        offline: &str,
        name: Option<&str>,
    ) -> Result<Value, Refused> {
        if !self.fixes_reachable() {
            return Err(CoreError::Server {
                status: 0,
                code: "OFFLINE".into(),
                detail: i18n::tr(&self.current_locale(), offline),
            }
            .into());
        }
        let (e, said) = match self.api.send_json_raw(method, path, body).await {
            Ok(text) => return Ok(serde_json::from_str(&text).unwrap_or(Value::Null)),
            Err(r) => r,
        };
        let refused = self.refusal(e, said, name);
        if refused.answered && is_stale(status_of(&refused.error), refused.code.as_deref()) {
            self.pull_soon().await;
        }
        Err(refused)
    }

    fn refusal(&self, e: CoreError, said: Option<(u16, String)>, name: Option<&str>) -> Refused {
        let locale = self.current_locale();
        let Some((status, body)) = said else {
            return lost(e).into();
        };
        let code = net::extract_error_code(&body);
        let words = code
            .as_deref()
            .and_then(|c| self.act_words(&locale, c, &body, name));
        // Whether anything was done is not known after a server's own error, or
        // when something on the way answered in its place.
        let answered = status < 500
            && !matches!(status, 401 | 408 | 425 | 429)
            && !net::is_connectivity_failure(&e)
            && net::extract_error_message(&body).is_some();
        let error = match (words, e) {
            (Some(detail), _) => CoreError::Server {
                status,
                code: code.clone().unwrap_or_default(),
                detail,
            },
            // The hosts word these by their kind (signed out, not allowed, the
            // plan, this app is too old).
            (
                None,
                e @ (CoreError::Unauthenticated { .. }
                | CoreError::Forbidden { .. }
                | CoreError::Offline { .. }
                | CoreError::Transient { .. }),
            ) => lost(e),
            (None, e) if status == 426 => e,
            (None, _) => {
                let said = api_raw::failure_from_answer(&locale, status, &body);
                CoreError::Server {
                    status,
                    code: said.code.unwrap_or_default(),
                    detail: said.message,
                }
            }
        };
        Refused {
            error,
            code,
            answered,
        }
    }

    /// The words for a refusal of these acts, its figures in them. `None`: the
    /// general sentence says it.
    fn act_words(
        &self,
        locale: &str,
        code: &str,
        body: &str,
        name: Option<&str>,
    ) -> Option<String> {
        let vars = serde_json::from_str::<Value>(body)
            .ok()
            .and_then(|mut b| b.get_mut("vars").map(Value::take))
            .unwrap_or_default();
        let text = |k: &str| vars.get(k).and_then(Value::as_str).map(str::to_string);
        let money = |k: &str| {
            let minor = vars.get(k).and_then(Value::as_i64)?;
            Some(self.money_words(minor))
        };
        let tr = |k: &str| i18n::tr(locale, k);
        Some(match code {
            "RIDER_ORDER_MOVED" => {
                let number = text("number").or_else(|| self.bag_of(&text("order_id")?))?;
                tr("err.rider_order_moved").replace("{number}", &number)
            }
            "RIDER_EXISTS" => tr("err.rider_exists").replace("{name}", name?),
            "DELIVERY_TOTAL_CHANGED" => {
                tr("err.delivery_total_changed").replace("{total}", &money("total")?)
            }
            "DELIVERY_ITEM_OFF" => tr("err.delivery_item_off").replace("{name}", &text("name")?),
            "HAND_IN_OVER" => tr("riders.give_back").replace("{amount}", &money("over")?),
            "HAND_IN_SHORT" => format!("{} {}", tr("order.short_by"), money("short")?),
            "TILL_NOT_OPEN" => tr("queue.need_shift"),
            _ => return api_raw::core_code_words(locale, code),
        })
    }

    pub(crate) fn money_words(&self, minor: i64) -> String {
        let currency = self
            .current_session()
            .map(|s| s.currency_code)
            .unwrap_or_default();
        self.format_money(minor, currency, false)
    }

    /// The number on an order's bag, from its row here.
    fn bag_of(&self, order_id: &str) -> Option<String> {
        self.held_orders()
            .into_iter()
            .find(|o| o.id.to_string() == order_id)
            .and_then(|o| self.delivery_view(&o).number)
    }

    /// Bring the rows up to date, without holding the person up.
    pub(crate) async fn pull_soon(&self) {
        let _ = tokio::time::timeout(PULL_WAIT, self.pull(false)).await;
    }

    /// Orders the server answered with, into the rows the screens read. `again`:
    /// it answered an act it had already done, with what was true THEN; the
    /// rows may be past it by now, so the feed says how they stand and the
    /// answer only fills in what this till has never seen.
    pub(crate) async fn adopt_orders(&self, orders: &[Value], again: bool, pull: bool) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let put = |only_new: bool| {
            for o in orders {
                let Some(id) = o.get("id").and_then(Value::as_str) else {
                    continue;
                };
                if !(only_new && sync_pull::has_row(&self.store, &branch, "delivery", id)) {
                    let _ = sync_pull::put_answer(&self.store, &branch, "delivery", id, o);
                }
            }
        };
        if !again {
            put(false);
        }
        if again || pull {
            self.pull_soon().await;
        }
        if again {
            put(true);
        }
    }

    /// The key an act on these orders goes out with, put into its body, and
    /// whether it went out before. The person is part of the act, as they are
    /// of the server's key: another teller's try is another act. So is how the
    /// orders `stand`: the same bag sent with the same rider an hour later is
    /// another trip, whatever became of the first try.
    fn keyed(&self, subject: &str, mut body: Value, stand: &Value) -> CoreResult<(Value, bool)> {
        let by = self.current_session().map(|s| s.user_id);
        if let Some(b) = body.as_object_mut() {
            b.remove("client_ref");
        }
        let (key, again) = attempts::act_ref(
            &self.store,
            K_ATTEMPTS,
            subject,
            &json!({ "by": by, "act": body, "stand": stand }).to_string(),
        )?;
        body["client_ref"] = json!(key);
        Ok((body, again))
    }

    fn held_orders(&self) -> Vec<DeliveryOrder> {
        self.session_branch_id()
            .map(|b| feed_reads::delivery_rows(&self.store, &b))
            .unwrap_or_default()
    }

    pub(crate) fn delivery_view(&self, o: &DeliveryOrder) -> DeliveryOrderView {
        self.localize_delivery(delivery::order_view(
            o,
            &self.current_locale(),
            self.prep_minutes(),
        ))
    }

    /// The branch's list, as its settings row carries it.
    fn listed_riders(&self) -> Vec<Listed> {
        let text = |r: &Value, k: &str| r.get(k).and_then(Value::as_str).map(str::to_string);
        self.riders_value()
            .iter()
            .filter_map(|r| {
                Some(Listed {
                    id: text(r, "id")?,
                    name: text(r, "name")?,
                    phone: text(r, "phone").map(|p| crate::customers::dialled(&p)),
                    app: r.get("app").and_then(Value::as_bool),
                })
            })
            .collect()
    }

    fn riders_value(&self) -> Vec<Value> {
        self.branch_field::<Value>(F_DELIVERY)
            .ok()
            .and_then(|s| s.value())
            .and_then(|mut d| d.get_mut("riders").map(Value::take))
            .and_then(|r| serde_json::from_value(r).ok())
            .unwrap_or_default()
    }

    /// The server's answer about one rider, on this till's list until the feed
    /// brings the list itself.
    fn put_rider(&self, r: &api::Rider) {
        let mut list = self.riders_value();
        let id = json!(r.id);
        list.retain(|x| x.get("id") != Some(&id));
        if r.is_active {
            list.push(json!({ "id": r.id, "name": r.name, "phone": r.phone, "app": r.app }));
        }
        self.patch_branch_field(F_DELIVERY, &json!({ "riders": list }));
    }

    async fn patch_rider(&self, id: &str, patch: &api::RiderPatch) -> Result<(), CoreError> {
        let id = parse_uuid("rider_id", id)?;
        let answer = self
            .live_act(
                Method::PATCH,
                &format!("/riders/{id}"),
                Some(&serde_json::to_value(patch)?),
                "riders.offline",
                patch.name.as_deref(),
            )
            .await
            .map_err(|r| r.error)?;
        self.put_rider(&serde_json::from_value(answer)?);
        Ok(())
    }
}

/// Someone on the branch's list.
struct Listed {
    id: String,
    name: String,
    phone: Option<String>,
    app: Option<bool>,
}

/// A lost answer. The hosts word a bare `Offline` as a refused offline
/// sign-in, so it goes up as the network error it is.
fn lost(e: CoreError) -> CoreError {
    match e {
        CoreError::Offline { detail } if detail != net::BLOCKED_UPSTREAM => {
            CoreError::Transient { detail }
        }
        e => e,
    }
}

fn status_of(e: &CoreError) -> u16 {
    match e {
        CoreError::Server { status, .. } => *status,
        _ => 0,
    }
}

// ── The count ───────────────────────────────────────────────────────────────

/// The shop's payment methods, as the count reads them (and as the server
/// does, `riders::hand_in::Methods`).
pub(crate) struct Methods(Vec<CachedPaymentMethod>);

impl Methods {
    pub(crate) fn of(store: &Store) -> Methods {
        Methods(crate::menu::cached_payment_methods(store).unwrap_or_default())
    }

    /// Taken here now. One switched off since still pays for an order that was
    /// already paid with it.
    pub(crate) fn known(&self, name: &str) -> bool {
        self.0.iter().any(|m| m.name == name && m.is_active)
    }

    pub(crate) fn is_cash(&self, name: &str) -> bool {
        self.0.iter().any(|m| m.name == name && m.is_cash)
    }

    /// Whether one taken here now is cash; `None`: it is not taken.
    fn takes(&self, name: &str) -> Option<bool> {
        self.known(name).then(|| self.is_cash(name))
    }

    /// `cash` where there is one, else the first cash method that is not an
    /// aggregator's.
    pub(crate) fn cash(&self) -> &str {
        let mut cash = self.0.iter().filter(|m| m.is_cash && m.is_active);
        cash.clone()
            .find(|m| m.name == "cash")
            .or_else(|| cash.find(|m| !m.name.starts_with("talabat")))
            .map_or("cash", |m| m.name.as_str())
    }

    /// How the order is paid if everything goes as said.
    pub(crate) fn pays<'a>(&'a self, o: &'a DeliveryOrder) -> &'a str {
        carry::pays_by(prepaid(o), hint(o), self.cash(), |m| self.known(m))
    }
}

fn text(v: &Option<Option<String>>) -> Option<&str> {
    v.as_ref()?.as_deref()
}

pub(crate) fn prepaid(o: &DeliveryOrder) -> Option<&str> {
    text(&o.prepaid_method)
}

fn hint(o: &DeliveryOrder) -> Option<&str> {
    text(&o.payment_method_hint)
}

/// Who has the order now.
pub(crate) fn carrier(o: &DeliveryOrder) -> Option<Uuid> {
    carry::Order {
        status: &o.status,
        channel: &o.channel,
        rider: o.rider_id.flatten(),
    }
    .carrier()
}

/// [`carrier`], over the feed's row as it lies.
pub(crate) fn carrier_of_row(v: &Value) -> Option<Uuid> {
    let text = |k: &str| v.get(k).and_then(Value::as_str);
    carry::Order {
        status: text("status")?,
        channel: text("channel").unwrap_or_default(),
        rider: Uuid::parse_str(text("rider_id")?).ok(),
    }
    .carrier()
}

fn instant(at: &Option<Option<String>>) -> Option<OffsetDateTime> {
    api_instant(text(at)?)
}

/// What the rider who has it said at the door, on this trip. The row keeps an
/// older word when the bag went out again from a till that knows none.
fn word(o: &DeliveryOrder) -> Option<Said<'_>> {
    let said = Said {
        outcome: Outcome::parse(text(&o.door_outcome)?)?,
        method: text(&o.door_method),
        cash: o.door_cash.flatten(),
        reason: text(&o.door_reason),
        at: instant(&o.door_at)?,
        by: o.door_rider_id.flatten()?,
    };
    door::of_this_trip(&said, carrier(o), instant(&o.out_for_delivery_at)).then_some(said)
}

/// What a rider said, as a sentence: "Ahmed said InstaPay".
fn said_by(locale: &str, rider: &str, what: &str) -> String {
    let name = crate::display::typed(rider, i18n::is_arabic(locale));
    i18n::tr(locale, "riders.rider_said")
        .replace("{name}", &name)
        .replace("{what}", what)
}

/// Why it was not handed over (`door::REASONS`): "Ahmed said nobody answered".
/// A code this build does not know says only that it was not.
pub(crate) fn said_why(locale: &str, rider: &str, reason: Option<&str>) -> String {
    let key = match reason {
        Some("no_answer") => "riders.word_no_answer",
        Some("refused") => "riders.word_refused",
        Some("wrong_address") => "riders.word_wrong_address",
        _ => "riders.word_not_delivered",
    };
    said_by(locale, rider, &i18n::tr(locale, key))
}

/// A line nobody has tapped.
fn line(o: &DeliveryOrder, outcome: &str) -> CountLine {
    CountLine {
        order_id: o.id.to_string(),
        outcome: outcome.into(),
        method: None,
        cash_minor: None,
        prepaid: prepaid(o).map(str::to_string),
        touched: Some(false),
    }
}

/// Delivered, and paid the way the order says.
fn as_said(o: &DeliveryOrder, methods: &Methods) -> CountLine {
    CountLine {
        method: Some(methods.pays(o).to_string()),
        ..line(o, DELIVERED)
    }
}

/// The line as the count opens with it (`door::opens`): by the rider's word,
/// else as the customer said, else still out. `unsure`: silence on this order
/// means it is still out.
fn open(o: &DeliveryOrder, methods: &Methods, unsure: bool, now: OffsetDateTime) -> CountLine {
    let asked = Unanswered {
        total: o.total,
        out_at: instant(&o.out_for_delivery_at),
        said: word(o),
        as_said: methods.pays(o),
        prepaid: prepaid(o),
    };
    match door::opens(&asked, unsure, now, |m| methods.takes(m)) {
        Opens::Delivered { method, cash } => CountLine {
            method: Some(method.to_string()),
            cash_minor: cash,
            ..line(o, DELIVERED)
        },
        Opens::Back => line(o, BACK),
        Opens::StillOut => line(o, STILL_OUT),
    }
}

/// A line that was said over the order as it stands NOW, as far as this shop
/// can take it. `None` when somebody marked the order paid, or took that back,
/// since: it is then filled in again.
fn redraw(l: &CountLine, o: &DeliveryOrder, methods: &Methods) -> Option<CountLine> {
    let as_was = |outcome| CountLine {
        touched: l.touched,
        ..line(o, outcome)
    };
    match l.outcome.as_str() {
        DELIVERED => {}
        BACK => return Some(as_was(BACK)),
        _ => return Some(as_was(STILL_OUT)),
    }
    let method = l.method.as_deref().filter(|m| {
        l.prepaid.as_deref() == prepaid(o) && (methods.known(m) || prepaid(o) == Some(*m))
    })?;
    Some(CountLine {
        method: Some(method.to_string()),
        cash_minor: l
            .cash_minor
            .filter(|c| !methods.is_cash(method) && carry::is_a_part(*c, o.total)),
        ..as_was(DELIVERED)
    })
}

fn paid(l: &CountLine, o: &DeliveryOrder, methods: &Methods) -> Paid {
    Paid {
        total: o.total,
        is_cash: l.method.as_deref().is_some_and(|m| methods.is_cash(m)),
        cash: l.cash_minor,
    }
}

impl MadarCore {
    /// The branch's riders, and anyone stopped who still has orders: longest
    /// out first, then by name. Local.
    pub fn riders(&self) -> Vec<RiderView> {
        let orders = self.held_orders();
        let methods = Methods::of(&self.store);
        let kept: HashMap<String, KeptCount> = load(&self.store, K_COUNTS);
        let listed = self.listed_riders();
        let gone: Vec<Listed> = orders
            .iter()
            .filter_map(|o| Some((carrier(o)?.to_string(), o)))
            .filter(|(id, _)| !listed.iter().any(|l| l.id == *id))
            .map(|(id, o)| Listed {
                id,
                name: o.rider_name.clone().flatten().unwrap_or_default(),
                phone: None,
                app: None,
            })
            .collect();
        let tz = crate::timefmt::branch_tz(&self.store);
        let at = self.corrected_now();
        let (from, to) = crate::timefmt::local_day_bounds(tz, madar_time::today_in(tz, at));

        let mut out: Vec<RiderView> = Vec::new();
        for (on_list, r) in listed
            .into_iter()
            .map(|l| (true, l))
            .chain(gone.into_iter().map(|g| (false, g)))
        {
            if out.iter().any(|x| x.id == r.id) {
                continue;
            }
            let theirs: Vec<&DeliveryOrder> = orders
                .iter()
                .filter(|o| o.rider_id.flatten().is_some_and(|x| x.to_string() == r.id))
                .collect();
            let now: Vec<&&DeliveryOrder> =
                theirs.iter().filter(|o| carrier(o).is_some()).collect();
            let today: Vec<&&DeliveryOrder> = theirs
                .iter()
                .filter(|o| o.status == "delivered" && instant(&o.out_for_delivery_at).is_some())
                .filter(|o| instant(&o.delivered_at).is_some_and(|at| at >= from && at < to))
                .collect();
            let first = now
                .iter()
                .filter_map(|o| instant(&o.out_for_delivery_at))
                .min();
            // One they said nothing of yet brings what its customer said, on
            // the road or not.
            let settles = |o: &DeliveryOrder| match word(o) {
                Some(_) => open(o, &methods, false, at),
                None => as_said(o, &methods),
            };
            let bring: Vec<Paid> = now.iter().map(|o| paid(&settles(o), o, &methods)).collect();
            let ends: Vec<Outcome> = now.iter().filter_map(|o| Some(word(o)?.outcome)).collect();
            let back = ends.iter().filter(|e| **e == Outcome::NotDelivered);
            let unsaved = kept
                .get(&r.id)
                .is_some_and(|k| now.iter().any(|o| k.line(&self.delivery_view(o)).is_some()));
            out.push(RiderView {
                id: r.id,
                name: r.name,
                phone: r.phone,
                on_list,
                orders_out: now.len() as i64,
                out_since: first.map(|t| t.rfc3339_own()),
                cash_minor: carry::owed(&bring),
                today_orders: today.len() as i64,
                today_fees_minor: today.iter().map(|o| o.delivery_fee).sum(),
                unsaved,
                done: Some(ends.len() as i64),
                coming_back: Some(back.count() as i64),
                app: r.app,
            });
        }
        out.sort_by_cached_key(|r| {
            let since = r.out_since.as_deref().and_then(api_instant);
            // Those who are out first, the longest out at the front.
            (
                r.orders_out == 0,
                since.map(|t| t.unix_timestamp_nanos()),
                r.name.to_lowercase(),
            )
        });
        out
    }

    /// The orders this rider has now, the first to leave first.
    fn carried(&self, rider_id: &str) -> Vec<DeliveryOrder> {
        let mut orders = self.held_orders();
        orders.retain(|o| carrier(o).is_some_and(|r| r.to_string() == rider_id));
        orders.sort_by_key(|o| {
            (
                instant(&o.out_for_delivery_at),
                api_instant(&o.created_at),
                o.id,
            )
        });
        orders
    }

    /// The count for one rider. Empty `lines` opens it; `counted_minor` is the
    /// typed figure, `None` while it is what is expected. `None`: they have
    /// nothing. Local.
    ///
    /// Each row is, first that applies: as the teller tapped it, as it was in
    /// a count that waits for its answer, as the rider said at the door, as
    /// the customer said (see [`open`]).
    pub fn rider_count(
        &self,
        rider_id: String,
        lines: Vec<CountLine>,
        counted_minor: Option<i64>,
    ) -> Option<RiderCountView> {
        let orders = self.carried(&rider_id);
        let rider = self
            .riders()
            .into_iter()
            .find(|r| r.id == rider_id && r.orders_out > 0)?;
        let methods = Methods::of(&self.store);
        let views: Vec<DeliveryOrderView> = orders.iter().map(|o| self.delivery_view(o)).collect();
        let kept = load::<HashMap<String, KeptCount>>(&self.store, K_COUNTS)
            .remove(&rider_id)
            .filter(|_| rider.unsaved);
        let counted_minor = counted_minor.or(kept
            .as_ref()
            .filter(|_| lines.is_empty())
            .map(|k| k.counted_minor));
        let now = self.corrected_now();
        // A rider who says how it went has not reached the door they say
        // nothing of.
        let speaks = orders.iter().any(|o| word(o).is_some());
        let drawn = orders.iter().zip(&views).map(|(o, v)| {
            let l = lines.iter().find(|l| l.order_id == v.id);
            let tapped = l.filter(|l| l.touched != Some(false));
            if let Some(l) = tapped.and_then(|l| redraw(l, o, &methods)) {
                return l;
            }
            // Counted already, and maybe booked: what is said since is late.
            if let Some(k) = &kept {
                return match k.line(v) {
                    Some(l) => redraw(l, o, &methods).unwrap_or_else(|| as_said(o, &methods)),
                    None => line(o, STILL_OUT),
                };
            }
            // Drawn as still out, or sent since the count was drawn: so it
            // stays until somebody says something of it.
            let out = !lines.is_empty() && l.is_none_or(|l| l.outcome == STILL_OUT);
            open(o, &methods, speaks || out, now)
        });

        let mut rows = Vec::with_capacity(orders.len());
        let mut in_hand: Vec<Paid> = Vec::new();
        let mut other: Vec<CountTotal> = Vec::new();
        let label = |m: &str| self.payment_method_label(m.to_string());
        for (l, (o, view)) in drawn
            .collect::<Vec<_>>()
            .into_iter()
            .zip(orders.iter().zip(&views))
        {
            let method_label = l.method.as_deref().map(label);
            if let Some(label) = &method_label {
                let p = paid(&l, o, &methods);
                let rest = p.total - p.in_cash();
                if rest > 0 {
                    match other.iter_mut().find(|t| t.label == *label) {
                        Some(t) => t.amount_minor += rest,
                        None => other.push(CountTotal {
                            label: label.clone(),
                            amount_minor: rest,
                        }),
                    }
                }
                in_hand.push(p);
            }
            rows.push(CountRow {
                rider_said: self.rider_said(&rider.name, o, &l, &methods),
                door_at: word(o).map(|w| w.at.rfc3339_own()),
                line: l,
                order: view.clone(),
                method_label,
                said: hint(o).map(label),
            });
        }
        let expected = carry::owed(&in_hand);
        let counted = counted_minor.unwrap_or(expected).max(0);
        let (short, over) = match carry::count(expected, counted) {
            Counted::Even => (0, 0),
            Counted::Short(s) => (s, 0),
            Counted::Over(o) => (0, o),
        };
        let n = |outcome: &str| rows.iter().filter(|r| r.line.outcome == outcome).count() as i64;
        let (delivered, back, still_out) = (n(DELIVERED), n(BACK), n(STILL_OUT));
        let block = if !self.fixes_reachable() {
            Some("riders.offline")
        } else if delivered + back == 0 {
            Some("riders.tap_delivered")
        } else if self.till_in_hand().is_none() {
            Some("queue.need_shift")
        } else {
            None
        };
        Some(RiderCountView {
            rider,
            rows,
            methods: self.delivery_methods(),
            expected_minor: expected,
            counted_minor: counted,
            short_minor: short,
            over_minor: over,
            other,
            delivered,
            back,
            still_out,
            block: block.map(|k| i18n::tr(&self.current_locale(), k)),
        })
    }

    /// The rider's word on this order as a sentence, where it says something
    /// the row does not: not how the customer said they would pay, or not what
    /// the teller made of it.
    fn rider_said(
        &self,
        rider: &str,
        o: &DeliveryOrder,
        l: &CountLine,
        methods: &Methods,
    ) -> Option<String> {
        let w = word(o)?;
        let is_cash = w.method.is_some_and(|m| methods.is_cash(m));
        let part = w.cash.filter(|c| !is_cash && carry::is_a_part(*c, o.total));
        let as_expected = w.outcome == Outcome::Delivered
            && l.outcome == DELIVERED
            && l.method.as_deref() == w.method.or(prepaid(o))
            && l.method.as_deref() == Some(methods.pays(o))
            && l.cash_minor == part;
        if as_expected {
            return None;
        }
        let locale = self.current_locale();
        if w.outcome == Outcome::NotDelivered {
            return Some(said_why(&locale, rider, w.reason));
        }
        let label = w.method.map(|m| self.payment_method_label(m.to_string()));
        // The row has the part itself while it is the same one.
        let what = match (label, part.filter(|_| l.cash_minor != part)) {
            (Some(label), Some(c)) => i18n::tr(&locale, "riders.word_part")
                .replace("{method}", &label)
                .replace("{amount}", &self.money_words(c)),
            (Some(label), None) => label,
            (None, _) => i18n::tr(&locale, "riders.word_paid"),
        };
        Some(said_by(&locale, rider, &what))
    }

    /// What an order may be paid with at this till: the shop's own cash first,
    /// an aggregator's methods last. What nobody touched is booked by the first
    /// of them, and "Talabat Cash" is cash too. Local.
    pub fn delivery_methods(&self) -> Vec<CountMethod> {
        let known = crate::menu::cached_payment_methods(&self.store).unwrap_or_default();
        let mut offered: Vec<CountMethod> = self
            .available_payment_methods()
            .unwrap_or_default()
            .into_iter()
            .filter_map(|m| {
                Some(CountMethod {
                    name: known
                        .iter()
                        .find(|k| k.id.to_string() == m.id)?
                        .name
                        .clone(),
                    label: m.name,
                    is_cash: m.is_cash,
                    icon: m.icon,
                    color: m.color,
                })
            })
            .collect();
        let methods = Methods::of(&self.store);
        let own = methods.cash();
        offered.sort_by_key(|m| (m.name.starts_with("talabat"), !m.is_cash, m.name != own));
        offered
    }

    fn till_in_hand(&self) -> Option<till::TillView> {
        till::current(&self.store).ok()?.filter(|t| t.is_open)
    }

    /// These orders leave with this rider: all of them or none. `from_rider`:
    /// they are taken from that rider, as the screen showed; `None`: they are
    /// in the shop.
    pub async fn send_with_rider(
        &self,
        rider_id: String,
        order_ids: Vec<String>,
        from_rider: Option<String>,
    ) -> Result<(), CoreError> {
        let mut ids = order_ids
            .iter()
            .map(|id| parse_uuid("order_id", id))
            .collect::<CoreResult<Vec<_>>>()?;
        // The same bags ticked in another order are the same act.
        ids.sort_unstable();
        let input = api::SendInput {
            client_ref: Uuid::nil(),
            branch_id: parse_uuid("branch_id", &self.session_branch_id()?)?,
            rider_id: parse_uuid("rider_id", &rider_id)?,
            order_ids: ids,
            from_rider: from_rider
                .map(|r| parse_uuid("from_rider", &r))
                .transpose()?,
        };
        let subject = format!("send:{rider_id}");
        let branch = self.session_branch_id()?;
        let stand: Vec<Option<i64>> = input
            .order_ids
            .iter()
            .map(|id| sync_pull::held_seq(&self.store, &branch, "delivery", &id.to_string()))
            .collect();
        let (body, again) = self.keyed(&subject, serde_json::to_value(&input)?, &json!(stand))?;
        let sent = self
            .live_act(
                Method::POST,
                "/delivery-orders/send",
                Some(&body),
                "riders.offline",
                None,
            )
            .await;
        if sent.as_ref().map_or_else(|r| r.answered, |_| true) {
            attempts::settle(&self.store, K_ATTEMPTS, &subject);
        }
        let answer = sent.map_err(|r| r.error)?;
        self.adopt_orders(&list_of(&answer, "orders"), again, false)
            .await;
        Ok(())
    }

    /// Book the count on this till: the delivered orders become sales, the
    /// others are back at the shop. `difference`: `owes` | `pay`, why the cash
    /// is short.
    pub async fn rider_take_cash(
        &self,
        rider_id: String,
        lines: Vec<CountLine>,
        expected_minor: i64,
        counted_minor: i64,
        difference: Option<String>,
    ) -> Result<RiderTakenView, CoreError> {
        self.refuse_sale_while_signed_out()?;
        let words = |key: &str| CoreError::Validation {
            field: String::new(),
            detail: i18n::tr(&self.current_locale(), key),
        };
        let till = self
            .till_in_hand()
            .ok_or_else(|| words("queue.need_shift"))?;
        let mut input = api::HandInInput {
            client_ref: Uuid::nil(),
            till_id: parse_uuid("till_id", &till.id)?,
            rider_id: parse_uuid("rider_id", &rider_id)?,
            lines: Vec::new(),
            back: Vec::new(),
            cash_expected: expected_minor,
            cash_counted: counted_minor,
            short_reason: match difference.as_deref() {
                Some("owes") => Some(api::ShortReason::Owes),
                Some("pay") => Some(api::ShortReason::Pay),
                _ => None,
            },
        };
        // As the teller saw it: an order that moved meanwhile is the server's
        // to name, never this till's to leave out.
        for l in &lines {
            let order_id = parse_uuid("order_id", &l.order_id)?;
            match (l.outcome.as_str(), &l.method) {
                (DELIVERED, Some(method)) => input.lines.push(api::HandInLine {
                    order_id,
                    method: method.clone(),
                    cash: l.cash_minor,
                    prepaid: l.prepaid.clone(),
                }),
                (DELIVERED, None) => return Err(words("err.unknown_payment")),
                (BACK, _) => input.back.push(order_id),
                _ => {}
            }
        }
        if input.lines.is_empty() && input.back.is_empty() {
            return Err(words("riders.tap_delivered"));
        }
        let orders = self.carried(&rider_id);
        let rider_name = self
            .riders()
            .into_iter()
            .find(|r| r.id == rider_id)
            .map(|r| r.name)
            .unwrap_or_default();
        let left_at: HashMap<String, String> = orders
            .iter()
            .map(|o| self.delivery_view(o))
            .filter_map(|v| Some((v.id, v.out_at?)))
            .collect();
        let subject = format!("count:{rider_id}");
        // By the trip each order is on and not by its row: what the rider says
        // at the door may arrive between two tries of the same count.
        let named = input.lines.iter().map(|l| &l.order_id).chain(&input.back);
        let stand: Vec<Option<&String>> = named.map(|id| left_at.get(&id.to_string())).collect();
        let (body, again) = self.keyed(&subject, serde_json::to_value(&input)?, &json!(stand))?;
        keep_count(
            &self.store,
            &rider_id,
            Some(&KeptCount {
                key: body["client_ref"].as_str().unwrap_or_default().to_string(),
                lines,
                expected_minor,
                counted_minor,
                left_at,
            }),
        );
        let sent = self
            .live_act(
                Method::POST,
                "/rider-hand-ins",
                Some(&body),
                "riders.offline",
                None,
            )
            .await;
        if sent.as_ref().map_or_else(|r| r.answered, |_| true) {
            attempts::settle(&self.store, K_ATTEMPTS, &subject);
            keep_count(&self.store, &rider_id, None);
        }
        // Their chip says it is kept, or no longer is.
        self.store.emit_changes([changes::DELIVERY]);
        let answer = sent.map_err(|r| r.error)?;
        // The pull too: the sales, and the drawer they went into.
        self.adopt_orders(&list_of(&answer, "orders"), again, true)
            .await;
        Ok(RiderTakenView {
            rider_name,
            taken_minor: counted_minor,
            short_minor: short_of(expected_minor, counted_minor),
            warnings: list_of(&answer, "warnings")
                .iter()
                .filter_map(Value::as_str)
                .map(str::to_string)
                .collect(),
        })
    }

    /// The count that got no answer, if the rows have since said it was booked:
    /// what the teller was not told then. Said once, and the count is forgotten.
    /// Local.
    pub fn rider_count_booked(&self, rider_id: String) -> Option<RiderTakenView> {
        let kept = load::<HashMap<String, KeptCount>>(&self.store, K_COUNTS).remove(&rider_id)?;
        let booked = self.held_orders().into_iter().find(|o| {
            o.hand_in_id
                .flatten()
                .is_some_and(|id| id.to_string() == kept.key)
        })?;
        keep_count(&self.store, &rider_id, None);
        attempts::settle(&self.store, K_ATTEMPTS, &format!("count:{rider_id}"));
        Some(RiderTakenView {
            rider_name: booked.rider_name.flatten().unwrap_or_default(),
            taken_minor: kept.counted_minor,
            short_minor: short_of(kept.expected_minor, kept.counted_minor),
            warnings: Vec::new(),
        })
    }

    pub async fn add_rider(
        &self,
        name: String,
        phone: Option<String>,
    ) -> Result<RiderView, CoreError> {
        let input = api::RiderInput {
            branch_id: parse_uuid("branch_id", &self.session_branch_id()?)?,
            name: name.trim().to_string(),
            phone: typed(phone),
        };
        let answer = self
            .live_act(
                Method::POST,
                "/riders",
                Some(&serde_json::to_value(&input)?),
                "riders.offline",
                Some(&input.name),
            )
            .await
            .map_err(|r| r.error)?;
        let rider: api::Rider = serde_json::from_value(answer)?;
        self.put_rider(&rider);
        let id = rider.id.to_string();
        Ok(self
            .riders()
            .into_iter()
            .find(|r| r.id == id)
            .unwrap_or(RiderView {
                id,
                name: rider.name,
                phone: rider.phone.map(|p| crate::customers::dialled(&p)),
                on_list: true,
                orders_out: 0,
                out_since: None,
                cash_minor: 0,
                today_orders: 0,
                today_fees_minor: 0,
                unsaved: false,
                done: None,
                coming_back: None,
                app: Some(rider.app),
            }))
    }

    pub async fn update_rider(
        &self,
        rider_id: String,
        name: String,
        phone: Option<String>,
    ) -> Result<(), CoreError> {
        self.patch_rider(
            &rider_id,
            &api::RiderPatch {
                name: Some(name.trim().to_string()),
                phone: Some(typed(phone)),
                is_active: None,
            },
        )
        .await
    }

    /// Off the list. Past orders keep their name.
    pub async fn stop_rider(&self, rider_id: String) -> Result<(), CoreError> {
        self.patch_rider(
            &rider_id,
            &api::RiderPatch {
                is_active: Some(false),
                ..Default::default()
            },
        )
        .await
    }

    /// Sign the riders' app out on their phone: a lost one, or another
    /// person's now. A new code connects it again.
    pub async fn disconnect_rider_phone(&self, rider_id: String) -> Result<(), CoreError> {
        let id = parse_uuid("rider_id", &rider_id)?;
        let answer = self
            .live_act(
                Method::DELETE,
                &format!("/riders/{id}/phone"),
                None,
                "riders.offline",
                None,
            )
            .await
            .map_err(|r| r.error)?;
        self.put_rider(&serde_json::from_value(answer)?);
        Ok(())
    }

    /// The code that connects Tayar on the rider's phone, or opens their page
    /// in its browser.
    pub async fn rider_link(&self, rider_id: String) -> Result<RiderLinkView, CoreError> {
        let id = parse_uuid("rider_id", &rider_id)?;
        let answer = self
            .live_act(
                Method::GET,
                &format!("/riders/{id}/link"),
                None,
                "riders.offline",
                None,
            )
            .await
            .map_err(|r| r.error)?;
        // Read without its text in the error: the address is a key.
        let unreadable = || CoreError::Internal {
            detail: "the rider's link could not be read".into(),
        };
        let link: api::RiderLink = serde_json::from_value(answer).map_err(|_| unreadable())?;
        Ok(RiderLinkView {
            rows: crate::order_flow::qr_rows(&link.url).ok_or_else(unreadable)?,
            ends_at: link.ends_at.rfc3339_own(),
        })
    }

    /// Mark an order already paid with this method (its wire name), or not
    /// (`None`).
    pub async fn delivery_set_prepaid(
        &self,
        order_id: String,
        method: Option<String>,
    ) -> Result<DeliveryOrderView, CoreError> {
        let id = parse_uuid("order_id", &order_id)?;
        let answer = self
            .live_act(
                Method::POST,
                &format!("/delivery-orders/{id}/prepaid"),
                Some(&json!({ "method": method })),
                "riders.offline",
                None,
            )
            .await
            .map_err(|r| r.error)?;
        self.adopt_orders(std::slice::from_ref(&answer), false, false)
            .await;
        self.answered_order(&answer)
    }

    /// The order a call answered with, as the screens show one.
    pub(crate) fn answered_order(&self, answer: &Value) -> Result<DeliveryOrderView, CoreError> {
        feed_reads::delivery_model(answer)
            .map(|o| self.delivery_view(&o))
            .ok_or_else(|| CoreError::Internal {
                detail: "the order in the answer could not be read".into(),
            })
    }
}

fn short_of(expected: i64, counted: i64) -> i64 {
    match carry::count(expected, counted) {
        Counted::Short(s) => s,
        _ => 0,
    }
}

fn typed(text: Option<String>) -> Option<String> {
    text.map(|t| t.trim().to_string()).filter(|t| !t.is_empty())
}

fn list_of(answer: &Value, key: &str) -> Vec<Value> {
    answer
        .get(key)
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default()
}

#[cfg(test)]
#[path = "riders_tests.rs"]
pub(crate) mod tests;
