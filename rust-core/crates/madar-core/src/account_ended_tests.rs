//! P1 (2026-12-12): a manager removed or turned off the account of the person
//! signed in on this till. The server's 401 says so (`ACCOUNT_REMOVED` /
//! `ACCOUNT_INACTIVE`); the till signs them out with words, takes them off its
//! offline list, keeps every queued op for the next person and never parks the
//! queue behind a PIN that can no longer work. An older server's
//! `SESSION_REVOKED` keeps today's behaviour.

use std::sync::atomic::Ordering::Relaxed;

use madar_time::ext::*;

use serde_json::json;

use crate::testkit::{self, Stub, StubResponse, BRANCH, TELLER};

/// Unpadded base64url, to mint a token whose `sub` the core reads.
fn b64url(bytes: &[u8]) -> String {
    const A: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::new();
    for chunk in bytes.chunks(3) {
        let n = chunk
            .iter()
            .enumerate()
            .fold(0u32, |acc, (i, b)| acc | (u32::from(*b) << (16 - 8 * i)));
        for i in 0..=chunk.len() {
            out.push(A[((n >> (18 - 6 * i)) & 63) as usize] as char);
        }
    }
    out
}

/// A token for `sub` that runs for another hour (the core never checks the
/// signature; it reads `sub` and `exp` as hints).
fn token_of(sub: &str) -> String {
    let exp = madar_time::OffsetDateTime::now_utc().unix_timestamp() + 3600;
    format!(
        "hdr.{}.sig",
        b64url(json!({ "sub": sub, "exp": exp }).to_string().as_bytes())
    )
}

fn refused(code: &str) -> StubResponse {
    StubResponse::json(
        401,
        json!({ "error": "Your session has ended.", "code": code }),
    )
}

