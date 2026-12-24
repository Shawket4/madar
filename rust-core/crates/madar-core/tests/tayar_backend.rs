//! Tayar against the REAL backend: the till's side by its own calls, and a
//! rider's phone that connects by the code the till shows.
//!
//! ```sh
//! PUBLIC_ORDER_BASE_URL=https://order.example RIDER_MAPS_DIR=$(mktemp -d) \
//!   OSRM_URL=http://127.0.0.1:8392 MADAR_OB_TESTS=tayar_backend tool/offline_b_backend.sh
//! ```
//!
//! (The test itself answers for the road engine, at `OSRM_URL`.)
//!
//! 1. The code connects the phone once; the bag is on it, addresses and all,
//!    and the road to a door that has a place on the map.
//! 2. With the cable pulled: how it went at two doors. It reaches the server
//!    when there is signal, with the time of the tap.
//! 3. The shop cancels one, and marks one paid. The phone says so.
//! 4. One goes to another rider while this one has no signal: the word about it
//!    is refused for good, and the order leaves the list.
//! 5. The branch's map comes down whole, and one that broke off goes on.
//! 6. The count is the rider's receipt.
//! 7. The till disconnects the phone: nothing is left on it.

mod common;

use common::*;
use madar_core::api_raw::{ApiBody, ApiCall};
use madar_core::tayar::{Phone, Tayar, TayarStop, TayarStopState, TayarWord};
use madar_core::MadarCore;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use uuid::Uuid;

/// A call of the till's, by the teller signed in on it.
async fn till(core: &MadarCore, method: &str, path: &str, body: Value) -> Value {
    let reply = core
        .api_request(ApiCall {
            method: method.into(),
            path: path.into(),
            body: match body {
                Value::Null => ApiBody::Empty,
                b => ApiBody::Json(b.to_string()),
            },
            ..ApiCall::default()
        })
        .await
        .unwrap_or_else(|e| panic!("{method} {path}: {e} {:?}", e.body));
    serde_json::from_slice(&reply.body).unwrap_or(Value::Null)
}

fn phone_at(base: &str, dir: &str) -> Arc<Tayar> {
    let phone = Phone {
        install_id: Uuid::new_v4().to_string(),
        platform: "android".into(),
        model: Some("A test".into()),
        app_version: Some("0.1.0".into()),
    };
    Tayar::open(dir, base, "en", phone).unwrap()
}

/// Whatever it is asked, the road engine has this road of three points.
async fn road_engine() {
    let at = env("OSRM_URL");
    let at = at.trim_start_matches("http://");
    let listener = TcpListener::bind(at).await.unwrap();
    let road = json!({ "code": "Ok", "routes": [{
        "geometry": "_p~iF~ps|U_ulLnnqC_mqNvxq`@", "distance": 1359.7, "duration": 168.2,
    }] });
    let road = road.to_string();
    let answer = format!(
        "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\n\
         connection: close\r\n\r\n{road}",
        road.len()
    );
    tokio::spawn(async move {
        while let Ok((mut link, _)) = listener.accept().await {
            let _ = link.read(&mut [0; 2048]).await;
            let _ = link.write_all(answer.as_bytes()).await;
        }
    });
}

/// What the phone calls the map the server has now.
async fn map_named(base: &str, token: &str) -> String {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let ask = reqwest::Client::new().get(format!("{base}/rider/state"));
    let state = ask.bearer_auth(token).send().await.unwrap();
    let state: Value = state.json().await.unwrap();
    let digest = Sha256::digest(state["map"]["etag"].as_str().unwrap().as_bytes());
    let name: String = digest.iter().take(8).map(|b| format!("{b:02x}")).collect();
    format!("map-{name}")
}

fn stop(app: &Tayar, id: &str) -> TayarStop {
    let stops = app.picture().stops;
    stops.into_iter().find(|s| s.id == id).expect("on the list")
}

