//! Order flow and a line's own dine in / pickup: the REAL `MadarCore` against
//! the REAL backend, two tills on one branch.
//!
//! ```sh
//! MADAR_OB_TESTS=order_flow_backend tool/offline_b_backend.sh
//! ```
//!
//! 1. The branch's switch reaches the tills with the feed.
//! 2. A sale on till A is a unit, preparing, on BOTH tills and on the server;
//!    the customer's tracking page (the receipt's QR) says preparing.
//! 3. Till B hands it over: gone from A's strip, handed over on the server and
//!    on the tracking page.
//! 4. With the cable pulled, A sells and hands over; the token the receipt
//!    printed offline is the one the server knows after the drain.
//! 5. The same drink twice, one going its own way, lands with that line's
//!    `service_mode` on the server and nothing on the other line.

mod common;

use common::*;
use madar_core::checkout::CheckoutInput;
use madar_core::MadarCore;
use std::time::Duration;

async fn until<T>(what: &str, core: &MadarCore, mut f: impl FnMut() -> Option<T>) -> T {
    for _ in 0..40 {
        let _ = core.sync_now().await;
        if let Some(v) = f() {
            return v;
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
    panic!("{what}: never happened");
}

async fn server_step(fx: &Fixture, unit: &str) -> Option<String> {
    let id = uuid::Uuid::parse_str(unit).unwrap();
    fx.db
        .query_opt("SELECT step FROM order_flow_units WHERE id = $1", &[&id])
        .await
        .unwrap()
        .map(|r| r.get(0))
}

async fn tracking(base: &str, token: &str) -> serde_json::Value {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let r = reqwest::Client::new()
        .get(format!("{base}/public/order-flow/{token}"))
        .send()
        .await
        .expect("the tracking page's call");
    assert!(r.status().is_success(), "tracking {token}: {}", r.status());
    r.json().await.expect("tracking json")
}

#[tokio::test]
#[ignore]
async fn order_flow_and_line_modes_across_two_tills_and_an_offline_stretch() {
    let fx = fixture(2).await;
    let branch = uuid::Uuid::parse_str(&fx.branch).unwrap();
    fx.db
        .execute(
            "UPDATE branches SET order_flow_enabled = true, order_flow_receipt_qr = true WHERE id = $1",
            &[&branch],
        )
        .await
        .expect("switch the order flow on");
    let (ta, tb) = (fx.tellers[0].1.clone(), fx.tellers[1].1.clone());
    let (pa, pb) = (Proxy::start(&fx.base).await, Proxy::start(&fx.base).await);
    let a = core_at(&pa.base, &temp_db("flow_a"), &ta, &fx.branch).await;
    let b = core_at(&pb.base, &temp_db("flow_b"), &tb, &fx.branch).await;
    a.open_till(5_000, Some("flow A".into()))
        .await
        .expect("open A");
    b.open_till(5_000, Some("flow B".into()))
        .await
        .expect("open B");
    let cash = method(&a, true).expect("a cash method");

    // 1. The switch reached both tills.
    until("A hears the switch", &a, || {
        a.order_flow_settings().enabled.then_some(())
    })
    .await;
    until("B hears the switch", &b, || {
        b.order_flow_settings().enabled.then_some(())
    })
    .await;

    // 2. A sells: a unit on both tills and on the server.
    let before = a.order_flow_units(false).len();
    sell(&a, 1, &cash, 1_000_000).await;
    settle(&a, 120).await;
    let unit = until("A's sale is a unit", &a, || {
        a.order_flow_units(false)
            .into_iter()
            .skip(before)
            .next_back()
    })
    .await;
    assert_eq!(
        (unit.kind.as_str(), unit.step.as_str()),
        ("counter", "preparing")
    );
    let token = unit
        .track_token
        .clone()
        .expect("a counter unit has a tracking token");
    assert_eq!(
        server_step(&fx, &unit.id).await.as_deref(),
        Some("preparing")
    );
    until("B sees A's order", &b, || {
        b.order_flow_units(false)
            .into_iter()
            .find(|u| u.id == unit.id)
    })
    .await;
    let page = tracking(&fx.base, &token).await;
    assert!(
        page.to_string().contains("preparing"),
        "tracking page: {page}"
    );
    if let Some(url) = unit
        .order_id
        .as_deref()
        .and_then(|o| a.order_flow_track_url_of_order(o))
    {
        assert!(
            url.ends_with(&token),
            "the receipt's link carries the token: {url}"
        );
    }

    // 3. B hands it over.
    b.order_flow_hand_over(unit.id.clone())
        .await
        .expect("B hands over");
    settle(&b, 120).await;
    until("it left A's strip", &a, || {
        (!a.order_flow_units(false).iter().any(|u| u.id == unit.id)).then_some(())
    })
    .await;
    assert_eq!(
        server_step(&fx, &unit.id).await.as_deref(),
        Some("handed_over")
    );
    assert!(tracking(&fx.base, &token)
        .await
        .to_string()
        .contains("handed_over"));

    // 4. The cable is pulled: A sells and hands over offline.
    pa.offline();
    for _ in 0..3 {
        a.refresh_connectivity().await;
    }
    let known: Vec<String> = a.order_flow_units(true).into_iter().map(|u| u.id).collect();
    sell(&a, 1, &cash, 1_000_000).await;
    let offline = a
        .order_flow_units(false)
        .into_iter()
        .find(|u| !known.contains(&u.id))
        .expect("an offline sale enters the flow at once");
    let offline_token = offline
        .track_token
        .clone()
        .expect("the offline receipt's token");
    assert_eq!(
        server_step(&fx, &offline.id).await,
        None,
        "the server has not heard yet"
    );
    a.order_flow_hand_over(offline.id.clone())
        .await
        .expect("hand over offline");
    assert!(!a.order_flow_units(false).iter().any(|u| u.id == offline.id));
    pa.online();
    for _ in 0..3 {
        a.refresh_connectivity().await;
    }
    settle(&a, 180).await;
    assert_eq!(
        server_step(&fx, &offline.id).await.as_deref(),
        Some("handed_over")
    );
    let stored: uuid::Uuid = fx
        .db
        .query_one(
            "SELECT track_token FROM order_flow_units WHERE id = $1",
            &[&uuid::Uuid::parse_str(&offline.id).unwrap()],
        )
        .await
        .unwrap()
        .get(0);
    assert_eq!(
        stored.to_string(),
        offline_token,
        "the token printed offline is the server's"
    );
    assert!(tracking(&fx.base, &offline_token)
        .await
        .to_string()
        .contains("handed_over"));

    // 5. The same drink twice, one going its own way: two lines, one key each.
    let item = a
        .list_menu_items()
        .expect("items")
        .into_iter()
        .find(|i| i.base_price_minor > 0)
        .expect("a priced item");
    a.cart_add(
        None,
        item.id.clone(),
        item.name.clone(),
        item.base_price_minor,
    )
    .expect("add");
    let own = a.cart_lines(None).expect("cart")[0].key.clone();
    a.cart_set_line_dine_in(None, own, Some(true))
        .expect("its own way");
    let lines = a
        .cart_add(
            None,
            item.id.clone(),
            item.name.clone(),
            item.base_price_minor,
        )
        .expect("add again");
    assert_eq!(
        lines.len(),
        2,
        "the same drink once each way: {:?}",
        lines.iter().map(|l| &l.key).collect::<Vec<_>>()
    );
    assert_eq!(lines.iter().filter(|l| l.dine_in == Some(true)).count(), 1);
    let receipt = a
        .checkout(
            None,
            CheckoutInput {
                sold_by: None,
                serve_split: None,
                payment_method_id: cash.clone(),
                amount_tendered_minor: 10_000_000,
                tip_minor: 0,
                tip_payment_method_id: None,
                customer_name: None,
                notes: None,
                splits: vec![],
                loyalty_customer_id: None,
                dine_in: false,
                customer_id: None,
                loyalty_redemptions: vec![],
            },
        )
        .await
        .expect("checkout");
    settle(&a, 120).await;
    let key = uuid::Uuid::parse_str(&receipt.local_order_id).unwrap();
    let rows = fx
        .db
        .query(
            "SELECT oi.menu_item_id::text, oi.service_mode, o.service_mode
               FROM order_items oi JOIN orders o ON o.id = oi.order_id
              WHERE o.id = $1 OR o.idempotency_key = $1 ORDER BY oi.service_mode NULLS LAST",
            &[&key],
        )
        .await
        .expect("the sale's lines");
    assert_eq!(rows.len(), 2, "the sale landed with two lines");
    let got: Vec<(String, Option<String>, String)> = rows
        .iter()
        .map(|r| (r.get(0), r.get(1), r.get(2)))
        .collect();
    assert_eq!(
        got[0],
        (
            item.id.clone(),
            Some("dine_in".to_string()),
            "takeaway".to_string()
        )
    );
    assert_eq!(
        (got[1].0.clone(), got[1].1.clone()),
        (item.id.clone(), None)
    );
}
