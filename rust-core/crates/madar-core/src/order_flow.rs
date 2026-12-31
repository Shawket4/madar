//! The order flow on the till: every paid order tracked until the customer has
//! it (paid, preparing, ready, handed over).
//!
//! The rules are madar-shared's `madar-flow`, the same crate the server folds
//! with; nothing here decides a step. This module is the till's side:
//!
//! - **Reads are local.** A unit is a `sync_rows` row of type `order_flow`
//!   (the server's fold), plus what only this device knows yet: a sale or a
//!   round rung here and still queued becomes a `preparing` unit under the
//!   SAME derived id the server will give it (`madar_flow::ids`), and this
//!   device's (and its LAN peers') queued taps are applied on top with
//!   `madar_flow::flow::apply`. So the strip works with no network.
//! - **A tap is a queued op** (`order_flow_event`), drained through
//!   `/sync/replay`. The server stores it and folds; it is never refused for
//!   arriving late or out of order.
//! - **Online orders** keep their own steps and screen; they are read from
//!   the `delivery` rows in the flow's words (`madar_flow::map::from_online`).
//!
//! Everything is off until the branch's settings row says `order_flow`.

use crate::time_compat::OwnOffset;
use madar_flow::flow::{self, Action, Event, Kind, Source, State, Step};
use madar_flow::{ids, late, map};
use madar_time::ext::*;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;

use crate::error::CoreError;
use crate::{checkout, store, sync_pull, tickets, MadarCore};

/// The feed's wire type.
pub(crate) const WIRE_TYPE: &str = "order_flow";
/// The outbox op (and the `/sync/replay` op) of one tap.
pub(crate) const OP: &str = "order_flow_event";
/// The LAN and realtime event a tap is announced as.
pub(crate) const EVENT: &str = "order_flow.changed";

/// `branch_settings` keys (a missing key, an older server, means off).
const F_ENABLED: &str = "order_flow";
const F_RECEIPT_QR: &str = "order_flow_receipt_qr";
const F_LATE_MINUTES: &str = "order_flow_late_minutes";
const F_TRACK_ORIGIN: &str = "order_flow_track_origin";

/// How far back a unit nobody closed still shows (the feed's own rule).
const OPEN_WINDOW_MS: i64 = 48 * 3_600_000;

/// The branch's order-flow settings, as the till holds them.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FlowSettings {
    /// The branch's switch. Off: no strip, no list, nothing queued.
    pub enabled: bool,
    /// Print the tracking QR on the receipt (only read while `enabled`, and
    /// only when the server gave an address to print).
    pub receipt_qr: bool,
    /// Minutes before a waiting order shows as late (the branch's setting or
    /// the shared default).
    pub late_after_minutes: i32,
    /// How long the "handed over" toast offers Undo, in seconds (madar-flow).
    pub undo_toast_seconds: i32,
}

/// One thing a customer waits for, as a screen shows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FlowUnitView {
    pub id: String,
    /// `counter`, `round` or `online`.
    pub kind: String,
    /// `preparing`, `ready`, `handed_over`, `closed_at_till_close`, `cancelled`.
    pub step: String,
    pub order_id: Option<String>,
    pub open_ticket_id: Option<String>,
    pub delivery_order_id: Option<String>,
    /// What groups a bill's rounds; `close all` names it.
    pub track_token: Option<String>,
    pub order_ref: Option<String>,
    pub order_number: Option<i32>,
    /// The number people say: a counter sale's as its receipt shows it (the
    /// till's own numbering rule), an online order's as its bag does (`D42`).
    pub display_number: Option<String>,
    pub customer_name: Option<String>,
    pub table_label: Option<String>,
    pub round_number: Option<i32>,
    pub started_at_ms: i64,
    pub ready_at_ms: Option<i64>,
    pub done_at_ms: Option<i64>,
    pub done_by_name: Option<String>,
    /// An online order that has left for delivery (shown as ready).
    pub on_the_way: bool,
    /// Whole seconds waited: to now while open, to the hand over once done.
    pub waited_seconds: i64,
    /// Waiting longer than the branch's threshold (madar-flow's `late`).
    pub late: bool,
    /// One tap hands it over (madar-flow's `tap`). Never for an online order:
    /// it has its own screen.
    pub can_hand_over: bool,
    /// Handed over a short while ago: the tap can still be undone.
    pub can_reopen: bool,
    /// A tap made on this device has not reached the server yet.
    pub queued: bool,
    /// The branch asks "Who's serving?" at the handover and this unit's sale
    /// is named there: handing it over goes through the pick sheet
    /// ([`MadarCore::order_flow_hand_over_pick`]).
    pub needs_serve_pick: bool,
    /// Who took the money for a counter sale (the sheet's "Who charged"
    /// button). `None` for a round: its bill is whoever charges it.
    pub charger_name: Option<String>,
    /// What it holds, in words ("2× Latte (Large), 1× Cake"), from this
    /// device's own rows. Only the Orders list asks for it
    /// (`order_flow_units(true)`): the strip shows no items and skips the
    /// lookups. `None` there, and for a unit whose lines this device does not
    /// hold.
    pub items: Option<String>,
    /// The same lines, one by one with everything that makes each drink what
    /// it is (the handover sheet's rows). Filled exactly where `items` is;
    /// empty otherwise, and from a till build that predates it. A caller
    /// that finds it empty falls back to `items`.
    pub lines: Vec<FlowLineView>,
    /// The order's own note, as the receipt prints it under the items.
    pub order_note: Option<String>,
}

/// One line of an order as the handover sheet shows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FlowLineView {
    pub qty: i64,
    pub name: String,
    /// Only a real size ([`crate::cart::real_size`]): never "one_size".
    pub size_label: Option<String>,
    /// Chosen options, add-ons and swaps, and the dose ("Sugar: Mazboot
    /// (1 tsp)"), each worded as the receipt words them.
    pub details: Vec<String>,
    /// The line's own note.
    pub note: Option<String>,
}

/// What [`MadarCore::flow_items`] reads of one unit: the summary line and the
/// structured rows, from one pass.
struct FlowItems {
    summary: String,
    lines: Vec<FlowLineView>,
    order_note: Option<String>,
}

/// The sheet's rows from a receipt (a stored order's, or a queued sale's
/// stash): its line words, so the sheet never words a line a third way.
fn flow_lines_of_receipt(r: &checkout::ReceiptView) -> Vec<FlowLineView> {
    let with_extras = |mut words: Vec<String>,
                       addons: &[checkout::ReceiptModifierView],
                       optionals: &[checkout::ReceiptModifierView]| {
        words.extend(addons.iter().map(|m| m.name.clone()));
        words.extend(optionals.iter().map(|m| m.name.clone()));
        words
    };
    r.lines
        .iter()
        .filter(|l| !l.name.trim().is_empty())
        .map(|l| {
            let mut details = with_extras(Vec::new(), &l.addons, &l.optionals);
            // A combo names its choices under its parts.
            for p in &l.parts {
                let mut word = match crate::cart::real_size(p.size_label.clone()) {
                    Some(size) => format!("{} ({size})", p.name),
                    None => p.name.clone(),
                };
                let extras = with_extras(Vec::new(), &p.addons, &p.optionals);
                if !extras.is_empty() {
                    word = format!("{word}: {}", extras.join(", "));
                }
                details.push(word);
            }
            FlowLineView {
                qty: l.qty,
                name: l.name.clone(),
                size_label: crate::cart::real_size(l.size_label.clone()),
                details,
                note: checkout::note_text(l.note.as_deref()),
            }
        })
        .collect()
}

/// The tracking QR a receipt carries: what the printer draws and the
/// on-screen preview shows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FlowReceiptQr {
    /// "Track your order", in the till's language.
    pub caption: String,
    pub url: String,
    /// The code, one string per row: `#` dark, `.` light.
    pub rows: Vec<String>,
}

/// One queued tap (the outbox payload).
#[derive(Clone, Debug, Serialize, Deserialize)]
pub(crate) struct TapCommand {
    pub branch_id: String,
    pub event_id: String,
    pub action: String,
    #[serde(default)]
    pub unit_id: Option<String>,
    #[serde(default)]
    pub track_token: Option<String>,
    /// When it happened on this till (RFC 3339).
    pub at: String,
    /// Who served what it hands over, on a branch that asks at the handover
    /// (madar-money `serve::PickWire`). Absent everywhere else.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub serve: Option<Value>,
}

