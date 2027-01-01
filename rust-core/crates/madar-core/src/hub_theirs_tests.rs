//! A void another till was allowed and never confirmed, and the guest says who
//! has the money: with a yes that till's own void is booked, once, out of its
//! own drawer; with a no it is this till's.

use std::collections::BTreeSet;
use std::sync::Arc;

use madar_hub::cloud::{act_name, HubAct};
use madar_hub::{Act, OpBody};
use serde_json::{json, Value};

use crate::error::CoreError;
use crate::giveback_tests::{leg, pick, queued, two_at, void, CAKE, LATTE, SALE};
use crate::hub_ask_tests::{full, mona_asks};
use crate::hub_run_tests::{link, pass, refusal};
use crate::hub_send_tests::{of, send, shop_server, Refuses};
use crate::orders::RefundLinePick;
use crate::testkit::Stub;
use crate::MadarCore;

struct Shop {
    stub: Stub,
    /// The till that got the yes and died with it, and its drawer.
    gone: Arc<MadarCore>,
    drawer: String,
    /// The till the guest stands at, the main device, and its drawer.
    here: Arc<MadarCore>,
    own: String,
}

fn drawer_of(c: &MadarCore) -> String {
    crate::till::current(&c.store).unwrap().unwrap().id
}

/// One till was allowed to void `lines` of the sale (all of it: `None`) for
/// `money` and died with the yes, over two minutes ago. `known`: its drawer is
/// in the shop's log.
async fn gone(lines: Option<Vec<RefundLinePick>>, money: i64, known: bool) -> Shop {
    gone_after(lines, money, known, false).await
}

/// `thrown`: that till had voided the sale before, the server kept it for the
/// owner, and its person threw it away.
async fn gone_after(
    lines: Option<Vec<RefundLinePick>>,
    money: i64,
    known: bool,
    thrown: bool,
) -> Shop {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let shop = two_at(&stub, &[Act::OpenTill, Act::VoidSale]).await;
    let main = usize::from(shop[1].hub_status().here);
    let (here, gone) = (shop[main].clone(), shop[1 - main].clone());
    let (own, drawer) = (drawer_of(&here), drawer_of(&gone));
    if known {
        let person = crate::testkit::TELLER;
        let row = madar_hub_run::desk::Queued {
            key: drawer.clone(),
            again: 0,
            person: person.into(),
            session: None,
            at_ms: gone.corrected_now_ms(),
            envelope: json!({ "op": "open_till", "teller_id": person,
                "branch_id": crate::testkit::BRANCH,
                "request": { "id": drawer, "opening_cash": 50_000 } }),
            facts: Default::default(),
        };
        let act = madar_hub::AskAct::OpenTill {
            till: crate::hub_run::till_key(&drawer),
        };
        mona_asks(&here, &gone, act).await;
        let hub = gone.hub_running().unwrap();
        hub.with(|r| r.follow(row)).unwrap();
        pass(&[&here, &gone], 2).await;
    }
    if thrown {
        let kept = (404, "KEPT_FOR_REVIEW");
        refuses.lock().unwrap().extend([("void_order", kept)]);
        let ways = vec![leg("Cash", money)];
        void(&gone, &gone.new_act(), None, ways).await.unwrap();
        send(&[&here, &gone], 8).await;
        let mut rows = gone.store.list_active().unwrap().into_iter();
        let row = rows.rfind(|r| r.status == "dead").expect("kept");
        let by = Some(crate::trust_tests::approval("approvals.review"));
        assert!(gone.discard_outbox_item(row.id, by).unwrap());
        refuses.lock().unwrap().clear();
        pass(&[&here, &gone], 3).await;
    }
    full(&gone, true);
    let ways = vec![leg("Cash", money)];
    assert!(void(&gone, &gone.new_act(), lines, ways).await.is_err());
    pass(&[&here, &gone], 2).await;
    gone.hub_links_stop();
    gone.hub_run_drop();
    send(&[&here], 125).await;
    Shop {
        stub,
        gone,
        drawer,
        here,
        own,
    }
}

impl Shop {
    async fn press(&self, lines: Option<Vec<RefundLinePick>>, money: i64) -> Result<(), CoreError> {
        let ways = vec![leg("Cash", money)];
        void(&self.here, &self.here.new_act(), lines, ways).await
    }

    /// The first press, the question, and its answer.
    async fn answered(
        &self,
        lines: Option<Vec<RefundLinePick>>,
        money: i64,
        yes: bool,
    ) -> Result<(), CoreError> {
        let asked = refusal(self.press(lines.clone(), money).await).0;
        assert_eq!(asked, "HUB_VOID_UNCONFIRMED");
        self.here.hub_void_anyway(SALE.into(), yes);
        self.press(lines, money).await
    }

    async fn cash(&self) -> i64 {
        let report = self.here.till_report().await.unwrap();
        report.expected_cash_minor
    }

