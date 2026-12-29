//! "May I charge this bill?", through the server (phase A5c): a phone with
//! internet and no main device in reach, and nothing of it where the branch has
//! no hub. The rules' own evenings are `madar-hub-run/tests/far.rs`.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use madar_hub::cloud::{
    FarAnswer, HubQuestion, QuestionHeard, QuestionItem, QuestionState, QuestionsAnswer,
    QuestionsRequest, WithdrawQuestion,
};
use madar_hub::line::Standing;
use madar_hub::{AskAct, BillId, ClaimStatus, TillId, Verdict};
use serde_json::json;

use crate::branch_hub_tests::{server_with, till};
use crate::error::CoreError;
use crate::hub_mail_tests::{apart, ok, Mail};
use crate::hub_run_tests::{charge, fire, open_till, queued, refusal, settle, state, CASH};
use crate::hub_send_tests::send;
use crate::offline_b_tests::seed_methods;
use crate::open_bill_tests::World;
use crate::testkit::{SeenRequest, Stub, StubResponse};
use crate::MadarCore;

struct Held {
    question: HubQuestion,
    from: String,
    state: QuestionState,
    answer: Option<FarAnswer>,
}

/// The server's half.
#[derive(Default)]
struct Office {
    held: Vec<Held>,
    /// It gives the main device nothing, and tells the phone that it is over.
    silent: bool,
}

type Asked = Arc<Mutex<Office>>;

impl Office {
    fn answer(&mut self, req: &SeenRequest) -> StubResponse {
        if req.path.starts_with("/devices/me/hub-questions") {
            assert_eq!(
                req.header("authorization").as_deref(),
                Some("Bearer hub-token")
            );
            let said: QuestionsRequest = serde_json::from_value(req.json()).unwrap();
            let mut out = QuestionsAnswer::default();
            for given in said.answers {
                let of = |h: &&mut Held| h.question.request == given.request;
                let Some(held) = self.held.iter_mut().find(of) else {
                    continue;
                };
                match held.state {
                    QuestionState::Waiting => {
                        held.state = QuestionState::Answered;
                        held.answer = Some(given.answer);
                        out.taken.push(given.request);
                    }
                    QuestionState::Answered => out.taken.push(given.request),
                    QuestionState::Late => out.late.push(given.request),
                }
            }
            let waits = |h: &&Held| h.state == QuestionState::Waiting && !self.silent;
            for held in self.held.iter().filter(waits) {
                out.questions.push(QuestionItem {
                    from: held.from.as_str().into(),
                    ms_left: 10_000,
                    // The two clocks of a test are not the same.
                    expires_at_ms: held.question.until_ms + 3_600_000,
                    question: held.question.clone(),
                });
            }
            return ok(&out);
        }
        assert_eq!(req.header("authorization"), None, "a device, not a person");
        if req.path.starts_with("/devices/me/hub-ask/withdraw") {
            let gone: WithdrawQuestion = serde_json::from_value(req.json()).unwrap();
            for held in &mut self.held {
                if held.question.request == gone.request {
                    held.state = QuestionState::Late;
                }
            }
            return StubResponse::text(204, "");
        }
        let question: HubQuestion = serde_json::from_value(req.json()).unwrap();
        if self
            .held
            .iter()
            .all(|h| h.question.request != question.request)
        {
            self.held.push(Held {
                question: question.clone(),
                from: req.header("x-madar-device").unwrap(),
                state: if self.silent {
                    QuestionState::Late
                } else {
                    QuestionState::Waiting
                },
                answer: None,
            });
        }
        let of = |h: &&Held| h.question.request == question.request;
        let held = self.held.iter().find(of).unwrap();
        ok(&QuestionHeard {
            state: held.state,
            answer: held.answer.clone(),
        })
    }
}

async fn server(asked: &Asked, mail: &Mail) -> Stub {
    let (asked, mail) = (asked.clone(), mail.clone());
    server_with(Arc::default(), move |req| {
        if req.path.starts_with("/devices/me/hub-session") {
            let session = json!({ "token": "hub-token", "expires_at": "2030-01-01T00:00:00Z" });
            return Some(StubResponse::json(200, session));
        }
        if req.path.starts_with("/devices/me/hub-mail") {
            return Some(mail.lock().unwrap().answer(req));
        }
        let ours = ["/devices/me/hub-ask", "/devices/me/hub-questions"];
        ours.iter()
            .any(|p| req.path.starts_with(p))
            .then(|| asked.lock().unwrap().answer(req))
    })
    .await
}

