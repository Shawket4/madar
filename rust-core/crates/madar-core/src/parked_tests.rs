//! Parked (held) orders on the till, end to end through the real core: the
//! A1 patch (2026-12-13, `fix/a1-parked`). Every test here failed before it.
//!
//! - A resume or a park cut short at ANY store access (a kill, a power cut)
//!   leaves the order exactly once: still parked, or in the cart (CORE-U6).
//! - The older `restore_draft` call names the order in its cart.
//! - The order's guest and covers and the cook's notes park with it and come
//!   back; nothing of one order is left on the next. (Its customer is
//!   fix/a1-customer's fix.)
//! - A resumed order rings at today's prices and the teller is told what
//!   moved; a line the menu can no longer make is kept and named.
//! - A sign-out keeps what was added to an order resumed onto a table.
//! - Patch A.1 as merged: an order parked with a customer, a guest, covers
//!   and kitchen notes gets all of them back in the one resume commit.

use std::sync::Arc;

use serde_json::json;

use crate::session::{AuthzGrants, PermissionEntry, SessionSnapshot, SessionState};
use crate::store::FaultKind;
use crate::{cart, held, menu, testkit, MadarConfig, MadarCore};

const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
const ALI: &str = "00000000-0000-0000-0000-0000000000a1";

fn device() -> Arc<MadarCore> {
    let core = MadarCore::new(MadarConfig {
        base_url: "http://127.0.0.1:1".into(),
        environment: "dev".into(),
        db_path: String::new(),
        locale: "en".into(),
        app_version: None,
    })
    .unwrap();
    sign_in(&core, ALI, "Ali");
    core
}

fn sign_in(core: &MadarCore, id: &str, name: &str) {
    core.persist_and_set(SessionState {
        snapshot: SessionSnapshot {
            user_id: id.into(),
            display_name: name.into(),
            role: "teller".into(),
            org_id: Some(testkit::ORG.into()),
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
            capabilities: vec![
                "orders.create".into(),
                "orders.void".into(),
                crate::deals::CAP_APPLY.into(),
            ],
            ..Default::default()
        }),
    });
}

fn line(name: &str, price: i64) -> serde_json::Value {
    json!({ "item_id": format!("item-{name}"), "name": name, "unit_price_minor": price,
            "qty": 1, "addons": [], "optionals": [] })
}

fn put(core: &MadarCore, ctx: Option<&str>, name: &str) {
    cart::set_cart_payload(&core.store, ctx, &json!({ "lines": [line(name, 5000)] })).unwrap();
}

fn park(core: &MadarCore, name: &str) -> String {
    put(core, None, name);
    core.hold_cart(None, name.into(), None, None).unwrap();
    core.list_drafts()
        .unwrap()
        .into_iter()
        .find(|d| d.name == name)
        .unwrap()
        .id
}

fn park_as(name: &str) -> cart::HeldParkInput {
    cart::HeldParkInput {
        name: name.into(),
        draft_id: None,
        started_at: None,
    }
}

/// How many times an order (by its one line's name) exists on the till: on
/// the strip, or in a cart. Run after the boot repair (`list_drafts` heals).
fn copies(core: &MadarCore, name: &str) -> usize {
    let parked = core
        .list_drafts()
        .unwrap()
        .into_iter()
        .filter(|d| d.name == name)
        .count();
    let in_carts = cart::contexts(&core.store)
        .unwrap()
        .into_iter()
        .filter(|c| {
            cart::lines(&core.store, c.as_deref())
                .unwrap()
                .iter()
                .any(|l| l.name == name)
        })
        .count();
    parked + in_carts
}

fn reset(core: &MadarCore) {
    core.cart_clear_all().unwrap();
    core.store.kv_put(held::K_HELD_MIRROR, "[]").unwrap();
}

// ── CORE-U6: one commit ──────────────────────────────────────────────────────

