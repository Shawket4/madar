//! The same act comes to a till by more than one road: the till that did it
//! sends it over the shop's network, a main device's log repeats it, and the
//! feed brings what the server booked. Whatever comes first, however often, and
//! a pull that stops half way: it is counted once, and nothing of it is missing.

use super::*;
use crate::ledger::{T_CASH, T_PAYOUT};

const KINDS: [&str; 4] = ["refund", "items voided", "all voided", "pay-out"];

/// Another till's drawer, its one sale and what it is paid with, on `core`.
/// The sale is 100.00 and its tip 5.00, cash.
fn seen_by(core: &MadarCore, till: &str) {
    shop_ways(core);
    let row = json!({ "id": till, "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
        "status": "open", "opening_cash": 50_000, "opened_at": "2026-12-31T08:00:00Z" });
    core.store
        .with_tx(|tx| {
            ledger::write_row(tx, crate::ledger::T_TILL, till, &row, Origin::Feed(1), None)?;
            Ok(())
        })
        .unwrap();
    paid(core, till, &[("Cash", 10_000)], 500);
}

/// Two ways that are no cash, and a second drawer way.
fn shop_ways(core: &MadarCore) {
    with_wallet(core);
    let key = crate::menu::K_PAYMENT_METHODS;
    let mut all: Value = serde_json::from_str(&core.store.kv_get(key).unwrap().unwrap()).unwrap();
    all.as_array_mut().unwrap().push(json!({
        "id": "00000000-0000-0000-0000-0000000000e4", "name": "Notes", "is_cash": true,
        "is_active": true, "created_at": "2026-01-02T00:00:00Z" }));
    core.store.kv_put(key, &all.to_string()).unwrap();
}

/// What another till did, as it says it on the shop's network, and the rows the
/// server books of it, in its order.
struct Act {
    id: String,
    said: String,
    rows: Vec<(String, Value)>,
}

async fn act_of(kind: &str, ways: &[&str]) -> (Act, String) {
    let (core, till) = till("http://127.0.0.1:1").await;
    shop_ways(&core);
    paid(&core, &till, &[("Cash", 10_000)], 500);
    let id = core.new_act();
    let share = |all: i64| -> Vec<MoneyLeg> {
        let n = ways.len() as i64;
        let each = all / n / 100 * 100;
        let first = all - each * (n - 1);
        let mut out = vec![leg(ways[0], first)];
        out.extend(ways[1..].iter().map(|w| leg(w, each)));
        out
    };
    match kind {
        "refund" => {
            core.refund_by(
                Some(id.clone()),
                SALE.into(),
                share(3_000),
                "customer".into(),
                None,
                vec![],
                None,
                None,
            )
            .await
        }
        "items voided" => void(&core, &id, Some(vec![pick(LATTE, 1)]), share(3_000)).await,
        "all voided" => {
            let due = core.void_due(SALE.into(), None).await.unwrap();
            assert_eq!(due.handed_minor, 10_500, "the tip too");
            void(&core, &id, None, share(due.handed_minor)).await
        }
        _ => core
            .record_pay_out_by(
                id.clone(),
                share(3_000),
                "milk".into(),
                "expense".into(),
                None,
                None,
            )
            .await
            .map(|_| ()),
    }
    .unwrap();
    let sent = core.store.pending().unwrap();
    let sent = sent
        .iter()
        .find(|i| i.op_type != "open_till" && i.op_type != "open_shift")
        .unwrap();
    let said = core.replay_envelope(sent).ok().unwrap().0.to_string();
    let rows = core
        .store
        .with_conn(|c| {
            let mut out = Vec::new();
            for (ty, sql) in [
                (T_REFUND, "SELECT raw FROM ledger_refunds ORDER BY instr(rkey,':')>0, rowid"),
                (T_CASH, "SELECT raw FROM ledger_cash ORDER BY rowid"),
                (T_PAYOUT, "SELECT raw FROM ledger_method_payouts ORDER BY rowid"),
            ] {
                let mut q = c.prepare(sql)?;
                let raws = q.query_map([], |r| r.get::<_, String>(0))?;
                for raw in raws {
                    let mut row: Value = serde_json::from_str(&raw?)?;
                    row["id"] = json!(uuid::Uuid::new_v4());
                    out.push((ty.to_string(), row));
                }
            }
            Ok(out)
        })
        .unwrap();
    (Act { id, said, rows }, till)
}

