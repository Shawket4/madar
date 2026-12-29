//! Riders and phone orders against a server that answers as MadarRust does
//! (`src/riders/`, `src/delivery/phone.rs`), refuses, or hangs up.

use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex};

use madar_time::ext::*;
use serde_json::{json, Value};

use super::*;
use crate::testkit::{self, SeenRequest, Stub, StubResponse, BRANCH};

pub(crate) const AHMED: &str = "00000000-0000-4000-8000-00000000a001";
const OMAR: &str = "00000000-0000-4000-8000-00000000a002";
const CASH_ID: &str = "00000000-0000-0000-0000-0000000000e1";
pub(crate) const ZONE: &str = "00000000-0000-4000-8000-0000000000f1";

/// `None` hangs up: the act may have been done.
type Answer = Option<(u16, Value)>;

#[derive(Default)]
struct Server {
    answers: Vec<Answer>,
    /// What every pull brings.
    feed: Vec<Value>,
}

/// A till at a branch with riders, and the server it talks to.
pub(crate) struct Shop {
    pub core: Arc<MadarCore>,
    pub stub: Stub,
    server: Arc<Mutex<Server>>,
    /// The feed's sequence: every change of a row is a newer copy.
    seq: AtomicI64,
}

/// A row of the `delivery` feed. The last digits of `n` are its number.
pub(crate) fn row(n: u32, status: &str) -> Value {
    json!({
        "id": format!("00000000-0000-4000-8000-0000000d{n:04}"),
        "branch_id": BRANCH, "channel": "outside", "status": status,
        "delivery_ref": format!("D-OCT-261224-{n:04}"),
        "customer_name": "Mona", "customer_phone": "+201001234567", "address_line": "7 Road 9",
        "cart": { "lines": [] }, "deductions_snapshot": [],
        "subtotal": 20_000, "delivery_fee": 4_000, "total": 24_000,
        "extra_prep_minutes": 0, "otp_verified": true,
        "created_at": "2026-12-24T08:00:00Z",
        "rider_id": null, "rider_name": null, "prepaid_method": null, "taken_by": null,
        "payment_method_hint": null,
    })
}

pub(crate) fn id_of(n: u32) -> String {
    row(n, "")["id"].as_str().unwrap().to_string()
}

