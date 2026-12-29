//! What a cart holds is what is sold, sent and cooked, and nothing of it is
//! left for the next customer. One till, signed in offline and driven through
//! its public calls only.

use std::sync::Arc;

use madar_core::cart::{AddonSelection, CartLineView};
use madar_core::checkout::CheckoutInput;
use madar_core::combos::ComboPickInput;
use madar_core::dose::DoseSelection;
use madar_core::session::{LoginMode, LoginRequest};
use madar_core::staff_drink::StaffDrinkInput;
use madar_core::store::Store;
use madar_core::{MadarConfig, MadarCore};
use serde_json::{json, Value};

const ORG: &str = "00000000-0000-0000-0000-0000000000aa";
const TELLER: &str = "00000000-0000-0000-0000-0000000000bb";
const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
const AT: &str = "2026-06-19T10:00:00Z";
const CASH: &str = "00000000-0000-0000-0000-0000000000e1";
/// 60.00; oat milk +15.00, an extra shot (its own option) +10.00.
const LATTE: &str = "00000000-0000-0000-0000-00000000b003";
const OAT: &str = "00000000-0000-0000-0000-00000000d001";
const SHOT: &str = "00000000-0000-0000-0000-00000000f001";
/// 30.00; "2 teas for 50"; the staff may have three a day.
const TEA: &str = "00000000-0000-0000-0000-00000000b004";
const DEAL: &str = "00000000-0000-0000-0000-00000000de01";
/// 40.00; sugar is an optional dose, 2.00 a spoon.
const COFFEE: &str = "00000000-0000-0000-0000-00000000b005";
const SUGAR: &str = "00000000-0000-0000-0000-00000000d002";
/// A latte (or a coffee) and a tea for 80.00.
const COMBO: &str = "00000000-0000-0000-0000-00000000c001";
const S_DRINK: &str = "00000000-0000-0000-0000-00000000c0a1";
const S_TEA: &str = "00000000-0000-0000-0000-00000000c0a2";
/// "Friends", 10% off.
const FRIENDS: &str = "00000000-0000-0000-0000-0000000d1501";
const NOUR: &str = "00000000-0000-0000-0000-0000000000c5";

struct Till {
    core: Arc<MadarCore>,
    path: String,
}

impl std::ops::Deref for Till {
    type Target = MadarCore;
    fn deref(&self) -> &MadarCore {
        &self.core
    }
}

fn item(id: &str, name: &str, price: i64) -> Value {
    json!({ "id": id, "org_id": ORG, "name": name, "base_price": price, "is_active": true,
            "name_translations": {}, "description_translations": {}, "kind": "item",
            "addon_slots": [], "allowed_addon_ids": [], "recipes": [], "sizes": [],
            "optional_fields": [], "created_at": AT, "updated_at": AT })
}

fn menu() -> Value {
    let mut latte = item(LATTE, "Latte", 6000);
    latte["allowed_addon_ids"] = json!([OAT]);
    latte["optional_fields"] = json!([{ "id": SHOT, "menu_item_id": LATTE, "name": "Extra shot", "price": 1000,
        "is_active": true, "name_translations": {}, "created_at": AT, "updated_at": AT }]);
    let mut coffee = item(COFFEE, "Turkish coffee", 4000);
    coffee["meal"] = json!({ "combo_id": COMBO, "slot_id": S_DRINK });
    coffee["pricing"] = json!({ "id": COFFEE, "branch_price": null, "default_recipe_size": null, "recipe": [],
        "bases": [], "optionals": [],
        "sizes": [{ "label": "one_size", "price": 4000, "is_active": true, "branch_price": null }],
        "groups": [{ "id": "00000000-0000-0000-0000-0000000000f1", "min": 0, "is_required": false, "effect": "adds",
            "legacy_type": null, "included": null,
            "options": [{ "id": SUGAR, "price": 200, "branch_price": null, "is_default": false, "is_active": true }],
            "amount": { "min": 0, "max": 40, "step": 5, "default": 0, "decimals": 1, "unit": "tsp",
                        "optional": true, "by_size": [], "stops": [] } }] });
    let mut combo = item(COMBO, "Drink and tea", 8000);
    combo["kind"] = json!("combo");
    let slot = |id: &str, sort: i64, items: &[&str]| {
        let choices: Vec<Value> = items.iter().map(|i| json!({ "menu_item_id": i })).collect();
        json!({ "id": id, "name": id, "sort": sort, "min": 1, "max": 1, "default_item_id": items[0], "choices": choices })
    };
    combo["combo"] = json!({ "is_fixed": false, "windows": [],
        "sell": { "pos": true, "qr": true, "online": true, "delivery": true },
        "slots": [slot(S_DRINK, 0, &[LATTE, COFFEE]), slot(S_TEA, 1, &[TEA])] });
    json!([latte, item(TEA, "Tea", 3000), coffee, combo])
}