#[test]
fn a_resume_cut_short_anywhere_leaves_every_order_exactly_once() {
    let core = device();
    let mut cut = 0;
    for n in 0..2000 {
        reset(&core);
        let id = park(&core, "Window");
        // The cart in hand parks on the way (the strip's tab-style switch).
        put(&core, None, "Counter");
        core.store.inject_fault(n, FaultKind::WritesFail);
        let res = core.switch_to_draft(
            None,
            id.clone(),
            Some(park_as("Counter")),
            Some(park_as("")),
        );
        let fired = core.store.fault_armed();
        core.store.clear_faults();
        // The next boot's repair runs before anything reads the strip.
        assert_eq!(copies(&core, "Window"), 1, "cut at access {n}: {res:?}");
        assert_eq!(copies(&core, "Counter"), 1, "cut at access {n}: {res:?}");
        if fired {
            cut += 1;
            assert!(res.is_err(), "a cut resume says so (access {n})");
        } else {
            res.expect("an uncut resume lands");
            assert_eq!(cart::lines(&core.store, None).unwrap()[0].name, "Window");
            break;
        }
    }
    assert!(cut > 3, "the sweep reached inside the resume ({cut} cuts)");
}

#[test]
fn a_park_cut_short_anywhere_leaves_the_order_parked_or_in_the_cart_never_both() {
    let core = device();
    let mut cut = 0;
    for n in 0..2000 {
        reset(&core);
        put(&core, None, "Latte");
        core.store.inject_fault(n, FaultKind::WritesFail);
        let res = core.hold_cart(None, "Latte".into(), None, None);
        let fired = core.store.fault_armed();
        core.store.clear_faults();
        assert_eq!(copies(&core, "Latte"), 1, "cut at access {n}: {res:?}");
        if !fired {
            res.expect("an uncut park lands");
            assert!(cart::lines(&core.store, None).unwrap().is_empty());
            break;
        }
        cut += 1;
    }
    assert!(cut > 3, "the sweep reached inside the park ({cut} cuts)");
}

#[test]
fn a_resume_that_cannot_land_changes_nothing() {
    let core = device();
    let id = park(&core, "Window");
    put(&core, None, "Counter");
    // Every write fails from the first store access on: the whole resume is
    // one commit, so nothing of it lands — the cart in hand is not parked,
    // the order is not claimed.
    core.store.inject_fault(0, FaultKind::WritesFail);
    assert!(core
        .switch_to_draft(None, id.clone(), Some(park_as("Counter")), None)
        .is_err());
    core.store.clear_faults();
    assert_eq!(held::get(&core.store, &id).unwrap().unwrap().status, "held");
    assert_eq!(cart::lines(&core.store, None).unwrap()[0].name, "Counter");
    assert_eq!(core.list_drafts().unwrap().len(), 1);
}

#[test]
fn restore_draft_holds_the_order_in_its_cart_so_nothing_discards_it() {
    let core = device();
    let id = park(&core, "Window");
    let lines = core.restore_draft(None, id.clone()).unwrap();
    assert_eq!(lines[0].name, "Window");
    // The strip refresh runs the repair: an order claimed here but named by
    // no cart was "stranded" and discarded.
    assert!(
        core.list_drafts().unwrap().is_empty(),
        "in hand, not on the strip"
    );
    assert_eq!(
        held::get(&core.store, &id).unwrap().unwrap().status,
        "resumed"
    );
    assert_eq!(
        core.cart_meta(None).unwrap().draft_id.as_deref(),
        Some(id.as_str())
    );
    // Parking it again is the same order, not a second copy.
    core.hold_cart(None, "Window".into(), None, None).unwrap();
    let strip = core.list_drafts().unwrap();
    assert_eq!(strip.len(), 1);
    assert_eq!(strip[0].id, id);
}

// ── what a parked order keeps ────────────────────────────────────────────────