impl Shop {
    pub async fn open(locale: &str) -> Shop {
        let server: Arc<Mutex<Server>> = Arc::default();
        let shared = server.clone();
        let stub = Stub::start(move |r: &SeenRequest| {
            let mut s = shared.lock().unwrap();
            if r.path.starts_with("/sync/pull") {
                return Some(StubResponse::json(
                    200,
                    json!({ "full": false, "next": 900, "has_more": false, "types": [], "data": {},
                            "server_time": "2026-12-24T10:00:00Z", "changes": s.feed }),
                ));
            }
            let live = [
                "/riders",
                "/rider-hand-ins",
                "/delivery-orders",
                "/delivery/",
            ];
            if !live.iter().any(|p| r.path.starts_with(p)) || s.answers.is_empty() {
                return None;
            }
            Some(match s.answers.remove(0) {
                Some((status, body)) => StubResponse::json(status, body),
                None => StubResponse::hangup(),
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        core.set_manual_scheduling(true);
        core.set_locale(locale.into());
        let methods = json!([
            { "id": CASH_ID, "name": "cash", "is_cash": true, "is_active": true,
              "label_translations": { "en": "Cash", "ar": "نقدًا" } },
            { "id": "00000000-0000-0000-0000-0000000000e2", "name": "instapay", "is_cash": false,
              "is_active": true, "label_translations": { "en": "InstaPay", "ar": "إنستاباي" } },
            { "id": "00000000-0000-0000-0000-0000000000e3", "name": "old_wallet", "is_cash": false,
              "is_active": false, "label_translations": null },
        ]);
        core.store
            .kv_put(crate::menu::K_PAYMENT_METHODS, &methods.to_string())
            .unwrap();
        // The till opens with nobody to send it to.
        core.open_till(10_000, None).await.unwrap();
        let shop = Shop {
            core,
            stub,
            server,
            seq: AtomicI64::new(1),
        };
        shop.row(
            "branch_settings",
            json!({ "id": BRANCH, "delivery": {
                "outside_enabled": true, "outside_override": "auto", "phone_orders_enabled": true,
                "zones": [{ "id": ZONE, "name": "Maadi", "name_translations": null, "fee": 4_000 }],
                "riders": [{ "id": OMAR, "name": "Omar", "phone": null },
                           { "id": AHMED, "name": "Ahmed", "phone": "+201112223334" }],
            }}),
        );
        shop.online(true);
        shop
    }

    pub fn online(&self, online: bool) {
        let mut s = self.core.session.write().unwrap();
        s.as_mut().unwrap().snapshot.online = online;
    }

    pub fn row(&self, ty: &str, data: Value) {
        self.core
            .store
            .with_conn(|c| {
                Ok(c.execute(
                    "INSERT OR REPLACE INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, ?2, ?3, ?4, ?5)",
                    rusqlite::params![
                        BRANCH,
                        ty,
                        data["id"].as_str().unwrap(),
                        self.seq.fetch_add(1, Ordering::Relaxed),
                        data.to_string()
                    ],
                )?)
            })
            .unwrap();
    }

    /// The order left `minutes` ago with this rider.
    fn out(&self, n: u32, rider: &str, minutes: i64, more: Value) {
        self.row("delivery", self.carried_row(n, rider, minutes, more));
    }

    fn carried_row(&self, n: u32, rider: &str, minutes: i64, more: Value) -> Value {
        let mut r = row(n, "out_for_delivery");
        r["rider_id"] = json!(rider);
        r["rider_name"] = json!(if rider == AHMED { "Ahmed" } else { "Someone" });
        r["out_for_delivery_at"] = json!(self.ago(minutes));
        for (k, v) in more.as_object().into_iter().flatten() {
            r[k] = v.clone();
        }
        r
    }

    /// Something new on an order's row, on the trip it is on.
    fn turns(&self, n: u32, more: Value) {
        let held = sync_pull::rows_of_type(&self.core.store, BRANCH, "delivery");
        let mut r = held
            .into_iter()
            .find(|r| r["id"] == json!(id_of(n)))
            .unwrap();
        for (k, v) in more.as_object().into_iter().flatten() {
            r[k] = v.clone();
        }
        self.row("delivery", r);
    }

    fn ago(&self, minutes: i64) -> String {
        (self.core.corrected_now() - madar_time::Duration::minutes(minutes)).rfc3339()
    }

    /// The columns of what Ahmed said at a door a minute ago, `more` over them.
    fn door(&self, outcome: &str, more: Value) -> Value {
        let mut d = json!({
            "door_outcome": outcome, "door_method": null, "door_cash": null, "door_reason": null,
            "door_at": self.ago(1), "door_rider_id": AHMED,
        });
        for (k, v) in more.as_object().into_iter().flatten() {
            d[k] = v.clone();
        }
        d
    }

    fn paid_at_the_door(&self, method: &str) -> Value {
        self.door("delivered", json!({ "door_method": method }))
    }

    pub fn will_answer(&self, answers: impl IntoIterator<Item = Answer>) {
        self.server.lock().unwrap().answers.extend(answers);
    }

    pub fn feed_has(&self, rows: Vec<Value>) {
        let rows = rows.into_iter().map(
            |r| json!({ "seq": 500, "type": "delivery", "id": r["id"], "op": "upsert", "data": r }),
        );
        self.server.lock().unwrap().feed = rows.collect();
    }

    pub fn sent(&self, path: &str) -> Vec<Value> {
        let sent = self.stub.requests(path);
        sent.iter()
            .filter(|r| r.path == path)
            .map(SeenRequest::json)
            .collect()
    }

    fn pulls(&self) -> usize {
        self.stub.requests("/sync/pull").len()
    }

    fn rider(&self, id: &str) -> Option<RiderView> {
        self.core.riders().into_iter().find(|r| r.id == id)
    }

    fn count(&self) -> RiderCountView {
        self.recount(vec![], None)
    }

    fn recount(&self, lines: Vec<CountLine>, counted: Option<i64>) -> RiderCountView {
        self.core
            .rider_count(AHMED.into(), lines, counted)
            .expect("Ahmed has orders")
    }

    async fn take(
        &self,
        v: &RiderCountView,
        difference: Option<&str>,
    ) -> Result<RiderTakenView, CoreError> {
        self.core
            .rider_take_cash(
                AHMED.into(),
                lines(v),
                v.expected_minor,
                v.counted_minor,
                difference.map(str::to_string),
            )
            .await
    }
}

fn lines(v: &RiderCountView) -> Vec<CountLine> {
    v.rows.iter().map(|r| r.line.clone()).collect()
}

/// The rows once the teller has tapped every one of them.
fn tapped(v: &RiderCountView) -> Vec<CountLine> {
    let tap = |l| CountLine {
        touched: Some(true),
        ..l
    };
    lines(v).into_iter().map(tap).collect()
}

/// The teller taps row `n`: these lines come back to the core.
fn tap(v: &RiderCountView, n: usize, outcome: &str, method: Option<&str>) -> Vec<CountLine> {
    let mut l = lines(v);
    l[n] = CountLine {
        outcome: outcome.into(),
        method: method.map(str::to_string),
        cash_minor: None,
        touched: Some(true),
        ..l[n].clone()
    };
    l
}

fn outcomes(v: &RiderCountView) -> Vec<(&str, Option<&str>)> {
    v.rows
        .iter()
        .map(|r| (r.line.outcome.as_str(), r.line.method.as_deref()))
        .collect()
}

pub(crate) fn refused(e: CoreError) -> (u16, String, String) {
    match e {
        CoreError::Server {
            status,
            code,
            detail,
        } => (status, code, detail),
        e => panic!("not a refusal: {e:?}"),
    }
}

fn is_lost<T: std::fmt::Debug>(r: Result<T, CoreError>) -> bool {
    matches!(r, Err(CoreError::Transient { .. }))
}

#[tokio::test]
async fn the_strip_says_who_is_out_with_what() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 40, json!({}));
    s.out(2, AHMED, 25, json!({ "prepaid_method": "instapay" }));
    s.out(3, OMAR, 90, json!({ "payment_method_hint": "cheque" }));
    // Someone taken off the list with a bag still out, and orders that are
    // nobody's now: one came back, one went out with nobody.
    let gone = "00000000-0000-4000-8000-00000000a009";
    s.out(4, gone, 5, json!({}));
    s.out(5, AHMED, 200, json!({ "status": "ready" }));
    s.row("delivery", row(6, "out_for_delivery"));
    // Delivered today, and yesterday; one was collected, never carried.
    let sold = |ago: i64| json!({ "status": "delivered", "delivered_at": s.ago(ago) });
    s.out(7, AHMED, 200, sold(0));
    s.out(8, AHMED, 200, sold(26 * 60));
    let mut collected = sold(0);
    collected["out_for_delivery_at"] = Value::Null;
    s.out(9, AHMED, 0, collected);

    let r = s.core.riders();
    let brief: Vec<_> = r
        .iter()
        .map(|r| (r.name.as_str(), r.on_list, r.orders_out, r.cash_minor))
        .collect();
    assert_eq!(
        brief,
        [
            ("Omar", true, 1, 24_000),
            ("Ahmed", true, 2, 24_000),
            ("Someone", false, 1, 24_000)
        ],
        "longest out first; already paid brings nothing"
    );
    let ahmed = &r[1];
    assert_eq!((ahmed.today_orders, ahmed.today_fees_minor), (1, 4_000));
    let since = crate::time_compat::api_instant(ahmed.out_since.as_ref().unwrap()).unwrap();
    assert!((s.core.corrected_now() - since).whole_minutes() >= 39);
}

#[tokio::test]
async fn a_count_opens_as_the_customers_said() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    s.out(
        2,
        AHMED,
        50,
        json!({ "payment_method_hint": "instapay", "total": 30_000 }),
    );
    // Paid by something the shop has since switched off: it is still paid.
    s.out(3, AHMED, 40, json!({ "prepaid_method": "old_wallet" }));
    s.out(4, AHMED, 3, json!({}));
    let v = s.count();
    assert_eq!(
        outcomes(&v),
        [
            ("delivered", Some("cash")),
            ("delivered", Some("instapay")),
            ("delivered", Some("old_wallet")),
            ("still_out", None)
        ],
        "one that just left is still on the road"
    );
    assert_eq!((v.expected_minor, v.counted_minor), (24_000, 24_000));
    assert_eq!(v.rows[1].said.as_deref(), Some("InstaPay"));
    assert_eq!(v.rows[2].method_label.as_deref(), Some("old_wallet"));
    let other: Vec<_> = v
        .other
        .iter()
        .map(|t| (t.label.as_str(), t.amount_minor))
        .collect();
    assert_eq!(other, [("InstaPay", 30_000), ("old_wallet", 24_000)]);
    let offered: Vec<_> = v.methods.iter().map(|m| m.name.as_str()).collect();
    assert_eq!(offered, ["cash", "instapay"]);
    assert_eq!(
        (v.delivered, v.back, v.still_out, v.block.clone()),
        (3, 0, 1, None)
    );

    // Half of the second one was in the hand; the first came back.
    let mut l = tapped(&v);
    l[0].outcome = "back".into();
    l[1].cash_minor = Some(10_000);
    let v = s.recount(l.clone(), Some(12_000));
    assert_eq!(
        (v.expected_minor, v.over_minor, v.short_minor),
        (10_000, 2_000, 0)
    );
    assert_eq!(v.other[0].amount_minor, 20_000);
    assert_eq!(s.recount(l.clone(), Some(9_000)).short_minor, 1_000);
    // A part that is the whole order is no part.
    l[1].cash_minor = Some(30_000);
    assert_eq!(s.recount(l.clone(), None).rows[1].line.cash_minor, None);

    // Why the bar is off.
    l.iter_mut().for_each(|l| l.outcome = "still_out".into());
    assert_eq!(
        s.recount(l, None).block.as_deref(),
        Some("Tap an order that was delivered")
    );
    s.online(false);
    assert_eq!(
        s.count().block.as_deref(),
        Some("Riders need a connection.")
    );
    s.online(true);
    assert!(s.core.rider_count(OMAR.into(), vec![], None).is_none());
}

#[tokio::test]
async fn an_open_count_follows_the_orders() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    s.out(2, AHMED, 50, json!({}));
    s.out(3, AHMED, 40, json!({}));
    let l = lines(&s.count());

