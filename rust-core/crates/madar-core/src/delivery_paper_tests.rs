//! What prints for a delivery order: which printer, by itself or not, and what
//! is on the paper.

use serde_json::{json, Value};

use super::*;
use crate::riders::tests::{id_of, row, Shop};
use crate::testkit::BRANCH;

const LATTE: &str = "00000000-0000-0000-0000-00000000b003";
const BURGER: &str = "00000000-0000-0000-0000-00000000b001";
const BAR: &str = "00000000-0000-0000-0000-00000000e001";
const GRILL: &str = "00000000-0000-0000-0000-00000000e002";
const PASTRY: &str = "00000000-0000-0000-0000-00000000e003";

/// A combo with a note, a line in a deal, and a plain line, as the feed has them.
fn cart() -> Value {
    json!({
        "lines": [
            { "menu_item_id": "c1", "item_name": "Lunch deal", "quantity": 1, "unit_price": 0, "line_total": 0,
              "line_kind": "combo", "combo_unit_price": 15_000, "notes": "one box", "addons": [], "optionals": [] },
            { "menu_item_id": BURGER, "item_name": "Burger", "quantity": 1, "unit_price": 12_000, "line_total": 10_000,
              "line_kind": "combo_part", "notes": "well done", "addons": [], "size_label": "one_size",
              "optionals": [{ "optional_field_id": "o1", "field_name": "Extra cheese", "price": 1_000 }] },
            { "menu_item_id": LATTE, "item_name": "Latte", "quantity": 2, "unit_price": 5_000, "line_total": 6_000,
              "line_kind": "combo_part", "combo_surcharge": 1_000, "size_label": "Large", "notes": null,
              "addons": [{ "addon_item_id": "a1", "addon_name": "Oat milk", "unit_price": 500, "quantity": 2 }],
              "optionals": [] },
            { "menu_item_id": "i3", "item_name": "Croissant", "quantity": 2, "unit_price": 5_500, "line_total": 9_000,
              "line_kind": "item", "deal_minor": 2_000, "notes": "warm", "addons": [], "optionals": [] },
        ],
        "deals": [{ "name": "Two for 90", "discount": 2_000 }],
    })
}

struct Kitchen {
    shop: Shop,
}

impl Kitchen {
    async fn open(locale: &str) -> Kitchen {
        let shop = Shop::open(locale).await;
        let mut r = row(42, "confirmed");
        r["cart"] = cart();
        r["delivery_notes"] = json!("Ring twice");
        shop.row("delivery", r);
        Kitchen { shop }
    }

    fn set(&self, mode: &str, rule: &str, stations: Value, routes: Value) {
        self.shop.row(
            "branch_settings",
            json!({ "id": BRANCH, "kitchen_routing_effective": mode, "kitchen_chit_print": rule,
                    "kitchen_stations": stations, "kitchen_routes": routes }),
        );
    }

    fn slips(&self, auto: bool, reprint: bool) -> Vec<CartLineChit> {
        self.shop
            .core
            .delivery_kitchen_slips(id_of(42), 32, PrinterBrand::Epson, auto, reprint)
            .unwrap()
    }
}

fn station(id: &str, name: &str, ip: &str, default: bool) -> Value {
    json!({ "id": id, "org_id": crate::testkit::ORG, "branch_id": BRANCH, "name": name, "name_translations": {},
            "sort_order": 0, "printer_brand": "epson", "printer_ip": ip, "printer_port": 9100,
            "is_default": default, "is_active": true,
            "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z" })
}

fn no_routes() -> Value {
    json!({ "categories": [], "items": [] })
}

#[tokio::test]
async fn paper_prints_by_itself_only_where_nobody_else_has_the_order() {
    let k = Kitchen::open("en").await;
    let auto = "auto_after_receipt";
    let screen = |on: bool| {
        k.shop.row(
            "device",
            json!({ "id": "dev1", "kind": if on { "kds" } else { "pos" } }),
        );
    };
    // mode, the branch's rule, a kitchen screen → papers
    let cases = [
        ("till", auto, false, 1),
        ("both", auto, false, 1),
        ("both", auto, true, 1),
        ("kds", auto, true, 0),
        // Set to screens, and there is none: nobody would cook it otherwise.
        ("kds", auto, false, 1),
        ("off", auto, false, 0),
        ("till", "on_tap", false, 0),
    ];
    for (mode, rule, has_screen, papers) in cases {
        k.set(mode, rule, json!([]), no_routes());
        screen(has_screen);
        assert_eq!(
            k.slips(true, false).len(),
            papers,
            "{mode} {rule} screen: {has_screen}"
        );
        // Asked for by hand it always prints.
        assert_eq!(k.slips(false, false).len(), 1, "{mode} {rule} by hand");
    }
    // This till's own say goes over the branch's.
    k.set("till", auto, json!([]), no_routes());
    k.shop
        .core
        .set_kitchen_chit_override("never".into())
        .unwrap();
    assert!(k.slips(true, false).is_empty());
    assert!(k
        .shop
        .core
        .delivery_kitchen_slips(id_of(1), 32, PrinterBrand::Epson, false, false)
        .unwrap()
        .is_empty());
}

