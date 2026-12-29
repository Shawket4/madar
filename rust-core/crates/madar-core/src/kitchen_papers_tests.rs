//! Kitchen paper: printed by the device that sent it and by no other, offered
//! when it did not come out, called off when its dish is.

use super::*;
use crate::{receipt, testkit};
use std::sync::Arc;

const EPSON: PrinterBrand = PrinterBrand::Epson;
const GRILL: &str = "10.0.0.50";

fn uid(label: &str) -> String {
    uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, label.as_bytes()).to_string()
}

fn station(id: &str, name: &str, default: bool, printer: Option<&str>) -> serde_json::Value {
    serde_json::json!({ "id": uid(id), "org_id": testkit::ORG, "branch_id": testkit::BRANCH, "name": name,
        "is_default": default, "is_active": true, "sort_order": 0, "printer_ip": printer, "name_translations": {},
        "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z" })
}

/// A device in a branch whose kitchen works by `mode`: burgers print on the
/// grill's printer, everything else on the till's.
async fn device(mode: &str) -> Arc<MadarCore> {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    kitchen(&core, mode);
    core
}

fn kitchen(core: &MadarCore, mode: &str) {
    let row = serde_json::json!({ "id": testkit::BRANCH, "kitchen_routing_effective": mode,
        "kitchen_stations": [station("grill", "Grill", false, Some(GRILL)), station("bar", "Bar", true, None)],
        "kitchen_chit_print": kds::CHIT_AUTO,
        "kitchen_routes": { "items": [{ "menu_item_id": uid("burger"), "station_id": uid("grill") }], "categories": [] } });
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('branch_settings',?1,?1,1,?2)",
                rusqlite::params![testkit::BRANCH, row.to_string()],
            )?;
            Ok(())
        })
        .unwrap();
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: vec!["tickets.void".into()],
            ..Default::default()
        });
    }
}

async fn send(core: &MadarCore, dishes: &[&str]) -> String {
    for d in dishes {
        core.cart_add(None, uid(d), (*d).to_string(), 5_000)
            .unwrap();
    }
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id
}

/// Where each paper to print now goes, with its mark.
fn now(core: &MadarCore, printer: bool) -> Vec<(String, Option<String>, Option<String>)> {
    said(&core.kitchen_papers_to_print(42, EPSON, printer))
}

fn said(papers: &[KitchenPaperView]) -> Vec<(String, Option<String>, Option<String>)> {
    papers
        .iter()
        .map(|p| {
            (
                p.chit
                    .chit
                    .items
                    .iter()
                    .map(|i| i.item.as_str())
                    .collect::<Vec<_>>()
                    .join("+"),
                p.chit.target.host.clone(),
                p.chit.chit.mark.clone(),
            )
        })
        .collect()
}

/// Make every paper as old as if it had been sent `ms` ago.
fn age(core: &MadarCore, ms: i64) {
    for mut p in read(&core.store) {
        p.made -= ms;
        p.tried = (p.tried - ms).max(0);
        put(&core.store, K_PAPER, &p.id, &p);
    }
}

fn due(core: &MadarCore, printer: bool) -> Vec<KitchenPapersDueView> {
    core.kitchen_papers_due(printer).papers
}

/// What `from` said on the shop's network, heard by `to`; last said first when
/// `backwards`.
fn over_the_network(from: &MadarCore, to: &MadarCore, backwards: bool) {
    let mut events: Vec<(String, String)> = from
        .store
        .with_conn(|c| {
            let mut st = c.prepare(
                "SELECT event_type, data FROM lan_log WHERE event_type LIKE 'paper.%' ORDER BY rowid",
            )?;
            let rows = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            Ok(rows.collect::<Result<Vec<_>, _>>()?)
        })
        .unwrap();
    if backwards {
        events.reverse();
    }
    for (e, d) in events {
        assert!(hear(&to.store, &e, &d, to.corrected_now_ms()));
    }
}

fn some(s: &str) -> Option<String> {
    Some(s.to_string())
}

#[tokio::test]
async fn a_round_is_printed_by_the_device_that_sent_it_and_by_no_other() {
    let (waiter, till) = (device("till").await, device("till").await);
    send(&waiter, &["burger", "cola"]).await;
    over_the_network(&waiter, &till, false);
    assert_eq!(
        now(&till, true),
        [],
        "the till never prints another's round"
    );
    assert_eq!(
        now(&waiter, true),
        [
            ("burger".into(), some(GRILL), None),
            ("cola".into(), None, None)
        ]
    );
    assert_eq!(now(&waiter, true), [], "asked twice, printed once");
}

