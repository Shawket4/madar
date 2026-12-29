//! Taking an order by phone, against a server that prices and saves it, says
//! no, or never answers.

use serde_json::json;

use super::*;
use crate::cart::{AddonSelection, HeldParkInput};
use crate::combos_tests::{self as menu_of, CROISSANT, LATTE, LUNCH, OAT};
use crate::riders::tests::{id_of, refused, row, Shop, ZONE};
use crate::testkit::{BRANCH, TELLER};

const ORDERS: &str = "/delivery-orders";

fn grant(core: &MadarCore) {
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: [
                "delivery.orders.manage",
                crate::staff_drink::CAP_STAFF_DRINK,
            ]
            .map(String::from)
            .to_vec(),
            ..Default::default()
        });
    }
}

/// A shop with a menu, and a teller who may take phone orders.
async fn shop(locale: &str) -> Shop {
    let s = Shop::open(locale).await;
    let methods = s.core.store.kv_get(crate::menu::K_PAYMENT_METHODS).unwrap();
    menu_of::seed(&s.core);
    s.core
        .store
        .kv_put(crate::menu::K_PAYMENT_METHODS, &methods.unwrap())
        .unwrap();
    grant(&s.core);
    s
}

fn mona() -> PhoneDraft {
    PhoneDraft {
        phone: "01001234567".into(),
        name: " Mona ".into(),
        address: "7 Road 9".into(),
        note: "Ring twice".into(),
        fee_minor: Some(4_000),
        ..Default::default()
    }
}

/// Two lattes with oat milk and a note.
fn lattes(core: &MadarCore) {
    core.cart_add_configured(
        None,
        LATTE.into(),
        Some("Regular".into()),
        vec![AddonSelection {
            addon_item_id: OAT.into(),
            qty: 1,
        }],
        vec![],
        2,
        Some("no sugar".into()),
    )
    .unwrap();
}

/// The order as the server saves it.
fn saved(n: u32) -> Value {
    let mut r = row(n, "confirmed");
    r["taken_by"] = json!(TELLER);
    r["created_at"] = json!(madar_time::OffsetDateTime::now_utc().rfc3339());
    r["delivery_notes"] = json!("Ring twice · For the office");
    r["cart"] = json!({ "lines": [{ "menu_item_id": LATTE, "item_name": "Latte", "size_label": "Regular",
        "unit_price": 5_000, "quantity": 2, "line_total": 13_000, "notes": "no sugar", "line_kind": "item",
        "addons": [{ "addon_item_id": OAT, "addon_name": "Oat milk", "unit_price": 1_500, "quantity": 1 }],
        "optionals": [] }] });
    r
}

async fn place(s: &Shop) -> Result<PhonePlacedView, CoreError> {
    s.core
        .place_phone_order(24_000, 32, PrinterBrand::Epson)
        .await
}

fn cart_len(s: &Shop) -> usize {
    cart::lines(&s.core.store, None).unwrap().len()
}

#[tokio::test]
async fn the_tile_shows_only_where_phone_orders_are_on() {
    let s = shop("en").await;
    assert!(s.core.phone_orders_on());
    s.core.remember_plan(Some("free"));
    assert!(!s.core.phone_orders_on(), "the plan has no online orders");
    s.core.remember_plan(None);
    s.core
        .patch_branch_field(F_DELIVERY, &json!({ "phone_orders_enabled": false }));
    assert!(!s.core.phone_orders_on(), "a manager switched them off");
    s.core
        .patch_branch_field(F_DELIVERY, &json!({ "phone_orders_enabled": true }));
    assert!(s.core.phone_orders_on());
    let mut held = s.core.session.write().unwrap();
    let grants = held.as_mut().unwrap().authz.as_mut().unwrap();
    grants.capabilities.clear();
    drop(held);
    assert!(!s.core.phone_orders_on(), "not this person");
}

