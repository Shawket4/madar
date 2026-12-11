//! Till trust on the till (sweep 2026-12-11): TILL-6 (ticket voids gated and
//! carrying an approval), CORE-W2-3 (a refused money record is thrown away
//! only with a manager, and reported), CORE-W2-4 (the offline wrong-PIN wait),
//! the per-device offline verifier, the server's signed approval, the drawer
//! audit, and the opening-cash carryover.

use std::sync::Arc;

use madar_authz::Limits;

use crate::session::{AuthzGrants, PermissionEntry, SessionSnapshot, SessionState};
use crate::{store, MadarConfig, MadarCore};

const ORG: &str = "00000000-0000-0000-0000-0000000000aa";
const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
const TELLER: &str = "00000000-0000-0000-0000-0000000000a1";
const MANAGER: &str = "00000000-0000-0000-0000-0000000000c3";
const TICKET: &str = "00000000-0000-0000-0000-0000000007e1";
const LINE: &str = "00000000-0000-0000-0000-0000000007f1";

fn core_at(base_url: &str) -> Arc<MadarCore> {
    MadarCore::new(MadarConfig {
        base_url: base_url.into(),
        environment: "dev".into(),
        db_path: String::new(),
        locale: "en".into(),
        app_version: None,
    })
    .unwrap()
}

fn core() -> Arc<MadarCore> {
    core_at("http://127.0.0.1:1")
}

/// `who` signed in at BRANCH holding exactly `caps`.
fn sign_in(core: &MadarCore, who: &str, caps: &[&str]) {
    core.persist_and_set(SessionState {
        snapshot: SessionSnapshot {
            user_id: who.into(),
            display_name: "x".into(),
            role: "teller".into(),
            org_id: Some(ORG.into()),
            branch_id: Some(BRANCH.into()),
            currency_code: "EGP".into(),
            tax_rate: 0.14,
            tax_inclusive: false,
            service_charge_rate: 0.0,
            service_charge_taxable: true,
            require_table_for_orders: false,
            online: false,
            permissions_loaded: true,
        },
        permissions: vec![PermissionEntry {
            resource: "orders".into(),
            action: "create".into(),
            granted: true,
        }],
        token: None,
        authz: Some(AuthzGrants {
            capabilities: caps.iter().map(|c| c.to_string()).collect(),
            ask_manager: vec![],
            limits: std::collections::HashMap::<String, Limits>::new()
                .into_iter()
                .collect(),
            owner: false,
        }),
    });
}

pub(crate) fn approval(cap: &str) -> crate::approvals::ApprovalView {
    crate::approvals::ApprovalView {
        id: "00000000-0000-0000-0000-00000000a991".into(),
        capability: cap.into(),
        approver_id: MANAGER.into(),
        approver_name: "Mona".into(),
        amount_minor: None,
        value_minor: None,
        percent_bps: None,
        token: Some("v1.payload.mac".into()),
    }
}

fn queued(core: &MadarCore, op_type: &str) -> Vec<store::OutboxItem> {
    core.store
        .list_active()
        .unwrap()
        .into_iter()
        .filter(|i| i.op_type == op_type)
        .collect()
}

// ── TILL-6 ──────────────────────────────────────────────────────────────────

