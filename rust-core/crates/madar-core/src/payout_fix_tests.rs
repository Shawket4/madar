//! Fixing a pay-out from the till, against a server that knows how and one
//! that does not.

use std::sync::{Arc, Mutex};

use serde_json::{json, Value};

use super::*;
use crate::testkit::{self, SeenRequest, Stub, StubResponse, TELLER};

/// The server's ids are its own; these are what the till's row maps to.
const PAID: &str = "00000000-0000-4000-8000-0000000000a1";
const UNDO: &str = "00000000-0000-4000-8000-0000000000a2";
const RIGHT: &str = "00000000-0000-4000-8000-0000000000a3";
const ACT: &str = "00000000-0000-4000-8000-0000000000a4";
const MILK: &str = "00000000-0000-4000-8000-00000000f001";

/// How the stub behaves; a test changes it as it goes.
#[derive(Default)]
struct Server {
    /// The till's cash movements, in the list and in the report.
    lines: Vec<Value>,
    /// The report is refused (an open till's figures).
    refuse_report: bool,
    /// The list is refused too.
    refuse_list: bool,
    /// Answers to the next fixes, first to last; `None` hangs up.
    fixes: Vec<Option<(u16, Value)>>,
    history: Vec<Value>,
    /// The history's request drops half-way.
    drop_history: bool,
}

type Shared = Arc<Mutex<Server>>;

fn answer(server: &Shared, r: &SeenRequest) -> Option<StubResponse> {
    let mut s = server.lock().unwrap();
    if r.path.ends_with("/report") {
        if s.refuse_report {
            return Some(StubResponse::json(403, json!({ "error": "No" })));
        }
        return Some(StubResponse::json(
            200,
            json!({ "cash_movements": s.lines }),
        ));
    }
    if r.path.ends_with("/cash-movements") {
        if s.refuse_list {
            return Some(StubResponse::json(403, json!({ "error": "No" })));
        }
        return Some(StubResponse::json(200, json!(s.lines)));
    }
    if r.path.ends_with("/fix") {
        return Some(match s.fixes.remove(0) {
            Some((status, body)) => StubResponse::json(status, body),
            None => StubResponse::hangup(),
        });
    }
    if r.path.ends_with("/history") {
        if s.drop_history {
            return Some(StubResponse::hangup());
        }
        return Some(StubResponse::json(200, json!(s.history)));
    }
    None
}

struct Till {
    core: Arc<MadarCore>,
    stub: Stub,
    server: Shared,
    till: String,
}

fn set_online(core: &MadarCore, online: bool) {
    let mut g = core.session.write().unwrap();
    g.as_mut().unwrap().snapshot.online = online;
}

fn movement(id: &str, till: &str, amount: i64, kind: &str, note: &str) -> Value {
    json!({
        "id": id, "till_id": till, "shift_id": till, "amount": amount, "kind": kind, "note": note,
        "moved_by": TELLER, "moved_by_name": "Sara", "created_at": "2026-12-23T10:00:00Z",
        "payout_type": "expense",
    })
}

/// An open till (float 100.00) holding one sent pay-out of 50.00.
async fn till_with_a_pay_out(locale: &str) -> Till {
    let server: Shared = Arc::default();
    let shared = server.clone();
    let stub = Stub::start(move |r| answer(&shared, r)).await;
    // Everything is queued with nobody to send it, then taken as sent.
    let core = testkit::online_core(&stub.base, "").await;
    core.set_locale(locale.into());
    core.open_till(10_000, None).await.unwrap();
    let mv = core
        .record_pay_out(5_000, "taxi".into(), "expense".into(), None, None)
        .await
        .unwrap();
    let till = till::current(&core.store).unwrap().unwrap().id;
    let mut row = movement(PAID, &till, -5_000, "pay_out", "taxi");
    row["client_ref"] = json!(mv.id);
    core.store
        .with_tx(|tx| {
            tx.execute("DELETE FROM outbox", [])?;
            ledger::write_row(tx, T_CASH, &mv.id, &row, Origin::Feed(7), None)?;
            Ok(())
        })
        .unwrap();
    set_online(&core, true);
    Till {
        core,
        stub,
        server,
        till,
    }
}

impl Till {
    /// The report line a server that knows how to fix sends.
    fn new_line(&self, amount: bool, labels: bool) -> Value {
        let mut l = movement(PAID, &self.till, -5_000, "pay_out", "taxi");
        l["can_fix_amount"] = json!(amount);
        l["can_fix_labels"] = json!(labels);
        l
    }

