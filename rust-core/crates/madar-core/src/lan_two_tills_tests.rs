//! Two tills of one shop talking over its own network, end to end and in
//! either build: each reads the branch's network key from its server's offline
//! bundle, starts the same relay the app starts (on an in-process network),
//! and what one takes the other shows. The separate edition has its own bundle
//! path, header names and service name; the network itself is the same.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use crate::lan::{LanRelay, LanTransport};
use crate::testkit::{self, Stub, StubResponse, BRANCH, ORG, TELLER};
use crate::MadarCore;

/// The shop's Wi-Fi: address -> the relay there.
#[derive(Default)]
struct Wifi(Mutex<HashMap<String, Arc<LanRelay>>>);

impl Wifi {
    fn join(&self, relay: &Arc<LanRelay>) {
        let mut on = self.0.lock().unwrap();
        let address = format!("10.0.0.{}", on.len() + 1);
        on.insert(address, relay.clone());
    }

    /// Every device broadcasts one beacon, and every other hears it from the
    /// sender's address: the only way they learn of each other here.
    fn beacons(&self) {
        let on = self.0.lock().unwrap();
        for (from, sender) in on.iter() {
            let beacon = sender.beacon();
            for (to, relay) in on.iter() {
                if to != from {
                    relay.hear_beacon(&beacon, from.parse().unwrap());
                }
            }
        }
    }
}

impl LanTransport for Wifi {
    fn send(&self, host: &str, _port: u16, line: String) {
        // An answer in this network is addressed to the device itself.
        let to = {
            let on = self.0.lock().unwrap();
            on.get(host)
                .or_else(|| on.values().find(|r| r.advert().device_id == host))
                .cloned()
        };
        if let Some(to) = to {
            tokio::spawn(async move { to.deliver_line(&line).await });
        }
    }
}

/// The server answers the offline bundle, then the internet is out: it takes
/// no sale and no bill, so none can reach a till through it. An empty key: a
/// server that gives none.
async fn server(branch_key: &'static str) -> Stub {
    Stub::start(move |req| {
        let bundle = if crate::EDITION {
            "/auth/offline-bundle".to_string()
        } else {
            format!("/orgs/{ORG}/offline-auth-bundle")
        };
        let asks = req.path.starts_with(&bundle)
            && req.header("x-madar-device-token").as_deref() == Some("cred-1");
        if !asks {
            return Some(StubResponse::hangup());
        }
        Some(
            StubResponse::json(
                200,
                serde_json::json!({ "org_id": ORG, "generated_at": "2026-12-28T09:00:00Z",
                    // A till believes a peer only about people on this list.
                    "tellers": [{ "user_id": TELLER, "name": "Sara", "role": "teller",
                                  "is_active": true, "offline_pin_hash": null }],
                    "lan_secret": "", "branch_id": BRANCH,
                    "lan_branch_key": branch_key.repeat(32) }),
            )
            // The edition's bundle is under `/auth/`.
            .on_auth(),
        )
    })
    .await
}

/// What the shop sells, as every till's menu holds it: a round on its way
/// carries ids, and each till names them from its own menu.
fn menu() -> String {
    let rows: Vec<serde_json::Value> = [("Burger", 5_000), ("Cola", 1_000), ("Fries", 2_000)]
        .iter()
        .map(|(name, price)| {
            serde_json::json!({
                "id": item(&name.to_lowercase()), "org_id": ORG, "kind": "item",
                "category_id": "00000000-0000-0000-0000-00000000ca01",
                "name": name, "name_translations": {}, "description_translations": {},
                "base_price": price, "is_active": true, "sizes": [], "addon_slots": [],
                "allowed_addon_ids": [], "optional_fields": [], "recipes": [],
                "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
            })
        })
        .collect();
    serde_json::json!(rows).to_string()
}