#[tokio::test]
async fn the_caller_parks_and_comes_back_with_their_cart_and_nobody_elses() {
    let s = shop("en").await;
    let core = &s.core;
    let park = |id: Option<String>| HeldParkInput {
        name: core.cart_meta(None).unwrap().name,
        draft_id: id,
        started_at: None,
    };
    // Typed before a single item is picked.
    core.set_phone_draft(Some(mona())).unwrap();
    lattes(core);
    assert_eq!(core.phone_draft(), Some(mona()));
    assert_eq!(core.cart_meta(None).unwrap().name, "Mona");
    core.hold_cart(None, "Mona".into(), None, None).unwrap();
    assert_eq!(core.phone_draft(), None, "the next cart is nobody's");

    core.cart_add(None, CROISSANT.into(), "Croissant".into(), 5_500)
        .unwrap();
    let chip = core.list_drafts().unwrap().remove(0);
    assert_eq!(chip.name, "Mona");
    core.switch_to_draft(None, chip.id, Some(park(None)), None)
        .unwrap();
    assert_eq!(core.phone_draft(), Some(mona()));

    // The counter cart that was parked on the way comes back with no caller.
    let other = core.list_drafts().unwrap().remove(0);
    core.switch_to_draft(None, other.id, Some(park(None)), None)
        .unwrap();
    assert_eq!(core.phone_draft(), None);
    assert_eq!(core.list_drafts().unwrap()[0].name, "Mona");

    // A counter sale again: the caller goes, with the name they gave it; a name
    // the teller typed stays.
    core.set_phone_draft(Some(mona())).unwrap();
    core.set_phone_draft(None).unwrap();
    assert_eq!(core.cart_meta(None).unwrap().name, "");
    let mut meta = core.cart_meta(None).unwrap();
    meta.name = "Table by the door".into();
    cart::set_meta(&core.store, None, &meta).unwrap();
    core.set_phone_draft(Some(mona())).unwrap();
    assert_eq!(core.cart_meta(None).unwrap().name, "Table by the door");
    core.cart_clear(None).unwrap();
    assert_eq!(core.phone_draft(), None);

    // Taken off an order that has a customer, the caller leaves it theirs.
    let mut meta = core.cart_meta(None).unwrap();
    meta.customer_id = Some("c1".into());
    meta.customer_name = Some("Mona".into());
    meta.name = "Mona".into();
    cart::set_meta(&core.store, None, &meta).unwrap();
    core.set_phone_draft(Some(mona())).unwrap();
    core.set_phone_draft(None).unwrap();
    assert_eq!(core.cart_meta(None).unwrap().name, "Mona");
}

#[tokio::test]
async fn a_callers_cart_drops_its_staff_drinks_and_says_so() {
    let s = shop("ar").await;
    let core = &s.core;
    core.patch_branch_field(
        crate::branch_reads::F_STAFF_POOL,
        &json!({ "enabled": true, "daily_allowance": 5, "eligible_item_ids": [CROISSANT] }),
    );
    core.cart_add(None, CROISSANT.into(), "Croissant".into(), 5_500)
        .unwrap();
    let mark = || {
        let key = cart::lines(&core.store, None).unwrap()[0].key.clone();
        core.mark_staff_drink(None, key, "for Sara".into(), None)
            .unwrap();
    };
    mark();
    core.take_staff_drink_notices(None);
    core.set_phone_draft(Some(mona())).unwrap();
    let unmarked = || {
        cart::lines(&core.store, None).unwrap()[0]
            .staff_drink
            .is_none()
    };
    assert!(unmarked());
    let said = core.take_staff_drink_notices(None);
    assert_eq!(said, ["Croissant لم يعد مشروب موظفين: طلب الهاتف لا يقبله"]);
    // Nor can one be made while it is a caller's.
    mark();
    assert!(unmarked());
}

