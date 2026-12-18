//! "Who's serving?" split across the items of a sale, end to end: the REAL
//! `MadarCore` against the REAL backend, on a database seeded through the API
//! (owner, 2026-12-04; the walk).
//!
//! Ignored by `cargo test`. Seed a throwaway database with the walk's seed
//! script (`~/work/serve-split/walk/seed.py`, the teller-pick walk's seed plus
//! a second priced item: a paid "Walk Cafe" with an owner, a manager, tellers
//! Mona / Karim / Aya and a waiter), start the backend on a copy of it, then:
//!
//! ```sh
//! MADAR_TP_SEED=<seed.json> MADAR_OB_BASE=http://127.0.0.1:<port> \
//!   MADAR_OB_DB=postgres://…/<copy> MADAR_OB_BRANCH=<seed.json paid.branch_id> \
//!   cargo test -p madar-core --features backend-tests --test serve_split_backend \
//!   -- --ignored --nocapture
//! ```
//! (`~/work/serve-split/walk/run.sh` does all of it.)
//!
//! ONE test: each step stands on the one before (the same device and till).
//! Every check is recorded and the walk goes on past a failed one, so a run
//! reports every defect; the test fails at the end with the list.
//!
//! 1. Switch on. Three lattes and a cake: Mona two lattes, Karim the third and
//!    the cake, a 10.00 tip stated 2.00 / 8.00. Not whole is refused before
//!    anything is queued; whole, the server stores who served each line, each
//!    person's part (adding up to the order), the tip as stated, and `sold_by`
//!    = Mona (the largest share).
//! 2. The same split rung OFFLINE replays with its split.
//! 3. A split that gives everything to Karim is a plain sale: `sold_by`
//!    Karim, nothing else on the server.
//! 4. A table's bill settled with a split by bill line.
//! 5. The till's own "By person" is the server's (`GET /tills/{id}/report`),
//!    and adds up to the till's payments.
//! 6. The Tellers report credits money by item and adds up to the sales.

mod common;

use common::*;
use madar_core::checkout::CheckoutInput;
use madar_core::error::CoreError;
use madar_core::serve_split::{self, ServeDraft, ServeLine, SPLIT_NOT_WHOLE};
use madar_core::MadarCore;
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::{Duration, Instant};
use uuid::Uuid;

// ---------------------------------------------------------------------------
// The seed (seed.json from the walk's seed script).

struct Seed(Value);

impl Seed {
    fn load() -> Seed {
        let path = env("MADAR_TP_SEED");
        let text = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"));
        Seed(serde_json::from_str(&text).expect("seed.json"))
    }
    fn s(&self, ptr: &str) -> String {
        self.0
            .pointer(ptr)
            .and_then(Value::as_str)
            .unwrap_or_else(|| panic!("seed.json has no {ptr}"))
            .to_string()
    }
}

// ---------------------------------------------------------------------------
// The owner's / manager's API, as the dashboard calls it.

fn http() -> reqwest::Client {
    let _ = rustls::crypto::ring::default_provider().install_default();
    reqwest::Client::new()
}

async fn call(
    base: &str,
    token: &str,
    method: reqwest::Method,
    path: &str,
    body: Option<Value>,
) -> (u16, Value) {
    let mut r = http()
        .request(method, format!("{base}{path}"))
        .bearer_auth(token);
    if let Some(b) = body {
        r = r.json(&b);
    }
    let res = r.send().await.expect("request");
    let status = res.status().as_u16();
    let text = res.text().await.unwrap_or_default();
    (
        status,
        serde_json::from_str(&text).unwrap_or(Value::String(text)),
    )
}

/// Email sign-in; the login limiter is per address, so a 429 waits and retries.
async fn login(base: &str, email: &str, password: &str) -> String {
    let deadline = Instant::now() + Duration::from_secs(120);
    loop {
        let (s, v) = call(
            base,
            "",
            reqwest::Method::POST,
            "/auth/login",
            Some(json!({ "email": email, "password": password })),
        )
        .await;
        if s == 429 && Instant::now() < deadline {
            tokio::time::sleep(Duration::from_secs(3)).await;
            continue;
        }
        assert_eq!(s, 200, "login {email}: {v}");
        return v["token"].as_str().unwrap().to_string();
    }
}

