//! A till's day on the separate edition: the REAL core built with `edition`
//! against the edition's REAL server, through its own routes only.
//!
//! ```sh
//! MADAR_ED_BASE=http://127.0.0.1:5340 MADAR_ED_CODE=12345678 MADAR_ED_NAME=Sara MADAR_ED_PIN=123456 \
//!   cargo test -p madar-core --features edition,backend-tests --test edition_backend -- --ignored
//! ```
//! The code is a fresh activation code of a branch with a menu, a cash method,
//! one table and one discount; the person may sell, void and refund.

mod common;

use common::*;
use madar_core::checkout::CheckoutInput;
use madar_core::session::{LoginMode, LoginRequest};
use madar_core::{MadarConfig, MadarCore};

fn pay(method: &str, tendered: i64) -> CheckoutInput {
    CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: method.into(),
        amount_tendered_minor: tendered,
        tip_minor: 0,
        tip_payment_method_id: None,
        customer_name: None,
        notes: None,
        splits: vec![],
        loyalty_customer_id: None,
        dine_in: false,
        customer_id: None,
        loyalty_redemptions: vec![],
    }
}

async fn bill(core: &MadarCore, table: &str, method: &str) {
    let item = core.list_menu_items().unwrap().remove(0);
    core.seat_table(table.into(), Some(2)).await.expect("seat");
    core.cart_add(
        Some(table.into()),
        item.id.clone(),
        item.name.clone(),
        item.base_price_minor,
    )
    .expect("add to the table");
    let fired = core
        .fire_ticket(Some(table.into()), None, None, Some(2), None, None)
        .await
        .expect("send the round");
    let till = core.current_till().unwrap().expect("a till").id;
    core.settle_ticket(
        fired.ticket_id,
        till,
        method.into(),
        Some(10_000_000),
        None,
        None,
        None,
        None,
        None,
        None,
        vec![],
        vec![],
        false,
        None,
        None,
        None,
    )
    .await
    .expect("settle the bill");
    core.clear_table(table.into()).await.expect("clear");
}

#[tokio::test(flavor = "multi_thread")]
#[ignore]
async fn a_day_with_the_server_there_gone_and_back() {
    let proxy = Proxy::start(&env("MADAR_ED_BASE")).await;
    let db = temp_db("edition");
    let core = MadarCore::new(MadarConfig {
        base_url: proxy.base.clone(),
        environment: "dev".into(),
        db_path: db.clone(),
        locale: "en".into(),
        app_version: Some("1.0.0".into()),
    })
    .expect("core");
    let branch = core
        .activate_device(env("MADAR_ED_CODE"))
        .await
        .expect("activate");
    let who = || LoginRequest {
        mode: LoginMode::Pin,
        name: Some(env("MADAR_ED_NAME")),
        pin: Some(env("MADAR_ED_PIN")),
        branch_id: Some(branch.id.clone()),
        email: None,
        password: None,
        org_id: None,
    };
    let session = core.sign_in(who()).await.expect("sign in");
    assert!(session.online && session.org_id.is_none(), "{session:?}");
    core.refresh_catalog().await.expect("the menu");
    core.sync_full().await.expect("the first snapshot");
    let status = core.sync_status();
    assert_eq!(status.freshness.state, "fresh", "{status:?}");

    let presets = core.list_discounts().expect("the discounts");
    assert!(!presets.is_empty(), "the branch has a discount");

    let floor = core.floor_layout().expect("the floor");
    let table = floor.tables.first().expect("a table").id.clone();
    let cash = method(&core, true).expect("a cash method");
    core.open_till(50_000, None).await.expect("open the till");

    // With the server there.
    sell(&core, 2, &cash, 10_000_000).await;
    bill(&core, &table, &cash).await;
    settle(&core, 60).await;

    // Gone: a person signs in from the device, sells, runs a bill.
    proxy.offline();
    core.refresh_connectivity().await;
    core.logout(false).expect("sign out");
    let session = core.sign_in(who()).await.expect("sign in offline");
    assert!(!session.online);
    let sale = sell(&core, 1, &cash, 10_000_000).await;
    bill(&core, &table, &cash).await;
    let r = core
        .checkout(None, pay(&cash, 0))
        .await
        .map(|r| r.local_order_id);
    assert!(r.is_err(), "an empty cart is not a sale: {r:?}");
    assert!(core.pending_outbox_count().unwrap() > 0);

    // Back: everything goes out once, nothing is stuck.
    proxy.online();
    core.refresh_connectivity().await;
    core.sign_in(who()).await.expect("sign in again");
    settle(&core, 90).await;

    let item = core.list_menu_items().unwrap().remove(0);
    let orders = core.list_till_orders().await.expect("the till's sales");
    assert_eq!(orders.len(), 4, "each sale once: {orders:?}");
    assert!(
        orders.iter().all(|o| o.id != sale),
        "every row took the server's id: {orders:?}"
    );
    // Read live, not from the feed: the server's answer must still parse (stage.py `trim`).
    core.search_orders(None, None, None, None, None, 1)
        .await
        .expect("search every till");
    let sale = orders[0].id.clone();
    core.refund_order(
        sale,
        item.base_price_minor,
        "cash".into(),
        "other".into(),
        Some("test".into()),
    )
    .await
    .expect("refund");
    settle(&core, 60).await;
    let report = close_with_count(&core).await;
    settle(&core, 60).await;
    let f = figures(&report);
    assert_eq!(f["refunds_issued"], item.base_price_minor, "{f:?}");
    assert!(core.current_till().unwrap().is_none_or(|t| !t.is_open));
    println!("FIGURES {f:#?}");

    // The device's own file keeps nothing of what the edition does not have.
    let conn = rusqlite::Connection::open(&db).unwrap();
    let tables: Vec<String> = conn
        .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
        .unwrap()
        .query_map([], |r| r.get(0))
        .unwrap()
        .map(Result::unwrap)
        .collect();
    assert!(
        !tables
            .iter()
            .any(|t| t.contains("dawam") || t.contains("staff")),
        "{tables:?}"
    );
    println!("TABLES {tables:?}");
    println!("REQUESTS {:#?}", take_requests());
}