async fn till() -> Till {
    use argon2::password_hash::SaltString;
    use argon2::{Argon2, PasswordHasher};
    let path = std::env::temp_dir()
        .join(format!(
            "cart_to_sale_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ))
        .to_string_lossy()
        .into_owned();
    let store = Store::open(&path).unwrap();
    let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
    let phc = Argon2::default()
        .hash_password(b"1234", &salt)
        .unwrap()
        .to_string();
    let put = |k: &str, v: Value| store.kv_put(k, &v.to_string()).unwrap();
    put(
        "offline_auth_bundle",
        json!({ "org_id": ORG, "generated_at": AT,
                "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                "tellers": [{ "user_id": TELLER, "name": "Sara", "role": "teller", "is_active": true,
                              "offline_pin_hash": phc }] }),
    );
    put(
        "org_config",
        json!({ "org_id": ORG, "currency_code": "EGP", "tax_rate": 0.14 }),
    );
    put("catalog:menu_items", menu());
    let addon = |id: &str, name: &str, price: i64| {
        json!({ "id": id, "org_id": ORG, "name": name, "addon_type": "extra", "default_price": price,
                "is_active": true, "name_translations": {}, "ingredients": [], "created_at": AT, "updated_at": AT })
    };
    put(
        "catalog:addons",
        json!([addon(OAT, "Oat milk", 1500), addon(SUGAR, "Sugar", 200)]),
    );
    put(
        "catalog:payment_methods",
        json!([{ "id": CASH, "name": "Cash", "is_cash": true, "is_active": true, "created_at": AT }]),
    );
    put(
        "catalog:deals",
        json!([{ "id": DEAL, "name": "2 teas for 50", "name_translations": {}, "kind": "n_for_price", "qty": 2,
                 "price": 5000, "sort": 0, "is_active": true, "pool": [{ "menu_item_id": TEA }] }]),
    );
    put(
        "catalog:discounts",
        json!([{ "id": FRIENDS, "org_id": ORG, "name": "Friends", "dtype": "percentage", "value": 10,
                 "value_rate": 0.10, "is_active": true, "name_translations": {}, "created_at": AT, "updated_at": AT }]),
    );
    put(
        "cache:staff_pool_settings",
        json!({ "enabled": true, "daily_allowance": 3, "eligible_item_ids": [TEA] }),
    );
    // The branch's rows have been downloaded once; its kitchen has a screen.
    store
        .kv_put(&format!("sync:last_full_at:{BRANCH}"), AT)
        .unwrap();
    drop(store);
    let caps = [
        "orders.create",
        "payments.create",
        "till.open",
        "orders.deals.apply",
        "orders.staff_drink.record",
        "orders.discount.preset",
        "customers.attach",
        "customers.view",
    ];
    let station = "00000000-0000-0000-0000-0000000000c1";
    let screen = "00000000-0000-0000-0000-0000000000d9";
    let db = rusqlite::Connection::open(&path).unwrap();
    for (kind, id, row) in [
        (
            "teller",
            TELLER,
            json!({ "id": TELLER, "user_id": TELLER, "name": "Sara", "role": "teller", "is_active": true,
                    "permissions": ["orders:create", "payments:create"], "capabilities": caps, "is_owner": false }),
        ),
        (
            "branch_settings",
            BRANCH,
            json!({ "id": BRANCH, "kitchen_routing_effective": "kds",
                    "kitchen_stations": [{ "id": station, "org_id": ORG, "branch_id": BRANCH, "name": "Bar",
                        "is_default": true, "is_active": true, "sort_order": 0, "name_translations": {},
                        "created_at": AT, "updated_at": AT }],
                    "kitchen_routes": { "items": [], "categories": [] } }),
        ),
        ("device", screen, json!({ "id": screen, "kind": "kds" })),
        (
            "customer",
            NOUR,
            json!({ "id": NOUR, "org_id": ORG, "name": "Nour", "phone": "01012345601", "visit_count": 5,
                    "total_spent": 0, "created_at": AT, "updated_at": AT,
                    "profile": { "v": 1, "visits": 5, "window": 5, "lines": 5, "last_on": "2026-06-18",
                        "usual": { "id": COFFEE, "name": "Turkish coffee", "n": 5,
                                   "addons": [{ "id": SUGAR, "qty": 1 }] } } }),
        ),
    ] {
        db.execute(
            "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, ?2, ?3, 1, ?4)",
            rusqlite::params![BRANCH, kind, id, row.to_string()],
        )
        .unwrap();
    }
    drop(db);
    let core = MadarCore::new(MadarConfig {
        base_url: "http://127.0.0.1:1".into(),
        environment: "dev".into(),
        db_path: path.clone(),
        locale: "en".into(),
        app_version: None,
    })
    .unwrap();
    core.sign_in(LoginRequest {
        mode: LoginMode::Pin,
        name: Some("Sara".into()),
        pin: Some("1234".into()),
        branch_id: Some(BRANCH.into()),
        email: None,
        password: None,
        org_id: None,
    })
    .await
    .unwrap();
    core.open_till(0, None).await.unwrap();
    Till { core, path }
}

