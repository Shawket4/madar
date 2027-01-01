//! What stops in the middle, and staff who must go on: a yes that is never
//! lost, whatever is killed between the answer and the queue; what the server
//! did by itself, in the shop's log; and the ways on where the main device
//! cannot say yes. Each of these fails without the rule it names.

use madar_hub::{Act, AskAct, BillId, OpBody, PersonId, Standing};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::Arc;

use crate::branch_hub_tests::{bundle, busy_server, list_of, server, server_with, sign_out};
use crate::error::CoreError;
use crate::hub_run_tests::{
    charge, fire, link, open_till, pass, people_of, put_people, queued, refusal, settle, shop,
    state, unlinked_shop, CARD, CASH,
};
use crate::testkit::{Stub, StubResponse, BRANCH, TELLER};
use crate::trust_tests::approval;
use crate::MadarCore;

const MANAGER: &str = "00000000-0000-0000-0000-0000000000c3";

/// The queue's disk is full, or is not again.
pub(crate) fn full(core: &MadarCore, full: bool) {
    let sql = if full {
        "CREATE TRIGGER full BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'full'); END"
    } else {
        "DROP TRIGGER full"
    };
    core.store.with_conn(|c| Ok(c.execute_batch(sql)?)).unwrap();
}

/// The app is killed and started again.
pub(crate) async fn killed(core: &MadarCore) {
    // A process that ends takes its pass over the queue with it: one still
    // running here would find no hub and send the rows by itself.
    let _pass = core.drain_lock.lock().await;
    core.hub.running.killed();
    core.hub_run_sync();
    assert!(core.hub_running().is_some());
    drop(_pass);
    pass(&[core], 25).await;
}

/// The people the main device knows may do these.
pub(crate) fn may(core: &MadarCore, person: &str, acts: &[Act]) {
    core.hub.running.stop_reading_people();
    let mut people = core.hub_people();
    let who = people.people.get_mut(&PersonId::new(person)).unwrap();
    who.may.extend(acts.iter().copied());
    people.version += 1;
    core.hub_running().unwrap().with(|r| r.set_people(people));
}

/// Somebody else opens `till`, as on another device of the shop.
async fn another_opens(core: &MadarCore, till: &str) {
    let act = AskAct::OpenTill {
        till: madar_hub::TillId::new(till),
    };
    mona_asks(core, core, act).await;
}

/// Mona, whom `main` knows, asks for `act` on `core`, and it is allowed.
pub(crate) async fn mona_asks(main: &MadarCore, core: &MadarCore, act: AskAct) {
    main.hub.running.stop_reading_people();
    let mut people = main.hub_people();
    people.version += 2;
    let mut rights = people.people[&PersonId::new(TELLER)].clone();
    rights
        .may
        .extend([Act::Refund, Act::OpenTill, Act::VoidSale]);
    let people = people.with(TELLER, rights).with(
        "mona",
        madar_hub::Person::may([Act::OpenTill, Act::Refund, Act::VoidSale]),
    );
    main.hub_running().unwrap().with(|r| r.set_people(people));
    let hub = core.hub_running().unwrap();
    let (session, mona) = (madar_hub::SessionId::new("s-mona"), PersonId::new("mona"));
    hub.with(|r| {
        let device = r.node().device().clone();
        r.record(vec![OpBody::SignedIn {
            session: session.clone(),
            person: mona.clone(),
            device,
        }])
    })
    .unwrap();
    let request = madar_hub::RequestId::new(uuid::Uuid::new_v4().to_string());
    let said = hub.ask(request, session, mona, act, None);
    let pump = async {
        loop {
            pass(&[main, core], 1).await;
            tokio::task::yield_now().await;
        }
    };
    let said = tokio::select! { said = said => said, () = pump => unreachable!() };
    assert_eq!(said, madar_hub::Verdict::Yes);
}

/// The server's own row of a thing, as a pull leaves it.
pub(crate) fn row(core: &MadarCore, ty: &str, id: &str, data: &Value) {
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, ?2, ?3, 1, ?4)
                 ON CONFLICT DO UPDATE SET data = excluded.data",
                [BRANCH, ty, id, &data.to_string()],
            )?;
            Ok(())
        })
        .unwrap();
}

/// "The bill changed": the sheet reads it again.
fn is_changed(r: Result<(), CoreError>) -> bool {
    matches!(r, Err(CoreError::Validation { field, .. }) if field == "bill_changed")
}

/// A till alone that is its shop's main device, with its till open.
pub(crate) async fn alone(stub: &Stub) -> (Arc<MadarCore>, String) {
    let a = shop(stub, 1).await.remove(0);
    pass(&[&a], 25).await;
    let t = open_till(&a).await;
    (a, t)
}

fn log_bill(core: &MadarCore, bill: &str) -> madar_hub::BillView {
    let hub = core.hub_running().unwrap();
    hub.with(|r| r.node().state().bill(&BillId::new(bill)).unwrap().clone())
}

// ── A yes is never lost ─────────────────────────────────────────────────────

/// Yes to a new till, and the app dies before it is queued: it is queued at the
/// next start, under the id the shop knows, and opening again opens no second.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_allowed_and_not_queued_is_queued_at_the_next_start() {
    for restart in [true, false] {
        let stub = server(Arc::default()).await;
        let a = shop(&stub, 1).await.remove(0);
        pass(&[&a], 25).await;
        full(&a, true);
        assert!(a.open_till(0, None).await.is_err());
        assert!(queued(&a, "open_till").is_empty());
        let known = a.hub_my_open_till().expect("the shop has it open");
        full(&a, false);
        if restart {
            killed(&a).await;
            assert_eq!(queued(&a, "open_till").len(), 1, "finished by itself");
        }
        // Whoever pressed never heard of it, and presses again.
        assert_eq!(open_till(&a).await, known);
        let sent = queued(&a, "open_till");
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0]["request"]["id"], known);
        assert!(a.current_till().unwrap().is_some());
    }
}

/// The same for a till closed for somebody else, and a bill voided.
#[tokio::test(flavor = "multi_thread")]
async fn what_the_shop_said_yes_to_is_queued_once_whatever_was_killed() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    may(&a, TELLER, &[Act::ForceCloseTill, Act::Void]);
    let bill = fire(&a, 5_000).await;
    pass(&[&a], 1).await;
    full(&a, true);
    let pin = || Some(approval("tickets.void"));
    let why = || Some("mistake".to_string());
    assert!(a.void_ticket(bill.clone(), why(), pin()).await.is_err());
    assert!(log_bill(&a, &bill).void.is_some(), "the shop said yes");
    assert!(a.force_close_till(t.clone(), "left".into()).await.is_err());
    full(&a, false);
    killed(&a).await;
    assert_eq!(queued(&a, "void_ticket").len(), 1);
    assert_eq!(queued(&a, "force_close_till").len(), 1);
    // And not again.
    killed(&a).await;
    assert_eq!(queued(&a, "void_ticket").len(), 1);
    assert_eq!(queued(&a, "force_close_till").len(), 1);
}

/// A check that can fail comes before the ask: nothing in the log that no
/// queue will ever carry.
#[tokio::test(flavor = "multi_thread")]
async fn nothing_is_asked_for_that_cannot_be_queued() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    a.hub_card_started(bill.clone()).unwrap();
    pass(&[a, b], 2).await;
    a.hub_links_stop();
    a.hub_run_drop();
    pass(&[b], 60).await;
    may(b, TELLER, &[Act::ResolvePayment]);
    // Cash is not what a card machine took.
    let mark = b.hub_resolve_payment(bill.clone(), CASH.into(), Some("0042".into()), None);
    assert!(matches!(mark.await, Err(CoreError::Validation { .. })));
    assert!(log_bill(b, &bill).payments.is_empty(), "never asked");
    assert_eq!(state(b, &bill), "payment_unknown");
}

// ── What the server did by itself ───────────────────────────────────────────

/// A till closed on the dashboard is closed for the shop's devices too: its
/// person can open another.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_the_server_closed_keeps_nobody_from_opening_one() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    let t = open_till(a).await;
    pass(&[a, b], 1).await;
    let twice = b.open_till(0, None).await.map(|_| ());
    assert_eq!(refusal(twice).0, "HUB_TILL_OPEN");
    assert_eq!(b.hub_my_open_till(), Some(t.clone()), "and which one it is");
    row(
        b,
        "till",
        &t,
        &json!({ "id": t, "force_closed_at": "2026-12-29T01:00:00Z" }),
    );
    b.hub_read_feed();
    pass(&[a, b], 1).await;
    assert_ne!(open_till(b).await, t);
}

/// A dish taken off at the server is off in the shop's log: the bill can be
/// charged at what is left.
#[tokio::test(flavor = "multi_thread")]
async fn a_dish_the_server_took_off_is_off_in_the_shop() {
    let stub = server(Arc::default()).await;
    let (a, _) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    pass(&[&a], 1).await;
    let had = log_bill(&a, &bill);
    let round = had.rounds.first().unwrap().to_string();
    let was = json!({ "id": bill, "client_key": bill, "status": "open",
        "rounds": [{ "id": round, "number": 1, "client_key": round }],
        "items": [{ "id": "i1", "round_number": 1, "line_no": 0, "line_total": 5_000,
                    "voided": true }] });
    row(&a, "open_ticket", &bill, &was);
    a.hub_read_feed();
    let now = log_bill(&a, &bill);
    assert!(now.lines.values().all(|l| l.cancelled), "{now:?}");
    let before = now.version;
    a.hub_read_feed();
    assert_eq!(log_bill(&a, &bill).version, before, "said once");
}

