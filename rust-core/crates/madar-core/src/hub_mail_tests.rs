//! A round that reaches the shop through the server (phase A5b): a phone with
//! internet and no main device in reach leaves it there, the main device
//! fetches it; and nothing of this where the branch has no hub.

use std::sync::{Arc, Mutex};

use madar_hub::cloud::{
    CollectAnswer, CollectRequest, DeviceHeard, HubMailAnswer, HubMailRequest, MailItem, MailState,
    MailStatus,
};
use madar_hub::line::Standing;
use serde_json::json;

use crate::branch_hub_tests::{bundle, list, list_each, server_with, till};
use crate::hub_run_tests::{
    charge, fire, open_till, pass, people_of, put_people, settle, state, CASH,
};
use crate::hub_send_tests::send;
use crate::offline_b_tests::seed_methods;
use crate::testkit::{SeenRequest, Stub, StubResponse};
use crate::MadarCore;

/// What the server holds, and what it answers instead when it does.
#[derive(Default)]
pub(crate) struct Office {
    held: Vec<(MailItem, MailState)>,
    says_no: Option<(u16, &'static str)>,
    /// How long ago it heard the other devices.
    others: Option<Vec<DeviceHeard>>,
}

pub(crate) type Mail = Arc<Mutex<Office>>;

impl Office {
    pub(crate) fn answer(&mut self, req: &SeenRequest) -> StubResponse {
        if let Some((status, code)) = self.says_no {
            return StubResponse::json(status, json!({ "error": "no", "code": code }));
        }
        if req.path.starts_with("/devices/me/hub-mail/collect") {
            assert_eq!(
                req.header("authorization").as_deref(),
                Some("Bearer hub-token")
            );
            let ask: CollectRequest = serde_json::from_value(req.json()).unwrap();
            for (item, state) in &mut self.held {
                if ask.taken.contains(&item.id) {
                    *state = MailState::Taken;
                } else if ask.refused.contains(&item.id) {
                    *state = MailState::Refused;
                }
            }
            let waits = self.held.iter().filter(|h| h.1 == MailState::Waiting);
            let items = waits.map(|h| h.0.clone()).collect();
            return ok(&CollectAnswer {
                items,
                others: self.others.clone(),
            });
        }
        assert_eq!(req.header("authorization"), None, "a device, not a person");
        let from = req.header("x-madar-device").unwrap();
        let post: HubMailRequest = serde_json::from_value(req.json()).unwrap();
        for op in post.ops {
            assert!(op.stamp.seq.is_none() && op.stamp.generation.is_none());
            assert_eq!(op.stamp.author.as_str(), from);
            if self.held.iter().all(|h| h.0.op.id() != op.id()) {
                let id = i64::try_from(self.held.len()).unwrap();
                let from = from.as_str().into();
                let item = MailItem { id, from, op };
                self.held.push((item, MailState::Waiting));
            }
        }
        let sent = self.held.iter().map(|(item, state)| MailStatus {
            op: item.op.id(),
            state: *state,
        });
        ok(&HubMailAnswer {
            sent: sent.collect(),
        })
    }
}

pub(crate) fn ok(body: &impl serde::Serialize) -> StubResponse {
    StubResponse::json(200, serde_json::to_value(body).unwrap())
}

async fn server(mail: &Mail) -> Stub {
    let mail = mail.clone();
    server_with(Arc::default(), move |req| {
        if req.path.starts_with("/devices/me/hub-session") {
            let session = json!({ "token": "hub-token", "expires_at": "2030-01-01T00:00:00Z" });
            return Some(StubResponse::json(200, session));
        }
        req.path
            .starts_with("/devices/me/hub-mail")
            .then(|| mail.lock().unwrap().answer(req))
    })
    .await
}

/// A till and a waiter's phone on one list, and no way from one to the other.
pub(crate) async fn apart(stub: &Stub) -> (Arc<MadarCore>, Arc<MadarCore>) {
    let (a, p) = (till(stub).await, till(stub).await);
    let mut keys = Vec::new();
    for core in [&a, &p] {
        core.set_manual_scheduling(true);
        seed_methods(core);
        bundle(core, Some(list(1, false, &[(core, None)]))).await;
        core.hub_unlock(core.hub_new_secret().unwrap())
            .await
            .unwrap();
        keys.push(core.hub_own().unwrap().key().unwrap().public());
    }
    let all = [
        (&*a, Some(keys[0]), Standing::Fixed),
        (&*p, Some(keys[1]), Standing::Carried),
    ];
    for core in [&a, &p] {
        let people = people_of(core);
        bundle(core, Some(list_each(2, true, &all))).await;
        put_people(core, people);
        core.hub_run_sync();
    }
    (a, p)
}

fn queued(core: &MadarCore) -> usize {
    let rows = core.store.pending().unwrap();
    rows.iter()
        .filter(|r| r.op_type == "fire_open_ticket")
        .count()
}

fn words(core: &MadarCore, bill: &str) -> String {
    let bills = core.hub_bills();
    let of = bills.into_iter().find(|b| b.bill_key == bill);
    of.map(|b| b.words).unwrap_or_default()
}

/// Time passes until the phone says `want` of the bill. An answer of the server
/// takes as long as this machine needs, whatever the test's clock says.
async fn until(core: &MadarCore, bill: &str, want: &str) {
    for _ in 0..400 {
        if state(core, bill) == want {
            return;
        }
        send(&[core], 1).await;
    }
    assert_eq!(state(core, bill), want);
}

/// The phone says how far its round is, the kitchen gets it, the till charges
/// it, and the phone's own row waits for the shop.
#[tokio::test(flavor = "multi_thread")]
async fn a_phones_round_reaches_the_shop_through_the_server() {
    let mail = Mail::default();
    let stub = server(&mail).await;
    let (a, p) = apart(&stub).await;
    let bill = fire(&p, 5_000).await;
    send(&[&p], 15).await;
    assert_eq!(state(&p, &bill), "not_sent");
    assert!(stub.requests("/devices/me/hub-mail").is_empty());
    until(&p, &bill, "mail_waiting").await;
    assert!(words(&p, &bill).starts_with("Sent, waiting for the shop."));
    p.set_locale("ar".into());
    assert!(words(&p, &bill).starts_with("اتبعت، ومستني الفرع يستلمه."));
    // Not at every turn: every five seconds.
    let left = stub.requests("/devices/me/hub-mail").len();
    send(&[&p], 20).await;
    let asked = stub.requests("/devices/me/hub-mail").len() - left;
    assert!((1..=5).contains(&asked), "{asked}");

    send(&[&a], 30).await;
    let t = open_till(&a).await;
    let held = |mail: &Mail| -> Vec<MailState> {
        let mail = mail.lock().unwrap();
        mail.held.iter().map(|h| h.1).collect()
    };
    let all = held(&mail);
    assert!(all.len() >= 3 && all.iter().all(|s| *s == MailState::Taken));
    let bills = a.overlay_bills(&[]).unwrap();
    assert!(bills.iter().any(|b| b.id == bill), "the till shows it");
    assert_eq!(crate::lan_kds_read(&a.store).len(), 1, "and the kitchen");
    charge(&a, &bill, &t).await.unwrap();
    settle(&a, &bill, &t, CASH).await.unwrap();

    until(&p, &bill, "free").await;
    assert_eq!(queued(&p), 1, "only the shop's word ends it");
    assert!(stub.requests("/sync/replay").is_empty());
}

/// The shop does not want it: said, and what to do.
#[tokio::test(flavor = "multi_thread")]
async fn a_letter_the_shop_refused_is_said() {
    let mail = Mail::default();
    let stub = server(&mail).await;
    let (_a, p) = apart(&stub).await;
    let bill = fire(&p, 5_000).await;
    until(&p, &bill, "mail_waiting").await;
    for held in &mut mail.lock().unwrap().held {
        held.1 = MailState::Refused;
    }
    until(&p, &bill, "mail_refused").await;
    assert_eq!(
        words(&p, &bill),
        "The shop did not take this. Tell the till."
    );
}

/// The server does not answer for a long time: the phone goes on saying "Not
/// sent yet", asks less and less, and leaves the round once it can.
#[tokio::test(flavor = "multi_thread")]
async fn no_internet_for_a_while_and_then_it_goes() {
    let mail = Mail::default();
    mail.lock().unwrap().says_no = Some((503, "DOWN"));
    let stub = server(&mail).await;
    let (_a, p) = apart(&stub).await;
    let bill = fire(&p, 5_000).await;
    send(&[&p], 120).await;
    assert_eq!(state(&p, &bill), "not_sent");
    let asked = stub.requests("/devices/me/hub-mail").len();
    assert!((3..=12).contains(&asked), "{asked}");
    mail.lock().unwrap().says_no = None;
    send(&[&p], 31).await;
    assert_eq!(state(&p, &bill), "mail_waiting");
}

/// What the phone shows of the shop is the server's: each open bill says when
/// it last changed there. Not while a main device is in reach, and nothing for
/// a row that does not say.
#[tokio::test(flavor = "multi_thread")]
async fn out_of_reach_an_open_bill_says_how_old_it_is() {
    let stub = server(&Mail::default()).await;
    let (a, p) = apart(&stub).await;
    let (said, silent) = ("b-1", "b-2");
    let updated = |id: &str| (id == said).then(|| json!("2026-01-01T12:00:00Z"));
    for core in [&a, &p] {
        for id in [said, silent] {
            let mut row = json!({ "id": id, "status": "open", "items": [] });
            if let Some(at) = updated(id) {
                row["updated_at"] = at;
            }
            crate::hub_ask_tests::row(core, "open_ticket", id, &row);
        }
    }
    pass(&[&a, &p], 30).await;
    assert_eq!(state(&p, said), "from_server");
    assert!(words(&p, said).starts_with("Last updated "));
    assert_eq!(state(&p, silent), "free");
    assert!(a.hub_status().here);
    assert_eq!(state(&a, said), "free");
}

/// Switched off while a letter waits: the round goes the old way, by the
/// phone's own queue.
#[tokio::test(flavor = "multi_thread")]
async fn switched_off_while_a_letter_waits() {
    let mail = Mail::default();
    let stub = server(&mail).await;
    let (_a, p) = apart(&stub).await;
    let bill = fire(&p, 5_000).await;
    until(&p, &bill, "mail_waiting").await;
    let key = p.hub_own().unwrap().key().unwrap().public();
    bundle(&p, Some(list(3, false, &[(&p, Some(key))]))).await;
    let before = stub.requests("/devices/me/hub-mail").len();
    send(&[&p], 25).await;
    assert_eq!(stub.requests("/devices/me/hub-mail").len(), before);
    assert!(p.hub_bills().is_empty());
    assert!(!stub.requests("/sync/replay").is_empty());
}

/// Where there is no hub nothing asks for mail.
#[tokio::test(flavor = "multi_thread")]
async fn with_the_hub_off_nothing_asks_for_mail() {
    let stub = server(&Mail::default()).await;
    let core = till(&stub).await;
    core.set_manual_scheduling(true);
    seed_methods(&core);
    fire(&core, 5_000).await;
    send(&[&core], 60).await;
    assert!(stub.requests("/devices/me/hub-mail").is_empty());
    assert!(stub.requests("/devices/me/hub-session").is_empty());
    assert!(core.hub_bills().is_empty());
}
