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
pub(crate) const MANAGER: &str = "00000000-0000-0000-0000-0000000000c3";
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
pub(crate) fn sign_in(core: &MadarCore, who: &str, caps: &[&str]) {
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
    let d = core.decide_ticket_void(TICKET.into(), Some(LINE.into()));
    assert_ne!(d.outcome, "allow");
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

/// A waiter's grant as every shop has it since 2026-12-28 (`own`, nothing
/// alone): a manager is asked for a bill and for a line, offline, and nothing
/// comes off before they answer. A cashier voids as before, and a limit the
/// owner sets in money is read from the bill on this device.
#[tokio::test]
async fn a_waiter_asks_a_manager_before_a_bill_comes_off() {
    let core = core();
    let limited = |l: Limits| {
        let mut g = core.session.write().unwrap();
        let grants = g.as_mut().unwrap().authz.as_mut().unwrap();
        grants.limits = [("tickets.void".to_string(), l)].into_iter().collect();
    };
    let bill = serde_json::json!({
        "id": TICKET, "branch_id": BRANCH, "status": "open", "opened_at": "2026-12-28T09:00:00Z",
        "opened_by": TELLER, "subtotal": 4000, "items": [
            {"id": LINE, "line": {"name": "Tea", "qty": 1}, "line_total": 800, "round_number": 1,
             "round_fired_at": "2026-12-28T09:00:00Z", "voided": false}
        ]
    });
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('open_ticket',?1,?2,1,?3)",
                rusqlite::params![TICKET, BRANCH, bill.to_string()],
            )?;
            Ok(())
        })
        .unwrap();
    sign_in(&core, TELLER, &["tickets.void"]);
    let line = || Some(LINE.to_string());

    limited(Limits {
        own: true,
        max_amount: Some(0),
        ..Default::default()
    });
    for item in [None, line()] {
        let d = core.decide_ticket_void(TICKET.into(), item);
        assert_eq!(d.outcome, "needs_approval");
        assert_eq!(d.reason, "A manager's PIN is needed to void this.");
    }
    // A bill this device does not hold: still asked, never let through.
    let d = core.decide_ticket_void("elsewhere".into(), None);
    assert_eq!(d.outcome, "needs_approval");
    assert!(core.void_ticket(TICKET.into(), None, None).await.is_err());
    assert!(core
        .void_ticket_line(TICKET.into(), LINE.into(), None, None)
        .await
        .is_err());
    assert!(queued(&core, "void_ticket").is_empty());
    assert!(queued(&core, "void_ticket_line").is_empty());

    // The owner lets waiters take off up to 10.00: the line, not the bill.
    limited(Limits {
        max_amount: Some(1000),
        ..Default::default()
    });
    let d = core.decide_ticket_void(TICKET.into(), line());
    assert_eq!(d.outcome, "allow");
    let d = core.decide_ticket_void(TICKET.into(), None);
    assert_eq!(d.outcome, "needs_approval");

    // No limit (a cashier, a manager): as before.
    limited(Limits::UNLIMITED);
    let d = core.decide_ticket_void(TICKET.into(), None);
    assert_eq!(d.outcome, "allow");
}