    // While the pane is open: the first is marked paid, the second is taken by
    // someone else, a fourth leaves (an hour ago, for a till that was asleep).
    s.out(1, AHMED, 60, json!({ "prepaid_method": "instapay" }));
    s.out(2, OMAR, 50, json!({}));
    s.out(4, AHMED, 39, json!({}));
    let v = s.recount(l, None);
    assert_eq!(
        outcomes(&v),
        [
            ("delivered", Some("instapay")),
            ("delivered", Some("cash")),
            ("still_out", None)
        ]
    );
    assert_eq!(v.rows[0].line.prepaid.as_deref(), Some("instapay"));

    // The teller has the last word: it was paid at the door after all.
    let v = s.recount(tap(&v, 0, "delivered", Some("cash")), None);
    assert_eq!(v.expected_minor, 48_000);

    // The mark comes off again: whatever was picked over it no longer stands.
    s.out(1, AHMED, 60, json!({ "payment_method_hint": "instapay" }));
    let v = s.recount(lines(&v), None);
    assert_eq!(outcomes(&v)[0], ("delivered", Some("instapay")));
}

#[tokio::test]
async fn a_send_not_answered_is_sent_again_as_the_same_one() {
    let s = Shop::open("en").await;
    s.row("delivery", row(1, "ready"));
    s.row("delivery", row(2, "ready"));
    let send = |ids: Vec<String>, from: Option<&str>| {
        s.core
            .send_with_rider(AHMED.into(), ids, from.map(String::from))
    };
    s.will_answer([None, Some((502, json!({ "error": "bad gateway" })))]);
    assert!(is_lost(send(vec![id_of(1), id_of(2)], None).await));
    assert!(is_lost(send(vec![id_of(2), id_of(1)], None).await));

    // It had been done the first time. Since then the second came back: what
    // the server answered then is not how that order stands now.
    let (one, two) = (
        s.carried_row(1, AHMED, 1, json!({})),
        s.carried_row(2, AHMED, 1, json!({})),
    );
    s.feed_has(vec![one.clone(), {
        let mut r = two.clone();
        r["status"] = json!("ready");
        r
    }]);
    s.will_answer([Some((201, json!({ "orders": [one, two] })))]);
    send(vec![id_of(1), id_of(2)], None).await.unwrap();
    let sent = s.sent("/delivery-orders/send");
    assert_eq!(sent.len(), 3);
    assert!(
        sent.iter().all(|b| *b == sent[0]),
        "one act, one key: {sent:?}"
    );
    assert_eq!(s.rider(AHMED).unwrap().orders_out, 1);

    // Answered: the same bags again are another act.
    let moved = s.carried_row(1, OMAR, 1, json!({}));
    s.will_answer([Some((201, json!({ "orders": [moved] })))]);
    s.core
        .send_with_rider(OMAR.into(), vec![id_of(1)], Some(AHMED.into()))
        .await
        .unwrap();
    let sent = s.sent("/delivery-orders/send");
    assert_eq!(sent[3]["from_rider"], json!(AHMED));
    assert_ne!(sent[3]["client_ref"], sent[0]["client_ref"]);
    // The answer is on the strip before any pull brings it.
    assert_eq!(s.rider(AHMED).unwrap().orders_out, 0);
    assert_eq!(s.rider(OMAR).unwrap().orders_out, 1);
}