    async fn ask(&self, lines: Vec<Value>) -> bool {
        self.server.lock().unwrap().lines = lines;
        self.core
            .refresh_payout_fixes(self.till.clone(), true)
            .await
    }

    async fn payouts(&self) -> Vec<PayoutStateView> {
        let listed = self.core.list_cash_movements().await.unwrap();
        let report = self.core.till_report().await.unwrap();
        let of_list: Vec<_> = listed.into_iter().filter_map(|m| m.payout).collect();
        let mut of_report: Vec<_> = report
            .cash_movements
            .into_iter()
            .filter_map(|m| m.payout)
            .collect();
        of_report.sort_by_key(|p| p.movement_id.clone());
        let mut same = of_list.clone();
        same.sort_by_key(|p| p.movement_id.clone());
        assert_eq!(same, of_report, "the list and the report say the same");
        of_list
    }

    async fn only(&self) -> PayoutStateView {
        let all = self.payouts().await;
        assert_eq!(all.len(), 1, "{all:?}");
        all.into_iter().next().unwrap()
    }

    async fn expected(&self) -> i64 {
        self.core.till_report().await.unwrap().expected_cash_minor
    }

    async fn fix(
        &self,
        seen: &PayoutFields,
        want: PayoutFields,
    ) -> Result<PayoutFixOutcome, CoreError> {
        self.core
            .fix_payout(self.till.clone(), PAID.into(), seen.clone(), want)
            .await
    }

    /// Every fix sent, by either road.
    fn every_fix(&self) -> Vec<Value> {
        let all = self.stub.requests("/tills/");
        let fixes = all.iter().filter(|r| r.path.ends_with("/fix"));
        fixes.map(SeenRequest::json).collect()
    }

    /// The pay-out's row as the feed brings it, by several ways.
    fn by_ways(&self, cash: i64, card: i64) {
        let store = &self.core.store;
        store
            .with_tx(|tx| {
                tx.execute("DELETE FROM ledger_cash", [])?;
                let mut row = movement(PAID, &self.till, -cash, "pay_out", "taxi");
                row["act_id"] = json!(ACT);
                ledger::write_row(tx, T_CASH, PAID, &row, Origin::Feed(8), None)?;
                row["id"] = json!(RIGHT);
                row["amount"] = json!(-card);
                row["method"] = json!("Card");
                ledger::write_row(tx, ledger::T_PAYOUT, RIGHT, &row, Origin::Feed(9), None)?;
                Ok(())
            })
            .unwrap();
    }

    /// How often the server was asked which pay-outs can be fixed.
    fn lists(&self) -> usize {
        let all = self.stub.requests("/tills/");
        let asks = |p: &str| p.ends_with("/cash-movements") || p.ends_with("/report");
        all.iter().filter(|r| asks(&r.path)).count()
    }

    fn sent_fixes(&self) -> Vec<Value> {
        self.stub
            .requests(&format!("/tills/{}/cash-movements/{PAID}/fix", self.till))
            .iter()
            .map(SeenRequest::json)
            .collect()
    }

    fn outbox(&self) -> i64 {
        self.core
            .store
            .with_conn(|c| Ok(c.query_row("SELECT COUNT(*) FROM outbox", [], |r| r.get(0))?))
            .unwrap()
    }
}

fn fields(amount: i64, note: &str) -> PayoutFields {
    PayoutFields {
        amount_minor: amount,
        payout_type: Some("expense".into()),
        note: note.into(),
        ..Default::default()
    }
}

#[tokio::test]
async fn an_older_server_offers_no_fix() {
    let t = till_with_a_pay_out("en").await;
    assert_eq!(t.only().await.offer, "none", "nobody asked yet");
    let old = movement(PAID, &t.till, -5_000, "pay_out", "taxi");
    t.ask(vec![old]).await;
    let p = t.only().await;
    assert_eq!(p.offer, "none");
    assert!(!p.struck && !p.edited && p.amount_lock.is_none());

    // Nor offline, nor for one still waiting to be sent.
    set_online(&t.core, false);
    t.core
        .record_pay_out(700, "ice".into(), "expense".into(), None, None)
        .await
        .unwrap();
    assert!(t.payouts().await.iter().all(|p| p.offer == "none"));

    // And it is not asked again for every movement, only when a list opens.
    set_online(&t.core, true);
    let asked = t.stub.requests("/tills").len();
    assert!(!t.core.refresh_payout_fixes(t.till.clone(), false).await);
    assert_eq!(t.stub.requests("/tills").len(), asked);
}

