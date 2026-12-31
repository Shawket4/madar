//! The client side of the unified realtime bus (PLAN §"unified realtime bus").
//!
//! ONE SSE connection per device, opened against `GET /realtime/stream?branch_id&
//! topics=…`. The backend topic-multiplexes + permission-filters; the device asks
//! only for the topics its role/mode needs (delivery, tickets, kitchen, orders).
//! Events arrive as `event: <type>\ndata: <json>\n\n` frames; we hand each to the
//! host through ONE UniFFI callback listener (modeled on `session::TokenStore`).
//!
//! openapi-generator emits no usable `text/event-stream` method, so the transport
//! is hand-rolled here on `reqwest::Response::bytes_stream()` (the streaming client
//! in `net.rs` has no total timeout — see `ApiClient::realtime_client`).
//!
//! The supervisor is a single tokio task: connect → parse → dispatch; on drop of
//! the stream, flip the host to "disconnected", back off (jittered, shared with the
//! outbox), and reconnect, resuming from `Last-Event-ID`. A 401 stops the task (the
//! token is gone) WITHOUT touching the outbox's `auth_paused`. Offline simply means
//! repeated reconnect attempts; the UI shows its last cached snapshot meanwhile.

use std::sync::{Arc, RwLock};
use std::time::Duration;

use futures_util::StreamExt;

use crate::error::{CoreError, CoreResult};

/// One decoded realtime frame handed to the host. `event_type` is the SSE `event:`
/// field (`delivery.updated`, `ticket.fired`, `kitchen.item_bumped`, …) and `data`
/// is the raw JSON `data:` payload — the host (or a thin core projection) matches on
/// `event_type` and decodes `data` for the topic it cares about. One shape for every
/// topic keeps the FFI surface tiny.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct RealtimeEvent {
    pub event_type: String,
    pub data: String,
}

/// The host's realtime sink — ONE per device, like `TokenStore`. The core calls
/// `on_event` as frames arrive and `on_connection_changed` on every connect/drop.
/// Implementations MUST return promptly (hop to the UI thread and return) — the
/// call runs on the supervisor task and blocking it stalls the stream.
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(callback_interface))]
pub trait EventListener: Send + Sync {
    fn on_event(&self, event: RealtimeEvent);
    fn on_connection_changed(&self, connected: bool);
}

/// The host's thin platform-primitive sink for realtime ALERTS — the ONLY things a
/// host can do that the core can't: play the bundled ping sound, post an OS local
/// notification, and fire a haptic. NO decision logic lives here: the CORE decides
/// WHEN to alert (which events, deduped) and builds the localized title/body — the
/// host just performs the primitive. Like `EventListener`, calls must return promptly.
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(callback_interface))]
pub trait RealtimePlayer: Send + Sync {
    /// Play the short "new work" ping (the host's bundled sound asset).
    fn play_ping(&self);
    /// Post / replace a local OS notification. `tag` identifies it (re-posting the
    /// same tag replaces, so an order's create→update doesn't stack notifications).
    fn post_notification(&self, title: String, body: String, tag: String);
    /// Fire a confirmation haptic (a no-op on platforms without one, e.g. desktop).
    fn haptic(&self);
}

/// The topics the device's ROLE needs on its ONE session-level subscription — the
/// single source of truth (the hosts no longer choose). A till sees delivery + the
/// kitchen queue + tickets-to-settle + orders; a waiter sees its tickets + the
/// kitchen; a KDS sees the kitchen. The backend still intersects with granted topics.
///
/// The table is madar-shared's (`madar_plan::realtime_topics`, moved there from
/// this file unchanged for Paid). A plan with no realtime (Free) has NO topics:
/// the device opens no stream and pulls instead (after each acked op, and
/// on its own poll, a minute when busy to five when idle:
/// `scheduler::ensure_fallback_poll`).
pub fn topics_for_role(plan: madar_plan::Plan, role: &str) -> Vec<String> {
    topics_for(plan, madar_plan::FeatureSet::EMPTY, role, false)
}

/// [`topics_for_role`], plus tap to identify for a till whose branch has taps
/// switched on (`taps`): the `loyalty` topic, for a role that rings sales in an
/// organisation that has loyalty (by its plan or as an add-on). With `taps`
/// off this is `topics_for_role`, so a branch that never turns the feature on
/// asks for exactly the topics it always did. With it on, a Free shop that
/// bought Rewards holds a stream after all: `loyalty` and nothing else
/// (`madar_plan::realtime_topics_with`).
pub fn topics_for(
    plan: madar_plan::Plan,
    addons: madar_plan::FeatureSet,
    role: &str,
    taps: bool,
) -> Vec<String> {
    madar_plan::realtime_topics_with(plan, addons, role, taps)
        .into_iter()
        .map(|t| t.as_str().to_string())
        .collect()
}

/// A localized alert the core decided to raise for an inbound event.
struct Alert {
    title: String,
    body: String,
    /// Stable per-(event-kind, entity) tag — the OS-notification id AND the dedup key.
    tag: String,
}

/// A rider said at the door that an order was not handed over.
const NOT_DELIVERED: &str = "delivery.not_delivered";

/// How long the customer is worth calling about it, in minutes.
const NOT_DELIVERED_IS_NEWS: i64 = 10;

/// Decide whether an event warrants an alert (ping + notification), and build its
/// localized title/body. Only NEW-work events alert — a fire/round/new-delivery/
/// ready, an order its rider could not hand over (somebody has to call); bumps,
/// settles, voids and plain updates refresh the board silently.
/// Pure + unit-tested. Returns `None` for non-alert events or undecodable data.
fn alert_for(event_type: &str, data: &str, locale: &str, tz: &str) -> Option<Alert> {
    let key = match event_type {
        "delivery.created" => "notif.new_delivery",
        NOT_DELIVERED => "notif.not_delivered",
        "ticket.fired" => "notif.new_ticket",
        "ticket.round_added" => "notif.new_round",
        "kitchen.fired" => "notif.new_kitchen",
        "kitchen.ticket_ready" | "ticket.ready" => "notif.ready",
        // A table got reserved / a booked party is due: the floor's new work.
        "booking.created" => "notif.new_booking",
        "booking.arriving" => "notif.booking_arriving",
        // Past their time and still on the way.
        "booking.late" => "notif.booking_late",
        _ => return None,
    };
    let v: serde_json::Value = serde_json::from_str(data).ok()?;
    let pick = |keys: &[&str]| -> Option<String> {
        keys.iter()
            .find_map(|k| v.get(k).and_then(|x| x.as_str()))
            .map(|s| s.to_string())
            .filter(|s| !s.is_empty())
    };
    let paid_table = opened_after_payment(event_type, &v);
    let voided = v.get("added_after_void").and_then(|x| x.as_bool()) == Some(true);
    let key = match &paid_table {
        Some(_) if voided => "notif.after_void",
        Some(_) => "notif.after_payment",
        None => key,
    };
    if event_type.starts_with("booking.") {
        // "Ahmed · 4 · 07:30 PM · T12" — who, how many, when (branch zone), where.
        let id = pick(&["id"]).unwrap_or_default();
        let guest = pick(&["guest_name"]);
        let party = v
            .get("party_size")
            .and_then(|x| x.as_i64())
            .map(|n| n.to_string());
        let when = pick(&["starts_at"]).and_then(|s| local_hhmm(&s, tz, locale));
        let tables = v
            .get("table_labels")
            .and_then(|x| x.as_array())
            .map(|a| {
                a.iter()
                    .filter_map(|x| x.as_str())
                    .collect::<Vec<_>>()
                    .join("+")
            })
            .filter(|s| !s.is_empty());
        let body = [guest, party, when, tables]
            .into_iter()
            .flatten()
            .collect::<Vec<_>>()
            .join(" · ");
        return Some(Alert {
            title: crate::i18n::tr(locale, key),
            body,
            tag: alert_tag(event_type, &id),
        });
    }
    if event_type == NOT_DELIVERED {
        // All a call needs: "D42 · Omar · 01001234567 · Ahmed said nobody
        // answered".
        let why = pick(&["door_reason"]);
        let rtl = crate::i18n::is_arabic(locale);
        let body = [
            pick(&["delivery_ref"]).map(|r| madar_delivery::carry::bag_number(&r)),
            // Bare, an Arabic name in an English line pulls the number after it
            // to its own left.
            pick(&["customer_name"]).map(|n| crate::display::typed(&n, rtl)),
            pick(&["customer_phone"]).map(|p| crate::customers::dialled(&p)),
            pick(&["rider_name"])
                .map(|rider| crate::riders::said_why(locale, &rider, why.as_deref())),
        ];
        return Some(Alert {
            title: crate::i18n::tr(locale, key),
            body: body.into_iter().flatten().collect::<Vec<_>>().join(" · "),
            tag: alert_tag(event_type, &pick(&["id"])?),
        });
    }
    let mut id = pick(&["id", "order_id", "open_ticket_id", "msg_id"]).unwrap_or_default();
    // A fire is one ROUND: tag it by the round, or a ticket's second round (from
    // any device) dedups against its first and never pings.
    if matches!(
        event_type,
        "ticket.fired" | "ticket.round_added" | "kitchen.fired"
    ) {
        if let Some(round) = origin_of(&v).round_key {
            id = round;
        } else if event_type == "ticket.round_added" {
            // An older server with no `origin`: the item count grows every round.
            let n = v
                .get("items")
                .and_then(|x| x.as_array())
                .map_or(0, |a| a.len());
            id = format!("{id}#{n}");
        }
    }
    // A ready kitchen ticket reads like its board card and its receipt
    // ("#T-10", "#244-6"), not its long reference.
    let short = (event_type == "kitchen.ticket_ready")
        .then(|| {
            let source = pick(&["source_type"]).unwrap_or_default();
            // A round fired offline has no reference yet: the id's tail, as
            // the kitchen board shows it, so the card and the alert agree.
            let r = crate::kds::display_ref(pick(&["kitchen_ref"]).as_deref(), &source).or_else(
                || pick(&["id"]).map(|id| id[id.len().saturating_sub(4)..].to_uppercase()),
            )?;
            Some(format!("#{r}"))
        })
        .flatten();
    let reff = short.or_else(|| {
        pick(&[
            "delivery_ref",
            "ticket_ref",
            "kitchen_ref",
            "order_ref",
            "ref",
        ])
    });
    let who = pick(&["customer_name", "table_label", "name"]);
    let body = [reff, paid_table, who]
        .into_iter()
        .flatten()
        .collect::<Vec<_>>()
        .join(" · ");
    Some(Alert {
        title: crate::i18n::tr(locale, key),
        body,
        tag: alert_tag(event_type, &id),
    })
}