/// The answer to a send was lost, and it had been done. Later the same bag is
/// back and leaves with the same rider: that is another trip, and the server
/// must not answer it with the first one's "done".
#[tokio::test]
async fn the_same_send_on_a_later_trip_is_a_new_act() {
    let s = Shop::open("en").await;
    let send = || s.core.send_with_rider(AHMED.into(), vec![id_of(1)], None);
    s.row("delivery", row(1, "ready"));
    s.will_answer([None, None]);
    assert!(is_lost(send().await));
    s.out(1, AHMED, 30, json!({}));
    s.row("delivery", row(1, "ready"));
    assert!(is_lost(send().await));
    let sent = s.sent("/delivery-orders/send");
    assert_ne!(sent[0]["client_ref"], sent[1]["client_ref"]);
}

/// The money was booked and the answer was lost. What is still on the road was
/// never part of it, and says nothing about whether it was saved.
#[tokio::test]
async fn a_booked_count_is_not_unsaved_for_an_order_still_out() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    s.out(2, AHMED, 2, json!({}));
    let v = s.recount(lines(&s.count()), Some(20_000));
    assert_eq!(
        outcomes(&v),
        [("delivered", Some("cash")), ("still_out", None)]
    );
    s.will_answer([None]);
    assert!(is_lost(s.take(&v, Some("pay")).await));
    assert!(s.rider(AHMED).unwrap().unsaved);

    assert!(s.core.rider_count_booked(AHMED.into()).is_none());

    let key = s.sent("/rider-hand-ins")[0]["client_ref"].clone();
    s.out(
        1,
        AHMED,
        60,
        json!({ "status": "delivered", "hand_in_id": key }),
    );
    assert!(!s.rider(AHMED).unwrap().unsaved);
    let now = s.count();
    assert_eq!(outcomes(&now), [("still_out", None)]);
    assert_eq!((now.counted_minor, now.over_minor), (0, 0));
    // The teller hears it after all, once.
    let said = s.core.rider_count_booked(AHMED.into()).unwrap();
    assert_eq!(
        (said.rider_name.as_str(), said.taken_minor, said.short_minor),
        ("Ahmed", 20_000, 4_000)
    );
    assert!(s.core.rider_count_booked(AHMED.into()).is_none());
}