/// "A manager's PIN" (owner, 2026-12-28), with the internet off: a cashier, who
/// may void alone, approves no waiter's void; a manager does, also by a role the
/// owner made (its kind is what counts), and so does the owner. Any other act is
/// approved by whoever may do it, as before.
#[test]
fn offline_only_a_manager_or_the_owner_approves_a_waiters_void() {
    use argon2::password_hash::{PasswordHasher, SaltString};
    let hash = |pin: &str| {
        let salt = SaltString::encode_b64(b"0123456789abcdef").unwrap();
        argon2::Argon2::default()
            .hash_password(pin.as_bytes(), &salt)
            .unwrap()
            .to_string()
    };
    let core = core();
    sign_in(&core, TELLER, &["tickets.void"]);
    // PIN, the kinds the server's row names, the owner's mark, may approve.
    let people = [
        ("1111", serde_json::json!(["teller"]), false, false),
        (
            "2222",
            serde_json::json!(["waiter", "teller"]),
            false,
            false,
        ),
        ("3333", serde_json::json!(["branch_manager"]), false, true),
        ("4444", serde_json::json!(["org_admin"]), true, true),
        ("5555", serde_json::Value::Null, false, false),
    ];
    let id = |pin: &str| format!("00000000-0000-0000-0000-00000000{pin}");
    let bundle = serde_json::json!({
        "org_id": ORG, "generated_at": "2026-12-28T10:00:00Z", "lan_secret": "00",
        "tellers": people.iter().map(|(pin, ..)| serde_json::json!({
            "user_id": id(pin), "name": pin, "role": "teller", "is_active": true, "offline_pin_hash": hash(pin),
        })).collect::<Vec<_>>(),
    });
    core.store
        .kv_put(crate::session::BUNDLE_KEY, &bundle.to_string())
        .unwrap();
    for (pin, kinds, owner, _) in &people {
        let row = serde_json::json!({
            "id": id(pin), "role_kinds": kinds, "is_owner": owner,
            "capabilities": ["tickets.void", "orders.void", "pos.sign_in"],
        });
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                    rusqlite::params![BRANCH, id(pin), row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
    }
    for (pin, kinds, _, may) in &people {
        let got = core.approve_ticket_void((*pin).into(), TICKET.into(), None);
        assert_eq!(got.is_ok(), *may, "{kinds}: {got:?}");
        if let Err(e) = got {
            assert!(
                format!("{e:?}").contains("This needs a manager's approval."),
                "{e:?}"
            );
        }
        let sale = core.approve_act((*pin).into(), "orders.void".into(), None, None, Some(false));
        assert!(sale.is_ok(), "{kinds}: {sale:?}");
    }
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
    approver_server_by(move |_| (200, body))
}

/// [`approver_server`] answering each `POST /auth/approver` by its request
/// text (status, body).
fn approver_server_by(
    answer: impl Fn(&str) -> (u16, &'static str) + Send + 'static,
) -> (String, Arc<std::sync::Mutex<String>>) {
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
                answer(&text)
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
    // Nothing known yet: unknown, and the till asks for a reason (N3).
    assert!(core.opening_cash_carryover_minor().is_err());
    // Only the standard float: no carryover.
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
        let bundle = if crate::EDITION {
            "/auth/offline-bundle".to_string()
        } else {
            format!("/orgs/{ORG}/offline-auth-bundle")
        };
        if req.path.starts_with(&bundle) {
            // The edition's bundle is under `/auth/`.
            let answer = match req.header("x-madar-device-token").as_deref() {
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
            };
            return Some(answer.on_auth());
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

// ── Review round 1 ──────────────────────────────────────────────────────────

fn go_online(core: &MadarCore) {
    let mut g = core.session.write().unwrap();
    if let Some(s) = g.as_mut() {
        s.snapshot.online = true;
    }
}

/// S5: the bulk "clear with a manager PIN" asks the server whose PIN it is.
/// A PIN changed this morning (not yet on the device's list) works at once,
/// and the server's "no" is not counted as a wrong PIN on the device.
#[test]
fn the_bulk_clear_asks_the_server_and_its_no_is_not_a_device_miss() {
    let (url, _) = approver_server_by(|text| {
        if text.contains(r#""pin":"2468""#) {
            (
                200,
                r#"{"user_id":"00000000-0000-0000-0000-0000000000c3","name":"Mona"}"#,
            )
        } else {
            (401, r#"{"error":"Unauthorized: Invalid credentials"}"#)
        }
    });
    let core = core_at(&url);
    sign_in(&core, TELLER, &["pos.sign_in"]);
    go_online(&core);
    assert_eq!(
        core.whose_pin("2468").unwrap(),
        (MANAGER.to_string(), "Mona".to_string())
    );
    for _ in 0..8 {
        assert!(core.whose_pin("0000").is_err());
    }
    assert_eq!(
        core.pin_wait_seconds(),
        0,
        "the server's no is not a device miss"
    );
    // Offline, the device's list decides, and its misses do count.
    {
        let mut g = core.session.write().unwrap();
        g.as_mut().unwrap().snapshot.online = false;
    }
    core.store
        .kv_put(
            crate::session::BUNDLE_KEY,
            &serde_json::json!({ "org_id": ORG, "generated_at": "2026-12-11T09:00:00Z",
                                 "tellers": [], "lan_secret": "" })
            .to_string(),
        )
        .unwrap();
    for _ in 0..5 {
        assert!(core.whose_pin("0000").is_err());
    }
    assert!(core.pin_wait_seconds() > 0, "five wrong PINs checked here");
}

/// S2: the replay author rule's refusals are not "needs a manager": a
/// manager's approval is never applied to an unverified author, so filing
/// them there looped on PINs. Plainly dead, with words that say why.
#[test]
fn a_refusal_no_approval_lifts_is_dead_and_says_why() {
    use crate::{classify_send, CoreError, Idem, SendOutcome};
    for code in crate::NO_APPROVAL_LIFTS {
        let body = serde_json::json!({ "code": code, "error": "Forbidden: no" }).to_string();
        let e = crate::net::status_to_error(403, &body);
        assert!(
            matches!(classify_send(e, Idem::No, Some(code)), SendOutcome::Dead(_)),
            "{code} is dead, not refused for a capability"
        );
        for locale in ["en", "ar"] {
            let said = crate::outbox_words::refusal(locale, "void_order", 403, &body);
            assert!(
                said.contains(if locale == "en" {
                    "manager"
                } else {
                    "المدير"
                }),
                "{code} {locale}: {said}"
            );
        }
    }
    // Any other permission refusal still goes to the manager.
    let e = CoreError::Forbidden {
        resource: "api".into(),
        action: "no".into(),
    };
    assert!(matches!(
        classify_send(e, Idem::No, Some("FORBIDDEN")),
        SendOutcome::Refused(_)
    ));
}

/// S3: what the owner reads as thrown away is the sale's total, never the
/// approval's figure that sorts first on the payload.
#[test]
fn a_discard_names_the_sales_total_not_the_approvals_figure() {
    let approval = serde_json::json!({ "id": "a", "capability": "orders.discount",
        "approver_id": MANAGER, "approver_name": "Mona", "amount_minor": 3000, "value_minor": 3000 });
    let sale = serde_json::json!({ "approval": approval,
        "request": { "total_amount": 45000, "discount_amount": 3000, "subtotal": 48000 } });
    assert_eq!(
        crate::discard_amount("create_order", &sale.to_string()),
        Some(45000)
    );
    assert_eq!(
        crate::discard_amount("settle_open_ticket", &sale.to_string()),
        Some(45000)
    );
    let refund = serde_json::json!({ "approval": approval, "request": { "amount": 5000 } });
    assert_eq!(
        crate::discard_amount("refund_order", &refund.to_string()),
        Some(5000)
    );
    let close =
        serde_json::json!({ "till_id": "t", "request": { "closing_cash_declared": 120000 } });
    assert_eq!(
        crate::discard_amount("close_till", &close.to_string()),
        Some(120000)
    );
    let mirror = serde_json::json!({ "op": "refund_order", "teller_id": TELLER, "request": { "amount": 700 },
        "approval": { "amount_minor": 1 } });
    assert_eq!(
        crate::discard_amount("lan_mirror", &mirror.to_string()),
        Some(700)
    );
    // A waste names no amount of its own: none, rather than the approval's.
    let waste = serde_json::json!({ "approval": approval, "request": { "lines": [] } });
    assert_eq!(
        crate::discard_amount("record_waste", &waste.to_string()),
        None
    );
}

/// N6: throwing away an undeliverable discard notice is still a manager's
/// act, but it queues no notice of itself (which would die the same way).
#[test]
fn throwing_away_a_dead_discard_notice_does_not_chain() {
    let core = core();
    sign_in(&core, TELLER, &["orders.create", "orders.void"]);
    let sale = dead_sale(&core);
    core.discard_outbox_item(sale, Some(approval("approvals.review")))
        .unwrap();
    let notice = queued(&core, "record_discard").pop().unwrap();
    core.store
        .mark_dead(notice.seq, "the server does not know this op")
        .unwrap();
    assert!(
        core.discard_outbox_item(notice.id.clone(), None).is_err(),
        "still a manager's act"
    );
    assert!(core
        .discard_outbox_item(notice.id, Some(approval("approvals.review")))
        .unwrap());
    assert!(
        queued(&core, "record_discard").is_empty(),
        "no notice of the notice"
    );
}

/// S6: a peer's op is relayed under this till's credential only for someone
/// on this device's people list.
#[test]
fn a_peer_frame_is_relayed_only_for_someone_on_this_tills_list() {
    let core = core();
    let frame = |who: &str| {
        serde_json::json!({ "op": "void_order", "teller_id": who, "order_id": "o" }).to_string()
    };
    assert!(
        !crate::relays_for(&core.store, &frame(TELLER)),
        "no list on the device: nobody"
    );
    core.store
        .kv_put(
            crate::session::BUNDLE_KEY,
            &serde_json::json!({ "org_id": ORG, "generated_at": "2026-12-11T09:00:00Z", "lan_secret": "",
                "tellers": [{ "user_id": TELLER, "name": "Sara", "role": "teller", "is_active": true,
                              "offline_pin_hash": null }] })
            .to_string(),
        )
        .unwrap();
    assert!(crate::relays_for(&core.store, &frame(TELLER)));
    assert!(
        !crate::relays_for(&core.store, &frame(MANAGER)),
        "someone not on the list"
    );
    assert!(
        !crate::relays_for(&core.store, "{\"op\":\"void_order\"}"),
        "nobody named"
    );
}

/// N3: the carryover is read from the till rows whatever is queued (a queued
/// op used to leave it stale, and a stale "none" asked no reason).
#[tokio::test]
async fn the_carryover_follows_the_rows_with_a_backlog_queued() {
    let core = crate::testkit::online_core("http://127.0.0.1:1", "").await;
    let b = crate::testkit::BRANCH;
    core.store
        .kv_put(
            &format!("{}{b}", crate::sync_pull::K_LAST_FULL),
            "2026-12-11T08:00:00Z",
        )
        .unwrap();
    let raw = serde_json::json!({ "id": "t-closed", "branch_id": b, "teller_id": crate::testkit::TELLER,
        "status": "closed", "opening_cash": 1000, "closing_cash_declared": 0,
        "opened_at": "2026-12-11T06:00:00Z", "closed_at": "2026-12-11T07:00:00Z" });
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "INSERT INTO ledger_tills (id, branch_id, teller_id, status, opened_at, closed_at, raw, origin,
                                           local_updated_at)
                 VALUES ('t-closed', ?1, ?2, 'closed', '2026-12-11T06:00:00Z', '2026-12-11T07:00:00Z', ?3, 'server', 0)",
                rusqlite::params![b, crate::testkit::TELLER, raw.to_string()],
            )?)
        })
        .unwrap();
    core.store
        .enqueue(&store::NewOutboxOp {
            id: "queued".into(),
            op_type: "cash_movement".into(),
            idempotency_key: "queued".into(),
            payload: "{}".into(),
            event_at: "2026-12-11T09:00:00Z".into(),
            user_id: Some(crate::testkit::TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    let _ = core.refresh_till().await;
    assert_eq!(
        core.opening_cash_carryover_minor().unwrap(),
        Some(0),
        "closed at 0, backlog or not"
    );
}

/// N4: a bill void refused before the upgrade was stored wanting
/// `orders.void`; listed now, it asks for what this build sends it with.
#[test]
fn an_old_refused_bill_void_is_listed_with_todays_capability() {
    let core = core();
    sign_in(&core, TELLER, &[]);
    let seq = core
        .store
        .enqueue(&store::NewOutboxOp {
            id: "old-void".into(),
            op_type: "void_ticket".into(),
            idempotency_key: "old-void".into(),
            payload: serde_json::json!({ "ticket_id": TICKET, "reason": "x" }).to_string(),
            event_at: "2026-12-10T09:00:00Z".into(),
            user_id: Some(TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    core.store
        .mark_dead_refused(seq, "no", "orders.void")
        .unwrap();
    let items = core.pending_manager_actions().items;
    assert_eq!(items.len(), 1);
    assert_eq!(items[0].capability, "tickets.void");
}

/// N7: the flag list's approval (it carries the server's token) travels in a
/// header, never in the URL.
#[tokio::test]
async fn the_flag_lists_approval_is_a_header_not_the_url() {
    use crate::testkit::{Stub, StubResponse};
    let stub = Stub::start(|req| {
        req.path
            .starts_with("/authz/flags")
            .then(|| StubResponse::text(200, "[]"))
    })
    .await;
    let core = crate::testkit::online_core(&stub.base, "").await;
    let mut a = approval("approvals.review");
    a.token = Some("v1.secret.sig".into());
    core.pull_flags(Some(&a)).await.unwrap();
    let seen = stub.requests("/authz/flags");
    assert_eq!(seen.len(), 1);
    assert!(
        !seen[0].path.contains("approval"),
        "nothing in the URL: {}",
        seen[0].path
    );
    let header = seen[0].header("x-madar-approval").expect("the header");
    assert!(header.contains("v1.secret.sig"));
}

/// N8: a redirect to another origin is not followed, so the device
/// credential never reaches another host.
#[tokio::test]
async fn the_device_credential_does_not_follow_a_redirect_to_another_host() {
    use crate::testkit::{Stub, StubResponse};
    let other = Stub::start(|_| Some(StubResponse::json(200, serde_json::json!({})))).await;
    let to = format!("{}/sync/replay", other.base);
    let ours = Stub::start(move |req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| StubResponse::text(301, "").with_header("location", &to))
    })
    .await;
    let core = crate::testkit::online_core(&ours.base, "").await;
    let _ = core
        .api
        .post_json_seq_raw_with(
            "/sync/replay",
            &serde_json::json!({}),
            &[("X-Madar-Device-Token", "cred-1")],
        )
        .await;
    assert_eq!(ours.requests("/sync/replay").len(), 1);
    assert!(other.requests("/").is_empty(), "the other host saw nothing");
}

/// S4: the drawer opened with no till open here (closed from the dashboard
/// while the screen was up) still leaves a trace: it is filed under this
/// device's last till.
#[test]
fn a_drawer_opened_with_no_till_open_is_filed_under_this_devices_last_till() {
    let core = core();
    sign_in(&core, TELLER, &[]);
    let dev = core.lan_device_id();
    let closed = "00000000-0000-0000-0000-0000000071b2";
    for (id, device, opened) in [
        (closed, dev.as_str(), "2026-12-11T08:00:00Z"),
        (
            "00000000-0000-0000-0000-0000000071b3",
            "another-tablet",
            "2026-12-11T09:00:00Z",
        ),
    ] {
        crate::till::save(
            &core.store,
            &crate::till::TillRecord {
                id: id.into(),
                branch_id: BRANCH.into(),
                teller_id: TELLER.into(),
                status: "closed".into(),
                device_id: Some(device.into()),
                opened_at: opened.into(),
                ..Default::default()
            },
        )
        .unwrap();
    }
    core.record_drawer_open().unwrap();
    let item = queued(&core, "drawer_opened").pop().unwrap();
    let (env, _) = core.replay_envelope(&item).ok().unwrap();
    assert_eq!(
        env["till_id"], closed,
        "this device's till, not another tablet's"
    );
}

/// TILL-U4: a manager's approval kept with the cart covers the figures it
/// was given for, the server's token rule, and no more.
#[test]
fn a_kept_discount_approval_covers_only_the_figures_it_was_given_for() {
    use crate::discounts::approval_covers;
    let mut a = approval("orders.discount");
    a.amount_minor = Some(1000);
    a.percent_bps = Some(1000);
    let req = |amount: Option<i64>, percent: Option<i64>| {
        crate::discounts::discount_request(crate::discounts::KIND_PRESET, amount, percent).unwrap()
    };
    assert!(
        approval_covers(&a, &req(Some(1000), Some(1000))),
        "what it was given for"
    );
    assert!(
        approval_covers(&a, &req(Some(600), Some(1000))),
        "less is covered"
    );
    assert!(
        !approval_covers(&a, &req(Some(10000), Some(1000))),
        "10% of a cart ten times bigger"
    );
    assert!(
        !approval_covers(&a, &req(Some(1000), Some(8300))),
        "50.00 that became 83%"
    );
    let mut open = approval("orders.discount");
    open.amount_minor = None;
    open.percent_bps = None;
    assert!(
        approval_covers(&open, &req(Some(99999), Some(5000))),
        "a figure it names none of sets none"
    );
}

/// R3-S3 (server review round 3): an approval-carrying envelope names the
/// till that rang it, so a LAN peer relaying it keeps the approval.
#[test]
fn an_approval_carrying_envelope_names_its_till() {
    let core = core();
    sign_in(&core, TELLER, &["orders.create", "orders.void"]);
    let sale = dead_sale(&core);
    core.discard_outbox_item(sale, Some(approval("approvals.review")))
        .unwrap();
    let rec = queued(&core, "record_discard").pop().unwrap();
    let (env, _) = core.replay_envelope(&rec).ok().unwrap();
    assert_eq!(env["device_id"], core.lan_device_id());
}

// ── T1b ─────────────────────────────────────────────────────────────────────

/// T1b C0: a kitchen screen's bundle holds its branch's LAN key and nobody
/// (MadarRust serves a `kds` device exactly this shape). Its sign-in
/// (`device_sign_in` → `finish_login`) fetches it with the screen's own
/// credential; the relay then starts from the key, and no PIN opens anything.
#[tokio::test]
async fn a_kitchen_screen_reads_its_lan_key_from_a_bundle_with_nobody_on_it() {
    let stub = keying_server().await;
    let core = crate::testkit::online_core(&stub.base, "").await;
    core.store
        .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-1")
        .unwrap();
    sign_in(&core, "00000000-0000-0000-0000-0000000000d5", &[]);
    core.refresh_offline_bundle(ORG, &snapshot_of(&core)).await;
    assert!(
        stub.requests("/devices/me/credential").is_empty(),
        "the screen is keyed already"
    );
    assert_eq!(core.lan_key(BRANCH), Some(vec![0xbb; 32]));
    assert!(core
        .unlock_offline(String::new(), "1234".into(), BRANCH.into())
        .is_err());
}

/// A screen removed from its branch: the server no longer takes its key, and
/// answers its old session "not allowed" rather than "signed out". The people
/// on it go at once, and it is due for a new session, which sends it to setup.
#[tokio::test]
async fn a_removed_screen_keeps_nobody() {
    let stub = keying_server().await;
    let core = crate::testkit::online_core(&stub.base, "").await;
    core.store
        .kv_put(crate::K_DEVICE_CREDENTIAL, "a key of a removed screen")
        .unwrap();
    sign_in(&core, "00000000-0000-0000-0000-0000000000d5", &[]);
    core.store
        .kv_put(
            crate::session::BUNDLE_KEY,
            &serde_json::json!({ "org_id": ORG, "generated_at": "2026-12-28T10:00:00Z",
                "lan_secret": "", "tellers": [{ "user_id": MANAGER, "name": "Mona",
                "role": "branch_manager", "is_active": true, "offline_pin_hash": "$argon2id$x" }] })
            .to_string(),
        )
        .unwrap();
    assert!(core.holds_people());
    core.refresh_people().await;
    assert!(!core.holds_people());
    assert!(core.device_session_due());
}