/// The table a round's bill was paid at, when the round came too late for it
/// and opened this new one. The cashier has to know: that party may be leaving.
fn opened_after_payment(event_type: &str, v: &serde_json::Value) -> Option<String> {
    if event_type != "ticket.fired" {
        return None;
    }
    Some(v.get("added_after_payment")?.as_str()?.to_string()).filter(|s| !s.is_empty())
}

/// Who caused an event — the backend's `origin` block on `ticket.fired`,
/// `ticket.round_added` and `kitchen.fired`. Absent on every other event.
#[derive(Debug, Default, PartialEq)]
pub(crate) struct EventOrigin {
    pub device_id: Option<String>,
    pub round_key: Option<String>,
}

fn origin_of(v: &serde_json::Value) -> EventOrigin {
    let o = v.get("origin");
    let s = |k: &str| {
        o.and_then(|o| o.get(k))
            .and_then(|x| x.as_str())
            .map(str::to_string)
            .filter(|s| !s.is_empty())
    };
    EventOrigin {
        device_id: s("device_id"),
        round_key: s("round_idempotency_key"),
    }
}

/// `true` when this device produced the event. The server mints its own ticket
/// id, so the event's `id` is never one the firing device knows — it is the
/// device id the firing device put on the op that identifies the echo. That
/// id travels inside the queued op, so a round queued offline and synced hours
/// later is still recognised, and nothing has to be pre-registered before the
/// echo can arrive.
pub(crate) fn is_own_event(data: &str, own_device_id: &str) -> bool {
    if own_device_id.is_empty() {
        return false;
    }
    serde_json::from_str::<serde_json::Value>(data)
        .ok()
        .and_then(|v| origin_of(&v).device_id)
        .is_some_and(|d| d == own_device_id)
}

/// The tag an alert for `event_type` about `id` would carry.
pub(crate) fn alert_tag(event_type: &str, id: &str) -> String {
    format!("{event_type}:{id}")
}

/// What an event does to the alert memory, whether or not it alerts here:
/// tags to FORGET (the thing they announced was undone, so the next time it
/// happens is news again) and tags to REMEMBER without alerting (the same
/// news already told another way).
///
/// "Order ready" comes two ways for one moment: `kitchen.ticket_ready` (a
/// kitchen ticket, from the server or a kitchen's LAN announcement, both
/// `kitchen.ticket_ready:<kitchen ticket>`) and, when that was the bill's
/// last open line, `ticket.ready` (`ticket.ready:<open ticket>`, the tickets
/// topic). A device on both topics alerts on the first and the kitchen copy
/// covers the bill's tag, which the server publishes right after it on the
/// same stream; a device the server does not give the kitchen topic (its
/// person lacks `kitchen.display.read`) still hears `ticket.ready`.
///
/// Ready is not forever: an unbump reopens the kitchen ticket (and its bill),
/// and a new round reopens the bill, so the ready that follows alerts again.
/// The LAN and server copies of ONE ready still share a tag and alert once.
/// Nor is "not delivered": once an order's row no longer says it (taken back,
/// or it went out again), the next time is news.
fn alert_memory_effects(event_type: &str, data: &str) -> (Vec<String>, Vec<String>) {
    let mut forget = Vec::new();
    let mut remember = Vec::new();
    let Ok(v) = serde_json::from_str::<serde_json::Value>(data) else {
        return (forget, remember);
    };
    let s = |k: &str| {
        v.get(k)
            .and_then(|x| x.as_str())
            .filter(|x| !x.is_empty())
            .map(str::to_string)
    };
    // The bill a kitchen ticket belongs to: the server's view names it as its
    // source; a kitchen's LAN copy as `open_ticket_id` when it knows it.
    let bill = s("open_ticket_id").or_else(|| {
        (s("source_type").as_deref() == Some("open_ticket"))
            .then(|| s("source_id"))
            .flatten()
    });
    match event_type {
        "kitchen.ticket_ready" => {
            if let Some(ot) = bill {
                remember.push(alert_tag("ticket.ready", &ot));
            }
        }
        "kitchen.item_unbumped" => {
            // The server's payload is the kitchen ticket; a LAN tap names it.
            if let Some(kt) = s("kitchen_ticket_id").or_else(|| s("id")) {
                forget.push(alert_tag("kitchen.ticket_ready", &kt));
            }
            if let Some(ot) = bill {
                forget.push(alert_tag("ticket.ready", &ot));
            }
        }
        "ticket.fired" | "ticket.round_added" => {
            if let Some(ot) = s("id") {
                forget.push(alert_tag("ticket.ready", &ot));
            }
        }
        "delivery.updated" if s("door_outcome").as_deref() != Some("not_delivered") => {
            if let Some(id) = s("id") {
                forget.push(alert_tag(NOT_DELIVERED, &id));
            }
        }
        _ => {}
    }
    (forget, remember)
}

/// The 12-hour clock time of an RFC3339 instant in the branch zone, in
/// `locale` (`None` when unparsable).
fn local_hhmm(rfc3339: &str, tz: &str, locale: &str) -> Option<String> {
    let zone = crate::timefmt::zone_or_flag(
        Some(tz),
        "realtime.fallback_tz",
        "no branch timezone for an alert",
    );
    crate::timefmt::hhmm_in(zone, rfc3339, locale)
}

/// Per-role alert relevance: a device pings/notifies only for events that are
/// INCOMING work for its role, never the work it produces itself. A waiter FIRES
/// tickets (and the kitchen tickets behind them), so a fire is not "new work" to
/// them — only "ready" (food up → go serve) is. The kitchen COOKS, so only a new
/// kitchen ticket (`kitchen.fired`) is new work — not its own ready/bump stamps.
/// Teller / till RECEIVE delivery + tickets-to-settle + ready → everything alerts.
fn role_wants_alert(event_type: &str, role: &str) -> bool {
    match role {
        // The "go serve" signal is `kitchen.ticket_ready`: it carries the ticket
        // (its ref, its table) and an id the kitchen knows offline, so the LAN
        // copy a kitchen announces with no internet and the server's copy are
        // ONE alert (same tag). `ticket.ready` ({open_ticket_id} only, the
        // bill's last line) alerts too, for a person the server does not give
        // the kitchen topic; with both, the kitchen copy has already covered
        // its tag (`alert_memory_effects`), so one order pings once.
        // A waiter also hears the floor's bookings: a new reservation and a
        // party that is due are their work (walk over, greet, seat).
        "waiter" => {
            matches!(event_type, "kitchen.ticket_ready" | "ticket.ready")
                || event_type.starts_with("booking.")
        }
        "kitchen" => event_type == "kitchen.fired",
        // Teller / cashier / manager: incoming work to settle / handle — but NOT
        // `kitchen.fired`. That's the kitchen device's new-work signal; one waiter
        // fire emits BOTH `ticket.fired` (the open ticket) and `kitchen.fired` (the
        // kitchen copy), so alerting on both double-pinged the till for one order.
        // The till already gets `ticket.fired`; the kitchen copy is not its concern.
        // `ticket.ready` and `kitchen.ticket_ready` ping once together (above).
        _ => event_type != "kitchen.fired",
    }
}

/// The alert memory (see [AlertDedup]), owned by the core so it outlives a
/// stream restart.
pub(crate) type AlertMemory = Arc<std::sync::Mutex<AlertDedup>>;