impl Act {
    /// The server names another of the ways first.
    fn head_last(&mut self) {
        let of_sale = self.rows.iter().all(|(ty, _)| ty == T_REFUND);
        if let (true, [(_, head), .., (_, last)]) = (of_sale, &mut self.rows[..]) {
            for k in ["client_ref", "lines"] {
                last[k] = head[k].take();
            }
            head["lines"] = json!([]);
            self.rows.rotate_right(1);
        }
    }
}

/// A page of the feed: `rows`, each by its place in the act, and whether more
/// of the server's is still to come.
fn feed(core: &MadarCore, act: &Act, rows: &[usize], more: bool) {
    let changes = rows.iter().map(|n| {
        let (ty, row) = &act.rows[*n];
        madar_api::models::PullChange {
            seq: 20 + *n as i64,
            r#type: ty.clone(),
            id: uuid::Uuid::parse_str(row["id"].as_str().unwrap()).unwrap(),
            op: "upsert".into(),
            data: row.clone(),
        }
    });
    let resp = madar_api::models::PullResponse {
        next: Some(Some(if more { 20 } else { 40 })),
        has_more: more,
        changes: Some(changes.collect()),
        ..Default::default()
    };
    let protected = crate::sync_pull::protected_rows(&core.store);
    crate::sync_pull::apply_page(&core.store, testkit::BRANCH, &resp, &protected, true).unwrap();
}

/// Everything a person reads of that drawer and that sale.
fn read_off(core: &MadarCore, till: &str) -> String {
    let f = ledger::views::figures(&core.store, till).unwrap().unwrap();
    let sale = ledger::views::order_refunds(&core.store, SALE)
        .unwrap()
        .unwrap();
    let mut by: Vec<_> = sale
        .refunds
        .iter()
        .map(|r| (r.method.clone(), r.amount_minor, r.tip_minor))
        .collect();
    by.sort();
    format!(
        "drawer {} back {:?} voids {:?} out {:?} by way {:?} {:?}; left {} {} {by:?}",
        f.expected_cash,
        (f.refunds_issued_amount, f.refunds_issued_cash, f.refunds_issued_count),
        (f.voids_issued_amount, f.voids_issued_cash, f.voids_issued_count),
        f.cash_movements_out,
        f.payouts_by_method,
        f.close_methods,
        sale.refundable_remaining_minor,
        sale.order_status,
    )
}

/// The sale as the server has it after the act.
fn sale_after(core: &MadarCore, act: &Act, kind: &str) {
    if kind != "all voided" {
        return;
    }
    let mut row = core
        .store
        .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, SALE))
        .unwrap()
        .unwrap();
    // The way it was paid, it is the void of the sale itself.
    if act.rows.is_empty() {
        row["status"] = json!("voided");
        row["voided_at"] = json!("2026-12-31T10:00:00Z");
    } else {
        row["all_voided_at"] = json!("2026-12-31T10:00:00Z");
    }
    page(core, 19, T_ORDER, row);
}

/// The copy of it this till keeps is taken by the server, which says no more.
fn answered(core: &MadarCore) {
    let methods = ledger::views::payment_method_rows(&core.store);
    for row in core.store.pending().unwrap() {
        if row.op_type == "lan_mirror" {
            core.store
                .with_tx(|tx| {
                    tx.execute("UPDATE outbox SET status='acked' WHERE seq=?1", [row.seq])?;
                    ledger::fold::fold(tx, &row, None, &methods).map(|_| ())
                })
                .unwrap();
        }
    }
}