/// The log has a round the sheet does not: the first time the sheet is read
/// again; the second the cashier goes on, and the settle says so.
#[tokio::test(flavor = "multi_thread")]
async fn a_bill_that_stays_different_is_charged_as_shown_and_recorded() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    pass(&[&a], 1).await;
    let round = uuid::Uuid::from_u128(77);
    let unseen = OpBody::RoundAdded {
        bill: BillId::new(bill.as_str()),
        round: madar_hub::RoundId::new(round.to_string()),
        lines: madar_hub::ops::round_lines(round, &[(900, 1)]),
        papers: vec![],
        kitchen_knows: false,
        at: a.corrected_now_ms(),
    };
    let hub = a.hub_running().unwrap();
    hub.with(|r| r.record(vec![unseen])).unwrap();
    // The internet is there and the server never answers the read.
    a.set_online(true);
    assert!(is_changed(charge(&a, &bill, &t).await));
    a.set_online(true);
    a.clock_skew_secs
        .fetch_add(6, std::sync::atomic::Ordering::Relaxed);
    charge(&a, &bill, &t).await.unwrap();
    // The latte the sheet shows, 50.00, and this shop's tax of 14 % on top of
    // it, 7.00. The round of 9.00 it does not show is not in it (that would be
    // 67.26): the owner hears of the difference.
    let shown = 5_700;
    paid_by(&a, &bill, &t, CASH, shown).await.unwrap();
    let sent = queued(&a, "settle_open_ticket");
    assert_eq!(sent[0]["past_hub"]["why"], "other");
    assert_eq!(sent[0]["past_hub"]["reason"], "figure_shown");
    // What was taken, which the server holds against the bill and flags.
    assert_eq!(sent[0]["request"]["total_amount"], shown);
}

/// The bill grows after the guest paid on a manager's word: booked at what was
/// taken, and never quietly. The server reads both what was taken, to flag a
/// bill that came to something else, and that nobody could be asked.
#[tokio::test(flavor = "multi_thread")]
async fn money_taken_for_a_bill_that_moved_says_what_was_taken() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    a.hub_run_drop();
    a.hub_pull_past(10);
    let by = Some(approval("till.force_close"));
    a.hub_charge_alone(bill.clone(), "guest is leaving".into(), by)
        .unwrap();
    a.hub_took_it(bill.clone()).unwrap();
    let id = uuid::Uuid::new_v4().to_string();
    a.cart_add(None, id, "Cake".into(), 700).unwrap();
    a.add_ticket_round(None, bill.clone()).await.unwrap();
    // 50.00 and 14 % tax, as the guest was told; with the cake it is 64.98 now.
    let before = a.till_report().await.unwrap().expected_cash_minor;
    paid_by(&a, &bill, &t, CASH, 5_700).await.unwrap();
    let sent = queued(&a, "settle_open_ticket");
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["request"]["total_amount"], 5_700);
    assert_eq!(sent[0]["past_hub"]["why"], "no_main_device");
    assert_eq!(sent[0]["past_hub"]["reason"], "guest is leaving");
    let after = a.till_report().await.unwrap().expected_cash_minor;
    assert_eq!(after - before, 5_700);
}

/// The dashboard deleted a guest while the hub was not running here: the log
/// hears of it when it starts.
#[tokio::test(flavor = "multi_thread")]
async fn what_the_feed_says_meanwhile_is_kept_for_the_log() {
    let stub = server(Arc::default()).await;
    let (a, _) = alone(&stub).await;
    a.hub_run_drop();
    let guest = uuid::Uuid::from_u128(5).to_string();
    let page = serde_json::from_value(json!({ "full": false, "has_more": false, "next": 3,
        "server_time": "2026-12-29T01:00:00Z",
        "changes": [{ "type": "customer", "id": guest, "op": "delete", "seq": 3, "data": null }] }));
    a.hub_heard_from_server(&page.unwrap());
    let hub = a.hub_running().expect("started again by the pull");
    hub.with(|r| assert!(r.node().saved().erased.contains_key(&guest)));
    assert!(a.store.kv_list_prefix("hub:heard:").unwrap().is_empty());
}

// ── On, and not running ─────────────────────────────────────────────────────

/// The switch went on and this device has not pulled past it: nothing is
/// charged on names nobody shares, nothing says "no hub", and it starts by
/// itself once it has.
#[tokio::test(flavor = "multi_thread")]
async fn on_and_not_running_is_never_no_hub() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    a.hub_run_drop();
    a.hub_pull_past(10);
    a.hub_run_ensure();
    assert!(a.hub_running().is_none());
    let status = a.hub_status();
    assert!(status.is_on && !status.ready);
    assert!(!status.problem.is_empty(), "and it says why");
    let (code, words) = refusal(charge(&a, &bill, &t).await);
    assert_eq!(code, "HUB_NOT_READY");
    assert!(!words.is_empty());

    a.store
        .kv_put(&format!("{}{BRANCH}", crate::sync_pull::K_NEXT), "10")
        .unwrap();
    a.hub_run_ensure();
    pass(&[&a], 25).await;
    assert_eq!(a.hub_status().problem, "");
    charge(&a, &bill, &t).await.unwrap();
}

/// A server's row that does not name its rounds is never called by the
/// server's id: it is read again.
#[tokio::test(flavor = "multi_thread")]
async fn a_row_without_its_names_is_read_again() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = uuid::Uuid::from_u128(9).to_string();
    row(
        &a,
        "open_ticket",
        &bill,
        &json!({ "id": bill, "status": "open", "items": [] }),
    );
    assert!(is_changed(charge(&a, &bill, &t).await));
    let hub = a.hub_running().unwrap();
    let named = BillId::new(bill.as_str());
    assert!(hub.with(|r| r.node().state().bill(&named).is_none()));
}

// ── Staff can always go on ──────────────────────────────────────────────────

/// A till closes with a payment in it, and with no main device: recorded.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_always_closes() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    charge(&a, &bill, &t).await.unwrap();
    a.hub_card_started(bill.clone()).unwrap();
    a.close_till(0, None, vec![]).await.unwrap();
    let closed = queued(&a, "close_till");
    assert_eq!(closed[0]["past_hub"]["why"], "card_unknown");

    let (b, _) = alone(&stub).await;
    b.hub_run_drop();
    b.hub_pull_past(10);
    b.close_till(0, None, vec![]).await.unwrap();
    let closed = queued(&b, "close_till");
    assert_eq!(closed[0]["past_hub"]["why"], "no_main_device");
    assert!(closed[0]["past_hub"]["approved_by"].is_null());
}

/// No main device will come: a fixed till charges the bill on a manager's word
/// with a reason, and the settle carries both. Not while there is one to ask.
#[tokio::test(flavor = "multi_thread")]
async fn a_fixed_till_charges_alone_on_a_managers_word() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    let ok = || Some(approval("till.force_close"));
    let alone = |why: &str, by| a.hub_charge_alone(bill.clone(), why.into(), by);
    assert_eq!(refusal(alone("guest", ok())).0, "HUB_NOT_READY", "ask it");
    a.hub_run_drop();
    a.hub_pull_past(10);
    assert_eq!(refusal(alone("guest", None)).0, "approval");
    assert!(matches!(
        alone(" ", ok()),
        Err(CoreError::Validation { .. })
    ));
    alone("guest is leaving", ok()).unwrap();
    charge(&a, &bill, &t).await.unwrap();
    a.hub_card_started(bill.clone())
        .expect("a card is fine too");
    settle(&a, &bill, &t, CASH).await.unwrap();
    let sent = queued(&a, "settle_open_ticket");
    let past = &sent[0]["past_hub"];
    assert_eq!(past["why"], "no_main_device");
    assert_eq!(past["reason"], "guest is leaving");
    assert_eq!(past["approved_by"], MANAGER);
    assert!(uuid::Uuid::parse_str(past["id"].as_str().unwrap()).is_ok());
    // The money by its own id, never another till's.
    let paid = sent[0]["payment_id"].as_str().unwrap();
    assert!(uuid::Uuid::parse_str(paid).is_ok());
}

/// Two tills with no main device both take the money of one bill, each on a
/// manager's word: two payments and two acts, in the queue and in the log.
#[tokio::test(flavor = "multi_thread")]
async fn two_tills_that_both_took_the_money_are_two_payments() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&shop[0], &shop[1]);
    pass(&[a, b], 25).await;
    let bill = fire(a, 5_000).await;
    pass(&[a, b], 3).await;
    let mut seen = Vec::new();
    for core in [a, b] {
        core.hub_run_drop();
        core.hub_pull_past(10);
        let by = Some(approval("till.force_close"));
        core.hub_charge_alone(bill.clone(), "guest".into(), by)
            .unwrap();
        let t = open_till(core).await;
        settle(core, &bill, &t, CASH).await.unwrap();
        let rows = core.store.queued_after(0, 1_000).unwrap();
        let row = rows.iter().find(|r| r.op_type == "settle_open_ticket");
        let row = row.unwrap();
        let (mut sent, _) = core.replay_envelope(row).ok().unwrap();
        core.hub_name_act(row, &mut sent);
        seen.push((
            sent["payment_id"].as_str().unwrap().to_string(),
            sent["act"].as_str().unwrap().to_string(),
        ));
    }
    assert_ne!(seen[0].0, seen[1].0, "two payments");
    assert_ne!(seen[0].1, seen[1].1, "two acts");
}

/// Charge pressed for a bill, by card, with what the sheet showed.
async fn by_card(core: &MadarCore, bill: &str, till: &str, shown: i64) -> Result<(), CoreError> {
    paid_by(core, bill, till, CARD, shown).await
}