#[tokio::test]
async fn a_bill_or_a_line_comes_off_only_with_tickets_void_or_a_managers_approval() {
    let core = core();
    sign_in(&core, TELLER, &["open_tickets.create"]);
    assert_ne!(core.decide_ticket_void().outcome, "allow");
    let e = core
        .void_ticket_line(TICKET.into(), LINE.into(), None, None)
        .await
        .unwrap_err();
    assert!(
        matches!(e, crate::error::CoreError::Forbidden { .. }),
        "{e:?}"
    );
    assert!(core.void_ticket(TICKET.into(), None, None).await.is_err());
    assert!(
        queued(&core, "void_ticket_line").is_empty(),
        "nothing queued, nothing struck"
    );
    assert!(queued(&core, "void_ticket").is_empty());

    // An approval for another act opens nothing.
    assert!(core
        .void_ticket_line(
            TICKET.into(),
            LINE.into(),
            None,
            Some(approval("orders.void"))
        )
        .await
        .is_err());

    // A manager's approval for it: queued, and the envelope carries it.
    core.void_ticket_line(
        TICKET.into(),
        LINE.into(),
        None,
        Some(approval("tickets.void")),
    )
    .await
    .unwrap();
    let item = queued(&core, "void_ticket_line").pop().unwrap();
    let (env, _) = core.replay_envelope(&item).ok().unwrap();
    assert_eq!(env["op"], "void_ticket_line");
    assert_eq!(env["approval"]["capability"], "tickets.void");
    assert_eq!(env["approval"]["approver_id"], MANAGER);
    assert_eq!(env["approval"]["token"], "v1.payload.mac");

    // Held outright: no approval needed, none sent.
    sign_in(&core, TELLER, &["tickets.void"]);
    core.void_ticket(TICKET.into(), None, None).await.unwrap();
    let item = queued(&core, "void_ticket").pop().unwrap();
    let (env, _) = core.replay_envelope(&item).ok().unwrap();
    assert!(env.get("approval").is_none());
}

// ── CORE-W2-3 ───────────────────────────────────────────────────────────────