/// Bounded recent-tag set so a re-delivered alert (LAN + cloud both carry it, or a
/// quick reconnect) fires only once. Bounded and FIFO.
pub(crate) struct AlertDedup {
    seen: std::collections::HashSet<String>,
    order: std::collections::VecDeque<String>,
}
impl AlertDedup {
    pub(crate) fn new() -> Self {
        Self {
            seen: std::collections::HashSet::new(),
            order: std::collections::VecDeque::new(),
        }
    }
    /// Forget `tag`: what it announced was undone, so it is news again.
    pub(crate) fn forget(&mut self, tag: &str) {
        if self.seen.remove(tag) {
            self.order.retain(|t| t != tag);
        }
    }
    /// `true` if `tag` was NOT seen before (→ raise the alert).
    pub(crate) fn insert(&mut self, tag: &str) -> bool {
        if self.seen.contains(tag) {
            return false;
        }
        self.seen.insert(tag.to_string());
        self.order.push_back(tag.to_string());
        if self.order.len() > 512 {
            if let Some(old) = self.order.pop_front() {
                self.seen.remove(&old);
            }
        }
        true
    }
}

/// Wraps the host's `EventListener` so every realtime event (cloud SSE OR LAN relay)
/// (1) reaches the host to refresh its board, AND (2) — for a NEW, alert-worthy event
/// — fires the host's `RealtimePlayer` (ping + notification + haptic). All the policy
/// (which events alert, dedup, localized text) is here in the core; the host's player
/// is pure platform primitive.
pub(crate) struct AlertingListener {
    inner: Arc<dyn EventListener>,
    player: Arc<dyn RealtimePlayer>,
    locale: Arc<RwLock<String>>,
    /// The signed-in role — gates which events are "incoming work" worth a ping.
    role: String,
    /// The branch's IANA zone, for times in alert bodies ("19:30").
    tz: String,
    dedup: AlertMemory,
    /// This device's stable id — events whose `origin` names it are its own
    /// work coming back, and never ping here.
    device_id: String,
    /// How far this device's clock is behind the server's, in seconds.
    skew: Arc<std::sync::atomic::AtomicI64>,
}

impl AlertingListener {
    /// A till that was off, asleep or cut off hears "not delivered" late, by the
    /// stream's replay or from its neighbours. The order's own row says what
    /// became of it since. (`updated_at` is when the server took the word.)
    fn is_old_news(&self, event: &RealtimeEvent) -> bool {
        if event.event_type != NOT_DELIVERED {
            return false;
        }
        let said = serde_json::from_str::<serde_json::Value>(&event.data)
            .ok()
            .and_then(|v| crate::time_compat::api_instant(v.get("updated_at")?.as_str()?));
        let skew = self.skew.load(std::sync::atomic::Ordering::Relaxed);
        let now = madar_time::OffsetDateTime::now_utc() + madar_time::Duration::seconds(skew);
        said.is_some_and(|at| now - at > madar_time::Duration::minutes(NOT_DELIVERED_IS_NEWS))
    }

    #[allow(clippy::too_many_arguments)] // each is one thing the host hands over
    pub(crate) fn new(
        inner: Arc<dyn EventListener>,
        player: Arc<dyn RealtimePlayer>,
        locale: Arc<RwLock<String>>,
        role: String,
        tz: String,
        dedup: AlertMemory,
        device_id: String,
        skew: Arc<std::sync::atomic::AtomicI64>,
    ) -> Self {
        Self {
            inner,
            player,
            locale,
            role,
            tz,
            dedup,
            device_id,
            skew,
        }
    }
}

impl EventListener for AlertingListener {
    fn on_event(&self, event: RealtimeEvent) {
        // 1. Always refresh the host's board (the list updates regardless of alerts).
        self.inner.on_event(event.clone());
        // What the event undoes or already told, for every role and every
        // origin (a device's own round still reopens its bill).
        let (forget, remember) = alert_memory_effects(&event.event_type, &event.data);
        if !(forget.is_empty() && remember.is_empty()) {
            if let Ok(mut d) = self.dedup.lock() {
                forget.iter().for_each(|t| d.forget(t));
                remember.iter().for_each(|t| {
                    d.insert(t);
                });
            }
        }
        // 2. Raise an alert ONLY for a NEW, alert-worthy event that is incoming work
        //    for THIS role (a waiter doesn't ping on the tickets it fires itself).
        if !role_wants_alert(&event.event_type, &self.role) {
            return;
        }
        // A teller both fires rounds and settles them, so the role alone would
        // ping the till at every round its own teller just sent. But that one
        // came too late for its bill is news to the till that sent it too.
        let too_late = serde_json::from_str::<serde_json::Value>(&event.data)
            .is_ok_and(|v| opened_after_payment(&event.event_type, &v).is_some());
        if (is_own_event(&event.data, &self.device_id) && !too_late) || self.is_old_news(&event) {
            return;
        }
        let locale = self.locale.read().map(|g| g.clone()).unwrap_or_default();
        if let Some(alert) = alert_for(&event.event_type, &event.data, &locale, &self.tz) {
            let fresh = self
                .dedup
                .lock()
                .map(|mut d| d.insert(&alert.tag))
                .unwrap_or(true);
            if fresh {
                self.player.play_ping();
                self.player
                    .post_notification(alert.title, alert.body, alert.tag);
                self.player.haptic();
            }
        }
    }
    fn on_connection_changed(&self, connected: bool) {
        self.inner.on_connection_changed(connected);
    }
}

/// A self-contained, cloneable handle to the streaming endpoint (the supervisor
/// task owns one; it can't hold the core). Built by `ApiClient::realtime_client`.
#[derive(Clone)]
pub struct RealtimeClient {
    base_url: String,
    http: reqwest::Client,
    bearer: Arc<RwLock<Option<String>>>,
}

impl RealtimeClient {
    pub(crate) fn new(
        base_url: String,
        http: reqwest::Client,
        bearer: Arc<RwLock<Option<String>>>,
    ) -> Self {
        Self {
            base_url,
            http,
            bearer,
        }
    }

    /// Open the live SSE response, attaching the current bearer, `Accept:
    /// text/event-stream`, and an optional `Last-Event-ID` resume header. A non-2xx
    /// status maps to a `CoreError` so the supervisor stops on 401 / backs off else.
    async fn open(
        &self,
        branch_id: &str,
        topics_csv: &str,
        last_event_id: Option<&str>,
    ) -> CoreResult<reqwest::Response> {
        let url = format!("{}/realtime/stream", self.base_url);
        let mut rb = self
            .http
            .request(reqwest::Method::GET, &url)
            .query(&[("branch_id", branch_id), ("topics", topics_csv)])
            .header(reqwest::header::ACCEPT, "text/event-stream");
        if let Some(tok) = self
            .bearer
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
        {
            rb = rb.bearer_auth(tok);
        }
        if let Some(id) = last_event_id {
            rb = rb.header("Last-Event-ID", id);
        }
        let resp = rb
            .send()
            .await
            .map_err(|e| crate::net::classify_reqwest(&e))?;
        let status = resp.status();
        if status.is_success() {
            Ok(resp)
        } else {
            let body = resp.text().await.unwrap_or_default();
            Err(crate::net::status_to_error(status.as_u16(), &body))
        }
    }
}

/// A live subscription's stop handle. Dropping it (or calling `stop`) aborts the
/// supervisor task; the host's listener simply stops receiving events. Held by the
/// core in a `Mutex<Option<StreamHandle>>`; replacing or clearing it tears down the
/// previous stream so there is never more than ONE connection per device.
pub(crate) struct StreamHandle {
    abort: tokio::task::AbortHandle,
    /// Set by the supervisor when it returns of its own accord (401/403). The
    /// handle then still SITS in the core's slot while nothing is running, so
    /// `start_realtime`'s idempotence guard has to be able to tell a live
    /// subscription from a spent one — otherwise one expired token silenced
    /// realtime for the rest of the session and every later re-subscribe was a
    /// no-op.
    finished: std::sync::Arc<std::sync::atomic::AtomicBool>,
    /// Ends the wait before the next connect.
    wake: std::sync::Arc<tokio::sync::Notify>,
}

impl StreamHandle {
    /// The server just answered something else: a stream waiting out its
    /// backoff connects now. Nothing to a stream that is up.
    pub(crate) fn wake(&self) {
        self.wake.notify_waiters();
    }

    pub(crate) fn stop(self) {
        self.abort.abort();
    }

    /// The supervisor has stopped for good: this handle holds nothing live.
    pub(crate) fn is_finished(&self) -> bool {
        self.finished.load(std::sync::atomic::Ordering::Relaxed)
    }
}

impl Drop for StreamHandle {
    fn drop(&mut self) {
        self.abort.abort();
    }
}

/// Where a cloud-only event goes AFTER the host heard it: onto the LAN, so a
/// peer with no internet hears it too. Online orders and bookings are minted
/// in the cloud — nothing on the LAN would otherwise carry them. Implemented
/// by `MadarCore` over its LAN relay; `None` when the device has none.
pub(crate) trait CloudRelay: Send + Sync {
    fn relay(&self, event_id: &str, event: &RealtimeEvent);
}

/// Topics that only ever originate in the cloud (see [`CloudRelay`]).
pub(crate) fn is_cloud_only(event_type: &str) -> bool {
    event_type.starts_with("delivery.") || event_type.starts_with("booking.")
}

