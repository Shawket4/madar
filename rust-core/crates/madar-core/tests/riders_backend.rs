//! What a rider says at the door, from their phone to the till's count, against
//! the REAL backend. The app's own side is `tayar_backend.rs`: here the till is
//! the till's core, and the phone is three plain calls.
//!
//! ```sh
//! PUBLIC_ORDER_BASE_URL=https://order.example MADAR_OB_TESTS=riders_backend tool/offline_b_backend.sh
//! ```
//!
//! 1. A new rider's phone connects by the code, and the till hears it.
//! 2. Five orders leave. Four doors, four answers; the till's strip and count
//!    open by them, and the one nobody was at rings it, once.
//! 3. The cash is taken. What was said of the bag that came back is gone with
//!    its trip.
//! 4. The till disconnects the phone.

mod common;

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use common::*;
use madar_core::api_raw::{ApiBody, ApiCall};
use madar_core::realtime::{EventListener, RealtimeEvent, RealtimePlayer};
use madar_core::riders::RiderView;
use madar_core::MadarCore;
use serde_json::{json, Value};
use uuid::Uuid;

/// What the till's own screens have no call for.
async fn ask(core: &MadarCore, method: &str, path: &str, body: ApiBody) -> Value {
    let call = ApiCall {
        method: method.into(),
        path: path.into(),
        body,
        ..ApiCall::default()
    };
    let reply = core
        .api_request(call)
        .await
        .unwrap_or_else(|e| panic!("{method} {path}: {e} {:?}", e.body));
    serde_json::from_slice(&reply.body).unwrap()
}

/// The rider's phone.
struct Phone {
    base: String,
    token: String,
}

impl Phone {
    async fn call(&self, method: reqwest::Method, path: &str, body: Value) -> (u16, Value) {
        let _ = rustls::crypto::ring::default_provider().install_default();
        let r = reqwest::Client::new()
            .request(method, format!("{}{path}", self.base))
            .bearer_auth(&self.token)
            .json(&body)
            .send()
            .await
            .unwrap();
        (r.status().as_u16(), r.json().await.unwrap_or(Value::Null))
    }

    /// Say how it went at this order's door, a second ago.
    async fn say(&self, state: &Value, order: &str, word: Value) {
        let orders = state["orders"].as_array().unwrap();
        let o = orders.iter().find(|o| o["order_id"] == order).unwrap();
        // The next word about this trip.
        let n = o["door_n"].as_i64().unwrap() + 1;
        let body = json!({ "out_at": o["out_at"], "n": n, "word": word, "ago_ms": 1_000 });
        let path = format!("/rider/orders/{order}/door");
        let (status, said) = self.call(reqwest::Method::PUT, &path, body).await;
        assert_eq!(status, 200, "{said}");
    }
}

/// The till's speaker and its notifications.
#[derive(Clone, Default)]
struct Bell {
    on: Arc<AtomicBool>,
    rang: Arc<Mutex<Vec<(String, String)>>>,
}

impl EventListener for Bell {
    fn on_event(&self, _: RealtimeEvent) {}
    fn on_connection_changed(&self, connected: bool) {
        self.on.store(connected, Ordering::SeqCst);
    }
}

impl RealtimePlayer for Bell {
    fn play_ping(&self) {}
    fn post_notification(&self, _: String, body: String, tag: String) {
        self.rang.lock().unwrap().push((tag, body));
    }
    fn haptic(&self) {}
}

impl Bell {
    /// What it said of orders nobody was at.
    fn not_delivered(&self) -> Vec<String> {
        let rang = self.rang.lock().unwrap();
        let of = |(tag, body): &(String, String)| {
            tag.starts_with("delivery.not_delivered:")
                .then(|| body.clone())
        };
        rang.iter().filter_map(of).collect()
    }
}