pub(crate) async fn paid_by(
    core: &MadarCore,
    bill: &str,
    till: &str,
    method: &str,
    shown: i64,
) -> Result<(), CoreError> {
    core.settle_ticket_split(
        bill.into(),
        till.into(),
        method.into(),
        None,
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
        None,
        Some(shown),
    )
    .await
    .map(|_| ())
}

/// The bill is paid here already, and Charge is pressed once more with other
/// money: said, when nobody has it; a payment of its own, when they do. Never a
/// yes that writes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn other_money_for_a_bill_paid_here_is_never_dropped() {
    for sent in [false, true] {
        let stub = server(Arc::default()).await;
        let (a, t) = alone(&stub).await;
        let bill = fire(&a, 5_000).await;
        charge(&a, &bill, &t).await.unwrap();
        settle(&a, &bill, &t, CASH).await.unwrap();
        if sent {
            a.store
                .with_conn(|c| {
                    let done =
                        "UPDATE outbox SET status='acked' WHERE op_type='settle_open_ticket'";
                    Ok(c.execute(done, [])?)
                })
                .unwrap();
        }
        let rows = |core: &MadarCore| -> Vec<crate::store::OutboxItem> {
            let mut all = core.store.queued_after(0, 1_000).unwrap();
            all.retain(|r| r.op_type == "settle_open_ticket");
            all
        };
        assert!(by_card(&a, &bill, &t, 5_000).await.is_err(), "it is said");
        assert_eq!(rows(&a).len(), 1);
        // The same press again is the same payment.
        if !sent {
            settle(&a, &bill, &t, CASH).await.unwrap();
            assert_eq!(rows(&a).len(), 1);
        }

        a.hub_run_drop();
        a.hub_pull_past(10);
        let by = Some(approval("till.force_close"));
        a.hub_charge_alone(bill.clone(), "guest".into(), by)
            .unwrap();
        a.hub_took_it(bill.clone()).unwrap();
        by_card(&a, &bill, &t, 4_000).await.unwrap();
        let two = rows(&a);
        assert_eq!(two.len(), 2, "both are there (sent: {sent})");
        let of = |i: usize| -> Value {
            let (mut said, _) = a.replay_envelope(&two[i]).ok().unwrap();
            a.hub_name_act(&two[i], &mut said);
            said
        };
        assert_ne!(of(0)["act"], of(1)["act"]);
        assert_ne!(of(0)["payment_id"], of(1)["payment_id"]);
        assert_eq!(of(1)["request"]["total_amount"], 4_000);
        assert_eq!(of(1)["past_hub"]["reason"], "guest");
        // A card is not in the drawer; cash is, by the server's own key.
        let extra = |core: &MadarCore, id: &Value| -> Option<i64> {
            let id = id.as_str().unwrap().to_string();
            let sql = "SELECT SUM(amount) FROM ledger_cash WHERE ckey = ?1";
            let read = |c: &rusqlite::Connection| Ok(c.query_row(sql, [id], |r| r.get(0))?);
            core.store.with_conn(read).unwrap()
        };
        assert_eq!(extra(&a, &of(1)["payment_id"]), None);
        let by = Some(approval("till.force_close"));
        a.hub_charge_alone(bill.clone(), "guest".into(), by)
            .unwrap();
        a.hub_took_it(bill.clone()).unwrap();
        let before = a.till_report().await.unwrap().expected_cash_minor;
        paid_by(&a, &bill, &t, CASH, 3_000).await.unwrap();
        assert_eq!(rows(&a).len(), 3);
        let after = a.till_report().await.unwrap().expected_cash_minor;
        assert_eq!(after - before, 3_000, "it is in the drawer");
    }
}

/// The same without a hub: a second payment is said, never a yes that writes
/// nothing.
#[tokio::test(flavor = "multi_thread")]
async fn without_a_hub_other_money_for_a_paid_bill_is_said() {
    let stub = server(Arc::default()).await;
    let a = crate::branch_hub_tests::till(&stub).await;
    a.set_manual_scheduling(true);
    crate::offline_b_tests::seed_methods(&a);
    let t = open_till(&a).await;
    let bill = fire(&a, 5_000).await;
    settle(&a, &bill, &t, CASH).await.unwrap();
    assert!(by_card(&a, &bill, &t, 5_000).await.is_err());
    assert_eq!(queued(&a, "settle_open_ticket").len(), 1);
}

/// The server refused a payment, and the bill is charged again on a manager's
/// word: with the same money it is that payment, with other money another one,
/// or the shop's log would take it for the first.
#[tokio::test(flavor = "multi_thread")]
async fn a_refused_payment_charged_again_with_other_money_is_another() {
    for other in [false, true] {
        let stub = server(Arc::default()).await;
        let (a, t) = alone(&stub).await;
        let bill = fire(&a, 5_000).await;
        a.hub_run_drop();
        a.hub_pull_past(10);
        let word = || {
            let by = Some(approval("till.force_close"));
            a.hub_charge_alone(bill.clone(), "guest".into(), by)
                .unwrap();
            // The bill leaves the board as it is sent: the money is said.
            a.hub_took_it(bill.clone()).unwrap();
        };
        word();
        paid_by(&a, &bill, &t, CASH, 5_700).await.unwrap();
        let was = queued(&a, "settle_open_ticket").remove(0);
        let first = was["payment_id"].clone();
        a.store
            .with_conn(|c| {
                let no = "UPDATE outbox SET status='dead' WHERE op_type='settle_open_ticket'";
                Ok(c.execute(no, [])?)
            })
            .unwrap();
        word();
        paid_by(&a, &bill, &t, if other { CARD } else { CASH }, 5_700)
            .await
            .unwrap();
        let now = queued(&a, "settle_open_ticket");
        assert_eq!(now.len(), 1, "it takes the refused one's place");
        assert_eq!(now[0]["payment_id"] != first, other, "{was}\n{}", now[0]);
    }
}

/// A manager let a till charge alone, and the main device is back while the
/// sheet is open: it is asked before the money is taken, its no is said, and
/// only somebody who has the money already goes on.
#[tokio::test(flavor = "multi_thread")]
async fn a_main_device_that_is_back_is_asked_before_the_money() {
    for has_it in [false, true] {
        let stub = server(Arc::default()).await;
        let shop = shop(&stub, 2).await;
        pass(&[&shop[0], &shop[1]], 25).await;
        let main = usize::from(shop[1].hub_status().here);
        let (hub, b) = (&*shop[main], &*shop[1 - main]);
        let theirs = open_till(hub).await;
        let bill = fire(hub, 5_000).await;
        pass(&[hub, b], 3).await;
        // Its word was given while nobody could be asked.
        let past = json!([{ "why": "no_main_device", "reason": "guest", "id": "p" },
            b.corrected_now_ms()]);
        let key = format!("hub:past:{}", b.hub_bill_key(&bill));
        b.store.kv_put(&key, &past.to_string()).unwrap();
        assert!(!b.hub_still_mine(bill.clone()), "the sheet asks again");
        assert!(b.hub_ran_out(bill.clone()).is_some());
        assert!(b.hub_card_started(bill.clone()).is_err(), "before the card");

        charge(hub, &bill, &theirs).await.unwrap();
        pass(&[hub, b], 1).await;
        let no = charge(b, &bill, &theirs).await;
        assert_eq!(refusal(no).0, "HUB_BEING_PAID", "said on the sheet");
        assert!(b.hub_ran_out(bill.clone()).is_some(), "and still asked");
        assert!(settle(b, &bill, &theirs, CASH).await.is_err());
        assert!(queued(b, "settle_open_ticket").is_empty());
        if has_it {
            b.hub_took_it(bill.clone()).unwrap();
            assert!(b.hub_still_mine(bill.clone()));
            settle(b, &bill, &theirs, CASH).await.unwrap();
            let sent = queued(b, "settle_open_ticket");
            assert_eq!(sent.len(), 1);
            assert_eq!(sent[0]["past_hub"]["reason"], "guest");
            continue;
        }
        // The other till let go: asked again, it is this one's.
        hub.hub_let_go(bill.clone(), false).unwrap();
        pass(&[hub, b], 1).await;
        charge(b, &bill, &theirs).await.unwrap();
        settle(b, &bill, &theirs, CASH).await.unwrap();
        let sent = queued(b, "settle_open_ticket");
        assert!(sent[0].get("past_hub").is_none(), "as any other bill");
    }
}

/// A sale at the counter, in the shop's log.
pub(crate) fn counter_sale(core: &MadarCore, sale: &str) {
    counter_sale_of(core, sale, 5_000);
}

pub(crate) fn counter_sale_of(core: &MadarCore, sale: &str, total: i64) {
    let made = OpBody::SaleMade {
        sale: madar_hub::SaleId::new(sale),
        cart: None,
        lines: vec![],
        total,
        papers: vec![],
        at: 1,
    };
    let hub = core.hub_running().unwrap();
    hub.with(|r| r.record(vec![made])).unwrap();
}

