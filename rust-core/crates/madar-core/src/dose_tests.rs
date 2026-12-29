//! The dose on the till, end to end through the real core: the rule reaching
//! the catalogue by every path, the sheet's wheel view, the cart line and its
//! price against madar-shared's rule, the order request and the outbox, the
//! chit and the receipt, and a server that sends no dose rule at all.

use serde_json::{json, Value};

use crate::dose::DoseSelection;
use crate::testkit;
use crate::{cart, checkout, compact_menu, menu, receipt, MadarCore};

const LATTE: &str = "00000000-0000-0000-0000-0000000000a1";
const TEA: &str = "00000000-0000-0000-0000-0000000000a2";
const COFFEE: &str = "00000000-0000-0000-0000-0000000000d1";
const SHOT: &str = "00000000-0000-0000-0000-0000000000d2";
const RETIRED: &str = "00000000-0000-0000-0000-0000000000d3";
const G_DOSE: &str = "00000000-0000-0000-0000-0000000000f1";
const G_EXTRAS: &str = "00000000-0000-0000-0000-0000000000f2";
const CASH: &str = "00000000-0000-0000-0000-0000000000e1";

/// 0 to 20 g in halves; 16 g unless the size says otherwise (Small 14,
/// Large 18). In ticks at one decimal.
fn rule() -> Value {
    json!({ "min": 0, "max": 200, "step": 5, "default": 160, "decimals": 1, "unit": "g",
            "by_size": [{ "label": "Small", "amount": 140 }, { "label": "Large", "amount": 180 }] })
}

/// The latte's `/menu-items?full=true` row: Small 6000 / Medium 7500 / Large
/// 9000, an Extras group (a shot) and the coffee group, a DOSE when `amount`
/// is given. Its first option is retired, so the group sells the second.
fn latte(amount: Option<Value>) -> Value {
    let sizes = [("Small", 6000), ("Medium", 7500), ("Large", 9000)];
    let mut dose = json!({ "id": G_DOSE, "min": 0, "is_required": false, "effect": "adds",
        "legacy_type": null, "included": null,
        "options": [
            { "id": RETIRED, "price": 70, "branch_price": null, "is_default": false, "is_active": false },
            { "id": COFFEE, "price": 50, "branch_price": null, "is_default": false, "is_active": true }] });
    if let Some(a) = amount {
        dose["amount"] = a;
    }
    json!({
        "base_price": 6000, "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
        "id": LATTE, "org_id": testkit::ORG, "is_active": true, "name": "Latte",
        "name_translations": {}, "description_translations": {}, "addon_slots": [],
        "allowed_addon_ids": [], "optional_fields": [], "recipes": [],
        "sizes": sizes.iter().enumerate().map(|(n, (label, price))| json!({
            "id": format!("00000000-0000-0000-0000-00000c{n:03}0a1"), "is_active": true,
            "label": label, "menu_item_id": LATTE, "price_override": price })).collect::<Vec<_>>(),
        "pricing": {
            "id": LATTE, "branch_price": null, "default_recipe_size": null, "recipe": [], "bases": [],
            "optionals": [],
            "sizes": sizes.iter().map(|(label, price)| json!({
                "label": label, "price": price, "is_active": true, "branch_price": null })).collect::<Vec<_>>(),
            "groups": [
                { "id": G_EXTRAS, "min": 0, "is_required": false, "effect": "adds", "legacy_type": null,
                  "included": null,
                  "options": [{ "id": SHOT, "price": 1500, "branch_price": null, "is_default": false, "is_active": true }] },
                dose ],
        },
    })
}

fn tea() -> Value {
    json!({
        "base_price": 3000, "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
        "id": TEA, "org_id": testkit::ORG, "is_active": true, "name": "Tea",
        "name_translations": {}, "description_translations": {}, "addon_slots": [],
        "allowed_addon_ids": [], "optional_fields": [], "recipes": [], "sizes": [],
    })
}

fn addon(id: &str, name: &str, ar: &str, price: i64) -> Value {
    json!({ "addon_type": "extra", "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
            "default_price": price, "id": id, "is_active": true, "name": name,
            "name_translations": { "ar": ar }, "org_id": testkit::ORG,
            "ingredients": [{ "ingredient_name": "Beans", "ingredient_unit": "g", "quantity_used": 1 }] })
}

fn unified() -> Value {
    let opt = |id: &str, name: &str, price: i64| json!({ "id": id, "name": name, "price": price, "is_available": true });
    json!({ "catalog_revision": 1, "items": [{ "id": LATTE, "modifier_groups": [
        { "group_id": G_EXTRAS, "name": "Extras", "selection_type": "multi", "min": 0,
          "is_required": false, "effect": "adds", "options": [opt(SHOT, "Extra shot", 1500)] },
        { "group_id": G_DOSE, "name": "Coffee dose", "name_translations": { "ar": "جرعة القهوة" },
          "selection_type": "multi", "min": 0, "is_required": false, "effect": "adds",
          "options": [opt(COFFEE, "Coffee", 50)] },
    ]}]})
}

/// The catalogue as a till holds it. `amount` = the coffee group's dose rule
/// (`None` = a server that sends none).
fn seed(core: &MadarCore, amount: Option<Value>) {
    core.store
        .kv_put(
            menu::K_MENU_ITEMS,
            &json!([latte(amount), tea()]).to_string(),
        )
        .unwrap();
    core.store
        .kv_put(
            menu::K_ADDONS,
            &json!([
                addon(COFFEE, "Coffee", "قهوة", 50),
                addon(SHOT, "Extra shot", "شوت إضافي", 1500)
            ])
            .to_string(),
        )
        .unwrap();
    core.store
        .kv_put(menu::K_UNIFIED, &unified().to_string())
        .unwrap();
    core.store
        .kv_put(
            menu::K_PAYMENT_METHODS,
            r##"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}]"##,
        )
        .unwrap();
    core.invalidate_catalog_cache();
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        let caps = ["orders.create", "payments.create", "till.open"]
            .map(String::from)
            .to_vec();
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: caps,
            ..Default::default()
        });
    }
}