#[tokio::test]
async fn the_server_says_who_may_fix() {
    let t = till_with_a_pay_out("en").await;
    assert!(t.ask(vec![t.new_line(true, true)]).await, "read again");
    let p = t.only().await;
    assert_eq!((p.offer.as_str(), p.movement_id.as_str()), ("ready", PAID));
    assert!(p.can_fix_amount && p.can_fix_labels);
    assert_eq!(p.fields, fields(5_000, "taxi"));
    assert!(!t.ask(vec![t.new_line(true, true)]).await, "nothing new");

    // Not theirs.
    t.ask(vec![t.new_line(false, false)]).await;
    assert_eq!(t.only().await.offer, "none");

    // A supplier payment on an open till: only what it was for.
    t.ask(vec![t.new_line(false, true)]).await;
    let p = t.only().await;
    assert_eq!(p.offer, "ready");
    assert!(p.amount_lock.unwrap().contains("supplier"));

    // The answer was Sara's; someone else signed in is not her.
    t.core
        .session
        .write()
        .unwrap()
        .as_mut()
        .unwrap()
        .snapshot
        .user_id = "someone".into();
    assert_eq!(t.only().await.offer, "none");
}

#[tokio::test]
async fn a_closed_till_keeps_its_amount() {
    let t = till_with_a_pay_out("en").await;
    t.ask(vec![t.new_line(true, true)]).await;
    t.core
        .store
        .with_conn(|c| Ok(c.execute("UPDATE ledger_tills SET status='closed'", [])?))
        .unwrap();
    let report = t.core.till_report_for(t.till.clone()).await.unwrap();
    let p = report.cash_movements[0].payout.clone().unwrap();
    assert_eq!(p.offer, "ready");
    assert!(!p.can_fix_amount && p.can_fix_labels);
    assert!(p.amount_lock.unwrap().contains("counted"));
}

#[tokio::test]
async fn it_needs_a_connection_and_a_sent_pay_out() {
    let t = till_with_a_pay_out("en").await;
    t.ask(vec![t.new_line(true, true)]).await;
    let seen = t.only().await.fields;
    set_online(&t.core, false);
    assert_eq!(t.only().await.offer, "offline");
    let r = t.fix(&seen, fields(6_000, "taxi")).await;
    assert!(
        matches!(&r, Err(CoreError::Offline { detail }) if detail == NEEDS_CONNECTION),
        "{r:?}"
    );
    assert_eq!((t.sent_fixes().len(), t.outbox()), (0, 0), "nothing queued");

    // One that never left this till has nothing to fix yet.
    t.core
        .record_pay_out(700, "ice".into(), "expense".into(), None, None)
        .await
        .unwrap();
    let all = t.payouts().await;
    let ice = all.iter().find(|p| p.fields.note == "ice").unwrap();
    assert_eq!(
        (ice.offer.as_str(), ice.movement_id.as_str()),
        ("unsent", "")
    );

    // A bearer borrowed from whoever was here before would sign the fix with
    // their name.
    set_online(&t.core, true);
    t.core
        .borrowed_token
        .store(true, std::sync::atomic::Ordering::Relaxed);
    let all = t.payouts().await;
    assert!(all.iter().any(|p| p.offer == "offline"));
    assert!(t.fix(&seen, fields(6_000, "taxi")).await.is_err());
    assert!(t.sent_fixes().is_empty());
}