/// Two tills have one sale open and void it: one of them gives the money back,
/// the other hears that it went back.
#[tokio::test(flavor = "multi_thread")]
async fn only_one_of_two_tills_voids_a_sale() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    pass(&[&shop[0], &shop[1]], 25).await;
    // The main device presses last: its yes to the other is not out yet.
    let main = usize::from(shop[1].hub_status().here);
    let (a, b) = (&*shop[1 - main], &*shop[main]);
    for core in [a, b] {
        may(core, TELLER, &[Act::VoidSale]);
    }
    let sale = "00000000-0000-0000-0000-0000000000e3".to_string();
    counter_sale(a, &sale);
    pass(&[a, b], 2).await;
    let void = |core| {
        MadarCore::void_order_approved(core, sale.clone(), "mistake".into(), None, false, None)
    };
    // Pressed on both before either heard of the other.
    let both: [Result<_, _>; 2] = tokio::join!(void(a), void(b)).into();
    let gave = both
        .iter()
        .position(Result::is_ok)
        .expect("one gives it back");
    let [first, second] = both;
    let no = if gave == 0 { second } else { first };
    assert_eq!(refusal(no).0, "HUB_SALE_VOIDED");
    let (gave, other) = if gave == 0 { (a, b) } else { (b, a) };
    assert_eq!(queued(gave, "void_order").len(), 1);
    assert!(queued(other, "void_order").is_empty());
    // And again once it is known everywhere.
    pass(&[a, b], 2).await;
    assert_eq!(refusal(void(other).await).0, "HUB_SALE_VOIDED");
    assert!(
        a.hub_sale_warning(sale.clone()).is_none(),
        "given back once"
    );
}

/// The shop is cut in two and the same counter sale is voided in both halves:
/// two people handed the money over, and the sale says so, as a table's does.
#[tokio::test(flavor = "multi_thread")]
async fn a_counter_sale_voided_in_both_halves_says_so() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let both = [&*shop[0], &*shop[1]];
    pass(&both, 25).await;
    let sale = "00000000-0000-0000-0000-0000000000e5".to_string();
    counter_sale(both[0], &sale);
    pass(&both, 2).await;
    for core in both {
        may(core, TELLER, &[Act::VoidSale]);
        core.hub_links_stop();
    }
    pass(&both, 40).await;
    for core in both {
        assert!(core.hub_status().here, "a main device in each half");
        core.void_order_approved(sale.clone(), "mistake".into(), None, false, None)
            .await
            .unwrap();
        assert_eq!(core.hub_sale_warning(sale.clone()), None);
    }
    // The server hears of two voids, each by its own name: also from the log the
    // two halves have in common once they meet.
    let names: Vec<Value> = both
        .iter()
        .map(|core| {
            let sent = queued(core, "void_order");
            assert_eq!(sent.len(), 1);
            assert_eq!(queued(core, "void_order"), sent, "the same when sent again");
            sent[0]["void_id"].clone()
        })
        .collect();
    assert!(names.iter().all(Value::is_string), "{names:?}");
    assert_ne!(names[0], names[1]);
    for core in both {
        core.hub_in_front(true).await;
    }
    link(&both).await;
    pass(&both, 25).await;
    for core in both {
        let hub = core.hub_running().unwrap();
        for (name, whose) in names.iter().zip(both) {
            let whose = whose.lan_device_id().into();
            let act = madar_hub::cloud::act_name(name.as_str().unwrap(), &whose);
            let act = madar_hub::OpId::new(format!("note:act:{act}"));
            assert!(
                hub.with(|r| r.node().ledger().get(&act).is_some()),
                "{act:?}"
            );
        }
        // Named in capitals or not, as a screen has it.
        assert!(core.hub_sale_warning(sale.to_uppercase()).is_some());
    }
}

/// The answer to a refund was lost and the hub was switched off: it is still
/// asked about, and what was given is booked the way refunds always were.
#[tokio::test(flavor = "multi_thread")]
async fn a_question_outlives_the_hub() {
    for gave in [true, false] {
        let stub = busy_server().await;
        let (a, _) = alone(&stub).await;
        may(&a, TELLER, &[Act::Refund]);
        let sale = "00000000-0000-0000-0000-0000000000e4".to_string();
        let made = OpBody::SaleMade {
            sale: madar_hub::SaleId::new(sale.clone()),
            cart: None,
            lines: vec![],
            total: 5_000,
            papers: vec![],
            at: 1,
        };
        let hub = a.hub_running().unwrap();
        hub.with(|r| r.record(vec![made])).unwrap();
        let refund = || {
            a.refund_order(
                sale.clone(),
                1_000,
                "cash".into(),
                "customer_request".into(),
                None,
            )
        };
        full(&a, true);
        assert!(refund().await.is_err(), "allowed, and not written here");
        full(&a, false);
        killed(&a).await;

        let key = a.hub_own().unwrap().key().unwrap().public();
        let fixed = |v, on| list_of(v, on, &[(&a, Some(key))], Standing::Fixed);
        let people = people_of(&a);
        bundle(&a, Some(fixed(3, false))).await;
        put_people(&a, people.clone());
        assert!(a.hub_running().is_none());
        let asks = a.hub_unfinished();
        assert_eq!((asks.len(), asks[0].amount_minor), (1, 1_000));
        assert_eq!(asks[0].order_id, sale);
        assert_eq!(refusal(refund().await).0, "HUB_FINISH_FIRST");
        assert!(queued(&a, "refund_order").is_empty(), "never by itself");
        a.hub_finish(asks[0].key.clone(), gave).unwrap();
        a.hub_finish(asks[0].key.clone(), gave).unwrap();
        assert!(a.hub_unfinished().is_empty());
        assert_eq!(queued(&a, "refund_order").len(), usize::from(gave));

        // On again: the log has the refund that was given, and no other.
        a.hub_pull_past(0);
        bundle(&a, Some(fixed(4, true))).await;
        put_people(&a, people);
        a.hub_run_sync();
        pass(&[&a], 3).await;
        let back = a.hub_running().unwrap().with(|r| {
            let sales = &r.node().state().kitchen.sales;
            sales[&madar_hub::SaleId::new(sale.clone())].refunded()
        });
        assert_eq!(back, if gave { 1_000 } else { 0 });
    }
}

/// The disk is full at the very moment the hub is switched off, with "did you
/// give it back?" on the screen: the answer is booked all the same, or said to
/// have failed. Never taken in silence.
#[tokio::test(flavor = "multi_thread")]
async fn an_answer_is_never_taken_and_forgotten() {
    let stub = busy_server().await;
    let (a, _) = alone(&stub).await;
    may(&a, TELLER, &[Act::Refund]);
    let sale = "00000000-0000-0000-0000-0000000000e6".to_string();
    counter_sale(&a, &sale);
    full(&a, true);
    let refund = a.refund_order(
        sale.clone(),
        1_000,
        "cash".into(),
        "customer_request".into(),
        None,
    );
    assert!(refund.await.is_err(), "allowed, and not written here");
    full(&a, false);
    killed(&a).await;
    let on_screen = a.hub_unfinished().remove(0).key;
    let sql = |sql: &str| a.store.with_conn(|c| Ok(c.execute_batch(sql)?)).unwrap();
    sql(
        "CREATE TRIGGER no_room BEFORE INSERT ON kv WHEN NEW.k LIKE 'hub:asking:%' \
         BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    let key = a.hub_own().unwrap().key().unwrap().public();
    let off = list_of(3, false, &[(&a, Some(key))], Standing::Fixed);
    bundle(&a, Some(off)).await;
    assert!(a.hub_running().is_none());
    full(&a, true);
    assert!(a.hub_finish(on_screen.clone(), true).is_err(), "still full");
    full(&a, false);
    sql("DROP TRIGGER no_room");
    for _ in 0..2 {
        a.hub_finish(on_screen.clone(), true).unwrap();
        assert_eq!(queued(&a, "refund_order").len(), 1, "booked, once");
    }
}

/// Two tills were paid for one bill. The person says which payment is given
/// back; the other till's leaves that till's drawer and is no refund of the
/// sale.
#[tokio::test(flavor = "multi_thread")]
async fn a_refund_names_the_payment_it_gives_back() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    may(&a, TELLER, &[Act::Refund]);
    let bill = fire(&a, 5_000).await;
    pass(&[&a], 1).await;
    settle(&a, &bill, &t, CASH).await.unwrap();
    pass(&[&a], 1).await;
    assert!(a.hub_payments(bill.clone()).is_empty(), "nothing to pick");
    let other = "00000000-0000-0000-0000-0000000000f2".to_string();
    let twice = madar_hub::PaymentId::new("00000000-0000-0000-0000-0000000000f3");
    let hub = a.hub_running().unwrap();
    another_opens(&a, &other).await;
    hub.with(|r| {
        r.record(vec![OpBody::Paid {
            payment: twice.clone(),
            bill: BillId::new(&*bill),
            amount: 5_000,
            claim: None,
            covers: None,
            reference: None,
            till: Some(madar_hub::TillId::new(&*other)),
        }])
    })
    .unwrap();
    let views = a.hub_payments(bill.clone());
    assert_eq!(views.len(), 2);
    let sale: Vec<bool> = views.iter().map(|v| v.is_sale).collect();
    assert_eq!(sale, [true, false]);
    assert_eq!(views[0].method, "Cash", "its name, as the settle said it");
    assert_eq!(views[1].method, "", "nobody here heard how");
    // The staff read it on the sale, and can give it back below.
    let told = a.hub_sale_warning(bill.clone()).unwrap();
    assert!(
        told.contains("50.00") && told.contains("too much"),
        "{told}"
    );
    let refund = |payment: Option<String>| {
        a.refund_payment_approved(
            bill.clone(),
            5_000,
            "cash".into(),
            "customer_request".into(),
            None,
            Vec::new(),
            None,
            payment,
        )
    };
    let no = refusal(refund(None).await);
    assert_eq!(no.0, "HUB_PICK_PAYMENT");
    refund(Some(twice.to_string())).await.unwrap();
    let sent = &queued(&a, "refund_order")[0];
    assert_eq!(sent["payment_id"], twice.as_str());
    assert_eq!(sent["payment_extra"], true);
    assert_eq!(sent["request"]["till_id"], *other);
    let of = |till: &str| crate::ledger::views::cash_movements(&a.store, till).unwrap();
    assert_eq!(of(&other)[0].amount_minor, -5_000);
    assert!(of(&t).is_empty());
    let left = a.list_order_refunds(bill.clone()).await.unwrap();
    assert_eq!(left.refundable_remaining_minor, 5_700, "the sale stands");
    assert_eq!(a.hub_sale_warning(bill.clone()), None, "it is settled");
    // One left, the sale's own: as any refund, from this drawer.
    assert!(a.hub_payments(bill.clone()).is_empty());
    refund(None).await.unwrap();
    let sent = &queued(&a, "refund_order")[1];
    assert_ne!(sent["payment_id"], twice.as_str());
    assert!(sent.get("payment_extra").is_none());
    assert_eq!(sent["request"]["till_id"], *t);
    let left = a.list_order_refunds(bill.clone()).await.unwrap();
    assert_eq!(left.refundable_remaining_minor, 700);
}