/// A till with a bill, and a phone that went out of the shop with what the shop
/// had then. The bill, and the till.
async fn went_out(stub: &Stub) -> (Arc<MadarCore>, Arc<MadarCore>, String, String) {
    let (a, p) = apart(stub).await;
    send(&[&a], 30).await;
    let t = open_till(&a).await;
    let bill = fire(&a, 5_000).await;
    send(&[&a], 2).await;
    let (generation, ops) = a.hub_running().unwrap().with(|r| {
        let log = r.node().ledger();
        let ops = log.ops().filter(|op| op.stamp.seq.is_some()).cloned();
        (r.node().generation().cloned().unwrap(), ops.collect())
    });
    let had = FarAnswer {
        generation,
        verdict: Verdict::Yes,
        ops,
    };
    let any = AskAct::OpenTill {
        till: TillId::new("x"),
    };
    p.hub_running()
        .unwrap()
        .with(|r| r.answered_far(&any, &had).unwrap_err());
    send(&[&p], 30).await;
    assert_eq!(p.hub_status().main_device, None, "out of reach");
    (a, p, bill, t)
}

/// The phone asks while the main device looks for questions.
async fn asks(a: &MadarCore, p: &MadarCore, bill: &str, till: &str) -> Result<(), CoreError> {
    let ask = charge(p, bill, till);
    tokio::pin!(ask);
    loop {
        tokio::select! {
            said = &mut ask => return said,
            () = async {
                a.hub_questions_pass().await;
                tokio::time::sleep(Duration::from_millis(20)).await;
            } => {}
        }
    }
}

fn claims(core: &MadarCore, bill: &str) -> Vec<ClaimStatus> {
    core.hub_running().unwrap().with(|r| {
        let bill = r.node().state().bill(&BillId::new(bill)).unwrap();
        bill.claims.values().map(|c| c.status).collect()
    })
}

/// The yes is the main device's, over the internet; the payment then needs
/// neither, and reaches the shop once.
#[tokio::test(flavor = "multi_thread")]
async fn a_phone_out_of_the_shop_charges_with_the_main_devices_yes() {
    let (asked, mail) = (Asked::default(), Mail::default());
    let stub = server(&asked, &mail).await;
    let (a, p, bill, t) = went_out(&stub).await;
    asks(&a, &p, &bill, &t).await.unwrap();
    assert_eq!(p.hub_asking(bill.clone()), None, "answered");
    assert_eq!(state(&a, &bill), "being_paid");
    assert_eq!(claims(&a, &bill), [ClaimStatus::Held]);
    let once = stub.requests("/devices/me/hub-ask").len();
    // The internet is gone and the money is on the table.
    asked.lock().unwrap().silent = true;
    settle(&p, &bill, &t, CASH).await.unwrap();
    assert_eq!(stub.requests("/devices/me/hub-ask").len(), once);
    send(&[&p, &a], 30).await;
    let paid = a.hub_running().unwrap().with(|r| {
        let bill = r.node().state().bill(&BillId::new(&*bill)).unwrap();
        bill.payments.len()
    });
    assert_eq!(paid, 1, "by letter, and once");
    assert!(stub.requests("/sync/replay").is_empty(), "one sender");
}