const ALL_WAYS: [&[&str]; 4] = [
    &["Cash"],
    &["Card", "Cash"],
    &["Cash", "Notes"],
    &["Wallet", "Notes", "Card"],
];

#[tokio::test]
async fn an_act_is_counted_once_by_whatever_road_it_comes() {
    let mut wrong = Vec::new();
    for kind in KINDS {
        for (ways, head_last) in ALL_WAYS.iter().flat_map(|w| [(*w, false), (*w, true)]) {
            if head_last && (ways.len() < 2 || kind == "pay-out") {
                continue; // one name, or none
            }
            let (mut act, till) = act_of(kind, ways).await;
            if head_last {
                act.head_last();
            }
            let all: Vec<usize> = (0..act.rows.len()).collect();
            // What it should read: the server's rows and nothing else.
            let (books, _) = self::till("http://127.0.0.1:1").await;
            seen_by(&books, &till);
            sale_after(&books, &act, kind);
            feed(&books, &act, &all, false);
            let want = read_off(&books, &till);
            let roads = ["heard, told", "told, heard", "told twice, heard twice",
                "heard twice, told twice", "heard, told, heard", "told, heard, told, answered, told"];
            for road in roads {
                let (core, _) = self::till("http://127.0.0.1:1").await;
                seen_by(&core, &till);
                for (n, step) in road.split(", ").enumerate() {
                    let times = if step.ends_with("twice") { 2 } else { 1 };
                    for _ in 0..times {
                        match step.split(' ').next().unwrap() {
                            "heard" => crate::mirror_replay_op(&core.store, &act.said),
                            "answered" => answered(&core),
                            _ => {
                                sale_after(&core, &act, kind);
                                feed(&core, &act, &all, false);
                            }
                        }
                        let now = read_off(&core, &till);
                        // Heard only, the server has said nothing of the sale.
                        if now != want && (n > 0 || kind != "all voided") {
                            wrong.push(format!("{kind} {ways:?} {head_last} {road}, after {step} ({n}):\n  {now}\n  {want}"));
                        }
                    }
                }
                answered(&core);
                let now = read_off(&core, &till);
                if now != want {
                    wrong.push(format!("{kind} {ways:?} {head_last} {road}, answered:\n  {now}\n  {want}"));
                }
            }
        }
    }
    assert!(wrong.is_empty(), "{} wrong\n{}", wrong.len(), wrong.join("\n"));
}

/// The pull stopped between two rows of one act. What was heard of the other
/// ways stays, by act and way, and the rest of the feed takes its place.
#[tokio::test]
async fn half_an_act_from_the_feed_leaves_nothing_out() {
    let mut wrong = Vec::new();
    for kind in KINDS {
        for (ways, head_last) in ALL_WAYS.iter().flat_map(|w| [(*w, false), (*w, true)]) {
            if head_last && (ways.len() < 2 || kind == "pay-out") {
                continue; // one name, or none
            }
            let (mut act, till) = act_of(kind, ways).await;
            if head_last {
                act.head_last();
            }
            let n = act.rows.len();
            if n < 2 {
                continue;
            }
            let all: Vec<usize> = (0..n).collect();
            let (books, _) = self::till("http://127.0.0.1:1").await;
            seen_by(&books, &till);
            sale_after(&books, &act, kind);
            feed(&books, &act, &all, false);
            let want = read_off(&books, &till);
            for first in 0..n {
                for heard_first in [true, false] {
                    for answer in [true, false] {
                        let (core, _) = self::till("http://127.0.0.1:1").await;
                        seen_by(&core, &till);
                        sale_after(&core, &act, kind);
                        if heard_first {
                            crate::mirror_replay_op(&core.store, &act.said);
                        }
                        feed(&core, &act, &[first], true);
                        crate::mirror_replay_op(&core.store, &act.said);
                        let mut see = |when: &str| {
                            let now = read_off(&core, &till);
                            if now != want {
                                wrong.push(format!("{kind} {ways:?} {head_last}, row {first} first, heard first: {heard_first}, answered: {answer}, {when}:\n  {now}\n  {want}"));
                            }
                        };
                        see("half");
                        if answer {
                            answered(&core);
                            see("half, answered");
                        }
                        let rest: Vec<usize> = all.iter().copied().filter(|k| *k != first).collect();
                        feed(&core, &act, &rest, false);
                        see("all");
                        crate::mirror_replay_op(&core.store, &act.said);
                        see("heard again");
                        answered(&core);
                        see("at the end");
                    }
                }
            }
        }
    }
    assert!(wrong.is_empty(), "{} wrong\n{}", wrong.len(), wrong.join("\n"));
}