async fn set_switch(base: &str, owner: &str, branch: &str, on: bool) -> (u16, Value) {
    let r = call(
        base,
        owner,
        reqwest::Method::PATCH,
        &format!("/branches/{branch}"),
        Some(json!({ "pick_teller_at_checkout": on })),
    )
    .await;
    eprintln!(
        "PATCH /branches/{branch} pick_teller_at_checkout={on} -> {} {}",
        r.0,
        r.1.get("pick_teller_at_checkout").unwrap_or(&Value::Null)
    );
    r
}

// ---------------------------------------------------------------------------
// The device.

async fn device(base: &str, db: &str, name: &str, pin: &str, branch: &str) -> Arc<MadarCore> {
    let core = signed_in_pin(base, db, name, branch, pin).await;
    core.refresh_connectivity().await;
    core.refresh_catalog().await.expect("catalog");
    core.sync_full().await.expect("first snapshot");
    core
}

fn input(
    method: &str,
    tip: i64,
    sold_by: Option<&str>,
    split: Option<ServeDraft>,
) -> CheckoutInput {
    CheckoutInput {
        sold_by: sold_by.map(str::to_string),
        serve_split: split,
        payment_method_id: method.to_string(),
        amount_tendered_minor: 1_000_000,
        tip_minor: tip,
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

async fn server_order_by(fx: &Fixture, sql: &str, key: &str) -> Option<Uuid> {
    fx.db
        .query_opt(sql, &[&key.to_string()])
        .await
        .unwrap()
        .map(|r| r.get(0))
}

// ---------------------------------------------------------------------------
// Recording checks: the walk goes on past a failure and reports them all.

#[derive(Default)]
struct Walk {
    fails: Vec<String>,
}

impl Walk {
    fn check(&mut self, scenario: &str, ok: bool, what: impl Into<String>) -> bool {
        let what = what.into();
        if ok {
            eprintln!("ok   [{scenario}] {what}");
        } else {
            eprintln!("FAIL [{scenario}] {what}");
            self.fails.push(format!("[{scenario}] {what}"));
        }
        ok
    }
    fn eq<T: PartialEq + std::fmt::Debug>(
        &mut self,
        scenario: &str,
        what: &str,
        got: T,
        want: T,
    ) -> bool {
        let ok = got == want;
        self.check(scenario, ok, format!("{what}: got {got:?}, want {want:?}"))
    }
}

/// The server's view of one order (`GET /orders/{id}`).
async fn order_json(base: &str, token: &str, id: Uuid) -> Value {
    let (s, v) = call(
        base,
        token,
        reqwest::Method::GET,
        &format!("/orders/{id}"),
        None,
    )
    .await;
    assert_eq!(s, 200, "GET /orders/{id}: {v}");
    v
}

fn person_lines_local(
    r: &madar_core::till::TillReportView,
) -> Vec<(Option<String>, String, i64, i64, i64)> {
    let mut v: Vec<_> = r
        .by_person
        .iter()
        .map(|p| {
            (
                p.person_id.clone(),
                p.name.clone(),
                p.order_count,
                p.total_minor,
                p.tips_minor,
            )
        })
        .collect();
    v.sort();
    v
}

fn person_lines_server(report: &Value) -> Vec<(Option<String>, String, i64, i64, i64)> {
    let mut v: Vec<_> = report["by_person"]
        .as_array()
        .map(|a| {
            a.iter()
                .map(|p| {
                    (
                        p["person_id"].as_str().map(str::to_string),
                        p["name"]
                            .as_str()
                            .unwrap_or(madar_core::till::UNKNOWN_PERSON)
                            .to_string(),
                        p["order_count"].as_i64().unwrap_or(-1),
                        p["total"].as_i64().unwrap_or(-1),
                        p["tips"].as_i64().unwrap_or(-1),
                    )
                })
                .collect()
        })
        .unwrap_or_default();
    v.sort();
    v
}

// ---------------------------------------------------------------------------

/// Put `n` of the named seed item in the takeaway cart.
fn add(core: &MadarCore, name: &str, n: usize) {
    let item = core
        .list_menu_items()
        .expect("items")
        .into_iter()
        .find(|i| i.name == name)
        .unwrap_or_else(|| panic!("the seed has no item named {name}"));
    for _ in 0..n {
        core.cart_add(
            None,
            item.id.clone(),
            item.name.clone(),
            item.base_price_minor,
        )
        .expect("add");
    }
}

/// Three lattes and a cake; the lines as "Split by item" lists them.
fn basket(core: &MadarCore) -> Vec<ServeLine> {
    add(core, "Walk Latte", 3);
    add(core, "Walk Cake", 1);
    core.serve_lines_cart(None).expect("the cart's lines")
}

/// `first` gets `units` of the lattes; `rest` everything else.
fn split(lines: &[ServeLine], first: &str, units: i64, rest: &str) -> ServeDraft {
    let latte = lines
        .iter()
        .find(|l| l.name == "Walk Latte")
        .expect("the latte line");
    let d = serve_split::set_units(lines, &ServeDraft::default(), &latte.key, first, units);
    serve_split::rest_to(lines, &d, rest)
}

/// `(name, units, total, tip)` of each share, by name.
fn shares_of(order: &Value) -> Vec<(String, i64, i64, i64)> {
    let mut v: Vec<_> = order["serve_shares"]
        .as_array()
        .map(|a| {
            a.iter()
                .map(|s| {
                    (
                        s["name"].as_str().unwrap_or("?").to_string(),
                        s["units"].as_i64().unwrap_or(-1),
                        s["total"].as_i64().unwrap_or(-1),
                        s["tip"].as_i64().unwrap_or(-1),
                    )
                })
                .collect()
        })
        .unwrap_or_default();
    v.sort();
    v
}

/// `item name -> [(person name, units)]` of the order's lines.
fn lines_of(order: &Value) -> Vec<(String, Vec<(String, i64)>)> {
    let mut v: Vec<_> = order["items"]
        .as_array()
        .map(|a| {
            a.iter()
                .map(|i| {
                    let mut by: Vec<(String, i64)> = i["served_by"]
                        .as_array()
                        .map(|b| {
                            b.iter()
                                .map(|p| {
                                    (
                                        p["name"].as_str().unwrap_or("?").to_string(),
                                        p["units"].as_i64().unwrap_or(-1),
                                    )
                                })
                                .collect()
                        })
                        .unwrap_or_default();
                    by.sort();
                    (i["item_name"].as_str().unwrap_or("?").to_string(), by)
                })
                .collect()
        })
        .unwrap_or_default();
    v.sort();
    v
}

/// Every figure of the shares adds up to the order's own.
fn adds_up(w: &mut Walk, sc: &str, o: &Value) {
    let shares = o["serve_shares"].as_array().cloned().unwrap_or_default();
    for (share_key, order_key) in [
        ("subtotal", "subtotal"),
        ("discount", "discount_amount"),
        ("tax", "tax_amount"),
        ("service_charge", "service_charge_amount"),
        ("total", "total_amount"),
        ("tip", "tip_amount"),
    ] {
        let sum: i64 = shares
            .iter()
            .map(|s| s[share_key].as_i64().unwrap_or(0))
            .sum();
        w.eq(
            sc,
            &format!("the people's {share_key} adds up to the order's"),
            sum,
            o[order_key].as_i64().unwrap_or(0),
        );
    }
}

async fn server_order(fx: &Fixture, base: &str, token: &str, local_id: &str) -> Option<Value> {
    let id = server_order_by(
        fx,
        "SELECT id FROM orders WHERE idempotency_key::text = $1",
        local_id,
    )
    .await?;
    Some(order_json(base, token, id).await)
}

#[tokio::test]
#[ignore]
async fn a_sale_is_split_across_the_people_who_served_it_end_to_end() {
    let seed = Seed::load();
    let fx = fixture(0).await;
    let base = fx.base.clone();
    let branch = fx.branch.clone();
    assert_eq!(
        branch,
        seed.s("/paid/branch_id"),
        "MADAR_OB_BRANCH is the seed's paid branch"
    );
    let mona = seed.s("/paid/tellers/Mona/id");
    let karim = seed.s("/paid/tellers/Karim/id");
    let aya = seed.s("/paid/tellers/Aya/id");
    let owner = login(
        &base,
        &seed.s("/paid/owner/email"),
        &seed.s("/paid/owner/password"),
    )
    .await;
    let mut w = Walk::default();

    // ── 1. A split sale, online ──────────────────────────────────────────
    let sc = "1 split sale";
    let (st, _) = set_switch(&base, &owner, &branch, true).await;
    w.check(
        sc,
        (200..300).contains(&st),
        format!("owner PATCH switch on -> {st}"),
    );
    let proxy = Proxy::start(&base).await;
    let db = temp_db("serve-split");
    let core = device(
        &proxy.base,
        &db,
        "Aya",
        &seed.s("/paid/tellers/Aya/pin"),
        &branch,
    )
    .await;
    let till_id = core
        .open_till(10_000, Some("serve split walk".into()))
        .await
        .expect("open")
        .till
        .expect("a till")
        .id;
    let cash = method(&core, true).expect("a cash method");
    core.sync_now().await.expect("pull");
    w.check(
        sc,
        core.teller_pick().required,
        "the branch asks who's serving",
    );

    let lines = basket(&core);
    eprintln!("LINES {lines:?}");
    w.eq(
        sc,
        "the split lists the cart's lines",
        lines
            .iter()
            .map(|l| (l.name.clone(), l.qty))
            .collect::<Vec<_>>(),
        vec![("Walk Latte".to_string(), 3), ("Walk Cake".to_string(), 1)],
    );
    // Only the lattes have a person: refused before anything is queued.
    let latte = lines[0].key.clone();
    let partial = serve_split::paint(&lines, &ServeDraft::default(), &latte, &mona);
    let queued_before = core.sync_status().pending_outbox;
    let refused = core
        .checkout(None, input(&cash, 0, Some(&mona), Some(partial)))
        .await;
    w.check(
        sc,
        matches!(&refused, Err(CoreError::Validation { field, detail }) if field == "serve_split" && detail == SPLIT_NOT_WHOLE),
        format!("a split that is not whole is refused: {:?}", refused.as_ref().err()),
    );
    w.eq(
        sc,
        "nothing was queued",
        core.sync_status().pending_outbox,
        queued_before,
    );

    // Mona two lattes; Karim the third and the cake; the tip 2.00 / 8.00.
    let draft = split(&lines, &mona, 2, &karim);
    let view = core.serve_split_view(lines.clone(), draft.clone(), 1_000);
    eprintln!(
        "VIEW ready={} lead={:?} people={:?} tips={:?}",
        view.ready,
        view.lead,
        view.people
            .iter()
            .map(|p| (&p.name, p.units, p.value_minor))
            .collect::<Vec<_>>(),
        view.tips
            .iter()
            .map(|t| (&t.name, t.amount_minor))
            .collect::<Vec<_>>()
    );
    w.check(sc, view.ready && view.split, "the split is whole and ready");
    w.eq(
        sc,
        "the lead is Mona",
        view.lead.clone(),
        Some(mona.clone()),
    );
    let draft = serve_split::set_tip(&lines, &draft, 1_000, &mona, 200);
    let draft = serve_split::set_tip(&lines, &draft, 1_000, &karim, 800);
    let sale = core
        .checkout(None, input(&cash, 1_000, Some(&mona), Some(draft)))
        .await;
    w.check(
        sc,
        sale.is_ok(),
        format!("the split sale is rung: {:?}", sale.as_ref().err()),
    );
    if let Ok(r) = &sale {
        w.eq(
            sc,
            "the receipt's one line",
            r.served_by_name.clone(),
            Some("Mona, Karim".to_string()),
        );
    }
    settle(&core, 120).await;
    let mut first_total = 0;
    if let Ok(r) = &sale {
        match server_order(&fx, &base, &owner, &r.local_order_id).await {
            Some(o) => {
                eprintln!(
                    "ORDER (split) {}",
                    json!({"sold_by_name": o["sold_by_name"], "teller_name": o["teller_name"],
                           "total_amount": o["total_amount"], "tip_amount": o["tip_amount"],
                           "serve_shares": o["serve_shares"]})
                );
                first_total = o["total_amount"].as_i64().unwrap_or(0);
                w.eq(
                    sc,
                    "server sold_by (the lead)",
                    o["sold_by"].as_str().map(str::to_string),
                    Some(mona.clone()),
                );
                w.eq(
                    sc,
                    "server teller_id (the signed-in teller)",
                    o["teller_id"].as_str().map(str::to_string),
                    Some(aya.clone()),
                );
                let shares = shares_of(&o);
                w.eq(
                    sc,
                    "who has how many units, and the tip as stated",
                    shares
                        .iter()
                        .map(|s| (s.0.clone(), s.1, s.3))
                        .collect::<Vec<_>>(),
                    vec![("Karim".to_string(), 2, 800), ("Mona".to_string(), 2, 200)],
                );
                adds_up(&mut w, sc, &o);
                w.eq(
                    sc,
                    "each line names who served it",
                    lines_of(&o),
                    vec![
                        ("Walk Cake".to_string(), vec![("Karim".to_string(), 1)]),
                        (
                            "Walk Latte".to_string(),
                            vec![("Karim".to_string(), 1), ("Mona".to_string(), 2)],
                        ),
                    ],
                );
                w.eq(
                    sc,
                    "the API lists the lead first",
                    o["serve_shares"][0]["name"].as_str().map(str::to_string),
                    Some("Mona".to_string()),
                );
            }
            None => {
                w.check(sc, false, "the split sale reached the server");
            }
        }
    }

    // ── 2. The same, rung offline ────────────────────────────────────────
    let sc = "2 replay";
    proxy.offline();
    for _ in 0..3 {
        core.refresh_connectivity().await;
    }
    w.check(sc, !core.sync_status().online, "the device is offline");
    let lines = basket(&core);
    // Karim two lattes this time; Mona the third and the cake.
    let draft = split(&lines, &karim, 2, &mona);
    let offline = core
        .checkout(None, input(&cash, 0, Some(&karim), Some(draft)))
        .await;
    w.check(
        sc,
        offline.as_ref().is_ok_and(|r| r.queued_offline),
        format!(
            "the offline split sale queues: {:?}",
            offline.as_ref().map(|r| r.queued_offline)
        ),
    );
    // The till credits both of them at once, before anything syncs.
    let local = core.till_report().await.expect("local report");
    w.check(
        sc,
        local.by_person.iter().map(|p| p.total_minor).sum::<i64>() == local.total_payments_minor,
        format!(
            "offline, the till's by-person adds up to its payments {}",
            local.total_payments_minor
        ),
    );
    proxy.online();
    core.refresh_connectivity().await;
    settle(&core, 120).await;
    if let Ok(r) = &offline {
        match server_order(&fx, &base, &owner, &r.local_order_id).await {
            Some(o) => {
                w.eq(
                    sc,
                    "replayed sold_by (the lead)",
                    o["sold_by"].as_str().map(str::to_string),
                    Some(karim.clone()),
                );
                w.eq(
                    sc,
                    "replayed units by person",
                    shares_of(&o)
                        .iter()
                        .map(|s| (s.0.clone(), s.1))
                        .collect::<Vec<_>>(),
                    vec![("Karim".to_string(), 2), ("Mona".to_string(), 2)],
                );
                adds_up(&mut w, sc, &o);
            }
            None => {
                w.check(sc, false, "the replayed split sale reached the server");
            }
        }
    }

    // ── 3. Everything to one person ──────────────────────────────────────
    let sc = "3 one person";
    let lines = basket(&core);
    let all_karim = serve_split::rest_to(&lines, &ServeDraft::default(), &karim);
    let one = core
        .checkout(None, input(&cash, 0, Some(&mona), Some(all_karim)))
        .await;
    w.check(sc, one.is_ok(), format!("rung: {:?}", one.as_ref().err()));
    settle(&core, 120).await;
    if let Ok(r) = &one {
        match server_order(&fx, &base, &owner, &r.local_order_id).await {
            Some(o) => {
                w.eq(
                    sc,
                    "sold_by is Karim",
                    o["sold_by"].as_str().map(str::to_string),
                    Some(karim.clone()),
                );
                w.check(
                    sc,
                    o.get("serve_shares").is_none(),
                    "no serve_shares key on the server's order",
                );
                w.check(
                    sc,
                    o["items"]
                        .as_array()
                        .is_some_and(|a| a.iter().all(|i| i.get("served_by").is_none())),
                    "no served_by key on its lines",
                );
            }
            None => {
                w.check(sc, false, "the one-person sale reached the server");
            }
        }
    }

    // ── 4. A table's bill ────────────────────────────────────────────────
    let sc = "4 ticket settle";
    add(&core, "Walk Latte", 3);
    add(&core, "Walk Cake", 1);
    match core
        .fire_ticket(
            None,
            Some("Split table 4".into()),
            None,
            Some(2),
            None,
            None,
        )
        .await
    {
        Err(e) => {
            w.check(sc, false, format!("fire a bill: {e:?}"));
        }
        Ok(_) => {
            settle(&core, 120).await;
            core.sync_now().await.expect("pull");
            let bill = core
                .list_open_tickets()
                .await
                .expect("bills")
                .into_iter()
                .find(|t| t.customer_name.as_deref() == Some("Split table 4"))
                .expect("the bill is on the board");
            let lines = core.serve_lines_ticket(bill.id.clone());
            eprintln!("BILL LINES {lines:?}");
            w.eq(
                sc,
                "the split lists the bill's lines",
                lines
                    .iter()
                    .map(|l| (l.name.clone(), l.qty))
                    .collect::<Vec<_>>(),
                vec![("Walk Latte".to_string(), 3), ("Walk Cake".to_string(), 1)],
            );
            w.check(
                sc,
                lines.iter().all(|l| Uuid::parse_str(&l.key).is_ok()),
                "each bill line is named by its id",
            );
            let draft = split(&lines, &mona, 2, &karim);
            let settled = core
                .settle_ticket_split(
                    bill.id.clone(),
                    till_id.clone(),
                    cash.clone(),
                    Some(1_000_000),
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
                    Some(mona.clone()),
                    Some(draft),
                    None,
                )
                .await;
            w.check(
                sc,
                settled.is_ok(),
                format!("settle with a split: {:?}", settled.as_ref().err()),
            );
            settle(&core, 120).await;
            match server_order_by(
                &fx,
                "SELECT id FROM orders WHERE open_ticket_id::text = $1",
                &bill.id,
            )
            .await
            {
                Some(id) => {
                    let o = order_json(&base, &owner, id).await;
                    eprintln!(
                        "ORDER (bill) {}",
                        json!({"sold_by_name": o["sold_by_name"], "service_charge_amount": o["service_charge_amount"], "serve_shares": o["serve_shares"]})
                    );
                    w.eq(
                        sc,
                        "the bill's sold_by",
                        o["sold_by"].as_str().map(str::to_string),
                        Some(mona.clone()),
                    );
                    w.eq(
                        sc,
                        "the bill's units by person",
                        shares_of(&o)
                            .iter()
                            .map(|s| (s.0.clone(), s.1))
                            .collect::<Vec<_>>(),
                        vec![("Karim".to_string(), 2), ("Mona".to_string(), 2)],
                    );
                    adds_up(&mut w, sc, &o);
                }
                None => {
                    w.check(
                        sc,
                        false,
                        format!("the settled bill {} is an order on the server", bill.id),
                    );
                }
            }
        }
    }

    // ── 5. The Z report: by person ───────────────────────────────────────
    let sc = "5 z report";
    core.sync_now().await.expect("pull");
    let local = core.till_report().await.expect("local report");
    let (st, server) = call(
        &base,
        &owner,
        reqwest::Method::GET,
        &format!("/tills/{till_id}/report"),
        None,
    )
    .await;
    w.check(sc, st == 200, format!("GET /tills/{{id}}/report -> {st}"));
    let (l, s) = (person_lines_local(&local), person_lines_server(&server));
    eprintln!("BY PERSON local  {l:?}\nBY PERSON server {s:?}");
    w.eq(
        sc,
        "local by_person == server by_person",
        l.clone(),
        s.clone(),
    );
    w.eq(
        sc,
        "the lines add up to the till's payments",
        l.iter().map(|x| x.3).sum::<i64>(),
        local.total_payments_minor,
    );
    w.eq(
        sc,
        "the lines' tips are the sales' tips (10.00, on the first sale)",
        l.iter().map(|x| x.4).sum::<i64>(),
        1_000,
    );
    // Four sales, three of them split two ways: seven person-orders.
    w.eq(
        sc,
        "a split sale is one order for each of its people",
        l.iter().map(|x| x.2).sum::<i64>(),
        7,
    );

    // ── 6. The Tellers report ────────────────────────────────────────────
    let sc = "6 tellers report";
    let (st, rows) = call(
        &base,
        &owner,
        reqwest::Method::GET,
        &format!("/reports/branches/{branch}/tellers"),
        None,
    )
    .await;
    w.check(
        sc,
        st == 200,
        format!("GET /reports/branches/{{id}}/tellers -> {st}"),
    );
    eprintln!("TELLERS {rows}");
    let revenue: i64 = rows
        .as_array()
        .map(|a| a.iter().map(|r| r["revenue"].as_i64().unwrap_or(0)).sum())
        .unwrap_or(0);
    let sold: i64 = fx
        .db
        .query_one(
            "SELECT COALESCE(SUM(total_amount), 0)::bigint FROM orders \
              WHERE branch_id::text = $1 AND status::text NOT IN ('voided', 'refunded')",
            &[&branch],
        )
        .await
        .unwrap()
        .get(0);
    w.eq(
        sc,
        "the people's revenue is the branch's sales",
        revenue,
        sold,
    );
    w.check(sc, first_total > 0, "the first split sale had a total");

    eprintln!("TILL {till_id}");
    let _ = std::fs::remove_file(&db);
    assert!(
        w.fails.is_empty(),
        "serve split walk: {} failed check(s):\n{}",
        w.fails.len(),
        w.fails.join("\n")
    );
}