/// Sara is signed in on her own token, with a void she queued waiting to send
/// (queued straight into the outbox, so no background send races the test).
async fn sara_with_work(stub: &Stub) -> std::sync::Arc<crate::MadarCore> {
    let core = testkit::online_core(&stub.base, "").await;
    core.api.set_bearer(Some(token_of(TELLER)));
    core.set_online(true);
    let order = "00000000-0000-0000-0000-00000000a0e1";
    core.store
        .enqueue(&crate::store::NewOutboxOp {
            id: format!("{order}:void"),
            op_type: "void_order".into(),
            idempotency_key: format!("{order}:void"),
            payload: json!({ "order_id": order, "request": { "reason": "wrong_order" } })
                .to_string(),
            event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
            user_id: Some(TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    assert_eq!(core.sync_status().pending_outbox, 1, "work waiting to send");
    core
}

fn bundle_names(core: &crate::MadarCore) -> Vec<String> {
    let raw = core
        .store
        .kv_get(crate::session::BUNDLE_KEY)
        .unwrap()
        .unwrap_or_default();
    serde_json::from_str::<serde_json::Value>(&raw).unwrap()["tellers"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap_or_default().to_string())
        .collect()
}

#[tokio::test]
async fn a_removed_account_is_signed_out_with_words_and_its_work_kept_for_the_next_person() {
    let stub = Stub::start(|req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| refused("ACCOUNT_REMOVED"))
    })
    .await;
    let core = sara_with_work(&stub).await;
    let queued = core.sync_status().pending_outbox;

    core.drain_outbox().await.unwrap();

    assert!(
        core.current_session().is_none(),
        "Sara is signed out at once"
    );
    let words = core
        .signed_out_notice()
        .expect("the sign-in screen says why");
    assert!(
        words.contains("Sara") && words.contains("removed by a manager"),
        "{words}"
    );
    let status = core.sync_status();
    assert!(
        !status.auth_paused,
        "no PIN sheet, no queue parked behind it"
    );
    assert_eq!(
        status.pending_outbox, queued,
        "every queued op kept for the next person"
    );
    assert_eq!(status.dead_outbox, 0, "nothing dead-lettered");
    assert_eq!(
        core.pin_wait_seconds(),
        0,
        "nobody is charged a wrong-PIN wait"
    );
    assert!(
        !bundle_names(&core).contains(&"Sara".to_string()),
        "off the offline list at once"
    );
    assert!(
        core.unlock_offline("Sara".into(), "1234".into(), BRANCH.into())
            .is_err(),
        "she cannot sign in here again offline"
    );
    assert!(
        core.unlock_offline(String::new(), "1234".into(), BRANCH.into())
            .is_err(),
        "nor by her PIN alone"
    );
}

#[tokio::test]
async fn a_turned_off_account_heard_from_a_pull_is_signed_out_the_same_way() {
    let stub = Stub::start(|req| {
        req.path
            .starts_with("/sync/pull")
            .then(|| refused("ACCOUNT_INACTIVE"))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.api.set_bearer(Some(token_of(TELLER)));
    core.set_online(true);

    let _ = core.pull(false).await;

    assert!(core.current_session().is_none());
    let words = core.signed_out_notice().unwrap();
    assert!(
        words.contains("Sara") && words.contains("turned off by a manager"),
        "{words}"
    );
    assert!(!core.sync_status().auth_paused);
}

/// The next person signs in (here offline, against the list) and the notice
/// has done its job.
#[tokio::test]
async fn the_notice_lasts_until_someone_signs_in() {
    use argon2::password_hash::SaltString;
    use argon2::{Argon2, PasswordHasher};
    let stub = Stub::start(|req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| refused("ACCOUNT_REMOVED"))
    })
    .await;
    let core = sara_with_work(&stub).await;
    // Omar is on the list too.
    let raw = core
        .store
        .kv_get(crate::session::BUNDLE_KEY)
        .unwrap()
        .unwrap();
    let mut bundle: serde_json::Value = serde_json::from_str(&raw).unwrap();
    let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
    let phc = Argon2::default()
        .hash_password(b"5678", &salt)
        .unwrap()
        .to_string();
    bundle["tellers"].as_array_mut().unwrap().push(json!({
        "user_id": "00000000-0000-0000-0000-0000000000cc", "name": "Omar",
        "role": "teller", "is_active": true, "offline_pin_hash": phc,
    }));
    core.store
        .kv_put(crate::session::BUNDLE_KEY, &bundle.to_string())
        .unwrap();

    core.drain_outbox().await.unwrap();
    assert!(core.signed_out_notice().is_some());
    assert_eq!(bundle_names(&core), ["Omar"], "only Sara left the list");

    core.set_online(false);
    core.unlock_offline("Omar".into(), "5678".into(), BRANCH.into())
        .expect("Omar signs in");
    assert!(core.signed_out_notice().is_none(), "read and done");
}

/// A BORROWED token (another person's, flushing Sara's offline backlog) whose
/// owner was removed: Sara stays signed in, the borrowed token is dropped and
/// she is asked to sign in under her own account, as for any refused borrowed
/// token. An older server's SESSION_REVOKED on her own token: unchanged.
#[tokio::test]
async fn only_the_signed_in_persons_own_removed_account_signs_them_out() {
    let stub = Stub::start(|req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| refused("ACCOUNT_REMOVED"))
    })
    .await;
    let core = sara_with_work(&stub).await;
    core.api
        .set_bearer(Some(token_of("00000000-0000-0000-0000-0000000000cc")));
    core.borrowed_token.store(true, Relaxed);

    core.drain_outbox().await.unwrap();

    assert_eq!(
        core.current_session().map(|s| s.user_id),
        Some(TELLER.to_string())
    );
    assert!(core.signed_out_notice().is_none());
    assert!(!core.api.has_bearer(), "the borrowed token is dropped");
    assert!(
        core.auth_paused.load(Relaxed),
        "Sara signs in under her own account"
    );

    let old = Stub::start(|req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| refused("SESSION_REVOKED"))
    })
    .await;
    let core = sara_with_work(&old).await;
    core.drain_outbox().await.unwrap();
    assert_eq!(
        core.current_session().map(|s| s.user_id),
        Some(TELLER.to_string()),
        "an older server: as today"
    );
    assert!(
        core.auth_paused.load(Relaxed),
        "the queue parks for her sign-in, as today"
    );
    assert!(core.signed_out_notice().is_none());
    assert!(bundle_names(&core).contains(&"Sara".to_string()));
}

