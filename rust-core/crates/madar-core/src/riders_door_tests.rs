//! What a rider says at the door, at the till: how a count opens by it, what
//! the teller sees of it, and their phone.

use super::*;

#[derive(serde::Deserialize)]
struct Table {
    cases: Vec<Case>,
}

#[derive(serde::Deserialize)]
struct Case {
    name: String,
    orders: Vec<Asked>,
    opens: Vec<String>,
    expected: i64,
    strip: Strip,
}

#[derive(serde::Deserialize)]
struct Asked {
    out: i64,
    #[serde(default)]
    total: Option<i64>,
    #[serde(default)]
    hint: Option<String>,
    #[serde(default)]
    prepaid: Option<String>,
    #[serde(default)]
    door: Option<Door>,
}

#[derive(serde::Deserialize)]
struct Door {
    outcome: String,
    #[serde(default)]
    method: Option<String>,
    #[serde(default)]
    cash: Option<i64>,
    #[serde(default)]
    reason: Option<String>,
    #[serde(default)]
    ago: Option<i64>,
    #[serde(default)]
    by: Option<String>,
}

#[derive(serde::Deserialize, Debug, PartialEq)]
struct Strip {
    cash: i64,
    done: i64,
    coming_back: i64,
}

fn in_short(l: &CountLine) -> String {
    let cash = l.cash_minor.map(|c| c.to_string());
    [Some(l.outcome.clone()), l.method.clone(), cash]
        .into_iter()
        .flatten()
        .collect::<Vec<_>>()
        .join(" ")
}

/// The table the screens' own tests are held to as well: their fake core
/// opens a count the same way (`riders_fake_test.dart`).
#[tokio::test]
async fn a_count_opens_by_what_the_rider_said() {
    let table: Table =
        serde_json::from_str(include_str!("../tests/fixtures/rider_counts.json")).unwrap();
    for case in table.cases {
        let s = Shop::open("en").await;
        for (n, o) in (1..).zip(&case.orders) {
            let mut more = json!({
                "total": o.total.unwrap_or(24_000),
                "payment_method_hint": o.hint, "prepaid_method": o.prepaid,
            });
            if let Some(d) = &o.door {
                let by = if d.by.is_some() { OMAR } else { AHMED };
                more = s.door(
                    &d.outcome,
                    json!({
                        "door_method": d.method, "door_cash": d.cash, "door_reason": d.reason,
                        "door_at": s.ago(d.ago.unwrap_or(1)), "door_rider_id": by,
                        "total": more["total"], "payment_method_hint": more["payment_method_hint"],
                        "prepaid_method": more["prepaid_method"],
                    }),
                );
            }
            s.out(n, AHMED, o.out, more);
        }
        let v = s.count();
        let of = |n: u32| v.rows.iter().find(|r| r.order.id == id_of(n)).unwrap();
        let opens: Vec<String> = (1..=case.orders.len() as u32)
            .map(|n| in_short(&of(n).line))
            .collect();
        assert_eq!(opens, case.opens, "{}", case.name);
        assert_eq!(v.expected_minor, case.expected, "{}", case.name);
        let strip = Strip {
            cash: v.rider.cash_minor,
            done: v.rider.done.unwrap(),
            coming_back: v.rider.coming_back.unwrap(),
        };
        assert_eq!(strip, case.strip, "{}", case.name);
    }
}

/// The rider's phone empties itself as they walk in, with the pane open. The
/// row the teller tapped is theirs; every other one follows what is said.
#[tokio::test]
async fn a_word_that_arrives_draws_the_rows_nobody_tapped() {
    let s = Shop::open("en").await;
    for n in 1..=3 {
        let hint = json!({ "payment_method_hint": "cash" });
        s.out(n, AHMED, 60 - i64::from(n), hint);
    }
    let v = s.recount(tap(&s.count(), 1, "back", None), None);
    assert_eq!(v.expected_minor, 48_000, "one tap changes one row");

    s.turns(1, s.paid_at_the_door("instapay"));
    s.turns(2, s.paid_at_the_door("cash"));
    let v = s.recount(lines(&v), None);
    assert_eq!(
        outcomes(&v),
        [
            ("delivered", Some("instapay")),
            ("back", None),
            ("still_out", None)
        ],
        "said, tapped, and not said while the others were"
    );
    // The teller's word stands, and the rider's is there to read beside it.
    assert_eq!(v.rows[1].rider_said.as_deref(), Some("Ahmed said Cash"));

    // A second thought at the door: the row follows.
    s.turns(
        1,
        s.door("not_delivered", json!({ "door_reason": "refused" })),
    );
    let v = s.recount(lines(&v), None);
    assert_eq!(outcomes(&v)[0], ("back", None));
    // And taken back: nothing is said of it now, and something is of another.
    s.turns(1, json!({ "door_outcome": null, "door_at": null }));
    assert_eq!(
        outcomes(&s.recount(lines(&v), None))[0],
        ("still_out", None)
    );
}