async fn core_with(amount: Option<Value>) -> std::sync::Arc<MadarCore> {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed(&core, amount);
    core
}

fn dial(ticks: i64) -> Vec<DoseSelection> {
    vec![DoseSelection {
        option_id: COFFEE.into(),
        ticks,
    }]
}

fn sel(id: &str, qty: i64) -> cart::AddonSelection {
    cart::AddonSelection {
        addon_item_id: id.into(),
        qty,
    }
}

fn add(
    core: &MadarCore,
    size: &str,
    addons: Vec<cart::AddonSelection>,
    doses: Vec<DoseSelection>,
) -> cart::CartLineView {
    core.cart_add_configured_dosed(
        None,
        LATTE.into(),
        Some(size.into()),
        addons,
        doses,
        vec![],
        1,
        None,
    )
    .unwrap()
    .pop()
    .expect("a line")
}

fn coffee(line: &cart::CartLineView) -> &cart::CartAddonView {
    line.addons
        .iter()
        .find(|a| a.addon_item_id == COFFEE)
        .expect("the dose is on the line")
}

fn pay(amount: i64) -> checkout::CheckoutInput {
    checkout::CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: CASH.into(),
        amount_tendered_minor: amount,
        tip_minor: 0,
        tip_payment_method_id: None,
        customer_name: None,
        notes: None,
        splits: vec![],
        loyalty_customer_id: None,
        dine_in: false,
        customer_id: None,
        loyalty_redemptions: vec![],
    }
}

/// The queued sale's request, as the outbox will replay it.
fn order_request(core: &MadarCore) -> Value {
    let op = core
        .store
        .pending()
        .unwrap()
        .into_iter()
        .find(|i| i.op_type == "create_order")
        .expect("a queued sale");
    let (env, _) = core.replay_envelope(&op).map_err(|_| "envelope").unwrap();
    env["request"].clone()
}

/// The rule's own answer for the latte: madar-shared's `price_line` over the
/// view the mirror rebuilds.
fn by_the_rule(core: &MadarCore, size: &str, picks: &[(&str, i64)]) -> madar_catalog::PricedLine {
    let catalog = core.catalog().unwrap();
    let item = catalog.items.iter().find(|i| i.id == LATTE).unwrap();
    let view = catalog.pricing.view_for(item, &catalog.addons);
    madar_catalog::price_line(
        &view,
        &madar_catalog::Selection {
            size_label: Some(size.into()),
            options: picks
                .iter()
                .map(|(id, q)| madar_catalog::Pick {
                    id: (*id).into(),
                    quantity: *q,
                })
                .collect(),
            optionals: vec![],
            as_dialled: false,
        },
    )
    .unwrap()
}

// ── the rule reaches the catalogue ──────────────────────────────────────────

/// What the pricing mirror holds for the latte's coffee group.
fn mirrored_rule(core: &MadarCore) -> Option<madar_catalog::view::AmountView> {
    let catalog = core.catalog().unwrap();
    let item = catalog.items.iter().find(|i| i.id == LATTE).unwrap();
    let view = catalog.pricing.view_for(item, &catalog.addons);
    view.item
        .groups
        .iter()
        .find(|g| g.id == G_DOSE)
        .and_then(|g| g.amount.clone())
}

fn the_rule() -> madar_catalog::view::AmountView {
    serde_json::from_value(rule()).unwrap()
}

#[tokio::test]
async fn the_full_menu_carries_the_rule() {
    let core = core_with(Some(rule())).await;
    assert_eq!(mirrored_rule(&core), Some(the_rule()));
    assert_eq!(mirrored_rule(&core).unwrap().by_size.len(), 2);
}

/// The compact body moves each group's options out of the item; the rule is
/// the group's own and stays on it through the re-expansion.
#[tokio::test]
async fn the_compact_menu_re_expands_with_the_rule() {
    let mut item = latte(Some(rule()));
    let mut options = serde_json::Map::new();
    for g in item
        .pointer_mut("/pricing/groups")
        .and_then(Value::as_array_mut)
        .unwrap()
    {
        let o = g.as_object_mut().unwrap().remove("options").unwrap();
        options.insert(g["id"].as_str().unwrap().to_string(), o);
    }
    let compact = json!({ "shape": "compact-1", "items": [item, tea()], "group_options": options })
        .to_string();
    let stored = compact_menu::rows_to_store(compact).unwrap();

    let core = core_with(None).await;
    core.store.kv_put(menu::K_MENU_ITEMS, &stored).unwrap();
    core.invalidate_catalog_cache();
    assert_eq!(mirrored_rule(&core), Some(the_rule()));
    let doses = core
        .list_item_doses(LATTE.into(), Some("Small".into()))
        .unwrap();
    assert_eq!(doses.len(), 1, "and its option came back with it");
    assert_eq!(doses[0].option_id, COFFEE);
}