/// The sheet is closed while the question is on its way: at once, and the bill
/// is anybody's again whatever was answered.
#[tokio::test(flavor = "multi_thread")]
async fn the_sheet_can_be_left_at_any_moment() {
    let (asked, mail) = (Asked::default(), Mail::default());
    let stub = server(&asked, &mail).await;
    let (a, p, bill, t) = went_out(&stub).await;
    let left = {
        let ask = charge(&p, &bill, &t);
        tokio::pin!(ask);
        let mut left = None;
        loop {
            tokio::select! {
                said = &mut ask => {
                    assert!(said.is_err(), "nobody is there to charge it");
                    break left.unwrap();
                }
                () = tokio::time::sleep(Duration::from_millis(20)) => {
                    if left.is_none() && !asked.lock().unwrap().held.is_empty() {
                        assert!(p.hub_asking(bill.clone()).is_some(), "it says so");
                        p.hub_let_go(bill.clone(), false).unwrap();
                        left = Some(Instant::now());
                    }
                }
            }
        }
    };
    let took = left.elapsed();
    assert!(took < Duration::from_secs(1), "{took:?}");
    assert_eq!(p.hub_asking(bill.clone()), None);
    for _ in 0..50 {
        if asked.lock().unwrap().held[0].state == QuestionState::Late {
            break;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(asked.lock().unwrap().held[0].state, QuestionState::Late);
    a.hub_questions_pass().await;
    assert_eq!(state(&a, &bill), "free");
    charge(&a, &bill, &t).await.unwrap();
}

/// No answer: no charge, and which till to use, in both languages.
#[tokio::test(flavor = "multi_thread")]
async fn with_no_answer_it_says_which_till_to_use() {
    let (asked, mail) = (Asked::default(), Mail::default());
    asked.lock().unwrap().silent = true;
    let stub = server(&asked, &mail).await;
    let (a, p, bill, t) = went_out(&stub).await;
    let (code, words) = refusal(asks(&a, &p, &bill, &t).await);
    assert_eq!(code, "HUB_PHONE");
    assert!(words.ends_with(": Till"), "{words}");
    p.set_locale("ar".into());
    let (_, words) = refusal(asks(&a, &p, &bill, &t).await);
    assert!(words.starts_with("الجهاز الرئيسي للفرع مابيردش"), "{words}");
    assert!(claims(&a, &bill).is_empty());
    assert_eq!(state(&a, &bill), "free");
}

/// Two on the same bill: whoever the main device said yes to.
#[tokio::test(flavor = "multi_thread")]
async fn a_bill_the_till_is_charging_is_refused() {
    let (asked, mail) = (Asked::default(), Mail::default());
    let stub = server(&asked, &mail).await;
    let (a, p, bill, t) = went_out(&stub).await;
    charge(&a, &bill, &t).await.unwrap();
    let no = refusal(asks(&a, &p, &bill, &t).await);
    assert_eq!(no.0, "HUB_BEING_PAID");
    a.hub_let_go(bill.clone(), false).unwrap();
    asks(&a, &p, &bill, &t).await.unwrap();
    assert_eq!(refusal(charge(&a, &bill, &t).await).0, "HUB_BEING_PAID");
}

/// No request is held in a shop with no phone, nor anywhere without a hub; and
/// a till never asks this way.
#[tokio::test(flavor = "multi_thread")]
async fn with_the_hub_off_or_no_phone_nothing_of_it_exists() {
    // A server that keeps the bill. One that refuses it takes the bill off the
    // board, hub or none, and then there is nothing to charge.
    let books = World::there();
    let office = server_with(Arc::default(), move |req| books.handle(req)).await;
    let core = till(&office).await;
    core.set_manual_scheduling(true);
    seed_methods(&core);
    let t = open_till(&core).await;
    let bill = fire(&core, 5_000).await;
    // Until the bill has landed, by the queue and not by the clock: one read at
    // the very moment it lands can miss it.
    for _ in 0..500 {
        if !core.store.pending().unwrap().iter().any(|r| r.id == bill) {
            break;
        }
        send(&[&core], 1).await;
    }
    let rows = core.list_outbox().unwrap();
    let fired = rows.iter().find(|r| r.id == bill);
    assert!(
        fired.is_none_or(|r| r.status != "dead"),
        "the bill was refused: {fired:?}"
    );
    charge(&core, &bill, &t).await.unwrap();
    assert_eq!(core.hub_questions_pass().await, None);
    assert_eq!(core.hub_asking(bill.clone()), None);
    assert!(core.hub_payments(bill.clone()).is_empty());
    core.hub_let_go(bill.clone(), false).unwrap();
    settle(&core, &bill, &t, CASH).await.unwrap();
    send(&[&core], 20).await;
    for path in ["/devices/me/hub-ask", "/devices/me/hub-questions"] {
        assert!(office.requests(path).is_empty(), "{path}");
    }

    let (asked, mail) = (Asked::default(), Mail::default());
    let stub = server(&asked, &mail).await;
    let (a, _) = crate::hub_ask_tests::alone(&stub).await;
    assert!(a.hub_status().here);
    assert_eq!(a.hub_questions_pass().await, None);
    for path in ["/devices/me/hub-ask", "/devices/me/hub-questions"] {
        assert!(stub.requests(path).is_empty(), "{path}");
    }
    let own = a.hub_own().unwrap();
    let phone = own
        .directory()
        .devices()
        .iter()
        .any(|d| d.standing == Standing::Carried);
    assert!(!phone);
}

/// Held through the server: a till in the shop sees which phone has the bill
/// and for how long, and the phone asks again by itself before its time is up.
/// Nobody there to answer takes nothing away.
#[tokio::test(flavor = "multi_thread")]
async fn a_phone_asks_again_before_its_time_runs_out() {
    let (asked, mail) = (Asked::default(), Mail::default());
    let stub = server(&asked, &mail).await;
    let (a, p, bill, t) = went_out(&stub).await;
    asks(&a, &p, &bill, &t).await.unwrap();
    let first = p.hub_yes_seconds(bill.clone()).unwrap();
    assert!((150..=165).contains(&first), "{first}");
    assert_eq!(a.hub_yes_seconds(bill.clone()), None);
    let words = |core: &MadarCore| core.hub_bills()[0].words.clone();
    assert!(words(&a).contains("in 3 min"), "{}", words(&a));
    assert_eq!(a.hub_bills()[0].way_out, None);
    // Early: nothing is asked.
    p.hub_ask_again().await;
    assert_eq!(asked.lock().unwrap().held.len(), 1);

    // Two minutes go by, whatever its clock says.
    p.hub
        .slept_ms
        .fetch_add(120_000, std::sync::atomic::Ordering::Relaxed);
    asked.lock().unwrap().silent = true;
    p.hub_ask_again().await;
    let left = p.hub_yes_seconds(bill.clone()).unwrap();
    assert!((1..=45).contains(&left), "{left}");
    assert_eq!(claims(&p, &bill), [ClaimStatus::Held]);
    asked.lock().unwrap().silent = false;
    let again = p.hub_ask_again();
    tokio::pin!(again);
    loop {
        tokio::select! {
            () = &mut again => break,
            () = async {
                a.hub_questions_pass().await;
                tokio::time::sleep(Duration::from_millis(20)).await;
            } => {}
        }
    }
    let left = p.hub_yes_seconds(bill.clone()).unwrap();
    assert!((150..=165).contains(&left), "{left}");
    assert_eq!(claims(&a, &bill), [ClaimStatus::Held], "the same claim");
}

/// The phone's sheet stayed open past the three minutes the bill was held, and
/// a till took it meanwhile, or nobody can say. The phone asks at the moment
/// the money is taken, and the money its person already has is booked.
#[tokio::test(flavor = "multi_thread")]
async fn a_yes_that_ran_out_takes_no_money() {
    let (asked, mail) = (Asked::default(), Mail::default());
    let stub = server(&asked, &mail).await;
    let (a, p, bill, t) = went_out(&stub).await;
    asks(&a, &p, &bill, &t).await.unwrap();
    assert!(p.hub_still_mine(bill.clone()));
    assert_eq!(p.hub_ran_out(bill.clone()), None);

    // Its clock put back does not help it.
    let on = std::sync::atomic::Ordering::Relaxed;
    p.clock_skew_secs.fetch_sub(120, on);
    p.hub.slept_ms.fetch_add(200_000, on);
    a.clock_skew_secs.fetch_add(200, on);
    a.hub_tick();
    asked.lock().unwrap().silent = true;
    assert!(!p.hub_still_mine(bill.clone()));
    let words = p.hub_ran_out(bill.clone()).unwrap();
    assert!(words.contains("Another till may have"), "{words}");
    assert!(p.hub_taken(&bill, None).is_none());
    let (code, words) = refusal(settle(&p, &bill, &t, CASH).await);
    assert_eq!(code, "HUB_PHONE");
    assert!(words.ends_with(": Till"), "which till to use: {words}");
    assert!(queued(&p, "settle_open_ticket").is_empty());
    assert!(p.hub_ran_out(bill.clone()).is_some(), "still asked");
    assert!(p.hub_card_started(bill.clone()).is_err(), "nor a card");

    // The guest had paid the phone already: booked, and the server hears that
    // nobody could be asked.
    p.hub_took_it(bill.clone()).unwrap();
    assert_eq!(p.hub_ran_out(bill.clone()), None);
    assert!(p.hub_still_mine(bill.clone()));
    p.hub_card_started(bill.clone()).expect("they have it");
    settle(&p, &bill, &t, CASH).await.unwrap();
    let sent = queued(&p, "settle_open_ticket");
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["past_hub"]["reason"], "yes_ran_out");
}