#[tokio::test]
async fn a_round_that_did_not_print_is_offered_after_twenty_seconds_and_not_before() {
    let core = device("till").await;
    send(&core, &["burger", "cola"]).await;
    let papers = core.kitchen_papers_to_print(42, EPSON, true);
    core.kitchen_paper_printed(papers[0].id.clone());
    age(&core, WAIT_MS - 1_000);
    assert_eq!(due(&core, true), []);
    let next = core.kitchen_papers_due(true).next_ms.unwrap();
    assert!((1..=1_000).contains(&next), "look again in {next} ms");
    age(&core, 1_000);
    let offered = due(&core, true);
    assert_eq!(offered.len(), 1);
    assert_eq!(offered[0].count, 1, "the grill's came out");
    assert_eq!(now(&core, true), [], "and nothing prints by itself again");

    let again = core.kitchen_papers_print_here(offered[0].act.clone(), 42, EPSON, true);
    assert_eq!(again.len(), 1);
    let mark = again[0].chit.chit.mark.clone().unwrap();
    assert!(mark.starts_with("REPRINT "), "{mark}");
    assert_eq!(due(&core, true), [], "being printed: no question now");
    core.kitchen_paper_printed(again[0].id.clone());
    age(&core, WAIT_MS);
    assert_eq!(due(&core, true), []);
    assert!(core
        .kitchen_papers_print_here(offered[0].act.clone(), 42, EPSON, true)
        .is_empty());
}

/// A round that was long on its way says on paper when it was ordered, in both
/// languages; not a fresh one, and nowhere without a hub.
#[tokio::test(flavor = "multi_thread")]
async fn an_old_paper_says_when_it_was_ordered_where_there_is_a_hub() {
    let stub = crate::branch_hub_tests::server(Arc::default()).await;
    let hub = crate::hub_run_tests::shop(&stub, 1).await.remove(0);
    kitchen(&hub, "till");
    let alone = device("till").await;
    let mark = |core: &MadarCore, minutes: i64| {
        age(core, minutes * 60_000);
        let act = due(core, true)[0].act.clone();
        let papers = core.kitchen_papers_print_here(act, 42, EPSON, true);
        core.kitchen_paper_printed(papers[0].id.clone());
        papers[0].chit.chit.mark.clone().unwrap()
    };
    send(&hub, &["cola"]).await;
    assert!(!mark(&hub, 14).contains("Ordered at"));
    send(&hub, &["cola"]).await;
    let old = mark(&hub, 16);
    assert!(old.contains(" · Ordered at "), "{old}");
    hub.set_locale("ar".into());
    send(&hub, &["cola"]).await;
    let old = mark(&hub, 16);
    assert!(old.contains(" · اتطلب الساعة "), "{old}");
    send(&alone, &["cola"]).await;
    assert!(!mark(&alone, 16).contains("Ordered at"));
    assert_eq!(alone.kitchen_ordered_at("2026-01-01T12:00:00Z"), None);
}

/// The app closed between saving the round and printing it: opened again, it
/// offers the paper. Nobody knows of a print, so it does not say REPRINT; it may
/// still be a copy.
#[tokio::test]
async fn an_app_opened_again_offers_what_it_never_printed() {
    let core = device("till").await;
    send(&core, &["cola"]).await;
    age(&core, 5 * 60_000);
    assert_eq!(now(&core, true), []);
    let offered = due(&core, true);
    let here = core.kitchen_papers_print_here(offered[0].act.clone(), 42, EPSON, true);
    assert_eq!(here[0].chit.chit.items[0].item, "cola");
    let mark = here[0].chit.chit.mark.clone().unwrap();
    assert!(mark.starts_with("MAY BE A COPY "), "{mark}");
}

/// Two people press Print here on two tills in the same second, neither having
/// heard of the other: both papers say so, whichever the cook picks up first.
#[tokio::test]
async fn two_tills_printing_at_once_are_never_two_plain_papers() {
    let (waiter, one, two) = (
        device("till").await,
        device("till").await,
        device("till").await,
    );
    send(&waiter, &["cola"]).await;
    for till in [&one, &two] {
        over_the_network(&waiter, till, false);
        age(till, WAIT_MS);
    }
    let act = due(&one, true)[0].act.clone();
    assert_eq!(due(&two, true)[0].act, act);
    for till in [&one, &two] {
        let p = till.kitchen_papers_print_here(act.clone(), 42, EPSON, true);
        assert_eq!(p.len(), 1);
        let mark = p[0].chit.chit.mark.clone().unwrap();
        assert!(mark.starts_with("MAY BE A COPY "), "{mark}");
        till.kitchen_paper_printed(p[0].id.clone());
    }
    // And the first to be heard of ends the offer on the other.
    let third = device("till").await;
    over_the_network(&waiter, &third, false);
    age(&third, WAIT_MS);
    assert_eq!(due(&third, true).len(), 1);
    over_the_network(&one, &third, false);
    assert_eq!(due(&third, true), []);
}

/// The app asks twice in the same moment, from two threads: one paper.
#[tokio::test]
async fn asked_twice_at_the_same_moment_prints_once() {
    let core = device("till").await;
    send(&core, &["cola"]).await;
    let n: usize = std::thread::scope(|s| {
        let asked: Vec<_> = (0..8)
            .map(|_| s.spawn(|| core.kitchen_papers_to_print(42, EPSON, true).len()))
            .collect();
        asked.into_iter().map(|t| t.join().unwrap()).sum()
    });
    assert_eq!(n, 1);
}

/// This device's clock was put back three hours after the round: it is offered
/// now, not three hours from now.
#[tokio::test]
async fn a_clock_put_back_does_not_hide_a_paper() {
    let core = device("till").await;
    send(&core, &["cola"]).await;
    age(&core, -3 * 3_600_000);
    assert_eq!(now(&core, true), []);
    assert_eq!(due(&core, true).len(), 1);
}