#[test]
fn a_parked_order_keeps_its_guest_and_covers() {
    // The customer is fix/a1-customer's half (`customer_id` on the payload).
    let core = device();
    put(&core, None, "Latte");
    let mut meta = core.cart_meta(None).unwrap();
    meta.name = "Mona".into();
    meta.guest_name = Some("Mona A.".into());
    meta.covers = Some(3);
    core.cart_set_meta(None, meta).unwrap();
    core.hold_cart(None, "Mona".into(), None, None).unwrap();
    assert_eq!(
        core.cart_meta(None).unwrap().guest_name,
        None,
        "the cart is spent"
    );

    let id = core.list_drafts().unwrap()[0].id.clone();
    core.switch_to_draft(None, id, None, None).unwrap();

    let back = core.cart_meta(None).unwrap();
    assert_eq!(back.guest_name.as_deref(), Some("Mona A."));
    assert_eq!(back.covers, Some(3));
    assert_eq!(back.name, "Mona");
}

/// Dine in or pickup is the order's: it parks with it, leaves nothing for the
/// next customer, and an order parked before it was kept goes the default way.
#[test]
fn a_parked_order_keeps_its_dine_in_and_leaves_none_behind() {
    let core = device();
    put(&core, None, "Omar");
    let mut meta = core.cart_meta(None).unwrap();
    meta.dine_in = Some(true);
    core.cart_set_meta(None, meta).unwrap();
    core.hold_cart(None, "Omar".into(), None, None).unwrap();
    assert_eq!(core.cart_meta(None).unwrap().dine_in, None);

    let id = core.list_drafts().unwrap()[0].id.clone();
    core.switch_to_draft(None, id, None, None).unwrap();
    assert_eq!(core.cart_meta(None).unwrap().dine_in, Some(true));

    let mut meta = core.cart_meta(None).unwrap();
    cart::apply_payload_meta(&json!({ "lines": [], "meta": {} }), &mut meta);
    assert_eq!(meta.dine_in, None);
}

#[test]
fn a_parked_order_takes_its_kitchen_notes_and_leaves_none_behind() {
    let core = device();
    put(&core, None, "Latte");
    let key = core.cart_lines(None).unwrap()[0].key.clone();
    core.cart_set_line_kitchen_note(None, key.clone(), Some("extra hot".into()))
        .unwrap();
    core.cart_set_kitchen_note(None, Some("table by the door".into()))
        .unwrap();
    core.hold_cart(None, "Latte".into(), None, None).unwrap();

    // The next order rung into this cart starts clean.
    put(&core, None, "Latte");
    assert_eq!(core.cart_lines(None).unwrap()[0].kitchen_note, None);
    assert_eq!(cart::kitchen_note(&core.store, None).unwrap(), None);
    core.hold_cart(None, "Second".into(), None, None).unwrap();

    let id = core
        .list_drafts()
        .unwrap()
        .into_iter()
        .find(|d| d.name == "Latte")
        .unwrap()
        .id;
    core.switch_to_draft(None, id, None, None).unwrap();
    assert_eq!(
        core.cart_lines(None).unwrap()[0].kitchen_note.as_deref(),
        Some("extra hot")
    );
    assert_eq!(
        cart::kitchen_note(&core.store, None).unwrap().as_deref(),
        Some("table by the door")
    );
}

// ── today's prices ───────────────────────────────────────────────────────────

const TEA: &str = "00000000-0000-0000-0000-0000000000f1";
const CAKE: &str = "00000000-0000-0000-0000-0000000000f2";

fn item(id: &str, name: &str, price: i64) -> serde_json::Value {
    json!({
        "base_price": price, "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
        "id": id, "org_id": testkit::ORG, "is_active": true, "name": name,
        "name_translations": {}, "description_translations": {}, "addon_slots": [],
        "allowed_addon_ids": [], "optional_fields": [], "recipes": [], "sizes": [],
    })
}

