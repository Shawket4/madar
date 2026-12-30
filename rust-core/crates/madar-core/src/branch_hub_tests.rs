//! The branch hub on this device: nothing at all until the server asks, then
//! its key, its place on the network with nobody signed in, and a link between
//! two tills that a third device cannot have.

use std::sync::{Arc, Mutex};

use ed25519_dalek::{Signer, SigningKey};
use madar_link::list::signing_bytes;
use madar_link::{ListBody, ListedDevice, PublicKey, SignedList};
use serde_json::json;

use crate::testkit::{self, SeenRequest, Stub, StubResponse, BRANCH, ORG};
use crate::MadarCore;

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn signer() -> SigningKey {
    SigningKey::from_bytes(&[7; 32])
}

/// A list as the server signs it.
pub(crate) fn list(
    version: i64,
    on: bool,
    devices: &[(&MadarCore, Option<PublicKey>)],
) -> SignedList {
    list_of(version, on, devices, madar_hub::line::Standing::Fixed)
}

/// [`list`], of devices that all stand in the shop as `standing`.
pub(crate) fn list_of(
    version: i64,
    on: bool,
    devices: &[(&MadarCore, Option<PublicKey>)],
    standing: madar_hub::line::Standing,
) -> SignedList {
    let each: Vec<_> = devices.iter().map(|(c, k)| (*c, *k, standing)).collect();
    list_each(version, on, &each)
}

/// [`list`], of devices that each stand in the shop in their own way.
pub(crate) fn list_each(
    version: i64,
    on: bool,
    devices: &[(&MadarCore, Option<PublicKey>, madar_hub::line::Standing)],
) -> SignedList {
    let body = serde_json::to_string(&ListBody {
        v: ListBody::VERSION,
        org_id: ORG.into(),
        branch_id: BRANCH.into(),
        version,
        issued_at: 1,
        hub_on: on,
        devices: devices
            .iter()
            .map(|(core, key, standing)| ListedDevice {
                device: madar_hub::DeviceId::new(core.lan_device_id()),
                key: *key,
                name: "Till".into(),
                standing: *standing,
                registered_at_ms: 1,
                checks_pins: true,
            })
            .collect(),
    })
    .unwrap();
    SignedList {
        kid: "k1".into(),
        sig: hex(&signer().sign(&signing_bytes(&body)).to_bytes()),
        body,
    }
}

/// The server: its bundle carries `list` when there is one.
pub(crate) async fn server(list: Arc<Mutex<Option<SignedList>>>) -> Stub {
    server_with(list, |_| None).await
}

/// [`server`], which takes no till's work now: every row of it goes on waiting.
/// (With no answer to it at all, a row is refused, and whether that is heard
/// before the next step of a test is a matter of luck.)
pub(crate) async fn busy_server() -> Stub {
    server_with(Arc::default(), |req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| StubResponse::json(503, json!({ "error": "later" })))
    })
    .await
}

/// [`server`], which first asks `more`.
pub(crate) async fn server_with(
    list: Arc<Mutex<Option<SignedList>>>,
    more: impl Fn(&SeenRequest) -> Option<StubResponse> + Send + Sync + 'static,
) -> Stub {
    Stub::start(move |req| {
        if let Some(said) = more(req) {
            return Some(said);
        }
        if req.path.starts_with("/auth/authz-keys") {
            let key = hex(signer().verifying_key().as_bytes());
            return Some(
                StubResponse::json(200, json!([{ "kid": "k1", "public_key": key }])).on_auth(),
            );
        }
        if req.path.starts_with("/devices/me/hub-list") {
            let l = list.lock().unwrap().clone();
            return l.map(|l| {
                StubResponse::json(
                    200,
                    json!({ "list": l, "again_in_seconds": 60, "pull_past": 0 }),
                )
                .on_auth()
            });
        }
        if req.method == "POST" && req.path.starts_with("/devices/me/hub-key") {
            return Some(StubResponse::text(204, ""));
        }
        (req.path.contains("offline-auth-bundle") || req.path.starts_with("/auth/offline-bundle"))
            .then(|| {
                StubResponse::json(
                    200,
                    json!({ "org_id": ORG, "generated_at": "2026-12-28T09:00:00Z",
                            "tellers": [], "lan_secret": "", "branch_id": BRANCH,
                            "lan_branch_key": "bb".repeat(32),
                            "device_list": list.lock().unwrap().clone() }),
                )
                .on_auth()
            })
    })
    .await
}

pub(crate) async fn till(stub: &Stub) -> Arc<MadarCore> {
    let core = testkit::online_core(&stub.base, "").await;
    core.set_device_branch(BRANCH.into(), Some("Garden".into()))
        .unwrap();
    core.store
        .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-1")
        .unwrap();
    core
}