    /// The till that died is back, and whoever stands there says that the money
    /// went.
    async fn comes_back(&self) {
        let (here, gone) = (&*self.here, &*self.gone);
        full(gone, false);
        gone.hub_run_sync();
        link(&[here, gone]).await;
        pass(&[here, gone], 25).await;
        let asked = gone.hub_unfinished();
        assert_eq!(asked.len(), 1);
        for q in asked {
            gone.hub_finish(q.key, true).unwrap();
        }
        send(&[here, gone], 8).await;
    }

    /// The ids of the sale's voids the shop's log has.
    fn voids(&self) -> Vec<String> {
        let hub = self.here.hub_running().unwrap();
        hub.with(|r| {
            let voids = r.node().ledger().ops().filter_map(|op| match &op.body {
                OpBody::SaleVoided { void, .. } => Some((op.stamp.seq, void.to_string())),
                _ => None,
            });
            let mut all: Vec<_> = voids.collect();
            all.sort();
            all.into_iter().map(|(_, void)| void).collect()
        })
    }

    /// The acts the server hears, by the device whose word each is.
    fn acts(&self, of: &str) -> [String; 2] {
        [&self.here, &self.gone].map(|c| act_name(of, &c.lan_device_id().into()).to_string())
    }

    /// The name of the void by line the shop's log has.
    fn lines_act(&self) -> String {
        let hub = self.here.hub_running().unwrap();
        hub.with(|r| {
            let mut all = r.node().ledger().ops().filter_map(|op| match &op.body {
                OpBody::SaleRefunded { refund, .. } => Some(refund.to_string()),
                _ => None,
            });
            all.next().unwrap()
        })
    }
}

fn past(sent: &Value) -> &str {
    sent["past_hub"]["reason"].as_str().unwrap()
}

/// All of it was voided there: that void is booked, by its own id, out of its
/// own drawer. When the till comes back it says the same void, which the server
/// books once. Its drawer is not known: none is named, and the owner is told
/// what that means.
#[tokio::test(flavor = "multi_thread")]
async fn a_whole_void_the_guest_was_paid_for_is_the_other_tills() {
    for (known, late) in [(true, true), (true, false), (false, true)] {
        let s = gone(None, 10_500, known).await;
        let before = s.cash().await;
        s.answered(None, 10_500, true).await.unwrap();
        let theirs = s.voids().pop().unwrap();
        let sent = crate::hub_run_tests::queued(&s.here, "void_order");
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0]["void_id"], json!(theirs));
        assert_eq!(sent[0]["request"]["amount"], 10_000);
        let drawer = known.then_some(&s.drawer);
        assert_eq!(sent[0]["till_id"], json!(drawer), "{known}");
        let words = past(&sent[0]);
        assert!(words.contains("said they had the money back"), "{words}");
        let unknown = words.contains("Nobody could confirm which drawer");
        assert_eq!(unknown, !known, "{words}");
        assert_eq!(words.contains("the drawer of"), known, "{words}");
        if known {
            // The sale's cash leaves with it, and is in this drawer still.
            assert_eq!(s.cash().await, before, "nothing left this drawer");
        }
        send(&[&s.here], 4).await;
        if late {
            s.comes_back().await;
            assert!(queued(&s.gone, "void_order").is_empty(), "it is done");
        }
        let booked = of(&s.stub, "void_order");
        let acts: BTreeSet<_> = booked.iter().map(|x| x.act.clone()).collect();
        let said = if late { 2 } else { 1 };
        let own = s.acts(&theirs).into_iter().take(said);
        assert_eq!(acts, own.collect(), "known {known}, late {late}");
        let one = |x: &HubAct| x.envelope["void_id"] == json!(theirs);
        assert!(booked.iter().all(one), "one void: {theirs}");
        assert!(s.press(None, 10_500).await.is_err(), "it is voided");
    }
}

/// That till had thrown a void of the same sale away before: this one is
/// another, sent and booked, and not taken for the old one.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_after_one_that_was_thrown_away_is_booked() {
    for late in [true, false] {
        let s = gone_after(None, 10_500, true, true).await;
        let before = s.cash().await;
        s.answered(None, 10_500, true).await.unwrap();
        assert_eq!(s.cash().await, before, "nothing left this drawer");
        send(&[&s.here], 8).await;
        let rows = s.here.store.list_active().unwrap();
        assert!(rows.is_empty(), "late {late}: {rows:?}");
        if late {
            s.comes_back().await;
        }
        let sent = of(&s.stub, "void_order");
        let acts: BTreeSet<_> = sent.iter().map(|x| x.act.clone()).collect();
        let [old, theirs] = <[String; 2]>::try_from(s.voids()).unwrap();
        let [here, gone] = s.acts(&theirs);
        let all = [s.acts(&old)[1].clone(), here, gone].into_iter();
        let all = all.take(if late { 3 } else { 2 }).collect();
        assert_eq!(acts, all, "late {late}");
        assert!(sent.iter().all(|x| x.again == 0));
        assert!(s.press(None, 10_500).await.is_err(), "it is voided");
    }
}