/// The sale is voided and the other till's money is still in its drawer: that
/// one goes back, and the sale's own never a second time.
#[tokio::test(flavor = "multi_thread")]
async fn a_voided_sales_other_payment_still_goes_back() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    may(&a, TELLER, &[Act::Refund]);
    let bill = fire(&a, 5_000).await;
    pass(&[&a], 1).await;
    settle(&a, &bill, &t, CASH).await.unwrap();
    pass(&[&a], 1).await;
    let refund = |payment: Option<String>| {
        a.refund_payment_approved(
            bill.clone(),
            5_000,
            "cash".into(),
            "customer_request".into(),
            None,
            Vec::new(),
            None,
            payment,
        )
    };
    let twice = madar_hub::PaymentId::new("00000000-0000-0000-0000-0000000000f3");
    let hub = a.hub_running().unwrap();
    let of = BillId::new(&*bill);
    let own = hub.with(|r| {
        let paid = &r.node().state().bill(&of).unwrap().payments;
        paid.keys().next().unwrap().to_string()
    });
    hub.with(|r| {
        r.record(vec![OpBody::Paid {
            payment: twice.clone(),
            bill: of.clone(),
            amount: 5_000,
            claim: None,
            covers: None,
            reference: None,
            till: Some(madar_hub::TillId::new(&*t)),
        }])
    })
    .unwrap();
    let okey = a.sale_key(&bill);
    a.store
        .with_tx(|c| {
            use crate::ledger::{stored, write_row, Origin, T_ORDER};
            let mut sale = stored(c, T_ORDER, &okey)?.expect("the sale").raw;
            sale["status"] = "voided".into();
            write_row(c, T_ORDER, &okey, &sale, Origin::Local, None)
        })
        .unwrap();
    let views = a.hub_payments(bill.clone());
    let ids: Vec<&str> = views.iter().map(|v| v.payment_id.as_str()).collect();
    assert_eq!(ids, [twice.as_str()], "only what is still in a drawer");
    assert!(refund(Some(own)).await.is_err(), "the void gave it back");
    refund(None).await.unwrap();
    let sent = queued(&a, "refund_order");
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["payment_id"], twice.as_str());
    assert_eq!(sent[0]["payment_extra"], true);
    assert!(a.hub_payments(bill.clone()).is_empty());
    assert!(refund(None).await.is_err(), "and once");
}

/// The manager's word is for the bill on this sheet: not once ten minutes went
/// by, and a main device that is back is asked first.
#[tokio::test(flavor = "multi_thread")]
async fn a_managers_word_does_not_stand_for_ever() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    pass(&[&a], 1).await;
    let word = || {
        a.hub_run_drop();
        a.hub_pull_past(10);
        let by = Some(approval("till.force_close"));
        a.hub_charge_alone(bill.clone(), "guest".into(), by)
            .unwrap();
    };
    word();
    charge(&a, &bill, &t).await.unwrap();
    let skew = &a.clock_skew_secs;
    skew.fetch_add(11 * 60, std::sync::atomic::Ordering::Relaxed);
    assert!(charge(&a, &bill, &t).await.is_err(), "the word is over");

    word();
    // Its rows are read by the next start: it runs again.
    a.hub_pull_past(0);
    killed(&a).await;
    charge(&a, &bill, &t).await.unwrap();
    let hub = a.hub_running().unwrap();
    let (claim, _, _) = hub.held(&BillId::new(bill.clone())).expect("it asked");
    settle(&a, &bill, &t, CASH).await.unwrap();
    let sent = queued(&a, "settle_open_ticket");
    let paid = madar_hub::PaymentId::of(&claim);
    assert_eq!(sent[0]["payment_id"], paid.as_str());
}

/// A bill's customer is changed, and changed back, while each choice is in the
/// shop's log already: all three are said, and the last stands.
#[tokio::test(flavor = "multi_thread")]
async fn a_customer_changed_back_is_changed_back() {
    let stub = server(Arc::default()).await;
    let (a, _) = alone(&stub).await;
    if let Some(s) = a.session.write().unwrap().as_mut() {
        let caps = ["orders.create", "payments.take", "customers.attach"];
        s.authz = Some(crate::session::AuthzGrants {
            capabilities: caps.map(String::from).to_vec(),
            ..Default::default()
        });
    }
    let bill = fire(&a, 5_000).await;
    assert!(a.hub_follow());
    let (one, two) = (
        "00000000-0000-0000-0000-0000000000d1".to_string(),
        "00000000-0000-0000-0000-0000000000d2".to_string(),
    );
    for who in [Some(&one), Some(&two), Some(&one), None, Some(&one)] {
        a.set_ticket_customer(bill.clone(), who.cloned()).unwrap();
        assert!(a.hub_follow());
        let now = a.hub_running().unwrap().with(|r| {
            let state = r.node().state();
            let of = state.customers.get(&bill).cloned().flatten();
            of.map(|c| c.to_string())
        });
        assert_eq!(now.as_ref(), who);
    }
    let acts = a.hub_running().unwrap().with(|r| {
        let acts = r.node().ledger().ops();
        acts.filter_map(|op| madar_hub::cloud::HubAct::of(&op.body))
            .filter(|x| x.envelope["op"] == "set_ticket_customer")
            .count()
    });
    assert_eq!(acts, 5);
    // The queue still holds one of them: the last.
    assert_eq!(queued(&a, "set_ticket_customer").len(), 1);
}

/// A Charge sheet whose claim was let go by somebody else hears it, and asks
/// again before it takes anything. Closed on another till meanwhile, only the
/// cashier knows if this guest's money was taken too.
#[tokio::test(flavor = "multi_thread")]
async fn a_sheet_whose_claim_ended_takes_nothing_unasked() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    charge(&a, &bill, &t).await.unwrap();
    assert!(a.hub_still_mine(bill.clone()));
    let hub = a.hub_running().unwrap();
    let id = BillId::new(bill.clone());
    let (claim, _, _) = hub.held(&id).unwrap();
    let let_go = OpBody::ClaimReleased {
        claim: claim.clone(),
        bill: id.clone(),
        reason: madar_hub::ReleaseReason::Manager,
    };
    hub.with(|r| r.record(vec![let_go])).unwrap();
    assert!(!a.hub_still_mine(bill.clone()));
    assert!(a.hub_taken(&bill, None).is_none());

    // Another till took the whole of it.
    let paid = OpBody::Paid {
        payment: madar_hub::PaymentId::new("other"),
        bill: id.clone(),
        claim: None,
        amount: 5_700,
        covers: None,
        reference: None,
        till: None,
    };
    hub.with(|r| r.record(vec![paid])).unwrap();
    let no = refusal(settle(&a, &bill, &t, CASH).await);
    assert_eq!(no.0, "HUB_PAID_ELSEWHERE");
    assert!(queued(&a, "settle_open_ticket").is_empty());
    // "Yes, I took it too."
    a.hub_took_it(bill.clone()).unwrap();
    assert!(a.hub_still_mine(bill.clone()));
    settle(&a, &bill, &t, CASH).await.unwrap();
    let sent = queued(&a, "settle_open_ticket");
    assert_eq!(sent.len(), 1);
    let paid = madar_hub::PaymentId::of(&claim);
    assert_eq!(sent[0]["payment_id"], paid.as_str());
}

/// A refund the shop allowed and nobody here heard of: asked about, never
/// booked by itself; another of that sale waits for the answer.
#[tokio::test(flavor = "multi_thread")]
async fn a_refund_nobody_heard_of_is_a_question() {
    for gave in [true, false] {
        let stub = server(Arc::default()).await;
        let (a, t) = alone(&stub).await;
        may(&a, TELLER, &[Act::Refund]);
        let sale = "00000000-0000-0000-0000-0000000000e1".to_string();
        let made = OpBody::SaleMade {
            sale: madar_hub::SaleId::new(sale.clone()),
            cart: None,
            lines: vec![],
            total: 5_000,
            papers: vec![],
            at: 1,
        };
        let hub = a.hub_running().unwrap();
        hub.with(|r| r.record(vec![made])).unwrap();
        let refund = || async {
            a.refund_order(
                sale.clone(),
                1_000,
                "cash".into(),
                "customer_request".into(),
                None,
            )
            .await
        };
        full(&a, true);
        assert!(refund().await.is_err(), "allowed, and not written here");
        full(&a, false);
        killed(&a).await;
        may(&a, TELLER, &[Act::Refund]);
        assert!(
            queued(&a, "refund_order").is_empty(),
            "nobody said it was given"
        );
        let asks = a.hub_unfinished();
        assert_eq!((asks.len(), asks[0].amount_minor), (1, 1_000));
        assert_eq!(asks[0].order_id, sale);
        assert_eq!(refusal(refund().await).0, "HUB_FINISH_FIRST");
        a.hub_finish(asks[0].key.clone(), gave).unwrap();
        a.hub_finish(asks[0].key.clone(), gave).unwrap();
        assert!(a.hub_unfinished().is_empty());
        assert_eq!(queued(&a, "refund_order").len(), usize::from(gave));
        // The very same again, for real this time.
        refund().await.unwrap();
        assert_eq!(queued(&a, "refund_order").len(), 1 + usize::from(gave));
        let _ = &t;
    }
}