/// A STALE token cannot say the account is gone (an expired token is refused
/// before the session is looked at), so the till asks Sara for her PIN as
/// ever. The server answers her right PIN with the account-ended code: she is
/// signed out with words there and then, not left on the sheet.
#[tokio::test]
async fn a_removed_persons_pin_at_the_resign_in_sheet_signs_them_out() {
    // Armed after the test core's own (offline) sign-in.
    let armed = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let arm = armed.clone();
    let stub = Stub::start(move |req| {
        (arm.load(Relaxed) && req.path.starts_with("/auth/login"))
            .then(|| refused("ACCOUNT_REMOVED").on_auth())
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_online(true);
    armed.store(true, Relaxed);
    let err = core
        .login(crate::session::LoginRequest {
            mode: crate::session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some(BRANCH.into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .expect_err("refused");
    assert_eq!(
        crate::net::account_ended_code(&err),
        Some("ACCOUNT_REMOVED")
    );
    assert!(
        core.current_session().is_none(),
        "signed out there and then"
    );
    assert!(core.signed_out_notice().unwrap().contains("Sara"));
    assert!(!bundle_names(&core).contains(&"Sara".to_string()));
    assert!(!core.sync_status().auth_paused);
}

// ── P1 review round ─────────────────────────────────────────────────────────

/// Omar is on the list too, with PIN 5678.
fn add_omar(core: &crate::MadarCore) {
    use argon2::password_hash::SaltString;
    use argon2::{Argon2, PasswordHasher};
    let raw = core
        .store
        .kv_get(crate::session::BUNDLE_KEY)
        .unwrap()
        .unwrap();
    let mut bundle: serde_json::Value = serde_json::from_str(&raw).unwrap();
    let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
    let phc = Argon2::default()
        .hash_password(b"5678", &salt)
        .unwrap()
        .to_string();
    bundle["tellers"].as_array_mut().unwrap().push(json!({
        "user_id": OMAR, "name": "Omar",
        "role": "teller", "is_active": true, "offline_pin_hash": phc,
    }));
    core.store
        .kv_put(crate::session::BUNDLE_KEY, &bundle.to_string())
        .unwrap();
}

const OMAR: &str = "00000000-0000-0000-0000-0000000000cc";

fn pin_login(name: Option<&str>, pin: &str) -> crate::session::LoginRequest {
    crate::session::LoginRequest {
        mode: crate::session::LoginMode::Pin,
        name: name.map(str::to_string),
        pin: Some(pin.into()),
        branch_id: Some(BRANCH.into()),
        email: None,
        password: None,
        org_id: None,
    }
}

/// A stub that answers sign-in with `code` once armed (after the test core's
/// own offline sign-in).
async fn refusing_sign_in(
    code: &'static str,
) -> (Stub, std::sync::Arc<std::sync::atomic::AtomicBool>) {
    let armed = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let arm = armed.clone();
    let stub = Stub::start(move |req| {
        (arm.load(Relaxed) && req.path.starts_with("/auth/login")).then(|| refused(code).on_auth())
    })
    .await;
    (stub, armed)
}

/// Review S2: the server answers Sara's PIN, typed on the sign-in screen
/// (nobody signed in, PIN alone), with "account removed". She leaves this
/// till's offline list at once: turning the Wi-Fi off and typing it again does
/// not sign her in.
#[tokio::test]
async fn a_removed_pin_on_the_sign_in_screen_takes_them_off_the_offline_list() {
    let (stub, armed) = refusing_sign_in("ACCOUNT_REMOVED").await;
    let core = testkit::online_core(&stub.base, "").await;
    add_omar(&core);
    core.logout(false).unwrap();
    core.set_online(true);
    armed.store(true, Relaxed);
    let err = core
        .login(pin_login(None, "1234"))
        .await
        .expect_err("refused");
    assert_eq!(
        crate::net::account_ended_code(&err),
        Some("ACCOUNT_REMOVED")
    );
    assert_eq!(
        bundle_names(&core),
        ["Omar"],
        "Sara is off the list, Omar stays"
    );
    assert!(core
        .unlock_offline(String::new(), "1234".into(), BRANCH.into())
        .is_err());
    assert!(core
        .unlock_offline("Omar".into(), "5678".into(), BRANCH.into())
        .is_ok());
}

/// Review N2: the answer is about a NAMESAKE or someone else entirely (Omar,
/// removed, typed into Sara's re-sign-in sheet): Sara stays signed in; Omar
/// leaves the list.
#[tokio::test]
async fn an_account_ended_answer_about_someone_else_never_signs_out_the_person_here() {
    let (stub, armed) = refusing_sign_in("ACCOUNT_REMOVED").await;
    let core = testkit::online_core(&stub.base, "").await;
    add_omar(&core);
    core.set_online(true);
    armed.store(true, Relaxed);
    let _ = core
        .login(pin_login(Some("Omar"), "5678"))
        .await
        .expect_err("refused");
    assert_eq!(
        core.current_session().map(|s| s.user_id),
        Some(TELLER.to_string())
    );
    assert!(core.signed_out_notice().is_none());
    assert_eq!(bundle_names(&core), ["Sara"]);
}

/// Review N1/N3: a refusal is judged against the token it was sent with. One
/// of someone else's (in flight across a sign-in, or borrowed) never signs out
/// the person here; its owner leaves the list.
#[tokio::test]
async fn a_refusal_of_someone_elses_token_never_signs_out_the_person_here() {
    let stub = Stub::start(|_| None).await;
    let core = testkit::online_core(&stub.base, "").await;
    add_omar(&core);
    core.api.set_bearer(Some(token_of(TELLER)));
    assert!(!core.account_ended("ACCOUNT_REMOVED", Some(&token_of(OMAR))));
    assert_eq!(
        core.current_session().map(|s| s.user_id),
        Some(TELLER.to_string())
    );
    assert_eq!(
        bundle_names(&core),
        ["Sara"],
        "Omar's account is gone: off the list"
    );
    assert!(
        core.account_ended("ACCOUNT_REMOVED", Some(&token_of(TELLER))),
        "her own: signed out"
    );
    assert!(core.current_session().is_none());
}

/// Review S5: a manager's force-close never refuses for ever. A record of the
/// till the server refused is named, with what to do; once it is dealt with
/// (here discarded), the close goes ahead.
#[tokio::test]
async fn a_force_close_names_the_stuck_record_then_goes_ahead() {
    let stub = Stub::start(|req| {
        req.path
            .contains("/force-close")
            .then(|| StubResponse::json(200, json!({ "ok": true })))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.api.set_bearer(Some(token_of(TELLER)));
    core.set_online(true);
    {
        let mut g = core.session.write().unwrap();
        if let Some(s) = g.as_mut() {
            s.snapshot.online = true;
        }
    }
    let till = "00000000-0000-0000-0000-00000000c105";
    let seq = core
        .store
        .enqueue(&crate::store::NewOutboxOp {
            id: "mona-void".into(),
            op_type: "void_order".into(),
            idempotency_key: "mona-void".into(),
            payload: "{}".into(),
            event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
            till_id: Some(till.into()),
            ..Default::default()
        })
        .unwrap();
    core.store.mark_dead(seq, "order not found").unwrap();
    match core
        .force_close_till(till.into(), "Mona's drawer".into())
        .await
    {
        Err(crate::error::CoreError::Forbidden { resource, action }) => {
            assert_eq!(resource, "TILL_STUCK");
            assert!(
                action.contains("Void sale") && action.contains("order not found"),
                "{action}"
            );
            assert!(action.contains("Sync"), "{action}");
        }
        other => panic!("expected the stuck record named, got {other:?}"),
    }
    assert!(stub.requests("/tills").is_empty(), "nothing closed yet");
    assert!(core.store.discard_dead("mona-void").unwrap());
    // Dealt with: the close goes to the server (the stub's answer is not a
    // whole till, which is beside the point here).
    let _ = core
        .force_close_till(till.into(), "Mona's drawer".into())
        .await;
    assert_eq!(stub.requests("/tills").len(), 1, "the close went ahead");
}

/// Re-check: a refused record with no reason on record is named in real
/// words (no empty "()"), and one found down a chain of dependencies across
/// tills is named too, never left as "still sending" for ever.
#[tokio::test]
async fn a_force_close_names_a_stuck_root_down_a_chain_in_real_words() {
    let stub = Stub::start(|_| None).await;
    let core = testkit::online_core(&stub.base, "").await;
    core.api.set_bearer(Some(token_of(TELLER)));
    core.set_online(true);
    {
        let mut g = core.session.write().unwrap();
        if let Some(s) = g.as_mut() {
            s.snapshot.online = true;
        }
    }
    let till = "00000000-0000-0000-0000-00000000c105";
    let other = "00000000-0000-0000-0000-00000000c106";
    let op = |id: &str, ty: &str, till_id: &str, dep: Option<i64>| crate::store::NewOutboxOp {
        id: id.into(),
        op_type: ty.into(),
        idempotency_key: id.into(),
        payload: "{}".into(),
        event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
        till_id: Some(till_id.into()),
        depends_on_seq: dep,
        ..Default::default()
    };
    // The root: refused, with no reason on record, on ANOTHER till.
    let root = core
        .store
        .enqueue(&op("root-sale", "create_order", other, None))
        .unwrap();
    core.store.mark_dead(root, "").unwrap();
    // A void on that till behind it, and this till's refund behind the void.
    let mid = core
        .store
        .enqueue(&op("mid-void", "void_order", other, Some(root)))
        .unwrap();
    core.store
        .enqueue(&op("my-refund", "refund_order", till, Some(mid)))
        .unwrap();
    match core.force_close_till(till.into(), "drawer".into()).await {
        Err(crate::error::CoreError::Forbidden { resource, action }) => {
            assert_eq!(resource, "TILL_STUCK");
            assert!(action.contains("Sale"), "the root is named: {action}");
            assert!(!action.contains("()"), "no empty reason: {action}");
            assert!(action.contains("Sync"), "{action}");
        }
        other => panic!("expected the stuck root named, got {other:?}"),
    }
}

// ── A PIN the server answered (the rest of the sign-in is extra) ────────────

fn omar_types(pin: &str) -> crate::session::LoginRequest {
    crate::session::LoginRequest {
        mode: crate::session::LoginMode::Pin,
        name: None,
        pin: Some(pin.into()),
        branch_id: Some(BRANCH.into()),
        email: None,
        password: None,
        org_id: None,
    }
}

/// Someone new to this till, on a line so slow that nothing after the sign-in
/// itself is answered: he is signed in, on his own session, with the rights
/// this till has heard of. He is never judged by a list he is not on yet.
#[tokio::test]
async fn a_pin_the_server_accepted_signs_in_however_slow_the_rest_is() {
    let token = token_of(OMAR);
    let answer = json!({
        "token": token, "currency_code": "EGP", "tax_rate": 0.14,
        "tax_policy": { "tax_rate": 0.14, "tax_inclusive": false, "service_charge_rate": 0.0, "service_charge_taxable": true },
        "user": { "id": OMAR, "org_id": testkit::ORG, "branch_id": BRANCH, "name": "Omar", "role": "teller", "is_active": true }
    });
    let stub = Stub::start(move |req| match req.path.as_str() {
        "/auth/login" if req.json()["pin"] == "5678" => {
            Some(StubResponse::json(200, answer.clone()).on_auth())
        }
        "/auth/login" => None,
        _ => Some(StubResponse::text(404, "").after_ms(60_000).on_auth()),
    })
    .await;
    let core = testkit::offline_core(&stub.base, "").await;
    core.logout(false).unwrap();
    let row =
        json!({ "id": OMAR, "name": "Omar", "permissions": [], "capabilities": ["till.open"] });
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                rusqlite::params![BRANCH, OMAR, row.to_string()],
            )?;
            Ok(())
        })
        .unwrap();

    let got = core
        .sign_in(omar_types("5678"))
        .await
        .expect("the server let him in");
    assert_eq!(
        (got.user_id.as_str(), got.display_name.as_str()),
        (OMAR, "Omar")
    );
    assert!(core.can("till.open".into()));
    let saved = core.session.read().unwrap().as_ref().unwrap().token.clone();
    assert_eq!(saved, Some(token), "his own session, not an offline unlock");
}

/// A wrong PIN is said online as it is offline: the app has words for that
/// one in both languages.
#[tokio::test]
async fn a_wrong_pin_online_is_the_same_refusal_as_offline() {
    let stub = Stub::start(|req| {
        (req.path == "/auth/login" && req.json()["pin"] == "9999").then(|| {
            StubResponse::json(401, json!({ "error": "Unauthorized: Invalid credentials" }))
                .on_auth()
        })
    })
    .await;
    let core = testkit::offline_core(&stub.base, "").await;
    let e = core.sign_in(omar_types("9999")).await.unwrap_err();
    assert!(
        matches!(&e, crate::error::CoreError::Unauthenticated { detail }
            if detail == crate::session::PIN_NOT_RECOGNIZED),
        "{e:?}"
    );
}

/// The owner corrects the name of someone signed in here: the till takes it
/// from their row, so the "sign in again" sheet, which sends the name with the
/// PIN, sends the one the server knows. An older server's row (no grants) too.
#[tokio::test]
async fn a_corrected_name_reaches_the_person_signed_in() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    for (row, name) in [
        (
            json!({ "id": TELLER, "name": "Sara Ali", "permissions": [] }),
            "Sara Ali",
        ),
        (json!({ "id": TELLER, "name": "Sara Adel" }), "Sara Adel"),
        (json!({ "id": TELLER, "name": " " }), "Sara Adel"),
    ] {
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                    rusqlite::params![BRANCH, TELLER, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
        core.adopt_feed_permissions(BRANCH);
        assert_eq!(core.current_session().unwrap().display_name, name);
    }
}