fn menu_of(core: &MadarCore, items: &[serde_json::Value]) {
    core.store
        .kv_put(
            menu::K_MENU_ITEMS,
            &serde_json::Value::Array(items.to_vec()).to_string(),
        )
        .unwrap();
    core.invalidate_catalog_cache();
}

#[test]
fn a_resumed_order_rings_at_todays_prices_and_says_what_moved() {
    let core = device();
    menu_of(&core, &[item(TEA, "Tea", 3000), item(CAKE, "Cake", 4500)]);
    core.cart_add_configured(None, TEA.into(), None, vec![], vec![], 2, None)
        .unwrap();
    core.cart_add_configured(None, CAKE.into(), None, vec![], vec![], 1, None)
        .unwrap();
    core.hold_cart(None, "Window".into(), None, None).unwrap();
    let id = core.list_drafts().unwrap()[0].id.clone();

    // The menu moved while it waited: the tea went up, the cake came off.
    menu_of(&core, &[item(TEA, "Tea", 3500)]);
    let view = core.switch_to_draft(None, id, None, None).unwrap();

    let tea = view.lines.iter().find(|l| l.name == "Tea").unwrap();
    assert_eq!(tea.unit_price_minor, 3500, "today's price");
    assert_eq!(tea.line_total_minor, 7000);
    let cake = view.lines.iter().find(|l| l.name == "Cake").unwrap();
    assert_eq!(cake.unit_price_minor, 4500, "kept as parked, never dropped");
    assert_eq!(view.notices.len(), 2, "{:?}", view.notices);
    assert!(
        view.notices[0].starts_with("Prices changed since this order was parked: Tea"),
        "{:?}",
        view.notices
    );
    assert!(
        view.notices[0].contains("30.00") && view.notices[0].contains("35.00"),
        "{:?}",
        view.notices
    );
    assert!(view.notices[1].contains("Cake"), "{:?}", view.notices);
    assert_eq!(core.cart_totals(None).unwrap().subtotal_minor, 7000 + 4500);
}

/// Switched off while it waited, the item or only its size: kept as parked and
/// named, never rung at another size's price.
#[test]
fn a_resumed_line_no_longer_sold_keeps_its_price_and_is_named() {
    let latte = |on: bool, large_on: bool| {
        let mut it = item(TEA, "Latte", 5500);
        it["is_active"] = json!(on);
        it["sizes"] = json!([
            { "id": "00000000-0000-0000-0000-000000000501", "label": "Small", "price_override": 5500, "is_active": true },
            { "id": "00000000-0000-0000-0000-000000000502", "label": "Large", "price_override": 7500, "is_active": large_on },
        ]);
        it
    };
    for (now, named) in [
        (latte(true, true), false),
        (latte(true, false), true),
        (latte(false, true), true),
    ] {
        let core = device();
        menu_of(&core, &[latte(true, true)]);
        core.cart_add_configured(
            None,
            TEA.into(),
            Some("Large".into()),
            vec![],
            vec![],
            1,
            None,
        )
        .unwrap();
        core.hold_cart(None, "Window".into(), None, None).unwrap();
        menu_of(&core, &[now]);
        let id = core.list_drafts().unwrap()[0].id.clone();
        let view = core.switch_to_draft(None, id, None, None).unwrap();
        assert_eq!(view.lines[0].unit_price_minor, 7500);
        assert_eq!(
            view.notices
                .iter()
                .any(|n| n.contains("check before charging: Latte")),
            named,
            "{:?}",
            view.notices
        );
    }
}

#[test]
fn a_resume_with_nothing_changed_says_nothing() {
    let core = device();
    menu_of(&core, &[item(TEA, "Tea", 3000)]);
    core.cart_add_configured(None, TEA.into(), None, vec![], vec![], 1, None)
        .unwrap();
    core.hold_cart(None, "Window".into(), None, None).unwrap();
    let id = core.list_drafts().unwrap()[0].id.clone();
    let view = core.switch_to_draft(None, id, None, None).unwrap();
    assert!(view.notices.is_empty(), "{:?}", view.notices);
    assert_eq!(view.lines[0].unit_price_minor, 3000);
}