/// The same of a void, where that till had thrown one of the same sale away
/// before: the old one says nothing of the new one.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_nobody_confirmed_says_check_first_after_a_discard_too() {
    for before in [false, true] {
        let stub = server(Arc::default()).await;
        let (a, _t) = alone(&stub).await;
        let bill = fire(&a, 5_000).await;
        pass(&[&a], 1).await;
        let id = BillId::new(&*bill);
        let hub = a.hub_running().unwrap();
        let paid = OpBody::Paid {
            payment: "p-first".into(),
            bill: id.clone(),
            amount: 1_000,
            claim: None,
            covers: None,
            reference: None,
            till: None,
        };
        hub.with(|r| r.record(vec![paid])).unwrap();
        let void = |n: u32| AskAct::VoidSale {
            void: format!("00000000-0000-0000-0000-0000000000e{n}").into(),
            sale: madar_hub::SaleId::new(&*bill),
            reason: "mistake".into(),
            of: Some((id.clone(), "p-first".into())),
            amount: Some(1_000),
            anyway: false,
        };
        let states = || -> Vec<String> { a.hub_bills().into_iter().map(|b| b.state).collect() };
        if before {
            mona_asks(&a, &a, void(1)).await;
            let id = "00000000-0000-0000-0000-0000000000e1";
            let act = madar_hub::cloud::act_name(id, &a.lan_device_id().into()).to_string();
            let row = madar_hub_run::desk::Queued {
                key: format!("{bill}:void"),
                again: 0,
                person: TELLER.into(),
                session: None,
                at_ms: a.corrected_now_ms(),
                envelope: json!({ "op": "void_order", "teller_id": TELLER, "order_id": bill,
                    "void_id": id, "payment_id": "p-first",
                    "request": { "reason": "mistake", "amount": 1_000 } }),
                facts: Default::default(),
            };
            hub.with(|r| r.follow(row)).unwrap();
            pass(&[&a], 1).await;
            assert!(states().is_empty(), "written down");
            hub.with(|r| {
                let refused = vec![madar_hub::cloud::ActAnswer {
                    act: act.clone(),
                    status: 404,
                    code: Some("KEPT_FOR_REVIEW".into()),
                    body: None,
                }];
                let now = r.node().generation().unwrap().clone();
                let heard = madar_hub_run::post::Heard {
                    refused,
                    ..Default::default()
                };
                r.posted(&now, &heard);
                r.never_happened(&act, &TELLER.into())
            })
            .unwrap();
            assert!(states().is_empty(), "it never happened");
        }
        mona_asks(&a, &a, void(2)).await;
        assert_eq!(states(), ["check_first"], "after a discard: {before}");
    }
}

/// Money was allowed to go back on a bill and nobody said yet that it did: the
/// next charge is told to look, may go on, and then the owner reads it. Once the
/// device answers, either way, there is nothing to say.
#[tokio::test(flavor = "multi_thread")]
async fn a_bill_with_a_refund_nobody_confirmed_says_check_first() {
    for answer in [None, Some(true), Some(false)] {
        let stub = server(Arc::default()).await;
        let (a, t) = alone(&stub).await;
        let bill = fire(&a, 5_000).await;
        pass(&[&a], 1).await;
        let id = BillId::new(&*bill);
        assert!(log_bill(&a, &bill).is_open());
        let hub = a.hub_running().unwrap();
        let back = "00000000-0000-0000-0000-0000000000f7";
        let paid = OpBody::Paid {
            payment: "p-first".into(),
            bill: id.clone(),
            amount: 1_000,
            claim: None,
            covers: None,
            reference: None,
            till: None,
        };
        hub.with(|r| r.record(vec![paid])).unwrap();
        let refund = AskAct::Refund {
            refund: madar_hub::RefundId::new(back),
            bill: id.clone(),
            payment: "p-first".into(),
            amount: 1_000,
            units: vec![],
        };
        mona_asks(&a, &a, refund).await;
        let states = |a: &MadarCore| -> Vec<String> {
            let all = a.hub_bills().into_iter();
            all.map(|b| b.state).collect()
        };
        assert_eq!(states(&a), ["check_first"]);
        let (code, words) = refusal(charge(&a, &bill, &t).await);
        assert_eq!(code, "HUB_CHECK_FIRST");
        assert!(words.contains("10.00"), "{words}");
        match answer {
            // "I checked, charge it."
            None => {
                a.hub_charge(bill.clone(), t.clone(), vec![], None, None, false, true)
                    .await
                    .unwrap();
                // Asked once: the sheet asks again as its figures move.
                charge(&a, &bill, &t).await.unwrap();
            }
            Some(given) => {
                hub.with(|r| match given {
                    true => r.follow(madar_hub_run::desk::Queued {
                        key: back.into(),
                        again: 0,
                        person: TELLER.into(),
                        session: None,
                        at_ms: a.corrected_now_ms(),
                        envelope: json!({ "op": "refund_order", "teller_id": TELLER,
                            "order_id": back, "payment_id": "p-first",
                            "request": { "amount": 1_000, "client_ref": back } }),
                        facts: Default::default(),
                    }),
                    false => {
                        let no = OpBody::NotDone {
                            op: madar_hub::OpId::new(format!("refund:{back}")),
                            bill: Some(id.clone()),
                            sale: None,
                            by: TELLER.into(),
                            at: a.corrected_now_ms(),
                        };
                        r.record(vec![no]).unwrap();
                        Ok(())
                    }
                })
                .unwrap();
                assert!(states(&a).is_empty(), "it went by itself");
                if !given {
                    // The first money is still there: that much less is left.
                    continue;
                }
                charge(&a, &bill, &t).await.unwrap();
            }
        }
        settle(&a, &bill, &t, CASH).await.unwrap();
        let sent = queued(&a, "settle_open_ticket").remove(0);
        let said = sent["past_hub"]["reason"].as_str().unwrap_or_default();
        assert_eq!(said.contains("had checked"), answer.is_none(), "{said}");
    }
}

/// A phone leaves the shop: it never charges a shared bill alone, and says
/// where to.
#[tokio::test(flavor = "multi_thread")]
async fn a_phone_never_charges_alone() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    let bill = fire(&a, 5_000).await;
    let key = a.hub_own().unwrap().key().unwrap().public();
    let people = people_of(&a);
    let phone = list_of(3, true, &[(&a, Some(key))], Standing::Carried);
    bundle(&a, Some(phone)).await;
    put_people(&a, people);
    pass(&[&a], 60).await;
    let ok = Some(approval("till.force_close"));
    let no = a.hub_charge_alone(bill.clone(), "guest".into(), ok);
    let (code, words) = refusal(no);
    assert_eq!(code, "HUB_PHONE");
    assert_eq!(words, crate::i18n::tr("en", "hub.charge_on_a_till"));
    assert_eq!(refusal(charge(&a, &bill, &t).await).0, "HUB_PHONE");
}

/// Somebody new today, whom the shop's list lacks: a manager's PIN lets them
/// work, and it is recorded.
#[tokio::test(flavor = "multi_thread")]
async fn a_manager_lets_someone_new_work() {
    let stub = server(Arc::default()).await;
    let a = shop(&stub, 1).await.remove(0);
    let mut people = people_of(&a);
    let mut manager = people[0].clone();
    manager["user_id"] = MANAGER.into();
    manager["name"] = "Mona".into();
    manager["role"] = "branch_manager".into();
    people[0] = manager;
    put_people(&a, people);
    a.hub.running.stop_reading_people();
    a.hub_running()
        .unwrap()
        .with(|r| r.set_people(a.hub_people()));
    may(&a, MANAGER, &[Act::VouchPerson]);
    pass(&[&a], 25).await;
    let no = a.open_till(0, None).await.map(|_| ());
    assert_eq!(refusal(no).0, "HUB_PERSON");
    let ok = approval("till.force_close");
    a.hub_keep_pin(&ok.id, "1234");
    // The app dies once the shop has the manager's word: nothing is lost.
    full(&a, true);
    let said = a.hub_let_me_in("started today".into(), ok).await;
    assert!(said.is_err());
    full(&a, false);
    killed(&a).await;
    may(&a, MANAGER, &[Act::VouchPerson]);
    open_till(&a).await;
    let said = queued(&a, "record_let_in");
    assert_eq!(said.len(), 1);
    assert_eq!(said[0]["teller_id"], TELLER);
    assert_eq!(said[0]["request"]["approved_by"], MANAGER);
    assert_eq!(said[0]["request"]["reason"], "started today");
}

// ── Small ones ──────────────────────────────────────────────────────────────