#[tokio::test]
async fn the_quote_says_what_the_cart_did_not() {
    let s = shop("en").await;
    let core = &s.core;
    core.set_phone_draft(Some(PhoneDraft {
        fee_minor: None,
        ..mona()
    }))
    .unwrap();
    let words = |e: CoreError| match e {
        CoreError::Validation { detail, .. } => detail,
        e => panic!("{e:?}"),
    };
    let quote = || core.phone_order_quote();
    assert_eq!(words(quote().await.unwrap_err()), "Pick the items");
    lattes(core);
    assert_eq!(words(quote().await.unwrap_err()), "Type the delivery fee");
    // A zone the branch no longer has: the fee stands without it, and with no
    // fee there is one to type.
    let gone = "00000000-0000-4000-8000-0000000000f9";
    core.set_phone_draft(Some(PhoneDraft {
        fee_minor: None,
        zone_id: Some(gone.into()),
        ..mona()
    }))
    .unwrap();
    assert_eq!(words(quote().await.unwrap_err()), "Type the delivery fee");
    core.set_phone_draft(Some(PhoneDraft {
        zone_id: Some(gone.into()),
        ..mona()
    }))
    .unwrap();
    s.will_answer([None]);
    quote().await.unwrap_err();
    let asked = s.sent("/delivery-orders/quote").remove(0);
    assert_eq!(asked["delivery_fee"], json!(4_000));
    assert_eq!(asked.get("zone_id"), None);

    core.set_phone_draft(Some(PhoneDraft {
        fee_minor: Some(3_000),
        zone_id: Some(ZONE.into()),
        ..mona()
    }))
    .unwrap();
    let answer = |subtotal: i64| {
        Some((
            200,
            json!({ "subtotal": subtotal, "discount_amount": 0, "tax_amount": 0, "tax_inclusive": true,
                    "delivery_fee": 3_000, "total": subtotal + 3_000 }),
        ))
    };
    s.will_answer([answer(13_000), answer(14_000)]);
    let q = quote().await.unwrap();
    assert_eq!((q.total_minor, q.notices.len()), (16_000, 0));
    let asked = &s.sent("/delivery-orders/quote")[1];
    assert_eq!(asked["branch_id"], json!(BRANCH));
    assert_eq!(
        (&asked["delivery_fee"], &asked["zone_id"]),
        (&json!(3_000), &json!(ZONE))
    );

    cart::set_manual_discount(
        &core.store,
        None,
        &serde_json::from_value(
            json!({ "kind": "manual_amount", "amount_minor": 1_000, "percent_bps": null }),
        )
        .unwrap(),
    )
    .unwrap();
    assert_eq!(
        quote().await.unwrap().notices,
        [
            "The cart's discount isn't used on a phone order.",
            "Delivery prices are used."
        ]
    );
}

#[tokio::test]
async fn an_order_goes_out_whole_and_its_paper_comes_back() {
    let s = shop("en").await;
    let core = &s.core;
    s.row(
        "branch_settings",
        json!({ "id": BRANCH, "kitchen_routing_effective": "till", "kitchen_stations": [],
                "kitchen_chit_print": "auto_after_receipt", "delivery": { "phone_orders_enabled": true } }),
    );
    lattes(core);
    let mut picks = menu_of::lunch_picks("Large", true);
    picks[0].notes = Some("well done".into());
    core.cart_add_combo(None, LUNCH.into(), picks, 1, Some("one box".into()))
        .unwrap();
    core.cart_set_note(None, Some("For the office".into()))
        .unwrap();
    let combo = cart::lines(&core.store, None).unwrap()[1].key.clone();
    core.cart_set_line_kitchen_note(None, combo, Some("rush".into()))
        .unwrap();
    let address = "00000000-0000-4000-8000-0000000000f2";
    core.set_phone_draft(Some(PhoneDraft {
        address_id: Some(address.into()),
        method: Some("instapay".into()),
        prepaid: true,
        ..mona()
    }))
    .unwrap();
    // The kitchen had this cart already: its ticket is this order's.
    let key = cart::kitchen_key_or_new(&core.store, None).unwrap();

    let mut answer = saved(42);
    answer["prepaid_method"] = json!("instapay");
    s.will_answer([Some((201, answer))]);
    let placed = place(&s).await.unwrap();
    let mut sent = s.sent(ORDERS).remove(0);
    let items = sent.as_object_mut().unwrap().remove("items").unwrap();
    assert_eq!(
        sent,
        json!({
            "client_ref": key, "branch_id": BRANCH,
            "customer_name": "Mona", "customer_phone": "01001234567",
            "address_line": "7 Road 9", "address_id": address, "delivery_fee": 4_000,
            "delivery_notes": "Ring twice", "order_note": "For the office",
            // Each dish's words for the kitchen's screens.
            "kitchen_notes": ["For the office", "For the office — rush"],
            "payment_method_hint": "instapay", "prepaid_method": "instapay", "quoted_total": 24_000,
        })
    );
    let (latte, lunch) = (&items[0], &items[1]);
    assert_eq!(
        (
            &latte["menu_item_id"],
            &latte["size_label"],
            &latte["quantity"],
            &latte["notes"]
        ),
        (
            &json!(LATTE),
            &json!("Regular"),
            &json!(2),
            &json!("no sugar")
        )
    );
    assert_eq!(latte["addons"][0]["addon_item_id"], json!(OAT));
    assert_eq!(lunch["notes"], json!("one box"));
    let picks = lunch["combo"]["picks"].as_array().unwrap();
    assert_eq!(picks.len(), 3);
    assert_eq!(picks[0]["notes"], json!("well done"));
    assert_eq!(picks[2]["size_label"], json!("Large"));
    assert_eq!(picks[2]["addons"][0]["addon_item_id"], json!(OAT));

    assert_eq!(placed.order.number.as_deref(), Some("D42"));
    assert_eq!(placed.order.by_phone, Some(true));
    // One paper for the one printer, with what only the till knows on it.
    assert_eq!((placed.in_kitchen, placed.chits.len()), (true, 1));
    let paper: Vec<&str> = placed.chits[0]
        .preview
        .iter()
        .map(|l| l.text.as_str())
        .collect();
    assert_eq!(&paper[..2], ["KITCHEN", "DELIVERY D42"], "{paper:?}");
    assert!(placed.chits[0].preview[1].large);
    let text = paper.join("\n");
    for on_it in [
        "For the office",
        "no sugar",
        "well done",
        "one box — rush",
        "2x Latte (Regular)",
    ] {
        assert!(text.contains(on_it), "{on_it} is on the paper:\n{text}");
    }
    let slip = placed.slip.unwrap();
    assert_eq!(
        (slip.display_number.as_str(), slip.payment_label.as_str()),
        ("D42", "PAID · collect nothing")
    );

    // The cart is spent, and the order is on this till before any pull.
    assert_eq!((cart_len(&s), core.phone_draft()), (0, None));
    assert_eq!(cart::kitchen_note(&core.store, None).unwrap(), None);
    assert_ne!(cart::kitchen_key_or_new(&core.store, None).unwrap(), key);
    assert!(core.delivery_slip(id_of(42)).is_some());
}