#[tokio::test]
async fn one_paper_for_each_printer_with_all_that_goes_there() {
    let k = Kitchen::open("en").await;
    // The pastry section shares the bar's printer.
    k.set(
        "both",
        "auto_after_receipt",
        json!([
            station(BAR, "Bar", "10.0.0.5", false),
            station(GRILL, "Grill", "10.0.0.6", true),
            station(PASTRY, "Pastry", "10.0.0.5", false)
        ]),
        json!({ "categories": [], "items": [{ "menu_item_id": LATTE, "station_id": BAR }] }),
    );
    let slips = k.slips(true, false);
    let papers: Vec<_> = slips
        .iter()
        .map(|c| {
            let dishes: Vec<&str> = c.chit.items.iter().map(|i| i.item.as_str()).collect();
            (c.target.host.as_deref().unwrap(), dishes)
        })
        .collect();
    assert_eq!(
        papers,
        [
            ("10.0.0.6", vec!["Burger", "Croissant"]),
            ("10.0.0.5", vec!["Latte"])
        ]
    );
    let text =
        |c: &CartLineChit| -> Vec<String> { c.preview.iter().map(|l| l.text.clone()).collect() };
    let grill = text(&slips[0]);
    assert_eq!(&grill[..2], ["KITCHEN", "DELIVERY D42"]);
    let grill = grill.join("\n");
    for on_it in [
        "1x Burger\n", // no "one_size" on paper
        "» In Lunch deal",
        "- Extra cheese",
        "well done — one box",
        "2x Croissant",
        "warm",
        "D-OCT-261224-0042",
    ] {
        assert!(grill.contains(on_it), "{on_it:?} in\n{grill}");
    }
    assert!(!grill.contains("Ring twice"), "that is for the rider");
    let bar = text(&slips[1]).join("\n");
    assert!(
        bar.contains("2x Latte (Large)") && bar.contains("- Oat milk x2"),
        "{bar}"
    );
    assert!(bar.contains("one box"));
    assert!(slips.iter().all(|c| !c.bytes.is_empty()));

    let again = k.slips(false, true);
    assert_eq!(again[0].preview[0].text, "KITCHEN · REPRINT");
}

/// "Reprint" tells the cook not to make it twice. Where nothing prints or shows
/// by itself, the paper asked for is the first the kitchen hears of the order.
#[tokio::test]
async fn a_first_paper_is_never_headed_as_a_reprint() {
    let k = Kitchen::open("en").await;
    let auto = "auto_after_receipt";
    // mode, the branch's rule, this till's own, a kitchen screen → a reprint
    let cases = [
        ("till", auto, "follow", false, true),
        ("till", "on_tap", "follow", false, false),
        ("till", auto, "never", false, false),
        ("kds", "on_tap", "follow", true, true),
        ("kds", "on_tap", "follow", false, false),
    ];
    for (mode, rule, own, screen, reprint) in cases {
        k.set(mode, rule, json!([]), no_routes());
        k.shop.row(
            "device",
            json!({ "id": "dev1", "kind": if screen { "kds" } else { "pos" } }),
        );
        k.shop.core.set_kitchen_chit_override(own.into()).unwrap();
        let heading = k.slips(false, true).remove(0).preview.remove(0).text;
        assert_eq!(
            heading.contains("REPRINT"),
            reprint,
            "{mode} {rule} {own} screen: {screen}"
        );
    }
}