/// A till that signed in online once: the key it holds is the server's.
async fn signed_in(stub: &Stub) -> Arc<MadarCore> {
    let core = testkit::online_core(&stub.base, "").await;
    core.store
        .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-1")
        .unwrap();
    core.store
        .kv_put(
            crate::menu::K_PAYMENT_METHODS,
            r##"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}]"##,
        )
        .unwrap();
    core.store
        .kv_put(crate::menu::K_MENU_ITEMS, &menu())
        .unwrap();
    assert_eq!(core.list_menu_items().unwrap().len(), 3);
    let snapshot = core.current_session().unwrap();
    core.refresh_offline_bundle(ORG, &snapshot).await;
    core
}

/// The same, on the shop's network.
async fn till(stub: &Stub, wifi: &Arc<Wifi>) -> (Arc<MadarCore>, Arc<LanRelay>) {
    let core = signed_in(stub).await;
    let relay = core.lan_start_virtual(wifi.clone()).unwrap();
    wifi.join(&relay);
    (core, relay)
}

fn orders(core: &MadarCore) -> i64 {
    core.store
        .with_conn(|c| Ok(c.query_row("SELECT COUNT(*) FROM ledger_orders", [], |r| r.get(0))?))
        .unwrap()
}

/// Up to two seconds for what is on the Wi-Fi to land.
async fn settles(what: impl Fn() -> bool) -> bool {
    for _ in 0..100 {
        if what() {
            return true;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    false
}

fn item(name: &str) -> String {
    uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, name.as_bytes()).to_string()
}

fn cash() -> crate::checkout::CheckoutInput {
    crate::checkout::CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: "00000000-0000-0000-0000-0000000000e1".into(),
        amount_tendered_minor: 1_000,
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

/// `a` opens a bill and rings a sale. The bill's id.
async fn trade(a: &MadarCore) -> String {
    a.cart_add(None, item("burger"), "Burger".into(), 5_000)
        .unwrap();
    let bill = a
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    a.open_till(0, None).await.unwrap();
    a.cart_add(None, item("cola"), "Cola".into(), 1_000)
        .unwrap();
    a.checkout(None, cash()).await.unwrap();
    assert_eq!(orders(a), 1, "its own sale");
    assert_eq!(dishes(a).await, ["Burger"], "its own bill");
    assert_eq!(a.store.dead_count().unwrap(), 0, "no server refused either");
    bill
}

/// The names on every open bill `core` shows, sorted.
async fn dishes(core: &MadarCore) -> Vec<String> {
    let mut names = Vec::new();
    for bill in core.list_open_tickets().await.unwrap() {
        names.extend(bill.lines.iter().map(|l| l.name.clone()));
    }
    names.sort();
    names
}

async fn shows(core: &MadarCore, expected: &[&str]) {
    let mut last = Vec::new();
    for _ in 0..100 {
        last = dishes(core).await;
        if last == expected {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    assert_eq!(last, expected);
}

#[tokio::test]
async fn lan_two_tills_find_each_other_and_exchange_rounds_and_sales() {
    let stub = server("bb").await;
    let wifi = Arc::new(Wifi::default());
    let ((a, ra), (b, rb)) = (till(&stub, &wifi).await, till(&stub, &wifi).await);
    assert_eq!(a.lan_key(BRANCH), Some(vec![0xbb; 32]), "the server's key");
    assert_ne!(a.lan_device_id(), b.lan_device_id());
    assert_eq!((ra.peer_count(), rb.peer_count()), (0, 0));
    wifi.beacons();
    assert_eq!((ra.peer_count(), rb.peer_count()), (1, 1), "found");

    let bill = trade(&a).await;
    assert!(settles(|| orders(&b) == 1).await, "the sale crossed");
    shows(&b, &["Burger"]).await;
    // The other till adds a round to that bill, and the first one sees it.
    b.cart_add(None, item("fries"), "Fries".into(), 2_000)
        .unwrap();
    b.add_ticket_round(None, bill).await.unwrap();
    shows(&a, &["Burger", "Fries"]).await;
    shows(&b, &["Burger", "Fries"]).await;
    assert_eq!(a.list_open_tickets().await.unwrap().len(), 1, "one bill");
    assert_eq!(ra.stats().bad_signature + rb.stats().bad_signature, 0);
}

/// A till that was off when the other one traded hears it all as soon as they
/// find each other.
#[tokio::test]
async fn lan_a_till_that_was_away_catches_up_from_the_other() {
    let stub = server("bb").await;
    let wifi = Arc::new(Wifi::default());
    let (a, _) = till(&stub, &wifi).await;
    trade(&a).await;
    let (b, _) = till(&stub, &wifi).await;
    assert_eq!(orders(&b), 0);
    wifi.beacons();
    assert!(settles(|| orders(&b) == 1).await, "the sale crossed");
    shows(&b, &["Burger"]).await;
}

/// Another key finds nobody, is told nothing and is believed about nothing,
/// even when it knows every address.
#[tokio::test]
async fn lan_a_device_with_another_key_is_refused_both_ways() {
    let (ours, theirs) = (server("bb").await, server("cc").await);
    let wifi = Arc::new(Wifi::default());
    let ((a, ra), (b, rb)) = (till(&ours, &wifi).await, till(&theirs, &wifi).await);
    wifi.beacons();
    assert_ne!(a.lan_key(BRANCH), b.lan_key(BRANCH));
    assert_eq!((ra.peer_count(), rb.peer_count()), (0, 0));
    ra.set_manual_hub(Some(("10.0.0.2".into(), 1)));
    rb.set_manual_hub(Some(("10.0.0.1".into(), 1)));
    trade(&a).await;
    trade(&b).await;
    ra.heartbeat().await;
    rb.heartbeat().await;
    let refused = || ra.stats().bad_signature > 0 && rb.stats().bad_signature > 0;
    assert!(settles(refused).await, "refused, not unheard");
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!((ra.stats().accepted, rb.stats().accepted), (0, 0));
    assert_eq!((orders(&a), orders(&b)), (1, 1), "each its own only");
    assert_eq!(dishes(&a).await.len(), 1);
    assert_eq!(dishes(&b).await.len(), 1);
}

/// With no key at all a device does not get on the network, and what it sends
/// unsigned is refused.
#[tokio::test]
async fn lan_a_device_without_the_key_is_refused() {
    let (ours, none) = (server("bb").await, server("").await);
    let wifi = Arc::new(Wifi::default());
    let (a, ra) = till(&ours, &wifi).await;
    let stranger = signed_in(&none).await;
    assert_eq!(stranger.lan_key(BRANCH), None);
    assert!(stranger.lan_start_virtual(wifi.clone()).is_err());

    // The till's own beacon with its signature broken or taken off.
    let signed: serde_json::Value = serde_json::from_str(&ra.beacon()).unwrap();
    for sig in ["", "00", &"0".repeat(64)] {
        let mut forged = signed.clone();
        assert!(forged["sig"].is_string());
        forged["sig"] = sig.into();
        // As another device, so it is the signature that is refused.
        let body = forged["msg"].as_str().unwrap();
        forged["msg"] = body.replace(&a.lan_device_id(), "stranger").into();
        ra.hear_beacon(&forged.to_string(), "10.0.0.9".parse().unwrap());
        ra.deliver_line(&format!("MSG {forged}")).await;
        ra.deliver_line(&format!("SYNC {forged}")).await;
    }
    assert_eq!(ra.peer_count(), 0);
    assert_eq!(ra.stats().accepted, 0);
    assert_eq!(ra.stats().bad_signature, 6, "each one refused");
}

/// The edition's app and core name the same service: `tool/edition/stage.py`
/// renames the app's, this pins the core's.
#[test]
fn lan_the_service_name_is_the_builds_own() {
    let name = crate::lan::SERVICE_TYPE;
    if crate::EDITION {
        assert_eq!(name, "_till._tcp.local.");
    } else {
        assert_eq!(name, "_madar._tcp.local.");
    }
}