fn pay(cash: i64) -> CheckoutInput {
    CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: CASH.into(),
        amount_tendered_minor: cash,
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

fn oat(qty: i64) -> Vec<AddonSelection> {
    vec![AddonSelection {
        addon_item_id: OAT.into(),
        qty,
    }]
}

fn sugar(ticks: i64) -> Vec<DoseSelection> {
    vec![DoseSelection {
        option_id: SUGAR.into(),
        ticks,
    }]
}

impl Till {
    fn add(&self, item: &str, qty: i64) {
        self.add_with(item, vec![], &[], qty, None);
    }

    fn add_with(
        &self,
        item: &str,
        addons: Vec<AddonSelection>,
        options: &[&str],
        qty: i64,
        note: Option<&str>,
    ) {
        let options = options.iter().map(|o| o.to_string()).collect();
        self.cart_add_configured(
            None,
            item.into(),
            None,
            addons,
            options,
            qty,
            note.map(Into::into),
        )
        .unwrap();
    }

    fn coffee(&self, doses: Vec<DoseSelection>) {
        self.cart_add_configured_dosed(None, COFFEE.into(), None, vec![], doses, vec![], 1, None)
            .unwrap();
    }

    fn line(&self) -> CartLineView {
        self.cart_lines(None).unwrap().remove(0)
    }

    fn subtotal(&self) -> i64 {
        self.cart_totals(None).unwrap().subtotal_minor
    }

    /// The last sale rung, as the server gets it.
    async fn sell(&self) -> Value {
        self.checkout(None, pay(100_000)).await.unwrap();
        self.queued("create_order").pop().unwrap()["request"].clone()
    }

    fn queued(&self, op: &str) -> Vec<Value> {
        Store::open(&self.path)
            .unwrap()
            .list_active()
            .unwrap()
            .into_iter()
            .filter(|i| i.op_type == op)
            .map(|i| serde_json::from_str(&i.payload).unwrap())
            .collect()
    }

    /// Sends the cart to a table: the bill as this till shows it.
    async fn send_to_table(&self) -> madar_core::tickets::TicketView {
        let sent = self
            .fire_ticket(None, Some("Table 3".into()), None, None, None, None)
            .await
            .unwrap();
        self.bill(&sent.ticket_id).await
    }

    async fn bill(&self, id: &str) -> madar_core::tickets::TicketView {
        let bills = self.list_open_tickets().await.unwrap();
        bills.into_iter().find(|t| t.id == id).expect("the bill")
    }
}

// ── an order that is over leaves nothing behind ─────────────────────────────

/// A tea with a discount and every kind of note, already on the kitchen's
/// screen.
async fn a_tea_with_everything_said() -> Till {
    let t = till().await;
    t.add(TEA, 1);
    t.apply_discount(
        None,
        "preset".into(),
        Some(FRIENDS.into()),
        None,
        None,
        None,
    )
    .unwrap();
    t.cart_set_note(None, Some("birthday".into())).unwrap();
    t.cart_set_kitchen_note(None, Some("in a hurry".into()))
        .unwrap();
    t.cart_set_line_kitchen_note(None, t.line().key, Some("extra hot".into()))
        .unwrap();
    t
}

/// What the order says beside its lines: the discount, its note, the cook's
/// note on it and on its first line.
fn said(t: &Till) -> (i64, Option<String>, Option<String>, Option<String>) {
    (
        t.cart_totals(None).unwrap().discount_minor,
        t.cart_note(None).unwrap(),
        t.cart_kitchen_note(None).unwrap(),
        t.line().kitchen_note,
    )
}

#[tokio::test]
async fn an_order_that_is_over_leaves_nothing_for_the_next_one() {
    for way in ["sale", "table", "clear", "park", "swipe", "minus"] {
        let t = a_tea_with_everything_said().await;
        match way {
            "sale" => drop(t.sell().await),
            "table" => drop(t.send_to_table().await),
            "clear" => t.cart_clear(None).unwrap(),
            "park" => t.hold_cart(None, "first".into(), None, None).unwrap(),
            "swipe" => drop(t.cart_remove(None, t.line().key).unwrap()),
            _ => drop(t.cart_set_qty(None, t.line().key, 0).unwrap()),
        }
        assert!(t.cart_lines(None).unwrap().is_empty(), "{way}");
        t.add(TEA, 1);
        assert_eq!(said(&t), (0, None, None, None), "after {way}");
    }
}

#[tokio::test]
async fn undo_brings_back_what_was_said_about_the_order() {
    let t = a_tea_with_everything_said().await;
    let before = said(&t);
    assert_eq!(before.0, 300);
    t.cart_remove(None, TEA.into()).unwrap();
    t.cart_restore_removed(None).unwrap();
    assert_eq!(said(&t), before);

    // Undone onto the next order: the tea and its own note, nothing else.
    t.cart_remove(None, TEA.into()).unwrap();
    t.add(LATTE, 1);
    t.cart_restore_removed(None).unwrap();
    let lines = t.cart_lines(None).unwrap();
    assert_eq!(lines.len(), 2);
    let tea = lines.iter().find(|l| l.item_id == TEA).unwrap();
    assert_eq!(tea.kitchen_note.as_deref(), Some("extra hot"));
    assert_eq!(t.cart_totals(None).unwrap().discount_minor, 0);
    assert_eq!(t.cart_note(None).unwrap(), None);
}

#[tokio::test]
async fn a_removed_line_takes_its_kitchen_note() {
    for minus in [false, true] {
        let t = a_tea_with_everything_said().await;
        t.add(LATTE, 1);
        match minus {
            true => t.cart_set_qty(None, TEA.into(), 0).unwrap(),
            false => t.cart_remove(None, TEA.into()).unwrap(),
        };
        t.cart_remove(None, LATTE.into()).unwrap();
        t.add(TEA, 1);
        assert_eq!(t.line().kitchen_note, None);
    }
}

/// An order the kitchen has is parked, opened by mistake and taken off the
/// cart again; another is sold; then it is opened and sold. Two sales.
#[tokio::test]
async fn an_order_taken_off_the_cart_does_not_lend_its_sale_to_the_next() {
    for swipe in [false, true] {
        let t = till().await;
        t.add(TEA, 1);
        assert!(t.kitchen_send_cart(None).await.unwrap());
        t.hold_cart(None, "Ali".into(), None, None).unwrap();
        let ali = t.list_drafts().unwrap()[0].id.clone();
        t.switch_to_draft(None, ali.clone(), None, None).unwrap();
        match swipe {
            true => drop(t.cart_remove(None, t.line().key).unwrap()),
            false => t.cart_clear(None).unwrap(),
        }
        t.add(LATTE, 1);
        let first = t.sell().await;
        t.switch_to_draft(None, ali, None, None).unwrap();
        assert_eq!(t.line().item_id, TEA);
        let second = t.sell().await;
        assert_eq!(t.queued("create_order").len(), 2, "swipe: {swipe}");
        assert_ne!(first["idempotency_key"], second["idempotency_key"]);
    }
}

// ── a line that changes keeps what is kept beside it ────────────────────────

#[tokio::test]
async fn a_changed_line_keeps_its_kitchen_note_and_its_deal() {
    let t = till().await;
    t.add(TEA, 2);
    t.cart_apply_deal(None, DEAL.into()).unwrap();
    t.cart_set_line_kitchen_note(None, t.line().key, Some("extra hot".into()))
        .unwrap();
    let kept = |after: &str| {
        let line = t.line();
        assert_eq!(line.kitchen_note.as_deref(), Some("extra hot"), "{after}");
        assert_eq!(t.take_deal_notices(None), Vec::<String>::new(), "{after}");
        assert_eq!((line.deal_cut_minor, t.subtotal()), (1000, 5000), "{after}");
    };
    kept("as rung");
    let lines = t
        .cart_set_line_dine_in(None, t.line().key, Some(true))
        .unwrap();
    assert_eq!(lines[0].kitchen_note.as_deref(), Some("extra hot"));
    kept("for here");
    t.cart_clear_line_modes(None).unwrap();
    kept("the cart's own switch");
    let note = Some("no sugar".to_string());
    t.cart_replace_configured(
        None,
        t.line().key,
        TEA.into(),
        None,
        vec![],
        vec![],
        2,
        note,
    )
    .unwrap();
    kept("a note typed on it");
    assert!(t.sell().await["deals"].is_array());
}

#[tokio::test]
async fn a_line_changed_out_of_its_deal_still_loses_it() {
    let t = till().await;
    t.add(TEA, 2);
    t.cart_apply_deal(None, DEAL.into()).unwrap();
    t.cart_replace_configured(
        None,
        t.line().key,
        LATTE.into(),
        None,
        vec![],
        vec![],
        2,
        None,
    )
    .unwrap();
    assert_eq!(t.subtotal(), 12_000);
    assert_eq!(t.take_deal_notices(None).len(), 1);
}

// ── a table's bill ──────────────────────────────────────────────────────────

#[tokio::test]
async fn a_bill_not_yet_synced_costs_what_its_cart_did() {
    let t = till().await;
    t.add_with(LATTE, oat(2), &[SHOT], 2, None);
    let cart = t.cart_totals(None).unwrap();
    assert_eq!(cart.subtotal_minor, 2 * (6000 + 2 * 1500 + 1000));
    let bill = t.send_to_table().await;
    assert_eq!(bill.bill.unwrap().total_minor, cart.total_minor);

    // A later round counts its extras too, a dialled dose's among them.
    t.coffee(sugar(10));
    t.add_ticket_round(None, bill.id.clone()).await.unwrap();
    assert_eq!(
        t.bill(&bill.id).await.subtotal_minor,
        cart.subtotal_minor + 4200
    );
}

#[tokio::test]
async fn a_combo_on_a_bill_not_yet_synced_costs_what_it_did_in_the_cart() {
    let pick = |slot: &str, item: &str| ComboPickInput {
        slot_id: slot.into(),
        item_id: item.into(),
        qty: 1,
        ..Default::default()
    };
    for (options, price) in [(vec![], 8000), (vec![SHOT.to_string()], 9000)] {
        let t = till().await;
        let latte = ComboPickInput {
            optional_field_ids: options,
            ..pick(S_DRINK, LATTE)
        };
        t.cart_add_combo(None, COMBO.into(), vec![latte, pick(S_TEA, TEA)], 1, None)
            .unwrap();
        assert_eq!(t.subtotal(), price);
        assert_eq!(t.send_to_table().await.subtotal_minor, price);
    }
}

#[tokio::test]
async fn a_deal_does_not_go_on_a_bill_and_the_teller_is_told() {
    let t = till().await;
    t.add(LATTE, 1);
    let bill = t.send_to_table().await;
    assert_eq!(t.take_deal_notices(None), Vec::<String>::new());

    t.add(TEA, 2);
    t.cart_apply_deal(None, DEAL.into()).unwrap();
    t.add_ticket_round(None, bill.id.clone()).await.unwrap();
    assert_eq!(t.bill(&bill.id).await.subtotal_minor, 6000 + 6000);
    let told = t.take_deal_notices(None);
    assert!(
        told.len() == 1 && told[0].contains("2 teas for 50"),
        "{told:?}"
    );
}

#[tokio::test]
async fn the_carts_discount_goes_on_its_bill() {
    let t = a_tea_with_everything_said().await;
    let bill = t.send_to_table().await.bill.unwrap();
    assert_eq!((bill.subtotal_minor, bill.discount_minor), (3000, 300));
    let sent = &t.queued("open_ticket")[0]["request"];
    assert_eq!(sent["discount_id"], FRIENDS);
    assert_eq!(sent["discount_type"], "percentage");
    assert_eq!(sent["discount_value"], 0.1);

    // An order with none sends none.
    t.add(TEA, 1);
    t.send_to_table().await;
    let sent = &t.queued("open_ticket")[1]["request"];
    assert!(
        sent.get("discount_type").is_none_or(Value::is_null),
        "{sent}"
    );
}

// ── what the server and the kitchen are told ────────────────────────────────

#[tokio::test]
async fn a_note_typed_on_an_item_goes_with_the_sale_and_the_bill() {
    let t = till().await;
    t.add_with(LATTE, vec![], &[], 1, Some(" allergic to nuts "));
    t.cart_set_line_kitchen_note(None, t.line().key, Some("extra hot".into()))
        .unwrap();
    t.add_with(TEA, vec![], &[], 1, Some("  "));
    let sale = t.sell().await;
    assert_eq!(sale["items"][0]["notes"], "allergic to nuts");
    assert!(sale["items"][1].get("notes").is_none_or(Value::is_null));
    // The cook's own note goes beside the sale, for the kitchen's screens, and
    // is nowhere in what was sold.
    assert_eq!(sale["kitchen_notes"][0], "extra hot");
    let mut sold = sale.clone();
    sold.as_object_mut().unwrap().remove("kitchen_notes");
    assert!(!sold.to_string().contains("extra hot"), "the cook's own");

    t.add_with(TEA, vec![], &[], 1, Some("no sugar"));
    let bill = t.send_to_table().await;
    assert_eq!(bill.lines[0].note.as_deref(), Some("no sugar"));
}

#[tokio::test]
async fn the_kitchens_screen_is_told_how_many_of_an_add_on() {
    let t = till().await;
    t.add_with(LATTE, oat(1), &[SHOT], 1, None);
    t.add_with(LATTE, oat(2), &[], 1, None);
    assert!(t.kitchen_send_cart(None).await.unwrap());
    let sent = &t.queued("send_cart_to_kitchen")[0]["lines"];
    assert_eq!(sent[0]["modifiers"], json!(["Oat milk", "Extra shot"]));
    assert_eq!(sent[1]["modifiers"], json!(["2× Oat milk"]));
}

// ── a dialled dose ──────────────────────────────────────────────────────────

/// The sugar on the coffee of the last sale, in spoons.
fn spoons(sale: &Value) -> Value {
    let line = &sale["items"][0];
    let coffee = match line["combo"]["picks"].as_array() {
        Some(picks) => picks.iter().find(|p| p["menu_item_id"] == COFFEE).unwrap(),
        None => line,
    };
    let addons = coffee["addons"].as_array().into_iter().flatten();
    let mut sugar = addons.filter(|a| a["addon_item_id"] == SUGAR);
    sugar.next().map_or(Value::Null, |a| a["amount"].clone())
}

#[tokio::test]
async fn a_drink_made_a_meal_keeps_the_sugar_dialled_on_it() {
    for (dose, extra, amount) in [
        (sugar(10), 200, json!(1.0)),
        (sugar(0), 0, json!(0.0)),
        (vec![], 0, Value::Null),
    ] {
        let t = till().await;
        t.coffee(dose);
        let key = t.line().key;
        let d = t.cart_make_it_a_meal(None, key.clone()).unwrap();
        t.cart_replace_combo(None, key, d.combo_id, d.picks, d.qty, d.notes)
            .unwrap();
        assert_eq!(t.subtotal(), 8000 + extra);
        // Opened again and saved as it is, it is the same meal.
        let key = t.line().key;
        let d = t.cart_combo_draft(None, key.clone()).unwrap();
        t.cart_replace_combo(None, key, d.combo_id, d.picks, d.qty, d.notes)
            .unwrap();
        assert_eq!(t.subtotal(), 8000 + extra);
        assert_eq!(spoons(&t.sell().await), amount);
    }
}

#[tokio::test]
async fn a_drink_rung_again_from_memory_has_the_sugar_it_had() {
    let t = till().await;
    t.coffee(sugar(10));
    let mut sale = pay(100_000);
    sale.customer_id = Some(NOUR.into());
    t.checkout(None, sale).await.unwrap();

    let last = t.last_item_config(COFFEE.into()).unwrap();
    assert!(
        last.words.contains("Sugar") && last.words.contains('1'),
        "{}",
        last.words
    );
    t.coffee(last.doses);
    assert_eq!(spoons(&t.sell().await), 1.0);

    let profile = t.customer_profile(NOUR.into()).unwrap().unwrap();
    let line = &profile.last_order[0];
    assert!(line.words.contains("Sugar"), "{}", line.words);
    t.coffee(line.doses.clone());
    assert_eq!(spoons(&t.sell().await), 1.0);

    // The server's profile says "sugar" but not how much: the till cannot add
    // it, so it does not name it.
    let usual = profile.usual.unwrap();
    assert_eq!((usual.words.as_str(), usual.doses.len()), ("", 0));
}

// ── staff drinks, and the parked list ───────────────────────────────────────

#[tokio::test]
async fn a_line_of_staff_drinks_counts_every_drink_on_it() {
    let t = till().await;
    let ask = |quantity: i32, note: &str| {
        let said = t
            .preview_staff_drink(StaffDrinkInput {
                menu_item_id: TEA.into(),
                size_label: None,
                quantity,
                note: note.into(),
                order_id: None,
                line_key: None,
            })
            .unwrap();
        (said.pool_label, !said.over_warning.is_empty())
    };
    assert_eq!(ask(1, "the kitchen"), ("2 left today".into(), false));
    assert_eq!(ask(3, "the kitchen"), ("Nothing left today".into(), false));
    assert_eq!(
        ask(5, "the kitchen"),
        ("2 over today's allowance".into(), true)
    );
    assert_eq!(
        ask(5, ""),
        ("3 left today".into(), false),
        "nothing given yet"
    );

    for (teas, over) in [(2, false), (2, true)] {
        t.add(TEA, teas);
        t.mark_staff_drink(None, t.line().key, "the kitchen".into(), None)
            .unwrap();
        assert_eq!(t.sell().await["items"][0]["staff_drink"]["overspent"], over);
        assert_eq!(
            t.staff_drinks_today().unwrap().last().unwrap().overspent,
            over
        );
    }
}

#[tokio::test]
async fn a_parked_order_shows_what_it_came_to_in_hand() {
    for (how, comes_to) in [("plain", 6000), ("deal", 5000), ("staff", 0)] {
        let t = till().await;
        t.add(TEA, 2);
        match how {
            "deal" => drop(t.cart_apply_deal(None, DEAL.into()).unwrap()),
            "staff" => drop(
                t.mark_staff_drink(None, t.line().key, "the kitchen".into(), None)
                    .unwrap(),
            ),
            _ => {}
        }
        assert_eq!(t.subtotal(), comes_to, "{how}");
        t.hold_cart(None, "Ali".into(), None, None).unwrap();
        assert_eq!(t.list_drafts().unwrap()[0].total_minor, comes_to, "{how}");
    }
}

// ── the recipe card ─────────────────────────────────────────────────────────

/// Extra shot: 9 g of beans, 12 g in a Large, which takes cream as well.
#[tokio::test]
async fn a_recipe_takes_the_amounts_of_the_size_asked_for() {
    let t = till().await;
    let line = |name: &str, id: &str, g: f64| {
        json!({ "ingredient_name": name, "ingredient_unit": "g", "quantity_used": g,
                "org_ingredient_id": id, "category_slug": "general", "size_label": "Large" })
    };
    let shot = json!([{ "id": OAT, "org_id": ORG, "name": "Extra shot", "addon_type": "extra", "default_price": 0,
        "is_active": true, "name_translations": {}, "created_at": AT, "updated_at": AT,
        "ingredients": [line("Beans", BRANCH, 9.0)],
        "sized_ingredients": [line("Beans", BRANCH, 12.0), line("Cream", TELLER, 5.0)] }]);
    Store::open(&t.path)
        .unwrap()
        .kv_put("catalog:addons", &shot.to_string())
        .unwrap();
    let recipe = |size: Option<&str>| -> Vec<(String, f64)> {
        t.compute_recipe(LATTE.into(), size.map(Into::into), oat(2), vec![])
            .unwrap()
            .into_iter()
            .map(|l| (l.ingredient_name, l.quantity))
            .collect()
    };
    assert_eq!(recipe(None), [("Beans".into(), 18.0)]);
    assert_eq!(recipe(Some("Small")), [("Beans".into(), 18.0)]);
    assert_eq!(
        recipe(Some("Large")),
        [("Beans".into(), 24.0), ("Cream".into(), 10.0)]
    );
}