#[tokio::test]
async fn an_answer_that_never_came_is_asked_for_again() {
    let s = shop("en").await;
    s.core.set_phone_draft(Some(mona())).unwrap();
    lattes(&s.core);
    s.core.hold_cart(None, "Mona".into(), None, None).unwrap();
    let parked = s.core.list_drafts().unwrap().remove(0);
    s.core.switch_to_draft(None, parked.id, None, None).unwrap();
    s.will_answer([None]);
    assert!(matches!(place(&s).await, Err(CoreError::Transient { .. })));
    assert_eq!((cart_len(&s), s.core.phone_draft()), (1, Some(mona())));

    s.will_answer([Some((201, saved(42)))]);
    place(&s).await.unwrap();
    let sent = s.sent(ORDERS);
    assert_eq!(sent[0], sent[1], "the same order, under the same key");
    assert_eq!(cart_len(&s), 0);
    assert!(s.core.list_drafts().unwrap().is_empty(), "nor is it parked");
}

#[tokio::test]
async fn an_order_changed_after_a_lost_answer_is_not_lost_quietly() {
    let s = shop("en").await;
    s.core.set_phone_draft(Some(mona())).unwrap();
    lattes(&s.core);
    s.will_answer([None]);
    place(&s).await.unwrap_err();
    // They add a croissant, and it was the wrong number.
    s.core
        .cart_add(None, CROISSANT.into(), "Croissant".into(), 5_500)
        .unwrap();
    s.core
        .set_phone_draft(Some(PhoneDraft {
            phone: "01009999999".into(),
            ..mona()
        }))
        .unwrap();
    let reused = || {
        Some((
            422,
            json!({ "error": "This save was already sent.", "code": "IDEMPOTENCY_KEY_REUSED" }),
        ))
    };
    // An older order of theirs, and one they placed online: neither is it.
    let mut old = saved(7);
    old["created_at"] = json!("2026-06-01T08:00:00Z");
    let mut online = saved(50);
    online["taken_by"] = Value::Null;

    // The feed does not have it yet: the key stays, or the next tap would make
    // a second order.
    s.feed_has(vec![old.clone(), online.clone()]);
    s.will_answer([reused(), reused()]);
    assert_eq!(
        refused(place(&s).await.err().unwrap()).1,
        "IDEMPOTENCY_KEY_REUSED"
    );

    s.feed_has(vec![old, online, saved(42)]);
    let (_, _, words) = refused(place(&s).await.err().unwrap());
    assert_eq!(
        words,
        "This order was already saved as D42, without your last change. In the Queue, print it for the kitchen, or cancel it and place this one."
    );
    assert_eq!(cart_len(&s), 2, "the cart is kept");
    assert!(s.core.phone_draft().is_some());

    s.will_answer([Some((201, saved(43)))]);
    place(&s).await.unwrap();
    let keys: Vec<Value> = s
        .sent(ORDERS)
        .into_iter()
        .map(|b| b["client_ref"].clone())
        .collect();
    assert_eq!(keys[0], keys[1]);
    assert_eq!(keys[1], keys[2]);
    assert_ne!(keys[2], keys[3], "another order now");
}