/// A `menu_item` feed row rewrites the item's groups in the unified mirror
/// (names, options). The rule lives on the menu row's pricing view, so the
/// dose is still a dose after the pull, and still not an add-on to tick.
#[tokio::test]
async fn a_menu_item_feed_row_leaves_the_rule_in_place() {
    let core = core_with(Some(rule())).await;
    let mut row = unified()["items"][0].clone();
    row["seq"] = json!(9);
    row["modifier_groups"][1]["name"] = json!("Beans");
    let current = core.store.kv_get(menu::K_UNIFIED).unwrap();
    let next = menu::unified_with_feed_groups(current.as_deref(), &[row])
        .expect("the feed changed a group");
    core.store.kv_put(menu::K_UNIFIED, &next).unwrap();
    core.invalidate_catalog_cache();

    assert_eq!(mirrored_rule(&core), Some(the_rule()));
    let doses = core.list_item_doses(LATTE.into(), None).unwrap();
    assert_eq!(
        doses[0].name, "Beans",
        "the group's new name, from the feed"
    );
    let groups = core.list_item_modifier_groups(LATTE.into()).unwrap();
    assert!(groups.iter().all(|g| g.group_id != G_DOSE));
}

#[tokio::test]
async fn a_menu_without_a_dose_reads_exactly_as_it_did() {
    let core = core_with(None).await;
    assert_eq!(mirrored_rule(&core), None);
    // The stored row has no `amount` key at all, and the view serializes none.
    let catalog = core.catalog().unwrap();
    let item = catalog.items.iter().find(|i| i.id == LATTE).unwrap();
    let view = catalog.pricing.view_for(item, &catalog.addons);
    let expected: madar_catalog::ItemView =
        serde_json::from_value(latte(None)["pricing"].clone()).unwrap();
    assert_eq!(view.item, expected);
    assert!(!serde_json::to_string(&view.item)
        .unwrap()
        .contains("amount"));
}

// ── the sheet's wheel ───────────────────────────────────────────────────────

#[tokio::test]
async fn the_sheet_gets_a_wheel_it_can_show_without_deciding_anything() {
    let core = core_with(Some(rule())).await;
    let doses = core
        .list_item_doses(LATTE.into(), Some("Small".into()))
        .unwrap();
    assert_eq!(doses.len(), 1);
    let d = &doses[0];
    assert_eq!(
        (d.group_id.as_str(), d.name.as_str(), d.option_id.as_str()),
        (G_DOSE, "Coffee dose", COFFEE)
    );
    assert_eq!(d.unit.as_deref(), Some("g"));
    assert_eq!(d.unit_price_minor, 50);
    // Every stop, least first, in the rule's step, ready to show.
    assert_eq!(d.stops.len(), 41);
    let labels: Vec<&str> = d.stops.iter().map(|s| s.label.as_str()).collect();
    assert_eq!(&labels[..4], ["0.0", "0.5", "1.0", "1.5"]);
    assert_eq!(labels.last(), Some(&"20.0"));
    assert_eq!(
        (d.stops[0].ticks, d.stops[1].ticks, d.stops[40].ticks),
        (0, 5, 200)
    );
    // It starts at the size's own amount, which is one of its stops.
    assert_eq!(d.start_ticks, 140);
    assert!(d.stops.iter().any(|s| s.ticks == d.start_ticks));
    let start = |size: Option<&str>| {
        core.list_item_doses(LATTE.into(), size.map(str::to_string))
            .unwrap()[0]
            .start_ticks
    };
    assert_eq!(start(Some("Large")), 180);
    assert_eq!(
        start(Some("Medium")),
        160,
        "a size that names none takes the group's"
    );
    assert_eq!(start(None), 160);
    // An item with no dose has no wheel.
    assert!(core.list_item_doses(TEA.into(), None).unwrap().is_empty());
}

/// One drink, two sizes: a Small dials up to 15 g, a Large up to the group's
/// 20. The wheel stops where the size does, and a dose dialled past it (at
/// another size, or by a sheet that kept it) is sold at the ceiling.
#[tokio::test]
async fn a_sizes_own_ceiling_ends_its_wheel_and_holds_its_line() {
    let mut r = rule();
    r["by_size"] =
        json!([{ "label": "Small", "amount": 35, "max": 150 }, { "label": "Large", "amount": 70 }]);
    let core = core_with(Some(r)).await;
    let wheel = |size: &str| {
        core.list_item_doses(LATTE.into(), Some(size.into()))
            .unwrap()
            .remove(0)
    };
    let small = wheel("Small");
    assert_eq!(small.stops.last().unwrap().ticks, 150);
    assert_eq!(small.stops.len(), 31);
    assert_eq!(small.start_ticks, 35);
    let large = wheel("Large");
    assert_eq!(
        (large.stops.last().unwrap().ticks, large.start_ticks),
        (200, 70)
    );

    let line = add(&core, "Small", vec![], dial(180));
    assert_eq!(
        coffee(&line).dose.unwrap().ticks,
        150,
        "held to the Small's 15.0"
    );
    core.cart_clear(None).unwrap();
    let line = add(&core, "Large", vec![], dial(180));
    assert_eq!(coffee(&line).dose.unwrap().ticks, 180);
}

/// A drink with nothing attached offers nothing (a shop, 2026-12-04: a lemonade
/// opened with the shop's coffee and extras on it). The unified menu lists
/// the tea with no group, so the legacy "every add-on of the shop" reading
/// does not apply; an item the unified menu does not list at all still gets it.
#[tokio::test]
async fn an_item_listed_with_no_group_offers_no_add_ons() {
    let core = core_with(Some(rule())).await;
    // Not listed: the legacy projection, every add-on by its type.
    assert!(!core
        .list_item_modifier_groups(TEA.into())
        .unwrap()
        .is_empty());
    let mut doc = unified();
    doc["items"]
        .as_array_mut()
        .unwrap()
        .push(json!({ "id": TEA, "modifier_groups": [] }));
    core.store
        .kv_put(menu::K_UNIFIED, &doc.to_string())
        .unwrap();
    core.invalidate_catalog_cache();
    assert!(core
        .list_item_modifier_groups(TEA.into())
        .unwrap()
        .is_empty());
    // The latte keeps its own.
    assert_eq!(
        core.list_item_modifier_groups(LATTE.into()).unwrap().len(),
        1
    );
}