/// A unit while it is being put together.
pub(crate) struct Unit {
    pub(crate) id: String,
    pub(crate) kind: Kind,
    pub(crate) state: State,
    pub(crate) order_id: Option<String>,
    pub(crate) open_ticket_id: Option<String>,
    pub(crate) delivery_order_id: Option<String>,
    pub(crate) track_token: Option<String>,
    order_ref: Option<String>,
    order_number: Option<i32>,
    customer_name: Option<String>,
    table_label: Option<String>,
    pub(crate) round_number: Option<i32>,
    done_by_name: Option<String>,
    on_the_way: bool,
    queued: bool,
}

/// A tap not yet folded by the server: this device's, or a LAN peer's.
struct PendingTap {
    event: Event,
    unit_id: Option<String>,
    track_token: Option<String>,
    own: bool,
    /// Who it named, on a branch that asks at the handover (`serve::PickWire`).
    serve: Option<Value>,
}

fn str_of(v: &Value, key: &str) -> Option<String> {
    v.get(key).and_then(Value::as_str).map(str::to_string)
}

fn ms_of(v: &Value, key: &str) -> Option<i64> {
    v.get(key).and_then(Value::as_str).and_then(parse_ms)
}

fn parse_ms(s: &str) -> Option<i64> {
    madar_time::wire::parse_rfc3339(s).map(|t| t.unix_millis())
}

fn int_of(v: &Value, key: &str) -> Option<i32> {
    v.get(key)
        .and_then(Value::as_i64)
        .and_then(|n| i32::try_from(n).ok())
}

/// A feed row as a unit; `None` for a row this build cannot read.
fn unit_of_row(v: &Value) -> Option<Unit> {
    let kind = Kind::parse(v.get("kind")?.as_str()?)?;
    let step = Step::parse(v.get("step")?.as_str()?)?;
    Some(Unit {
        id: str_of(v, "id")?,
        kind,
        state: State {
            step,
            started_at: ms_of(v, "started_at")?,
            ready_at: ms_of(v, "ready_at"),
            done_at: ms_of(v, "done_at"),
            done_by: str_of(v, "done_by"),
        },
        order_id: str_of(v, "order_id"),
        open_ticket_id: str_of(v, "open_ticket_id"),
        delivery_order_id: None,
        track_token: str_of(v, "track_token"),
        order_ref: str_of(v, "order_ref"),
        order_number: int_of(v, "order_number"),
        customer_name: str_of(v, "customer_name"),
        table_label: str_of(v, "table_label"),
        round_number: int_of(v, "round_number"),
        done_by_name: str_of(v, "done_by_name"),
        on_the_way: false,
        queued: false,
    })
}

/// An online order's feed row in the flow's words, when it is in the flow.
fn unit_of_delivery(v: &Value) -> Option<Unit> {
    let view = map::from_online(&map::OnlineOrder {
        status: str_of(v, "status")?,
        created_at: ms_of(v, "created_at")?,
        accepted_at: ms_of(v, "accepted_at"),
        confirmed_at: ms_of(v, "confirmed_at"),
        preparing_at: ms_of(v, "preparing_at"),
        ready_at: ms_of(v, "ready_at"),
        out_for_delivery_at: ms_of(v, "out_for_delivery_at"),
        delivered_at: ms_of(v, "delivered_at"),
        cancelled_at: ms_of(v, "cancelled_at"),
        delivered_by: None,
    })?;
    let id = str_of(v, "id")?;
    Some(Unit {
        id: id.clone(),
        kind: Kind::Online,
        state: view.state,
        order_id: str_of(v, "order_id"),
        open_ticket_id: None,
        delivery_order_id: Some(id),
        track_token: None,
        order_ref: str_of(v, "delivery_ref"),
        order_number: None,
        customer_name: str_of(v, "customer_name"),
        table_label: None,
        round_number: None,
        done_by_name: None,
        on_the_way: view.on_the_way,
        queued: false,
    })
}

/// A unit only this device knows yet: `preparing`, started when it was rung.
fn local_unit(kind: Kind, key: Uuid, started_at: i64) -> Unit {
    Unit {
        id: ids::unit_id(key).to_string(),
        kind,
        state: State::started(started_at),
        order_id: None,
        open_ticket_id: None,
        delivery_order_id: None,
        track_token: None,
        order_ref: None,
        order_number: None,
        customer_name: None,
        table_label: None,
        round_number: None,
        done_by_name: None,
        on_the_way: false,
        queued: false,
    }
}

/// The tap a queued op or a peer's mirrored envelope carries, if it is one.
fn pending_tap(item: &store::OutboxItem) -> Option<PendingTap> {
    let (request, by, own) = match item.op_type.as_str() {
        OP => (
            serde_json::from_str::<Value>(&item.payload).ok()?,
            item.user_id.clone(),
            true,
        ),
        "lan_mirror" => {
            let env: Value = serde_json::from_str(&item.payload).ok()?;
            if env.get("op").and_then(Value::as_str) != Some(OP) {
                return None;
            }
            (
                env.get("request")?.clone(),
                str_of(&env, "teller_id"),
                false,
            )
        }
        _ => return None,
    };
    Some(PendingTap {
        event: Event {
            id: str_of(&request, "event_id")?,
            action: Action::parse(request.get("action")?.as_str()?)?,
            at: ms_of(&request, "at")?,
            by,
            source: Source::Till,
        },
        unit_id: str_of(&request, "unit_id"),
        track_token: str_of(&request, "track_token"),
        own,
        serve: request.get("serve").cloned().filter(|v| !v.is_null()),
    })
}

impl MadarCore {
    fn flow_branch(&self) -> Option<String> {
        self.session_branch_id().ok()
    }

    fn flow_setting(&self, field: &str) -> Option<Value> {
        self.flow_branch()
            .and_then(|b| sync_pull::branch_setting(&self.store, &b, field))
    }

    /// Is the order flow switched on at this branch? Off until its synced
    /// settings row says so (an older server never does).
    pub(crate) fn order_flow_on(&self) -> bool {
        self.flow_setting(F_ENABLED)
            .and_then(|v| v.as_bool())
            .unwrap_or(false)
    }