/// Another till counted them first: this count was never booked, and the till
/// must not say it took the money.
#[tokio::test]
async fn anothers_count_is_not_this_ones() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    s.will_answer([None]);
    assert!(is_lost(s.take(&s.count(), None).await));
    let theirs = Uuid::new_v4();
    s.out(
        1,
        AHMED,
        60,
        json!({ "status": "delivered", "hand_in_id": theirs }),
    );
    assert!(!s.rider(AHMED).unwrap().unsaved);
    assert!(s.core.rider_count_booked(AHMED.into()).is_none());
}

#[tokio::test]
async fn a_count_not_answered_is_kept_and_sent_again() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    s.out(2, AHMED, 50, json!({ "payment_method_hint": "instapay" }));
    s.out(3, AHMED, 2, json!({}));
    let v = s.recount(tap(&s.count(), 1, "back", None), Some(20_000));
    s.will_answer([None]);
    assert!(is_lost(s.take(&v, Some("owes")).await));
    assert!(s.rider(AHMED).unwrap().unsaved);

    // The pane opens with it: the lines and the money as they were counted.
    let again = s.count();
    assert_eq!(lines(&again), lines(&v));
    assert_eq!((again.counted_minor, again.short_minor), (20_000, 4_000));

    let mut sold = s.carried_row(1, AHMED, 60, json!({ "status": "delivered" }));
    sold["delivered_at"] = json!(s.ago(0));
    let mut back = s.carried_row(2, AHMED, 0, json!({ "status": "ready" }));
    back["out_for_delivery_at"] = Value::Null;
    s.feed_has(vec![sold.clone(), back.clone()]);
    s.will_answer([Some((
        201,
        json!({ "orders": [sold, back], "warnings": ["Milk is below zero"] }),
    ))]);
    let pulls = s.pulls();
    let taken = s.take(&again, Some("owes")).await.unwrap();
    assert_eq!(
        (
            taken.rider_name.as_str(),
            taken.taken_minor,
            taken.short_minor
        ),
        ("Ahmed", 20_000, 4_000)
    );
    assert_eq!(taken.warnings, ["Milk is below zero"]);
    assert!(
        s.pulls() > pulls,
        "the drawer is right before the pane closes"
    );

    let sent = s.sent("/rider-hand-ins");
    assert_eq!(sent[0], sent[1], "the same count, under the same key");
    let till = till::current(&s.core.store).unwrap().unwrap().id;
    let mut first = sent[0].clone();
    first.as_object_mut().unwrap().remove("client_ref");
    assert_eq!(
        first,
        json!({
            "till_id": till, "rider_id": AHMED,
            "lines": [{ "order_id": id_of(1), "method": "cash", "cash": null, "prepaid": null }],
            "back": [id_of(2)],
            "cash_expected": 24_000, "cash_counted": 20_000, "short_reason": "owes",
        })
    );
    let left = s.rider(AHMED).unwrap();
    assert_eq!((left.orders_out, left.unsaved), (1, false));
    assert_eq!(left.today_orders, 1);

    // The order that came back goes out again: the old count says nothing of it.
    s.will_answer([None]);
    let v = s.recount(tap(&s.count(), 0, "back", None), None);
    assert!(is_lost(s.take(&v, None).await));
    s.out(3, AHMED, 1, json!({}));
    assert!(!s.rider(AHMED).unwrap().unsaved);
    assert_eq!(outcomes(&s.count()), [("still_out", None)]);
}