/// What a sign-in does with the bundle. The generated client drops a field it
/// does not know yet, so the list is put where the bundle keeps it.
pub(crate) async fn bundle(core: &MadarCore, list: Option<SignedList>) {
    let s = core.current_session().unwrap();
    core.refresh_offline_bundle(ORG, &s).await;
    let raw = core
        .store
        .kv_get(crate::session::BUNDLE_KEY)
        .unwrap()
        .unwrap();
    let mut v: serde_json::Value = serde_json::from_str(&raw).unwrap();
    if let Some(l) = list {
        // The server says how far to pull with every list that is on.
        if serde_json::from_str::<ListBody>(&l.body).is_ok_and(|b| b.hub_on) {
            v["hub_pull_past"] = 0.into();
        }
        v["device_list"] = serde_json::to_value(l).unwrap();
    }
    core.store
        .kv_put(crate::session::BUNDLE_KEY, &v.to_string())
        .unwrap();
    core.hub_take_list().await;
}

pub(crate) fn sign_out(core: &MadarCore) {
    *core.session.write().unwrap() = None;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_branch_with_no_hub_works_as_it_did() {
    let stub = server(Arc::default()).await;
    let core = till(&stub).await;
    bundle(&core, None).await;
    assert_eq!(core.hub_setup(), Default::default());
    core.hub_unlock(core.hub_new_secret().unwrap())
        .await
        .unwrap();
    core.hub_in_front(true).await;
    assert!(stub.requests("/devices/me/hub-key").is_empty());
    assert_eq!(core.store.kv_get("hub:sealed_key").unwrap(), None);
    assert_eq!(core.hub_link_port(), None);
    let relay = core
        .lan_start_virtual(Arc::new(NoWifi))
        .expect("signed in: the network starts");
    let beacon: serde_json::Value = serde_json::from_str(&relay.beacon()).unwrap();
    let said: serde_json::Value = serde_json::from_str(beacon["msg"].as_str().unwrap()).unwrap();
    assert!(said.get("link_port").is_none(), "the beacon it always was");
    core.lan_stop();
    sign_out(&core);
    assert!(core.lan_branch().is_err(), "nobody signed in: no network");
}

struct NoWifi;
impl crate::lan::LanTransport for NoWifi {
    fn send(&self, _host: &str, _port: u16, _line: String) {}
}

#[tokio::test(flavor = "multi_thread")]
async fn preparing_makes_the_key_and_nothing_else() {
    let stub = server(Arc::default()).await;
    let core = till(&stub).await;
    bundle(&core, Some(list(1, false, &[(&core, None)]))).await;
    let setup = core.hub_setup();
    assert!(setup.asked && !setup.is_on && setup.needs_secret && !setup.key_listed);
    let secret = core.hub_new_secret().unwrap();
    core.hub_unlock(secret.clone()).await.unwrap();
    let sent = stub.requests("/devices/me/hub-key");
    assert_eq!(sent.len(), 1);
    let own = core.hub_own().unwrap();
    let key = own.key().unwrap().public();
    assert_eq!(sent[0].json()["public_key"], key.to_string());
    assert_eq!(sent[0].json()["speaks"], 2);
    let proof = sent[0].json()["proof"].as_str().unwrap().to_string();
    assert!(key.proves(&core.lan_device_id(), &proof));
    assert_eq!(core.hub_link_port(), None, "preparing opens no link");
    sign_out(&core);
    assert!(core.lan_branch().is_err());
    // The key on the disk is sealed: the secret is nowhere in the store.
    for (k, v) in core.store.kv_list_prefix("hub:").unwrap() {
        assert!(!v.contains(&secret), "{k}");
    }
}

/// A key listed by an app that did not go by the hub yet: this one says once
/// that it does, or the branch could never be switched on.
#[tokio::test(flavor = "multi_thread")]
async fn a_listed_device_says_once_that_its_app_goes_by_the_hub() {
    let stub = server(Arc::default()).await;
    let core = till(&stub).await;
    bundle(&core, Some(list(1, false, &[(&core, None)]))).await;
    core.hub_unlock(core.hub_new_secret().unwrap())
        .await
        .unwrap();
    let key = core.hub_own().unwrap().key().unwrap().public();
    bundle(&core, Some(list(2, false, &[(&core, Some(key))]))).await;
    let sent = stub.requests("/devices/me/hub-key").len();
    core.hub_refresh_list().await;
    assert_eq!(stub.requests("/devices/me/hub-key").len(), sent, "said");
    core.store.kv_delete(crate::branch_hub::K_SPOKE).unwrap();
    core.hub_refresh_list().await;
    core.hub_refresh_list().await;
    assert_eq!(stub.requests("/devices/me/hub-key").len(), sent + 1);
    // Updated from an app that spoke the older way: once more.
    let old = format!("{key}:1");
    core.store.kv_put(crate::branch_hub::K_SPOKE, &old).unwrap();
    core.hub_refresh_list().await;
    core.hub_refresh_list().await;
    let all = stub.requests("/devices/me/hub-key");
    assert_eq!(all.len(), sent + 2);
    assert_eq!(all.last().unwrap().json()["speaks"], 2);
}

/// On: the device is on the network and linked with nobody signed in, and a
/// device that is not listed gets no link. Off again: every link closes.
#[tokio::test(flavor = "multi_thread")]
async fn two_tills_link_with_nobody_signed_in_and_a_third_does_not() {
    let stub = server(Arc::default()).await;
    let (a, b, x) = (till(&stub).await, till(&stub).await, till(&stub).await);
    let mut keys = Vec::new();
    for core in [&a, &b, &x] {
        bundle(core, Some(list(1, false, &[(core, None)]))).await;
        core.hub_unlock(core.hub_new_secret().unwrap())
            .await
            .unwrap();
        keys.push(core.hub_own().unwrap().key().unwrap().public());
    }
    let both = [(&*a, Some(keys[0])), (&*b, Some(keys[1]))];
    for core in [&a, &b, &x] {
        bundle(core, Some(list(2, true, &both))).await;
        sign_out(core);
    }
    assert!(a.hub_on() && b.hub_on());
    assert!(!x.hub_on(), "it is not on the list");
    assert_eq!(a.lan_branch().unwrap(), BRANCH);
    assert!(x.lan_branch().is_err());
    assert_eq!(x.hub_link_port(), None);

    a.hub_heard(&b.lan_device_id(), "127.0.0.1", b.hub_link_port());
    a.hub_heard(&x.lan_device_id(), "127.0.0.1", b.hub_link_port());
    let mut linked = false;
    for _ in 0..200 {
        linked = a.hub_setup().links == 1 && b.hub_setup().links == 1;
        if linked {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    assert!(linked);
    // Behind another app: a till that stays keeps its links.
    b.hub_in_front(false).await;
    assert_eq!(b.hub_setup().links, 1);

    // Only a hears that it was switched off.
    a.store
        .kv_put(
            crate::session::BUNDLE_KEY,
            &json!({ "device_list": list(3, false, &both) }).to_string(),
        )
        .unwrap();
    a.hub_take_list().await;
    assert_eq!(a.hub_link_port(), None);
    assert!(!a.hub_on() && a.lan_branch().is_err());
}

/// A device taken off the branch while a till works with nobody signed in on
/// it: the till learns it by asking with its own credential, with no sign-in,
/// and the link to the other one ends. A key the server did not get at first is
/// handed in again the same way.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_nobody_is_signed_in_on_hears_who_was_removed() {
    let served: Arc<Mutex<Option<SignedList>>> = Arc::default();
    let stub = server(served.clone()).await;
    let (a, b) = (till(&stub).await, till(&stub).await);
    let mut keys = Vec::new();
    for core in [&a, &b] {
        bundle(core, Some(list(1, false, &[(core, None)]))).await;
        core.hub_unlock(core.hub_new_secret().unwrap())
            .await
            .unwrap();
        keys.push(core.hub_own().unwrap().key().unwrap().public());
    }
    let sent = stub.requests("/devices/me/hub-key").len();
    a.hub_refresh_list().await;
    assert_eq!(
        stub.requests("/devices/me/hub-key").len(),
        sent + 1,
        "not on the list yet: handed in again"
    );
    let both = [(&*a, Some(keys[0])), (&*b, Some(keys[1]))];
    for core in [&a, &b] {
        bundle(core, Some(list(2, true, &both))).await;
        sign_out(core);
    }
    a.hub_heard(&b.lan_device_id(), "127.0.0.1", b.hub_link_port());
    let links = |n: u32| {
        let a = a.clone();
        async move {
            for _ in 0..200 {
                if a.hub_setup().links == n {
                    return true;
                }
                tokio::time::sleep(std::time::Duration::from_millis(20)).await;
            }
            false
        }
    };
    assert!(links(1).await);
    *served.lock().unwrap() = Some(list(3, true, &both[..1]));
    let again = a.hub_refresh_list().await;
    assert_eq!(again, Some(std::time::Duration::from_secs(60)));
    assert!(links(0).await, "the removed one has no link any more");
    assert!(a.hub_on());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_branch_that_was_never_asked_sends_no_question() {
    let stub = server(Arc::default()).await;
    let core = till(&stub).await;
    bundle(&core, None).await;
    assert_eq!(core.hub_refresh_list().await, None);
    assert!(stub.requests("/devices/me/hub-list").is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_list_from_someone_else_changes_nothing() {
    let stub = server(Arc::default()).await;
    let core = till(&stub).await;
    let mut forged = list(1, true, &[(&core, None)]);
    forged.sig = "00".repeat(64);
    bundle(&core, Some(forged)).await;
    assert_eq!(core.hub_setup(), Default::default());
    // An older one after a newer one: a replayed bundle cannot switch it on.
    bundle(&core, Some(list(5, false, &[(&core, None)]))).await;
    bundle(&core, Some(list(4, true, &[(&core, None)]))).await;
    assert!(core.hub_setup().asked && !core.hub_setup().is_on);
}