/// One sent while the pane was open is on the road, and stays so whatever row
/// is tapped next: until the rider says otherwise.
#[tokio::test]
async fn an_order_sent_since_stays_out_until_something_is_said_of_it() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    s.out(2, AHMED, 50, json!({}));
    let v = s.recount(tap(&s.count(), 0, "back", None), None);
    // A till that was asleep hears of it late.
    s.out(3, AHMED, 40, json!({}));
    let v = s.recount(lines(&v), None);
    assert_eq!(outcomes(&v)[2], ("still_out", None));
    let v = s.recount(tap(&v, 1, "delivered", Some("instapay")), None);
    assert_eq!(outcomes(&v)[2], ("still_out", None));
    s.turns(3, s.paid_at_the_door("cash"));
    let v = s.recount(lines(&v), None);
    assert_eq!(outcomes(&v)[2], ("delivered", Some("cash")));
}

/// The money was counted and nobody knows if it was booked. What is said at
/// the door after that must not make the same tap another count.
#[tokio::test]
async fn a_count_that_waits_for_its_answer_hears_nothing_new() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, json!({}));
    s.out(2, AHMED, 50, json!({}));
    s.out(3, AHMED, 2, json!({}));
    let v = s.recount(tap(&s.count(), 1, "back", None), Some(20_000));
    s.will_answer([None]);
    assert!(is_lost(s.take(&v, Some("owes")).await));

    s.turns(1, s.paid_at_the_door("instapay"));
    s.turns(3, s.paid_at_the_door("cash"));
    // Opened again, and as the pane that stayed open draws it.
    for again in [s.count(), s.recount(lines(&v), Some(20_000))] {
        assert_eq!(lines(&again), lines(&v));
        assert_eq!((again.counted_minor, again.short_minor), (20_000, 4_000));
    }
    assert_eq!(
        s.count().rows[0].rider_said.as_deref(),
        Some("Ahmed said InstaPay")
    );
    // The teller corrects one row of it: the others are still as counted, and
    // the figure is what is due again.
    let other = s.recount(tap(&s.count(), 1, "delivered", Some("cash")), None);
    assert_eq!(outcomes(&other)[0], ("delivered", Some("cash")));
    assert_eq!(
        (other.expected_minor, other.counted_minor),
        (48_000, 48_000)
    );
    s.will_answer([
        None,
        Some((
            409,
            json!({ "error": "x", "code": "RIDER_ORDER_MOVED", "vars": { "order_id": id_of(2) } }),
        )),
    ]);
    assert!(is_lost(s.take(&s.count(), Some("owes")).await));
    refused(s.take(&s.count(), Some("owes")).await.unwrap_err());
    let sent = s.sent("/rider-hand-ins");
    assert!(sent.iter().all(|b| *b == sent[0]), "one count, one key");

    // Refused: it is counted no more, and what nobody tapped follows again.
    let now = s.recount(lines(&v), None);
    assert_eq!(
        outcomes(&now),
        [
            ("delivered", Some("instapay")),
            ("back", None),
            ("delivered", Some("cash"))
        ]
    );
}

/// The same count of the same bag, on a later trip, is another count.
#[tokio::test]
async fn the_same_count_on_a_later_trip_is_a_new_act() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 90, json!({}));
    s.will_answer([None, None]);
    assert!(is_lost(s.take(&s.count(), None).await));
    s.row("delivery", row(1, "ready"));
    s.out(1, AHMED, 30, json!({}));
    assert!(is_lost(s.take(&s.count(), None).await));
    let sent = s.sent("/rider-hand-ins");
    assert_ne!(sent[0]["client_ref"], sent[1]["client_ref"]);
}