#[tokio::test]
async fn a_refused_count_redraws_from_the_truth() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    let v = s.count();
    s.feed_has(vec![s.carried_row(
        1,
        AHMED,
        60,
        json!({ "prepaid_method": "instapay" }),
    )]);
    s.will_answer([Some((
        409,
        json!({ "error": "x", "code": "RIDER_ORDER_MOVED",
                "vars": { "order_id": id_of(1), "number": null, "why": "prepaid_changed" } }),
    ))]);
    let (status, code, words) = refused(s.take(&v, None).await.unwrap_err());
    assert_eq!((status, code.as_str()), (409, "RIDER_ORDER_MOVED"));
    assert!(
        words.contains("D1 changed"),
        "named from this till's row: {words}"
    );
    let now = s.recount(lines(&v), None);
    assert_eq!(outcomes(&now), [("delivered", Some("instapay"))]);
    assert_eq!(now.expected_minor, 0);
    assert!(!now.rider.unsaved, "it was answered");
}

/// Each code the riders' and phone orders' calls refuse with, in the till's
/// language, its figures in the sentence.
#[tokio::test]
#[cfg_attr(feature = "edition", ignore = "the edition: it has no riders")]
async fn every_refusal_reads_in_the_tills_language() {
    let vars =
        json!({ "number": "D42", "total": 24_500, "name": "Latte", "over": 1_000, "short": 500 });
    let codes = [
        (409, "RIDER_ORDER_MOVED", "D42", "D42"),
        (
            404,
            "RIDER_NOT_HERE",
            "no longer on the list",
            "لم يعد في القائمة",
        ),
        (409, "RIDER_EXISTS", "Ahmed is already", "Ahmed موجود"),
        (503, "RIDER_PAGE_OFF", "set up yet", "غير مفعّلة"),
        (409, "HAND_IN_CHANGED", "The amount changed", "تغيّر المبلغ"),
        (409, "HAND_IN_OVER", "Give back EGP 10.00", "أعد"),
        (400, "HAND_IN_SHORT", "Short by EGP 5.00", "ناقص"),
        (409, "TILL_NOT_OPEN", "Open the till first", "الوردية"),
        (409, "PHONE_ORDERS_OFF", "switched off here", "متوقفة هنا"),
        (
            404,
            "DELIVERY_ZONE_NOT_FOUND",
            "no longer available",
            "لم تعد متاحة",
        ),
        (409, "DELIVERY_TOTAL_CHANGED", "EGP 245.00", "245"),
        (
            400,
            "DELIVERY_ITEM_OFF",
            "Latte isn't sold",
            "Latte غير متاح",
        ),
        // No words of the core's own: the server's sentence, or the general one.
        (400, "PREPAID_NOT_CASH", "Cash is collected", "يرجى"),
        (409, "SOMETHING_NEW", "Cash is collected", "يتعارض"),
    ];
    for (locale, arabic) in [("en", false), ("ar", true)] {
        let s = Shop::open(locale).await;
        for (status, code, en, ar) in codes {
            s.will_answer([Some((
                status,
                json!({ "error": "Conflict: Cash is collected at the door.", "code": code, "vars": vars }),
            ))]);
            let e = s.core.add_rider(" Ahmed ".into(), None).await.unwrap_err();
            let (got, its, words) = refused(e);
            assert_eq!((got, its.as_str()), (status, code));
            let said = if arabic { ar } else { en };
            assert!(words.contains(said), "{code} in {locale}: {words}");
            assert!(!words.contains('{'), "{words}");
        }
    }
}