#[tokio::test]
async fn the_wheel_is_named_in_the_tills_language() {
    let core = core_with(Some(rule())).await;
    core.set_locale("ar".into());
    core.invalidate_catalog_cache();
    let d = core.list_item_doses(LATTE.into(), None).unwrap().remove(0);
    assert_eq!(d.name, "جرعة القهوة");
}

#[tokio::test]
async fn the_dose_option_is_never_also_an_add_on_to_tick() {
    let core = core_with(Some(rule())).await;
    let flat = core.list_item_addons(LATTE.into()).unwrap();
    assert!(flat.iter().all(|a| a.addon_item_id != COFFEE));
    assert!(
        flat.iter().any(|a| a.addon_item_id == SHOT),
        "the other add-ons are still offered"
    );
    let groups = core.list_item_modifier_groups(LATTE.into()).unwrap();
    let ids: Vec<&str> = groups.iter().map(|g| g.group_id.as_str()).collect();
    assert_eq!(ids, [G_EXTRAS]);
    assert!(groups
        .iter()
        .flat_map(|g| &g.options)
        .all(|o| o.id != COFFEE));
}

// ── the line and its price ──────────────────────────────────────────────────

#[tokio::test]
async fn a_line_that_says_nothing_is_made_at_the_sizes_amount() {
    let core = core_with(Some(rule())).await;
    let line = add(&core, "Small", vec![], vec![]);
    let c = coffee(&line);
    let d = c.dose.expect("a dose");
    assert_eq!((d.ticks, d.decimals, d.dialled), (140, 1, false));
    assert_eq!(
        (c.qty, c.price_modifier_minor),
        (1, 700),
        "one line: 14 g at 50"
    );
    assert_eq!(c.name, "Coffee 14.0 g (standard)");
    assert_eq!(line.line_total_minor, 6000 + 700);
    // The plain tap on the tile rings the same line.
    core.cart_clear(None).unwrap();
    let tapped = core
        .cart_add(None, LATTE.into(), "Latte".into(), 6000)
        .unwrap()
        .pop()
        .unwrap();
    assert_eq!(
        coffee(&tapped).dose.unwrap().ticks,
        160,
        "no size: the group's own amount"
    );
}

#[tokio::test]
async fn a_dialled_dose_is_priced_by_the_shared_rule() {
    let core = core_with(Some(rule())).await;
    for (size, ticks) in [
        ("Small", 175),
        ("Large", 5),
        ("Medium", 200),
        ("Small", 999),
        ("Large", 178),
        ("Small", -3),
    ] {
        core.cart_clear(None).unwrap();
        let line = add(&core, size, vec![sel(SHOT, 2)], dial(ticks));
        let rule = by_the_rule(&core, size, &[(SHOT, 2), (COFFEE, ticks)]);
        assert_eq!(line.unit_price_minor, rule.unit_price, "{size} {ticks}");
        assert_eq!(line.line_total_minor, rule.per_unit(), "{size} {ticks}");
        let sold = rule.options.options.iter().find(|o| o.id == COFFEE);
        match sold {
            Some(o) => {
                let c = coffee(&line);
                assert_eq!(
                    c.dose.unwrap().ticks,
                    o.dose.unwrap().ticks,
                    "{size} {ticks}"
                );
                assert_eq!(
                    (c.qty, c.price_modifier_minor),
                    (1, o.unit_price),
                    "{size} {ticks}"
                );
                assert!(c.dose.unwrap().dialled);
            }
            None => assert!(coffee(&line).is_zero_dose(), "{size} {ticks}"),
        }
    }
    // 17.5 g at 50 a gram, and the half step: 17.8 snaps down to 17.5.
    core.cart_clear(None).unwrap();
    let line = add(&core, "Large", vec![], dial(178));
    assert_eq!(
        (
            coffee(&line).name.as_str(),
            coffee(&line).price_modifier_minor
        ),
        ("Coffee 17.5 g (standard 18.0 g)", 875)
    );
    assert_eq!(line.line_total_minor, 9000 + 875);
}

#[tokio::test]
async fn zero_is_an_answer_kept_on_the_line_and_free() {
    let core = core_with(Some(rule())).await;
    let line = add(&core, "Small", vec![], dial(0));
    let c = coffee(&line);
    assert!(c.is_zero_dose());
    assert_eq!((c.dose.unwrap().ticks, c.dose.unwrap().dialled), (0, true));
    assert_eq!(
        (c.qty, c.price_modifier_minor, c.name.as_str()),
        (1, 0, "Coffee 0.0 g")
    );
    assert_eq!(line.line_total_minor, 6000, "and NOT the 14 g default");
    assert_eq!(by_the_rule(&core, "Small", &[(COFFEE, 0)]).per_unit(), 6000);
    assert_eq!(core.cart_totals(None).unwrap().subtotal_minor, 6000);
}

/// A dose option named as an ordinary add-on (an older sheet, a remembered
/// configuration) says nothing about the dose, as the server reads it.
#[tokio::test]
async fn a_ticked_dose_option_is_not_one_gram() {
    let core = core_with(Some(rule())).await;
    let line = add(&core, "Small", vec![sel(COFFEE, 1)], vec![]);
    assert_eq!(
        line.addons
            .iter()
            .filter(|a| a.addon_item_id == COFFEE)
            .count(),
        1
    );
    assert_eq!(coffee(&line).dose.unwrap().ticks, 140);
}