/// Spawn the supervisor task for one subscription and return its stop handle. The
/// task reconnects forever (jittered backoff) until aborted or a 401 ends it.
pub(crate) fn spawn_supervisor(
    client: RealtimeClient,
    branch_id: String,
    topics: Vec<String>,
    listener: std::sync::Arc<dyn EventListener>,
    relay: Option<std::sync::Arc<dyn CloudRelay>>,
) -> StreamHandle {
    let topics_csv = topics.join(",");
    // Deterministic per-subscription jitter seed (no RNG dep): hash the branch.
    let seed = branch_id
        .bytes()
        .fold(0i64, |a, b| a.wrapping_mul(31).wrapping_add(b as i64));
    let finished = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let done = finished.clone();
    let wake = std::sync::Arc::new(tokio::sync::Notify::new());
    let woken = wake.clone();
    let handle = tokio::spawn(async move {
        run_supervisor(client, branch_id, topics_csv, listener, relay, seed, woken).await;
        // Only a 401/403 gets here; an abort never runs this line. Marking it
        // lets a later sign-in (or restored access) start a fresh supervisor.
        done.store(true, std::sync::atomic::Ordering::Relaxed);
    });
    StreamHandle {
        abort: handle.abort_handle(),
        finished,
        wake,
    }
}

/// The reconnect loop. Each pass: connect, drain frames to the listener until the
/// stream drops, flip to disconnected, then back off (unless a 401 stopped us).
async fn run_supervisor(
    client: RealtimeClient,
    branch_id: String,
    topics_csv: String,
    listener: std::sync::Arc<dyn EventListener>,
    relay: Option<std::sync::Arc<dyn CloudRelay>>,
    seed: i64,
    wake: std::sync::Arc<tokio::sync::Notify>,
) {
    let mut attempt: i64 = 0;
    let mut last_event_id: Option<String> = None;
    loop {
        match client
            .open(&branch_id, &topics_csv, last_event_id.as_deref())
            .await
        {
            Ok(resp) => {
                attempt = 0;
                listener.on_connection_changed(true);
                drain_stream(
                    resp,
                    listener.as_ref(),
                    relay.as_deref(),
                    &mut last_event_id,
                )
                .await;
                listener.on_connection_changed(false);
            }
            // The token is gone — stop. Do NOT touch the outbox's `auth_paused`;
            // a fresh login + re-subscribe revives the stream.
            Err(CoreError::Unauthenticated { .. }) => {
                listener.on_connection_changed(false);
                // TERMINAL: this task will never run again for this session. The
                // device silently stops receiving delivery/kitchen/ticket events
                // and nothing above the FFI is told why — the host just sees a
                // board that stopped updating. Always worth a report.
                crate::obs::capture_bg_warning(
                    "realtime.stream_stopped",
                    "sse supervisor stopped: 401 (token gone)",
                );
                return;
            }
            // A permanent authz failure (branch access revoked, no readable topics)
            // returns 403 on EVERY attempt — retrying forever just hammers the
            // endpoint with no UI signal. Stop; a re-subscribe (access restored +
            // app resume, or re-login) revives it, exactly like the 401 path.
            Err(CoreError::Forbidden { .. }) => {
                listener.on_connection_changed(false);
                // TERMINAL, same as the 401 above, but a misconfiguration rather
                // than an expiry: branch access revoked or no readable topics for
                // this role. This one usually means someone's permissions are
                // wrong, which is precisely the thing nobody can diagnose remotely.
                crate::obs::capture_bg_warning(
                    "realtime.stream_stopped",
                    "sse supervisor stopped: 403 (branch/topic access denied)",
                );
                return;
            }
            // Offline / 5xx / portal — back off and retry.
            Err(e) => {
                listener.on_connection_changed(false);
                // Being offline is NORMAL for a POS, so a failed connect is not by
                // itself news — reporting every attempt would drown the project in
                // noise from tills parked overnight. Only once the backoff has
                // saturated (attempt >= STREAM_ALERT_AFTER, ~10+ min of continuous
                // failure) does this stop looking like connectivity and start
                // looking like a broken endpoint. `obs`'s per-site cooldown keeps
                // even that to one report per window.
                if attempt >= STREAM_ALERT_AFTER {
                    crate::obs::capture_bg_error(
                        "realtime.reconnect_stuck",
                        format!("sse reconnect failing since attempt {attempt}: {e}"),
                    );
                }
            }
        }
        attempt += 1;
        let backoff = compute_stream_backoff_ms(attempt, seed);
        let _ = tokio::time::timeout(Duration::from_millis(backoff as u64), wake.notified()).await;
    }
}

/// Drive `bytes_stream()` through the SSE parser, dispatching each decoded event to
/// the listener and tracking the latest `id:` for resume. Returns when the stream
/// ends or errors (the supervisor reconnects).
async fn drain_stream(
    resp: reqwest::Response,
    listener: &dyn EventListener,
    relay: Option<&dyn CloudRelay>,
    last_event_id: &mut Option<String>,
) {
    let mut stream = resp.bytes_stream();
    let mut parser = SseParser::new();
    while let Some(chunk) = stream.next().await {
        let bytes = match chunk {
            Ok(b) => b,
            Err(_) => break, // read timeout / reset → reconnect
        };
        for frame in parser.push(&bytes) {
            // `resync` says the server could not replay our gap: the host
            // re-seeds every board (it is forwarded like any event), and the
            // cursor is RESET rather than kept. Our own cursor may belong to a
            // previous backend process lifetime — after a restart the bus
            // numbers from 1 again — and carrying it into the next connect
            // would have the server filter out every live event until the
            // branch published past the stale number: "online", receiving
            // nothing. The frame carries the cursor to adopt.
            let frame_id = frame.id.clone();
            advance_cursor(last_event_id, &frame);
            // A comment-only keepalive (`: ping`) yields no data → skip.
            if !frame.data.is_empty() {
                let event = RealtimeEvent {
                    event_type: frame.event_type,
                    data: frame.data,
                };
                listener.on_event(event.clone());
                // Cloud-only news reaches LAN-only peers through us.
                if let (Some(r), Some(id)) = (relay, frame_id.as_deref()) {
                    if is_cloud_only(&event.event_type) {
                        r.relay(id, &event);
                    }
                }
            }
        }
    }
}

/// Move the resume cursor for one frame. An ordinary frame advances it to its
/// `id:`; a `resync` RESETS it (see [`resync_cursor`]) instead of keeping ours.
fn advance_cursor(last_event_id: &mut Option<String>, frame: &SseFrame) {
    if frame.event_type == "resync" {
        *last_event_id = resync_cursor(frame.id.as_deref(), &frame.data);
    } else if let Some(id) = frame.id.as_deref() {
        *last_event_id = Some(id.to_string());
    }
}

/// The cursor to resume from after a `resync` frame: the server's own
/// `last_event_id` (the highest id it has issued) when the frame carries one,
/// else its `id:` line, else nothing at all — never the cursor we arrived with.
fn resync_cursor(frame_id: Option<&str>, data: &str) -> Option<String> {
    if let Ok(v) = serde_json::from_str::<serde_json::Value>(data) {
        if let Some(n) = v.get("last_event_id").and_then(|x| x.as_u64()) {
            return Some(n.to_string());
        }
    }
    frame_id.map(|s| s.to_string())
}

/// Consecutive failed reconnects before the SSE supervisor reports itself as
/// stuck. With the backoff below saturating at 30s, this is roughly ten minutes
/// of uninterrupted failure — long past a passing radio glitch or a nightly
/// close, and short enough to still be actionable.
const STREAM_ALERT_AFTER: i64 = 20;

/// Stream-reconnect backoff: BASE·2^(n-1) capped, + deterministic jitter. Kept
/// local (not reusing the outbox constants) so the two subsystems tune apart; the
/// shape mirrors `lib::compute_backoff_ms`.
fn compute_stream_backoff_ms(attempt: i64, seed: i64) -> i64 {
    const BASE: i64 = 1_000;
    const MAX: i64 = 30_000;
    let shift = (attempt.clamp(1, 30) - 1) as u32;
    let exp = BASE.saturating_mul(1i64.checked_shl(shift).unwrap_or(i64::MAX));
    let capped = exp.min(MAX);
    let jitter = (seed.wrapping_add(attempt).wrapping_mul(2_654_435_761)).rem_euclid(1000);
    (capped + jitter).min(MAX)
}

// ── SSE wire parser ───────────────────────────────────────────────────────────

/// One fully-parsed SSE event (after a blank-line dispatch).
#[derive(Debug, PartialEq, Eq)]
pub(crate) struct SseFrame {
    pub(crate) event_type: String,
    pub(crate) data: String,
    pub(crate) id: Option<String>,
}

/// A minimal, chunk-tolerant SSE parser (WHATWG event-stream subset we need). Feed
/// it arbitrary byte chunks (frames may split anywhere); it buffers the incomplete
/// tail and emits a frame per blank line. Handles `event:`/`data:`/`id:` fields,
/// `\n` and `\r\n` line endings, multi-`data:` joining, and `:`-comment keepalives.
/// Shared with the dashboard's generic streams (`crate::api_raw`).
pub(crate) struct SseParser {
    /// Raw bytes after the last newline — an incomplete line awaiting more chunks.
    /// Kept as BYTES (not a String) so a multi-byte UTF-8 char (e.g. Arabic) split
    /// across a chunk boundary isn't decoded prematurely into replacement chars.
    tail: Vec<u8>,
    /// Accumulated `data:` lines for the in-progress event (joined by `\n`).
    data: String,
    /// The in-progress event's `event:` field (defaults to "message").
    event_type: Option<String>,
    /// The in-progress event's `id:` field, if any.
    id: Option<String>,
    /// Whether any field line has been seen since the last dispatch (so a blank
    /// line between events doesn't emit an empty frame).
    saw_field: bool,
}