// ── a sign-out ───────────────────────────────────────────────────────────────

#[test]
fn a_sign_out_keeps_what_was_added_to_an_order_resumed_onto_a_table() {
    let core = device();
    let table = "00000000-0000-0000-0000-0000000000d4";
    held::save_floor(
        &core.store,
        "[]",
        &json!([{ "id": table, "label": "T4", "status": "free" }]).to_string(),
    )
    .unwrap();
    put(&core, None, "Soup");
    core.hold_cart_on_table(None, "Booth".into(), None, None, Some(table.into()))
        .unwrap();
    let id = core.list_drafts().unwrap()[0].id.clone();
    let landed = core.switch_to_draft(None, id.clone(), None, None).unwrap();
    assert_eq!(landed.table_id.as_deref(), Some(table));
    core.cart_add(
        Some(table.into()),
        "item-bread".into(),
        "Bread".into(),
        1500,
    )
    .unwrap();

    core.logout(false).unwrap();
    sign_in(&core, ALI, "Ali");

    let d = core.list_drafts().unwrap();
    assert_eq!(d.len(), 1);
    assert_eq!(d[0].id, id, "the same order");
    assert_eq!(
        d[0].item_count, 2,
        "the bread added after the resume is kept"
    );
    assert_eq!(d[0].table_id.as_deref(), Some(table), "still on its table");
}

// ── both A1 halves together (fix/a1-customer + fix/a1-parked) ────────────────

const MONA: &str = "00000000-0000-0000-0000-0000000000c1";
const TAPPED: &str = "00000000-0000-0000-0000-0000000000c9";

/// Everything a resume puts back, read straight from the store: the parked
/// orders, and the counter cart's lines, meta and kitchen notes.
fn resume_state(core: &MadarCore) -> (Option<String>, serde_json::Value, cart::CartMeta) {
    (
        core.store.kv_get(held::K_HELD_MIRROR).unwrap(),
        cart::cart_payload(&core.store, None).unwrap(),
        cart::meta(&core.store, None).unwrap(),
    )
}