#[tokio::test]
async fn lines_merge_on_the_same_dose_only() {
    let core = core_with(Some(rule())).await;
    add(&core, "Small", vec![], dial(175));
    add(&core, "Small", vec![], dial(175));
    add(&core, "Small", vec![], dial(180));
    add(&core, "Small", vec![], dial(0));
    let lines = core.cart_lines(None).unwrap();
    let got: Vec<(i64, i64)> = lines
        .iter()
        .map(|l| (coffee(l).dose.unwrap().ticks, l.qty))
        .collect();
    assert_eq!(got, [(175, 2), (180, 1), (0, 1)]);
}

/// Reopening a line and changing its size: the core re-starts a dose nobody
/// dialled at the new size's amount and keeps one that was dialled.
#[tokio::test]
async fn a_new_size_restarts_the_dose_unless_it_was_dialled() {
    let core = core_with(Some(rule())).await;
    let untouched = add(&core, "Small", vec![], vec![]);
    assert!(!coffee(&untouched).dose.unwrap().dialled);
    let moved = core
        .cart_replace_configured_dosed(
            None,
            untouched.key,
            LATTE.into(),
            Some("Large".into()),
            vec![],
            vec![],
            vec![],
            1,
            None,
        )
        .unwrap()
        .pop()
        .unwrap();
    assert_eq!(
        coffee(&moved).dose.unwrap().ticks,
        180,
        "Large starts at 18"
    );

    core.cart_clear(None).unwrap();
    let dialled = add(&core, "Small", vec![], dial(120));
    assert!(coffee(&dialled).dose.unwrap().dialled);
    let kept = core
        .cart_replace_configured_dosed(
            None,
            dialled.key,
            LATTE.into(),
            Some("Large".into()),
            vec![],
            dial(120),
            vec![],
            1,
            None,
        )
        .unwrap()
        .pop()
        .unwrap();
    assert_eq!(coffee(&kept).dose.unwrap().ticks, 120);
}

#[tokio::test]
async fn the_sheets_live_price_follows_the_wheel() {
    let core = core_with(Some(rule())).await;
    let at = |ticks: Option<i64>| {
        core.preview_configured_line_dosed(
            LATTE.into(),
            Some("Small".into()),
            vec![],
            ticks.map(dial).unwrap_or_default(),
            vec![],
            2,
        )
        .unwrap()
    };
    assert_eq!(at(None).unit_total_minor, 6000 + 700);
    assert_eq!(at(Some(175)).unit_total_minor, 6000 + 875);
    assert_eq!(at(Some(175)).line_total_minor, 2 * (6000 + 875));
    assert_eq!(at(Some(0)).unit_total_minor, 6000);
    let words: Vec<String> = at(Some(175)).summary.into_iter().map(|w| w.text).collect();
    assert_eq!(words, ["Small", "Coffee 17.5 g (standard 14.0 g)"]);
    assert_eq!(at(Some(175)).paid[0].amount_minor, 875);
}

#[tokio::test]
async fn the_recipe_preview_follows_the_dose() {
    let core = core_with(Some(rule())).await;
    let beans = |doses: Vec<DoseSelection>| {
        core.compute_recipe_dosed(LATTE.into(), Some("Small".into()), vec![], doses, vec![])
            .unwrap()
            .into_iter()
            .map(|r| (r.ingredient_name, r.quantity))
            .collect::<Vec<_>>()
    };
    assert_eq!(beans(vec![]), [("Beans".to_string(), 14.0)]);
    assert_eq!(beans(dial(175)), [("Beans".to_string(), 17.5)]);
    assert!(beans(dial(0)).is_empty());
}

/// A dose option the till no longer holds (switched off at the branch; the
/// add-on rows move before the menu rows do) is not sold, and the rest of the
/// line is still priced.
#[tokio::test]
async fn a_dose_option_the_till_does_not_hold_is_not_sold() {
    let core = core_with(Some(rule())).await;
    core.store
        .kv_put(
            menu::K_ADDONS,
            &json!([addon(SHOT, "Extra shot", "شوت إضافي", 1500)]).to_string(),
        )
        .unwrap();
    core.invalidate_catalog_cache();
    assert!(core.list_item_doses(LATTE.into(), None).unwrap().is_empty());
    let line = add(&core, "Small", vec![sel(SHOT, 1)], dial(175));
    assert_eq!(line.addons.len(), 1);
    assert_eq!(line.line_total_minor, 6000 + 1500);
}

// ── the shared vectors ──────────────────────────────────────────────────────