/// A copy with something left out is still known as one after a restart.
#[tokio::test(flavor = "multi_thread")]
async fn a_start_does_not_forget_which_copies_are_the_shops() {
    let stub = server(Arc::default()).await;
    let (a, _) = alone(&stub).await;
    a.store
        .kv_put("hub:act:row-1", r#"["act-1",true]"#)
        .unwrap();
    // As at a start: nothing is held, and the list is taken from the disk.
    a.hub.running.killed();
    a.hub_take_list().await;
    assert!(a.hub_running().is_some());
    let kept = a.store.kv_list_prefix("hub:act:").unwrap();
    assert_eq!(kept.len(), 1);
}

/// Without its credential the device cannot send, and the internet is not what
/// is missing.
#[tokio::test(flavor = "multi_thread")]
async fn no_credential_is_not_offline() {
    let stub = server_with(Arc::default(), |req| {
        req.path
            .starts_with("/devices/me/hub-session")
            .then(|| StubResponse::json(200, json!({ "token": "t" })))
    })
    .await;
    let (a, _) = alone(&stub).await;
    fire(&a, 5_000).await;
    a.store.kv_delete(crate::K_DEVICE_CREDENTIAL).unwrap();
    a.note_connectivity(true);
    for _ in 0..4 {
        pass(&[&a], 1).await;
        let _ = a.drain_outbox().await;
    }
    assert!(stub.requests("/sync/hub").is_empty());
    assert!(a.current_session().unwrap().online, "it is there");
    let fails = &a.offline_probe_fails;
    assert_eq!(fails.load(std::sync::atomic::Ordering::Relaxed), 0);
    assert_eq!(
        a.hub_status().problem,
        crate::i18n::tr("en", "hub.no_credential")
    );
}

/// What goes the old way from a shop that knows a hub names its act and when it
/// was done, so a second copy by the other road changes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn an_act_sent_the_old_way_has_its_name_and_moment() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    a.hub_follow();
    let logged = a.hub_running().unwrap().with(|r| {
        let acts = r.node().ledger().ops();
        let mut acts = acts.filter_map(|op| madar_hub::cloud::HubAct::of(&op.body));
        acts.find(|x| x.envelope["op"] == "open_till").unwrap()
    });
    let mut sent = queued(&a, "open_till").remove(0);
    assert_eq!(sent["request"]["id"], t);
    let op = a.store.queued_after(0, 10).unwrap();
    let op = op.iter().find(|r| r.op_type == "open_till").unwrap();
    a.hub_name_act(op, &mut sent);
    assert_eq!(sent["act"], logged.act);
    let at = madar_time::wire::parse_rfc3339(sent["occurred_at"].as_str().unwrap()).unwrap();
    let at = madar_time::wire::unix_millis(at.to_offset(madar_time::UtcOffset::UTC));
    assert_eq!(at, logged.at_ms);
}

/// Off for a while and on again: a bill the server closed meanwhile is not
/// open in the shop's log; one the server still has is.
#[tokio::test(flavor = "multi_thread")]
async fn a_bill_closed_while_the_hub_was_off_is_over() {
    let stub = server(Arc::default()).await;
    let (a, _) = alone(&stub).await;
    let (gone, still) = (fire(&a, 5_000).await, fire(&a, 700).await);
    pass(&[&a], 1).await;
    let key = a.hub_own().unwrap().key().unwrap().public();
    let people = people_of(&a);
    let fixed = |v, on| list_of(v, on, &[(&a, Some(key))], Standing::Fixed);
    bundle(&a, Some(fixed(3, false))).await;
    // Both went out the old way, and one was paid by the internet.
    a.store
        .with_conn(|c| Ok(c.execute("DELETE FROM outbox", [])?))
        .unwrap();
    row(
        &a,
        "open_ticket",
        &still,
        &json!({ "id": still, "client_key": still, "status": "open" }),
    );
    bundle(&a, Some(fixed(4, true))).await;
    put_people(&a, people);
    assert!(a.hub_running().is_some());
    assert!(log_bill(&a, &gone).ended);
    assert!(log_bill(&a, &still).is_open());
    assert!(a.store.kv_get("hub:was_off").unwrap().is_none());
}

/// A manager's PIN typed for something the hub was never asked about is not
/// kept longer than the approval lives.
#[tokio::test(flavor = "multi_thread")]
async fn a_pin_nobody_used_is_dropped() {
    let stub = server(Arc::default()).await;
    let (a, _) = alone(&stub).await;
    a.hub_keep_pin("discount", "1234");
    a.hub_tick();
    assert_eq!(a.hub.running.pins_kept(), 1);
    a.clock_skew_secs
        .fetch_add(601, std::sync::atomic::Ordering::Relaxed);
    a.hub_tick();
    assert_eq!(a.hub.running.pins_kept(), 0);
}

/// A till that lost the main device, and one that was started again, ask before
/// they take money for a bill they were given; a card in the machine does not.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_out_of_reach_asks_before_the_money() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    pass(&[&shop[0], &shop[1]], 25).await;
    let main = usize::from(shop[1].hub_status().here);
    let (hub, b) = (&*shop[main], &*shop[1 - main]);
    let t = open_till(b).await;
    let bill = fire(b, 5_000).await;
    let card = fire(b, 3_000).await;
    pass(&[hub, b], 2).await;
    charge(b, &bill, &t).await.unwrap();
    charge(b, &card, &t).await.unwrap();
    b.hub_card_started(card.clone()).unwrap();
    pass(&[hub, b], 60).await;
    assert!(b.hub_still_mine(bill.clone()), "the main device is there");
    hub.hub_links_stop();
    hub.hub_run_drop();
    // More than twelve seconds after the last it heard, and before it takes
    // over at fifteen. What the main device said last may still be on its way
    // when it goes: counted from then, however slow the machine.
    for _ in 0..60 {
        if !b.hub_still_mine(bill.clone()) {
            break;
        }
        pass(&[b], 1).await;
    }
    assert!(!b.hub_status().here);
    assert!(!b.hub_still_mine(bill.clone()));
    assert!(b.hub_ran_out(bill.clone()).is_some());
    assert!(b.hub_taken(&bill, None).is_none());
    assert!(settle(b, &bill, &t, CASH).await.is_err());
    assert!(queued(b, "settle_open_ticket").is_empty());
    assert!(b.hub_still_mine(card.clone()));
    assert!(b.hub_taken(&card, None).is_some());

    // The shop is this till's now, and it says yes to itself again.
    pass(&[b], 30).await;
    assert!(b.hub_status().here);
    let again = b.hub_charge(bill.clone(), t.clone(), vec![], None, None, false, true);
    again.await.unwrap();
    assert!(b.hub_still_mine(bill.clone()));
    assert_eq!(b.hub_ran_out(bill.clone()), None);
    killed(b).await;
    assert!(!b.hub_still_mine(bill.clone()), "started again");
    assert!(b.hub_taken(&card, None).is_some());
    settle(b, &bill, &t, CASH).await.unwrap();
    assert_eq!(queued(b, "settle_open_ticket").len(), 1, "it asked itself");
}

/// The void of a table's sale is written against its payment, under one name
/// on whichever till; and what was given back is not given back again.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_names_the_payment_it_gives_back() {
    let stub = server(Arc::default()).await;
    let (a, t) = alone(&stub).await;
    may(&a, TELLER, &[Act::Refund, Act::VoidSale]);
    let (one, two) = (fire(&a, 5_000).await, fire(&a, 3_000).await);
    pass(&[&a], 1).await;
    settle(&a, &one, &t, CASH).await.unwrap();
    settle(&a, &two, &t, CASH).await.unwrap();
    pass(&[&a], 1).await;
    let void = |id: &str| a.void_order_approved(id.into(), "mistake".into(), None, false, None);
    void(&one).await.unwrap();
    let voided = log_bill(&a, &one);
    let back: Vec<_> = voided.refunds.values().collect();
    let paid = voided.payments.keys().next().unwrap();
    assert_eq!(back, [&(paid.clone(), 5_700)]);
    let sent = queued(&a, "void_order");
    assert_eq!(sent.len(), 1);
    let key = format!("{}:void", a.sale_key(&one));
    assert!(a.store.live_seq_of(&key).unwrap().is_some(), "{key}");

    // Another till gave some of it back, which this one's own books lack.
    let paid = log_bill(&a, &two).payments.keys().next().unwrap().clone();
    let elsewhere = AskAct::Refund {
        refund: madar_hub::RefundId::new("elsewhere"),
        payment: paid,
        bill: BillId::new(&*two),
        amount: 1_000,
        units: Vec::new(),
    };
    a.hub_asked(elsewhere, None).await.unwrap();
    let no = void(&two).await.unwrap_err();
    assert!(
        matches!(&no, CoreError::Validation { field, .. } if field == "order_id"),
        "{no:?}"
    );
    assert_eq!(queued(&a, "void_order").len(), 1);
}

// ── A second copy that meets a shut door ────────────────────────────────────

/// The network between two devices, where one way can go quiet and the cable can
/// be pulled.
struct Cable {
    port: u16,
    /// Nothing that `(the called, the caller)` say arrives.
    quiet: Arc<(AtomicBool, AtomicBool)>,
    pulled: tokio::sync::watch::Sender<u32>,
}

impl Cable {
    async fn to(port: u16) -> Cable {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let quiet = Arc::new((AtomicBool::new(false), AtomicBool::new(false)));
        let (pulled, seen) = tokio::sync::watch::channel(0);
        let cable = Cable {
            port: listener.local_addr().unwrap().port(),
            quiet: quiet.clone(),
            pulled,
        };
        tokio::spawn(async move {
            while let Ok((caller, _)) = listener.accept().await {
                let Ok(called) = tokio::net::TcpStream::connect(("127.0.0.1", port)).await else {
                    continue;
                };
                let (quiet, mut pulled) = (quiet.clone(), seen.clone());
                pulled.mark_unchanged();
                tokio::spawn(async move {
                    let (from_caller, to_caller) = caller.into_split();
                    let (from_called, to_called) = called.into_split();
                    tokio::select! {
                        () = carry(from_called, to_caller, &quiet.0) => {}
                        () = carry(from_caller, to_called, &quiet.1) => {}
                        _ = pulled.changed() => {}
                    }
                });
            }
        });
        cable
    }

