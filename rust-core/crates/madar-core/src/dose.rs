//! The dose on the till: an option sold in an amount the teller dials (a
//! coffee dose in grams), under the size on the item sheet.
//!
//! The RULE is madar-shared's (`madar_catalog::dose`, the server's own copy):
//! which group is a dose, which option it sells, the range, the step, where
//! it starts for a size, what an amount costs and how it is written. This
//! module only states that rule in the till's shapes:
//!
//! - [`item_doses`]: what the item sheet's wheel shows. Every stop the wheel
//!   can rest on arrives as its ticks (what the sheet sends back) and a ready
//!   label ("17.5"); the sheet works nothing out.
//! - [`DoseSelection`]: what the sheet sends back for a dose someone dialled.
//!   A dose nobody touched is NOT sent: the line is then made at the size's
//!   amount, exactly as the server makes a line that says nothing.
//! - [`named`]: how a sold dose reads on the cart line, the chit and the
//!   receipt ("Coffee 17.5 g"), the same words the server writes on the sale.
//!
//! Amounts are in TICKS throughout (`amount × 10^decimals`; 17.5 g at one
//! decimal is 175), as the shared rule counts them.
//!
//! The rule reaches the till on the menu rows' `pricing.groups[].amount`
//! (`catalog_pricing::PricingMirror`). A menu without one has no dose
//! anywhere, and everything here answers empty.

use madar_catalog::view::AmountView;
use madar_catalog::CatalogView;

use crate::menu;

/// The most stops a wheel is given. A rule is a few dozen stops (0 to 20 g in
/// halves is 41); this only keeps a mistyped rule from building a list of a
/// million rows.
const MOST_STOPS: usize = 2_001;

/// A dose someone dialled, as the item sheet sends it back.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DoseSelection {
    /// The option the dose group sells ([`ItemDoseView::option_id`]).
    pub option_id: String,
    /// The stop the wheel rests on ([`DoseStopView::ticks`]). Zero is an
    /// answer: the drink is made without.
    pub ticks: i64,
}

/// One stop of a dose wheel.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DoseStopView {
    /// What to send back when the wheel rests here.
    pub ticks: i64,
    /// The amount as a person reads it: `18`, or `17.5` to a tenth.
    pub label: String,
}

/// A dose of an item, as the item sheet's wheel shows it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ItemDoseView {
    pub group_id: String,
    /// The group's name in the till's language ("Coffee dose").
    pub name: String,
    /// The option the group sells: what a [`DoseSelection`] names.
    pub option_id: String,
    /// What one unit is called ("g"); `None` when the shop named none.
    pub unit: Option<String>,
    /// Every amount the wheel can rest on, least first.
    pub stops: Vec<DoseStopView>,
    /// Where the wheel starts for the size asked about: the size's own
    /// amount, else the group's. Always one of [`Self::stops`].
    pub start_ticks: i64,
    /// What ONE whole unit costs (0 = the dose is free at any amount).
    pub unit_price_minor: i64,
}

/// The ids of the options `view`'s dose groups sell. They are never offered
/// as ordinary add-ons: a tick is not an amount.
pub(crate) fn option_ids(view: &CatalogView) -> Vec<String> {
    madar_catalog::dose::doses(&view.item)
        .map(|(_, _, option)| option.to_string())
        .collect()
}

/// The ids of `view`'s dose groups (the ones with an option to sell).
pub(crate) fn group_ids(view: &CatalogView) -> Vec<String> {
    madar_catalog::dose::doses(&view.item)
        .map(|(group, _, _)| group.id.clone())
        .collect()
}

/// An amount with its unit word: `17.5 g`, or `17.5` when the shop named no
/// unit.
pub(crate) fn said(rule: &AmountView, ticks: i64) -> String {
    let amount = madar_catalog::dose::format(rule.decimals, ticks);
    match rule.unit.as_deref().map(str::trim).filter(|u| !u.is_empty()) {
        Some(unit) => format!("{amount} {unit}"),
        None => amount,
    }
}

/// A sold dose as a line names it: `Coffee 17.5 g (standard 14.0 g)`, or
/// `Coffee 14.0 g (standard)` at the size's own amount. The words after the
/// name are madar-shared's (`madar_catalog::dose::written`), the ones the
/// server writes on the sale's add-on line, so a receipt printed offline
/// reads like one printed from the server's record. They follow the language
/// the option's name is in: the name arrives already in the till's language,
/// and a line must not mix two.
pub(crate) fn named(option_name: &str, rule: &AmountView, size: Option<&str>, ticks: i64) -> String {
    let arabic = option_name.chars().any(|c| ('\u{0600}'..='\u{06FF}').contains(&c));
    let lang = if arabic { "ar" } else { "en" };
    format!("{option_name} {}", madar_catalog::dose::written(rule, size, ticks, lang))
}

/// Every amount a rule allows a line of `size`, least first: from `min` in
/// steps up to the size's own ceiling, else the group's `max`
/// (`madar_catalog::dose::max_for`: a single dials up to 15 g, a double to 30).
fn stops(rule: &AmountView, size: Option<&str>) -> Vec<DoseStopView> {
    let max = madar_catalog::dose::max_for(rule, size);
    let stop = |ticks: i64| DoseStopView {
        ticks,
        label: madar_catalog::dose::format(rule.decimals, ticks),
    };
    if max <= rule.min {
        return vec![stop(rule.min)];
    }
    let step = rule.step.max(1);
    (0..)
        .map(|i| rule.min + i * step)
        .take_while(|t| *t <= max)
        .take(MOST_STOPS)
        .map(stop)
        .collect()
}

/// The item's doses for a line of `size`, for the sheet's wheels. `unified`
/// is the item's groups from the unified mirror (their authored names);
/// a group it does not name is called by its option's name.
pub(crate) fn item_doses(
    view: &CatalogView,
    addon_catalog: &[menu::AddonItemView],
    unified: &[menu::UnifiedGroup],
    locale: &str,
    size: Option<&str>,
) -> Vec<ItemDoseView> {
    madar_catalog::dose::doses(&view.item)
        .map(|(group, rule, option)| {
            let option_name = addon_catalog
                .iter()
                .find(|a| a.id == option)
                .map(|a| a.name.clone())
                .or_else(|| view.option(option).map(|o| o.name.clone()))
                .unwrap_or_default();
            let name = unified
                .iter()
                .find(|g| g.group_id == group.id && !g.name.is_empty())
                .map(|g| menu::resolve(&g.name_translations, &g.name, locale))
                .filter(|n| !n.is_empty())
                .unwrap_or(option_name);
            ItemDoseView {
                group_id: group.id.clone(),
                name,
                option_id: option.to_string(),
                unit: rule
                    .unit
                    .as_deref()
                    .map(str::trim)
                    .filter(|u| !u.is_empty())
                    .map(str::to_string),
                stops: stops(rule, size),
                start_ticks: madar_catalog::dose::default_for(rule, size),
                unit_price_minor: view.option(option).map_or(0, |o| o.price),
            }
        })
        .collect()
}