/// `so`, within a quarter of a minute.
async fn soon(so: impl Fn() -> bool) -> bool {
    for _ in 0..60 {
        if so() {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    false
}

/// The rider on the strip, once `so` holds. The feed brings it by itself; a
/// slow one is asked now and then, as a teller's sync button would.
async fn hears(till: &MadarCore, id: &str, what: &str, so: impl Fn(&RiderView) -> bool) {
    for i in 1..=60 {
        if till.riders().iter().any(|r| r.id == id && so(r)) {
            return;
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
        if i % 10 == 0 {
            till.sync_now().await.expect("sync");
        }
    }
    panic!("the till never heard: {what}. {:#?}", till.riders());
}

#[tokio::test]
#[ignore]
async fn what_a_rider_says_reaches_the_count() {
    let fx = fixture(1).await;
    let branch = Uuid::parse_str(&fx.branch).unwrap();
    fx.db
        .execute(
            "INSERT INTO branch_delivery_settings (branch_id, org_id, phone_orders_enabled)
             SELECT id, org_id, true FROM branches WHERE id = $1
             ON CONFLICT (branch_id) DO UPDATE SET phone_orders_enabled = true",
            &[&branch],
        )
        .await
        .unwrap();
    let till = core_at(&fx.base, &temp_db("riders"), &fx.tellers[0].1, &fx.branch).await;
    till.open_till(0, Some("riders e2e".into())).await.unwrap();
    settle(&till, 60).await;
    let methods = till.delivery_methods();
    let cash = &methods.iter().find(|m| m.is_cash).expect("cash").name;
    let other = &methods.iter().find(|m| !m.is_cash).expect("another").name;

    // 1. The code.
    let name = format!("Karim {}", &Uuid::new_v4().simple().to_string()[..6]);
    let rider = till.add_rider(name.clone(), None).await.unwrap();
    let id = rider.id;
    assert_eq!(rider.app, Some(false), "a new rider has no phone yet");
    let link = ask(&till, "GET", &format!("/riders/{id}/link"), ApiBody::Empty).await;
    let key = link["url"].as_str().unwrap().split_once('#').unwrap().1;
    let pair =
        json!({ "key": key, "install_id": Uuid::new_v4(), "platform": "android", "lang": "ar" });
    let mut phone = Phone {
        base: fx.base.clone(),
        token: String::new(),
    };
    let (status, paired) = phone.call(reqwest::Method::POST, "/rider/pair", pair).await;
    assert_eq!(status, 201, "{}", paired["code"]);
    phone.token = paired["token"].as_str().unwrap().into();
    hears(&till, &id, "their phone", |r| r.app == Some(true)).await;

    // 2. An evening: how each customer said they would pay.
    let item = till
        .list_menu_items()
        .unwrap()
        .into_iter()
        .find(|i| i.base_price_minor > 200)
        .expect("a priced item")
        .id;
    let (mut ids, mut totals) = (Vec::new(), Vec::new());
    for (n, hint) in [cash, other, cash, cash, cash].into_iter().enumerate() {
        let body = json!({
            "client_ref": Uuid::new_v4(), "branch_id": branch, "delivery_fee": 2_000,
            "customer_name": format!("Customer {n}"), "customer_phone": format!("0100123457{n}"),
            "address_line": format!("{n} Garden Street"), "payment_method_hint": hint,
            "items": [{ "menu_item_id": item, "quantity": 2 }],
        });
        let o = ask(
            &till,
            "POST",
            "/delivery-orders",
            ApiBody::Json(body.to_string()),
        )
        .await;
        ids.push(o["id"].as_str().unwrap().to_string());
        totals.push(o["total"].as_i64().unwrap());
    }
    settle(&till, 60).await;
    let sent = till.send_with_rider(id.clone(), ids.clone(), None).await;
    sent.unwrap();
    let as_said = totals[0] + totals[2] + totals[3] + totals[4];
    hears(&till, &id, "the bag", |r| {
        (r.orders_out, r.done, r.cash_minor) == (5, Some(0), as_said)
    })
    .await;
    let bell = Bell::default();
    till.start_realtime(Box::new(bell.clone()), Box::new(bell.clone()))
        .await
        .unwrap();
    assert!(soon(|| bell.on.load(Ordering::SeqCst)).await, "no stream");

    let (status, state) = phone
        .call(reqwest::Method::GET, "/rider/state", Value::Null)
        .await;
    assert_eq!(status, 200);
    let part = totals[0] / 2;
    let paid =
        |by: &str, part: Option<i64>| json!({ "outcome": "delivered", "method": by, "cash": part });
    phone.say(&state, &ids[0], paid(other, Some(part))).await;
    phone.say(&state, &ids[1], paid(cash, None)).await;
    let nobody = json!({ "outcome": "not_delivered", "reason": "no_answer" });
    phone.say(&state, &ids[2], nobody.clone()).await;
    phone.say(&state, &ids[2], nobody).await;
    phone.say(&state, &ids[3], paid(cash, None)).await;
    let brings = part + totals[1] + totals[3];
    hears(&till, &id, "the four doors", |r| {
        (r.done, r.coming_back) == (Some(4), Some(1)) && r.cash_minor == brings + totals[4]
    })
    .await;

    let v = till.rider_count(id.clone(), vec![], None).unwrap();
    let opens = |n: usize| {
        let row = v.rows.iter().find(|r| r.order.id == ids[n]).unwrap();
        let l = &row.line;
        (l.outcome.as_str(), l.method.as_deref(), l.cash_minor)
    };
    assert_eq!(opens(0), ("delivered", Some(other.as_str()), Some(part)));
    assert_eq!(opens(1), ("delivered", Some(cash.as_str()), None));
    assert_eq!(opens(2), ("back", None, None));
    assert_eq!(opens(3), ("delivered", Some(cash.as_str()), None));
    assert_eq!(opens(4), ("still_out", None, None));
    assert_eq!(v.expected_minor, brings);
    let why = format!("{name} said nobody answered");
    let back = v.rows.iter().find(|r| r.line.outcome == "back").unwrap();
    assert_eq!(back.rider_said.as_deref(), Some(why.as_str()));
    assert!(soon(|| !bell.not_delivered().is_empty()).await, "no ring");
    let rang = bell.not_delivered();
    assert_eq!(rang.len(), 1, "said twice, rung once: {rang:?}");
    assert!(rang[0].ends_with(&why), "{rang:?}");

    // 3. The money.
    let lines = v.rows.iter().map(|r| r.line.clone()).collect();
    let taken = till.rider_take_cash(id.clone(), lines, brings, brings, None);
    assert_eq!(taken.await.unwrap().taken_minor, brings);
    hears(&till, &id, "the count", |r| {
        (r.orders_out, r.done, r.today_orders) == (1, Some(0), 3)
    })
    .await;
    let again = till.send_with_rider(id.clone(), vec![ids[2].clone()], None);
    again.await.unwrap();
    hears(&till, &id, "the second trip", |r| {
        (r.orders_out, r.done, r.coming_back) == (2, Some(0), Some(0))
    })
    .await;

    // 4. A lost phone.
    till.disconnect_rider_phone(id.clone()).await.unwrap();
    hears(&till, &id, "that it is off", |r| r.app == Some(false)).await;
    let (status, _) = phone
        .call(reqwest::Method::GET, "/rider/state", Value::Null)
        .await;
    assert_eq!(status, 401);
}