/// `dose_vectors.json` through the core's own path: each case's rule on the
/// latte, the line added as the case asks, the amount on the cart line.
#[tokio::test]
async fn the_cart_settles_every_dose_vector_as_the_rule_does() {
    let doc: Value = serde_json::from_str(madar_catalog::vectors::DOSE).unwrap();
    let cases = doc["cases"].as_array().unwrap();
    assert!(cases.len() >= 15);
    let core = core_with(None).await;
    for c in cases {
        seed(&core, Some(c["rule"].clone()));
        core.cart_clear(None).unwrap();
        let doses = c["asked"].as_i64().map(dial).unwrap_or_default();
        let lines = core
            .cart_add_configured_dosed(
                None,
                LATTE.into(),
                c["size"].as_str().map(str::to_string),
                vec![],
                doses,
                vec![],
                1,
                None,
            )
            .unwrap();
        let dose = coffee(&lines[0]).dose.unwrap();
        assert_eq!(dose.ticks, c["amount"].as_i64().unwrap(), "{}", c["name"]);
        assert_eq!(dose.dialled, !c["asked"].is_null(), "{}", c["name"]);
    }
    // What an amount costs: the option's price for one whole unit.
    for c in doc["charges"].as_array().unwrap() {
        let n = |k: &str| c[k].as_i64().unwrap();
        let mut row = latte(Some(
            json!({ "min": 0, "max": n("ticks"), "step": 1, "default": 0, "decimals": n("decimals") }),
        ));
        row["pricing"]["groups"][1]["options"][1]["price"] = json!(n("price"));
        core.store
            .kv_put(menu::K_MENU_ITEMS, &json!([row]).to_string())
            .unwrap();
        core.store
            .kv_put(
                menu::K_ADDONS,
                &json!([addon(COFFEE, "Coffee", "قهوة", n("price"))]).to_string(),
            )
            .unwrap();
        core.invalidate_catalog_cache();
        core.cart_clear(None).unwrap();
        let line = add(&core, "Small", vec![], dial(n("ticks")));
        let charged = line
            .addons
            .iter()
            .find(|a| a.addon_item_id == COFFEE)
            .map_or(0, |a| a.price_modifier_minor);
        assert_eq!(charged, n("charge"), "{}", c["name"]);
    }
    // How an amount is written, on the wheel's stops.
    for f in doc["formats"].as_array().unwrap() {
        let (ticks, decimals) = (
            f["ticks"].as_i64().unwrap(),
            f["decimals"].as_i64().unwrap(),
        );
        seed(
            &core,
            Some(
                json!({ "min": ticks, "max": ticks, "step": 1, "default": ticks, "decimals": decimals }),
            ),
        );
        let d = core.list_item_doses(LATTE.into(), None).unwrap().remove(0);
        assert_eq!(d.stops[0].label, f["text"].as_str().unwrap());
    }
}

// ── the order request and the outbox ────────────────────────────────────────

async fn sold(core: &MadarCore) -> (Value, checkout::ReceiptView) {
    core.open_till(0, None).await.unwrap();
    let receipt = core.checkout(None, pay(1_000_000)).await.unwrap();
    (order_request(core), receipt)
}

fn wire_addon<'a>(req: &'a Value, line: usize, id: &str) -> Option<&'a Value> {
    req["items"][line]["addons"]
        .as_array()
        .unwrap()
        .iter()
        .find(|a| a["addon_item_id"] == id)
}

#[tokio::test]
async fn the_order_sends_the_dose_as_its_amount() {
    let core = core_with(Some(rule())).await;
    add(&core, "Large", vec![sel(SHOT, 2)], dial(175));
    add(&core, "Small", vec![], vec![]);
    let (req, _) = sold(&core).await;

    let dialled = wire_addon(&req, 0, COFFEE).expect("the dose option is on the line");
    assert_eq!(dialled["amount"], json!(17.5), "real units, not ticks");
    assert_eq!(dialled["amount_asked"], json!(true), "someone dialled it");
    assert_eq!(dialled["quantity"], json!(1));
    assert_eq!(dialled["unit_price"], json!(875), "the whole dose's charge");
    // An ordinary add-on goes out exactly as it always did.
    let shot = wire_addon(&req, 0, SHOT).unwrap();
    assert_eq!(
        shot,
        &json!({ "addon_item_id": SHOT, "quantity": 2, "unit_price": 1500 })
    );
    // Nobody dialled the second line: the till still says the amount it rang.
    assert_eq!(wire_addon(&req, 1, COFFEE).unwrap()["amount"], json!(14.0));
    assert!(
        wire_addon(&req, 1, COFFEE)
            .unwrap()
            .get("amount_asked")
            .is_none(),
        "the size's own amount says nothing"
    );
}

#[tokio::test]
async fn a_dialled_zero_reaches_the_request_as_amount_zero() {
    let core = core_with(Some(rule())).await;
    add(&core, "Small", vec![], dial(0));
    let (req, receipt) = sold(&core).await;
    let none = wire_addon(&req, 0, COFFEE).expect("a dose of nothing is still said");
    assert_eq!(none["amount"], json!(0.0));
    assert_eq!(none["quantity"], json!(1));
    assert_eq!(none["unit_price"], json!(0));
    assert_eq!(req["items"][0]["unit_price"], json!(6000));
    // Not a charged add-on on the customer's receipt.
    assert!(receipt.lines[0].addons.is_empty());
    assert_eq!(receipt.lines[0].line_total_minor, 6000);
}

// ── the chit and the receipt ────────────────────────────────────────────────

#[tokio::test]
async fn the_chit_and_the_receipt_read_the_amount_with_its_unit() {
    let core = core_with(Some(rule())).await;
    let line = add(&core, "Large", vec![sel(SHOT, 2)], dial(175));
    // The cart line's words.
    let words: Vec<String> = cart::line_words(&line)
        .into_iter()
        .map(|w| w.text)
        .collect();
    assert_eq!(
        words,
        ["Large", "Extra shot ×2", "Coffee 17.5 g (standard 18.0 g)"]
    );
    // The kitchen chit.
    let chit = receipt::slip_item_for_cart_line(&line);
    assert_eq!(
        chit.modifiers,
        ["Extra shot x2", "Coffee 17.5 g (standard 18.0 g)"]
    );
    // The receipt: one add-on line at the dose's whole charge.
    let (_, receipt) = sold(&core).await;
    let printed: Vec<(&str, i64)> = receipt.lines[0]
        .addons
        .iter()
        .map(|a| (a.name.as_str(), a.price_minor))
        .collect();
    assert_eq!(
        printed,
        [
            ("Extra shot ×2", 3000),
            ("Coffee 17.5 g (standard 18.0 g)", 875)
        ]
    );
}