/// A till that counted a part twice before this version is put right when it
/// starts, and by the next pull; another act of the same money is left alone.
#[tokio::test]
async fn a_part_counted_twice_before_is_taken_off() {
    for kind in KINDS {
        for by in ["a start", "a pull"] {
            let (act, till) = act_of(kind, &["Card", "Cash"]).await;
            let (core, _) = self::till("http://127.0.0.1:1").await;
            seen_by(&core, &till);
            sale_after(&core, &act, kind);
            let all: Vec<usize> = (0..act.rows.len()).collect();
            feed(&core, &act, &all, false);
            let want = read_off(&core, &till);
            // As the version before left it.
            let (ty, row) = act
                .rows
                .iter()
                .find(|(ty, r)| ty == T_CASH || r["method"] == "Cash")
                .unwrap();
            let method = row["method"].as_str().unwrap_or("Cash");
            let key = crate::ledger::act_key(ty, &act.id, method);
            let mut twice = row.clone();
            for k in ["id", "client_ref"] {
                twice.as_object_mut().unwrap().remove(k);
            }
            core.store
                .with_tx(|tx| {
                    ledger::write_row(tx, ty, &key, &twice, Origin::Local, None)?;
                    let (table, kcol) = crate::ledger::table_of(ty).unwrap();
                    tx.execute(&format!("UPDATE {table} SET acked=1 WHERE {kcol}=?1"), [&key])?;
                    Ok(())
                })
                .unwrap();
            assert_ne!(read_off(&core, &till), want, "{kind}: the fault is there");
            if by == "a start" {
                core.store
                    .with_tx(|tx| ledger::fold::settle_told(tx))
                    .unwrap();
            } else {
                feed(&core, &act, &[], false);
            }
            assert_eq!(read_off(&core, &till), want, "{kind}, by {by}");
        }
    }
}

/// The server took the whole void as the void of the sale itself: it has no
/// rows, and the sale says nothing of the act. A till that hears the act after
/// that holds its money beside it only until its own copy is answered.
#[tokio::test]
async fn a_whole_void_booked_as_the_sales_own_is_right_once_answered() {
    let (act, till) = act_of("all voided", &["Card", "Cash"]).await;
    let (core, _) = self::till("http://127.0.0.1:1").await;
    seen_by(&core, &till);
    let mut row = core
        .store
        .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, SALE))
        .unwrap()
        .unwrap();
    row["status"] = json!("voided");
    row["voided_at"] = json!("2026-12-31T10:00:00Z");
    page(&core, 19, T_ORDER, row);
    let want = read_off(&core, &till);
    crate::mirror_replay_op(&core.store, &act.said);
    let methods = ledger::views::payment_method_rows(&core.store);
    let copy = core.store.pending().unwrap();
    let copy = copy.iter().find(|r| r.op_type == "lan_mirror").unwrap();
    let said = json!({ "ok": true, "act_id": act.id, "order_id": SALE, "order_status": "voided",
        "legs": [], "lines": [], "tip_amount": 0, "all_voided": true });
    core.store
        .with_tx(|tx| {
            tx.execute("UPDATE outbox SET status='acked' WHERE seq=?1", [copy.seq])?;
            ledger::fold::fold(tx, copy, Some(&said), &methods).map(|_| ())
        })
        .unwrap();
    assert_eq!(read_off(&core, &till), want);
    feed(&core, &act, &[], false);
    assert_eq!(read_off(&core, &till), want, "and stays so");
}