    /// The branch's order-flow settings.
    pub fn order_flow_settings(&self) -> FlowSettings {
        let enabled = self.order_flow_on();
        let setting = self.flow_late_setting();
        FlowSettings {
            enabled,
            receipt_qr: enabled
                && self
                    .flow_setting(F_RECEIPT_QR)
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false)
                && self.flow_track_origin().is_some(),
            late_after_minutes: late::late_after_minutes(setting),
            undo_toast_seconds: i32::try_from(flow::UNDO_TOAST_SECONDS).unwrap_or(6),
        }
    }

    fn flow_late_setting(&self) -> Option<i32> {
        self.flow_setting(F_LATE_MINUTES)
            .and_then(|v| v.as_i64())
            .and_then(|n| i32::try_from(n).ok())
    }

    /// Where the receipt's tracking address points, when the server gave one.
    fn flow_track_origin(&self) -> Option<String> {
        self.flow_setting(F_TRACK_ORIGIN)
            .and_then(|v| v.as_str().map(str::to_string))
            .filter(|s| !s.trim().is_empty())
    }

    /// The address a receipt's tracking QR holds for the sale `order_id` (the
    /// id the till knows it by: its own key for a sale rung here, the
    /// server's id for one rung elsewhere). `None` while the flow or its
    /// receipt QR is off, when the server gave no address, or when the sale is
    /// not a unit of the flow (a table's bill, an online order).
    ///
    /// No network: a sale still queued gets the token madar-flow derives from
    /// its key (the server derives the same one when the sale lands), so the
    /// QR prints, and works, on a sale rung offline.
    pub fn order_flow_track_url_of_order(&self, order_id: &str) -> Option<String> {
        if !self.order_flow_settings().receipt_qr {
            return None;
        }
        let branch = self.flow_branch()?;
        let key = Uuid::parse_str(order_id).ok();
        let derived_unit = key.map(|k| ids::unit_id(k).to_string());
        // The server's own row for it, when the feed has brought one.
        let from_feed = sync_pull::rows_of_type(&self.store, &branch, WIRE_TYPE)
            .into_iter()
            .find_map(|v| {
                let ours = str_of(&v, "order_id").as_deref() == Some(order_id)
                    || (derived_unit.is_some() && str_of(&v, "id") == derived_unit);
                (ours && str_of(&v, "kind").as_deref() == Some(Kind::Counter.as_str()))
                    .then(|| str_of(&v, "track_token"))
                    .flatten()
            });
        let token = match from_feed.and_then(|t| Uuid::parse_str(&t).ok()) {
            Some(t) => t,
            // Rung here and not in the feed yet: derive it.
            None => {
                let key = key?;
                let mut rung = self.store.pending().ok()?;
                rung.extend(self.sales_just_taken(&branch));
                let queued = rung.into_iter().any(|item| {
                    item.op_type == "create_order"
                        && serde_json::from_str::<checkout::CheckoutCommand>(&item.payload)
                            .ok()
                            .and_then(|c| c.request.idempotency_key.flatten())
                            == Some(key)
                });
                if !queued {
                    return None;
                }
                ids::track_token(key)
            }
        };
        ids::track_url(&self.flow_track_origin()?, token)
    }

    /// The tracking QR of a sale's receipt, for the on-screen preview (the
    /// printer draws the same rows). `None` exactly when the receipt prints
    /// none. Local; no network.
    pub fn order_flow_receipt_qr(&self, order_id: &str) -> Option<FlowReceiptQr> {
        let url = self.order_flow_track_url_of_order(order_id)?;
        Some(FlowReceiptQr {
            caption: crate::i18n::tr(&self.current_locale(), "receipt.track_order"),
            rows: qr_rows(&url)?,
            url,
        })
    }

    /// Sales rung here that the server has taken and the feed has not brought
    /// back yet: still in the flow, as they were while they waited.
    ///
    /// ponytail: a bill's round has the same short gap (its ack keeps no feed
    /// position); keep one on the op if rounds are seen to blink.
    fn sales_just_taken(&self, branch: &str) -> Vec<crate::store::OutboxItem> {
        self.store
            .with_conn(|c| {
                let cursor = crate::ledger::cursor_of(c, branch)?;
                let mut st = c.prepare_cached(&format!(
                    "SELECT {} FROM outbox WHERE status='acked' AND op_type='create_order' \
                       AND EXISTS(SELECT 1 FROM ledger_orders o WHERE o.okey=outbox.entity_id AND o.branch_id=?1 \
                                    AND o.acked=1 AND o.srv_seq=0 AND o.status NOT IN ('voided','refunded') \
                                    AND (o.ack_seq IS NULL OR o.ack_seq > ?2)) ORDER BY seq",
                    crate::store::OUTBOX_COLS
                ))?;
                let rows = st
                    .query_map(rusqlite::params![branch, cursor], crate::store::map_item)?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(rows)
            })
            .unwrap_or_default()
    }

    /// Every unit this device knows, with queued work applied. Not filtered.
    pub(crate) fn flow_units(&self) -> Vec<Unit> {
        let Some(branch) = self.flow_branch() else {
            return Vec::new();
        };
        let mut units: Vec<Unit> = sync_pull::rows_of_type(&self.store, &branch, WIRE_TYPE)
            .iter()
            .filter_map(unit_of_row)
            .collect();
        let pending = self.store.pending().unwrap_or_default();

        // What was rung here and the feed has not brought yet enters the flow at
        // once, under the id the server derives from the same key.
        for item in pending.iter().chain(&self.sales_just_taken(&branch)) {
            let unit = match item.op_type.as_str() {
                "create_order" => serde_json::from_str::<checkout::CheckoutCommand>(&item.payload)
                    .ok()
                    .and_then(|c| {
                        let key = c.request.idempotency_key.flatten()?;
                        let started = c
                            .request
                            .created_at
                            .flatten()
                            .and_then(|t| crate::time_compat::api_instant(&t))
                            .map(|t| t.unix_millis())
                            .or_else(|| parse_ms(&item.event_at))?;
                        let mut u = local_unit(Kind::Counter, key, started);
                        // The id this till knows the sale by until the server names it.
                        u.order_id = Some(key.to_string());
                        u.track_token = Some(ids::track_token(key).to_string());
                        u.customer_name = c.request.customer_name.flatten();
                        // The till's own number: on the request, else on the
                        // device stamp the envelope adds it from.
                        u.order_number = c.request.order_number.flatten().or_else(|| {
                            c.device
                                .as_ref()
                                .and_then(|d| i32::try_from(d.order_number).ok())
                        });
                        u.order_ref = c.request.order_ref.flatten();
                        Some(u)
                    }),
                "open_ticket" => serde_json::from_str::<tickets::FireTicketCommand>(&item.payload)
                    .ok()
                    .and_then(|c| {
                        let key = c.request.round_idempotency_key.flatten()?;
                        let mut u = local_unit(Kind::Round, key, parse_ms(&item.event_at)?);
                        let ticket_key = c
                            .request
                            .idempotency_key
                            .flatten()
                            .or_else(|| Uuid::parse_str(&c.ticket_id).ok());
                        u.track_token = ticket_key.map(|k| ids::track_token(k).to_string());
                        u.open_ticket_id = Some(c.ticket_id);
                        u.customer_name = c.request.customer_name.flatten();
                        u.round_number = Some(1);
                        Some(u)
                    }),
                "ticket_add_round" => {
                    serde_json::from_str::<tickets::AddRoundCommand>(&item.payload)
                        .ok()
                        .and_then(|c| {
                            let key = c.request.idempotency_key.flatten()?;
                            let mut u = local_unit(Kind::Round, key, parse_ms(&item.event_at)?);
                            // The bill's token: the one its other rounds carry, else
                            // derived from the ticket's own key (a bill fired here).
                            u.track_token = units
                                .iter()
                                .find(|x| x.open_ticket_id.as_deref() == Some(c.ticket_id.as_str()))
                                .and_then(|x| x.track_token.clone())
                                .or_else(|| {
                                    Uuid::parse_str(&c.ticket_id)
                                        .ok()
                                        .map(|k| ids::track_token(k).to_string())
                                });
                            u.open_ticket_id = Some(c.ticket_id);
                            Some(u)
                        })
                }
                _ => None,
            };
            if let Some(u) = unit {
                if !units.iter().any(|x| x.id == u.id) {
                    units.push(u);
                }
            }
        }

        // Voided, here or on a LAN peer, and the server not told yet: nobody
        // hands it over. A void it refuses leaves the queue, and the units stand
        // again.
        for item in &pending {
            let v: Value = serde_json::from_str(&item.payload).unwrap_or(Value::Null);
            let op = match item.op_type.as_str() {
                "lan_mirror" => v["op"].as_str().unwrap_or_default(),
                own => own,
            };
            let named = match op {
                "void_order" => v["order_id"].as_str(),
                // Nothing is left on it.
                crate::giveback::VOID_LINES if v["request"]["whole"] == true => {
                    v["order_id"].as_str()
                }
                "void_ticket" | "void_open_ticket" => v["ticket_id"].as_str(),
                _ => None,
            };
            let Some(named) = named else { continue };
            let landed = self.server_ticket_id(named);
            for u in units.iter_mut() {
                let of = match op {
                    "void_order" | crate::giveback::VOID_LINES => u.order_id.as_deref(),
                    _ => u.open_ticket_id.as_deref(),
                };
                if of.is_some_and(|id| id == named || id == landed) {
                    u.state.step = Step::Cancelled;
                }
            }
        }

        // Queued taps (this device's and its LAN peers'), in the fold's order.
        let mut taps: Vec<PendingTap> = pending.iter().filter_map(pending_tap).collect();
        taps.sort_by(|a, b| {
            (a.event.at, a.event.id.as_str()).cmp(&(b.event.at, b.event.id.as_str()))
        });
        for tap in &taps {
            for u in units.iter_mut() {
                let covers = match (&tap.unit_id, &tap.track_token) {
                    (Some(id), _) => *id == u.id,
                    (None, Some(token)) => u.track_token.as_deref() == Some(token.as_str()),
                    (None, None) => false,
                };
                if !covers {
                    continue;
                }
                if let Some(next) = flow::apply(&u.state, &tap.event) {
                    u.state = next;
                    u.done_by_name = None;
                }
                u.queued |= tap.own;
            }
        }

        units.extend(
            sync_pull::rows_of_type(&self.store, &branch, "delivery")
                .iter()
                // One a rider has is on the riders' strip.
                .filter(|v| crate::riders::carrier_of_row(v).is_none())
                .filter_map(unit_of_delivery),
        );
        units
    }

    /// What `u` holds, as the Orders list words it: a counter sale's lines (the
    /// server's, or the receipt this device printed while the sale is still
    /// queued), a round's lines on its bill, an online order's cart.
    fn flow_items(
        &self,
        u: &Unit,
        bills: &[tickets::TicketView],
        deliveries: &[Value],
    ) -> Option<FlowItems> {
        // The structured rows ride the same pass as the summary words.
        let mut rows: Vec<FlowLineView> = Vec::new();
        let mut order_note: Option<String> = None;
        let lines: Vec<(String, Option<String>, i64)> = match u.kind {
            // ponytail: a round whose bill has left this device (settled and
            // synced away) says nothing; read its lines from the sale's row if
            // the server starts numbering rounds there.
            Kind::Round => {
                let kept: Vec<&tickets::TicketLineView> = bills
                    .iter()
                    .find(|t| Some(t.id.as_str()) == u.open_ticket_id.as_deref())?
                    .lines
                    .iter()
                    .filter(|l| !l.voided && Some(l.round_number) == u.round_number)
                    .collect();
                // The bill line's own words: its modifiers and its note.
                rows = kept
                    .iter()
                    .filter(|l| !l.name.trim().is_empty())
                    .map(|l| FlowLineView {
                        qty: i64::from(l.qty),
                        name: l.name.clone(),
                        size_label: crate::cart::real_size(l.size_label.clone()),
                        details: l.modifiers.clone(),
                        note: l.note.clone(),
                    })
                    .collect();
                kept.iter()
                    .map(|l| (l.name.clone(), l.size_label.clone(), i64::from(l.qty)))
                    .collect()
            }
            Kind::Online => {
                let row = deliveries
                    .iter()
                    .find(|r| str_of(r, "id") == u.delivery_order_id)?;
                let cart = row.get("cart")?;
                // The sale's own note is the order's `delivery_notes` (the server
                // writes `orders.notes` from it when the order is accepted).
                order_note = str_of(row, "delivery_notes")
                    .and_then(|n| checkout::note_text(Some(n.as_str())));
                // The same lines the serve split counts: a combo's parts are
                // folded into their header, so they get no row of their own.
                let raw: Vec<&Value> = cart
                    .get("lines")
                    .and_then(Value::as_array)
                    .map(|a| {
                        a.iter()
                            .filter(|l| {
                                l.get("line_kind").and_then(Value::as_str) != Some("combo_part")
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                let serve = crate::serve_split::delivery_serve_lines(cart);
                for (l, s) in raw.iter().zip(serve.iter()) {
                    if s.name.trim().is_empty() {
                        continue;
                    }
                    // The incoming order's own line words (`SnapshotLine`:
                    // add-ons, options, `notes`).
                    let p = crate::delivery::project_line(l);
                    rows.push(FlowLineView {
                        qty: s.qty,
                        name: s.name.clone(),
                        size_label: s.size_label.clone(),
                        details: p.modifiers,
                        note: p.note,
                    });
                }
                serve
                    .into_iter()
                    .map(|l| (l.name, l.size_label, l.qty))
                    .collect()
            }
            _ => {
                let id = u.order_id.as_deref()?;
                match crate::ledger::views::order_full(&self.store, id)
                    .ok()
                    .flatten()
                {
                    Some(full) => {
                        let receipt = crate::orders::order_to_receipt_with(
                            &full,
                            &self.current_locale(),
                            &[],
                        );
                        rows = flow_lines_of_receipt(&receipt);
                        order_note = receipt.note;
                        full.items
                            .into_iter()
                            .map(|i| (i.item_name, i.size_label.flatten(), i64::from(i.quantity)))
                            .collect()
                    }
                    None => {
                        let receipt = crate::ledger::local::queued_receipt(&self.store, id)
                            .ok()
                            .flatten()?;
                        rows = flow_lines_of_receipt(&receipt);
                        order_note = receipt.note;
                        receipt
                            .lines
                            .into_iter()
                            .map(|l| (l.name, l.size_label, l.qty))
                            .collect()
                    }
                }
            }
        };
        let words: Vec<String> = lines
            .into_iter()
            .filter(|(name, _, _)| !name.trim().is_empty())
            .map(|(name, size, qty)| match crate::cart::real_size(size) {
                Some(size) => format!("{qty}× {name} ({size})"),
                None => format!("{qty}× {name}"),
            })
            .collect();
        (!words.is_empty()).then(|| FlowItems {
            summary: crate::serve_split::name_list(&self.current_locale(), &words),
            lines: rows,
            order_note,
        })
    }

    /// Whether a unit's hand over names who served it, and who charged it.
    fn serve_pick_of(&self, u: &Unit, at_handover: bool) -> (bool, Option<String>) {
        if !at_handover || flow::tap(u.kind, u.state.step).is_none() {
            return (false, None);
        }
        match u.kind {
            Kind::Round => (true, None),
            Kind::Counter => {
                let row = u.order_id.as_deref().and_then(|id| {
                    self.store
                        .with_conn(|c| {
                            let Some(key) = crate::ledger::order_key_for(c, id)? else {
                                return Ok(None);
                            };
                            crate::ledger::local::stored_raw(c, crate::ledger::T_ORDER, &key)
                        })
                        .ok()
                        .flatten()
                });
                match row {
                    Some(v) if v.get("serve_basis").is_some_and(Value::is_array) => (
                        true,
                        str_of(&v, "teller_name").filter(|n| !n.trim().is_empty()),
                    ),
                    _ => (false, None),
                }
            }
            Kind::Online => (false, None),
        }
    }

    fn flow_view(
        &self,
        u: Unit,
        now: i64,
        setting: Option<i32>,
        items: Option<FlowItems>,
        at_handover: bool,
    ) -> FlowUnitView {
        let (items, lines, order_note) = match items {
            Some(i) => (Some(i.summary), i.lines, i.order_note),
            None => (None, Vec::new(), None),
        };
        let (needs_serve_pick, charger_name) = self.serve_pick_of(&u, at_handover);
        FlowUnitView {
            needs_serve_pick,
            charger_name,
            items,
            lines,
            order_note,
            waited_seconds: late::waited_ms(u.state.started_at, u.state.done_at, now) / 1000,
            late: late::is_late(&u.state, now, setting),
            can_hand_over: flow::tap(u.kind, u.state.step).is_some(),
            can_reopen: flow::may_reopen(u.kind, &u.state, now),
            id: u.id,
            kind: u.kind.as_str().into(),
            step: u.state.step.as_str().into(),
            order_id: u.order_id,
            open_ticket_id: u.open_ticket_id,
            delivery_order_id: u.delivery_order_id,
            track_token: u.track_token,
            display_number: match u.kind {
                Kind::Counter => u.order_number.map(|n| {
                    checkout::display_number_from_ref(u.order_ref.as_deref(), i64::from(n))
                }),
                Kind::Online => u
                    .order_ref
                    .as_deref()
                    .map(madar_delivery::carry::bag_number),
                Kind::Round => None,
            },
            order_ref: u.order_ref,
            order_number: u.order_number,
            customer_name: u.customer_name,
            table_label: u.table_label,
            round_number: u.round_number,
            started_at_ms: u.state.started_at,
            ready_at_ms: u.state.ready_at,
            done_at_ms: u.state.done_at,
            done_by_name: u.done_by_name,
            on_the_way: u.on_the_way,
            queued: u.queued,
        }
    }

    /// The branch's orders in the flow, oldest first: everything not yet
    /// handed over and, with `include_recent`, what was handed over recently
    /// enough to undo (the Orders list). Empty while the switch is off.
    /// Local rows only: no network.
    pub fn order_flow_units(&self, include_recent: bool) -> Vec<FlowUnitView> {
        if !self.order_flow_on() {
            return Vec::new();
        }
        let now = self.corrected_now_ms();
        let setting = self.flow_late_setting();
        let units: Vec<Unit> = self
            .flow_units()
            .into_iter()
            .filter(|u| {
                if u.state.step.is_open() {
                    now - u.state.started_at <= OPEN_WINDOW_MS
                } else {
                    include_recent && flow::may_reopen(u.kind, &u.state, now)
                }
            })
            .collect();
        // The Orders list says what each order holds; the strip does not.
        let (bills, deliveries) = if include_recent {
            let bills = if units.iter().any(|u| u.kind == Kind::Round) {
                self.bills_now().unwrap_or_default().1
            } else {
                Vec::new()
            };
            let deliveries = self
                .flow_branch()
                .map(|b| sync_pull::rows_of_type(&self.store, &b, "delivery"))
                .unwrap_or_default();
            (bills, deliveries)
        } else {
            (Vec::new(), Vec::new())
        };
        let at_handover = self.serve_ask() == crate::teller_pick::ServeAsk::AtHandover;
        let mut out: Vec<FlowUnitView> = units
            .into_iter()
            .map(|u| {
                let items = if include_recent {
                    self.flow_items(&u, &bills, &deliveries)
                } else {
                    None
                };
                self.flow_view(u, now, setting, items, at_handover)
            })
            .collect();
        out.sort_by(|a, b| (a.started_at_ms, a.id.as_str()).cmp(&(b.started_at_ms, b.id.as_str())));
        out
    }

    /// The rounds of one bill still waiting (for "close all" right after it is
    /// charged). `ticket_id` is the bill as this device knows it.
    pub fn order_flow_open_of_ticket(&self, ticket_id: &str) -> Vec<FlowUnitView> {
        let server = self
            .store
            .id_map_get("open_ticket", ticket_id)
            .ok()
            .flatten();
        self.order_flow_units(false)
            .into_iter()
            .filter(|u| {
                u.kind == Kind::Round.as_str()
                    && u.open_ticket_id
                        .as_deref()
                        .is_some_and(|t| t == ticket_id || Some(t) == server.as_deref())
            })
            .collect()
    }

    /// Hand a unit over (one tap). Queued, shown at once, never waits on the
    /// network.
    pub async fn order_flow_hand_over(&self, unit_id: String) -> Result<(), CoreError> {
        self.enqueue_flow_tap(Action::HandOver, Some(unit_id), None, None)
            .await
    }

    /// Hand a unit over naming who served it, on a branch that asks at the
    /// handover: one person, a split by item over
    /// [`Self::serve_lines_flow_unit`], or "who charged". Refused before
    /// anything is queued when nobody is named or a split is not whole.
    pub async fn order_flow_hand_over_pick(
        &self,
        unit_id: String,
        pick: crate::serve_pick::ServePickInput,
    ) -> Result<(), CoreError> {
        let lines = self.serve_lines_flow_unit(unit_id.clone());
        let wire = crate::serve_pick::pick_wire(&pick, &lines)?;
        let serve = serde_json::to_value(wire)?;
        self.enqueue_flow_tap(Action::HandOver, Some(unit_id), None, Some(serve))
            .await
    }

    /// Undo a hand over.
    pub async fn order_flow_reopen(&self, unit_id: String) -> Result<(), CoreError> {
        self.enqueue_flow_tap(Action::Reopen, Some(unit_id), None, None)
            .await
    }

    /// Hand over every round of one bill (its tracking token) in one tap.
    pub async fn order_flow_close_all(&self, track_token: String) -> Result<(), CoreError> {
        self.enqueue_flow_tap(Action::CloseAll, None, Some(track_token), None)
            .await
    }

    /// "Close all" naming who served, over [`Self::serve_lines_flow_bill`].
    pub async fn order_flow_close_all_pick(
        &self,
        track_token: String,
        pick: crate::serve_pick::ServePickInput,
    ) -> Result<(), CoreError> {
        let lines = self.serve_lines_flow_bill(track_token.clone());
        let wire = crate::serve_pick::pick_wire(&pick, &lines)?;
        let serve = serde_json::to_value(wire)?;
        self.enqueue_flow_tap(Action::CloseAll, None, Some(track_token), Some(serve))
            .await
    }

    /// One unit as this device sees it (feed row, queued sale or round, and
    /// the queued taps over it).
    pub(crate) fn flow_unit(&self, unit_id: &str) -> Option<Unit> {
        self.flow_units().into_iter().find(|u| u.id == unit_id)
    }

    /// The picks this device (and its LAN peers) queued and the server has
    /// not folded yet, for the local credit (`serve_pick`).
    pub(crate) fn local_picks(&self) -> Vec<crate::serve_pick::LocalPick> {
        self.store
            .pending()
            .unwrap_or_default()
            .iter()
            .filter_map(pending_tap)
            .filter(|t| {
                matches!(
                    t.event.action,
                    Action::HandOver | Action::CloseAll | Action::Reopen
                )
            })
            .map(|t| crate::serve_pick::LocalPick {
                at: t.event.at,
                id: t.event.id.clone(),
                pick: t
                    .serve
                    .as_ref()
                    .filter(|_| t.event.action != Action::Reopen)
                    .and_then(|v| {
                        serde_json::from_value::<madar_money::serve::PickWire>(v.clone()).ok()
                    })
                    .and_then(|w| madar_money::serve::Pick::read(&w)),
                unit_id: t.unit_id,
                track_token: t.track_token,
            })
            .collect()
    }

    async fn enqueue_flow_tap(
        &self,
        action: Action,
        unit_id: Option<String>,
        track_token: Option<String>,
        serve: Option<Value>,
    ) -> Result<(), CoreError> {
        let branch_id = self.session_branch_id()?;
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let event_id = Uuid::new_v4().to_string();
        let at = self.corrected_now().rfc3339();
        let cmd = TapCommand {
            branch_id,
            event_id: event_id.clone(),
            action: action.as_str().into(),
            unit_id,
            track_token,
            at: at.clone(),
            serve,
        };
        // No `entity_type`: the unit's feed row must keep taking the server's
        // answers while this tap waits (the kitchen may set it ready meanwhile);
        // the tap itself is applied over the row by `flow_units`.
        self.store.enqueue(&store::NewOutboxOp {
            id: event_id.clone(),
            op_type: OP.into(),
            idempotency_key: event_id,
            payload: serde_json::to_string(&cmd)?,
            event_at: at,
            depends_on_seq: None,
            user_id: user_id.clone(),
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        })?;
        // The other tills hear it over the LAN at once (and keep a backup of
        // the op); the outbox above stays the source of truth.
        if let Some(teller) = user_id {
            let envelope = replay_envelope(&cmd, &teller, 0).to_string();
            self.lan_publish("orders", EVENT, "{}".into(), Some(envelope))
                .await;
        }
        // A sale named at the handover is re-credited on this till at once
        // (its own row; the server does the same when the tap lands).
        let covered: Vec<Unit> = self
            .flow_units()
            .into_iter()
            .filter(|u| match (&cmd.unit_id, &cmd.track_token) {
                (Some(id), _) => *id == u.id,
                (None, Some(token)) => u.track_token.as_deref() == Some(token.as_str()),
                _ => false,
            })
            .collect();
        self.reattribute_local(&covered);
        self.send_in_background(Vec::new());
        Ok(())
    }
}

/// A QR code of `text` as rows of `#` (dark) and `.` (light), error
/// correction M: what the receipt prints and its on-screen preview draws.
pub fn qr_rows(text: &str) -> Option<Vec<String>> {
    let code =
        qrcode::QrCode::with_error_correction_level(text.as_bytes(), qrcode::EcLevel::M).ok()?;
    let width = code.width();
    let cells = code.to_colors();
    Some(
        cells
            .chunks(width)
            .map(|row| {
                row.iter()
                    .map(|c| if *c == qrcode::Color::Dark { '#' } else { '.' })
                    .collect()
            })
            .collect(),
    )
}

/// The `/sync/replay` envelope of one tap, its time re-based by `delta_ms`
/// (the fresh server skew). The event id rides as `idempotency_key` too: that
/// is the handle the LAN's dedup and a peer's backup key on.
pub(crate) fn replay_envelope(cmd: &TapCommand, teller_id: &str, delta_ms: i64) -> Value {
    let at = madar_time::wire::parse_rfc3339(&cmd.at)
        .map(|t| (t + madar_time::Duration::milliseconds(delta_ms)).rfc3339_own())
        .unwrap_or_else(|| cmd.at.clone());
    let mut envelope = serde_json::json!({
        "op": OP,
        "teller_id": teller_id,
        "branch_id": cmd.branch_id,
        "request": {
            "event_id": cmd.event_id,
            "idempotency_key": cmd.event_id,
            "action": cmd.action,
            "unit_id": cmd.unit_id,
            "track_token": cmd.track_token,
            "at": at,
        },
    });
    // Who served it, only on a tap that names someone: every other tap keeps
    // the shape older servers and the shared replay fixture know.
    if let (Some(serve), Some(request)) = (
        &cmd.serve,
        envelope.get_mut("request").and_then(Value::as_object_mut),
    ) {
        request.insert("serve".into(), serve.clone());
    }
    envelope
}

/// The server's answer to a tap (`{ units: [...] }`) folded into the rows the
/// strip reads, so a unit does not flip back between the ack and the pull.
pub(crate) fn fold_tap_answer(store: &store::Store, branch: &str, answer: &Value) {
    for unit in answer
        .get("units")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
    {
        if let Some(id) = unit.get("id").and_then(Value::as_str) {
            let _ = sync_pull::fold_answer(store, branch, WIRE_TYPE, id, unit);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(step: &str) -> Value {
        serde_json::json!({
            "id": "11111111-1111-4111-8111-111111111111", "kind": "counter", "step": step,
            "started_at": "2026-01-01T10:00:00Z", "track_token": "22222222-2222-4222-8222-222222222222",
            "order_number": 7, "customer_name": "Sara",
        })
    }

    #[test]
    fn a_feed_row_reads_as_a_unit() {
        let u = unit_of_row(&row("preparing")).unwrap();
        assert_eq!(u.kind, Kind::Counter);
        assert_eq!(u.state.step, Step::Preparing);
        assert_eq!(u.state.started_at, 1_767_261_600_000);
        assert_eq!(u.order_number, Some(7));
    }

    #[test]
    fn a_row_with_a_step_this_build_does_not_know_is_skipped_not_an_error() {
        assert!(unit_of_row(&row("something_new")).is_none());
        assert!(unit_of_row(&serde_json::json!({ "id": "x" })).is_none());
    }

    #[test]
    fn an_online_order_nobody_accepted_is_not_in_the_flow() {
        let d = |status: &str| {
            serde_json::json!({
                "id": "33333333-3333-4333-8333-333333333333", "status": status,
                "created_at": "2026-01-01T10:00:00Z", "accepted_at": "2026-01-01T10:02:00Z",
                "customer_name": "Omar", "delivery_ref": "D-9",
            })
        };
        assert!(unit_of_delivery(&d("received")).is_none());
        let u = unit_of_delivery(&d("out_for_delivery")).unwrap();
        assert_eq!(
            (u.kind, u.state.step, u.on_the_way),
            (Kind::Online, Step::Ready, true)
        );
        assert_eq!(
            u.state.started_at, 1_767_261_720_000,
            "the wait starts at acceptance"
        );
    }

    #[test]
    fn the_envelope_is_the_servers_shape_and_keys_the_lan_on_the_event() {
        let cmd = TapCommand {
            branch_id: "b".into(),
            event_id: "e".into(),
            action: "hand_over".into(),
            unit_id: Some("u".into()),
            track_token: None,
            at: "2026-01-01T10:00:00+00:00".into(),
            serve: None,
        };
        let env = replay_envelope(&cmd, "t", 60_000);
        assert_eq!(env["op"], "order_flow_event");
        assert_eq!(env["request"]["event_id"], "e");
        assert_eq!(env["request"]["idempotency_key"], "e");
        assert_eq!(
            env["request"]["at"], "2026-01-01T10:01:00+00:00",
            "re-based by the skew"
        );
        assert_eq!(
            crate::lan_sync::op_key(&env).as_deref(),
            Some("order_flow_event:e")
        );
    }
}

#[cfg(test)]
mod core_tests {
    use super::*;
    use crate::checkout::{CheckoutCommand, CheckoutInput};
    use crate::testkit::{self, BRANCH};
    use serde_json::json;
    use std::sync::Arc;

    const CASH: &str = "00000000-0000-0000-0000-0000000000e1";

    fn seed_row(core: &MadarCore, ty: &str, id: &str, data: Value) {
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, ?2, ?3, 1, ?4)",
                    rusqlite::params![BRANCH, ty, id, data.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
    }

    fn settings(core: &MadarCore, v: Value) {
        let mut row = json!({ "id": BRANCH });
        for (k, val) in v.as_object().unwrap() {
            row[k] = val.clone();
        }
        seed_row(core, "branch_settings", BRANCH, row);
    }

    /// A till with nothing reachable (every write stays queued).
    async fn shop(flow: Option<Value>) -> Arc<MadarCore> {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        core.store
            .kv_put(
                crate::menu::K_PAYMENT_METHODS,
                &format!(r#"[{{"id":"{CASH}","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}}]"#),
            )
            .unwrap();
        if let Some(v) = flow {
            settings(&core, v);
        }
        core.open_till(0, None).await.unwrap();
        core
    }

    async fn ring(core: &MadarCore, customer: Option<&str>) -> Uuid {
        core.cart_add(None, Uuid::new_v4().to_string(), "Latte".into(), 5_000)
            .unwrap();
        core.checkout(
            None,
            CheckoutInput {
                payment_method_id: CASH.into(),
                amount_tendered_minor: 10_000,
                tip_minor: 0,
                tip_payment_method_id: None,
                customer_name: customer.map(str::to_string),
                notes: None,
                splits: vec![],
                loyalty_customer_id: None,
                dine_in: false,
                customer_id: None,
                loyalty_redemptions: vec![],
                sold_by: None,
                serve_split: None,
            },
        )
        .await
        .unwrap();
        let op = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .rfind(|o| o.op_type == "create_order")
            .expect("the sale is queued");
        let cmd: CheckoutCommand = serde_json::from_str(&op.payload).unwrap();
        cmd.request
            .idempotency_key
            .flatten()
            .expect("a sale carries its key")
    }

    fn feed_unit(id: &str, step: &str, started: madar_time::OffsetDateTime, extra: Value) -> Value {
        let mut row = json!({
            "id": id, "branch_id": BRANCH, "kind": "counter", "step": step,
            "started_at": started.rfc3339(), "track_token": Uuid::new_v4().to_string(),
            "order_number": 3,
        });
        for (k, v) in extra.as_object().unwrap() {
            row[k] = v.clone();
        }
        row
    }

    #[tokio::test]
    async fn off_until_the_branch_says_so() {
        for flow in [None, Some(json!({ "order_flow": false }))] {
            let core = shop(flow).await;
            ring(&core, None).await;
            assert!(!core.order_flow_settings().enabled);
            assert!(core.order_flow_units(true).is_empty());
            assert_eq!(
                core.order_flow_track_url_of_order(&Uuid::new_v4().to_string()),
                None
            );
        }
    }

    /// A sale rung with no network is in the flow at once, under the id the
    /// server will derive from the same key, and one tap hands it over: all
    /// before anything reached the server.
    #[tokio::test]
    async fn an_offline_sale_enters_the_flow_and_is_handed_over_offline() {
        let core = shop(Some(json!({ "order_flow": true }))).await;
        let key = ring(&core, Some("Sara")).await;
        let units = core.order_flow_units(false);
        assert_eq!(units.len(), 1);
        let u = &units[0];
        assert_eq!(u.id, ids::unit_id(key).to_string());
        assert_eq!(
            u.track_token.as_deref(),
            Some(ids::track_token(key).to_string().as_str())
        );
        assert_eq!((u.kind.as_str(), u.step.as_str()), ("counter", "preparing"));
        assert_eq!(u.customer_name.as_deref(), Some("Sara"));
        assert!(u.can_hand_over && !u.can_reopen && !u.late && !u.queued);
        // The Orders list says what the sale holds, from the receipt this
        // till printed; the strip does not ask.
        assert_eq!(u.items, None);
        assert_eq!(
            core.order_flow_units(true)[0].items.as_deref(),
            Some("1× Latte")
        );
        // The sheet's rows ride beside the summary, from the same pass.
        let rows = &core.order_flow_units(true)[0].lines;
        assert_eq!(rows.len(), 1);
        assert_eq!((rows[0].qty, rows[0].name.as_str()), (1, "Latte"));
        assert!(rows[0].details.is_empty() && rows[0].note.is_none());
        assert_eq!(core.order_flow_units(false)[0].lines, vec![]);

        core.order_flow_hand_over(u.id.clone()).await.unwrap();
        assert!(core.order_flow_units(false).is_empty(), "it left the strip");
        let recent = core.order_flow_units(true);
        assert_eq!(recent[0].step, "handed_over");
        assert!(recent[0].can_reopen && recent[0].queued && !recent[0].can_hand_over);

        // The tap is a durable op in the server's shape.
        let op = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == OP)
            .unwrap();
        let cmd: TapCommand = serde_json::from_str(&op.payload).unwrap();
        assert_eq!(
            (cmd.action.as_str(), cmd.unit_id.as_deref()),
            ("hand_over", Some(recent[0].id.as_str()))
        );
        assert_eq!(cmd.branch_id, BRANCH);

        // Undo puts it back on the strip.
        // (Two taps in one millisecond are ordered by their random ids.)
        tokio::time::sleep(std::time::Duration::from_millis(3)).await;
        core.order_flow_reopen(recent[0].id.clone()).await.unwrap();
        let back = core.order_flow_units(false);
        assert_eq!(back.len(), 1);
        assert_eq!(back[0].step, "preparing");
    }

    /// The server's rows, with this device's queued taps on top; a bill's
    /// "close all" covers every round that carries its token and nothing else.
    #[tokio::test]
    async fn queued_taps_apply_over_the_feeds_rows() {
        let core = shop(Some(json!({ "order_flow": true }))).await;
        let now = core.corrected_now();
        let token = Uuid::new_v4().to_string();
        let round = |id: &str, n: i32| {
            feed_unit(
                id,
                "preparing",
                now - madar_time::Duration::minutes(3),
                json!({ "kind": "round", "track_token": token, "open_ticket_id": "t-1", "round_number": n, "table_label": "T5" }),
            )
        };
        seed_row(&core, WIRE_TYPE, "r1", round("r1", 1));
        seed_row(&core, WIRE_TYPE, "r2", round("r2", 2));
        seed_row(
            &core,
            WIRE_TYPE,
            "c1",
            feed_unit(
                "c1",
                "ready",
                now - madar_time::Duration::minutes(2),
                json!({}),
            ),
        );
        seed_row(
            &core,
            WIRE_TYPE,
            "gone",
            feed_unit(
                "gone",
                "cancelled",
                now - madar_time::Duration::minutes(2),
                json!({}),
            ),
        );
        let ids_of = |v: &[FlowUnitView]| v.iter().map(|u| u.id.clone()).collect::<Vec<_>>();
        assert_eq!(
            ids_of(&core.order_flow_units(false)),
            ["r1", "r2", "c1"],
            "oldest first, the cancelled one out"
        );
        assert_eq!(ids_of(&core.order_flow_open_of_ticket("t-1")), ["r1", "r2"]);

        core.order_flow_close_all(token.clone()).await.unwrap();
        assert_eq!(
            ids_of(&core.order_flow_units(false)),
            ["c1"],
            "both rounds, not the counter sale"
        );
        assert!(core.order_flow_open_of_ticket("t-1").is_empty());
    }

    #[tokio::test]
    async fn late_follows_the_branch_threshold_and_the_shared_default() {
        let core = shop(Some(json!({ "order_flow": true }))).await;
        let now = core.corrected_now();
        seed_row(
            &core,
            WIRE_TYPE,
            "six",
            feed_unit(
                "six",
                "preparing",
                now - madar_time::Duration::minutes(6),
                json!({}),
            ),
        );
        assert_eq!(core.order_flow_settings().late_after_minutes, 10);
        let u = &core.order_flow_units(false)[0];
        assert!(!u.late);
        assert!(
            (360..=362).contains(&u.waited_seconds),
            "{}",
            u.waited_seconds
        );

        settings(
            &core,
            json!({ "order_flow": true, "order_flow_late_minutes": 5 }),
        );
        assert_eq!(core.order_flow_settings().late_after_minutes, 5);
        assert!(core.order_flow_units(false)[0].late);
    }

    /// An online order keeps its own steps: shown once accepted, never tappable.
    #[tokio::test]
    async fn an_online_order_shows_in_the_flows_words() {
        let core = shop(Some(json!({ "order_flow": true }))).await;
        let now = core.corrected_now();
        let delivery = |id: &str, status: &str| {
            json!({
                "id": id, "status": status, "customer_name": "Omar", "delivery_ref": "D-9",
                "cart": { "lines": [
                    { "item_name": "Latte", "size_label": "Large", "quantity": 2, "line_total": 10_000 },
                    { "item_name": "Cake", "quantity": 1, "line_total": 4_000 },
                ] },
                "created_at": (now - madar_time::Duration::minutes(9)).rfc3339(),
                "accepted_at": (now - madar_time::Duration::minutes(4)).rfc3339(),
            })
        };
        seed_row(&core, "delivery", "d-new", delivery("d-new", "received"));
        seed_row(
            &core,
            "delivery",
            "d-road",
            delivery("d-road", "out_for_delivery"),
        );
        // One with a rider is on the riders' strip, until it comes back.
        let mut with_rider = delivery("d-rider", "out_for_delivery");
        with_rider["rider_id"] = json!("00000000-0000-4000-8000-00000000a001");
        seed_row(&core, "delivery", "d-rider", with_rider.clone());
        let units = core.order_flow_units(true);
        assert_eq!(
            units.len(),
            1,
            "an order nobody accepted is not in the flow"
        );
        let u = &units[0];
        assert_eq!(
            (u.kind.as_str(), u.step.as_str(), u.on_the_way),
            ("online", "ready", true)
        );
        assert_eq!(u.delivery_order_id.as_deref(), Some("d-road"));
        assert_eq!(
            u.display_number.as_deref(),
            Some("D9"),
            "the bag's number, as everywhere"
        );
        assert!(!u.can_hand_over && !u.can_reopen);
        assert_eq!(
            u.items.as_deref(),
            Some("2× Latte (Large), 1× Cake"),
            "its cart, with a real size named"
        );
        assert!(
            (240..=242).contains(&u.waited_seconds),
            "from acceptance: {}",
            u.waited_seconds
        );
        with_rider["status"] = json!("ready");
        seed_row(&core, "delivery", "d-rider", with_rider);
        assert_eq!(core.order_flow_units(true).len(), 2);
    }

    /// The handover sheet names a dine-in round's lines in full: the bill
    /// line's options AND its note (the fired line's `input.notes`, as the
    /// kitchen chit prints it). Local rows only.
    #[tokio::test]
    async fn a_dine_in_rounds_rows_carry_each_lines_note() {
        let core = shop(Some(json!({ "order_flow": true }))).await;
        let now = core.corrected_now();
        let fired = (now - madar_time::Duration::minutes(3)).rfc3339();
        let ticket = "00000000-0000-0000-0000-00000000b111";
        seed_row(
            &core,
            "open_ticket",
            ticket,
            json!({
                "id": ticket, "branch_id": BRANCH, "status": "open", "subtotal": 9_000,
                "opened_at": fired, "opened_by": testkit::TELLER,
                "items": [
                    { "id": "00000000-0000-0000-0000-00000000b201", "round_number": 1, "round_fired_at": fired,
                      "line_total": 6_000, "voided": false,
                      "line": { "name": "House Classic", "size_label": "Iced", "qty": 1,
                                "modifiers": ["Sugar: Mazboot (1 tsp)", "Oat milk"],
                                "input": { "quantity": 1, "notes": "no ice, glass cup" } } },
                    { "id": "00000000-0000-0000-0000-00000000b202", "round_number": 1, "round_fired_at": fired,
                      "line_total": 3_000, "voided": false,
                      "line": { "name": "Karak Tea", "qty": 1, "modifiers": [], "input": { "quantity": 1 } } }
                ],
                "bill": { "subtotal": 9_000, "discount_amount": 0, "service_charge_amount": 0, "tax_amount": 0,
                          "total": 9_000, "tax_rate": 0.0, "service_charge_rate": 0.0, "tax_inclusive": false }
            }),
        );
        seed_row(
            &core,
            WIRE_TYPE,
            "round-1",
            json!({ "id": "round-1", "kind": "round", "step": "preparing", "started_at": fired,
                    "open_ticket_id": ticket, "round_number": 1, "table_label": "T4" }),
        );
        let units = core.order_flow_units(true);
        let u = units
            .iter()
            .find(|u| u.id == "round-1")
            .expect("the round is in the flow");
        assert_eq!(u.kind, "round");
        assert_eq!(u.lines.len(), 2, "{:?}", u.lines);
        assert_eq!(u.lines[0].name, "House Classic");
        assert_eq!(u.lines[0].size_label.as_deref(), Some("Iced"));
        assert_eq!(
            u.lines[0].details,
            vec!["Sugar: Mazboot (1 tsp)", "Oat milk"]
        );
        assert_eq!(u.lines[0].note.as_deref(), Some("no ice, glass cup"));
        assert_eq!(u.lines[1].note, None, "a line without a note has none");
    }

    /// An online order's rows: each cart line's add-ons, options and note
    /// (`SnapshotLine.notes`), and the order's note (`delivery_notes`, which the
    /// server copies onto the sale's `notes`), as the delivery feed row has them.
    #[tokio::test]
    async fn an_online_orders_rows_carry_its_line_and_order_notes() {
        let core = shop(Some(json!({ "order_flow": true }))).await;
        let now = core.corrected_now();
        seed_row(
            &core,
            "delivery",
            "d-notes",
            json!({
                "id": "d-notes", "status": "preparing", "customer_name": "Omar", "delivery_ref": "D-12",
                "delivery_notes": "  Ring twice  ",
                "cart": { "lines": [
                    { "menu_item_id": "00000000-0000-0000-0000-00000000c001", "item_name": "Latte",
                      "size_label": "Large", "unit_price": 5_000, "quantity": 2, "line_total": 10_000,
                      "notes": "extra hot",
                      "addons": [ { "addon_item_id": "00000000-0000-0000-0000-00000000c101",
                                    "addon_name": "Sugar: Medium", "unit_price": 0, "quantity": 1 } ],
                      "optionals": [ { "optional_field_id": "00000000-0000-0000-0000-00000000c201",
                                       "field_name": "Oat milk", "price": 500 } ] },
                    { "menu_item_id": "00000000-0000-0000-0000-00000000c002", "item_name": "Cake",
                      "unit_price": 4_000, "quantity": 1, "line_total": 4_000, "notes": null,
                      "addons": [], "optionals": [] }
                ] },
                "created_at": (now - madar_time::Duration::minutes(9)).rfc3339(),
                "accepted_at": (now - madar_time::Duration::minutes(4)).rfc3339(),
                "preparing_at": (now - madar_time::Duration::minutes(3)).rfc3339(),
            }),
        );
        let units = core.order_flow_units(true);
        let u = units
            .iter()
            .find(|u| u.delivery_order_id.as_deref() == Some("d-notes"))
            .expect("in the flow");
        assert_eq!(u.lines.len(), 2, "{:?}", u.lines);
        assert_eq!(u.lines[0].name, "Latte");
        assert_eq!(u.lines[0].qty, 2);
        assert!(
            u.lines[0].details.contains(&"Sugar: Medium".to_string()),
            "{:?}",
            u.lines[0].details
        );
        assert!(
            u.lines[0].details.contains(&"Oat milk".to_string()),
            "{:?}",
            u.lines[0].details
        );
        assert_eq!(u.lines[0].note.as_deref(), Some("extra hot"));
        assert_eq!(u.lines[1].note, None);
        assert_eq!(u.order_note.as_deref(), Some("Ring twice"));
    }

    /// The receipt's tracking address is derived on the till with NO network:
    /// a sale rung offline prints a QR that is the address the server will
    /// serve once the sale lands. None without the QR's own switch, none when
    /// the server gave no address, none for a sale that is not in the flow.
    #[tokio::test]
    async fn the_receipts_tracking_qr_works_for_a_sale_rung_offline() {
        let on = json!({ "order_flow": true, "order_flow_receipt_qr": true,
                         "order_flow_track_origin": "https://order.example.test/" });
        let core = shop(Some(on.clone())).await;
        assert!(core.order_flow_settings().receipt_qr);
        // Nothing is reachable: the sale is only in this till's outbox.
        let key = ring(&core, None).await;
        let url = core
            .order_flow_track_url_of_order(&key.to_string())
            .expect("a queued sale has its address");
        assert_eq!(
            url,
            format!(
                "https://order.example.test/track/o/{}",
                ids::track_token(key)
            )
        );
        // And it encodes: a square code with the finder pattern in its corner.
        let rows = qr_rows(&url).expect("the address fits a QR");
        assert!(
            rows.len() >= 33 && rows.iter().all(|r| r.len() == rows.len()),
            "{} rows",
            rows.len()
        );
        assert!(rows[0].starts_with("#######.") && rows[0].ends_with(".#######"));

        // A sale this till does not hold has no address to print.
        assert_eq!(
            core.order_flow_track_url_of_order(&Uuid::new_v4().to_string()),
            None
        );
        // Once the feed brings the server's row, its token is the one used
        // (a sale rung on another till is known by the server's order id).
        let other_token = Uuid::new_v4();
        seed_row(
            &core,
            WIRE_TYPE,
            "u-else",
            json!({ "id": "u-else", "kind": "counter", "step": "preparing", "order_id": "server-order-9",
                    "started_at": "2026-01-01T10:00:00Z", "track_token": other_token.to_string() }),
        );
        assert_eq!(
            core.order_flow_track_url_of_order("server-order-9"),
            Some(format!("https://order.example.test/track/o/{other_token}"))
        );

        for off in [
            json!({ "order_flow": true, "order_flow_receipt_qr": false, "order_flow_track_origin": "https://x.test" }),
            json!({ "order_flow": true, "order_flow_receipt_qr": true }),
            json!({ "order_flow": false, "order_flow_receipt_qr": true, "order_flow_track_origin": "https://x.test" }),
        ] {
            settings(&core, off);
            assert!(!core.order_flow_settings().receipt_qr);
            assert_eq!(core.order_flow_track_url_of_order(&key.to_string()), None);
        }
    }

    /// The server's answer to a tap lands in the row the strip reads.
    #[tokio::test]
    async fn a_taps_answer_is_folded_into_the_row() {
        let core = shop(Some(json!({ "order_flow": true }))).await;
        let now = core.corrected_now();
        seed_row(
            &core,
            WIRE_TYPE,
            "c1",
            feed_unit(
                "c1",
                "preparing",
                now - madar_time::Duration::minutes(1),
                json!({}),
            ),
        );
        fold_tap_answer(
            &core.store,
            BRANCH,
            &json!({ "units": [{ "id": "c1", "step": "handed_over", "done_at": now.rfc3339(), "done_by_name": "Badr" }] }),
        );
        assert!(core.order_flow_units(false).is_empty());
        let u = &core.order_flow_units(true)[0];
        assert_eq!(
            (u.step.as_str(), u.done_by_name.as_deref()),
            ("handed_over", Some("Badr"))
        );
    }

    /// The handover sheet's rows say what the receipt says: the dose, the
    /// options and the note under the line, the order note at the end, and
    /// the summary line stays as it was.
    #[test]
    fn a_receipt_becomes_the_sheets_rows() {
        use crate::checkout::{ReceiptLineView, ReceiptModifierView, ReceiptView};
        let m = |n: &str| ReceiptModifierView {
            name: n.into(),
            price_minor: 0,
        };
        let receipt = ReceiptView {
            lines: vec![
                ReceiptLineView {
                    name: "House Classic".into(),
                    qty: 2,
                    size_label: Some("Double".into()),
                    addons: vec![m("Sugar: Mazboot (1 tsp)"), m("Extra shot ×2")],
                    optionals: vec![m("Iced"), m("Oat milk")],
                    note: Some("  no ice  ".into()),
                    ..Default::default()
                },
                ReceiptLineView {
                    name: "Karak Tea".into(),
                    qty: 1,
                    size_label: Some("one_size".into()),
                    ..Default::default()
                },
            ],
            note: Some("for the window".into()),
            ..Default::default()
        };
        let rows = flow_lines_of_receipt(&receipt);
        assert_eq!(rows.len(), 2);
        assert_eq!(
            (
                rows[0].qty,
                rows[0].name.as_str(),
                rows[0].size_label.as_deref()
            ),
            (2, "House Classic", Some("Double"))
        );
        assert_eq!(
            rows[0].details,
            vec![
                "Sugar: Mazboot (1 tsp)",
                "Extra shot ×2",
                "Iced",
                "Oat milk"
            ]
        );
        assert_eq!(rows[0].note.as_deref(), Some("no ice"));
        assert_eq!(rows[1].size_label, None, "one_size is not a size");
        assert!(rows[1].details.is_empty() && rows[1].note.is_none());
    }
}