impl SseParser {
    pub(crate) fn new() -> Self {
        Self {
            tail: Vec::new(),
            data: String::new(),
            event_type: None,
            id: None,
            saw_field: false,
        }
    }

    /// Feed a chunk; return any events completed by it.
    pub(crate) fn push(&mut self, bytes: &[u8]) -> Vec<SseFrame> {
        self.tail.extend_from_slice(bytes);
        let mut out = Vec::new();
        // Process every COMPLETE line (terminated by '\n'); keep the remainder as
        // bytes. Decoding only whole lines means a multi-byte char is never split
        // mid-sequence (the split sits in `tail` until its rest arrives).
        while let Some(nl) = self.tail.iter().position(|&b| b == b'\n') {
            let line_bytes: Vec<u8> = self.tail.drain(..=nl).collect();
            let mut end = line_bytes.len() - 1; // drop '\n'
            if end > 0 && line_bytes[end - 1] == b'\r' {
                end -= 1; // drop a CRLF '\r'
            }
            // A complete line is whole UTF-8 (lossy is only a defensive fallback).
            let line = String::from_utf8_lossy(&line_bytes[..end]);
            if let Some(frame) = self.feed_line(&line) {
                out.push(frame);
            }
        }
        out
    }

    /// Apply one complete line. A blank line dispatches the buffered event.
    fn feed_line(&mut self, line: &str) -> Option<SseFrame> {
        if line.is_empty() {
            return self.dispatch();
        }
        if line.starts_with(':') {
            return None; // comment / keepalive
        }
        self.saw_field = true;
        let (field, value) = match line.split_once(':') {
            Some((f, v)) => (f, v.strip_prefix(' ').unwrap_or(v)),
            None => (line, ""), // field with no value
        };
        match field {
            "data" => {
                self.data.push_str(value);
                self.data.push('\n');
            }
            "event" => self.event_type = Some(value.to_string()),
            "id" => self.id = Some(value.to_string()),
            _ => {} // retry / unknown → ignore
        }
        None
    }