#[tokio::test]
async fn a_round_whose_device_died_before_printing_is_offered_on_every_till() {
    let (waiter, till, phone) = (
        device("till").await,
        device("till").await,
        device("till").await,
    );
    send(&waiter, &["burger", "cola"]).await;
    over_the_network(&waiter, &till, false);
    over_the_network(&waiter, &phone, true);
    age(&till, WAIT_MS);
    age(&phone, WAIT_MS);
    assert_eq!(due(&till, true)[0].count, 2);
    assert_eq!(
        due(&phone, false)[0].count,
        1,
        "no printer: the grill's only"
    );
    let act = due(&till, true)[0].act.clone();
    for p in till.kitchen_papers_print_here(act, 42, EPSON, true) {
        assert_eq!(p.chit.target.host, None, "here is here");
        till.kitchen_paper_printed(p.id);
    }
    // The phone hears it, in whatever order the words come.
    over_the_network(&till, &phone, true);
    assert_eq!(due(&phone, false), []);
}

/// An allergy is on every dish's paper, whoever prints it, though sending the
/// round emptied the cart the notes were written on.
#[tokio::test]
async fn every_paper_of_a_round_carries_the_orders_notes() {
    let (waiter, till) = (device("till").await, device("till").await);
    waiter.cart_set_note(None, some("Allergy: nuts")).unwrap();
    waiter
        .cart_set_kitchen_note(None, some("Together"))
        .unwrap();
    send(&waiter, &["burger", "cola"]).await;
    assert_eq!(waiter.cart_note(None).unwrap(), None, "the cart is empty");
    over_the_network(&waiter, &till, false);
    age(&till, WAIT_MS);
    let act = due(&till, true)[0].act.clone();
    for papers in [
        waiter.kitchen_papers_to_print(42, EPSON, true),
        till.kitchen_papers_print_here(act, 42, EPSON, true),
    ] {
        assert_eq!(papers.len(), 2);
        for p in papers {
            assert_eq!(p.chit.chit.top_notes, ["Allergy: nuts", "Together"]);
        }
    }
}

/// The note the caller passes in wins over the cart's, as it does on the bill,
/// and an added round's papers carry its own.
#[tokio::test]
async fn a_note_passed_in_and_an_added_rounds_note_are_on_its_papers() {
    let core = device("till").await;
    let notes = |core: &MadarCore| -> Vec<Vec<String>> {
        core.kitchen_papers_to_print(42, EPSON, true)
            .into_iter()
            .map(|p| p.chit.chit.top_notes)
            .collect()
    };
    core.cart_set_note(None, some("old")).unwrap();
    core.cart_add(None, uid("cola"), "cola".into(), 5_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, some("Allergy: milk"), None, None, None)
        .await
        .unwrap()
        .ticket_id;
    assert_eq!(notes(&core), [["Allergy: milk"]]);

    for d in ["burger", "cola"] {
        core.cart_add(None, uid(d), d.into(), 5_000).unwrap();
    }
    core.cart_set_note(None, some("Allergy: nuts")).unwrap();
    core.add_ticket_round(None, bill).await.unwrap();
    assert_eq!(notes(&core), [["Allergy: nuts"], ["Allergy: nuts"]]);
}

/// "Printed" may arrive before the paper it is about.
#[tokio::test]
async fn news_of_a_paper_waits_for_the_paper() {
    let (waiter, till) = (device("till").await, device("till").await);
    send(&waiter, &["cola"]).await;
    let id = waiter.kitchen_papers_to_print(42, EPSON, true)[0]
        .id
        .clone();
    waiter.kitchen_paper_printed(id);
    over_the_network(&waiter, &till, true);
    age(&till, WAIT_MS);
    assert_eq!(due(&till, true), []);
}

#[tokio::test]
async fn a_paper_let_go_is_asked_about_no_more() {
    let core = device("till").await;
    send(&core, &["cola"]).await;
    age(&core, WAIT_MS);
    let act = due(&core, true)[0].act.clone();
    assert!(core.kitchen_papers_let_go(act.clone()));
    assert!(!core.kitchen_papers_let_go(act), "twice changes nothing");
    assert_eq!(due(&core, true), []);
}

#[tokio::test]
async fn where_screens_take_the_work_nobody_is_asked_about_the_tills_copy() {
    for (mode, asked) in [("kds", 1), ("both", 2), ("till", 2)] {
        let core = device(mode).await;
        send(&core, &["burger", "cola"]).await;
        age(&core, WAIT_MS);
        let n: u32 = due(&core, true).iter().map(|d| d.count).sum();
        assert_eq!(n, asked, "{mode}: the grill has a printer of its own");
    }
}