#[tokio::test]
async fn what_the_hosts_word_themselves_keeps_its_kind() {
    let s = Shop::open("en").await;
    let mut asked = 0;
    let mut add = async |answer: Answer| {
        s.will_answer([answer]);
        asked += 1;
        s.core.add_rider("Ali".into(), None).await.unwrap_err()
    };
    assert!(matches!(add(None).await, CoreError::Transient { .. }));
    assert!(matches!(
        add(Some((500, json!({ "error": "Internal server error" })))).await,
        CoreError::Transient { .. }
    ));
    assert!(matches!(
        add(Some((403, json!({ "error": "Forbidden: no" })))).await,
        CoreError::Forbidden { .. }
    ));
    assert_eq!(s.sent("/riders").len(), asked);
    // With no connection nothing is sent, and it says so.
    s.online(false);
    let (_, code, words) = refused(s.core.add_rider("Ali".into(), None).await.unwrap_err());
    assert_eq!(
        (code.as_str(), words.as_str()),
        ("OFFLINE", "Riders need a connection.")
    );
    s.online(true);
    // Nor under the name of whoever was signed in before.
    s.core
        .borrowed_token
        .store(true, std::sync::atomic::Ordering::Relaxed);
    assert_eq!(
        refused(s.core.stop_rider(AHMED.into()).await.unwrap_err()).1,
        "OFFLINE"
    );
    assert_eq!(s.sent("/riders").len(), asked);
}

#[tokio::test]
async fn the_list_follows_the_teller_at_once() {
    let s = Shop::open("en").await;
    let ali = "00000000-0000-4000-8000-00000000a003";
    let rider = |id: &str, name: &str, phone: Value, on: bool| {
        Some((
            200,
            json!({ "id": id, "branch_id": BRANCH, "name": name, "phone": phone, "is_active": on }),
        ))
    };
    s.will_answer([rider(ali, "Ali", Value::Null, true)]);
    let added = s
        .core
        .add_rider(" Ali ".into(), Some("  ".into()))
        .await
        .unwrap();
    assert_eq!((added.id.as_str(), added.on_list), (ali, true));
    assert_eq!(
        s.sent("/riders")[0],
        json!({ "branch_id": BRANCH, "name": "Ali", "phone": null })
    );

    s.will_answer([
        rider(ali, "Ali B", json!("+201000000000"), true),
        rider(AHMED, "Ahmed", Value::Null, false),
    ]);
    s.core
        .update_rider(ali.into(), "Ali B".into(), Some("01000000000".into()))
        .await
        .unwrap();
    s.out(1, AHMED, 5, json!({}));
    s.core.stop_rider(AHMED.into()).await.unwrap();
    assert_eq!(
        s.sent(&format!("/riders/{AHMED}")),
        [json!({ "is_active": false })]
    );
    let list: Vec<_> = s
        .core
        .riders()
        .into_iter()
        .map(|r| (r.name, r.phone, r.on_list))
        .collect();
    assert_eq!(
        list,
        [
            ("Ahmed".to_string(), None, false),
            ("Ali B".into(), Some("01000000000".into()), true),
            ("Omar".into(), None, true)
        ],
        "one stopped with a bag still out keeps their place until the money is in"
    );
    // The zones, on the same row, were nobody's to touch.
    assert_eq!(s.core.delivery_zones().len(), 1);
}

/// The Accepting switch answers with the settings alone.
#[tokio::test]
async fn switching_the_channel_keeps_the_riders_and_the_zones() {
    let s = Shop::open("en").await;
    let answer = madar_api::models::BranchDeliverySettings {
        branch_id: BRANCH.parse().unwrap(),
        outside_override: "closed".into(),
        ..Default::default()
    };
    s.will_answer([Some((200, json!(answer)))]);
    s.core
        .delivery_set_accepting("outside".into(), "closed".into())
        .await
        .unwrap();
    let settings = s.core.delivery_settings().await.unwrap();
    assert_eq!(settings.outside_override, "closed");
    assert_eq!(s.core.riders().len(), 2);
    assert_eq!(s.core.delivery_zones().len(), 1);
}

