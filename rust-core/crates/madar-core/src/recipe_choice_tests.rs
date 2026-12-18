//! An item whose ingredients come ONLY from its choices has a recipe.
//!
//! Sash Coffee, 2026-12-04: Pepsi with a required "Pepsi Type" (Regular /
//! Diet), each option deducting one can, and nothing on the item's own sizes.
//! Stock was right; the till hid the recipe button and offered no recipe card.
//! Through the real core: the rule the sheet's button reads, the one the
//! cart's reads, and the card a line prints.

use serde_json::{json, Value};

use crate::testkit;
use crate::{cart, menu, receipt, MadarCore};

const PEPSI: &str = "00000000-0000-0000-0000-0000000000b1";
const WATER: &str = "00000000-0000-0000-0000-0000000000b2";
const STEPS: &str = "00000000-0000-0000-0000-0000000000b3";
const SYRUPY: &str = "00000000-0000-0000-0000-0000000000b4";
const REGULAR: &str = "00000000-0000-0000-0000-0000000000c1";
const DIET: &str = "00000000-0000-0000-0000-0000000000c2";
const VANILLA: &str = "00000000-0000-0000-0000-0000000000c3";
const G_TYPE: &str = "00000000-0000-0000-0000-0000000000f5";
const G_SYRUP: &str = "00000000-0000-0000-0000-0000000000f6";

fn item(id: &str, name: &str) -> Value {
    json!({
        "base_price": 7000, "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
        "id": id, "org_id": testkit::ORG, "is_active": true, "name": name,
        "name_translations": {}, "description_translations": {}, "addon_slots": [],
        "allowed_addon_ids": [], "optional_fields": [], "recipes": [], "sizes": [],
    })
}

/// An add-on row as `/addon-items` sends it; `can` = the one line it deducts.
fn addon(id: &str, name: &str, can: Option<&str>) -> Value {
    let ingredients: Vec<Value> = can
        .map(|c| json!({ "ingredient_name": c, "ingredient_unit": "pcs", "quantity_used": 1 }))
        .into_iter()
        .collect();
    json!({ "addon_type": "extra", "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
            "default_price": 0, "id": id, "is_active": true, "name": name,
            "name_translations": {}, "org_id": testkit::ORG, "ingredients": ingredients })
}

fn group(id: &str, name: &str, required: bool, options: &[(&str, &str)]) -> Value {
    json!({ "group_id": id, "name": name, "selection_type": "single", "min": i32::from(required),
            "max": 1, "is_required": required, "effect": "adds",
            "options": options.iter().map(|(id, name)| json!({ "id": id, "name": name, "price": 0, "is_available": true })).collect::<Vec<_>>() })
}

async fn core() -> std::sync::Arc<MadarCore> {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let mut steps = item(STEPS, "Pour-over");
    steps["recipe_steps"] =
        json!([{ "id": "s1", "position": 1, "name": "Bloom", "name_translations": {} }]);
    core.store
        .kv_put(
            menu::K_MENU_ITEMS,
            &json!([
                item(PEPSI, "Pepsi"),
                item(WATER, "Water"),
                steps,
                item(SYRUPY, "Soda")
            ])
            .to_string(),
        )
        .unwrap();
    core.store
        .kv_put(
            menu::K_ADDONS,
            &json!([
                addon(REGULAR, "Regular", Some("Pepsi Regular")),
                addon(DIET, "Diet", Some("Pepsi Diet")),
                // A flavour with no stock impact: a note, not a recipe.
                addon(VANILLA, "Vanilla", None),
            ])
            .to_string(),
        )
        .unwrap();
    core.store
        .kv_put(
            menu::K_UNIFIED,
            &json!({ "catalog_revision": 1, "items": [
                { "id": PEPSI, "modifier_groups": [group(G_TYPE, "Pepsi Type", true, &[(REGULAR, "Regular"), (DIET, "Diet")])] },
                { "id": WATER, "modifier_groups": [] },
                { "id": STEPS, "modifier_groups": [] },
                { "id": SYRUPY, "modifier_groups": [group(G_SYRUP, "Flavour", false, &[(VANILLA, "Vanilla")])] },
            ]})
            .to_string(),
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
    core
}

fn add(core: &MadarCore, item: &str, picks: &[&str]) -> cart::CartLineView {
    let addons = picks
        .iter()
        .map(|id| cart::AddonSelection {
            addon_item_id: (*id).into(),
            qty: 1,
        })
        .collect();
    core.cart_add_configured_dosed(None, item.into(), None, addons, vec![], vec![], 1, None)
        .unwrap()
        .pop()
        .expect("a line")
}

#[tokio::test]
async fn an_item_whose_only_ingredients_are_its_choices_has_a_recipe() {
    let core = core().await;
    assert!(
        core.item_has_recipe(PEPSI.into()).unwrap(),
        "its Pepsi Type options each deduct a can"
    );
    assert!(
        core.item_has_recipe(STEPS.into()).unwrap(),
        "steps alone, as before"
    );
    assert!(
        !core.item_has_recipe(WATER.into()).unwrap(),
        "truly nothing: still no button"
    );
    assert!(
        !core.item_has_recipe(SYRUPY.into()).unwrap(),
        "an option with no ingredient lines is no recipe"
    );
    assert!(!core.item_has_recipe("nope".into()).unwrap());
    // The preview lists ingredients, not steps: its button follows the lines.
    assert!(core.item_has_recipe_lines(PEPSI.into()).unwrap());
    assert!(!core.item_has_recipe_lines(STEPS.into()).unwrap());
    assert!(!core.item_has_recipe_lines(WATER.into()).unwrap());
}

/// The button and the preview read the same rows: nothing picked shows
/// nothing, a pick shows its can.
#[tokio::test]
async fn the_preview_shows_the_picked_options_lines() {
    let core = core().await;
    assert!(core
        .compute_recipe(PEPSI.into(), None, vec![], vec![])
        .unwrap()
        .is_empty());
    let diet = core
        .compute_recipe(
            PEPSI.into(),
            None,
            vec![cart::AddonSelection {
                addon_item_id: DIET.into(),
                qty: 1,
            }],
            vec![],
        )
        .unwrap();
    assert_eq!(diet.len(), 1);
    assert_eq!(
        (
            diet[0].ingredient_name.as_str(),
            diet[0].quantity,
            diet[0].unit.as_str()
        ),
        ("Pepsi Diet", 1.0, "pcs")
    );
}

#[tokio::test]
async fn a_cart_line_has_a_recipe_when_its_own_computed_recipe_is_not_empty() {
    let core = core().await;
    let pepsi = add(&core, PEPSI, &[DIET]);
    assert!(core.cart_line_has_recipe(pepsi.clone()).unwrap());
    let water = add(&core, WATER, &[]);
    assert!(!core.cart_line_has_recipe(water).unwrap());
    let soda = add(&core, SYRUPY, &[VANILLA]);
    assert!(
        !core.cart_line_has_recipe(soda).unwrap(),
        "a pick with no lines prints nothing"
    );
    let pour = add(&core, STEPS, &[]);
    assert!(
        core.cart_line_has_recipe(pour).unwrap(),
        "steps alone, as before"
    );

    // And the card it prints says the can.
    let chit = core
        .cart_line_recipe_chit(
            None,
            pepsi.key,
            None,
            None,
            false,
            576,
            receipt::PrinterBrand::Epson,
        )
        .unwrap();
    let text = format!("{chit:?}");
    assert!(text.contains("1 pcs Pepsi Diet"), "{text}");
}