    /// Out and in again, and both ways are heard from now on.
    async fn plugged_in_again(&self, hub: &MadarCore, b: &MadarCore) {
        self.pulled.send_modify(|n| *n += 1);
        until("cut off", || {
            hub.hub_setup().links == 0 && b.hub_setup().links == 0
        })
        .await;
        self.quiet.0.store(false, SeqCst);
        self.quiet.1.store(false, SeqCst);
        self.link(hub, b).await;
    }

    async fn link(&self, hub: &MadarCore, b: &MadarCore) {
        b.hub_heard(&hub.lan_device_id(), "127.0.0.1", Some(self.port));
        until("linked", || {
            hub.hub_setup().links == 1 && b.hub_setup().links == 1
        })
        .await;
    }
}

async fn carry(
    mut from: tokio::net::tcp::OwnedReadHalf,
    mut to: tokio::net::tcp::OwnedWriteHalf,
    quiet: &AtomicBool,
) {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let mut buf = vec![0; 65_536];
    while let Ok(n @ 1..) = from.read(&mut buf).await {
        if !quiet.load(SeqCst) && to.write_all(&buf[..n]).await.is_err() {
            break;
        }
    }
}

/// Until `is` so, with no time passing for the devices.
async fn until(what: &str, is: impl Fn() -> bool) {
    for _ in 0..1_000 {
        if is() {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
    panic!("never: {what}");
}

/// The next person signs in at this till.
fn signs_in(core: &MadarCore, person: &str) {
    let mut session = core.session.write().unwrap();
    let Some(s) = session.as_mut() else {
        panic!("somebody is signed in");
    };
    s.snapshot.user_id = person.into();
}

fn block(core: &MadarCore, person: &str) {
    let mut people = core.hub_people();
    people.version += 10;
    let who = people.people.get_mut(&PersonId::new(person)).unwrap();
    who.may.insert(Act::Refund);
    who.blocked = true;
    core.hub_running().unwrap().with(|r| r.set_people(people));
}

fn refunded(core: &MadarCore, sale: &str) -> i64 {
    let hub = core.hub_running().unwrap();
    hub.with(|r| r.node().state().kitchen.sales[&madar_hub::SaleId::new(sale)].refunded())
}

/// What becomes of the person between the two copies of the ask.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Gone {
    SignedOut,
    Blocked,
}

/// A till asks for a refund. `heard`: the main device writes its yes down and the
/// answer gets lost; else the ask itself is lost. The person is gone before the
/// second copy, which hears that. Answers the shop `(main device, till)`.
async fn gone_before_the_second_copy(
    stub: &Stub,
    sale: &str,
    gone: Gone,
    heard: bool,
) -> (Vec<Arc<MadarCore>>, Cable) {
    let mut shop = unlinked_shop(stub, 2).await;
    // Whoever is alone for so long is the main device.
    pass(&[&shop[0]], 25).await;
    assert!(shop[0].hub_status().here);
    let (hub, b) = (shop.remove(0), shop.remove(0));
    let cable = Cable::to(hub.hub_link_port().unwrap()).await;
    cable.link(&hub, &b).await;
    pass(&[&hub, &b], 3).await;
    assert!(hub.hub_status().here && !b.hub_status().here);
    open_till(&b).await;
    for core in [&hub, &b] {
        may(core, TELLER, &[Act::Refund]);
    }
    counter_sale(&hub, sale);
    until("the sale on both", || {
        let r = b.hub_running().unwrap();
        r.with(|r| !r.node().state().kitchen.sales.is_empty())
    })
    .await;

    let way = if heard {
        &cable.quiet.0
    } else {
        &cable.quiet.1
    };
    way.store(true, SeqCst);
    let asking = {
        let (b, sale) = (b.clone(), sale.to_string());
        tokio::spawn(async move {
            b.refund_order(sale, 1_000, "cash".into(), "customer_request".into(), None)
                .await
        })
    };
    if heard {
        until("the yes", || {
            assert!(!asking.is_finished(), "answered already");
            refunded(&hub, sale) == 1_000
        })
        .await;
    } else {
        // It is on its way, and nothing comes of it.
        until("the ask", || {
            assert!(!asking.is_finished(), "answered already");
            let kept = b.store.with_conn(|c| {
                Ok(c.query_row(
                    "SELECT count(*) FROM hub_intent WHERE v LIKE '%refund%'",
                    [],
                    |r| r.get::<_, i64>(0),
                )?)
            });
            kept.unwrap() == 1
        })
        .await;
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    }
    let who = b.session.read().unwrap().clone();
    match gone {
        Gone::SignedOut => sign_out(&b),
        Gone::Blocked => block(&hub, TELLER),
    }
    cable.plugged_in_again(&hub, &b).await;
    // The till asks again by itself after a second and a half, and waits for
    // three: no more passes, however slow the machine.
    pass(&[&hub, &b], 2).await;
    until("the answer", || asking.is_finished()).await;
    let said = asking.await.unwrap();
    match gone {
        Gone::SignedOut => assert!(
            matches!(said, Err(CoreError::Unauthenticated { .. })),
            "{said:?}"
        ),
        Gone::Blocked => assert_eq!(refusal(said).0, "HUB_PERSON", "the real no"),
    }
    assert!(queued(&b, "refund_order").is_empty());
    pass(&[&hub, &b], 3).await;
    *b.session.write().unwrap() = who;
    (vec![hub, b], cable)
}

/// The main device said yes to a refund, its answer got lost, and the person was
/// signed out or blocked before the till asked again. The next person at that
/// till is asked whether the guest got the money, and it is booked once, or not.
#[tokio::test(flavor = "multi_thread")]
async fn the_next_person_is_asked_about_a_refund_whose_asker_is_gone() {
    for gone in [Gone::SignedOut, Gone::Blocked] {
        for gave in [true, false] {
            let stub = server(Arc::default()).await;
            let sale = "00000000-0000-0000-0000-0000000000e7";
            let (shop, _cable) = gone_before_the_second_copy(&stub, sale, gone, true).await;
            let (hub, b) = (&*shop[0], &*shop[1]);
            signs_in(b, MANAGER);
            let asks = b.hub_unfinished();
            assert_eq!(asks.len(), 1, "{gone:?}: nobody is asked");
            assert_eq!((asks[0].amount_minor, &*asks[0].order_id), (1_000, sale));
            assert!(queued(b, "refund_order").is_empty(), "never by itself");
            for _ in 0..2 {
                b.hub_finish(asks[0].key.clone(), gave).unwrap();
            }
            assert!(b.hub_unfinished().is_empty());
            pass(&[hub, b], 3).await;
            assert_eq!(queued(b, "refund_order").len(), usize::from(gave));
            for core in [hub, b] {
                assert_eq!(refunded(core, sale), if gave { 1_000 } else { 0 });
                // Never given: the log names whoever said so.
                let said_by: Vec<String> = core.hub_running().unwrap().with(|r| {
                    let ops = r.node().ledger().ops();
                    ops.filter_map(|op| match &op.body {
                        OpBody::NotDone { by, .. } => Some(by.to_string()),
                        _ => None,
                    })
                    .collect()
                });
                let named = if gave { vec![] } else { vec![MANAGER] };
                assert_eq!(said_by, named);
            }
            // Given: it is the refund of the person who asked for it.
            let rows = b.store.queued_after(0, 1_000).unwrap();
            let by = rows.iter().filter(|r| r.op_type == "refund_order");
            assert!(by.clone().all(|r| r.user_id.as_deref() == Some(TELLER)));
        }
    }
}

/// The ask itself was lost, and its person is blocked: the shop never allowed
/// it, so nobody is asked, and "yes, the guest got it" books nothing. Nor does it
/// where the hub is switched off meanwhile.
#[tokio::test(flavor = "multi_thread")]
async fn a_blocked_person_books_nothing_by_a_question_nobody_asked() {
    let stub = server(Arc::default()).await;
    let sale = "00000000-0000-0000-0000-0000000000e8";
    let (shop, _cable) = gone_before_the_second_copy(&stub, sale, Gone::Blocked, false).await;
    let (hub, b) = (&*shop[0], &*shop[1]);
    assert!(
        b.hub_unfinished().is_empty(),
        "the shop's log has no refund"
    );
    let kept: Vec<String> = b
        .store
        .with_conn(|c| {
            let mut st = c.prepare("SELECT k FROM hub_intent")?;
            let keys = st.query_map([], |r| r.get(0))?.collect::<Result<_, _>>()?;
            Ok(keys)
        })
        .unwrap();
    for key in &kept {
        b.hub_finish(key.clone(), true).unwrap();
    }
    let again = b.refund_order(
        sale.into(),
        1_000,
        "cash".into(),
        "customer_request".into(),
        None,
    );
    let pump = async {
        loop {
            pass(&[hub, b], 1).await;
        }
    };
    let again = tokio::select! { said = again => said, () = pump => unreachable!() };
    assert_eq!(refusal(again).0, "HUB_PERSON");
    assert!(queued(b, "refund_order").is_empty());
    for core in [hub, b] {
        assert_eq!(refunded(core, sale), 0);
    }

    // Nor is anybody asked once the hub is switched off.
    let key = |core: &MadarCore| core.hub_own().unwrap().key().unwrap().public();
    let keys = [(hub, Some(key(hub))), (b, Some(key(b)))];
    bundle(b, Some(list_of(3, false, &keys, Standing::Fixed))).await;
    assert!(b.hub_running().is_none());
    assert!(b.hub_unfinished().is_empty());
    assert!(queued(b, "refund_order").is_empty());
}