/// "Screens take the work" was chosen and no screen was ever set up: a waiter's
/// phone sends a round nobody would see. The tills are asked, and a void says so.
#[tokio::test]
async fn a_kitchen_whose_screen_was_never_set_up_gets_paper() {
    for (screen, asked, called_off) in [(false, 2, 2), (true, 1, 0)] {
        let core = device("kds").await;
        let mut rows = vec![("till-1", "pos")];
        if screen {
            rows.push(("screen-1", "kds"));
            // Set up, and on.
            let later = core.corrected_now_ms() + OFFER_FOR_MS;
            put(&core.store, K_SCREEN_ON_LAN, "", &later);
        }
        for (id, kind) in rows {
            let row = serde_json::json!({ "id": uid(id), "code": "X1", "kind": kind });
            core.store
                .with_conn(|c| {
                    c.execute(
                        "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('device',?1,?2,1,?3)",
                        rusqlite::params![uid(id), testkit::BRANCH, row.to_string()],
                    )?;
                    Ok(())
                })
                .unwrap();
        }
        let bill = send(&core, &["burger", "cola"]).await;
        age(&core, WAIT_MS);
        let offered = due(&core, true);
        let n: u32 = offered.iter().map(|d| d.count).sum();
        assert_eq!(n, asked, "screen: {screen}");
        for p in core.kitchen_papers_print_here(offered[0].act.clone(), 42, EPSON, true) {
            core.kitchen_paper_printed(p.id);
        }
        core.void_ticket(bill, Some("customer_request".into()), None)
            .await
            .unwrap();
        assert_eq!(now(&core, true).len(), called_off, "screen: {screen}");
    }
}

