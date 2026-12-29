
// ── A bill made here that the till will not charge (settle_race) ─────────────

/// What became of the bill's own send: `gone` when it left the queue.
fn sent_as(core: &MadarCore, bill: &str) -> String {
    let rows = core.list_outbox().unwrap();
    let row = rows.into_iter().find(|i| i.id == bill);
    row.map_or("gone".into(), |i| format!("{} {:?}", i.status, i.last_error))
}

fn said(r: &Result<Option<String>, crate::CoreError>) -> String {
    match r {
        Ok(_) => "charged".into(),
        Err(crate::CoreError::Validation { field, .. }) => field.clone(),
        Err(e) => format!("{e:?}"),
    }
}

/// The steps of the test that failed, with the server it had: 404 to all.
/// `early`: the till counts as online before the bill is made.
async fn as_it_failed(early: bool) -> String {
    let stub = Stub::start(|_| None).await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_device_branch(testkit::BRANCH.into(), Some("Garden".into()))
        .unwrap();
    core.store
        .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-1")
        .unwrap();
    core.set_manual_scheduling(true);
    crate::offline_b_tests::seed_methods(&core);
    let till = core.open_till(0, None).await.unwrap().till.unwrap().id;
    if early {
        core.set_online(true);
    }
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 5_000)
        .unwrap();
    let online = core.current_session().unwrap().online;
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    let row = sent_as(&core, &bill);
    let r = charge(&core, &bill, &till, CASH, None, None).await;
    format!("online_at_fire={online} row={row} settle={}", said(&r))
}

#[tokio::test(flavor = "multi_thread")]
async fn settle_race_1_as_it_failed() {
    let mut seen: std::collections::BTreeMap<String, usize> = Default::default();
    for _ in 0..40 {
        let all = (0..6).map(|_| tokio::spawn(as_it_failed(false)));
        for t in all.collect::<Vec<_>>() {
            *seen.entry(t.await.unwrap()).or_default() += 1;
        }
    }
    for (what, n) in &seen {
        println!("PROOF 1 natural x{n}: {what}");
    }
    for _ in 0..5 {
        println!("PROOF 1 online first: {}", as_it_failed(true).await);
    }
}

/// A server that keeps bills as the real one does, slow, on a poor line.
async fn one_evening(seed: u64) -> String {
    let world = Arc::new(World::default());
    world.up.store(true, SeqCst);
    let (w, n) = (world.clone(), AtomicI64::new(seed as i64));
    let stub = Stub::start(move |r| {
        let k = n.fetch_add(7, SeqCst).unsigned_abs();
        w.handle(r).map(|a| a.after_ms(k * 37 % 400))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    crate::offline_b_tests::seed_methods(&core);
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH),
            "1",
        )
        .unwrap();
    world.seq.store(1, SeqCst);
    let kind = seed % 6;
    core.set_online(kind != 0);
    let till = core.open_till(0, None).await.unwrap().till.unwrap().id;
    if kind == 1 {
        world.lose.lock().unwrap().push("fire_open_ticket".into());
    }
    if kind == 2 {
        offline(&world, &core);
    }
    // A read that began before the bill and may end after it.
    let reader = core.clone();
    let reads = tokio::spawn(async move {
        for _ in 0..6 {
            let _ = reader.pull(false).await;
            tokio::time::sleep(std::time::Duration::from_millis(seed * 13 % 90)).await;
        }
    });
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    if kind == 2 || kind == 3 {
        back_online(&world, &core);
        core.send_in_background(Vec::new());
    }
    tokio::time::sleep(std::time::Duration::from_millis(seed * 29 % 500)).await;
    let row = sent_as(&core, &bill);
    let on_board = core.list_open_tickets().await.unwrap().len();
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    let first = said(&r);
    let _ = reads.await;
    back_online(&world, &core);
    flush(&core).await;
    let _ = core.pull(false).await;
    let sales = {
        let feed = world.feed.lock().unwrap();
        let orders = feed.iter().filter(|((ty, _), _)| ty == "order");
        orders.count()
    };
    let cash = core.till_report().await.unwrap().expected_cash_minor;
    let row = row.split(' ').next().unwrap().to_string();
    let bad = if first == "charged" && sales == 1 && cash == 17_100 {
        "ok"
    } else {
        "BAD"
    };
    format!("{bad} kind={kind} row={row} board={on_board} settle={first} sales={sales} cash={cash}")
}

#[tokio::test(flavor = "multi_thread")]
async fn settle_race_2_with_a_server_like_ours() {
    let mut seen: std::collections::BTreeMap<String, usize> = Default::default();
    for batch in 0..50u64 {
        let all = (0..6).map(|i| tokio::spawn(one_evening(batch * 6 + i)));
        for t in all.collect::<Vec<_>>() {
            *seen.entry(t.await.unwrap()).or_default() += 1;
        }
    }
    for (what, n) in &seen {
        println!("PROOF 2 x{n}: {what}");
    }
}

/// The server refuses the bill's own send: what the cashier has, and what
/// comes after it is sent again.
#[tokio::test(flavor = "multi_thread")]
async fn settle_race_3_the_server_refuses_the_bill() {
    for status in [400u16, 404, 422, 503] {
        let (world, _stub, core, till) = shop().await;
        world.refuse.lock().unwrap().insert(
            "fire_open_ticket".into(),
            (status, json!({ "error": "no" })),
        );
        core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
            .unwrap();
        let bill = core
            .fire_ticket(None, None, None, None, None, None)
            .await
            .unwrap()
            .ticket_id;
        let row = sent_as(&core, &bill);
        let board = core.list_open_tickets().await.unwrap().len();
        let first = said(&charge(&core, &bill, &till, CASH, None, Some(17_100)).await);
        let cash = core.till_report().await.unwrap().expected_cash_minor;
        println!("PROOF 3 {status}: row={row} board={board} settle={first} cash={cash}");
        world.refuse.lock().unwrap().clear();
        let _ = core.retry_outbox().await;
        flush(&core).await;
        let _ = core.pull(false).await;
        let board = core.list_open_tickets().await.unwrap().len();
        let again = if first == "charged" {
            "-".into()
        } else {
            said(&charge(&core, &bill, &till, CASH, None, Some(17_100)).await)
        };
        flush(&core).await;
        let sales = {
            let feed = world.feed.lock().unwrap();
            let orders = feed.iter().filter(|((ty, _), _)| ty == "order");
            orders.count()
        };
        let cash = core.till_report().await.unwrap().expected_cash_minor;
        println!("PROOF 3 {status} sent again: board={board} settle={again} sales={sales} cash={cash}");
    }
}