/// The lines an unanswered count was kept with before a row knew whether it
/// was tapped.
#[tokio::test]
async fn a_count_kept_by_the_till_before_still_opens() {
    let s = Shop::open("en").await;
    s.out(1, AHMED, 60, s.paid_at_the_door("cash"));
    let out_at = s.count().rows[0].order.out_at.clone();
    let line = json!({ "order_id": id_of(1), "outcome": "delivered", "method": "instapay",
                       "cash_minor": null, "prepaid": null });
    let kept = json!({ AHMED: { "key": "k", "lines": [line], "expected_minor": 0,
                                "counted_minor": 0, "left_at": { id_of(1): out_at } } });
    s.core.store.kv_put(K_COUNTS, &kept.to_string()).unwrap();
    assert!(s.rider(AHMED).unwrap().unsaved);
    let v = s.count();
    assert_eq!(outcomes(&v), [("delivered", Some("instapay"))]);
    assert_eq!(v.rows[0].line.touched, None);
    assert_eq!(outcomes(&s.recount(lines(&v), None)), outcomes(&v));
}

/// What the row says of the door, in the till's language: only where it is
/// not what the customer said, or not what the teller made of it.
#[tokio::test]
async fn the_row_says_what_the_rider_said_where_it_matters() {
    let not = |why: &str| json!({ "door_outcome": "not_delivered", "door_reason": why });
    let cases = [
        // (how the customer said, what is on the row, English, Arabic)
        ("cash", json!({ "door_method": "cash" }), None),
        (
            "cash",
            json!({ "door_method": "instapay" }),
            Some(("Ahmed said InstaPay", "قال Ahmed: إنستاباي")),
        ),
        (
            "instapay",
            json!({ "door_method": "cash" }),
            Some(("Ahmed said Cash", "قال Ahmed: نقدًا")),
        ),
        // The part is on the row already.
        (
            "instapay",
            json!({ "door_method": "instapay", "door_cash": 14_000 }),
            None,
        ),
        (
            "cash",
            json!({ "door_method": "instapay", "door_cash": 14_000 }),
            Some(("Ahmed said InstaPay", "قال Ahmed: إنستاباي")),
        ),
        // They took nothing, it was paid; the shop has taken that back since.
        (
            "cash",
            json!({}),
            Some((
                "Ahmed said it was already paid",
                "قال Ahmed: كان مدفوعًا مسبقًا",
            )),
        ),
        // They took cash, and the shop has marked it paid since.
        (
            "cash",
            json!({ "door_method": "cash", "prepaid_method": "instapay" }),
            Some(("Ahmed said Cash", "قال Ahmed: نقدًا")),
        ),
        ("cash", json!({ "prepaid_method": "instapay" }), None),
        (
            "cash",
            not("no_answer"),
            Some(("Ahmed said nobody answered", "قال Ahmed: لم يرد أحد")),
        ),
        (
            "cash",
            not("refused"),
            Some(("Ahmed said the customer refused it", "رفض العميل")),
        ),
        (
            "cash",
            not("wrong_address"),
            Some(("Ahmed said the address is wrong", "العنوان غير صحيح")),
        ),
        (
            "cash",
            not("other"),
            Some(("Ahmed said it was not delivered", "لم يتم التسليم")),
        ),
        (
            "cash",
            not("a_newer_reason"),
            Some(("Ahmed said it was not delivered", "لم يتم التسليم")),
        ),
    ];
    for (locale, arabic) in [("en", false), ("ar", true)] {
        let s = Shop::open(locale).await;
        for (hint, on_the_row, words) in &cases {
            let mut more = s.door("delivered", on_the_row.clone());
            more["payment_method_hint"] = json!(hint);
            s.out(1, AHMED, 60, more);
            let r = s.count().rows.remove(0);
            let said = r.rider_said.as_deref();
            match words {
                None => assert_eq!(said, None, "{on_the_row}"),
                Some((en, _)) if !arabic => assert_eq!(said, Some(*en)),
                Some((_, ar)) => {
                    // Without the marks that keep a figure in one piece.
                    let said = said
                        .unwrap()
                        .replace(['\u{2066}', '\u{2068}', '\u{2069}'], "");
                    assert!(said.contains(ar), "{said}");
                    assert!(!said.contains('{'), "{said}");
                }
            }
            let at = crate::time_compat::api_instant(r.door_at.as_ref().unwrap()).unwrap();
            assert!((s.core.corrected_now() - at).whole_minutes() <= 1);
        }
        // The teller took another part than the rider said.
        let part = json!({ "door_method": "instapay", "door_cash": 14_000 });
        s.out(1, AHMED, 60, s.door("delivered", part));
        let v = s.recount(tap(&s.count(), 0, "delivered", Some("instapay")), None);
        let said = v.rows[0].rider_said.clone().unwrap();
        let said = said.replace(['\u{2066}', '\u{2068}', '\u{2069}'], "");
        let whole = if arabic {
            "قال Ahmed: إنستاباي، منها 140.00 ج.م نقدًا"
        } else {
            "Ahmed said InstaPay, EGP 140.00 in cash"
        };
        assert_eq!(said, whole);
        // Nothing was said: no word and no time.
        s.out(1, AHMED, 60, json!({ "payment_method_hint": "cash" }));
        let r = s.count().rows.remove(0);
        assert_eq!((r.rider_said, r.door_at), (None, None));
    }
}