#[tokio::test]
async fn a_dose_of_nothing_prints_on_the_chit_only() {
    let core = core_with(Some(rule())).await;
    let line = add(&core, "Small", vec![], dial(0));
    assert_eq!(
        receipt::slip_item_for_cart_line(&line).modifiers,
        ["Coffee 0.0 g"]
    );
    let whole = core
        .cart_kitchen_chit(
            None,
            None,
            None,
            false,
            32,
            receipt::PrinterBrand::Epson,
            None,
        )
        .unwrap();
    assert_eq!(whole.slip.items[0].modifiers, ["Coffee 0.0 g"]);
    assert!(whole
        .preview
        .iter()
        .any(|l| l.text.contains("Coffee 0.0 g")));
}

#[tokio::test]
async fn the_dose_reads_in_arabic_with_the_options_arabic_name() {
    let core = core_with(Some(rule())).await;
    core.set_locale("ar".into());
    core.invalidate_catalog_cache();
    let line = add(&core, "Large", vec![], dial(175));
    assert_eq!(coffee(&line).name, "قهوة 17.5 g (المعتاد 18.0 g)");
    core.cart_clear(None).unwrap();
    let none = add(&core, "Large", vec![], dial(0));
    assert_eq!(
        receipt::slip_item_for_cart_line(&none).modifiers,
        ["قهوة 0.0 g"]
    );
}

#[tokio::test]
async fn whole_units_and_no_unit_word_read_plainly() {
    let core = core_with(Some(
        json!({ "min": 0, "max": 20, "step": 1, "default": 16 }),
    ))
    .await;
    let line = add(&core, "Small", vec![], dial(18));
    assert_eq!(coffee(&line).name, "Coffee 18 (standard 16)");
    seed(
        &core,
        Some(json!({ "min": 0, "max": 20, "step": 1, "default": 16, "unit": "g" })),
    );
    core.cart_clear(None).unwrap();
    assert_eq!(
        coffee(&add(&core, "Small", vec![], dial(18))).name,
        "Coffee 18 g (standard 16 g)"
    );
    core.cart_clear(None).unwrap();
    assert_eq!(
        coffee(&add(&core, "Small", vec![], dial(0))).name,
        "Coffee 0 g"
    );
}

// ── a server that sends no dose rule ────────────────────────────────────────

#[tokio::test]
async fn against_a_server_with_no_dose_rule_nothing_changes() {
    let core = core_with(None).await;
    assert!(core
        .list_item_doses(LATTE.into(), Some("Small".into()))
        .unwrap()
        .is_empty());
    // The coffee option is an ordinary add-on again: offered, ticked, counted.
    assert!(core
        .list_item_addons(LATTE.into())
        .unwrap()
        .iter()
        .any(|a| a.addon_item_id == COFFEE));
    let groups = core.list_item_modifier_groups(LATTE.into()).unwrap();
    assert_eq!(
        groups
            .iter()
            .map(|g| g.group_id.as_str())
            .collect::<Vec<_>>(),
        [G_EXTRAS, G_DOSE]
    );
    // A line that names nothing has nothing added to it.
    let plain = add(&core, "Small", vec![], vec![]);
    assert!(plain.addons.is_empty());
    assert_eq!(plain.key, format!("{LATTE}|Small|||"));
    core.cart_clear(None).unwrap();
    // Three of the option is three of an add-on; a dial sent anyway is ignored.
    let line = add(&core, "Small", vec![sel(COFFEE, 3)], dial(175));
    let c = coffee(&line);
    assert_eq!(
        (c.name.as_str(), c.qty, c.price_modifier_minor, c.dose),
        ("Coffee", 3, 50, None)
    );
    assert_eq!(line.line_total_minor, 6000 + 150);
    assert_eq!(line.key, format!("{LATTE}|Small|{COFFEE}:3||"));
    assert_eq!(
        receipt::slip_item_for_cart_line(&line).modifiers,
        ["Coffee x3"]
    );
    let (req, receipt) = sold(&core).await;
    assert_eq!(
        req["items"][0]["addons"],
        json!([{ "addon_item_id": COFFEE, "quantity": 3, "unit_price": 50 }]),
        "no `amount` on the wire"
    );
    assert_eq!(receipt.lines[0].addons[0].name, "Coffee ×3");
}

/// A cart parked by a build that knew no dose still reads.
#[test]
fn a_stored_line_from_before_the_dose_still_loads() {
    let store = crate::store::Store::open("").unwrap();
    store
        .kv_put(
            "cart:lines",
            r#"[{"item_id":"x","name":"Latte","unit_price_minor":6000,"qty":1,
                 "addons":[{"addon_item_id":"a","name":"Shot","price_modifier_minor":1500,"qty":2}]}]"#,
        )
        .unwrap();
    let lines = cart::lines(&store, None).unwrap();
    assert_eq!(lines[0].addons[0].dose, None);
    assert_eq!(lines[0].line_total_minor, 6000 + 3000);
}

// ── named stops and the optional dose (a shop's Turkish-coffee sugar) ─────────

/// Sugar as the server sends it: 0 to 4 tsp in halves, optional, opening at
/// 0, the four Egyptian stops (the effective list, already resolved), in
/// ticks at one decimal. A Small may be sweetened up to 1.5 tsp.
fn sugar() -> Value {
    json!({ "min": 0, "max": 40, "step": 5, "default": 0, "decimals": 1, "unit": "tsp", "unit_ar": "معلقة",
            "optional": true,
            "by_size": [{ "label": "Small", "amount": 0, "max": 15 }],
            "stops": [
                { "label": "Sada", "label_ar": "سادة", "amount": 0 },
                { "label": "Ala el-riha", "label_ar": "ع الريحة", "amount": 5 },
                { "label": "Mazboot", "label_ar": "مظبوط", "amount": 10 },
                { "label": "Ziyada", "label_ar": "زيادة", "amount": 20 }] })
}