/// The same of an item: its own act, its amount, its drawer, and the owner is
/// told that the way of paying is a guess.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_of_an_item_the_guest_was_paid_for_is_the_other_tills() {
    for late in [true, false] {
        let cake = || Some(vec![pick(CAKE, 1)]);
        let s = gone(cake(), 4_000, true).await;
        let before = s.cash().await;
        s.answered(cake(), 4_000, true).await.unwrap();
        let sent = queued(&s.here, "void_lines");
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0]["request"]["id"], json!(s.lines_act()));
        assert_eq!(sent[0]["request"]["till_id"], json!(s.drawer));
        assert_eq!(sent[0]["request"]["legs"][0]["amount"], 4_000);
        let words = past(&sent[0]);
        assert!(words.contains("said they had the money back"), "{words}");
        assert!(
            words.contains("Nobody could confirm how it was given back"),
            "{words}"
        );
        assert_eq!(s.cash().await, before, "nothing left this drawer");
        send(&[&s.here], 4).await;
        if late {
            s.comes_back().await;
            assert!(queued(&s.gone, "void_lines").is_empty(), "it is done");
        }
        // Each till says it, and it is one void.
        let said = of(&s.stub, "void_lines");
        assert_eq!(said.len(), if late { 2 } else { 1 });
        let one = |x: &HubAct| x.envelope["request"]["id"] == json!(s.lines_act());
        assert!(said.iter().all(one), "late {late}");
    }
}

/// This till's person asked for more than the other one gave: that much is
/// booked for it, they hear so, and what is left goes back from here like any
/// other void.
#[tokio::test(flavor = "multi_thread")]
async fn what_is_left_beyond_it_goes_back_from_here() {
    let one = || vec![pick(LATTE, 1)];
    let two = || vec![pick(LATTE, 2)];
    let with_cake = |mut lines: Vec<RefundLinePick>| {
        lines.push(pick(CAKE, 1));
        lines
    };
    for (more, money, rest, left) in [
        (with_cake(two()), 10_000, with_cake(one()), 7_000),
        (two(), 6_000, one(), 3_000),
    ] {
        let (more, rest) = (Some(more), Some(rest));
        let s = gone(Some(one()), 3_000, true).await;
        let before = s.cash().await;
        // All of it at once: a part went already, which is said.
        let all = refusal(s.press(None, 10_500).await).0;
        assert_eq!(all, "HUB_REFUND_TOO_BIG");
        let told = s.answered(more, money, true).await;
        let Err(CoreError::Validation { detail, .. }) = told else {
            panic!("{told:?}");
        };
        assert!(detail.contains("void what is left"), "{detail}");
        assert_eq!(queued(&s.here, "void_lines").len(), 1);
        assert_eq!(s.cash().await, before);
        let due = s.here.void_due(SALE.into(), rest.clone()).await.unwrap();
        assert_eq!(due.handed_minor, left);
        s.press(rest, left).await.unwrap();
        let sent = queued(&s.here, "void_lines");
        assert_eq!(sent.len(), 2);
        assert_eq!(sent[1]["request"]["till_id"], json!(s.own));
        assert!(sent[1].get("past_hub").is_none_or(Value::is_null));
        assert_eq!(s.cash().await, before - left);
    }
}

/// "No, they did not get it": this till's own void, from its own drawer.
#[tokio::test(flavor = "multi_thread")]
async fn with_a_no_the_void_is_this_tills() {
    let s = gone(None, 10_500, true).await;
    s.answered(None, 10_500, false).await.unwrap();
    let sent = crate::hub_run_tests::queued(&s.here, "void_order");
    let mine = s.voids().pop().unwrap();
    assert_eq!(s.voids().len(), 2, "theirs, and this one");
    assert_eq!(sent[0]["void_id"], json!(mine));
    assert_eq!(sent[0]["till_id"], json!(s.own));
    assert!(past(&sent[0]).contains("did not get the money back"));
    send(&[&s.here], 4).await;
    s.comes_back().await;
    assert_eq!(of(&s.stub, "void_order").len(), 2, "both are booked");

    let cake = || Some(vec![pick(CAKE, 1)]);
    let s = gone(cake(), 4_000, true).await;
    // Read before there is a second one in the log.
    let theirs = s.lines_act();
    s.answered(cake(), 4_000, false).await.unwrap();
    let sent = queued(&s.here, "void_lines");
    assert_ne!(sent[0]["request"]["id"], json!(theirs));
    assert_eq!(sent[0]["request"]["till_id"], json!(s.own));
    assert!(past(&sent[0]).contains("did not get the money back"));
}