#[tokio::test]
async fn a_wrong_amount_is_struck_and_the_drawer_follows() {
    let t = till_with_a_pay_out("en").await;
    t.ask(vec![t.new_line(true, true)]).await;
    assert_eq!(t.expected().await, 5_000);
    let undo = {
        let mut m = movement(UNDO, &t.till, 5_000, "correction", "taxi");
        m["corrects_id"] = json!(PAID);
        m
    };
    let mut right = movement(RIGHT, &t.till, -1_500, "pay_out", "taxi home");
    right["fixes_id"] = json!(PAID);
    t.server.lock().unwrap().fixes = vec![Some((
        200,
        json!({ "movement": right, "reversal": undo, "edit": { "action": "fix" } }),
    ))];
    let seen = t.only().await.fields;
    let out = t.fix(&seen, fields(1_500, " taxi home ")).await.unwrap();
    assert_eq!((out.done, out.message.as_str()), (true, "Pay-out fixed"));
    let sent = &t.sent_fixes()[0];
    assert_eq!(sent["amount"], json!(1_500));
    assert_eq!(sent["note"], json!("taxi home"));
    assert!(
        sent.get("payout_type").is_none(),
        "only what changed: {sent}"
    );

    assert_eq!(t.expected().await, 8_500, "100.00 less the 15.00 that left");
    let all = t.payouts().await;
    assert_eq!(all.len(), 2, "the old one stays listed");
    let old = all.iter().find(|p| p.movement_id == PAID).unwrap();
    assert!(old.struck && old.edited && old.offer == "none");
    assert_eq!(
        old.status.as_deref(),
        Some("Fixed: a newer pay-out stands for it")
    );
    let new = all.iter().find(|p| p.movement_id == RIGHT).unwrap();
    assert!(!new.struck && new.edited && new.offer == "ready");
    assert_eq!(t.outbox(), 0, "a fix never rides the outbox");
}

#[tokio::test]
async fn a_wrong_type_changes_in_place() {
    let t = till_with_a_pay_out("en").await;
    t.ask(vec![t.new_line(true, true)]).await;
    let mut now = movement(PAID, &t.till, -5_000, "pay_out", "taxi");
    now["payout_type"] = json!("stock_purchase");
    now["payout_item_id"] = json!(MILK);
    now["payout_item_name"] = json!("Milk");
    t.server.lock().unwrap().fixes = vec![Some((
        200,
        json!({ "movement": now, "edit": { "action": "fix" } }),
    ))];
    let seen = t.only().await.fields;
    let want = PayoutFields {
        payout_type: Some("stock_purchase".into()),
        payout_item_id: Some(MILK.into()),
        ..seen.clone()
    };
    assert!(t.fix(&seen, want).await.unwrap().done);
    let sent = &t.sent_fixes()[0];
    assert_eq!(sent["payout_type"], json!("stock_purchase"));
    assert_eq!(sent["payout_item_id"], json!(MILK));
    assert!(sent.get("amount").is_none() && sent.get("note").is_none());
    let p = t.only().await;
    assert!(!p.struck && p.edited && p.offer == "ready");
    assert_eq!(p.fields.payout_item_name.as_deref(), Some("Milk"));
    assert_eq!(t.expected().await, 5_000, "no cash moved");
}

#[tokio::test]
async fn a_cancelled_one_puts_the_cash_back() {
    let t = till_with_a_pay_out("ar").await;
    t.ask(vec![t.new_line(true, true)]).await;
    let cancel = |why: &str| {
        t.core
            .cancel_payout(t.till.clone(), PAID.into(), why.into())
    };
    assert!(cancel("  ").await.is_err(), "it asks why");
    let mut undo = movement(UNDO, &t.till, 5_000, "correction", "لم يحدث");
    undo["corrects_id"] = json!(PAID);
    let same = movement(PAID, &t.till, -5_000, "pay_out", "taxi");
    t.server.lock().unwrap().fixes = vec![Some((
        200,
        json!({ "movement": same, "reversal": undo,
                "edit": { "action": "cancel", "reason": "لم يحدث" } }),
    ))];
    assert!(cancel("لم يحدث").await.unwrap().done);
    let sent = &t.sent_fixes()[0];
    assert_eq!(sent["cancel_reason"], json!("لم يحدث"));
    assert_eq!(sent.as_object().unwrap().len(), 2, "alone but for its ref");
    let p = t.only().await;
    assert!(p.struck && p.offer == "none");
    assert_eq!(p.status.as_deref(), Some("ملغى: لم يحدث"));
    assert_eq!(t.expected().await, 10_000);
}