#[tokio::test]
async fn a_refusal_keeps_the_cart_and_says_the_new_total() {
    let s = shop("en").await;
    s.core.set_phone_draft(Some(mona())).unwrap();
    lattes(&s.core);
    s.will_answer([Some((
        409,
        json!({ "error": "x", "code": "DELIVERY_TOTAL_CHANGED", "vars": { "total": 25_000, "quoted_total": 24_000 } }),
    ))]);
    let (_, code, words) = refused(place(&s).await.err().unwrap());
    assert_eq!(code, "DELIVERY_TOTAL_CHANGED");
    assert!(words.contains("EGP 250.00"), "{words}");
    assert_eq!(cart_len(&s), 1);

    // Nothing leaves before it is whole, or with no connection.
    s.core
        .set_phone_draft(Some(PhoneDraft {
            address: " ".into(),
            ..mona()
        }))
        .unwrap();
    match place(&s).await.err().unwrap() {
        CoreError::Validation { detail, .. } => assert_eq!(detail, "Type the address"),
        e => panic!("{e:?}"),
    }
    s.core.set_phone_draft(Some(mona())).unwrap();
    s.online(false);
    let (_, code, words) = refused(place(&s).await.err().unwrap());
    assert_eq!(code, "OFFLINE");
    assert!(words.starts_with("Phone orders need a connection."));
    assert_eq!(s.sent(ORDERS).len(), 1);
}

/// While the server was answering, the cart was parked and another order
/// started. The parked one is done with, or it would be placed again; the one
/// on the counter is not this order's to empty.
#[tokio::test]
async fn an_answer_empties_only_the_cart_it_is_about() {
    let s = shop("en").await;
    let core = &s.core;
    core.set_phone_draft(Some(mona())).unwrap();
    lattes(core);
    let (ring, _) = core.ring_phone_order(24_000).unwrap();
    core.hold_cart(None, "Mona".into(), None, None).unwrap();
    core.cart_add(None, CROISSANT.into(), "Croissant".into(), 5_500)
        .unwrap();
    core.hold_cart(None, "Omar".into(), None, None).unwrap();
    core.cart_add(None, CROISSANT.into(), "Croissant".into(), 5_500)
        .unwrap();
    core.spend(&ring);
    assert_eq!(cart_len(&s), 1);
    let parked: Vec<String> = core
        .list_drafts()
        .unwrap()
        .into_iter()
        .map(|d| d.name)
        .collect();
    assert_eq!(parked, ["Omar"]);
}

/// Two orders on a bad line, from one caller. The first was saved long before
/// its cart is tried again: it is still the one that is named.
#[tokio::test]
async fn each_call_waits_for_its_own_answer() {
    let s = shop("en").await;
    let core = &s.core;
    core.set_phone_draft(Some(mona())).unwrap();
    lattes(core);
    s.will_answer([None]);
    place(&s).await.unwrap_err();
    core.hold_cart(None, "Mona".into(), None, None).unwrap();
    core.set_phone_draft(Some(mona())).unwrap();
    lattes(core);
    s.will_answer([Some((201, saved(43)))]);
    place(&s).await.unwrap();

    // An hour later on this till's clock.
    let mut sent = core.sent_lately();
    let hour_ago = core.corrected_now() - madar_time::Duration::hours(1);
    sent.iter_mut().for_each(|x| x.at = hour_ago.rfc3339());
    core.store
        .kv_put(K_SENT, &serde_json::to_string(&sent).unwrap())
        .unwrap();
    let mut first = saved(42);
    first["created_at"] = json!(hour_ago.rfc3339());
    let mona_waits = core.list_drafts().unwrap().remove(0);
    core.switch_to_draft(None, mona_waits.id, None, None)
        .unwrap();
    core.cart_add(None, CROISSANT.into(), "Croissant".into(), 5_500)
        .unwrap();
    s.feed_has(vec![first]);
    s.will_answer([Some((
        422,
        json!({ "error": "This save was already sent.", "code": "IDEMPOTENCY_KEY_REUSED" }),
    ))]);
    let (_, _, words) = refused(place(&s).await.err().unwrap());
    assert!(words.contains("D42"), "{words}");
}