#[tokio::test]
async fn already_paid_shows_at_once() {
    let s = Shop::open("en").await;
    s.row("delivery", row(1, "ready"));
    let mut paid = row(1, "ready");
    paid["prepaid_method"] = json!("instapay");
    s.will_answer([Some((200, paid))]);
    let v = s
        .core
        .delivery_set_prepaid(id_of(1), Some("instapay".into()))
        .await
        .unwrap();
    assert_eq!(v.prepaid_label.as_deref(), Some("InstaPay"));
    let held = s.core.list_delivery_orders(None).await.unwrap();
    assert_eq!(held[0].prepaid_method.as_deref(), Some("instapay"));
}

/// A screen shows the word and hands back the name the server knows it by.
#[tokio::test]
async fn methods_are_named_for_the_server_and_worded_for_the_teller() {
    let s = Shop::open("ar").await;
    let brief = |methods: Vec<CountMethod>| -> Vec<(String, String, bool)> {
        methods
            .into_iter()
            .map(|m| (m.name, m.label, m.is_cash))
            .collect()
    };
    let offered = brief(s.core.delivery_methods());
    assert_eq!(
        offered,
        [
            ("cash".to_string(), "نقدًا".to_string(), true),
            ("instapay".into(), "إنستاباي".into(), false)
        ],
        "one switched off is not offered"
    );
    s.out(1, AHMED, 60, json!({}));
    assert_eq!(brief(s.count().methods), offered);
}

/// "Talabat Cash" is cash too, and may come first in the till's list. The first
/// one offered is what a phone order pays by when nobody touches it.
#[tokio::test]
async fn the_shops_own_cash_is_offered_first() {
    let s = Shop::open("en").await;
    let method = |n: u8, name: &str, is_cash: bool| {
        json!({ "id": format!("00000000-0000-0000-0000-0000000000{n:02x}"), "name": name,
                "is_cash": is_cash, "is_active": true, "label_translations": null })
    };
    let methods = json!([
        method(1, "talabat_cash", true),
        method(2, "talabat_online", false),
        method(3, "instapay", false),
        method(4, "cash", true),
    ]);
    s.core
        .store
        .kv_put(crate::menu::K_PAYMENT_METHODS, &methods.to_string())
        .unwrap();
    let names: Vec<_> = s
        .core
        .delivery_methods()
        .into_iter()
        .map(|m| m.name)
        .collect();
    assert_eq!(
        names,
        ["cash", "instapay", "talabat_cash", "talabat_online"]
    );
}

#[tokio::test]
async fn the_riders_page_is_a_code_to_scan() {
    let s = Shop::open("en").await;
    let url = "https://order.madar-pos.cloud/rider#t0ken";
    s.will_answer([
        Some((
            200,
            json!({ "url": url, "ends_at": "2026-12-25T10:00:00Z" }),
        )),
        Some((200, json!({ "url": url }))),
    ]);
    let link = s.core.rider_link(AHMED.into()).await.unwrap();
    assert_eq!(link.rows, crate::order_flow::qr_rows(url).unwrap());
    assert!(link.ends_at.starts_with("2026-12-25T10:00:00"));
    let e = s.core.rider_link(AHMED.into()).await.unwrap_err();
    assert!(
        !format!("{e:?}").contains("t0ken"),
        "the key is in no log: {e:?}"
    );
}

/// An order this till never saw goes in under any copy of the feed's.
#[tokio::test]
async fn an_answered_order_gives_way_to_the_feeds_copy() {
    let s = Shop::open("en").await;
    s.core
        .adopt_orders(&[row(1, "confirmed")], false, false)
        .await;
    let status = async || {
        s.core.list_delivery_orders(None).await.unwrap()[0]
            .status
            .clone()
    };
    assert_eq!(status().await, "confirmed");
    s.feed_has(vec![row(1, "ready")]);
    s.core.pull(false).await.unwrap();
    assert_eq!(status().await, "ready");
}

/// A server that knows nothing of riders: its orders still list.
#[tokio::test]
async fn an_older_servers_orders_still_list() {
    let s = Shop::open("en").await;
    let mut old = row(1, "ready");
    let keys = ["rider_id", "rider_name", "prepaid_method", "taken_by"];
    old.as_object_mut()
        .unwrap()
        .retain(|k, _| !keys.contains(&k.as_str()));
    s.row("delivery", old);
    let held = s.core.list_delivery_orders(None).await.unwrap();
    assert_eq!((held.len(), held[0].with_rider), (1, Some(false)));
}

#[path = "riders_door_tests.rs"]
mod door;