/// The kitchen reads a screen, and it is off or out of reach. Whoever sent a
/// round it cannot have seen is told, a phone with no printer too, and "Print
/// here" is there where there is one. A screen that is on, or has asked for its
/// work since, is no news.
#[tokio::test]
async fn a_round_no_kitchen_screen_can_see_is_said_and_can_be_printed() {
    let with_a_screen = |core: &MadarCore| {
        let row = serde_json::json!({ "id": uid("screen-1"), "code": "K1", "kind": "kds" });
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('device',?1,?2,1,?3)",
                    rusqlite::params![uid("screen-1"), testkit::BRANCH, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
    };
    // Nothing is sent to a kitchen here: a screen left over is no news.
    let off = device("off").await;
    with_a_screen(&off);
    send(&off, &["cola"]).await;
    age(&off, WAIT_MS);
    assert_eq!(due(&off, true), []);

    let core = device("kds").await;
    with_a_screen(&core);
    // No internet and no screen on the shop's network.
    send(&core, &["cola"]).await;
    assert_eq!(due(&core, false), [], "a moment to get there first");
    age(&core, WAIT_MS);
    let said = due(&core, false);
    assert_eq!(said.len(), 1);
    assert!(
        said[0].words.contains("The kitchen can't see"),
        "{}",
        said[0].words
    );
    assert!(!said[0].can_print, "a phone with no printer says it");
    assert!(due(&core, true)[0].can_print);

    // Sent: the server's word on the screens decides, once it is new enough.
    let p = read(&core.store).remove(0);
    let sight = |on_lan: i64, seen: i64, asked: i64, now: i64| {
        let server = Some(ScreenSeen {
            seen: p.made + seen,
            asked: p.made + asked,
        });
        let screens = Screens {
            on_lan: p.made + on_lan,
            server,
            unsent: vec![],
        };
        screens.sight(&p, p.made + now)
    };
    let (minute, day) = (60_000, 86_400_000);
    assert_eq!(sight(-day, 900, minute, minute), Sight::Fine, "it asked");
    assert_eq!(
        sight(-day, -900, SCREEN_ASKS_MS, SCREEN_ASKS_MS),
        Sight::Fine,
        "the clocks agree to the second only"
    );
    assert_eq!(
        sight(100, -day, minute, minute),
        Sight::Fine,
        "by the network"
    );
    assert_eq!(sight(-day, -day, minute, minute), Sight::Unseen, "long off");
    assert_eq!(
        sight(-day, -minute, minute, minute),
        Sight::Early(SCREEN_ASKS_MS - minute),
        "quiet for a minute is not off"
    );
    assert_eq!(
        sight(-day, -minute, SCREEN_ASKS_MS, SCREEN_ASKS_MS),
        Sight::Unseen
    );
    assert_eq!(
        sight(-day, -day, 1_000, minute),
        Sight::Early(ASK_AGAIN_MS),
        "an old answer says nothing of this round"
    );

    core.remember_kitchen_seen(
        r#"{"server_time":"2026-12-28T18:00:10Z","kitchen_seen_at":"2026-12-28T18:00:00Z","full":false}"#,
    );
    let kept: ScreenSeen = get(&core.store, K_SCREEN_SEEN, "").unwrap();
    assert_eq!(kept.asked - kept.seen, 10_000);
}

#[tokio::test]
async fn nobody_is_asked_about_yesterdays_paper() {
    let core = device("till").await;
    send(&core, &["cola"]).await;
    age(&core, OFFER_FOR_MS);
    assert_eq!(due(&core, true), []);
}

fn print_all(core: &MadarCore) {
    for p in core.kitchen_papers_to_print(42, EPSON, true) {
        core.kitchen_paper_printed(p.id);
    }
}

#[tokio::test]
async fn a_voided_bill_prints_cancelled_for_what_is_on_paper() {
    let core = device("till").await;
    let bill = send(&core, &["burger", "cola"]).await;
    print_all(&core);
    core.void_ticket(bill.clone(), Some("customer_request".into()), None)
        .await
        .unwrap();
    assert_eq!(
        now(&core, true),
        [
            ("burger".into(), some(GRILL), some("CANCELLED")),
            ("cola".into(), None, some("CANCELLED"))
        ]
    );
    // Pressed again: the kitchen is not told twice.
    let _ = core
        .void_ticket(bill, Some("customer_request".into()), None)
        .await;
    assert_eq!(now(&core, true), []);
}

/// Nothing had printed: nothing to call off, and it never prints.
#[tokio::test]
async fn a_bill_voided_before_it_printed_prints_nothing() {
    let core = device("till").await;
    let bill = send(&core, &["cola"]).await;
    core.void_ticket(bill, Some("customer_request".into()), None)
        .await
        .unwrap();
    assert_eq!(now(&core, true), []);
    age(&core, WAIT_MS);
    assert_eq!(due(&core, true), []);
}

#[tokio::test]
async fn a_kitchen_with_screens_gets_no_cancelled_slip() {
    for mode in ["kds", "both", "off"] {
        let core = device(mode).await;
        let bill = send(&core, &["burger"]).await;
        print_all(&core);
        core.void_ticket(bill, Some("customer_request".into()), None)
            .await
            .unwrap();
        assert_eq!(now(&core, true), [], "{mode}");
    }
}

fn bill_line(id: &str, name: &str, round: i32, voided: bool) -> tickets::TicketLineView {
    tickets::TicketLineView {
        id: id.into(),
        menu_item_id: Some(uid(name)),
        name: name.into(),
        qty: 1,
        size_label: None,
        modifiers: vec!["No onion".into()],
        line_total_minor: 5_000,
        voided,
        round_number: round,
        round_fired_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
        is_combo: false,
        note: None,
    }
}

/// The bill as this device reads it, with server-named lines.
fn bill(core: &MadarCore, id: &str, lines: Vec<tickets::TicketLineView>) -> tickets::TicketView {
    let (_, mut b) = core.cached_ticket(id).expect("the queued bill");
    b.lines = lines;
    b
}

/// One of two equal dishes is called off: one slip, for one dish, and the
/// other one stays the kitchen's.
#[tokio::test]
async fn one_dish_called_off_is_one_slip() {
    let core = device("till").await;
    let id = send(&core, &["burger", "cola"]).await;
    print_all(&core);
    let both = vec![
        bill_line("l1", "burger", 1, false),
        bill_line("l2", "cola", 1, false),
    ];
    let b = bill(&core, &id, both);
    core.cancel_bill_papers(Some(&b), &id, Some("l2"));
    assert_eq!(now(&core, true), [("cola".into(), None, some("CANCELLED"))]);
    // The same line again, now read as taken off.
    let b = bill(
        &core,
        &id,
        vec![
            bill_line("l1", "burger", 1, false),
            bill_line("l2", "cola", 1, true),
        ],
    );
    core.cancel_bill_papers(Some(&b), &id, Some("l2"));
    assert_eq!(now(&core, true), []);
    // Then the rest of the bill: only the burger is news.
    core.cancel_bill_papers(Some(&b), &id, None);
    assert_eq!(
        now(&core, true),
        [("burger".into(), some(GRILL), some("CANCELLED"))]
    );
}

/// Another device sent the round before this one was on the network: the
/// kitchen has it on paper all the same.
#[tokio::test]
async fn a_dish_this_device_knows_no_paper_of_is_called_off_too() {
    let core = device("till").await;
    let id = send(&core, &["cola"]).await;
    print_all(&core);
    let b = bill(
        &core,
        &id,
        vec![
            bill_line("l1", "cola", 1, false),
            bill_line("l9", "burger", 2, false),
        ],
    );
    core.cancel_bill_papers(Some(&b), &id, Some("l9"));
    let papers = core.kitchen_papers_to_print(42, EPSON, true);
    assert_eq!(
        said(&papers),
        [("burger".into(), some(GRILL), some("CANCELLED"))]
    );
    assert_eq!(papers[0].chit.chit.items[0].modifiers, ["No onion"]);

    // The same bill, closed off at the end of the night: that dish was eaten.
    let mut late = bill_line("l8", "burger", 3, false);
    late.round_fired_at =
        (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::hours(3)).rfc3339();
    let b = bill(&core, &id, vec![late]);
    core.cancel_bill_papers(Some(&b), &id, Some("l8"));
    assert_eq!(now(&core, true), []);
}

#[tokio::test]
async fn a_cancelled_slip_that_did_not_print_is_offered_too() {
    let core = device("till").await;
    let id = send(&core, &["cola"]).await;
    print_all(&core);
    core.void_ticket(id, Some("customer_request".into()), None)
        .await
        .unwrap();
    age(&core, WAIT_MS);
    let offered = due(&core, true);
    assert_eq!(offered.len(), 1);
    assert!(
        offered[0].words.to_lowercase().contains("cancelled"),
        "{offered:?}"
    );
    core.set_locale("ar".into());
    let here = core.kitchen_papers_print_here(offered[0].act.clone(), 42, EPSON, true);
    let mark = here[0].chit.chit.mark.clone().unwrap();
    assert!(mark.starts_with("ملغي · قد تكون نسخة "), "{mark}");
}

fn sale(core: &MadarCore, dishes: &[&str]) -> Vec<cart::CartLineView> {
    for d in dishes {
        core.cart_add(None, uid(d), (*d).to_string(), 5_000)
            .unwrap();
    }
    core.cart_lines(None).unwrap()
}

/// A paid sale voided while it is being made; one voided hours later was eaten.
#[tokio::test]
async fn a_voided_sale_calls_off_what_the_kitchen_was_given() {
    let core = device("till").await;
    let lines = sale(&core, &["burger", "cola"]);
    let unsent = vec![lines[1].clone()];
    let keep = |id: &str| {
        core.keep_sale_papers(
            id.into(),
            some("36B-12"),
            lines.clone(),
            unsent.clone(),
            None,
            false,
            None,
            None,
            None,
        )
        .unwrap();
    };
    keep("sale-1");
    assert_eq!(
        now(&core, true),
        [("cola".into(), None, None)],
        "the burger was sent ahead"
    );
    core.cancel_sale_papers("sale-1");
    let off = core.kitchen_papers_to_print(42, EPSON, true);
    assert_eq!(off.len(), 2, "both are called off");
    for p in off {
        core.kitchen_paper_printed(p.id);
    }
    core.cancel_sale_papers("sale-1");
    assert_eq!(now(&core, true), []);
    // Rung where nothing prints, its own device says so.
    keep("sale-3");
    age(&core, WAIT_MS);
    let told = due(&core, false);
    assert_eq!((told.len(), told[0].can_print), (1, false));
    core.kitchen_papers_let_go(told[0].act.clone());

    keep("sale-2");
    print_all(&core);
    age(&core, SALE_VOID_MS);
    core.cancel_sale_papers("sale-2");
    assert_eq!(now(&core, true), []);
}

/// Two of three colas were sent ahead: the paper after the receipt asks for one,
/// and a void calls off three. A note changed since says so, and is no food.
#[tokio::test]
async fn a_sales_paper_asks_only_for_what_the_kitchen_has_not_had() {
    let core = device("till").await;
    let brand = PrinterBrand::Epson;
    let lines = sale(&core, &["cola"]);
    let key = lines[0].key.clone();
    core.cart_set_qty(None, key.clone(), 2).unwrap();
    core.cart_kitchen_chit(None, None, None, false, 42, brand, None)
        .unwrap();
    core.cart_mark_kitchen_sent(None).unwrap();
    let keep = |id: &str| {
        let (lines, left) = (
            core.cart_lines(None).unwrap(),
            core.cart_lines_unsent_to_kitchen(None).unwrap(),
        );
        core.keep_sale_papers(id.into(), None, lines, left, None, false, None, None, None)
            .unwrap();
        core.kitchen_papers_to_print(42, brand, true)
    };
    core.cart_set_qty(None, key.clone(), 3).unwrap();
    let papers = keep("sale-1");
    assert_eq!(papers.len(), 1);
    assert_eq!(papers[0].chit.chit.items[0].qty, 1);
    assert_eq!(papers[0].chit.chit.mark, None);
    core.kitchen_paper_printed(papers[0].id.clone());
    core.cancel_sale_papers("sale-1");
    let off = core.kitchen_papers_to_print(42, brand, true);
    let off = off.iter().flat_map(|p| &p.chit.chit.items).map(|i| i.qty);
    assert_eq!(off.sum::<i64>(), 3);

    core.cart_set_qty(None, key.clone(), 2).unwrap();
    core.cart_set_line_kitchen_note(None, key, some("nuts"))
        .unwrap();
    let papers = keep("sale-2");
    assert_eq!(papers.len(), 1);
    let slip = &papers[0].chit.chit;
    assert!(slip.mark.as_deref().unwrap().starts_with("NOTE CHANGED"));
    assert!(slip.items[0].note.as_deref().unwrap().contains("nuts"));
}

// ── A cart the kitchen had some of, put on a bill or sold ──────────────────

/// The whole-cart chit, its printer still at work.
fn chit(core: &MadarCore) {
    core.cart_kitchen_chit(None, None, None, false, 42, EPSON, None)
        .unwrap();
}

fn seat_table_5(core: &MadarCore) -> String {
    let table = uid("table-5");
    let tables = serde_json::json!([{ "id": table, "branch_id": testkit::BRANCH, "label": "5" }]);
    core.store
        .kv_put(crate::held::K_FLOOR_TABLES, &tables.to_string())
        .unwrap();
    table
}

fn add_dish(core: &MadarCore, name: &str) {
    core.cart_add(None, uid(name), name.into(), 5_000).unwrap();
}

/// The counter's cart goes to `table` and onto a new bill there.
async fn onto_a_bill(core: &MadarCore, table: &str) -> String {
    let onto = Some(table.to_string());
    core.hold_cart_on_table(None, "Sara".into(), None, None, onto)
        .unwrap();
    let id = core.list_drafts().unwrap().remove(0).id;
    core.restore_draft(None, id).unwrap();
    core.fire_ticket(Some(table.into()), None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id
}

/// On paper already, then put on table 5's bill: only the new dish is asked for,
/// and one slip says where the rest goes now. Voided, each dish is called off
/// once.
#[tokio::test]
async fn food_on_paper_is_not_asked_for_again_by_its_bill() {
    let core = device("till").await;
    let table = seat_table_5(&core);
    let lines = sale(&core, &["cola", "tea"]);
    core.cart_set_qty(None, lines[0].key.clone(), 2).unwrap();
    chit(&core);
    core.cart_mark_kitchen_sent(None).unwrap();
    core.cart_set_qty(None, lines[0].key.clone(), 3).unwrap();
    add_dish(&core, "cake");
    let bill = onto_a_bill(&core, &table).await;
    let papers = core.kitchen_papers_to_print(42, EPSON, true);
    let asked: Vec<(String, i64)> = papers
        .iter()
        .filter(|p| p.chit.chit.mark.is_none())
        .flat_map(|p| &p.chit.chit.items)
        .map(|i| (i.item.clone(), i.qty))
        .collect();
    assert_eq!(asked, [("cola".into(), 1), ("cake".into(), 1)]);
    let moved: Vec<_> = papers
        .iter()
        .filter(|p| p.chit.chit.mark.is_some())
        .collect();
    assert_eq!(moved.len(), 1);
    let slip = &moved[0].chit.chit;
    assert_eq!(slip.mark.as_deref(), Some("NOT NEW · NOW TABLE 5"));
    let there: Vec<(&str, i64)> = slip.items.iter().map(|i| (&*i.item, i.qty)).collect();
    assert_eq!(there, [("cola", 2), ("tea", 1)]);
    for p in papers {
        core.kitchen_paper_printed(p.id);
    }

    core.void_ticket(bill, Some("customer_request".into()), None)
        .await
        .unwrap();
    let off = core.kitchen_papers_to_print(42, EPSON, true);
    let mut off: Vec<(String, i64)> = off
        .iter()
        .inspect(|p| assert_eq!(p.chit.chit.mark.as_deref(), Some("CANCELLED")))
        .flat_map(|p| &p.chit.chit.items)
        .map(|i| (i.item.clone(), i.qty))
        .collect();
    off.sort();
    assert_eq!(
        off,
        [
            ("cake".into(), 1),
            ("cola".into(), 1),
            ("cola".into(), 2),
            ("tea".into(), 1)
        ]
    );
}

/// One line of such a bill called off: what it had before and what was added.
#[tokio::test]
async fn a_line_sent_in_two_goes_is_called_off_whole() {
    let core = device("till").await;
    let lines = sale(&core, &["cola", "tea"]);
    chit(&core);
    core.cart_mark_kitchen_sent(None).unwrap();
    core.cart_set_qty(None, lines[0].key.clone(), 3).unwrap();
    let id = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    print_all(&core);
    let mut cola = bill_line("l1", "cola", 1, false);
    cola.qty = 3;
    let b = bill(&core, &id, vec![cola, bill_line("l2", "tea", 1, false)]);
    core.cancel_bill_papers(Some(&b), &id, Some("l1"));
    let off = core.kitchen_papers_to_print(42, EPSON, true);
    let off: Vec<_> = off.iter().flat_map(|p| &p.chit.chit.items).collect();
    assert!(off.iter().all(|i| i.item == "cola"));
    assert_eq!(off.iter().map(|i| i.qty).sum::<i64>(), 3);
}

/// A section that only prints has had no paper of a cart sent to the screens:
/// the bill's round prints there, and says that a screen may have shown it.
/// Nothing on paper, so nothing "moved".
#[tokio::test]
async fn a_section_that_only_prints_gets_the_dish_the_screens_had() {
    let core = device("both").await;
    let table = seat_table_5(&core);
    sale(&core, &["burger", "cola"]);
    cart::mark_kitchen_sent(&core.store, None).unwrap();
    onto_a_bill(&core, &table).await;
    let papers = now(&core, true);
    assert_eq!(papers.len(), 1);
    assert_eq!((&*papers[0].0, &papers[0].1), ("burger", &some(GRILL)));
    let mark = papers[0].2.as_deref().unwrap();
    assert!(mark.starts_with("MAY BE A COPY "), "{mark}");
}

/// The same cart sold: the section that only prints hears of it, once.
#[tokio::test]
async fn a_section_that_only_prints_gets_a_sold_dish_the_screens_had() {
    for on_paper in [false, true] {
        let core = device("both").await;
        let lines = sale(&core, &["burger", "cola"]);
        cart::mark_kitchen_sent(&core.store, None).unwrap();
        if on_paper {
            chit(&core);
            core.cart_mark_kitchen_sent(None).unwrap();
        }
        core.note_owed_by_sale(None, "sale-1");
        cart::clear(&core.store, None).unwrap();
        core.keep_sale_papers(
            "sale-1".into(),
            None,
            lines,
            vec![],
            None,
            false,
            None,
            None,
            None,
        )
        .unwrap();
        let papers = now(&core, true);
        if on_paper {
            assert_eq!(papers, []);
            continue;
        }
        assert_eq!(papers.len(), 1);
        assert_eq!((&*papers[0].0, &papers[0].1), ("burger", &some(GRILL)));
        let mark = papers[0].2.as_deref().unwrap();
        assert!(mark.starts_with("MAY BE A COPY "), "{mark}");
    }
}

/// Put on table 5's bill while its paper, which names no table, is at the
/// printer. It comes out: one slip says where the food goes. It fails: the
/// dishes print and name the table themselves, and nothing says "not new".
#[tokio::test]
async fn a_cart_put_on_a_bill_while_its_paper_prints_names_its_table() {
    for came_out in [true, false] {
        let core = device("till").await;
        let table = seat_table_5(&core);
        sale(&core, &["cola", "tea"]);
        chit(&core);
        onto_a_bill(&core, &table).await;
        assert_eq!(now(&core, true), [], "they wait for the chit");
        if came_out {
            core.cart_mark_kitchen_sent(None).unwrap();
            let slips = now(&core, true);
            let moved = some("NOT NEW · NOW TABLE 5");
            assert_eq!(slips, [("cola+tea".into(), None, moved)]);
        } else {
            let here = core.kitchen_papers_print_here(FAILED_CHIT.into(), 42, EPSON, true);
            assert_eq!(here.len(), 2);
            for p in &here {
                let slip = &p.chit.chit;
                assert_eq!(slip.table_label.as_deref(), Some("5"));
                assert!(slip.mark.as_deref().unwrap().starts_with("REPRINT "));
            }
        }
        assert_eq!(now(&core, true), []);
    }
}

/// No printer was asked for the chit (this device has none): the dishes print at
/// their sections as food nobody has had.
#[tokio::test]
async fn a_chit_no_printer_was_asked_for_leaves_no_reprint() {
    let core = device("till").await;
    sale(&core, &["burger"]);
    chit(&core);
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    let here = core.kitchen_papers_print_here(UNSENT_CHIT.into(), 42, EPSON, false);
    assert_eq!(said(&here), [("burger".into(), some(GRILL), None)]);
}

/// Sold, or put on a bill, while its paper is at the printer. It comes out:
/// nothing prints twice. It fails: every dish of it prints, at its own printer,
/// and says REPRINT; the dish added since prints plain, once.
#[tokio::test]
async fn an_order_taken_while_its_paper_prints_is_asked_for_once() {
    for on_a_bill in [false, true] {
        for came_out in ["before the papers", "after them", "never"] {
            let case = format!("on a bill: {on_a_bill}, came out: {came_out}");
            let core = device("till").await;
            sale(&core, &["burger", "cola"]);
            chit(&core);
            add_dish(&core, "tea");
            let lines = core.cart_lines(None).unwrap();
            if on_a_bill {
                core.fire_ticket(None, None, None, None, None, None)
                    .await
                    .unwrap();
            } else {
                core.note_owed_by_sale(None, "sale-1");
                cart::clear(&core.store, None).unwrap();
            }
            if came_out == "before the papers" {
                core.cart_mark_kitchen_sent(None).unwrap();
            }
            if !on_a_bill {
                let id = "sale-1".to_string();
                core.keep_sale_papers(
                    id,
                    None,
                    lines.clone(),
                    lines,
                    None,
                    false,
                    None,
                    None,
                    None,
                )
                .unwrap();
            }
            match came_out {
                "after them" => core.cart_mark_kitchen_sent(None).unwrap(),
                "never" => {
                    let here = core.kitchen_papers_print_here(FAILED_CHIT.into(), 42, EPSON, true);
                    let got = said(&here);
                    assert_eq!(got.len(), 2, "{case}");
                    assert_eq!((&*got[0].0, &got[0].1), ("burger", &some(GRILL)), "{case}");
                    assert_eq!((&*got[1].0, &got[1].1), ("cola", &None), "{case}");
                    for (_, _, mark) in got {
                        assert!(mark.unwrap().starts_with("REPRINT "), "{case}");
                    }
                }
                _ => {}
            }
            assert_eq!(now(&core, true), [("tea".into(), None, None)], "{case}");
        }
    }
}

/// The app died with the chit at the printer: the dishes are offered, and say
/// that the kitchen may have them.
#[tokio::test]
async fn a_chit_nobody_heard_of_again_leaves_its_dishes_to_be_offered() {
    let core = device("till").await;
    sale(&core, &["cola"]);
    chit(&core);
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    age(&core, WAIT_MS);
    assert_eq!(now(&core, true), []);
    let act = due(&core, true)[0].act.clone();
    let here = said(&core.kitchen_papers_print_here(act, 42, EPSON, true));
    assert!(here[0].2.as_deref().unwrap().starts_with("REPRINT "));
}

/// A void slip is read across a pass: its word is the largest thing on it.
#[test]
fn the_mark_is_large_and_over_the_table() {
    let slip = KitchenSlip {
        table_label: some("5"),
        ticket_ref: None,
        at: "19:05".into(),
        teller: None,
        top_notes: vec![],
        items: vec![],
        service_mode: None,
        mark: some("CANCELLED"),
    };
    let json = serde_json::to_value(&slip).unwrap();
    assert_eq!(serde_json::from_value::<KitchenSlip>(json).unwrap(), slip);
    let labels = receipt::KitchenChitLabels {
        heading: "KITCHEN".into(),
        table: "Table".into(),
        note: "NOTE:".into(),
        recipe: String::new(),
        steps: String::new(),
        pickup: String::new(),
        dine_in: String::new(),
    };
    let lines = receipt::kitchen_slip_preview(&slip, &labels, 32);
    assert_eq!(lines[1].text, "CANCELLED");
    assert!(lines[1].large && lines[1].bold && lines[1].centered);
    assert_eq!(lines[2].text, "Table 5");
}