#[test]
fn a_parked_order_comes_back_whole_in_one_commit_customer_guest_covers_and_notes() {
    let core = device();
    menu_of(&core, &[item(TEA, "Tea", 3000)]);
    core.cart_add_configured(None, TEA.into(), None, vec![], vec![], 2, None)
        .unwrap();
    // Mona's order: her on it (a1-customer), her guest name and covers, a
    // note for the cook on the line and one for the whole order (a1-parked).
    core.cart_set_customer(None, Some(MONA.into()), Some("Mona Adel".into()))
        .unwrap();
    let mut meta = core.cart_meta(None).unwrap();
    meta.guest_name = Some("Mona A.".into());
    meta.covers = Some(2);
    core.cart_set_meta(None, meta).unwrap();
    let key = core.cart_lines(None).unwrap()[0].key.clone();
    core.cart_set_line_kitchen_note(None, key, Some("extra hot".into()))
        .unwrap();
    core.cart_set_kitchen_note(None, Some("table by the door".into()))
        .unwrap();
    core.hold_cart(None, "Mona Adel".into(), None, None)
        .unwrap();
    let id = core.list_drafts().unwrap()[0].id.clone();

    // Parked: nothing of her order is left in the cart.
    let spent = core.cart_meta(None).unwrap();
    assert_eq!(
        (spent.customer_id, spent.guest_name, spent.covers),
        (None, None, None),
        "the spent cart forgets her"
    );
    assert_eq!(core.cart_kitchen_note(None).unwrap(), None);
    // The empty cart now holds someone else for the next sale (a tap), and
    // the tea went up while her order waited.
    core.cart_set_customer(None, Some(TAPPED.into()), Some("Tapped".into()))
        .unwrap();
    menu_of(&core, &[item(TEA, "Tea", 3500)]);

    // Cut the resume short at every store access in turn: each cut lands
    // NOTHING of it (one commit), so the order is still parked with all of
    // her on it and the cart still holds the tapped customer, never half of
    // each. The parks on the way, the claim, the cart, the customer, the
    // guest and covers, the notes and the re-price all commit together.
    let before = resume_state(&core);
    let mut cut = 0;
    let view = loop {
        assert!(cut < 2000, "the resume never landed");
        core.store.inject_fault(cut, FaultKind::WritesFail);
        let res = core.switch_to_draft(None, id.clone(), None, None);
        let fired = core.store.fault_armed();
        core.store.clear_faults();
        if !fired {
            break res.expect("an uncut resume lands");
        }
        assert!(res.is_err(), "a cut resume says so (access {cut})");
        assert_eq!(
            resume_state(&core),
            before,
            "a resume cut at access {cut} changed something"
        );
        cut += 1;
    };
    assert!(cut > 3, "the sweep reached inside the resume ({cut} cuts)");

    // Uncut: she, her guest and covers and both notes are back, at today's
    // price, and the teller is told what moved.
    let back = core.cart_meta(None).unwrap();
    assert_eq!(
        back.customer_id.as_deref(),
        Some(MONA),
        "hers, not the tap's"
    );
    assert_eq!(back.customer_name.as_deref(), Some("Mona Adel"));
    assert_eq!(back.guest_name.as_deref(), Some("Mona A."));
    assert_eq!(back.covers, Some(2));
    assert_eq!(back.name, "Mona Adel");
    assert_eq!(back.draft_id.as_deref(), Some(id.as_str()));
    let tea = &core.cart_lines(None).unwrap()[0];
    assert_eq!(tea.unit_price_minor, 3500, "today's price");
    assert_eq!(
        tea.kitchen_note.as_deref(),
        Some("extra hot"),
        "the line's note follows it through the re-price"
    );
    assert_eq!(
        core.cart_kitchen_note(None).unwrap().as_deref(),
        Some("table by the door")
    );
    assert_eq!(view.notices.len(), 1, "{:?}", view.notices);
    assert!(
        view.notices[0].starts_with("Prices changed since this order was parked: Tea"),
        "{:?}",
        view.notices
    );
    assert_eq!(
        held::get(&core.store, &id).unwrap().unwrap().status,
        "resumed"
    );
    assert!(
        core.list_drafts().unwrap().is_empty(),
        "in hand, not on the strip"
    );
}

// ── deals on a re-priced order (review S1) ──────────────────────────────────

const TWO_TEAS: &str = "00000000-0000-0000-0000-0000000000e7";
const TEA_FREE: &str = "00000000-0000-0000-0000-0000000000e8";

fn deals_of(core: &MadarCore, rows: serde_json::Value) {
    core.store.kv_put(menu::K_DEALS, &rows.to_string()).unwrap();
    core.invalidate_catalog_cache();
}

fn two_teas_for_50() -> serde_json::Value {
    json!({ "id": TWO_TEAS, "name": "2 teas for 50", "name_translations": {},
            "kind": "n_for_price", "qty": 2, "price": 5000, "sort": 0, "is_active": true,
            "pool": [{ "menu_item_id": TEA }] })
}

/// Two teas at 30 with `deal` applied, parked as "Window"; the order's id
/// and its total as the teller saw it.
fn park_two_teas(core: &MadarCore, deal: &str) -> (String, i64) {
    core.cart_add_configured(None, TEA.into(), None, vec![], vec![], 2, None)
        .unwrap();
    core.cart_apply_deal(None, deal.into()).unwrap();
    assert_eq!(core.cart_applied_deals(None).len(), 1, "the deal is on");
    let total = core.cart_totals(None).unwrap().total_minor;
    core.hold_cart(None, "Window".into(), None, None).unwrap();
    (core.list_drafts().unwrap()[0].id.clone(), total)
}