/// A till of before the app marks an order out with nobody, or sends it again,
/// and clears none of the door's columns; an older server has none.
#[tokio::test]
async fn rows_that_know_no_door_count_as_before() {
    let s = Shop::open("en").await;
    let mut nobodys = s.carried_row(1, AHMED, 20, s.paid_at_the_door("instapay"));
    nobodys["rider_id"] = Value::Null;
    s.row("delivery", nobodys);
    // Said an hour ago, then back at the shop, then sent again.
    let old = json!({ "door_at": s.ago(60), "door_reason": "no_answer" });
    s.out(2, AHMED, 20, s.door("not_delivered", old));
    // Not sent again: at the shop, with the word still on it.
    let mut back = s.door("not_delivered", json!({}));
    back["status"] = json!("ready");
    s.out(3, AHMED, 90, back);
    let v = s.count();
    assert_eq!(outcomes(&v), [("delivered", Some("cash"))]);
    let r = &v.rider;
    assert_eq!((r.orders_out, r.done, r.coming_back), (1, Some(0), Some(0)));
    assert_eq!(r.app, None, "nobody knows of a phone");
    assert_eq!(v.rows[0].rider_said, None);
}

#[tokio::test]
async fn the_list_knows_whose_phone_is_connected() {
    let s = Shop::open("en").await;
    let listed = |app: bool| {
        s.row(
            "branch_settings",
            json!({ "id": BRANCH, "delivery": { "riders": [
                { "id": AHMED, "name": "Ahmed", "phone": "+201112223334", "app": app },
                { "id": OMAR, "name": "Omar", "phone": null, "app": false },
            ] } }),
        );
    };
    let app = |id: &str| s.rider(id).unwrap().app;
    listed(true);
    assert_eq!((app(AHMED), app(OMAR)), (Some(true), Some(false)));

    // A new name keeps the phone: the answer says so, and so does the till.
    let ahmed = |name: &str, app: bool| {
        Some((
            200,
            json!({ "id": AHMED, "branch_id": BRANCH, "name": name, "phone": null,
                    "is_active": true, "app": app }),
        ))
    };
    s.will_answer([ahmed("Ahmed B", true)]);
    s.core
        .update_rider(AHMED.into(), "Ahmed B".into(), None)
        .await
        .unwrap();
    assert_eq!(app(AHMED), Some(true));
    assert_eq!(app(OMAR), Some(false), "the others keep theirs");

    s.will_answer([ahmed("Ahmed B", false)]);
    s.core.disconnect_rider_phone(AHMED.into()).await.unwrap();
    let asked = s.stub.requests(&format!("/riders/{AHMED}/phone"));
    assert_eq!(asked.len(), 1);
    assert_eq!(asked[0].method, "DELETE");
    assert_eq!(app(AHMED), Some(false), "at once, before any pull");
}