#[tokio::test]
#[ignore]
async fn a_riders_evening() {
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
    let pays: Vec<(String, bool)> = fx
        .db
        .query(
            "SELECT m.name, m.is_cash FROM org_payment_methods m JOIN branches b ON b.org_id = m.org_id
              WHERE b.id = $1 AND m.is_active ORDER BY m.is_cash DESC, m.created_at",
            &[&branch],
        )
        .await
        .unwrap()
        .iter()
        .map(|r| (r.get(0), r.get(1)))
        .collect();
    let cash = pays.iter().find(|p| p.1).expect("a cash method").0.clone();
    let other = pays.iter().find(|p| !p.1).expect("another").0.clone();

    let teller = core_at(&fx.base, &temp_db("tayar"), &fx.tellers[0].1, &fx.branch).await;
    let open = teller.open_till(0, Some("tayar e2e".into())).await;
    let open = open.expect("opened").till.expect("a till");
    settle(&teller, 60).await;
    let item = teller
        .list_menu_items()
        .unwrap()
        .into_iter()
        .find(|i| i.base_price_minor > 200)
        .expect("a priced item")
        .id;
    let name = format!("Karim {}", &Uuid::new_v4().simple().to_string()[..6]);
    let rider = till(
        &teller,
        "POST",
        "/riders",
        json!({ "branch_id": branch, "name": name }),
    )
    .await;
    let rider = rider["id"].as_str().unwrap().to_string();

    // Five orders taken by phone, and all of them leave with Karim.
    let mut orders: Vec<(String, i64)> = Vec::new();
    for n in 1..=5 {
        let o = till(
            &teller,
            "POST",
            "/delivery-orders",
            json!({
                "client_ref": Uuid::new_v4(), "branch_id": branch, "delivery_fee": 2_000,
                "customer_name": format!("Customer {n}"), "customer_phone": format!("0100123456{n}"),
                "address_line": format!("{n} Garden Street"), "delivery_notes": "Ring twice",
                "payment_method_hint": cash, "items": [{ "menu_item_id": item, "quantity": 2 }],
            }),
        )
        .await;
        orders.push((
            o["id"].as_str().unwrap().into(),
            o["total"].as_i64().unwrap(),
        ));
    }
    let ids: Vec<&str> = orders.iter().map(|o| o.0.as_str()).collect();
    let send = json!({ "client_ref": Uuid::new_v4(), "branch_id": branch, "rider_id": rider, "order_ids": ids });
    till(&teller, "POST", "/delivery-orders/send", send).await;

    // 1. The code.
    let link = till(
        &teller,
        "GET",
        &format!("/riders/{rider}/link"),
        Value::Null,
    )
    .await;
    let code = link["url"].as_str().unwrap().to_string();
    let cable = Proxy::start(&fx.base).await;
    let dir = std::env::temp_dir().join(format!("tayar-ob-{}", Uuid::new_v4().simple()));
    let dir = dir.to_string_lossy().into_owned();
    let app = phone_at(&cable.base, &dir);
    let token = app.connect(code.clone()).await.expect("connected");
    let p = app.picture();
    assert!(p.connected && p.online);
    assert_eq!((p.rider.as_str(), p.stops.len()), (name.as_str(), 5));
    let first = stop(&app, ids[0]);
    assert_eq!(first.phone.as_deref(), Some("01001234561"));
    assert_eq!(first.address.as_deref(), Some("1 Garden Street"));
    assert_eq!(first.note.as_deref(), Some("Ring twice"));
    assert_eq!((first.collect_minor, first.paid), (orders[0].1, false));
    let all: i64 = orders.iter().map(|o| o.1).sum();
    assert_eq!((p.bring_minor, p.still_minor), (0, all));
    assert!(!p.methods.is_empty() && p.methods[0].is_cash);
    // It connects one phone.
    let other_dir = format!("{dir}-other");
    let no = phone_at(&fx.base, &other_dir)
        .connect(code)
        .await
        .unwrap_err();
    assert!(
        !no.lost && no.words.starts_with("This code is too old"),
        "{no}"
    );

    // The road to a door on the map. The others are addresses only.
    road_engine().await;
    fx.db
        .execute(
            "UPDATE delivery_orders SET customer_lat = 29.96905, customer_lng = 30.9433 WHERE id = $1",
            &[&Uuid::parse_str(ids[0]).unwrap()],
        )
        .await
        .unwrap();
    let road = app.road(ids[0], 29.9712, 30.9486).await.unwrap();
    assert_eq!((road.points.len(), road.meters), (3, 1359.7));
    let no = app.road(ids[1], 29.9712, 30.9486).await.unwrap_err();
    assert!(!no.lost && no.words.starts_with("No road found to"), "{no}");

    // 2. Two doors in a dead spot.
    cable.offline();
    let part = orders[0].1 / 2;
    let by_transfer = TayarWord {
        delivered: true,
        method: Some(other.clone()),
        cash_minor: Some(part),
        reason: None,
    };
    app.say(ids[0], by_transfer).unwrap();
    let nobody = TayarWord {
        reason: Some("no_answer".into()),
        ..TayarWord::default()
    };
    app.say(ids[1], nobody).unwrap();
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.online, p.unsent), (false, 2));
    let to_do: i64 = orders[2..].iter().map(|o| o.1).sum();
    assert_eq!((p.bring_minor, p.still_minor), (part, to_do));
    tokio::time::sleep(Duration::from_secs(3)).await;
    cable.online();
    // The app was closed in between.
    drop(app);
    let app = phone_at(&cable.base, &dir);
    app.set_token(Some(token.clone()));
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.online, p.unsent), (true, 0));
    assert!(stop(&app, ids[0]).word.unwrap().sent);
    let row = fx
        .db
        .query_one(
            "SELECT door_outcome, door_method, door_cash, status::text,
                    extract(epoch FROM now() - door_at)::float8 FROM delivery_orders WHERE id = $1",
            &[&Uuid::parse_str(ids[0]).unwrap()],
        )
        .await
        .unwrap();
    assert_eq!(
        row.get::<_, Option<String>>(0).as_deref(),
        Some("delivered")
    );
    assert_eq!(row.get::<_, Option<String>>(1), Some(other.clone()));
    assert_eq!(row.get::<_, Option<i64>>(2), Some(part));
    assert_eq!(
        row.get::<_, String>(3),
        "out_for_delivery",
        "nothing is sold yet"
    );
    assert!(row.get::<_, f64>(4) >= 3.0, "the tap, not its arrival");

    // 3. The shop, while they ride.
    let paid = json!({ "method": other });
    till(
        &teller,
        "POST",
        &format!("/delivery-orders/{}/prepaid", ids[2]),
        paid,
    )
    .await;
    till(
        &teller,
        "POST",
        &format!("/delivery-orders/{}/cancel", ids[3]),
        json!({ "reason": "changed their mind" }),
    )
    .await;
    app.refresh().await;
    let s = stop(&app, ids[2]);
    assert_eq!((s.paid, s.collect_minor), (true, 0));
    let s = stop(&app, ids[3]);
    assert_eq!((s.state, s.name), (TayarStopState::Cancelled, None));
    assert_eq!(app.picture().stops[0].id, ids[3], "bring it back: on top");
    let cannot = TayarWord {
        delivered: true,
        method: Some(cash.clone()),
        ..TayarWord::default()
    };
    assert!(app.say(ids[3], cannot).is_err());
    app.say(
        ids[2],
        TayarWord {
            delivered: true,
            ..TayarWord::default()
        },
    )
    .unwrap();
    app.flush().await;
    let p = app.picture();
    assert_eq!((p.unsent, p.bring_minor, p.done_today), (0, part, 2));
    assert_eq!(p.still_minor, orders[4].1);

    // 4. To another rider, while Karim has no signal.
    cable.offline();
    let mine = TayarWord {
        delivered: true,
        method: Some(cash.clone()),
        ..TayarWord::default()
    };
    app.say(ids[4], mine).unwrap();
    let new = json!({ "branch_id": branch, "name": format!("Sami {}", &name[6..]) });
    let sami = till(&teller, "POST", "/riders", new).await;
    let send = json!({
        "client_ref": Uuid::new_v4(), "branch_id": branch, "rider_id": sami["id"],
        "order_ids": [ids[4]], "from_rider": rider,
    });
    till(&teller, "POST", "/delivery-orders/send", send).await;
    cable.online();
    // Only a refusal for good drops the word and asks for the list here. The
    // cash is in Karim's pocket all the same.
    assert!(app.flush().await);
    let p = app.picture();
    assert_eq!((p.online, p.unsent, p.bring_minor), (true, 0, part));
    assert_eq!(p.notices.len(), 1, "{:?}", p.notices);
    assert!(p.stops.iter().all(|s| s.id != ids[4]));
    let row = fx
        .db
        .query_one(
            "SELECT door_outcome FROM delivery_orders WHERE id = $1",
            &[&Uuid::parse_str(ids[4]).unwrap()],
        )
        .await
        .unwrap();
    assert_eq!(row.get::<_, Option<String>>(0), None, "Sami's to say");

    // 5. The map.
    let served = format!("{}/{branch}.pmtiles", env("RIDER_MAPS_DIR"));
    let streets = |n: u8| [b"PMTiles".to_vec(), vec![n; 3_000_000]].concat();
    std::fs::write(&served, streets(1)).unwrap();
    app.refresh().await;
    let first = app.fetch_map().await.unwrap().expect("the branch's map");
    assert_eq!(std::fs::read(&first).unwrap(), streets(1));
    // A new one, of which a million bytes came before the app was closed. They
    // are marked, to see that only the rest was asked for.
    std::fs::write(&served, streets(2)).unwrap();
    app.refresh().await;
    let mut came = streets(9);
    came.truncate(1_000_000);
    let broken = format!("{dir}/{}.part", map_named(&fx.base, &token).await);
    std::fs::write(&broken, &came).unwrap();
    let second = app.fetch_map().await.unwrap().expect("the new one");
    assert_ne!(first, second);
    came.extend_from_slice(&streets(2)[1_000_000..]);
    assert!(
        std::fs::read(&second).unwrap() == came,
        "the rest, and only it"
    );

    // 6. The count, as the rider said it.
    let count = json!({
        "client_ref": Uuid::new_v4(), "till_id": open.id, "rider_id": rider,
        "lines": [
            { "order_id": ids[0], "method": other, "cash": part },
            { "order_id": ids[2], "method": other, "prepaid": other },
        ],
        "back": [ids[1]], "cash_expected": part, "cash_counted": part,
    });
    till(&teller, "POST", "/rider-hand-ins", count).await;
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.stops.len(), p.bring_minor, p.done_today), (0, 0, 2));
    assert!(p.notices.is_empty(), "they stood before the cashier");
    assert_eq!(p.counts.len(), 1);
    assert!(
        p.counts[0].title.starts_with(&fx.tellers[0].1),
        "{:?}",
        p.counts
    );
    assert!(
        p.counts[0].detail.starts_with("2 orders · "),
        "{:?}",
        p.counts
    );

    // 7. Disconnected.
    till(
        &teller,
        "DELETE",
        &format!("/riders/{rider}/phone"),
        Value::Null,
    )
    .await;
    assert!(app.refresh().await);
    let p = app.picture();
    assert!(!p.connected && p.ended.is_some());
    for d in [dir, other_dir] {
        let _ = std::fs::remove_dir_all(d);
    }
}
