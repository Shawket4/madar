//! A delivery order's paper: the kitchen's slips when it is accepted, and the
//! slip on the bag. Built from the local row; the host prints it.

use std::collections::HashMap;

use madar_api::models::DeliveryOrder;
use madar_time::ext::*;
use serde::Deserialize;

use crate::cart::{real_size, CartLineView};
use crate::checkout::{
    note_text, ReceiptDealView, ReceiptLineView, ReceiptModifierView, ReceiptPartView, ReceiptView,
};
use crate::error::CoreError;
use crate::menu::{KIND_COMBO, KIND_ITEM};
use crate::receipt::{self, CartLineChit, KitchenSlip, KitchenSlipItem, PrinterBrand};
use crate::riders::{prepaid, Methods};
use crate::time_compat::OwnOffset;
use crate::{branch_reads, i18n, kds, menu, timefmt, MadarCore};

const KIND_PART: &str = "combo_part";

/// A dish for the kitchen, and the menu item that says which printer it goes to.
type Dish = (String, KitchenSlipItem);

/// The order's frozen cart (`delivery_orders.cart`), as far as paper reads it.
#[derive(Default, Deserialize)]
#[serde(default)]
struct Cart {
    lines: Vec<Line>,
    deals: Vec<Deal>,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Line {
    menu_item_id: String,
    item_name: String,
    size_label: Option<String>,
    unit_price: i64,
    quantity: i64,
    line_total: i64,
    notes: Option<String>,
    addons: Vec<Addon>,
    optionals: Vec<Optional>,
    /// `combo` (a header, no money), its `combo_part`s after it, else an item.
    line_kind: String,
    combo_unit_price: Option<i64>,
    combo_surcharge: i64,
    deal_minor: i64,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Addon {
    addon_item_id: String,
    addon_name: String,
    unit_price: i64,
    quantity: i64,
    dose_ticks: Option<i64>,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Optional {
    optional_field_id: String,
    field_name: String,
    price: i64,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Deal {
    name: String,
    discount: i64,
}

impl Cart {
    /// `None`: a cart this build cannot read prints nothing rather than half
    /// an order.
    fn of(order: &DeliveryOrder) -> Option<Cart> {
        serde_json::from_value(order.cart.clone()).ok()
    }
}

/// The menu's names in the till's language, by id: the feed's copy of an order
/// carries only the names it was written with.
#[derive(Default)]
struct Names(HashMap<String, String>);

impl Names {
    fn of(&self, id: &str, else_: &str) -> String {
        self.0.get(id).map_or(else_, String::as_str).to_string()
    }

    fn addon(&self, a: &Addon) -> String {
        // A dose says its amount in its name ("Coffee 17.5 g").
        let name = match a.dose_ticks {
            Some(_) => a.addon_name.clone(),
            None => self.of(&a.addon_item_id, &a.addon_name),
        };
        if a.quantity > 1 {
            format!("{name} x{}", a.quantity)
        } else {
            name
        }
    }

    fn optional(&self, o: &Optional) -> String {
        self.of(&o.optional_field_id, &o.field_name)
    }
}

impl MadarCore {
    fn paper_names(&self) -> Names {
        let mut names = HashMap::new();
        for item in menu::menu_items(&self.store, &self.current_locale()).unwrap_or_default() {
            for o in item.optional_fields {
                names.insert(o.id, o.name);
            }
            names.insert(item.id, item.name);
        }
        for a in self.list_addon_catalog().unwrap_or_default() {
            names.insert(a.id, a.name);
        }
        Names(names)
    }

    fn held_order(&self, id: &str) -> Option<DeliveryOrder> {
        let branch = self.session_branch_id().ok()?;
        crate::feed_reads::delivery_rows(&self.store, &branch)
            .into_iter()
            .find(|o| o.id.to_string() == id)
    }

    /// The kitchen's slips for an order, each routed to its printer. `auto`:
    /// only what the branch prints by itself (none where a kitchen screen has
    /// the order); `reprint`: the kitchen may have had it already, and the
    /// heading says so. Printed by hand where nothing prints or shows by
    /// itself, it is the kitchen's first copy whatever `reprint` says. Local.
    pub fn delivery_kitchen_slips(
        &self,
        order_id: String,
        width: u32,
        till_brand: PrinterBrand,
        auto: bool,
        reprint: bool,
    ) -> Result<Vec<CartLineChit>, CoreError> {
        let Some((order, cart)) = self
            .held_order(&order_id)
            .and_then(|o| Cart::of(&o).map(|c| (o, c)))
        else {
            return Ok(Vec::new());
        };
        let reprint = reprint && (auto || self.kitchen_hears_by_itself());
        let dishes = row_dishes(&cart, &self.paper_names(), &self.current_locale());
        // The order's own note is for the rider: it is on the bag, not here.
        Ok(self.order_slips(&order, dishes, Vec::new(), width, till_brand, auto, reprint))
    }

    /// The same slips for a phone order this till just rang, from the cart's
    /// own lines: they still carry the notes meant for the kitchen alone, which
    /// never leave the till. By hand (`auto` false), none where the shop has no
    /// kitchen to tell.
    pub(crate) fn cart_order_slips(
        &self,
        order: &DeliveryOrder,
        lines: &[CartLineView],
        notes: Vec<String>,
        width: u32,
        till_brand: PrinterBrand,
        auto: bool,
    ) -> Vec<CartLineChit> {
        if self.kitchen_field(branch_reads::F_ROUTING).as_deref() == Some("off") {
            return Vec::new();
        }
        let locale = self.current_locale();
        let dishes = lines
            .iter()
            .flat_map(|l| {
                let ids: Vec<String> = if l.kind == KIND_COMBO {
                    l.parts.iter().map(|p| p.item_id.clone()).collect()
                } else {
                    vec![l.item_id.clone()]
                };
                ids.into_iter()
                    .zip(receipt::slip_items_for_cart_line(l, &locale))
            })
            .collect();
        self.order_slips(order, dishes, notes, width, till_brand, auto, false)
    }

    /// One slip per printer, everything of the order that goes there on it.
    #[allow(clippy::too_many_arguments, reason = "what a slip is made of, named")]
    fn order_slips(
        &self,
        order: &DeliveryOrder,
        dishes: Vec<Dish>,
        top_notes: Vec<String>,
        width: u32,
        till_brand: PrinterBrand,
        auto: bool,
        reprint: bool,
    ) -> Vec<CartLineChit> {
        let Some(mode) = self.paper_mode(auto) else {
            return Vec::new();
        };
        let locale = self.current_locale();
        let items = menu::menu_items(&self.store, &locale).unwrap_or_default();
        let (stations, routes) = self.chit_routing();
        let mut slips: Vec<(kds::ChitPrinterTarget, Vec<KitchenSlipItem>)> = Vec::new();
        for (item_id, dish) in dishes {
            let known = items.iter().find(|i| i.id == item_id);
            let target = kds::kitchen_bound_target(
                Some(mode),
                routes.as_ref(),
                &stations,
                &item_id,
                known.and_then(|i| i.category_id.as_deref()),
            )
            // Off the menu since it was ordered: this till cannot tell its
            // section any more, and it still has to be cooked.
            .or_else(|| known.is_none().then(kds::ChitPrinterTarget::till));
            let Some(target) = target else {
                continue;
            };
            // Two sections at one printer are one paper.
            let same =
                |t: &kds::ChitPrinterTarget| (&t.host, t.port) == (&target.host, target.port);
            match slips.iter_mut().find(|(t, _)| same(t)) {
                Some((_, on)) => on.push(dish),
                None => slips.push((target, vec![dish])),
            }
        }

        let view = self.delivery_view(order);
        let mut labels = self.kitchen_chit_labels();
        // In the place of "Table 5": what it is and the number on the bag, as
        // large as the printer sets it.
        labels.table = if order.channel == "pickup" {
            i18n::tr(&locale, "delivery.pickup")
        } else {
            i18n::tr(&locale, "slip.delivery")
                .replace("{number}", "")
                .trim()
                .to_string()
        };
        if reprint {
            labels.heading = i18n::tr(&locale, "kitchen.chit_heading_reprint");
        }
        let at = timefmt::format(
            &self.store,
            &self.corrected_now().rfc3339(),
            timefmt::TimeStyle::Time,
            &locale,
        );
        slips
            .into_iter()
            .map(|(target, items)| {
                let slip = KitchenSlip {
                    mark: None,
                    table_label: view.number.clone(),
                    ticket_ref: view.order_ref.clone(),
                    at: at.clone(),
                    teller: self.chit_teller(None),
                    top_notes: top_notes.clone(),
                    items,
                    service_mode: None,
                };
                let brand = match target.brand.as_deref() {
                    Some("star") if !target.is_till() => PrinterBrand::Star,
                    Some(_) if !target.is_till() => PrinterBrand::Epson,
                    _ => till_brand,
                };
                CartLineChit {
                    preview: receipt::kitchen_slip_preview(&slip, &labels, width),
                    bytes: self.raster_kitchen_slip_with(&slip, &labels, brand, target.is_till()),
                    chit: slip,
                    target,
                }
            })
            .collect()
    }

    /// The kitchen mode these slips are routed under; `None`: no paper. By
    /// itself, paper follows the counter's rule (the branch's, or this till's
    /// own), and a branch set to screens that has none registered gets it all
    /// the same: nobody would cook the order otherwise. Asked for by hand it
    /// always prints.
    fn paper_mode(&self, auto: bool) -> Option<&'static str> {
        if !auto {
            return Some("both");
        }
        let rule = self.kitchen_field(branch_reads::F_CHIT_PRINT);
        if !kds::auto_chits_on(rule.as_deref(), self.kitchen_chit_override_value()) {
            return None;
        }
        match self.kitchen_field(branch_reads::F_ROUTING).as_deref() {
            Some("till" | "both") => Some("both"),
            Some("kds") if !self.kitchen_has_a_screen() => Some("both"),
            _ => None,
        }
    }

    /// Does an accepted order reach the cook with no tap: on paper that prints
    /// by itself, or on a screen (the server's rule, `kitchen::fire_delivery`)?
    pub(crate) fn kitchen_hears_by_itself(&self) -> bool {
        let screens = || {
            matches!(
                self.kitchen_field(branch_reads::F_ROUTING).as_deref(),
                Some("kds" | "both")
            ) && self.kitchen_has_a_screen()
        };
        self.paper_mode(true).is_some() || screens()
    }

    fn kitchen_field(&self, field: (&'static str, &'static str)) -> Option<String> {
        self.branch_field::<String>(field)
            .ok()
            .and_then(branch_reads::Source::value)
    }

    fn kitchen_has_a_screen(&self) -> bool {
        self.session_branch_id()
            .is_ok_and(|b| self.branch_has_kitchen_screen(&b))
    }

    /// The slip on the rider's bag: number, address, items, what to collect.
    /// Local.
    pub fn delivery_slip(&self, order_id: String) -> Option<ReceiptView> {
        self.bag_slip(&self.held_order(&order_id)?)
    }

    /// It is the receipt's own layout. What to take at the door is its payment
    /// line, which every layout prints bold at the foot.
    pub(crate) fn bag_slip(&self, order: &DeliveryOrder) -> Option<ReceiptView> {
        let cart = Cart::of(order)?;
        let locale = self.current_locale();
        let view = self.delivery_view(order);
        let methods = Methods::of(&self.store);
        let payment_label = if prepaid(order).is_some() {
            i18n::tr(&locale, "slip.paid")
        } else {
            i18n::tr(&locale, "slip.collect")
                .replace("{amount}", &self.money_words(order.total))
                .replace(
                    "{method}",
                    &self.payment_method_label(methods.pays(order).to_string()),
                )
        };
        Some(ReceiptView {
            local_order_id: view.id.clone(),
            display_number: view.number.clone().unwrap_or_default(),
            lines: bag_lines(&cart, &self.paper_names()),
            deals: cart
                .deals
                .into_iter()
                .map(|d| ReceiptDealView {
                    name: d.name,
                    discount_minor: d.discount,
                })
                .collect(),
            payment_label,
            subtotal_minor: order.subtotal,
            discount_minor: view.discount_minor,
            tax_minor: view.tax_minor,
            tax_inclusive: view.tax_inclusive,
            tax_rate: order.tax_rate_applied.unwrap_or(0.0),
            service_charge_minor: order.service_charge_amount.unwrap_or(0),
            delivery_fee_minor: order.delivery_fee,
            total_minor: order.total,
            is_delivery: true,
            delivery_channel: Some(order.channel.clone()),
            customer_name: Some(view.customer_name).filter(|s| !s.trim().is_empty()),
            customer_phone: Some(view.customer_phone).filter(|s| !s.trim().is_empty()),
            delivery_address: view.address,
            delivery_zone: view.zone_name,
            delivery_ref: view.order_ref,
            delivery_notes: view.delivery_notes,
            created_at: order.created_at.rfc3339_own(),
            ..ReceiptView::default()
        })
    }
}

/// The order's dishes: a combo's items one by one, each tagged with it and
/// carrying its note, as a counter sale's are.
fn row_dishes(cart: &Cart, names: &Names, locale: &str) -> Vec<Dish> {
    let mut combo: Option<(String, Option<String>)> = None;
    let mut out = Vec::new();
    for l in &cart.lines {
        let name = names.of(&l.menu_item_id, &l.item_name);
        match l.line_kind.as_str() {
            KIND_COMBO => {
                let tag = i18n::tr(locale, "combo.in_combo").replace("{combo}", name.trim());
                combo = Some((tag, note_text(l.notes.as_deref())));
                continue;
            }
            KIND_PART => {}
            _ => combo = None,
        }
        let notes: Vec<String> = [
            note_text(l.notes.as_deref()),
            combo.as_ref().and_then(|c| c.1.clone()),
        ]
        .into_iter()
        .flatten()
        .collect();
        out.push((
            l.menu_item_id.clone(),
            KitchenSlipItem {
                item: name,
                qty: l.quantity,
                size_label: real_size(l.size_label.clone()),
                modifiers: l
                    .addons
                    .iter()
                    .map(|a| names.addon(a))
                    .chain(l.optionals.iter().map(|o| names.optional(o)))
                    .collect(),
                note: (!notes.is_empty()).then(|| notes.join(" — ")),
                combo: combo.as_ref().map(|c| c.0.clone()),
                recipe: Vec::new(),
                steps: Vec::new(),
            },
        ));
    }
    out
}

/// The order's lines as a receipt prints them: a combo with its items under
/// it, every line at its normal price (a deal has a row of its own).
fn bag_lines(cart: &Cart, names: &Names) -> Vec<ReceiptLineView> {
    let mut out: Vec<ReceiptLineView> = Vec::new();
    for l in &cart.lines {
        // Priced for one unit under a line, for the whole line under a combo.
        let units = if l.line_kind == KIND_PART {
            l.quantity
        } else {
            1
        };
        let addons: Vec<ReceiptModifierView> = l
            .addons
            .iter()
            .map(|a| ReceiptModifierView {
                name: names.addon(a),
                price_minor: a.unit_price * a.quantity.max(1) * units,
            })
            .collect();
        let optionals: Vec<ReceiptModifierView> = l
            .optionals
            .iter()
            .map(|o| ReceiptModifierView {
                name: names.optional(o),
                price_minor: o.price * units,
            })
            .collect();
        let name = names.of(&l.menu_item_id, &l.item_name);
        let size_label = real_size(l.size_label.clone());
        let note = note_text(l.notes.as_deref());
        let combo = out.last_mut().filter(|c| c.kind == KIND_COMBO);
        if let (KIND_PART, Some(combo)) = (l.line_kind.as_str(), combo) {
            let extras: i64 = addons.iter().chain(&optionals).map(|m| m.price_minor).sum();
            combo.line_total_minor += l.line_total + extras;
            combo.parts.push(ReceiptPartView {
                name,
                qty: l.quantity,
                size_label,
                slot_name: None,
                surcharge_minor: l.combo_surcharge,
                addons,
                optionals,
                note,
            });
            continue;
        }
        let is_combo = l.line_kind == KIND_COMBO;
        out.push(ReceiptLineView {
            name,
            qty: l.quantity,
            size_label,
            line_total_minor: l.line_total + l.deal_minor,
            addons,
            optionals,
            kind: if is_combo { KIND_COMBO } else { KIND_ITEM }.to_string(),
            unit_price_minor: if is_combo {
                l.combo_unit_price.unwrap_or(0)
            } else {
                l.unit_price
            },
            deal_minor: l.deal_minor,
            note,
            ..ReceiptLineView::default()
        });
    }
    out
}

#[cfg(test)]
#[path = "delivery_paper_tests.rs"]
mod tests;