fn cut(core: &MadarCore) -> i64 {
    core.cart_lines(None)
        .unwrap()
        .iter()
        .map(|l| l.deal_cut_minor)
        .sum()
}

#[test]
fn a_deal_on_a_repriced_order_is_kept_at_todays_prices() {
    let core = device();
    menu_of(&core, &[item(TEA, "Tea", 3000)]);
    deals_of(&core, json!([two_teas_for_50()]));
    let (id, before) = park_two_teas(&core, TWO_TEAS);

    // Tea went up while it waited: 2 x 35 is still "2 for 50".
    menu_of(&core, &[item(TEA, "Tea", 3500)]);
    let view = core.switch_to_draft(None, id, None, None).unwrap();

    let applied = core.cart_applied_deals(None);
    assert_eq!(applied.len(), 1, "the deal stays: {:?}", view.notices);
    assert_eq!(applied[0].discount_minor, 2000, "70 - 50 at today's prices");
    assert_eq!(cut(&core), 2000, "the lines carry the same cut");
    assert_eq!(
        core.cart_totals(None).unwrap().total_minor,
        before,
        "still 2 for 50: what the teller sees is what is charged"
    );
    assert_eq!(view.notices.len(), 1, "{:?}", view.notices);
    assert!(
        !view.notices[0].contains("no longer applies"),
        "{:?}",
        view.notices
    );
    // Nothing waits to replace the resume's toast.
    assert!(core.take_deal_notices(None).is_empty());
}

#[test]
fn a_deal_a_repriced_order_no_longer_earns_is_said_with_the_prices() {
    let core = device();
    menu_of(&core, &[item(TEA, "Tea", 3000)]);
    deals_of(&core, json!([two_teas_for_50()]));
    let (id, _) = park_two_teas(&core, TWO_TEAS);

    // Tea went down: 2 x 24 is under 50, so the deal gives nothing.
    menu_of(&core, &[item(TEA, "Tea", 2400)]);
    let view = core.switch_to_draft(None, id, None, None).unwrap();

    assert!(core.cart_applied_deals(None).is_empty());
    assert_eq!(cut(&core), 0);
    assert_eq!(core.cart_totals(None).unwrap().subtotal_minor, 4800);
    assert_eq!(view.notices.len(), 1, "ONE notice: {:?}", view.notices);
    let said = &view.notices[0];
    assert!(
        said.starts_with("Prices changed since this order was parked: Tea"),
        "{said}"
    );
    assert!(
        said.contains("· Deal “2 teas for 50” no longer applies"),
        "{said}"
    );
    assert!(core.take_deal_notices(None).is_empty(), "not said twice");
}

#[test]
fn a_free_item_deal_follows_the_new_price() {
    let core = device();
    menu_of(&core, &[item(TEA, "Tea", 3000)]);
    deals_of(
        &core,
        json!([{ "id": TEA_FREE, "name": "Second tea free", "name_translations": {},
                 "kind": "buy_get", "qty": 1, "get_qty": 1, "get_percent": 100, "sort": 0,
                 "is_active": true, "pool": [{ "menu_item_id": TEA }] }]),
    );
    let (id, _) = park_two_teas(&core, TEA_FREE);

    menu_of(&core, &[item(TEA, "Tea", 3500)]);
    core.switch_to_draft(None, id, None, None).unwrap();

    let applied = core.cart_applied_deals(None);
    assert_eq!(applied.len(), 1);
    assert_eq!(
        applied[0].discount_minor, 3500,
        "the free tea is free at its new price"
    );
    assert_eq!(cut(&core), 3500);
    assert_eq!(
        core.cart_totals(None).unwrap().subtotal_minor,
        3500,
        "70 less the free one"
    );
}