/// Switched off for the evening after somebody ordered it: this till's menu no
/// longer has it, so its section cannot be told. It is still cooked.
#[tokio::test]
async fn a_dish_taken_off_the_menu_since_still_prints() {
    let k = Kitchen::open("en").await;
    let category = "00000000-0000-0000-0000-00000000ca01";
    k.set(
        "till",
        "auto_after_receipt",
        json!([station(BAR, "Bar", "10.0.0.5", false)]),
        json!({ "categories": [{ "category_id": category, "station_id": BAR }], "items": [] }),
    );
    let item = |id: &str, name: &str, category: Value| {
        json!({ "id": id, "org_id": crate::testkit::ORG, "name": name, "name_translations": {},
                "category_id": category, "base_price": 5_000, "is_active": true, "sizes": [],
                "addon_slots": [], "optional_fields": [], "recipes": [], "allowed_addon_ids": [],
                "description_translations": {},
                "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z" })
    };
    // The latte is the bar's, no section takes the burger, and the croissant
    // is off the menu.
    let menu = json!([
        item(LATTE, "Latte", json!(category)),
        item(BURGER, "Burger", Value::Null)
    ]);
    k.shop
        .core
        .store
        .kv_put(menu::K_MENU_ITEMS, &menu.to_string())
        .unwrap();
    k.shop.core.invalidate_catalog_cache();
    let slips = k.slips(true, false);
    let papers: Vec<_> = slips
        .iter()
        .map(|c| {
            let dishes: Vec<&str> = c.chit.items.iter().map(|i| i.item.as_str()).collect();
            (c.target.host.as_deref(), dishes)
        })
        .collect();
    assert_eq!(
        papers,
        [(Some("10.0.0.5"), vec!["Latte"]), (None, vec!["Croissant"])]
    );
}

#[tokio::test]
#[cfg_attr(feature = "edition", ignore = "the edition: it has no delivery")]
async fn the_kitchen_reads_the_menus_names_in_its_own_language() {
    let k = Kitchen::open("ar").await;
    k.set("till", "auto_after_receipt", json!([]), no_routes());
    k.shop
        .core
        .store
        .kv_put(
            menu::K_MENU_ITEMS,
            &json!([{ "id": LATTE, "org_id": crate::testkit::ORG, "name": "Latte", "name_translations": { "ar": "لاتيه" },
                      "base_price": 5_000, "is_active": true, "sizes": [], "addon_slots": [], "optional_fields": [],
                      "recipes": [], "allowed_addon_ids": [], "description_translations": {},
                      "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z" }])
            .to_string(),
        )
        .unwrap();
    k.shop.core.invalidate_catalog_cache();
    let slip = k.slips(true, false).remove(0);
    let names: Vec<&str> = slip.chit.items.iter().map(|i| i.item.as_str()).collect();
    assert_eq!(
        names,
        ["Burger", "لاتيه", "Croissant"],
        "one off the menu keeps its own"
    );
    assert_eq!(slip.preview[1].text, "توصيل \u{2068}D42\u{2069}");
}

#[tokio::test]
async fn the_bag_says_who_where_and_what_to_collect() {
    let k = Kitchen::open("en").await;
    let slip = k.shop.core.delivery_slip(id_of(42)).unwrap();
    assert_eq!(slip.display_number, "D42");
    assert_eq!(slip.payment_label, "COLLECT EGP 240.00 · Cash");
    assert_eq!(slip.delivery_address.as_deref(), Some("7 Road 9"));
    assert_eq!(slip.delivery_notes.as_deref(), Some("Ring twice"));
    assert_eq!((slip.total_minor, slip.delivery_fee_minor), (24_000, 4_000));
    // The combo with its items under it; the deal on a row of its own.
    assert_eq!(slip.lines.len(), 2);
    let combo = &slip.lines[0];
    assert_eq!((combo.unit_price_minor, combo.parts.len()), (15_000, 2));
    // 100 + 10 cheese, 60 + two oat milks for each of two lattes.
    assert_eq!(combo.line_total_minor, 11_000 + 8_000);
    assert_eq!(combo.parts[1].addons[0].price_minor, 2_000);
    assert_eq!(slip.lines[1].line_total_minor, 11_000);
    assert_eq!(slip.deals[0].discount_minor, 2_000);

    // It goes through the receipt's own layout; the last word is the money.
    let ctx = receipt::EscPosCtx {
        currency: "EGP".into(),
        ..crate::combos_tests::escpos_ctx(&k.shop.core)
    };
    let paper = receipt::layout(&slip, &ctx);
    let text: Vec<&str> = paper.iter().map(|l| l.text.as_str()).collect();
    let text = text.join("\n");
    assert!(
        text.contains("01001234567") && text.contains("COLLECT EGP 240.00"),
        "{text}"
    );

    // Said by InstaPay: still to collect. Paid already: nothing.
    let mut r = row(42, "confirmed");
    r["payment_method_hint"] = json!("instapay");
    k.shop.row("delivery", r.clone());
    let label = |k: &Kitchen| k.shop.core.delivery_slip(id_of(42)).unwrap().payment_label;
    assert_eq!(label(&k), "COLLECT EGP 240.00 · InstaPay");
    r["prepaid_method"] = json!("instapay");
    k.shop.row("delivery", r);
    assert_eq!(label(&k), "PAID · collect nothing");
    assert!(k.shop.core.delivery_slip(id_of(1)).is_none());
}