#[tokio::test]
async fn the_wheel_carries_the_named_stops_and_says_it_is_optional() {
    let core = core_with(Some(sugar())).await;
    let d = core
        .list_item_doses(LATTE.into(), Some("Large".into()))
        .unwrap()
        .remove(0);
    assert!(d.optional);
    assert_eq!(
        d.start_ticks, 0,
        "where the wheel opens once someone reaches for it"
    );
    let chips: Vec<(i64, &str, &str)> = d
        .named_stops
        .iter()
        .map(|s| (s.ticks, s.label.as_str(), s.amount_label.as_str()))
        .collect();
    assert_eq!(
        chips,
        [
            (0, "Sada", "0 tsp"),
            (5, "Ala el-riha", "0.5 tsp"),
            (10, "Mazboot", "1 tsp"),
            (20, "Ziyada", "2 tsp")
        ]
    );
    assert!(
        d.named_stops
            .iter()
            .all(|c| d.stops.iter().any(|s| s.ticks == c.ticks)),
        "each chip is a stop"
    );
    // A Small goes up to 1.5 tsp: Ziyada is not offered there.
    let small = core
        .list_item_doses(LATTE.into(), Some("Small".into()))
        .unwrap()
        .remove(0);
    assert_eq!(
        small
            .named_stops
            .iter()
            .map(|s| s.label.as_str())
            .collect::<Vec<_>>(),
        ["Sada", "Ala el-riha", "Mazboot"]
    );
    // In Arabic, the Arabic names.
    core.set_locale("ar".into());
    core.invalidate_catalog_cache();
    let ar = core
        .list_item_doses(LATTE.into(), Some("Large".into()))
        .unwrap()
        .remove(0);
    assert_eq!(ar.named_stops[2].label, "مظبوط");
    assert_eq!(
        ar.named_stops[2].amount_label, "1 معلقة",
        "the unit's Arabic word"
    );
    assert_eq!(ar.unit.as_deref(), Some("معلقة"));
    assert_eq!(
        d.unit.as_deref(),
        Some("tsp"),
        "and the English one on an English till"
    );
    // A dose with no stops and not optional: as before.
    let plain = core_with(Some(rule()))
        .await
        .list_item_doses(LATTE.into(), None)
        .unwrap()
        .remove(0);
    assert!(!plain.optional && plain.named_stops.is_empty());
}

#[tokio::test]
async fn an_optional_dose_nobody_dialled_is_not_on_the_line_or_the_order() {
    let core = core_with(Some(sugar())).await;
    let line = add(&core, "Large", vec![sel(SHOT, 1)], vec![]);
    assert!(
        line.addons.iter().all(|a| a.addon_item_id != COFFEE),
        "no sugar line, not even a zero"
    );
    assert!(receipt::slip_item_for_cart_line(&line)
        .modifiers
        .iter()
        .all(|m| !m.contains("Coffee")));
    let (req, receipt) = sold(&core).await;
    assert!(
        wire_addon(&req, 0, COFFEE).is_none(),
        "nothing said, so nothing is sent"
    );
    assert_eq!(receipt.lines[0].addons.len(), 1, "the shot only");
}

#[tokio::test]
async fn an_asked_for_zero_is_sent_named_by_its_stop_and_printed() {
    let core = core_with(Some(sugar())).await;
    let line = add(&core, "Large", vec![], dial(0));
    assert_eq!(coffee(&line).name, "Coffee: Sada (0 tsp)");
    assert_eq!(
        receipt::slip_item_for_cart_line(&line).modifiers,
        ["Coffee: Sada (0 tsp)"]
    );
    let (req, receipt) = sold(&core).await;
    let none = wire_addon(&req, 0, COFFEE).expect("Sada is said");
    assert_eq!(
        (none["amount"].clone(), none["unit_price"].clone()),
        (json!(0.0), json!(0))
    );
    assert_eq!(
        none["amount_asked"],
        json!(true),
        "the server books Sada only when asked"
    );
    let printed: Vec<(&str, i64)> = receipt.lines[0]
        .addons
        .iter()
        .map(|a| (a.name.as_str(), a.price_minor))
        .collect();
    assert_eq!(
        printed,
        [("Coffee: Sada (0 tsp)", 0)],
        "asked for, so on the receipt too"
    );
}

#[tokio::test]
async fn a_stop_names_the_amount_and_off_a_stop_the_amount_alone() {
    let core = core_with(Some(sugar())).await;
    let at = add(&core, "Large", vec![], dial(10));
    assert_eq!(coffee(&at).name, "Coffee: Mazboot (1 tsp)");
    assert_eq!(coffee(&at).price_modifier_minor, 50, "1 tsp at 0.50 a tsp");
    let off = add(&core, "Large", vec![], dial(15));
    assert_eq!(coffee(&off).name, "Coffee: 1.5 tsp");
    core.set_locale("ar".into());
    core.invalidate_catalog_cache();
    core.cart_clear(None).unwrap();
    let ar = add(&core, "Large", vec![], dial(20));
    assert_eq!(coffee(&ar).name, "قهوة: زيادة (2 معلقة)");
    // The same words as madar-shared's own vectors say for it.
    let rule: madar_catalog::view::AmountView = serde_json::from_value(sugar()).unwrap();
    assert_eq!(
        madar_catalog::dose::line_name("قهوة", &rule, Some("Large"), 20, "ar"),
        coffee(&ar).name
    );
}