/// An answer that never came is asked for again with the same reference; the
/// next act has its own.
#[tokio::test]
async fn a_retry_is_the_same_act() {
    let t = till_with_a_pay_out("en").await;
    t.ask(vec![t.new_line(true, true)]).await;
    let mut now = movement(PAID, &t.till, -5_000, "pay_out", "bus");
    let ok = |m: &Value| Some((200, json!({ "movement": m, "edit": { "action": "fix" } })));
    let first = ok(&now);
    now["note"] = json!("taxi");
    let back = ok(&now);
    t.server.lock().unwrap().fixes = vec![None, first.clone(), back, first];
    let seen = t.only().await.fields;
    let bus = fields(5_000, "bus");
    let lost = t.fix(&seen, bus.clone()).await;
    assert!(matches!(lost, Err(CoreError::Transient { .. })), "{lost:?}");
    assert!(!t.only().await.edited, "nothing changed here");
    assert!(t.fix(&seen, bus.clone()).await.unwrap().done);
    assert!(t.fix(&bus, seen.clone()).await.unwrap().done);
    assert!(t.fix(&seen, bus).await.unwrap().done);
    let refs: Vec<_> = t
        .sent_fixes()
        .iter()
        .map(|b| b["client_ref"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(refs[0], refs[1], "the retry");
    assert_ne!(refs[1], refs[2]);
    assert_ne!(refs[1], refs[3], "the same change later is a new act");
}

fn split(cash: i64, card: i64, note: &str) -> PayoutFields {
    let leg = |method: &str, amount_minor| MoneyLeg {
        method: method.into(),
        amount_minor,
    };
    PayoutFields {
        legs: vec![leg("cash", cash), leg("Card", card)],
        ..fields(cash + card, note)
    }
}

/// The server's answer about a pay-out by several ways, as it stands.
fn act_now(cash: i64, card: i64, note: &str) -> Option<(u16, Value)> {
    Some((
        200,
        json!({
            "id": ACT, "amount": cash + card, "payout_type": "expense", "note": note,
            "legs": [
                { "method": "cash", "is_cash": true, "amount": cash },
                { "method": "Card", "is_cash": false, "amount": card },
            ],
        }),
    ))
}

/// No answer came, so what the books say is not known: everything on the sheet
/// is sent from then on, though it is what the sheet opened with. A person who
/// put the old amount back and only changed the note was told it was fixed,
/// while the other amount stood in the books (walk, 1 Jan 2027).
#[tokio::test]
async fn after_no_answer_the_whole_pay_out_is_sent() {
    let t = till_with_a_pay_out("en").await;
    t.by_ways(1_000, 5_000);
    let seen = split(1_000, 5_000, "taxi");
    let ready = |want: &PayoutFields| {
        t.core
            .payout_fix_ready(PAID.into(), seen.clone(), want.clone())
    };
    assert!(!ready(&seen), "nothing changed yet");
    t.server.lock().unwrap().fixes = vec![None, None, act_now(1_000, 5_000, "van")];
    assert!(t.fix(&seen, split(1_000, 6_000, "taxi")).await.is_err());
    assert!(ready(&seen), "putting it back is something to send");
    assert!(!ready(&split(1_000, 5_000, " ")), "a note is still needed");
    let want = split(1_000, 5_000, "van");
    assert!(t.fix(&seen, want.clone()).await.is_err());
    assert!(t.fix(&seen, want).await.unwrap().done);
    let sent = t.every_fix();
    let whole = json!([
        { "method": "Card", "amount": 5_000 }, { "method": "cash", "amount": 1_000 },
    ]);
    assert_eq!(sent[1]["legs"], whole, "{sent:?}");
    assert_eq!(sent[1]["payout_type"], "expense");
    assert_eq!(sent[1]["note"], "van");
    assert_ne!(sent[0]["client_ref"], sent[1]["client_ref"]);
    assert_eq!(sent[1], sent[2], "and pressing again is the same act");
    assert!(!ready(&seen), "answered: what is shown is known again");
}

/// Two amounts went unanswered, then the first again: the last one sent stands
/// in the books, so the first is asked anew and not taken for a retry.
#[tokio::test]
async fn going_back_to_an_earlier_try_is_a_new_act() {
    let t = till_with_a_pay_out("en").await;
    t.by_ways(1_000, 5_000);
    let seen = split(1_000, 5_000, "taxi");
    t.server.lock().unwrap().fixes = vec![None, None, act_now(1_000, 6_000, "taxi")];
    for card in [6_000, 7_000] {
        assert!(t.fix(&seen, split(1_000, card, "taxi")).await.is_err());
    }
    assert!(t.fix(&seen, split(1_000, 6_000, "taxi")).await.unwrap().done);
    let sent = t.every_fix();
    assert_ne!(sent[0]["client_ref"], sent[2]["client_ref"]);
}

/// The books already say what is on the screen: that is what was asked.
#[tokio::test]
async fn after_no_answer_nothing_to_change_is_saved() {
    let t = till_with_a_pay_out("en").await;
    t.by_ways(1_000, 5_000);
    let seen = split(1_000, 5_000, "taxi");
    let no = |code: Value| Some((400, json!({ "error": "Bad request: Nothing", "code": code })));
    t.server.lock().unwrap().fixes = vec![None, no("PAYOUT_NOTHING_TO_CHANGE".into())];
    assert!(t.fix(&seen, split(1_000, 6_000, "taxi")).await.is_err());
    let out = t.fix(&seen, seen.clone()).await.unwrap();
    assert!(out.done, "{out:?}");
    // A server without the code: the rows here say the same.
    t.server.lock().unwrap().fixes = vec![None, no(Value::Null), None, no(Value::Null)];
    assert!(t.fix(&seen, split(1_000, 6_000, "taxi")).await.is_err());
    assert!(t.fix(&seen, seen.clone()).await.unwrap().done);
    // They say something else: it is a refusal.
    assert!(t.fix(&seen, split(1_000, 6_000, "taxi")).await.is_err());
    assert!(t.fix(&seen, split(1_000, 7_000, "taxi")).await.is_err());
}

/// "Pay-out fixed" is for a pay-out that stands as it is on the screen. What
/// someone else made of it meanwhile is said, in the till's language.
#[tokio::test]
async fn what_stands_is_said_when_it_is_not_what_was_asked() {
    for (locale, words) in [("en", "now stands at"), ("ar", "مسجّل الآن")] {
        let t = till_with_a_pay_out(locale).await;
        t.by_ways(1_000, 5_000);
        let seen = split(1_000, 5_000, "taxi");
        t.server.lock().unwrap().fixes = vec![act_now(1_000, 6_000, "van")];
        let out = t.fix(&seen, split(1_000, 5_000, "van")).await.unwrap();
        assert!(!out.done, "{out:?}");
        assert!(out.message.contains(words), "{out:?}");
        assert!(out.message.contains("70.00") && out.message.contains("60.00"), "{out:?}");
    }
}

/// A 200 that is not the server's answer (a proxy's page, a body cut short)
/// says nothing of the books: never "fixed", and Save again is the same act.
#[tokio::test]
async fn an_answer_that_cannot_be_read_is_no_answer() {
    let t = till_with_a_pay_out("en").await;
    t.by_ways(1_000, 5_000);
    let seen = split(1_000, 5_000, "taxi");
    let want = split(1_000, 6_000, "taxi");
    t.server.lock().unwrap().fixes = vec![
        Some((200, json!("a page of the network's"))),
        act_now(1_000, 6_000, "taxi"),
    ];
    assert!(t.fix(&seen, want.clone()).await.is_err());
    assert!(t.fix(&seen, want).await.unwrap().done);
    let sent = t.every_fix();
    assert_eq!(sent.len(), 2);
    assert_eq!(sent[0]["client_ref"], sent[1]["client_ref"]);
}

/// A cash pay-out fixed to 100 with the answer lost, and worked on by someone
/// else before Save is pressed again: the server's answers, case by case, as its
/// own test has them (`a_fix_sent_again_says_what_stands_now`).
#[tokio::test]
async fn a_cash_fix_sent_again_says_what_a_colleague_made_of_it() {
    // The movement that stands: (amount, cancelled, act), the edit's action, and
    // what is said; `None`: fixed.
    let gone = ("in the meantime: Never bought", "في هذه الأثناء: Never bought");
    let other = ("was changed in the meantime", "تم تغيير هذا السحب");
    let cases = [
        ("nobody else", -10_000, false, None, "fix", None),
        ("fixed", -15_000, false, None, "fix", Some(("now stands at", "مسجّل الآن"))),
        ("cancelled", -10_000, true, None, "cancel", Some(gone)),
        ("half by card", -7_000, false, Some(ACT), "fix", Some(other)),
        ("as much in cash, more by card", -10_000, false, Some(ACT), "fix", Some(other)),
        ("all by card", -5_000, true, None, "fix", Some(other)),
    ];
    for (case, amount, cancelled, by_act, action, said) in cases {
        for ar in [false, true] {
            let t = till_with_a_pay_out(if ar { "ar" } else { "en" }).await;
            t.ask(vec![t.new_line(true, true)]).await;
            let seen = t.only().await.fields;
            let want = PayoutFields {
                amount_minor: 10_000,
                ..seen.clone()
            };
            let id = if case == "all by card" { PAID } else { RIGHT };
            let mut now = movement(id, &t.till, amount, "pay_out", "taxi");
            if cancelled {
                now["cancelled"] = json!(true);
            }
            if let Some(act) = by_act {
                now["act_id"] = json!(act);
            }
            let mut undo = movement(UNDO, &t.till, 5_000, "correction", "taxi");
            undo["corrects_id"] = json!(PAID);
            let mut edit = json!({ "action": action });
            if action == "cancel" {
                edit["reason"] = json!("Never bought");
            }
            t.server.lock().unwrap().fixes = vec![
                None,
                Some((200, json!({ "movement": now, "reversal": undo, "edit": edit }))),
            ];
            assert!(t.fix(&seen, want.clone()).await.is_err(), "{case}");
            let reads = t.lists();
            let out = t.fix(&seen, want).await.unwrap();
            let sent = t.every_fix();
            assert_eq!(sent[0]["client_ref"], sent[1]["client_ref"], "{case}");
            assert_eq!(out.done, said.is_none(), "{case}: {out:?}");
            if let Some((en, in_ar)) = said {
                let words = if ar { in_ar } else { en };
                assert!(out.message.contains(words), "{case}: {out:?}");
            }
            if said == Some(other) {
                assert!(!out.message.contains(".00"), "{case}: no amount, {out:?}");
                assert!(t.lists() > reads, "{case}: the list is read again");
            }
        }
    }
}

#[tokio::test]
async fn a_refusal_is_worded_and_the_list_asked_again() {
    for (locale, code, status, words) in [
        ("en", "PAYOUT_NOT_YOURS", 403, "Ask a manager"),
        ("ar", "PAYOUT_NOT_YOURS", 403, "اطلب من المدير"),
        ("en", "PAYOUT_TILL_CLOSED", 409, "closed"),
        ("ar", "PAYOUT_TILL_CLOSED", 409, "أُغلقت"),
        ("en", "PAYOUT_FROM_SUPPLIER_PAYMENT", 409, "supplier"),
        ("ar", "PAYOUT_FROM_SUPPLIER_PAYMENT", 409, "لمورّد"),
        ("en", "CASH_ALREADY_CORRECTED", 409, "already"),
        ("ar", "CASH_ALREADY_CORRECTED", 409, "من قبل"),
    ] {
        let t = till_with_a_pay_out(locale).await;
        t.ask(vec![t.new_line(true, true)]).await;
        let seen = t.only().await.fields;
        {
            let mut s = t.server.lock().unwrap();
            s.fixes = vec![Some((status, json!({ "error": "no", "code": code })))];
            s.lines = vec![t.new_line(false, false)];
        }
        let out = t.fix(&seen, fields(6_000, "taxi")).await.unwrap();
        assert!(!out.done && out.message.contains(words), "{code}: {out:?}");
        assert_eq!(t.only().await.offer, "none", "{code}: asked again");
    }
}

/// A cashier who may not see an open till's figures is refused its report and
/// still fixes their own pay-out: the list of movements says so.
#[tokio::test]
async fn a_blind_cashier_is_told_by_the_list() {
    let t = till_with_a_pay_out("en").await;
    t.server.lock().unwrap().refuse_report = true;
    t.ask(vec![t.new_line(true, true)]).await;
    assert_eq!(t.only().await.offer, "ready");
    let asked = |what: &str| {
        t.stub
            .requests(&format!("/tills/{}/{what}", t.till))
            .iter()
            .filter(|r| r.path.ends_with(what))
            .count()
    };
    assert_eq!((asked("cash-movements"), asked("report")), (1, 0));

    // A till not held here is shown from the report; refused, the list says.
    t.core
        .store
        .with_conn(|c| Ok(c.execute("UPDATE ledger_tills SET complete=0", [])?))
        .unwrap();
    t.ask(vec![t.new_line(false, true)]).await;
    assert_eq!((asked("cash-movements"), asked("report")), (2, 1));
    let listed = t.core.list_cash_movements().await.unwrap();
    let p = listed[0].payout.clone().unwrap();
    assert!(p.can_fix_labels && !p.can_fix_amount);

    // Allowed, the report is enough.
    t.server.lock().unwrap().refuse_report = false;
    t.ask(vec![t.new_line(true, true)]).await;
    assert_eq!(asked("cash-movements"), 2);
}

#[tokio::test]
async fn a_refused_read_offers_nothing_and_is_not_asked_twice() {
    let t = till_with_a_pay_out("en").await;
    {
        let mut s = t.server.lock().unwrap();
        (s.refuse_report, s.refuse_list) = (true, true);
    }
    t.core.refresh_payout_fixes(t.till.clone(), true).await;
    assert_eq!(t.only().await.offer, "none");
    let asked = t.stub.requests("/tills").len();
    assert!(!t.core.refresh_payout_fixes(t.till.clone(), false).await);
    assert_eq!(t.stub.requests("/tills").len(), asked);
}

#[tokio::test]
async fn the_history_says_who_and_what() {
    let t = till_with_a_pay_out("en").await;
    t.server.lock().unwrap().history = vec![
        json!({ "id": "e1", "action": "fix", "edited_by_name": "Mona", "edited_at": "2026-12-23T10:00:00Z",
                "old_amount": 5000, "new_amount": 1500, "old_payout_type": null, "new_payout_type": "expense",
                "old_note": "taxi", "new_note": "taxi", "reason": null }),
        json!({ "id": "e2", "action": "cancel", "edited_by_name": "Sara", "edited_at": "2026-12-23T11:00:00Z",
                "old_amount": 1500, "new_amount": 0, "old_note": "taxi", "new_note": "taxi", "reason": "twice" }),
    ];
    let h = t
        .core
        .payout_history(t.till.clone(), PAID.into())
        .await
        .unwrap();
    assert_eq!(h[0].edited_by_name, "Mona");
    let said: Vec<_> = h[0].changes.iter().map(|c| c.label.as_str()).collect();
    assert_eq!(said, ["Amount", "Type"]);
    assert_eq!(h[0].changes[1].from, "Unspecified");
    assert!(h[0].cancelled.is_none());
    assert_eq!(h[1].cancelled.as_deref(), Some("Cancelled: twice"));
    assert!(h[1].changes.is_empty());
}

/// `Offline` is worded as a refused offline sign-in unless its detail is one
/// the hosts know, so the history never lets a bare one out.
#[tokio::test]
async fn a_history_that_cant_be_read_says_why() {
    let t = till_with_a_pay_out("en").await;
    t.server.lock().unwrap().drop_history = true;
    let read = || t.core.payout_history(t.till.clone(), PAID.into());
    let r = read().await;
    assert!(matches!(&r, Err(CoreError::Transient { .. })), "{r:?}");
    set_online(&t.core, false);
    let r = read().await;
    assert!(
        matches!(&r, Err(CoreError::Offline { detail }) if detail == NEEDS_CONNECTION),
        "{r:?}"
    );
}

#[test]
fn only_what_changed_is_sent() {
    let seen = PayoutFields {
        payout_type: Some("stock_purchase".into()),
        payout_item_id: Some(MILK.into()),
        ..fields(5_000, "milk")
    };
    assert_eq!(changes(&seen, &seen, "Cash"), None);
    let with = |f: fn(&mut PayoutFields)| {
        let mut w = seen.clone();
        f(&mut w);
        changes(&seen, &w, "Cash")
    };
    assert_eq!(with(|w| w.amount_minor = 0), None, "an amount is needed");
    assert_eq!(with(|w| w.note = "  ".into()), None, "a note too");
    assert_eq!(with(|w| w.note = " milk ".into()), None);
    assert_eq!(
        with(|w| w.payout_item_id = None),
        Some(json!({ "payout_item_id": null }))
    );
    assert_eq!(
        with(|w| w.payout_type = Some("expense".into())),
        Some(json!({ "payout_type": "expense" })),
        "the item goes by itself"
    );
    let leg = |method: &str, amount_minor| MoneyLeg {
        method: method.into(),
        amount_minor,
    };
    let by_card = PayoutFields {
        legs: vec![leg("Card", 5_000)],
        ..seen.clone()
    };
    assert!(changes(&seen, &by_card, "Cash").is_some(), "another way");
    let just_cash = PayoutFields {
        legs: vec![leg("Cash", 5_000)],
        ..seen.clone()
    };
    assert_eq!(changes(&seen, &just_cash, "Cash"), None, "cash is cash");
}