    /// Emit the buffered event (if any) and reset for the next one.
    fn dispatch(&mut self) -> Option<SseFrame> {
        if !self.saw_field {
            return None;
        }
        // A trailing '\n' was appended after the last data line — strip it.
        let mut data = std::mem::take(&mut self.data);
        if data.ends_with('\n') {
            data.pop();
        }
        let frame = SseFrame {
            event_type: self
                .event_type
                .take()
                .unwrap_or_else(|| "message".to_string()),
            data,
            id: self.id.clone(), // `id` is sticky across events per spec
        };
        self.saw_field = false;
        Some(frame)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use madar_time::ext::InstantExt;

    /// A `resync` means "your cursor is worthless" — most sharply after a
    /// backend restart, where our cursor belongs to the previous process
    /// lifetime and the bus has numbered from 1 again. Carrying it into the
    /// next connect makes the server filter out every live event: online,
    /// receiving nothing. We adopt the server's cursor instead.
    #[test]
    fn a_resync_resets_the_resume_cursor_instead_of_keeping_ours() {
        let mut cursor = Some("5000".to_string());
        let resync = SseFrame {
            event_type: "resync".into(),
            data: r#"{"reason":"restart","last_event_id":0}"#.into(),
            // `id:` is sticky in SSE, so the frame can still carry OUR old id.
            id: Some("5000".to_string()),
        };
        advance_cursor(&mut cursor, &resync);
        assert_eq!(
            cursor.as_deref(),
            Some("0"),
            "the server's cursor wins over the one we arrived with"
        );

        // An ordinary frame still advances normally.
        advance_cursor(
            &mut cursor,
            &SseFrame {
                event_type: "ticket.fired".into(),
                data: "{}".into(),
                id: Some("1".into()),
            },
        );
        assert_eq!(cursor.as_deref(), Some("1"));

        // An older server that sends no cursor at all: forget ours entirely and
        // reconnect clean rather than resume from a number it may not know.
        let mut old = Some("5000".to_string());
        advance_cursor(
            &mut old,
            &SseFrame {
                event_type: "resync".into(),
                data: r#"{"reason":"gap"}"#.into(),
                id: None,
            },
        );
        assert_eq!(old, None, "no cursor offered → start fresh, never stale");
    }

    fn frames(chunks: &[&str]) -> Vec<SseFrame> {
        let mut p = SseParser::new();
        let mut out = Vec::new();
        for c in chunks {
            out.extend(p.push(c.as_bytes()));
        }
        out
    }

    #[test]
    fn parses_a_simple_event() {
        let f = frames(&["event: ticket.fired\ndata: {\"id\":\"1\"}\n\n"]);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].event_type, "ticket.fired");
        assert_eq!(f[0].data, "{\"id\":\"1\"}");
        assert_eq!(f[0].id, None);
    }

    #[test]
    fn default_event_type_is_message() {
        let f = frames(&["data: hi\n\n"]);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].event_type, "message");
        assert_eq!(f[0].data, "hi");
    }

    #[test]
    fn tracks_id_and_keeps_it_sticky() {
        let f = frames(&["id: 42\nevent: a\ndata: x\n\n", "event: b\ndata: y\n\n"]);
        assert_eq!(f.len(), 2);
        assert_eq!(f[0].id.as_deref(), Some("42"));
        // `id` persists as the last-seen event id even though the 2nd event omits it.
        assert_eq!(f[1].id.as_deref(), Some("42"));
    }

    #[test]
    fn joins_multiple_data_lines() {
        let f = frames(&["data: line1\ndata: line2\n\n"]);
        assert_eq!(f[0].data, "line1\nline2");
    }

    #[test]
    fn handles_multibyte_utf8_split_across_chunks() {
        // "نقدي" (cash) — each Arabic letter is 2 bytes. Cut a chunk INSIDE the first
        // letter (between its two bytes); the parser must buffer the partial byte and
        // decode the whole letter once its rest arrives, not emit a replacement char.
        let full = "data: نقدي\n\n".as_bytes().to_vec();
        let cut = 7; // "data: " (6 bytes) + the first byte of ن
        let mut p = SseParser::new();
        let mut out = Vec::new();
        out.extend(p.push(&full[..cut]));
        out.extend(p.push(&full[cut..]));
        assert_eq!(out.len(), 1);
        assert_eq!(
            out[0].data, "نقدي",
            "Arabic survives a mid-character chunk split"
        );
    }

    #[test]
    fn ignores_comment_keepalives() {
        // A `: ping` comment between events must not emit an empty frame.
        let f = frames(&[": ping\n\n", "data: real\n\n"]);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].data, "real");
    }

    #[test]
    fn handles_chunks_split_mid_line() {
        // The same event delivered in awkward byte splits parses identically.
        let f = frames(&[
            "eve",
            "nt: kitchen",
            ".item_bumped\nda",
            "ta: {\"x\":1}",
            "\n\n",
        ]);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].event_type, "kitchen.item_bumped");
        assert_eq!(f[0].data, "{\"x\":1}");
    }

    #[test]
    fn handles_crlf_line_endings() {
        let f = frames(&["event: a\r\ndata: b\r\n\r\n"]);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].event_type, "a");
        assert_eq!(f[0].data, "b");
    }

    #[test]
    fn field_with_no_value() {
        // `data` with no colon is a valid empty-value field per spec.
        let f = frames(&["data\n\n"]);
        assert_eq!(f.len(), 1);
        assert_eq!(f[0].data, "");
    }

    #[test]
    fn booking_events_alert_with_who_when_where() {
        // 16:30Z is 19:30 in Cairo (summer time) — the body speaks branch time.
        let a = alert_for(
            "booking.created",
            r#"{"id":"b1","guest_name":"Ahmed","party_size":4,"starts_at":"2026-09-10T16:30:00Z","table_labels":["T12"]}"#,
            "en",
            "Africa/Cairo",
        )
        .unwrap();
        assert_eq!(a.tag, "booking.created:b1");
        assert_eq!(a.body, "Ahmed · 4 · 07:30 PM · T12");
        assert!(alert_for(
            "booking.arriving",
            r#"{"id":"b1","guest_name":"A"}"#,
            "ar",
            "Africa/Cairo"
        )
        .is_some());
        // A plain change (edit / cancel / seated) refreshes the board silently.
        assert!(alert_for("booking.changed", r#"{"id":"b1"}"#, "en", "Africa/Cairo").is_none());
        let a = alert_for(
            "booking.late",
            r#"{"id":"b1","guest_name":"A"}"#,
            "en",
            "Africa/Cairo",
        );
        assert_eq!(a.unwrap().tag, "booking.late:b1");
        // Waiters hear bookings; the kitchen never does.
        assert!(role_wants_alert("booking.created", "waiter"));
        assert!(role_wants_alert("booking.arriving", "teller"));
        assert!(!role_wants_alert("booking.created", "kitchen"));
        // Cloud-only topics are what the LAN rebroadcast carries.
        assert!(is_cloud_only("booking.created") && is_cloud_only("delivery.created"));
        assert!(!is_cloud_only("ticket.fired") && !is_cloud_only("kitchen.fired"));
    }

    #[test]
    fn backoff_grows_and_caps() {
        assert!(compute_stream_backoff_ms(1, 7) >= 1_000);
        assert!(compute_stream_backoff_ms(1, 7) < 2_100);
        assert_eq!(compute_stream_backoff_ms(30, 7), 30_000);
        // Monotonic-ish growth across early attempts (ignoring jitter band).
        assert!(compute_stream_backoff_ms(5, 7) > compute_stream_backoff_ms(2, 7));
    }

    #[test]
    fn topics_are_role_scoped() {
        // A KDS stays kitchen-only — it has no floor surface.
        use madar_plan::Plan::{Free, Paid};
        assert_eq!(topics_for_role(Paid, "kitchen"), ["kitchen", "sync"]);
        // Anyone who works the floor also gets `floor` (table state, held
        // orders, and dashboard layout edits), so canvases never go stale.
        assert_eq!(
            topics_for_role(Paid, "waiter"),
            ["tickets", "kitchen", "floor", "bookings", "sync"]
        );
        // teller / unknown → the full operating set.
        for topic in [
            "delivery", "kitchen", "tickets", "orders", "floor", "bookings", "tills", "sync",
        ] {
            assert!(
                topics_for_role(Paid, "teller").contains(&topic.to_string()),
                "teller must subscribe to {topic}"
            );
        }
        // Free holds no stream, whatever the role.
        for role in ["kitchen", "waiter", "teller", ""] {
            assert!(topics_for_role(Free, role).is_empty(), "{role}");
        }
    }

    #[test]
    fn only_new_work_events_alert() {
        // Alert-worthy → Some, with the entity ref in the body + a dedup tag.
        let a = alert_for(
            "delivery.created",
            r#"{"id":"o1","delivery_ref":"D-9","customer_name":"Sam"}"#,
            "en",
            "Africa/Cairo",
        )
        .unwrap();
        assert_eq!(a.tag, "delivery.created:o1");
        assert!(a.body.contains("D-9") && a.body.contains("Sam"));
        assert!(alert_for(
            "ticket.fired",
            r#"{"id":"t1","ticket_ref":"T-3"}"#,
            "en",
            "Africa/Cairo"
        )
        .is_some());
        assert!(alert_for("kitchen.fired", r#"{"id":"k1"}"#, "en", "Africa/Cairo").is_some());
        // Silent events → None.
        assert!(alert_for(
            "kitchen.item_bumped",
            r#"{"id":"k1"}"#,
            "en",
            "Africa/Cairo"
        )
        .is_none());
        assert!(alert_for("ticket.settled", r#"{"id":"t1"}"#, "en", "Africa/Cairo").is_none());
        assert!(alert_for("delivery.updated", r#"{"id":"o1"}"#, "en", "Africa/Cairo").is_none());
    }

    #[test]
    fn role_gates_alerts_to_incoming_work() {
        // Teller / till receives incoming work → those alert-worthy events ping…
        assert!(role_wants_alert("ticket.fired", "teller"));
        assert!(role_wants_alert("delivery.created", "teller"));
        assert!(role_wants_alert("kitchen.ticket_ready", "teller"));
        // Also ticket.ready, for a teller without the kitchen topic; with it,
        // the kitchen copy covers it (a_ready_order_pings_once_on_both_topics).
        assert!(role_wants_alert("ticket.ready", "teller"));
        // …but NOT the kitchen copy of a fire — one waiter fire emits both
        // ticket.fired AND kitchen.fired, and the till must ping only once.
        assert!(!role_wants_alert("kitchen.fired", "teller"));
        // A waiter FIRES tickets → no self-ping on fire/round; only "ready" (serve).
        assert!(!role_wants_alert("ticket.fired", "waiter"));
        assert!(!role_wants_alert("ticket.round_added", "waiter"));
        assert!(!role_wants_alert("kitchen.fired", "waiter"));
        // "Go serve": kitchen.ticket_ready (it also comes over the LAN), and
        // ticket.ready for a waiter the server gives no kitchen topic.
        assert!(role_wants_alert("kitchen.ticket_ready", "waiter"));
        assert!(role_wants_alert("ticket.ready", "waiter"));
        // The kitchen COOKS → only a new kitchen ticket; not its own ready stamps.
        assert!(role_wants_alert("kitchen.fired", "kitchen"));
        assert!(!role_wants_alert("kitchen.ticket_ready", "kitchen"));
    }

    #[test]
    fn a_ready_kitchen_ticket_reads_like_its_card_and_dedups_lan_with_the_server() {
        // The server's kitchen.ticket_ready (a KitchenTicketView) and a kitchen's
        // LAN announcement of the same round share the kitchen ticket id.
        let server = serde_json::json!({
            "id": "4f42d7bf-9470-5cea-9908-dbb59b1139e7", "branch_id": "b1",
            "source_type": "open_ticket", "source_id": "s1", "table_label": "T4",
            "kitchen_ref": "T-TESTBR-261011-0010", "status": "ready", "items": [],
        })
        .to_string();
        let a = alert_for("kitchen.ticket_ready", &server, "en", "Africa/Cairo").unwrap();
        assert_eq!(a.title, "Order ready");
        assert_eq!(a.body, "#T-10 · T4");
        // Offline: no reference yet; the id's tail, as the kitchen board shows it.
        let lan = serde_json::json!({
            "id": "4f42d7bf-9470-5cea-9908-dbb59b1139e7", "kitchen_ref": null,
            "table_label": null, "source_type": "open_ticket", "status": "ready",
            "items": [], "origin": { "device_id": "kitchen-1" },
        })
        .to_string();
        let b = alert_for("kitchen.ticket_ready", &lan, "en", "Africa/Cairo").unwrap();
        assert_eq!(b.body, "#39E7");
        assert_eq!(
            a.tag, b.tag,
            "the LAN copy and the server's copy are one alert"
        );
        // A till sale reads like its receipt.
        let sale = serde_json::json!({ "id": "k2", "source_type": "order", "kitchen_ref": "TEST2-260915-244-0006" }).to_string();
        assert_eq!(
            alert_for("kitchen.ticket_ready", &sale, "en", "Africa/Cairo")
                .unwrap()
                .body,
            "#244-6"
        );
    }

    #[test]
    fn dedup_alerts_once_per_tag() {
        let mut d = AlertDedup::new();
        assert!(d.insert("delivery.created:o1"), "first → fresh");
        assert!(
            !d.insert("delivery.created:o1"),
            "repeat (LAN+cloud) → suppressed"
        );
        assert!(
            d.insert("delivery.created:o2"),
            "a different order still alerts"
        );
    }

    // ── Own-echo suppression, against the payloads the backend actually sends ──

    /// `ticket.round_added` as `publish_fired` serialises it: the OpenTicketView
    /// (server-minted `id`) with `origin` added alongside.
    fn round_added(ticket: &str, device: Option<&str>, round: &str, items: usize) -> String {
        let items: Vec<_> = (0..items)
            .map(|i| serde_json::json!({ "id": format!("line-{i}"), "name": "Tea", "quantity": 1 }))
            .collect();
        serde_json::json!({
            "id": ticket, "branch_id": "b1", "table_id": null, "ticket_ref": "T-MAIN-260912-0007",
            "status": "open", "opened_by": "u1", "opened_by_name": "Mona", "customer_name": null,
            "notes": null, "guest_count": 2, "subtotal": 4500, "order_id": null, "booking_id": null,
            "opened_at": "2026-09-12T10:00:00Z", "seated_at": null, "ready_at": null,
            "settled_at": null, "items": items,
            "origin": { "device_id": device, "ticket_idempotency_key": null,
                        "round_idempotency_key": round }
        })
        .to_string()
    }

    #[derive(Default)]
    struct Rec(std::sync::Mutex<Vec<String>>);
    impl EventListener for Rec {
        fn on_event(&self, e: RealtimeEvent) {
            self.0
                .lock()
                .unwrap()
                .push(format!("board:{}", e.event_type));
        }
        fn on_connection_changed(&self, _: bool) {}
    }
    impl RealtimePlayer for Rec {
        fn play_ping(&self) {
            self.0.lock().unwrap().push("ping".into());
        }
        fn post_notification(&self, _: String, _: String, tag: String) {
            self.0.lock().unwrap().push(format!("notify:{tag}"));
        }
        fn haptic(&self) {}
    }

    /// A 401/403 STOPS the supervisor for good — that is deliberate. What was
    /// not deliberate is that its spent handle stayed in the core's slot, so
    /// `start_realtime`'s idempotence guard answered "already running" forever
    /// after: the device kept a green "online" and never saw another realtime
    /// event, however many times the person signed back in.
    #[tokio::test]
    async fn a_403_does_not_silence_realtime_for_the_rest_of_the_session() {
        use std::sync::atomic::{AtomicBool, Ordering};

        let denied = Arc::new(AtomicBool::new(true));
        let d = denied.clone();
        let stub = crate::testkit::Stub::start(move |req| {
            if !req.path.starts_with("/realtime/stream") {
                return None;
            }
            Some(if d.load(Ordering::SeqCst) {
                crate::testkit::StubResponse::text(403, r#"{"error":"no topics"}"#)
            } else {
                // A 200 that ends at once: the supervisor treats it as a
                // connection that dropped and backs off — enough to prove it is
                // running again.
                crate::testkit::StubResponse::text(200, "")
            })
        })
        .await;
        let core = crate::testkit::offline_core(&stub.base, "").await;

        core.start_realtime(Box::new(Rec::default()), Box::new(Rec::default()))
            .await
            .unwrap();
        // Wait for the 403 to stop the supervisor.
        for _ in 0..100 {
            if !stub.requests("/realtime/stream").is_empty() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        let after_denial = stub.requests("/realtime/stream").len();
        assert!(after_denial >= 1, "the first attempt was made");

        // Access is restored and the person re-subscribes.
        denied.store(false, Ordering::SeqCst);
        core.start_realtime(Box::new(Rec::default()), Box::new(Rec::default()))
            .await
            .unwrap();
        let mut reconnected = false;
        for _ in 0..150 {
            if stub.requests("/realtime/stream").len() > after_denial {
                reconnected = true;
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        assert!(
            reconnected,
            "a re-subscribe after a 403 must actually open the stream again; \
             it was a no-op while the spent handle sat in the slot"
        );
    }

    /// T10: "Online · no live updates" after Sync. The stream sat out its wait
    /// (up to 30 s a time) though the server had just answered the till.
    #[tokio::test]
    async fn the_stream_connects_as_soon_as_the_server_answers() {
        use std::time::Duration;
        let stub = crate::testkit::Stub::start(|req| {
            req.path
                .starts_with("/realtime/stream")
                .then(|| crate::testkit::StubResponse::text(503, ""))
        })
        .await;
        let core = crate::testkit::offline_core(&stub.base, "").await;
        core.start_realtime(Box::new(Rec::default()), Box::new(Rec::default()))
            .await
            .unwrap();
        let streams = || stub.requests("/realtime/stream").len();
        // The third refusal: over four seconds to the next try.
        for _ in 0..400 {
            if streams() == 3 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(streams(), 3);
        tokio::time::sleep(Duration::from_millis(200)).await;
        core.set_online(true);
        for _ in 0..50 {
            if streams() > 3 {
                return;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        panic!("online, and the stream still waits");
    }

    /// A till signed in longer than its token lives: the stream's reconnect is
    /// refused and the stream stops. The PIN on the "sign in again" sheet opens
    /// it again; the host, which still holds its session, asks for nothing.
    #[tokio::test]
    async fn signing_in_again_reopens_a_stream_the_server_ended() {
        use crate::testkit::{self, StubResponse};
        use std::sync::atomic::{AtomicBool, Ordering};

        let lapsed = Arc::new(AtomicBool::new(true));
        let l = lapsed.clone();
        let stub = testkit::Stub::start(move |req| {
            let lapsed = l.load(Ordering::SeqCst);
            if req.path.starts_with("/realtime/stream") {
                return Some(if lapsed {
                    StubResponse::json(
                        401,
                        serde_json::json!({"error": "Your session has ended.", "code": "SESSION_REVOKED"}),
                    )
                } else {
                    StubResponse::text(200, "")
                });
            }
            (req.path.starts_with("/auth/login") && !lapsed).then(|| {
                StubResponse::json(
                    200,
                    serde_json::json!({
                        "token": "fresh", "currency_code": "EGP", "tax_rate": 0.14,
                        "tax_policy": {"tax_rate": 0.14, "tax_inclusive": true,
                            "service_charge_rate": 0.0, "service_charge_taxable": false},
                        "user": {"id": testkit::TELLER, "name": "Sara", "role": "teller",
                            "is_active": true, "org_id": testkit::ORG, "branch_id": testkit::BRANCH}
                    }),
                )
                .on_auth()
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        core.start_realtime(Box::new(Rec::default()), Box::new(Rec::default()))
            .await
            .unwrap();
        let streams = || stub.requests("/realtime/stream").len();
        for _ in 0..150 {
            if core
                .realtime
                .lock()
                .unwrap()
                .as_ref()
                .is_some_and(|h| h.is_finished())
            {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        assert_eq!(streams(), 1, "refused once, then stopped for good");

        lapsed.store(false, Ordering::SeqCst);
        core.login(crate::session::LoginRequest {
            mode: crate::session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some(testkit::BRANCH.into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .expect("the PIN is right");
        for _ in 0..150 {
            if streams() > 1 {
                return;
            }
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        panic!("signed in again, and the live stream was never opened again");
    }

    fn till(device: &str) -> (AlertingListener, Arc<Rec>, Arc<Rec>) {
        device_as("teller", device)
    }

    fn device_as(role: &str, device: &str) -> (AlertingListener, Arc<Rec>, Arc<Rec>) {
        let board = Arc::new(Rec::default());
        let player = Arc::new(Rec::default());
        let l = AlertingListener::new(
            board.clone(),
            player.clone(),
            Arc::new(RwLock::new("en".into())),
            role.into(),
            "Africa/Cairo".into(),
            Arc::new(std::sync::Mutex::new(AlertDedup::new())),
            device.into(),
            Arc::default(),
        );
        (l, board, player)
    }

    fn pings(p: &Rec) -> usize {
        p.0.lock().unwrap().iter().filter(|x| *x == "ping").count()
    }

    fn ev(event_type: &str, data: serde_json::Value) -> RealtimeEvent {
        RealtimeEvent {
            event_type: event_type.into(),
            data: data.to_string(),
        }
    }

    /// The server's kitchen ticket `kt` of bill `ot` (a KitchenTicketView).
    fn kitchen_ticket(kt: &str, ot: &str) -> serde_json::Value {
        serde_json::json!({ "id": kt, "source_type": "open_ticket", "source_id": ot, "table_label": "T4", "items": [] })
    }

    /// One bump that finishes the bill, as the server publishes it on one
    /// stream: the kitchen ticket's ready, then the bill's. One ping, for a
    /// waiter and for a till, and the kitchen's LAN copy changes nothing.
    #[test]
    fn a_ready_order_pings_once_on_both_topics() {
        for role in ["waiter", "teller"] {
            let (l, _, player) = device_as(role, "dev-W");
            // The kitchen's LAN announcement first (no bill id: fired offline).
            l.on_event(ev(
                "kitchen.ticket_ready",
                serde_json::json!({ "id": "kt1", "source_type": "open_ticket", "items": [] }),
            ));
            l.on_event(ev("kitchen.ticket_ready", kitchen_ticket("kt1", "ot1")));
            l.on_event(ev(
                "ticket.ready",
                serde_json::json!({ "open_ticket_id": "ot1" }),
            ));
            assert_eq!(pings(&player), 1, "{role}: one order ready, one ping");
        }
    }

    /// A person the server does not give the kitchen topic hears only the
    /// bill's `ticket.ready`: that still pings, once per time the bill is ready.
    #[test]
    fn without_the_kitchen_topic_the_bill_ready_still_pings() {
        let (l, _, player) = device_as("waiter", "dev-W");
        l.on_event(ev(
            "ticket.ready",
            serde_json::json!({ "open_ticket_id": "ot1" }),
        ));
        assert_eq!(pings(&player), 1);
        l.on_event(ev(
            "ticket.ready",
            serde_json::json!({ "open_ticket_id": "ot1" }),
        ));
        assert_eq!(pings(&player), 1, "a re-delivery pings once");
        // A second round reopens the bill; its ready is news again.
        l.on_event(ev(
            "ticket.round_added",
            serde_json::json!({ "id": "ot1", "items": [] }),
        ));
        l.on_event(ev(
            "ticket.ready",
            serde_json::json!({ "open_ticket_id": "ot1" }),
        ));
        assert_eq!(pings(&player), 2, "round 2 ready pings");
    }

    /// Ready, reopened (unbumped), ready again: the second ready pings, by the
    /// server's unbump (the kitchen ticket) or a kitchen's LAN tap (which
    /// names it), and each ready's LAN + server copies still ping once.
    #[test]
    fn a_reopened_ticket_pings_again_when_ready_again() {
        let lan_ready = || {
            ev(
                "kitchen.ticket_ready",
                serde_json::json!({ "id": "kt1", "open_ticket_id": "ot1", "items": [] }),
            )
        };
        let server_ready = || ev("kitchen.ticket_ready", kitchen_ticket("kt1", "ot1"));
        let bill_ready = || {
            ev(
                "ticket.ready",
                serde_json::json!({ "open_ticket_id": "ot1" }),
            )
        };
        let (l, _, player) = device_as("waiter", "dev-W");
        l.on_event(lan_ready());
        l.on_event(server_ready());
        l.on_event(bill_ready());
        assert_eq!(pings(&player), 1);
        // The kitchen's LAN unbump names the kitchen ticket and the bill.
        l.on_event(ev("kitchen.item_unbumped", serde_json::json!({ "item_id": "line-1", "kitchen_ticket_id": "kt1", "open_ticket_id": "ot1" })));
        l.on_event(ev("kitchen.item_unbumped", kitchen_ticket("kt1", "ot1")));
        l.on_event(lan_ready());
        l.on_event(server_ready());
        l.on_event(bill_ready());
        assert_eq!(
            pings(&player),
            2,
            "ready again after a reopen pings once more"
        );
        // Only the server's unbump (no LAN): still news again.
        l.on_event(ev("kitchen.item_unbumped", kitchen_ticket("kt1", "ot1")));
        l.on_event(server_ready());
        l.on_event(bill_ready());
        assert_eq!(pings(&player), 3);
        // A till sale's kitchen ticket (no bill) reopens by its own id too.
        l.on_event(ev("kitchen.ticket_ready", serde_json::json!({ "id": "kt9", "source_type": "order", "source_id": "o9", "items": [] })));
        l.on_event(ev("kitchen.item_unbumped", serde_json::json!({ "id": "kt9", "source_type": "order", "source_id": "o9", "items": [] })));
        l.on_event(ev("kitchen.ticket_ready", serde_json::json!({ "id": "kt9", "source_type": "order", "source_id": "o9", "items": [] })));
        assert_eq!(pings(&player), 5);
    }

    /// Nobody opened the door: the cashier has a call to make, and the alert
    /// holds the number. Once however often it is told, and again when the
    /// order fails on a later trip.
    #[test]
    fn an_order_that_could_not_be_handed_over_rings_once() {
        let order = |outcome: Option<&str>, why: Option<&str>| {
            serde_json::json!({
                "id": "o1", "status": "out_for_delivery", "delivery_ref": "D-OCT-261224-0042",
                "customer_name": "Omar", "customer_phone": "201001234567",
                "rider_name": "Ahmed", "door_outcome": outcome, "door_reason": why,
            })
        };
        let failed = |why| ev(NOT_DELIVERED, order(Some("not_delivered"), why));
        let worded = |locale: &str, why| {
            let a = alert_for(NOT_DELIVERED, &failed(why).data, locale, "Africa/Cairo").unwrap();
            (a.title, a.body)
        };
        assert_eq!(
            worded("en", Some("no_answer")),
            (
                "Not delivered. Call the customer".into(),
                "D42 · Omar · 01001234567 · Ahmed said nobody answered".into()
            )
        );
        assert_eq!(
            worded("ar", Some("refused")),
            (
                "لم يتم التسليم. اتصل بالعميل".into(),
                "D42 · \u{2068}Omar\u{2069} · 01001234567 · قال \u{2068}Ahmed\u{2069}: رفض العميل الاستلام"
                    .into()
            )
        );

        let (l, board, player) = till("dev-A");
        let said = |outcome| ev("delivery.updated", order(outcome, None));
        l.on_event(said(Some("not_delivered")));
        l.on_event(failed(Some("no_answer")));
        l.on_event(failed(Some("no_answer")));
        l.on_event(said(Some("not_delivered")));
        l.on_event(failed(Some("refused")));
        assert_eq!(pings(&player), 1, "told again, or with a better reason");
        assert_eq!(
            board.0.lock().unwrap().len(),
            5,
            "the strip re-reads each time"
        );
        // It went out again and its row says nothing of a door.
        l.on_event(said(None));
        l.on_event(failed(Some("no_answer")));
        assert_eq!(pings(&player), 2);

        for role in ["waiter", "kitchen"] {
            let (l, _, player) = device_as(role, "dev-W");
            l.on_event(failed(None));
            assert_eq!(pings(&player), 0, "{role}: not theirs to call about");
        }
        assert!(
            is_cloud_only(NOT_DELIVERED),
            "a till with no internet hears it"
        );
        // A till that was cut off hears it with the internet, or the next
        // morning from its neighbours. The board is drawn anew; nobody is rung.
        for (minutes, rings) in [(70, 0), (14 * 60, 0), (1, 1)] {
            let (l, board, player) = till("dev-A");
            let at = madar_time::OffsetDateTime::now_utc() - madar_time::Duration::minutes(minutes);
            let mut order = order(Some("not_delivered"), Some("no_answer"));
            order["updated_at"] = serde_json::json!(at.rfc3339());
            l.on_event(ev(NOT_DELIVERED, order));
            assert_eq!(pings(&player), rings, "{minutes} minutes ago");
            assert_eq!(board.0.lock().unwrap().len(), 1);
        }
        assert_eq!(
            crate::changes::tables_for_event(NOT_DELIVERED),
            [crate::changes::DELIVERY]
        );
    }

    #[test]
    fn forgetting_a_tag_keeps_the_memory_consistent() {
        let mut d = AlertDedup::new();
        assert!(d.insert("a"));
        d.forget("a");
        d.forget("never-seen");
        assert!(d.insert("a"), "news again");
        assert!(!d.insert("a"));
        assert_eq!(
            d.order.iter().filter(|t| *t == "a").count(),
            1,
            "no stale FIFO entry left to evict the new one"
        );
    }

    /// The till that fired a round hears it back: the board updates, nothing pings.
    /// The event carries the SERVER's ticket id — nothing the till minted — so
    /// only the origin can tell them apart.
    #[test]
    fn a_device_does_not_ping_at_its_own_round() {
        let (l, board, player) = till("dev-A");
        let ev = |d| RealtimeEvent {
            event_type: "ticket.fired".into(),
            data: d,
        };
        l.on_event(ev(round_added("srv-ticket-1", Some("dev-A"), "round-1", 1)));
        assert_eq!(pings(&player), 0, "own fire must not ping");
        assert_eq!(
            board.0.lock().unwrap().len(),
            1,
            "but the board still refreshes"
        );

        // The SAME event on another till pings there.
        let (other, _, other_player) = till("dev-B");
        other.on_event(ev(round_added("srv-ticket-1", Some("dev-A"), "round-1", 1)));
        assert_eq!(pings(&other_player), 1, "another device still alerts");
    }

    /// Per round, not per ticket: this till's round 2 is muted, but round 3 of
    /// the SAME ticket fired by another device still pings here — and round 2
    /// delivered twice (LAN + cloud) pings the other till only once.
    #[test]
    fn own_round_mutes_only_that_round() {
        let (l, _, player) = till("dev-A");
        let ev = |d| RealtimeEvent {
            event_type: "ticket.round_added".into(),
            data: d,
        };
        l.on_event(ev(round_added("srv-t", Some("dev-A"), "round-2", 2)));
        assert_eq!(pings(&player), 0);
        l.on_event(ev(round_added("srv-t", Some("dev-B"), "round-3", 3)));
        assert_eq!(
            pings(&player),
            1,
            "another device's later round on the same ticket pings"
        );
        l.on_event(ev(round_added("srv-t", Some("dev-B"), "round-4", 4)));
        assert_eq!(pings(&player), 2, "and so does the one after it");
        l.on_event(ev(round_added("srv-t", Some("dev-B"), "round-4", 4)));
        assert_eq!(pings(&player), 2, "a re-delivered round pings once");
    }

    /// A round whose bill was paid before it arrived opens a new bill: every
    /// till is told at which table, the one that sent it too. The next round of
    /// that bill is an ordinary round.
    #[test]
    fn a_bill_added_after_payment_is_told_on_every_till() {
        let late = r#"{"id":"b2","ticket_ref":"T-9","added_after_payment":"T7",
            "origin":{"device_id":"dev-A","round_idempotency_key":"r9"}}"#;
        let a = alert_for("ticket.fired", late, "en", "Africa/Cairo").unwrap();
        assert_eq!(a.title, "Added after payment. A new bill is open");
        assert_eq!(a.body, "T-9 · T7");
        for device in ["dev-A", "dev-B"] {
            let (l, _, player) = till(device);
            l.on_event(RealtimeEvent {
                event_type: "ticket.fired".into(),
                data: late.into(),
            });
            assert_eq!(pings(&player), 1, "{device}");
        }
        let voided = late.replacen('{', r#"{"added_after_void":true,"#, 1);
        let a = alert_for("ticket.fired", &voided, "en", "Africa/Cairo").unwrap();
        assert_eq!(
            a.title,
            "Added after the bill was voided. A new bill is open"
        );
        let next = alert_for("ticket.round_added", late, "en", "Africa/Cairo").unwrap();
        assert_eq!(next.title, "New round fired");
    }

    /// A round queued offline and replayed hours later still names the device
    /// that queued it, so there is no window in which it can ping: the check
    /// is on the payload, not on anything registered before the echo arrived.
    #[test]
    fn a_late_synced_own_round_still_does_not_ping() {
        let (l, _, player) = till("dev-A");
        // Thousands of other events in between must not age anything out.
        for i in 0..2000 {
            l.on_event(RealtimeEvent {
                event_type: "delivery.created".into(),
                data: format!(r#"{{"id":"o{i}"}}"#),
            });
        }
        let before = pings(&player);
        l.on_event(RealtimeEvent {
            event_type: "ticket.round_added".into(),
            data: round_added("srv-t", Some("dev-A"), "queued-round", 1),
        });
        assert_eq!(pings(&player), before);
    }

    /// An older server (no `origin`) keeps alerting — and its rounds on one
    /// ticket no longer collapse into a single tag.
    #[test]
    fn events_without_origin_still_alert_per_round() {
        let (l, _, player) = till("dev-A");
        for n in 1..=2 {
            let mut v: serde_json::Value =
                serde_json::from_str(&round_added("srv-t", None, "x", n)).unwrap();
            v.as_object_mut().unwrap().remove("origin");
            l.on_event(RealtimeEvent {
                event_type: "ticket.round_added".into(),
                data: v.to_string(),
            });
        }
        assert_eq!(pings(&player), 2);
        assert!(!is_own_event(r#"{"id":"t"}"#, "dev-A"));
        assert!(!is_own_event(&round_added("t", Some("dev-A"), "r", 1), ""));
    }
}