#[test]
fn a_dose_goes_out_in_its_amount() {
    let store = crate::store::Store::open("").unwrap();
    cart::add(&store, None, LATTE, "Latte", 5_000).unwrap();
    let mut line = cart::lines(&store, None).unwrap().remove(0);
    line.size_label = Some("one_size".into());
    line.addons = vec![cart::CartAddonView {
        addon_item_id: OAT.into(),
        name: "Coffee 17.5 g".into(),
        qty: 1,
        price_modifier_minor: 0,
        dose: Some(cart::CartDoseView {
            ticks: 175,
            decimals: 1,
            dialled: true,
            optional: false,
        }),
    }];
    let out = json!(wire_lines(&[line]).unwrap());
    assert_eq!(
        out[0]["size_label"],
        Value::Null,
        "not a size anyone picked"
    );
    let dose = &out[0]["addons"][0];
    assert_eq!(
        (dose["amount"].as_f64(), &dose["amount_asked"]),
        (Some(17.5), &json!(true))
    );
}

#[tokio::test]
async fn the_kitchen_gets_no_second_paper_of_what_it_had() {
    let s = shop("en").await;
    let settings = json!({ "id": BRANCH, "kitchen_routing_effective": "till", "kitchen_stations": [],
                           "kitchen_chit_print": "auto_after_receipt", "delivery": {} });
    s.row("branch_settings", settings);
    s.will_answer([Some((201, saved(1))), Some((201, saved(2)))]);
    let mut papers = Vec::new();
    for add_more in [true, false] {
        s.core.set_phone_draft(Some(mona())).unwrap();
        lattes(&s.core);
        let brand = crate::receipt::PrinterBrand::Epson;
        s.core
            .cart_kitchen_chit(None, None, None, false, 42, brand, None)
            .unwrap();
        s.core.cart_mark_kitchen_sent(None).unwrap();
        if add_more {
            s.core
                .cart_add(None, CROISSANT.into(), "Croissant".into(), 5_500)
                .unwrap();
        }
        let placed = place(&s).await.unwrap();
        assert!(placed.in_kitchen);
        papers.push(placed.chits);
    }
    let dishes: Vec<&str> = papers[0][0]
        .chit
        .items
        .iter()
        .map(|i| i.item.as_str())
        .collect();
    assert_eq!(dishes, ["Croissant"]);
    assert!(papers[1].is_empty(), "it was all sent before");
}

/// The kitchen prints on a tap only: the till must not say it has the order,
/// and hands over the paper for that tap, the kitchen's own note on it.
#[tokio::test]
async fn it_says_when_nobody_has_told_the_kitchen() {
    let s = shop("en").await;
    let auto = "auto_after_receipt";
    // mode, rule, a kitchen screen → the kitchen has it, papers to print
    let cases = [
        ("till", auto, false, (true, 1)),
        ("till", "on_tap", false, (false, 1)),
        ("kds", "on_tap", true, (true, 0)),
        ("kds", "on_tap", false, (false, 1)),
        ("off", auto, false, (false, 0)),
    ];
    for (n, (mode, rule, screen, expected)) in (1..).zip(cases) {
        s.row(
            "branch_settings",
            json!({ "id": BRANCH, "kitchen_routing_effective": mode, "kitchen_stations": [],
                    "kitchen_chit_print": rule, "delivery": {} }),
        );
        s.row(
            "device",
            json!({ "id": "dev1", "kind": if screen { "kds" } else { "pos" } }),
        );
        s.core.set_phone_draft(Some(mona())).unwrap();
        lattes(&s.core);
        let line = cart::lines(&s.core.store, None).unwrap()[0].key.clone();
        s.core
            .cart_set_line_kitchen_note(None, line, Some("nut allergy".into()))
            .unwrap();
        s.will_answer([Some((201, saved(n)))]);
        let placed = place(&s).await.unwrap();
        let case = format!("{mode} {rule} screen: {screen}");
        assert_eq!((placed.in_kitchen, placed.chits.len()), expected, "{case}");
        for chit in placed.chits {
            assert_eq!(chit.preview[0].text, "KITCHEN", "{case}");
            assert!(
                chit.preview.iter().any(|l| l.text.contains("nut allergy")),
                "{case}"
            );
        }
    }
}