/// A dead 450.00 cash sale.
fn dead_sale(core: &MadarCore) -> String {
    let id = "00000000-0000-0000-0000-00000000d5a1".to_string();
    let seq = core
        .store
        .enqueue(&store::NewOutboxOp {
            id: id.clone(),
            op_type: "create_order".into(),
            idempotency_key: id.clone(),
            payload: serde_json::json!({ "request": { "branch_id": BRANCH, "total_amount": 45000,
                                                       "payment_method": "cash", "items": [] } })
            .to_string(),
            event_at: "2026-12-11T09:00:00Z".into(),
            user_id: Some(TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    core.store.mark_dead(seq, "the till was closed").unwrap();
    id
}

#[test]
fn a_refused_sale_is_thrown_away_only_with_a_manager_and_the_owner_is_told() {
    let core = core();
    sign_in(&core, TELLER, &["orders.create", "orders.void"]);
    let id = dead_sale(&core);
    assert_eq!(core.decide_discard(id.clone()).outcome, "needs_approval");
    let e = core.discard_outbox_item(id.clone(), None).unwrap_err();
    assert!(
        matches!(e, crate::error::CoreError::Forbidden { .. }),
        "{e:?}"
    );
    assert_eq!(queued(&core, "create_order").len(), 1, "the sale stays");
    assert!(queued(&core, "record_discard").is_empty());

    // With the manager's approval: gone from the till, and a record queued.
    assert!(core
        .discard_outbox_item(id.clone(), Some(approval("approvals.review")))
        .unwrap());
    assert!(queued(&core, "create_order").is_empty());
    let rec = queued(&core, "record_discard")
        .pop()
        .expect("the owner's record");
    let (env, _) = core.replay_envelope(&rec).ok().unwrap();
    assert_eq!(env["op"], "record_discard");
    assert_eq!(env["teller_id"], TELLER);
    assert_eq!(env["branch_id"], BRANCH);
    assert_eq!(env["request"]["op_type"], "create_order");
    assert_eq!(env["request"]["amount_minor"], 45000);
    assert_eq!(env["request"]["last_error"], "the till was closed");
    assert_eq!(env["approval"]["approver_id"], MANAGER);
}

#[test]
fn a_dead_non_money_op_is_thrown_away_as_before() {
    let core = core();
    sign_in(&core, TELLER, &[]);
    let seq = core
        .store
        .enqueue(&store::NewOutboxOp {
            id: "bump-1".into(),
            op_type: "bump_kitchen".into(),
            idempotency_key: "bump-1".into(),
            payload: "{}".into(),
            event_at: "2026-12-11T09:00:00Z".into(),
            user_id: Some(TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    core.store.mark_dead(seq, "gone").unwrap();
    assert_eq!(core.decide_discard("bump-1".into()).outcome, "allow");
    assert!(core.discard_outbox_item("bump-1".into(), None).unwrap());
    assert!(queued(&core, "record_discard").is_empty());
}

// ── AUTH-3 / CORE-W2-4: the offline list and the offline wait ───────────────

/// The vector's per-device verifier for TELLER (PIN 1234, credential `cred-1`).
fn v2_bundle(core: &MadarCore) {
    core.store
        .kv_put(
            crate::session::BUNDLE_KEY,
            &serde_json::json!({
                "org_id": ORG, "generated_at": "2026-12-11T09:00:00Z",
                "lan_secret": "", "branch_id": BRANCH,
                "lan_branch_key": "aa".repeat(32),
                "tellers": [{ "user_id": TELLER, "name": "Tamer", "role": "teller", "is_active": true,
                              "offline_pin_hash": null,
                              "offline_pin_v2": {
                                  "pre": "$argon2id$v=19$m=19456,t=2,p=1$bWFkYXItc2hhcmVkLXBpbg",
                                  "phc": "$argon2id$v=19$m=19456,t=1,p=1$djItdGVzdC1zYWx0LTE2Yg$BD+DSUKFuB3tZLNr85RMV+2r8LIUjdgznABIhJAXj6E"
                              } }]
            })
            .to_string(),
        )
        .unwrap();
}

#[test]
fn the_device_verifier_unlocks_only_on_the_device_that_holds_its_credential() {
    let core = core();
    v2_bundle(&core);
    // No credential here: the list is useless.
    assert!(core
        .unlock_offline(String::new(), "1234".into(), BRANCH.into())
        .is_err());
    core.store
        .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-1")
        .unwrap();
    let s = core
        .unlock_offline(String::new(), "1234".into(), BRANCH.into())
        .unwrap();
    assert_eq!(s.user_id, TELLER);
    // The branch's own LAN key, as the server sent it.
    assert_eq!(core.lan_key(BRANCH), Some(vec![0xaa; 32]));
}

#[test]
fn going_offline_does_not_skip_the_wrong_pin_wait() {
    let core = core();
    v2_bundle(&core);
    core.store
        .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-1")
        .unwrap();
    for _ in 0..5 {
        assert!(core
            .unlock_offline("Tamer".into(), "0000".into(), BRANCH.into())
            .is_err());
    }
    // Now even the right PIN waits, with the countdown the pad already shows.
    let e = core
        .unlock_offline("Tamer".into(), "1234".into(), BRANCH.into())
        .unwrap_err();
    assert!(crate::net::pin_throttle_seconds(&e).is_some(), "{e:?}");
    assert!(core.pin_wait_seconds() > 0);
    // A manager's PIN checked offline counts and waits the same way.
    sign_in(&core, TELLER, &[]);
    assert!(core
        .approve_act("1234".into(), "orders.void".into(), None, None, Some(false))
        .is_err());
}

#[test]
fn an_old_servers_bundle_keeps_working_and_derives_the_same_lan_key() {
    let core = core();
    let secret = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff";
    core.store
        .kv_put(
            crate::session::BUNDLE_KEY,
            &serde_json::json!({ "org_id": ORG, "generated_at": "2026-12-11T09:00:00Z",
                                 "lan_secret": secret, "tellers": [] })
            .to_string(),
        )
        .unwrap();
    assert_eq!(
        core.lan_key(BRANCH),
        Some(crate::lan::branch_key(secret, BRANCH))
    );
}

// ── AUTH-8: the server's signed approval ────────────────────────────────────

/// A server that answers `POST /auth/approver` with `body` and remembers the
/// request it got.
fn approver_server(body: &'static str) -> (String, Arc<std::sync::Mutex<String>>) {
    use std::io::{Read, Write};
    let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", l.local_addr().unwrap());
    let seen = Arc::new(std::sync::Mutex::new(String::new()));
    let keep = seen.clone();
    std::thread::spawn(move || {
        for mut c in l.incoming().flatten() {
            let mut buf = vec![0u8; 16384];
            let mut got = Vec::new();
            while let Ok(k) = c.read(&mut buf) {
                if k == 0 {
                    break;
                }
                got.extend_from_slice(&buf[..k]);
                let text = String::from_utf8_lossy(&got).to_string();
                if let Some(h) = text.find("\r\n\r\n") {
                    let len = text[..h]
                        .lines()
                        .find_map(|l| {
                            l.to_ascii_lowercase()
                                .strip_prefix("content-length:")
                                .map(|v| v.trim().parse::<usize>().unwrap_or(0))
                        })
                        .unwrap_or(0);
                    if got.len() >= h + 4 + len {
                        break;
                    }
                }
            }
            let text = String::from_utf8_lossy(&got).to_string();
            let (st, b) = if text.starts_with("POST /auth/approver") {
                *keep.lock().unwrap() = text.clone();
                (200, body)
            } else {
                (404, "{}")
            };
            let _ = write!(
                c,
                "HTTP/1.1 {st} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{b}",
                b.len()
            );
        }
    });
    (url, seen)
}

#[test]
fn online_the_approval_is_the_servers_signed_one_bound_to_the_act() {
    let (url, seen) = approver_server(
        r#"{"user_id":"00000000-0000-0000-0000-0000000000c3","name":"Mona",
            "approval_id":"00000000-0000-0000-0000-00000000a777","approval_token":"v1.abc.def",
            "expires_at":"2026-12-11T09:10:00Z"}"#,
    );
    let core = core_at(&url);
    sign_in(&core, TELLER, &[]);
    {
        let mut g = core.session.write().unwrap();
        g.as_mut().unwrap().snapshot.online = true;
    }
    let a = core
        .approve_ticket_void("482913".into(), TICKET.into(), Some(LINE.into()))
        .expect("the server approved it");
    assert_eq!(a.id, "00000000-0000-0000-0000-00000000a777");
    assert_eq!(a.token.as_deref(), Some("v1.abc.def"));
    assert_eq!(a.capability, "tickets.void");
    let asked = seen.lock().unwrap().clone();
    assert!(asked.contains(r#""capability":"tickets.void""#), "{asked}");
    assert!(
        asked.contains(&format!(r#""act":"line:{LINE}""#)),
        "{asked}"
    );
    assert!(
        asked.contains(&format!(r#""subject_user_id":"{TELLER}""#)),
        "{asked}"
    );
    assert_eq!(crate::approvals::approval_wire(&a)["token"], "v1.abc.def");
}

// ── The drawer and the opening cash ─────────────────────────────────────────

#[test]
fn the_open_drawer_button_is_recorded_for_the_owner() {
    let core = core();
    sign_in(&core, TELLER, &[]);
    assert!(
        core.record_drawer_open().is_err(),
        "no open till, nothing to record"
    );
    let till = "00000000-0000-0000-0000-0000000071a1";
    crate::till::save(
        &core.store,
        &crate::till::TillRecord {
            id: till.into(),
            branch_id: BRANCH.into(),
            teller_id: TELLER.into(),
            status: "open".into(),
            opened_at: "2026-12-11T08:00:00Z".into(),
            ..Default::default()
        },
    )
    .unwrap();
    crate::till::set_active_user(&core.store, Some(TELLER)).unwrap();
    core.record_drawer_open().unwrap();
    let item = queued(&core, "drawer_opened").pop().unwrap();
    let (env, _) = core.replay_envelope(&item).ok().unwrap();
    assert_eq!(env["op"], "drawer_opened");
    assert_eq!(env["till_id"], till);
    assert_eq!(env["teller_id"], TELLER);
    assert!(env["request"]["id"].is_string());
}

#[test]
fn a_reason_is_asked_against_a_declared_close_only() {
    let core = core();
    // Nothing known yet, or only the standard float: no carryover.
    assert_eq!(core.opening_cash_carryover_minor().unwrap(), None);
    crate::till::cache_opening_carryover(&core.store, None).unwrap();
    crate::till::cache_suggested_opening_cash(&core.store, 50000).unwrap();
    assert_eq!(core.opening_cash_carryover_minor().unwrap(), None);
    // A drawer closed at 0 IS a carryover (the server compares with it).
    crate::till::cache_opening_carryover(&core.store, Some(0)).unwrap();
    assert_eq!(core.opening_cash_carryover_minor().unwrap(), Some(0));
}

// ── AUTH-3: keying an old-way tablet, and the bundle only with its key ─────

/// The server half, in miniature: the credential route answers a manager, and
/// the bundle answers only a request carrying that credential.
async fn keying_server() -> crate::testkit::Stub {
    use crate::testkit::{Stub, StubResponse};
    Stub::start(|req| {
        if req.method == "POST" && req.path.starts_with("/devices/me/credential") {
            return Some(StubResponse::json(
                201,
                serde_json::json!({ "device_id": "d", "device_token": "cred-1" }),
            ));
        }
        if req.path.starts_with(&format!("/orgs/{ORG}/offline-auth-bundle")) {
            return Some(match req.header("x-madar-device-token").as_deref() {
                Some("cred-1") => StubResponse::json(
                    200,
                    serde_json::json!({ "org_id": ORG, "generated_at": "2026-12-11T09:00:00Z",
                                        "tellers": [], "lan_secret": "", "branch_id": BRANCH,
                                        "lan_branch_key": "bb".repeat(32) }),
                ),
                _ => StubResponse::json(
                    403,
                    serde_json::json!({ "code": "DEVICE_CREDENTIAL_REQUIRED", "error": "needs a manager" }),
                ),
            });
        }
        None
    })
    .await
}

fn snapshot_of(core: &MadarCore) -> SessionSnapshot {
    core.session
        .read()
        .unwrap()
        .as_ref()
        .unwrap()
        .snapshot
        .clone()
}

#[tokio::test]
async fn a_tellers_sign_in_cannot_key_the_tablet_and_offline_sign_in_says_so() {
    let stub = keying_server().await;
    let core = crate::testkit::online_core(&stub.base, "").await;
    sign_in(&core, TELLER, &["pos.sign_in"]);
    core.refresh_offline_bundle(ORG, &snapshot_of(&core)).await;
    assert!(
        stub.requests("/devices/me/credential").is_empty(),
        "a teller does not try"
    );
    assert!(core.offline_sign_in_needs_manager());
    // Whatever list the tablet held stays; nothing new was served.
    assert_ne!(core.lan_key(BRANCH), Some(vec![0xbb; 32]));
}

#[tokio::test]
async fn a_managers_sign_in_keys_the_tablet_and_the_bundle_follows() {
    let stub = keying_server().await;
    let core = crate::testkit::online_core(&stub.base, "").await;
    sign_in(&core, MANAGER, &["pos.sign_in", "branches.edit"]);
    core.refresh_offline_bundle(ORG, &snapshot_of(&core)).await;
    assert_eq!(stub.requests("/devices/me/credential").len(), 1);
    assert_eq!(core.device_credential().as_deref(), Some("cred-1"));
    assert!(!core.offline_sign_in_needs_manager());
    assert_eq!(core.lan_key(BRANCH), Some(vec![0xbb; 32]));
    // A replay now carries the till's word on who signed in on it.
    let seen = stub.requests("/orgs/");
    assert_eq!(
        seen.last()
            .unwrap()
            .header("x-madar-device-token")
            .as_deref(),
        Some("cred-1")
    );
}
