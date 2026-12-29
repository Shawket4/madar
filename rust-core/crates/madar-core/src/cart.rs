//! Cart — client-only, in-progress order state. The cart is NOT a wire model: it
//! lives entirely on the device, persists in `kv` so a half-built order survives
//! an app restart, and is the input to the pricing engine (`pricing::price_cart`,
//! the money source of truth). This module owns line identity + the *charged*
//! price resolution (size, addon swap-delta vs additive, optionals — mirroring
//! the Flutter ItemDetailSheet), recording the resolved prices VERBATIM so an
//! offline receipt equals the server's record. Totals still go through `pricing`.
//!
//! A line is keyed by a SIGNATURE over its full selection (item + size + addons +
//! optionals + notes) so identical configs merge and distinct ones don't. A
//! simple (option-less) line's signature is just its `item_id`, so the basic
//! add/qty/remove path is unchanged. `StoredLine` is forward-compatible: the
//! modifier fields default in, so older blobs still load.

use std::collections::HashMap;

use madar_api::models;
use serde::{Deserialize, Serialize};

use crate::catalog_pricing::{self, PricingMirror};
use crate::dose::DoseSelection;
use crate::error::{CoreError, CoreResult};
use crate::menu;
use crate::pricing::{self, DiscountKind, PriceCartInput};
use crate::store::Store;
use crate::tax::Minor;

/// kv key — the whole cart is one JSON array.
pub(crate) const K_CART: &str = "cart:lines";
/// kv key — the selected discount id (empty = none).
pub(crate) const K_DISCOUNT: &str = "cart:discount";
/// kv key — a discount typed by hand (JSON [`ManualDiscount`]; empty = none).
pub(crate) const K_DISCOUNT_MANUAL: &str = "cart:discount_manual";
/// kv key — the manager approval that let the cart's discount past the
/// person's cap (JSON `approvals::ApprovalView`; empty = none).
pub(crate) const K_DISCOUNT_APPROVAL: &str = "cart:discount_approval";
/// kv key — the ORDER's note (for the whole sale, not a line); empty = none.
pub(crate) const K_NOTE: &str = "cart:note";
/// kv key — parked/held carts (drafts) as a JSON array.
pub(crate) const K_DRAFTS: &str = "cart:drafts";
/// kv key — per-line KITCHEN-ONLY notes (JSON map, line key → text): on every
/// kitchen paper and screen of the order until it is over (allergies are written
/// here, so printing never clears one), never on the customer receipt.
pub(crate) const K_KITCHEN_NOTES: &str = "cart:kitchen_notes";
/// kv key — the CART-level kitchen note (the whole-cart kitchen print's own
/// note, distinct from [`K_NOTE`]'s order note). Same rule.
pub(crate) const K_KITCHEN_NOTE: &str = "cart:kitchen_note";
/// kv key — the order key a counter cart was sent to the kitchen under before
/// it was charged ("Send to kitchen", from madar #21). The sale takes it as
/// its own, so the kitchen ticket the server and the LAN copy already have for
/// the cart becomes the sale's instead of a second one.
const K_KITCHEN_KEY: &str = "cart:kitchen_key";
/// kv key — what the cart's last "Send to kitchen" sent (JSON map, line key →
/// quantity). The automatic chits after the receipt (Release B) leave out a
/// line sent unchanged, so the kitchen never gets the same chit twice.
const K_KITCHEN_SENT: &str = "cart:kitchen_sent";
/// kv key — of that, what the whole-cart chit printed (same shape): a line may be
/// on the kitchen's screen and not on its paper yet.
const K_KITCHEN_PAPER: &str = "cart:kitchen_paper";
/// kv key — the kitchen notes that went with each of those two (JSON map, its key
/// → [`Notes`]): one that reads otherwise now goes again, and says so.
const K_KITCHEN_NOTED: &str = "cart:kitchen_noted";
/// Under [`K_KITCHEN_NOTED`]: each dish's note as it first went to the screens
/// (blank for none), [`CHANGED`] once another one did.
const SCREEN: &str = "screen";
/// No note reads so: they are trimmed.
const CHANGED: &str = " ";
/// Under [`K_KITCHEN_NOTED`], filed under "": the table its last paper named.
const TABLE: &str = "table";
/// kv key — the cart the last whole-cart chit was made from ([`Built`]).
const K_KITCHEN_BUILT: &str = "cart:kitchen_built";
/// kv key — which chit that was, by its id. The till's, not the order's: the
/// order may be parked, sold or at another table before the printer is done.
const K_KITCHEN_PRINTING: &str = "cart:kitchen_printing";
/// kv key — the ids of the last chits that printed (JSON list, all carts).
const K_KITCHEN_PRINTED: &str = "cart:kitchen_printed";

/// The key this cart was sent to the kitchen under, if it was.
pub(crate) fn kitchen_key(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<uuid::Uuid>> {
    Ok(store
        .kv_get(&key_for(ctx, K_KITCHEN_KEY))?
        .and_then(|v| uuid::Uuid::parse_str(&v).ok()))
}

/// That key, minted the first time the cart goes to the kitchen.
pub(crate) fn kitchen_key_or_new(store: &Store, ctx: Ctx<'_>) -> CoreResult<uuid::Uuid> {
    if let Some(k) = kitchen_key(store, ctx)? {
        return Ok(k);
    }
    let k = uuid::Uuid::new_v4();
    store.kv_put(&key_for(ctx, K_KITCHEN_KEY), &k.to_string())?;
    Ok(k)
}

/// That key made an order already (a phone order whose answer was lost): the
/// cart goes on as a new one, of which the kitchen has had nothing.
pub(crate) fn forget_kitchen_key(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    store.kv_put(&key_for(ctx, K_KITCHEN_KEY), "")?;
    store.kv_put(&key_for(ctx, K_KITCHEN_PAPER), "{}")?;
    store.kv_put(&key_for(ctx, K_KITCHEN_NOTED), "{}")?;
    store.kv_put(&key_for(ctx, K_KITCHEN_BUILT), "")?;
    store.kv_put(&key_for(ctx, K_KITCHEN_SENT), "{}")
}

fn kitchen_map(store: &Store, ctx: Ctx<'_>, of: &str) -> CoreResult<HashMap<String, i64>> {
    Ok(store
        .kv_get(&key_for(ctx, of))?
        .and_then(|v| serde_json::from_str(&v).ok())
        .unwrap_or_default())
}

/// The kitchen's notes as they stand: line key → text, the whole cart's under "".
type Notes = HashMap<String, String>;

fn notes_now(store: &Store, ctx: Ctx<'_>) -> CoreResult<Notes> {
    let mut notes = kitchen_notes_map(store, ctx)?;
    if let Some(n) = kitchen_note(store, ctx)? {
        notes.insert(String::new(), n);
    }
    Ok(notes)
}

/// The notes the kitchen has, by what brought them ([`K_KITCHEN_SENT`],
/// [`K_KITCHEN_PAPER`]).
fn notes_had(store: &Store, ctx: Ctx<'_>) -> CoreResult<HashMap<String, Notes>> {
    Ok(store
        .kv_get(&key_for(ctx, K_KITCHEN_NOTED))?
        .and_then(|v| serde_json::from_str(&v).ok())
        .unwrap_or_default())
}

/// The cart a whole-cart chit is made from: what is on paper once it prints,
/// whatever is typed while the printer works.
#[derive(Serialize, Deserialize)]
struct Built {
    id: String,
    qty: HashMap<String, i64>,
    notes: Notes,
    /// The table the chit names.
    #[serde(default)]
    table: Option<String>,
}

fn as_it_stands(store: &Store, ctx: Ctx<'_>) -> CoreResult<Built> {
    let lines = lines(store, ctx)?;
    Ok(Built {
        id: String::new(),
        qty: lines.into_iter().map(|l| (l.key, l.qty)).collect(),
        notes: notes_now(store, ctx)?,
        table: None,
    })
}

/// A whole-cart chit is about to be made; `table`: the one it names.
pub(crate) fn chit_built(store: &Store, ctx: Ctx<'_>, table: Option<&str>) -> CoreResult<()> {
    let mut built = as_it_stands(store, ctx)?;
    built.id = uuid::Uuid::new_v4().to_string();
    built.table = table.map(str::to_string);
    store.kv_put(&key_for(ctx, K_KITCHEN_PRINTING), &built.id)?;
    store.kv_put(
        &key_for(ctx, K_KITCHEN_BUILT),
        &serde_json::to_string(&built)?,
    )
}

/// The cart reached the kitchen screen: every line, its quantity and its notes.
pub(crate) fn mark_kitchen_sent(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    let now = as_it_stands(store, ctx)?;
    kitchen_has(store, ctx, &now, &[K_KITCHEN_SENT])?;
    let mut noted = notes_had(store, ctx)?;
    let first = noted.entry(SCREEN.to_string()).or_default();
    for key in std::iter::once("").chain(now.qty.keys().map(String::as_str)) {
        let note = now.notes.get(key).cloned().unwrap_or_default();
        let was = first.entry(key.to_string()).or_insert_with(|| note.clone());
        if *was != note {
            *was = CHANGED.to_string();
        }
    }
    store.kv_put(
        &key_for(ctx, K_KITCHEN_NOTED),
        &serde_json::to_string(&noted)?,
    )
}

/// The cart's lines and its kitchen note as the kitchen's SCREENS read them: a
/// note that is another one than the dish came with says so, until the order is
/// over (the sale's words replace the ones sent ahead).
pub(crate) fn noted_for_screen(
    store: &Store,
    ctx: Ctx<'_>,
    loc: &str,
) -> CoreResult<(Vec<CartLineView>, Option<String>)> {
    let first = notes_had(store, ctx)?.remove(SCREEN).unwrap_or_default();
    let said = |key: &str, now: Option<String>| match first.get(key) {
        Some(was) if was.as_str() != now.as_deref().unwrap_or("") => Some(note_changed(loc, now)),
        _ => now,
    };
    let mut lines = lines(store, ctx)?;
    for l in &mut lines {
        l.kitchen_note = said(&l.key, l.kitchen_note.take());
    }
    Ok((lines, said("", kitchen_note(store, ctx)?)))
}

/// A note that is no longer the one the kitchen had, in words.
fn note_changed(loc: &str, now: Option<String>) -> String {
    match now {
        Some(n) => crate::i18n::tr(loc, "kitchen.note_changed").replace("{note}", &n),
        None => crate::i18n::tr(loc, "kitchen.note_removed"),
    }
}

/// The last whole-cart chit made here printed: its order has it on paper, at
/// this table or another; a parked one finds out when it is brought back. Its
/// id: an order sold or put on a bill meanwhile has papers that wait for it.
pub(crate) fn mark_kitchen_paper(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<String>> {
    let id = store.kv_get(&key_for(ctx, K_KITCHEN_PRINTING))?;
    let Some(id) = id.filter(|id| !id.is_empty()) else {
        return Ok(None);
    };
    let mut printed = chits_printed(store)?;
    if !printed.contains(&id) {
        printed.push(id.clone());
        printed.drain(..printed.len().saturating_sub(100));
        store.kv_put(K_KITCHEN_PRINTED, &serde_json::to_string(&printed)?)?;
    }
    for ctx in contexts(store)? {
        settle_chit(store, ctx.as_deref())?;
    }
    Ok(Some(id))
}

/// Did the whole-cart chit `id` print?
pub(crate) fn chit_printed(store: &Store, id: &str) -> bool {
    chits_printed(store).is_ok_and(|all| all.iter().any(|p| p == id))
}

/// The table the kitchen's paper of this cart names.
pub(crate) fn table_on_paper(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<String>> {
    Ok(notes_had(store, ctx)?
        .remove(TABLE)
        .and_then(|mut t| t.remove("")))
}

/// The table the chit made of this cart names, the one nobody has heard of yet.
pub(crate) fn table_on_chit(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<String>> {
    let built = store.kv_get(&key_for(ctx, K_KITCHEN_BUILT))?;
    let built = built.and_then(|v| serde_json::from_str::<Built>(&v).ok());
    Ok(built.and_then(|b| b.table))
}

fn chits_printed(store: &Store) -> CoreResult<Vec<String>> {
    Ok(store
        .kv_get(K_KITCHEN_PRINTED)?
        .and_then(|v| serde_json::from_str(&v).ok())
        .unwrap_or_default())
}

/// If the chit made of this order printed, the kitchen has what was on it.
fn settle_chit(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    let key = key_for(ctx, K_KITCHEN_BUILT);
    let built = store.kv_get(&key)?;
    let Some(built) = built.and_then(|v| serde_json::from_str::<Built>(&v).ok()) else {
        return Ok(());
    };
    if !chits_printed(store)?.contains(&built.id) {
        return Ok(());
    }
    store.kv_put(&key, "")?;
    kitchen_has(store, ctx, &built, &[K_KITCHEN_SENT, K_KITCHEN_PAPER])?;
    let mut noted = notes_had(store, ctx)?;
    let named = built.table.map(|t| (String::new(), t));
    noted.insert(TABLE.to_string(), named.into_iter().collect());
    store.kv_put(
        &key_for(ctx, K_KITCHEN_NOTED),
        &serde_json::to_string(&noted)?,
    )
}

/// A line sent with more before was made with more: its amount only grows.
fn kitchen_has(store: &Store, ctx: Ctx<'_>, what: &Built, by: &[&str]) -> CoreResult<()> {
    let in_cart: Vec<String> = lines(store, ctx)?.into_iter().map(|l| l.key).collect();
    let mut noted = notes_had(store, ctx)?;
    for by in by {
        let mut had = kitchen_map(store, ctx, by)?;
        had.retain(|key, _| what.qty.contains_key(key) || in_cart.contains(key));
        for (key, qty) in &what.qty {
            let had = had.entry(key.clone()).or_default();
            *had = (*had).max(*qty);
        }
        store.kv_put(&key_for(ctx, by), &serde_json::to_string(&had)?)?;
        noted.insert((*by).to_string(), what.notes.clone());
    }
    store.kv_put(
        &key_for(ctx, K_KITCHEN_NOTED),
        &serde_json::to_string(&noted)?,
    )
}

/// What the kitchen has not had yet.
pub(crate) struct Left {
    /// Food to make: the lines it never had, and what was added to the others.
    pub new: Vec<CartLineView>,
    /// Lines it had with other notes. Their note says that they are not asked
    /// for again, and what changed.
    pub noted: Vec<CartLineView>,
}

impl Left {
    pub fn all(self) -> Vec<CartLineView> {
        self.new.into_iter().chain(self.noted).collect()
    }
}

/// What the last "Send to kitchen" did not send; the whole cart when it was
/// never sent. `again`: how paper says that it is a copy ("REPRINT 14:05").
pub(crate) fn unsent_to_kitchen(
    store: &Store,
    ctx: Ctx<'_>,
    loc: &str,
    again: &str,
) -> CoreResult<Left> {
    left(store, ctx, K_KITCHEN_SENT, loc, again, None)
}

/// The same once the chit that was made of this cart, and that nobody has heard
/// of yet, prints; with its id. `None`: there is no such chit.
pub(crate) fn unsent_after_chit(
    store: &Store,
    ctx: Ctx<'_>,
    loc: &str,
    again: &str,
) -> CoreResult<Option<(String, Left)>> {
    after_chit(store, ctx, K_KITCHEN_SENT, loc, again)
}

fn after_chit(
    store: &Store,
    ctx: Ctx<'_>,
    by: &str,
    loc: &str,
    again: &str,
) -> CoreResult<Option<(String, Left)>> {
    let built = store.kv_get(&key_for(ctx, K_KITCHEN_BUILT))?;
    let Some(chit) = built.and_then(|v| serde_json::from_str::<Built>(&v).ok()) else {
        return Ok(None);
    };
    let left = left(store, ctx, by, loc, again, Some(&chit))?;
    Ok(Some((chit.id, left)))
}

/// What the kitchen is owed of a cart about to be sold or put on a bill, by line
/// key: it outlives the cart.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub(crate) struct Owed {
    /// Food to make: how many.
    pub new: HashMap<String, i64>,
    /// Had with another note: how many, and what its note says now.
    pub noted: HashMap<String, (i64, String)>,
}

impl From<Left> for Owed {
    fn from(left: Left) -> Self {
        let noted = left.noted.into_iter();
        Self {
            new: left.new.into_iter().map(|l| (l.key, l.qty)).collect(),
            noted: noted
                .map(|l| (l.key, (l.qty, l.kitchen_note.unwrap_or_default())))
                .collect(),
        }
    }
}

/// [`Owed`] now, and once the chit still on its way (by its id) prints.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub(crate) struct KitchenOwed {
    pub now: Owed,
    pub after_chit: Option<(String, Owed)>,
}

/// `paper`: what no paper had; else what neither paper nor screen had.
pub(crate) fn kitchen_owed(
    store: &Store,
    ctx: Ctx<'_>,
    paper: bool,
    loc: &str,
    again: &str,
) -> CoreResult<KitchenOwed> {
    let by = if paper {
        K_KITCHEN_PAPER
    } else {
        K_KITCHEN_SENT
    };
    Ok(KitchenOwed {
        now: left(store, ctx, by, loc, again, None)?.into(),
        after_chit: after_chit(store, ctx, by, loc, again)?.map(|(id, left)| (id, left.into())),
    })
}

/// The same for the whole-cart chit: what no paper of this cart had yet.
pub(crate) fn not_on_paper(
    store: &Store,
    ctx: Ctx<'_>,
    loc: &str,
    again: &str,
) -> CoreResult<Left> {
    left(store, ctx, K_KITCHEN_PAPER, loc, again, None)
}

/// `chit`: taken as printed.
fn left(
    store: &Store,
    ctx: Ctx<'_>,
    by: &str,
    loc: &str,
    again: &str,
    chit: Option<&Built>,
) -> CoreResult<Left> {
    let mut had = kitchen_map(store, ctx, by)?;
    let mut before = notes_had(store, ctx)?.remove(by).unwrap_or_default();
    if let Some(chit) = chit {
        for (key, qty) in &chit.qty {
            let had = had.entry(key.clone()).or_default();
            *had = (*had).max(*qty);
        }
        before.clone_from(&chit.notes);
    }
    let now = notes_now(store, ctx)?;
    // How the note under `key` changed, in words.
    let changed = |key: &str| {
        (before.get(key) != now.get(key)).then(|| note_changed(loc, now.get(key).cloned()))
    };
    let whole = changed("");
    let mut left = Left {
        new: Vec::new(),
        noted: Vec::new(),
    };
    for l in lines(store, ctx)? {
        let there = had.get(&l.key).copied().unwrap_or(0).clamp(0, l.qty.max(0));
        if l.qty > there {
            let mut new = l.clone();
            new.qty -= there;
            left.new.push(new);
        }
        let own = changed(&l.key);
        if there == 0 || (own.is_none() && whole.is_none()) {
            continue;
        }
        let mut said = vec![again.to_string()];
        said.extend(whole.clone());
        // The dish's own, changed or as it was: both still count.
        said.extend(own.or_else(|| l.kitchen_note.clone()));
        let mut noted = l;
        noted.qty = there;
        noted.kitchen_note = Some(said.join(" · "));
        left.noted.push(noted);
    }
    Ok(left)
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
struct StoredAddon {
    addon_item_id: String,
    name: String,
    /// The CHARGED delta (swap families) or full price (additive), per unit.
    price_modifier_minor: i64,
    qty: i64,
    /// Set when this is a DOSE (`crate::dose`): the option was sold in an
    /// amount. It is ONE add-on line: `qty` is 1, `price_modifier_minor` the
    /// whole dose's charge and `name` says the amount ("Coffee 17.5 g"), as
    /// the server writes the sale. A dose of zero is kept too (free, and it
    /// deducts nothing): the order says so and the kitchen reads it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    dose: Option<StoredDose>,
}

/// The amount a dose add-on was sold in.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
struct StoredDose {
    /// The amount in the rule's ticks (`amount × 10^decimals`).
    ticks: i64,
    #[serde(default)]
    decimals: u8,
    /// Someone dialled it; `false` = the size's own amount, which follows a
    /// change of size.
    #[serde(default)]
    dialled: bool,
    /// The dose is optional: it is on the line only because someone asked,
    /// so even a zero ("Sugar: Sada") is printed on the receipt.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    optional: bool,
}

impl StoredAddon {
    /// The line key's word for this add-on: a dose keys by its amount.
    fn key(&self) -> String {
        match &self.dose {
            Some(d) => format!("{}:{}:d{}", self.addon_item_id, self.qty, d.ticks),
            None => format!("{}:{}", self.addon_item_id, self.qty),
        }
    }

    /// A dose of nothing nobody asked for (not an optional dose's "none"):
    /// on the line so the order and the kitchen say it, never a charged
    /// add-on, and not on the server's sale.
    fn is_unasked_zero_dose(&self) -> bool {
        self.dose.is_some_and(|d| d.ticks == 0 && !d.optional)
    }

    fn view(&self) -> CartAddonView {
        CartAddonView {
            addon_item_id: self.addon_item_id.clone(),
            name: self.name.clone(),
            qty: self.qty,
            price_modifier_minor: self.price_modifier_minor,
            dose: self.dose.map(|d| CartDoseView {
                ticks: d.ticks,
                decimals: d.decimals,
                dialled: d.dialled,
                optional: d.optional,
            }),
        }
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
struct StoredOptional {
    optional_field_id: String,
    name: String,
    price_minor: i64,
}

/// The persisted cart line. New modifier fields default in (forward-compatible).
/// Opaque to callers — only `resolve_line`/`add_resolved` construct/consume it.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub(crate) struct StoredLine {
    item_id: String,
    name: String,
    /// Size-resolved absolute unit price (before addons/optionals).
    unit_price_minor: i64,
    qty: i64,
    #[serde(default)]
    size_label: Option<String>,
    #[serde(default)]
    addons: Vec<StoredAddon>,
    #[serde(default)]
    optionals: Vec<StoredOptional>,
    #[serde(default)]
    notes: Option<String>,
    /// The line is a STAFF DRINK (see [`StoredStaffMark`]). Rides the stored
    /// line, so it survives a restart with the cart.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    staff_drink: Option<StoredStaffMark>,
    /// A COMBO line (COMBOS_CONTRACT §6): `item_id`/`name` are the combo's,
    /// `unit_price_minor` is its price P, `qty` the combo units, and the picks
    /// carry the money as charged (the shares of P, the surcharges, the
    /// add-ons at their normal prices). A combo line has no add-ons of its own.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    combo: Option<StoredCombo>,
    /// What applied deals take off this WHOLE line (`deals.rs`); 0 = none.
    /// Kept beside the line so the view and the bill stay pure functions of
    /// the stored lines; `deals::settle` rewrites it whenever the cart moves.
    #[serde(default, skip_serializing_if = "is_zero")]
    deal_cut: i64,
    /// The name of the deal that took `deal_cut` (the last applied).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    deal_name: Option<String>,
    /// This line's OWN dine-in (true) or takeaway (false), when the teller
    /// said so for the line; `None` goes the cart's way. Part of the line's
    /// key, so the same drink can sit in the cart once each way.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    dine_in: Option<bool>,
}

fn is_zero(v: &i64) -> bool {
    *v == 0
}

/// A combo line's picks, in the order the combo prices them (slot order).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub(crate) struct StoredCombo {
    pub picks: Vec<StoredPick>,
}

/// One pick of a combo line: a part line on the order (`combo_part`).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub(crate) struct StoredPick {
    pub slot_id: String,
    #[serde(default)]
    pub slot_name: String,
    pub item_id: String,
    pub name: String,
    /// The size as charged (the pick's, else the size the combo includes).
    #[serde(default)]
    pub size_label: Option<String>,
    /// Units per combo unit.
    pub qty: i64,
    /// The item's NORMAL price at that size (`unit_price` on the part line).
    pub unit_price_minor: i64,
    /// This part's share of ONE combo price.
    pub share_minor: i64,
    /// Per pick unit: the choice's surcharge plus a bigger size's.
    pub surcharge_minor: i64,
    #[serde(default)]
    addons: Vec<StoredAddon>,
    #[serde(default)]
    optionals: Vec<StoredOptional>,
    #[serde(default)]
    pub notes: Option<String>,
}

impl StoredPick {
    /// Per pick unit: its add-ons and optional fields.
    fn extras(&self) -> i64 {
        addon_optional_extras(&self.addons, &self.optionals)
    }

    /// The part's own money for `n` combo units: its share, its surcharges
    /// and its add-ons.
    fn total(&self, n: i64) -> i64 {
        Minor::new(self.share_minor)
            .saturating_add(
                Minor::new(self.surcharge_minor)
                    .saturating_add(Minor::new(self.extras()))
                    .saturating_times(self.qty),
            )
            .saturating_times(n)
            .get()
    }

    /// The pick as the host re-submits it (an edit, a make-it-a-meal draft).
    pub(crate) fn input(&self) -> crate::combos::ComboPickInput {
        let (addons, doses) = resubmit(&addon_views(&self.addons));
        crate::combos::ComboPickInput {
            slot_id: self.slot_id.clone(),
            item_id: self.item_id.clone(),
            size_label: self.size_label.clone(),
            qty: self.qty,
            addons,
            doses,
            optional_field_ids: self
                .optionals
                .iter()
                .map(|o| o.optional_field_id.clone())
                .collect(),
            notes: self.notes.clone(),
        }
    }
}

/// A cart line put on the branch's staff pool: the mark the teller saved on the
/// sheet. Nothing is spent yet — the pool entry is written when the order is
/// charged, with the order, so an abandoned cart never burns the allowance.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub(crate) struct StoredStaffMark {
    /// Client-minted: the `staff_drinks` row's id AND the idempotency key.
    pub id: String,
    /// REQUIRED. Who it is for, in the teller's words.
    pub note: String,
    /// The manager approval that unlocked the act, when one was needed.
    #[serde(default)]
    pub approval: Option<crate::approvals::ApprovalView>,
    /// How many the line held when the manager approved it: the approval covers
    /// no more. `None` without an approval, and on a mark from an older build.
    #[serde(default)]
    pub approved_qty: Option<i64>,
    /// What the comp rule gives ONE unit for free, as last computed from the
    /// catalogue (`MadarCore::refresh_staff_marks`). The line's comp is this
    /// times its quantity.
    #[serde(default)]
    pub free_per_unit_minor: i64,
}

/// A host-supplied addon choice (id + how many). The CORE resolves its price.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AddonSelection {
    pub addon_item_id: String,
    pub qty: i64,
}

/// An addon offered for an item, with its CHARGED price already resolved (swap
/// delta / full) — so the customization sheet just displays it, no pricing rules
/// in the UI. Grouped by `addon_type` by the host (per slot / global card).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ItemAddonView {
    pub addon_item_id: String,
    pub name: String,
    pub addon_type: String,
    pub charged_price_minor: i64,
}

#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CartAddonView {
    pub addon_item_id: String,
    pub name: String,
    pub qty: i64,
    pub price_modifier_minor: i64,
    /// Set when the add-on is a DOSE (`crate::dose`): `name` already says the
    /// amount ("Coffee 17.5 g"), `qty` is 1 and `price_modifier_minor` is the
    /// whole dose's charge. `None` for every ordinary add-on.
    pub dose: Option<CartDoseView>,
}

/// The amount a dose add-on was sold in.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CartDoseView {
    /// The amount in the rule's ticks (`amount × 10^decimals`): the wheel's
    /// stop. Zero = made without.
    pub ticks: i64,
    pub decimals: u8,
    /// Someone dialled it. `false` = the size's own amount: reopening the
    /// line and changing its size moves the dose with it.
    pub dialled: bool,
    /// An optional dose (on the line only because someone asked for it).
    pub optional: bool,
}

impl CartAddonView {
    /// A dose of nothing: said to the server and the kitchen, never listed
    /// as a charged add-on.
    pub fn is_zero_dose(&self) -> bool {
        self.dose.is_some_and(|d| d.ticks == 0)
    }

    /// Left off the receipt: a dose of nothing nobody asked for. An optional
    /// dose of zero was asked for ("Sugar: Sada (0 tsp)") and is printed.
    pub fn is_unasked_zero_dose(&self) -> bool {
        self.dose.is_some_and(|d| d.ticks == 0 && !d.optional)
    }
}

#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CartOptionalView {
    pub optional_field_id: String,
    pub name: String,
    pub price_minor: i64,
}

/// One part of a combo line, as the host renders it indented under the
/// combo's name (and re-submits it when the combo is edited).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct CartPartView {
    pub slot_id: String,
    pub slot_name: String,
    pub item_id: String,
    pub item_name: String,
    /// `None` for an item with no real size (`one_size`).
    pub size_label: Option<String>,
    /// Units per combo unit.
    pub qty: i64,
    /// The item's normal price at its size.
    pub unit_price_minor: i64,
    /// Its share of ONE combo price.
    pub share_minor: i64,
    /// Per pick unit: what the choice and a bigger size add (0 = included).
    pub surcharge_minor: i64,
    pub addons: Vec<CartAddonView>,
    pub optionals: Vec<CartOptionalView>,
    pub notes: Option<String>,
}

/// A cart line as the host renders it (with the derived line total).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CartLineView {
    /// Stable line key (the selection signature) — use for set_qty/remove/edit.
    pub key: String,
    pub item_id: String,
    pub name: String,
    pub size_label: Option<String>,
    pub addons: Vec<CartAddonView>,
    pub optionals: Vec<CartOptionalView>,
    pub notes: Option<String>,
    pub unit_price_minor: i64,
    pub qty: i64,
    pub line_total_minor: i64,
    /// A KITCHEN-ONLY note for this line — never sent with the order, never
    /// on the customer receipt. Joined in from [`K_KITCHEN_NOTES`] at read
    /// time, so `view()` itself stays a pure function of the stored lines.
    /// The order's until it is over: printing it clears nothing.
    pub kitchen_note: Option<String>,
    /// Set when the line is a STAFF DRINK: the mark and what the comp rule
    /// leaves to pay. `line_total_minor` stays the NORMAL price — the host
    /// strikes it through and shows `charged_minor` beside it.
    pub staff_drink: Option<CartStaffDrinkView>,
    /// `"item"` or `"combo"`. A combo's `unit_price_minor` is its price P,
    /// `line_total_minor` the whole line with every surcharge and add-on,
    /// and its picks are `parts` (its own `addons`/`optionals` stay empty).
    pub kind: String,
    pub parts: Vec<CartPartView>,
    /// What an applied deal takes off this line (0 = none). Like a staff
    /// drink, `line_total_minor` stays the NORMAL price; the host shows the
    /// cut under it and the totals are already net of it.
    pub deal_cut_minor: i64,
    pub deal_name: Option<String>,
    /// The line's OWN dine-in (true) / takeaway (false); `None` goes the
    /// cart's way.
    pub dine_in: Option<bool>,
}

/// A cart line's staff-drink mark, as the host renders it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CartStaffDrinkView {
    /// The client-minted staff drink id the order line will carry.
    pub id: String,
    pub note: String,
    /// What the pool gives for free on the WHOLE line.
    pub comp_minor: i64,
    /// What the line still pays (a bigger size, extras, pricier picks). 0 = free.
    pub charged_minor: i64,
}

/// The priced cart summary the host shows in the cart panel + action-bar badge.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CartTotals {
    /// Sum of quantities — the badge count on the cart button.
    pub item_count: i64,
    pub subtotal_minor: i64,
    pub discount_minor: i64,
    pub tax_minor: i64,
    /// Added to the bill; `0` when the branch has no service charge. Rendered
    /// as its own line, because a customer is entitled to see a charge they
    /// did not choose stated separately from the tax.
    pub service_charge_minor: i64,
    pub total_minor: i64,
}

// ── persistence ──────────────────────────────────────────────────────────────

// ── cart contexts ────────────────────────────────────────────────────────────
//
// There is not one cart, there is one cart PER CONTEXT: the counter's takeaway
// cart, and one for every table. There is NO active context: every cart
// operation (lines, discount, note, meta, undo stash, park, fire, checkout)
// names the context it acts on (`None` = takeaway, `Some(table_id)`). The
// host's screens own which cart they show, so the Sell tab can never inherit a
// table from a previous launch or a previous user. The takeaway context keeps
// the legacy keys, so a cart persisted before contexts existed is still the
// counter's after upgrade.

/// A cart context: `None` is the counter's takeaway cart, `Some(id)` a table's.
pub type Ctx<'a> = Option<&'a str>;

/// kv key — the retired GLOBAL active context. Ignored; deleted once on load.
pub(crate) const K_LEGACY_CONTEXT: &str = "cart:context";
/// kv key — JSON array of table ids that have (or had) a cart of their own,
/// so a sign-out / shift close can empty every one of them.
const K_CONTEXT_TABLES: &str = "cart:context_tables";
/// kv key — the context's cart meta (JSON `CartMeta`).
const K_META: &str = "cart:meta";
/// kv: which order a context's cart holds (`CartMeta::order_epoch`).
const K_EPOCH: &str = "cart:epoch";

/// The order count of a context's cart (0 before its first order ended).
fn epoch(store: &Store, ctx: Ctx<'_>) -> CoreResult<i64> {
    Ok(store
        .kv_get(&key_for(ctx, K_EPOCH))?
        .and_then(|v| v.trim().parse::<i64>().ok())
        .unwrap_or(0))
}

/// The cart now holds a different order (it was spent, or a held order was
/// put in it).
fn bump_epoch(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    let next = epoch(store, ctx)? + 1;
    store.kv_put(&key_for(ctx, K_EPOCH), &next.to_string())
}
/// kv key — who started the context's cart, when it is not the signed-in
/// person's own (JSON `CartOwner`; see `queue.rs`). Kept apart from
/// [`CartMeta`] because the host replaces the meta wholesale.
const K_OWNER: &str = "cart:owner";

/// Who a cart in hand belongs to, and the manager's approval that let someone
/// else resume it. Core-only: never crosses the bridge.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub(crate) struct CartOwner {
    pub user_id: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub approval: Option<crate::approvals::ApprovalView>,
}

/// The context's recorded owner, if one was recorded.
pub(crate) fn owner(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<CartOwner>> {
    Ok(store
        .kv_get(&key_for(ctx, K_OWNER))?
        .and_then(|j| serde_json::from_str::<CartOwner>(&j).ok())
        .filter(|o| !o.user_id.is_empty()))
}

/// Record (or, with `None`, forget) the context's owner.
pub(crate) fn set_owner(store: &Store, ctx: Ctx<'_>, owner: Option<&CartOwner>) -> CoreResult<()> {
    track(store, ctx)?;
    match owner {
        Some(o) => store.kv_put(&key_for(ctx, K_OWNER), &serde_json::to_string(o)?),
        None => store.kv_put(&key_for(ctx, K_OWNER), ""),
    }
}

/// kv key — the caller this cart is a phone order for (JSON `PhoneDraft`; see
/// `phone_order.rs`). Apart from [`CartMeta`] for the reason [`K_OWNER`] is.
const K_PHONE: &str = "cart:phone";

/// The caller the context's cart is for, if it is a phone order.
pub(crate) fn phone(
    store: &Store,
    ctx: Ctx<'_>,
) -> CoreResult<Option<crate::phone_order::PhoneDraft>> {
    Ok(store
        .kv_get(&key_for(ctx, K_PHONE))?
        .and_then(|j| serde_json::from_str(&j).ok()))
}

/// Keep (or, with `None`, forget) the caller.
pub(crate) fn set_phone(
    store: &Store,
    ctx: Ctx<'_>,
    draft: Option<&crate::phone_order::PhoneDraft>,
) -> CoreResult<()> {
    track(store, ctx)?;
    match draft {
        Some(d) => store.kv_put(&key_for(ctx, K_PHONE), &serde_json::to_string(d)?),
        None => store.kv_put(&key_for(ctx, K_PHONE), ""),
    }
}

/// The identity a context's cart carries while it is being built: what it is
/// called, which parked order it came from, and the table/booking it belongs
/// to. Persisted per context so it survives a restart with its lines.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CartMeta {
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub draft_id: Option<String>,
    #[serde(default)]
    pub booking_id: Option<String>,
    #[serde(default)]
    pub table_label: Option<String>,
    #[serde(default)]
    pub guest_name: Option<String>,
    #[serde(default)]
    pub started_at: Option<String>,
    #[serde(default)]
    pub covers: Option<i32>,
    /// The customer picked for this order before it is rung or fired. The
    /// name stays the free-text snapshot: typing one never makes a customer.
    #[serde(default)]
    pub customer_id: Option<String>,
    /// The name the order took from that customer when they were put on it
    /// (`set_customer`). Taking them off clears the order's name only while
    /// it is still this one: a name typed since stays.
    #[serde(default)]
    pub customer_name: Option<String>,
    /// The order's own Dine in (true) / Pickup (false); `None` goes the
    /// cart's default way (dine in at a table, pickup at the counter).
    #[serde(default)]
    pub dine_in: Option<bool>,
    /// Which order this context's cart holds: a count bumped whenever the cart
    /// is spent (charged, parked, fired or emptied) or a held order is put in
    /// it. Read, never stored with the meta (`cart:epoch`), and ignored on a
    /// write. An Undo raised for one order checks it, so it never acts on the
    /// next order in the same cart (review A.1, S2).
    #[serde(default, skip_serializing)]
    pub order_epoch: Option<i64>,
}

#[cfg(test)]
impl CartMeta {
    /// The meta as stored, without the order count read beside it.
    pub(crate) fn without_epoch(mut self) -> Self {
        self.order_epoch = None;
        self
    }
}

/// [`CartMeta`] with the customer set — or, with no `customer_id`, taken off.
///
/// Putting someone on the order names it after them (the snapshot the bill
/// and the kitchen carry). Taking them off leaves NOTHING of them behind: the
/// id goes, and so does the order's name when it is still the one their pick
/// gave it (`fallback_name` is the till's own row for them, for an order
/// named before `customer_name` was kept). A name typed since is the
/// teller's and stays.
pub(crate) fn with_customer(
    mut meta: CartMeta,
    customer_id: Option<String>,
    customer_name: Option<String>,
    fallback_name: Option<String>,
) -> CartMeta {
    let id = customer_id
        .map(|c| c.trim().to_string())
        .filter(|c| !c.is_empty());
    match id {
        Some(id) => {
            let name = customer_name
                .map(|n| n.trim().to_string())
                .filter(|n| !n.is_empty());
            if let Some(n) = &name {
                meta.name = n.clone();
            }
            meta.customer_id = Some(id);
            meta.customer_name = name;
        }
        None => {
            let theirs = meta
                .customer_name
                .take()
                .or(fallback_name)
                .map(|n| n.trim().to_string());
            if meta.customer_id.take().is_some()
                && theirs.is_some_and(|n| !n.is_empty() && n == meta.name.trim())
            {
                meta.name = String::new();
            }
        }
    }
    meta
}

/// Drop the retired global-context key (idempotent; called on core open).
pub(crate) fn forget_legacy_context(store: &Store) -> CoreResult<()> {
    if store.kv_get(K_LEGACY_CONTEXT)?.is_some() {
        store.kv_delete(K_LEGACY_CONTEXT)?;
    }
    Ok(())
}

fn norm(ctx: Ctx<'_>) -> Ctx<'_> {
    ctx.filter(|s| !s.is_empty())
}

pub(crate) fn key_for(table: Ctx<'_>, base: &str) -> String {
    match norm(table) {
        None => base.to_string(),
        Some(id) => format!("{base}@table:{id}"),
    }
}

fn ctx_key(ctx: Ctx<'_>, base: &str) -> CoreResult<String> {
    Ok(key_for(ctx, base))
}

fn context_tables(store: &Store) -> CoreResult<Vec<String>> {
    Ok(match store.kv_get(K_CONTEXT_TABLES)? {
        Some(j) => serde_json::from_str(&j).unwrap_or_default(),
        None => Vec::new(),
    })
}

/// Remember a table context so `clear_all` can find its cart later.
fn track(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    if let Some(id) = norm(ctx) {
        let mut known = context_tables(store)?;
        if !known.iter().any(|k| k == id) {
            known.push(id.to_string());
            store.kv_put(K_CONTEXT_TABLES, &serde_json::to_string(&known)?)?;
        }
    }
    Ok(())
}

/// The context's cart meta (default when none was set).
pub(crate) fn meta(store: &Store, ctx: Ctx<'_>) -> CoreResult<CartMeta> {
    let mut m: CartMeta = match store.kv_get(&key_for(ctx, K_META))? {
        Some(j) => serde_json::from_str(&j).unwrap_or_default(),
        None => CartMeta::default(),
    };
    m.order_epoch = Some(epoch(store, ctx)?);
    Ok(m)
}

/// Replace the context's cart meta.
pub(crate) fn set_meta(store: &Store, ctx: Ctx<'_>, meta: &CartMeta) -> CoreResult<()> {
    track(store, ctx)?;
    store.kv_put(&key_for(ctx, K_META), &serde_json::to_string(meta)?)
}

/// Every table context that currently holds lines.
pub(crate) fn table_contexts_with_lines(store: &Store) -> CoreResult<Vec<String>> {
    let mut out = Vec::new();
    for t in context_tables(store)? {
        if !load(store, Some(&t))?.is_empty() {
            out.push(t);
        }
    }
    Ok(out)
}

/// Every context the till knows of: the counter (`None`) and each table.
pub(crate) fn contexts(store: &Store) -> CoreResult<Vec<Option<String>>> {
    Ok(std::iter::once(None)
        .chain(context_tables(store)?.into_iter().map(Some))
        .collect())
}

/// The held order a context's cart was resumed from, if any.
pub(crate) fn draft_in_hand(store: &Store, ctx: Ctx<'_>) -> Option<String> {
    meta(store, ctx).ok()?.draft_id.filter(|d| !d.is_empty())
}

/// Every held order a cart is holding right now: resumed into a context whose
/// cart still has lines. An EMPTY cart holds nothing, whatever its meta still
/// names — counting it kept a claim whose cart was gone alive for ever (hidden
/// from the strip, counted by every till close).
pub(crate) fn drafts_in_hand(store: &Store) -> CoreResult<Vec<String>> {
    Ok(contexts(store)?
        .iter()
        .filter(|c| {
            lines(store, c.as_deref())
                .map(|l| !l.is_empty())
                .unwrap_or(false)
        })
        .filter_map(|c| draft_in_hand(store, c.as_deref()))
        .collect())
}

/// Forget the swipe-delete stash (see `restore_last_removed`).
pub(crate) fn forget_last_removed(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    store.kv_put(&ctx_key(ctx, K_LAST_REMOVED)?, "[]")
}

/// Every key an order in the making lives under, and what an empty cart has
/// there. The order count (`cart:epoch`) is the context's own and not listed.
const ORDER_KEYS: [(&str, &str); 17] = [
    (K_CART, "[]"),
    (K_DISCOUNT, ""),
    (K_DISCOUNT_MANUAL, ""),
    (K_DISCOUNT_APPROVAL, ""),
    (K_NOTE, ""),
    (K_LAST_REMOVED, "[]"),
    (K_META, "{}"),
    (K_KITCHEN_NOTES, "{}"),
    (K_KITCHEN_KEY, ""),
    (K_KITCHEN_SENT, "{}"),
    (K_KITCHEN_PAPER, "{}"),
    (K_KITCHEN_NOTED, "{}"),
    (K_KITCHEN_BUILT, ""),
    (K_KITCHEN_NOTE, ""),
    (K_OWNER, ""),
    (K_PHONE, ""),
    (crate::deals::K_APPS, "[]"),
];

/// Empty EVERY context's cart and meta (sign-out, shift close).
pub(crate) fn clear_all(store: &Store) -> CoreResult<()> {
    let tables = context_tables(store)?;
    for t in std::iter::once(None).chain(tables.iter().map(|t| Some(t.as_str()))) {
        bump_epoch(store, t)?;
        for (key, empty) in ORDER_KEYS {
            store.kv_put(&key_for(t, key), empty)?;
        }
    }
    store.kv_put(K_CONTEXT_TABLES, "[]")?;
    forget_legacy_context(store)
}

/// Two tables' parties changed places: what was rung up for each and not sent
/// yet goes with them. Both carts now hold another order, so an Undo raised
/// before the move acts on neither.
pub(crate) fn swap_tables(store: &Store, table_a: &str, table_b: &str) -> CoreResult<()> {
    let (a, b) = (Some(table_a), Some(table_b));
    for (key, empty) in ORDER_KEYS {
        let (ka, kb) = (key_for(a, key), key_for(b, key));
        let (va, vb) = (store.kv_get(&ka)?, store.kv_get(&kb)?);
        store.kv_put(&ka, vb.as_deref().unwrap_or(empty))?;
        store.kv_put(&kb, va.as_deref().unwrap_or(empty))?;
    }
    for t in [a, b] {
        bump_epoch(store, t)?;
        let mut m = meta(store, t)?;
        if m.table_label.is_some() {
            m.table_label = crate::held::table_label(store, t);
        }
        set_meta(store, t, &m)?;
    }
    Ok(())
}

/// Forget the meta and owner of every context holding no lines (after a
/// teller switch parked the rest); a context still holding lines is kept.
pub(crate) fn clear_empty(store: &Store) -> CoreResult<()> {
    let tables = context_tables(store)?;
    for t in std::iter::once(None).chain(tables.iter().map(|t| Some(t.as_str()))) {
        if load(store, t)?.is_empty() {
            clear(store, t)?;
        }
    }
    forget_legacy_context(store)
}

fn load(store: &Store, ctx: Ctx<'_>) -> CoreResult<Vec<StoredLine>> {
    match store.kv_get(&ctx_key(ctx, K_CART)?)? {
        Some(json) => Ok(serde_json::from_str(&json).unwrap_or_default()),
        None => Ok(Vec::new()),
    }
}

fn save(store: &Store, ctx: Ctx<'_>, lines: &[StoredLine]) -> CoreResult<()> {
    track(store, ctx)?;
    let key = ctx_key(ctx, K_CART)?;
    // A cart with lines emptied (charged, fired, parked, voided down to
    // nothing): the next lines are another order.
    if lines.is_empty()
        && store
            .kv_get(&key)?
            .is_some_and(|v| !matches!(v.trim(), "" | "[]"))
    {
        bump_epoch(store, ctx)?;
        forget_order(store, ctx)?;
    }
    store.kv_put(&key, &serde_json::to_string(lines)?)
}

/// Forget what was said about the ORDER, not its lines: its discount and the
/// approval behind it, its note, the cook's notes, and what the kitchen has of
/// it. None of it is the next order's; the kitchen key even names the sale.
fn forget_order(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    clear_discount(store, ctx)?;
    set_note(store, ctx, None)?;
    clear_all_kitchen_notes(store, ctx)?;
    forget_kitchen_key(store, ctx)
}

// ── pricing helpers (the line-money rules, mirrored from cart.dart) ───────────

// The line-money rules are madar-shared's (`madar_money::line`), the server's
// arithmetic: this module only states a stored line in that vocabulary.

fn addons_of(addons: &[StoredAddon]) -> Vec<madar_money::line::Addon> {
    addons
        .iter()
        .map(|a| madar_money::line::Addon {
            price_modifier: Minor::new(a.price_modifier_minor),
            quantity: a.qty,
        })
        .collect()
}

fn optionals_of(optionals: &[StoredOptional]) -> Vec<Minor> {
    optionals
        .iter()
        .map(|o| Minor::new(o.price_minor))
        .collect()
}

/// A sum of whole-piastre figures, saturating (the cart's own totals).
pub(crate) fn sum_minor(figures: impl Iterator<Item = i64>) -> i64 {
    Minor::saturating_sum(figures.map(Minor::new)).get()
}

fn addon_optional_extras(addons: &[StoredAddon], optionals: &[StoredOptional]) -> i64 {
    madar_money::line::extras_per_unit(&addons_of(addons), &optionals_of(optionals)).get()
}

fn line_extras(l: &StoredLine) -> i64 {
    addon_optional_extras(&l.addons, &l.optionals)
}

fn line_total(l: &StoredLine) -> i64 {
    // A combo: its parts' money (C6/C10), n × (P + surcharges + add-ons).
    if let Some(c) = &l.combo {
        return sum_minor(c.picks.iter().map(|p| p.total(l.qty)));
    }
    madar_money::line::line_total(&madar_money::line::LineShape {
        quantity: l.qty,
        unit_price: Minor::new(l.unit_price_minor),
        addons: addons_of(&l.addons),
        optionals: optionals_of(&l.optionals),
    })
    .get()
}

/// What the staff pool takes off the WHOLE line: the per-unit comp times the
/// quantity, never more than the line rings at.
fn staff_comp(l: &StoredLine) -> i64 {
    match &l.staff_drink {
        Some(m) => Minor::new(m.free_per_unit_minor)
            .max(Minor::ZERO)
            .saturating_times(l.qty.max(0))
            .clamp(Minor::ZERO, Minor::new(line_total(l)).max(Minor::ZERO))
            .get(),
        _ => 0,
    }
}

/// The line key: a deterministic signature over the full selection. Option-less
/// lines key by `item_id` so the basic add/qty/remove path stays stable.
fn signature(l: &StoredLine) -> String {
    let config = config_signature(l);
    match l.dine_in {
        Some(true) => format!("{config}#in"),
        Some(false) => format!("{config}#out"),
        None => config,
    }
}

/// The line's key before its own dine-in / takeaway: what was picked.
fn config_signature(l: &StoredLine) -> String {
    // A staff drink is its own line: it never merges with a paid twin, and two
    // marks are two drinks. The mark's id keeps the key stable across edits.
    match &l.staff_drink {
        Some(m) => format!("{}|staff:{}", base_signature(l), m.id),
        None => base_signature(l),
    }
}

fn base_signature(l: &StoredLine) -> String {
    // A combo keys by its picks (`combo:<id>|<picks>`), so two identical
    // combos merge their quantity and two different ones never do.
    if let Some(c) = &l.combo {
        let picks: Vec<String> = c
            .picks
            .iter()
            .map(|p| {
                let mut addons: Vec<String> = p.addons.iter().map(StoredAddon::key).collect();
                addons.sort();
                let mut opts: Vec<String> = p
                    .optionals
                    .iter()
                    .map(|o| o.optional_field_id.clone())
                    .collect();
                opts.sort();
                format!(
                    "{}:{}:{}:{}:{}:{}:{}",
                    p.slot_id,
                    p.item_id,
                    p.size_label.as_deref().unwrap_or(""),
                    p.qty,
                    addons.join(","),
                    opts.join(","),
                    p.notes.as_deref().unwrap_or(""),
                )
            })
            .collect();
        return format!(
            "combo:{}|{}|{}",
            l.item_id,
            picks.join(";"),
            l.notes.as_deref().unwrap_or("")
        );
    }
    if l.size_label.is_none() && l.addons.is_empty() && l.optionals.is_empty() && l.notes.is_none()
    {
        return l.item_id.clone();
    }
    let mut addons: Vec<String> = l.addons.iter().map(StoredAddon::key).collect();
    addons.sort();
    let mut opts: Vec<String> = l
        .optionals
        .iter()
        .map(|o| o.optional_field_id.clone())
        .collect();
    opts.sort();
    format!(
        "{}|{}|{}|{}|{}",
        l.item_id,
        l.size_label.as_deref().unwrap_or(""),
        addons.join(","),
        opts.join(","),
        l.notes.as_deref().unwrap_or(""),
    )
}

fn view(lines: &[StoredLine]) -> Vec<CartLineView> {
    lines
        .iter()
        .map(|l| CartLineView {
            key: signature(l),
            item_id: l.item_id.clone(),
            name: l.name.clone(),
            size_label: l.size_label.clone(),
            addons: addon_views(&l.addons),
            optionals: l
                .optionals
                .iter()
                .map(|o| CartOptionalView {
                    optional_field_id: o.optional_field_id.clone(),
                    name: o.name.clone(),
                    price_minor: o.price_minor,
                })
                .collect(),
            notes: l.notes.clone(),
            unit_price_minor: l.unit_price_minor,
            qty: l.qty,
            line_total_minor: line_total(l),
            kitchen_note: None,
            staff_drink: l.staff_drink.as_ref().map(|m| CartStaffDrinkView {
                id: m.id.clone(),
                note: m.note.clone(),
                comp_minor: staff_comp(l),
                charged_minor: Minor::new(line_total(l))
                    .saturating_sub(Minor::new(staff_comp(l)))
                    .get(),
            }),
            kind: if l.combo.is_some() {
                menu::KIND_COMBO.to_string()
            } else {
                menu::KIND_ITEM.to_string()
            },
            parts: l.combo.as_ref().map(parts_view).unwrap_or_default(),
            deal_cut_minor: deal_cut(l),
            deal_name: l.deal_name.clone().filter(|_| deal_cut(l) > 0),
            dine_in: l.dine_in,
        })
        .collect()
}

/// A line's deal cut, never more than the line rings at.
fn deal_cut(l: &StoredLine) -> i64 {
    if l.combo.is_some() || l.staff_drink.is_some() {
        return 0;
    }
    l.deal_cut.clamp(0, line_total(l).max(0))
}

fn addon_views(addons: &[StoredAddon]) -> Vec<CartAddonView> {
    addons.iter().map(StoredAddon::view).collect()
}

/// A line's add-ons as they were picked: the ticked ones, and the doses
/// someone dialled (one left at the size's own amount says nothing).
pub(crate) fn resubmit(addons: &[CartAddonView]) -> (Vec<AddonSelection>, Vec<DoseSelection>) {
    let ticked = addons
        .iter()
        .filter(|a| a.dose.is_none())
        .map(|a| AddonSelection {
            addon_item_id: a.addon_item_id.clone(),
            qty: a.qty,
        })
        .collect();
    let dialled = addons
        .iter()
        .filter_map(|a| {
            a.dose
                .as_ref()
                .filter(|d| d.dialled)
                .map(|d| DoseSelection {
                    option_id: a.addon_item_id.clone(),
                    ticks: d.ticks,
                })
        })
        .collect();
    (ticked, dialled)
}

fn optional_views(optionals: &[StoredOptional]) -> Vec<CartOptionalView> {
    optionals
        .iter()
        .map(|o| CartOptionalView {
            optional_field_id: o.optional_field_id.clone(),
            name: o.name.clone(),
            price_minor: o.price_minor,
        })
        .collect()
}

fn parts_view(c: &StoredCombo) -> Vec<CartPartView> {
    c.picks
        .iter()
        .map(|p| CartPartView {
            slot_id: p.slot_id.clone(),
            slot_name: p.slot_name.clone(),
            item_id: p.item_id.clone(),
            item_name: p.name.clone(),
            size_label: p.size_label.clone().filter(|s| !is_one_size(s)),
            qty: p.qty,
            unit_price_minor: p.unit_price_minor,
            share_minor: p.share_minor,
            surcharge_minor: p.surcharge_minor,
            addons: addon_views(&p.addons),
            optionals: optional_views(&p.optionals),
            notes: p.notes.clone(),
        })
        .collect()
}

/// The catalogue's sentinel for an item with no real size.
pub(crate) fn is_one_size(label: &str) -> bool {
    label.trim().eq_ignore_ascii_case("one_size")
}

/// A size as a person reads it: `None` for no size, an empty label, or the
/// `one_size` placeholder (which the server stores on a combo's single-size
/// parts where a plain line stores null). Every size read from the server or
/// printed on paper goes through this, so "one_size" never reaches a teller,
/// a cook or a customer.
pub(crate) fn real_size(label: Option<String>) -> Option<String> {
    label.filter(|s| !s.trim().is_empty() && !is_one_size(s))
}

/// The bill lines a cart line enters the pricing engine as: a plain line is
/// one; a combo is one per part (contract §4: "the parts enter the bill as
/// ordinary `BillLine`s"), each at its share plus its surcharges for one
/// combo unit, with its add-ons per pick unit — so Σ the parts is the combo
/// line to the piastre. Rewards and staff comps are the caller's to set;
/// neither ever lands on a combo.
pub(crate) fn bill_lines_of_view(l: &CartLineView) -> Vec<pricing::CartLine> {
    let addons_of = |addons: &[CartAddonView], times: i64| -> Vec<pricing::AddonSel> {
        addons
            .iter()
            .map(|a| pricing::AddonSel {
                price_modifier: a.price_modifier_minor,
                quantity: a.qty * times,
            })
            .collect()
    };
    let optionals_of = |optionals: &[CartOptionalView], times: i64| -> Vec<pricing::OptionalSel> {
        (0..times.max(0))
            .flat_map(|_| {
                optionals.iter().map(|o| pricing::OptionalSel {
                    price: o.price_minor,
                })
            })
            .collect()
    };
    if l.kind == menu::KIND_COMBO {
        return l
            .parts
            .iter()
            .map(|p| pricing::CartLine {
                quantity: l.qty,
                unit_price: p.share_minor + p.qty * p.surcharge_minor,
                reward_units: 0,
                staff_comp_minor: 0,
                deal_minor: 0,
                addons: addons_of(&p.addons, p.qty),
                optionals: optionals_of(&p.optionals, p.qty),
            })
            .collect();
    }
    vec![pricing::CartLine {
        quantity: l.qty,
        unit_price: l.unit_price_minor,
        reward_units: 0,
        staff_comp_minor: 0,
        deal_minor: l.deal_cut_minor,
        addons: addons_of(&l.addons, 1),
        optionals: optionals_of(&l.optionals, 1),
    }]
}

/// Resolve a configured line's charged prices from the cached catalog: the
/// server's rule, madar-shared's `madar-catalog` (the size price; a swap —
/// milk, beans, any explicit `swaps` group — charged as the difference over the
/// recipe's own choice, one per family; an add-on at its price; the optional
/// fields offered on this size). Unknown addon/optional ids are dropped
/// (defensive — a stale cache must not wedge a sale).
#[allow(clippy::too_many_arguments)]
pub(crate) fn resolve_line(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
    size_label: Option<String>,
    addon_sels: &[AddonSelection],
    optional_ids: &[String],
    qty: i64,
    notes: Option<String>,
) -> StoredLine {
    resolve_line_dosed(
        item,
        addon_catalog,
        pricing,
        size_label,
        addon_sels,
        &[],
        optional_ids,
        qty,
        notes,
    )
}

/// [`resolve_line`] with the doses someone dialled (`crate::dose`). A dose
/// group `doses` does not name is made at the size's own amount, as the
/// server makes a line that says nothing; an item with no dose group ignores
/// `doses` altogether.
#[allow(clippy::too_many_arguments)]
pub(crate) fn resolve_line_dosed(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
    size_label: Option<String>,
    addon_sels: &[AddonSelection],
    doses: &[DoseSelection],
    optional_ids: &[String],
    qty: i64,
    notes: Option<String>,
) -> StoredLine {
    let view = pricing.view_for(item, addon_catalog);
    let priced = price_selection(
        item,
        addon_catalog,
        &view,
        size_label.as_deref(),
        addon_sels,
        doses,
        optional_ids,
    );
    // An item with no active priced size cannot happen through the schema;
    // should a stale cache hold one, the server refuses the sale — the till
    // keeps selling at the mirrored item price rather than wedging the cart.
    let unit_price = madar_catalog::unit_price(&view.item, size_label.as_deref())
        .unwrap_or(item.base_price_minor);
    StoredLine {
        item_id: item.id.clone(),
        name: item.name.clone(),
        unit_price_minor: unit_price,
        qty: qty.max(1),
        size_label,
        addons: priced.0,
        optionals: priced.1,
        notes,
        staff_drink: None,
        combo: None,
        deal_cut: 0,
        deal_name: None,
        dine_in: None,
    }
}

/// Resolve a COMBO line from the cached catalogue (COMBOS_CONTRACT §4, §6):
/// the picks against the combo's slots, then madar-shared's
/// `madar_catalog::combo::quote` — the server's rule — splits P over the
/// parts by their menu prices and prices each pick's size surcharge and
/// add-ons. The figures are recorded VERBATIM on the line (the offline
/// receipt equals the server's record; replay sends them as charged).
///
/// A pick naming an item this till does not have is refused as not allowed
/// in its slot (the host only offers what the slot admits).
#[allow(clippy::too_many_arguments)]
pub(crate) fn resolve_combo_line(
    def: &menu::ComboDef,
    combo_item: &menu::MenuItemView,
    items: &[menu::MenuItemView],
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
    picks: &[crate::combos::ComboPickInput],
    qty: i64,
    notes: Option<String>,
) -> Result<StoredLine, madar_catalog::combo::ComboRefusal> {
    let (view, ins) =
        crate::combos::rule_inputs(def, combo_item, items, addon_catalog, pricing, picks)?;
    let quote = madar_catalog::combo::quote(&view, &ins, qty.max(1))?;
    let stored = quote
        .parts
        .iter()
        .map(|part| {
            let input = &picks[part.pick_index];
            let item = items
                .iter()
                .find(|i| i.id == part.menu_item_id)
                .expect("rule_inputs found every pick's item");
            let part_view = pricing.view_for(item, addon_catalog);
            let (addons, optionals) = stored_selection(
                item,
                addon_catalog,
                &part_view,
                Some(&part.size_label),
                &ins[part.pick_index].selection,
                &part.options,
            );
            StoredPick {
                slot_id: part.slot_id.clone(),
                slot_name: def
                    .slots
                    .iter()
                    .find(|s| s.id == part.slot_id)
                    .map(|s| s.name.clone())
                    .unwrap_or_default(),
                item_id: item.id.clone(),
                name: item.name.clone(),
                size_label: Some(part.size_label.clone()),
                qty: part.pick_quantity,
                unit_price_minor: part.unit_price,
                share_minor: part.share_unit,
                surcharge_minor: part.surcharge_unit,
                addons,
                optionals,
                notes: input.notes.clone().filter(|n| !n.trim().is_empty()),
            }
        })
        .collect();
    Ok(StoredLine {
        item_id: combo_item.id.clone(),
        name: combo_item.name.clone(),
        unit_price_minor: quote.price,
        qty: quote.quantity,
        size_label: None,
        addons: vec![],
        optionals: vec![],
        notes: notes.filter(|n| !n.trim().is_empty()),
        staff_drink: None,
        combo: Some(StoredCombo { picks: stored }),
        deal_cut: 0,
        deal_name: None,
        dine_in: None,
    })
}

/// The combo line a stored line holds, as the host re-submits it.
/// A stored combo line as the host re-submits it: the combo id, its picks,
/// the quantity and the note.
pub(crate) type ComboResubmit = (
    String,
    Vec<crate::combos::ComboPickInput>,
    i64,
    Option<String>,
);

pub(crate) fn combo_picks(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
) -> CoreResult<Option<ComboResubmit>> {
    Ok(load(store, ctx)?
        .into_iter()
        .find(|l| signature(l) == line_key)
        .and_then(|l| {
            let c = l.combo.as_ref()?;
            Some((
                l.item_id.clone(),
                c.picks.iter().map(StoredPick::input).collect(),
                l.qty,
                l.notes.clone(),
            ))
        }))
}

/// The options and optional fields of a selection, priced by the shared rule
/// over `view`. The till's own normalisation happens first: an option the
/// catalogue does not know is dropped, and an item-private option picked
/// through the addon sheet is an optional field (F17).
fn price_selection(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    view: &madar_catalog::CatalogView,
    size_label: Option<&str>,
    addon_sels: &[AddonSelection],
    doses: &[DoseSelection],
    optional_ids: &[String],
) -> (Vec<StoredAddon>, Vec<StoredOptional>) {
    let selection = selection_for(
        item,
        addon_catalog,
        view,
        size_label,
        addon_sels,
        doses,
        optional_ids,
    );
    // Every picked option is in the view, so the rule cannot refuse.
    let priced = madar_catalog::price_options(view, &selection).unwrap_or_default();
    stored_selection(item, addon_catalog, view, size_label, &selection, &priced)
}

/// What the rule priced for `selection`, as the cart stores it, with the
/// doses of nothing the rule leaves out. A plain line's and a combo pick's.
fn stored_selection(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    view: &madar_catalog::CatalogView,
    size_label: Option<&str>,
    selection: &madar_catalog::Selection,
    priced: &madar_catalog::PricedOptions,
) -> (Vec<StoredAddon>, Vec<StoredOptional>) {
    // A dose option is in the selection only when it was dialled.
    let dialled: Vec<&str> = selection.options.iter().map(|p| p.id.as_str()).collect();
    let (mut addons, optionals) =
        stored_options(item, addon_catalog, view, size_label, priced, &dialled);
    // A dose of nothing is an answer the rule leaves out of what it prices.
    // The line keeps it, free: the order tells the server (so it is not made
    // at the default) and the chit tells the barista.
    // An optional dose nobody dialled is not on the line at all
    // (`madar_catalog::dose::sold`): nothing is sent, nothing is sold.
    for (_, rule, option) in madar_catalog::dose::doses(&view.item) {
        let asked = selection
            .options
            .iter()
            .rev()
            .find(|p| p.id == option)
            .map(|p| p.quantity);
        if madar_catalog::dose::sold(rule, size_label, asked) != Some(0) {
            continue;
        }
        // An optional dose's zero the rule already priced (a free line).
        if addons.iter().any(|a| a.addon_item_id == option) {
            continue;
        }
        addons.push(StoredAddon {
            addon_item_id: option.to_string(),
            name: crate::dose::named(
                &option_name(addon_catalog, view, option),
                rule,
                size_label,
                0,
            ),
            price_modifier_minor: 0,
            qty: 1,
            dose: Some(StoredDose {
                ticks: 0,
                decimals: rule.decimals,
                dialled: asked.is_some(),
                optional: rule.optional,
            }),
        });
    }
    (addons, optionals)
}

/// An option's name on this till: the add-on row's (already in the till's
/// language), else the pricing view's.
fn option_name(
    addon_catalog: &[menu::AddonItemView],
    view: &madar_catalog::CatalogView,
    id: &str,
) -> String {
    addon_catalog
        .iter()
        .find(|a| a.id == id)
        .map(|a| a.name.clone())
        .or_else(|| view.option(id).map(|o| o.name.clone()))
        .unwrap_or_default()
}

/// A selection in the rule's vocabulary, after the till's own normalisation:
/// an option the catalogue does not know is dropped, and an item-private
/// option picked through the addon sheet is an optional field (F17). Shared
/// by a plain line and a combo's pick.
pub(crate) fn selection_for(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    view: &madar_catalog::CatalogView,
    size_label: Option<&str>,
    addon_sels: &[AddonSelection],
    doses: &[DoseSelection],
    optional_ids: &[String],
) -> madar_catalog::Selection {
    // A dose option is sold in an AMOUNT, never ticked: named as an ordinary
    // add-on (an older sheet) it says nothing about the dose, exactly as the
    // server reads it. What was dialled is the dose option picked in the
    // amount: the rule holds it to the range and the step, and settles every
    // dose nobody named at the size's own amount.
    let dosed = crate::dose::option_ids(view);
    madar_catalog::Selection {
        size_label: size_label.map(str::to_string),
        options: addon_sels
            .iter()
            .filter(|s| view.option(&s.addon_item_id).is_some())
            .filter(|s| !dosed.contains(&s.addon_item_id))
            .map(|s| madar_catalog::Pick {
                id: s.addon_item_id.clone(),
                quantity: s.qty,
            })
            .chain(
                doses
                    .iter()
                    .filter(|d| dosed.contains(&d.option_id))
                    .map(|d| madar_catalog::Pick {
                        id: d.option_id.clone(),
                        quantity: d.ticks,
                    }),
            )
            .collect(),
        optionals: optional_selection(item, addon_catalog, addon_sels, optional_ids),
        // The till rings lines NOW: a dose is held to the rule. Only the server
        // reads a queued sale as already made.
        as_dialled: false,
    }
}

/// The rule's priced options as the cart stores them (with their names).
///
/// A dose comes back from the rule as ONE option whose price is the whole
/// amount's; its name says the amount, and `dialled` (the dose options
/// someone dialled) marks whether it follows the size.
fn stored_options(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    view: &madar_catalog::CatalogView,
    size_label: Option<&str>,
    priced: &madar_catalog::PricedOptions,
    dialled: &[&str],
) -> (Vec<StoredAddon>, Vec<StoredOptional>) {
    let addons = priced
        .options
        .iter()
        .map(|o| {
            let name = addon_catalog
                .iter()
                .find(|a| a.id == o.id)
                .map(|a| a.name.clone())
                .unwrap_or_default();
            let rule = o.dose.and_then(|_| {
                madar_catalog::dose::doses(&view.item)
                    .find(|(_, _, option)| *option == o.id)
                    .map(|(_, rule, _)| rule)
            });
            StoredAddon {
                addon_item_id: o.id.clone(),
                name: match (o.dose, rule) {
                    (Some(d), Some(rule)) => crate::dose::named(&name, rule, size_label, d.ticks),
                    _ => name,
                },
                price_modifier_minor: o.unit_price,
                qty: o.quantity,
                dose: o.dose.map(|d| StoredDose {
                    ticks: d.ticks,
                    decimals: d.decimals,
                    dialled: dialled.contains(&o.id.as_str()),
                    optional: rule.is_some_and(|r| r.optional),
                }),
            }
        })
        .collect();
    let optionals = priced
        .optionals
        .iter()
        .filter_map(|o| {
            let f = item.optional_fields.iter().find(|f| f.id == o.id)?;
            Some(StoredOptional {
                optional_field_id: f.id.clone(),
                name: f.name.clone(),
                price_minor: o.price,
            })
        })
        .collect();
    (addons, optionals)
}

/// The optional-field ids a selection names, once each.
///
/// An ADDON selection whose id is not an addon but IS one of the item's
/// optional fields is the item-private "Options" group picked through an addon
/// sheet (F17: `/catalog/sync` also lists that group). The server resolves it
/// only as an optional, so it is carried in the optional slot (once) instead
/// of being dropped or submitted as an unknown addon id.
fn optional_selection(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    addon_sels: &[AddonSelection],
    optional_ids: &[String],
) -> Vec<String> {
    let mut ids: Vec<&String> = Vec::new();
    let rerouted = addon_sels
        .iter()
        .map(|s| &s.addon_item_id)
        .filter(|id| is_private_optional(item, addon_catalog, id));
    for id in optional_ids.iter().chain(rerouted) {
        if !ids.contains(&id) {
            ids.push(id);
        }
    }
    ids.into_iter().cloned().collect()
}

/// Every active addon offered for `item`, with the price it is charged alone
/// on a sizeless line (the shared rule: a swap is the difference over the
/// recipe's own choice). The host groups by `addon_type`.
pub(crate) fn item_addons(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
) -> Vec<ItemAddonView> {
    let view = pricing.view_for(item, addon_catalog);
    // A dose option is dialled on its own wheel (`crate::dose::item_doses`),
    // never offered as an add-on to tick.
    let dosed = crate::dose::option_ids(&view);
    addon_catalog
        .iter()
        .filter(|a| a.is_active)
        .filter(|a| !dosed.contains(&a.id))
        .map(|a| ItemAddonView {
            addon_item_id: a.id.clone(),
            name: a.name.clone(),
            addon_type: a.addon_type.clone(),
            charged_price_minor: madar_catalog::option_charge(&view, None, &a.id)
                .unwrap_or(a.default_price_minor),
        })
        .collect()
}

// ── grouped modifiers (menu-unification Wave 4) ──────────────────────────────
//
// The backend unified modifiers into reusable groups + options (stable ids:
// modifier_option.id == old addon_item.id / optional_field.id). This is the
// POS-side projection of that model, assembled from the mirrored catalog
// streams — which carry the SAME shapes whether served by the legacy tables or
// the shim views — so it works for both old and new backends. Charged prices
// reuse the flat sheet's charged prices (madar-catalog's rule), keeping the
// grouped view money-identical to the parity-proven flat path.

/// How a group's selections are submitted at add-to-cart time.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ModifierGroupKind {
    /// Options are addon items — submit as `AddonSelection { addon_item_id: option.id }`.
    Addon,
    /// Options are the item's priced optionals — submit their ids in `optional_field_ids`.
    Optional,
}

/// One option inside a modifier group, with its CHARGED price already resolved
/// (swap delta / full / optional price) — display-ready, no pricing in the UI.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ModifierOptionView {
    /// Stable id: the addon_item_id (kind Addon) or optional_field_id (kind
    /// Optional) to submit — unchanged by the backend migration.
    pub id: String,
    pub name: String,
    pub charged_price_minor: i64,
}

/// A modifier group offered on an item. Slot-configured groups keep their
/// min/max/required; addon types offered without a slot get a default group
/// (milk is single-select by convention); the item's priced optionals surface
/// as one `Optional`-kind group.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ModifierGroupView {
    /// The slot id when slot-configured, else `type:<addon_type>` / `options`.
    pub group_id: String,
    pub name: String,
    pub kind: ModifierGroupKind,
    /// The legacy addon type driving swap-family behavior (`None` for optionals).
    pub addon_type: Option<String>,
    pub is_required: bool,
    pub min_selections: i32,
    /// `None` ⇒ multi-select with no cap.
    pub max_selections: Option<i32>,
    /// For a swap family (milk / coffee), the option that IS the item's recipe —
    /// the sheet opens with it chosen so a teller only taps to CHANGE the drink,
    /// not to confirm how it is already made. `None` for every other group, and
    /// for a swap family whose recipe names no ingredient of that category.
    ///
    /// Safe only because these groups are single-select (see below): preselecting
    /// while multi-select was allowed once sent a line out with two milks.
    pub default_option_id: Option<String>,
    pub options: Vec<ModifierOptionView>,
}

/// A group whose constraints the current selection breaks (too few / too many).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GroupViolationView {
    pub group_id: String,
    pub group_name: String,
    /// Effective minimum (`max(min_selections, 1 if required)`).
    pub min_required: i32,
    pub max_allowed: Option<i32>,
    pub selected: i64,
}

/// The item's modifier groups, display-ready. Options honour the item's
/// allowlist when non-empty (mirrors the unified model's `included_option_ids`);
/// group order = configured slots first, then unslotted types in the POS sheet
/// order (milk, coffee, custom types A→Z, generic extras), then optionals.
pub(crate) fn item_modifier_groups(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
) -> Vec<ModifierGroupView> {
    let view = pricing.view_for(item, addon_catalog);
    // A type is a swap family when the type says so (milk, beans) or when any
    // of its options replaces part of the recipe (an explicit `swaps` group).
    let swap_family = |ty: &str, options: &[ModifierOptionView]| {
        catalog_pricing::is_swap_type(ty)
            || options
                .iter()
                .any(|o| catalog_pricing::is_swap(&view, &o.id))
    };
    let flat = item_addons(item, addon_catalog, pricing);
    let allowed: std::collections::HashSet<&str> =
        item.allowed_addon_ids.iter().map(|s| s.as_str()).collect();
    let offered: Vec<&ItemAddonView> = flat
        .iter()
        .filter(|a| allowed.is_empty() || allowed.contains(a.addon_item_id.as_str()))
        .collect();
    let options_of = |ty: &str| -> Vec<ModifierOptionView> {
        offered
            .iter()
            .filter(|a| a.addon_type == ty)
            .map(|a| ModifierOptionView {
                id: a.addon_item_id.clone(),
                name: a.name.clone(),
                charged_price_minor: a.charged_price_minor,
            })
            .collect()
    };

    let mut groups = Vec::new();
    let mut slotted: std::collections::HashSet<&str> = std::collections::HashSet::new();
    for slot in &item.addon_slots {
        slotted.insert(slot.addon_type.as_str());
        let options = options_of(&slot.addon_type);
        if options.is_empty() {
            continue; // a slot whose type has no offered addons renders nothing
        }
        // A SWAP family is exclusive whatever the slot says.
        //
        // `max_selections` is optional on a slot, and `None` means "no cap" —
        // so a milk slot that nobody set a maximum on made milk ADDITIVE. The
        // sheet then preselected the recipe's full-fat, the teller picked oat,
        // and the line went out with both: the customer was charged for two
        // milks and the kitchen was told to pour two. The unslotted path below
        // always got this right, so whether the bug appeared came down to
        // whether a shop happened to configure a slot for milk.
        //
        // It is not the slot's call to make. The shared rule charges these
        // families as a DIFFERENCE over the recipe's own choice and keeps one
        // pick per family, which is only coherent when exactly one is chosen.
        let max_selections = if swap_family(&slot.addon_type, &options) {
            Some(slot.max_selections.unwrap_or(1).min(1))
        } else {
            slot.max_selections
        };
        let default_option_id =
            catalog_pricing::recipe_choice_in(&view, options.iter().map(|o| o.id.as_str()));
        groups.push(ModifierGroupView {
            group_id: slot.id.clone(),
            name: slot
                .label
                .clone()
                .unwrap_or_else(|| slot.addon_type.clone()),
            kind: ModifierGroupKind::Addon,
            addon_type: Some(slot.addon_type.clone()),
            is_required: slot.is_required,
            min_selections: slot.min_selections.max(0),
            max_selections,
            default_option_id,
            options,
        });
    }

    // Offered types without a slot → default groups (no constraints, except the
    // milk swap family which is single-select by convention, like the sheet).
    let mut rest: Vec<&str> = Vec::new();
    for a in &offered {
        if !slotted.contains(a.addon_type.as_str()) && !rest.contains(&a.addon_type.as_str()) {
            rest.push(a.addon_type.as_str());
        }
    }
    let rank = |t: &str| match t {
        "milk_type" => 0,
        "coffee_type" => 1,
        "extra" => 3,
        _ => 2,
    };
    rest.sort_by(|a, b| rank(a).cmp(&rank(b)).then(a.cmp(b)));
    for ty in rest {
        let options = options_of(ty);
        let default_option_id =
            catalog_pricing::recipe_choice_in(&view, options.iter().map(|o| o.id.as_str()));
        let single = swap_family(ty, &options);
        groups.push(ModifierGroupView {
            group_id: format!("type:{ty}"),
            name: ty.to_string(),
            kind: ModifierGroupKind::Addon,
            addon_type: Some(ty.to_string()),
            is_required: false,
            min_selections: 0,
            max_selections: if single { Some(1) } else { None },
            default_option_id,
            options,
        });
    }

    // The item's priced optionals — one multi-select Optional-kind group.
    if let Some(og) = optionals_group(item) {
        groups.push(og);
    }
    groups
}

/// Is `id` one of the item's optional fields that the addon catalog does not
/// know — i.e. an option of the item-private "Options" group
/// (`legacy_source='optional'`), which the server only accepts as an optional.
fn is_private_optional(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    id: &str,
) -> bool {
    item.optional_fields.iter().any(|f| f.id == id) && !addon_catalog.iter().any(|a| a.id == id)
}

/// The per-item priced-optionals group (shared by the legacy and unified
/// projections — optionals ride their own wire either way, keyed by the same
/// stable `optional_field_id`s the order payload submits).
fn optionals_group(item: &menu::MenuItemView) -> Option<ModifierGroupView> {
    let opts: Vec<ModifierOptionView> = item
        .optional_fields
        .iter()
        .filter(|f| f.is_active)
        .map(|f| ModifierOptionView {
            id: f.id.clone(),
            name: f.name.clone(),
            charged_price_minor: f.price_minor,
        })
        .collect();
    if opts.is_empty() {
        return None;
    }
    Some(ModifierGroupView {
        default_option_id: None,
        group_id: "options".into(),
        name: "options".into(),
        kind: ModifierGroupKind::Optional,
        addon_type: None,
        is_required: false,
        min_selections: 0,
        max_selections: None,
        options: opts,
    })
}

/// Grouped modifiers from the UNIFIED catalog mirror (`GET /catalog/sync`) —
/// the new-model wire is authoritative for grouping, naming and constraints.
/// Charged prices still go through the flat sheet's swap-delta rules where the
/// option exists in the addon catalog (options ARE addons by stable id); an
/// option the legacy catalog doesn't know falls back to its unified effective
/// price. Effectively-unavailable options are dropped; emptied groups too. The
/// item's priced optionals are appended exactly as in the legacy projection.
pub(crate) fn item_modifier_groups_unified(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
    unified: Vec<menu::UnifiedGroup>,
    locale: &str,
) -> Vec<ModifierGroupView> {
    let view = pricing.view_for(item, addon_catalog);
    let flat = item_addons(item, addon_catalog, pricing);
    let charged = |id: &str, fallback: i64| {
        flat.iter()
            .find(|a| a.addon_item_id == id)
            .map(|a| a.charged_price_minor)
            .unwrap_or(fallback)
    };
    // A dose group is the wheel's (`crate::dose::item_doses`), and the option
    // it sells is never a row to tick in any other group either.
    let dose_groups = crate::dose::group_ids(&view);
    let dosed = crate::dose::option_ids(&view);
    let mut groups: Vec<ModifierGroupView> = unified
        .into_iter()
        .filter(|g| !dose_groups.contains(&g.group_id))
        .filter_map(|g| {
            let options: Vec<ModifierOptionView> = g
                .options
                .iter()
                .filter(|o| o.is_available)
                .filter(|o| !dosed.contains(&o.id))
                // F17: the item-private "Options" group rides this wire too;
                // its options already render once in the Optional group below
                // (and must be submitted as optionals), so never as addons.
                .filter(|o| !is_private_optional(item, addon_catalog, &o.id))
                .map(|o| ModifierOptionView {
                    id: o.id.clone(),
                    name: menu::resolve(&o.name_translations, &o.name, locale),
                    charged_price_minor: charged(&o.id, o.price),
                })
                .collect();
            if options.is_empty() {
                return None;
            }
            // A swap family (milk, coffee, any explicit `swaps` group) is ONE
            // choice whatever the wire says. The backend backfill often wrote a
            // milk group as `multi` with no max, which rendered milk as a
            // multi-select with a quantity stepper: the recipe's full-fat stayed
            // selected, oat landed beside it, and the line carried two milks.
            // Recognise the family by the group's effect, its legacy type, or
            // any option replacing part of the recipe (the shared rule's own
            // test — a renamed or custom milk group included).
            let swap = g.effect == "swaps"
                || g.legacy_addon_type
                    .as_deref()
                    .is_some_and(catalog_pricing::is_swap_type)
                || g.options
                    .iter()
                    .any(|o| catalog_pricing::is_swap(&view, &o.id));
            let single = swap || g.selection_type == "single" || g.max == Some(1);
            let swap_type = if swap {
                g.legacy_addon_type.clone().or_else(|| {
                    g.options.iter().find_map(|o| {
                        addon_catalog
                            .iter()
                            .find(|a| a.id == o.id && catalog_pricing::is_swap(&view, &a.id))
                            .map(|a| a.addon_type.clone())
                    })
                })
            } else {
                g.legacy_addon_type.clone()
            };
            // The recipe's own choice, preselected (the option the shared rule
            // charges nothing for) — so the sheet opens as the drink is made.
            let default_option_id = if swap {
                catalog_pricing::recipe_choice_in(&view, options.iter().map(|o| o.id.as_str()))
            } else {
                None
            };
            Some(ModifierGroupView {
                default_option_id,
                group_id: g.group_id.clone(),
                // Custom groups carry an authored name; legacy-typed groups fall
                // back to the type string, which the host localizes (same rule
                // as the legacy projection).
                name: if g.name.is_empty() {
                    g.legacy_addon_type
                        .clone()
                        .unwrap_or_else(|| "extra".into())
                } else {
                    menu::resolve(&g.name_translations, &g.name, locale)
                },
                kind: ModifierGroupKind::Addon,
                addon_type: swap_type,
                is_required: g.is_required,
                min_selections: if swap {
                    g.min.clamp(0, 1)
                } else {
                    g.min.max(0)
                },
                max_selections: if swap || (single && g.max.is_none()) {
                    Some(1)
                } else {
                    g.max
                },
                options,
            })
        })
        .collect();
    if let Some(og) = optionals_group(item) {
        groups.push(og);
    }
    groups
}

/// Check a selection against each group's constraints. Empty = valid. Selections
/// whose id isn't in any group are ignored here (the resolver drops unknown ids
/// defensively); the count per Addon group sums quantities, Optional groups
/// count picked ids.
pub(crate) fn validate_group_selections(
    groups: &[ModifierGroupView],
    addon_sels: &[AddonSelection],
    optional_ids: &[String],
) -> Vec<GroupViolationView> {
    groups
        .iter()
        .filter_map(|g| {
            let selected: i64 = match g.kind {
                ModifierGroupKind::Addon => addon_sels
                    .iter()
                    .filter(|s| g.options.iter().any(|o| o.id == s.addon_item_id))
                    .map(|s| s.qty.max(1))
                    .sum(),
                ModifierGroupKind::Optional => optional_ids
                    .iter()
                    .filter(|oid| g.options.iter().any(|o| &o.id == *oid))
                    .count() as i64,
            };
            let min = g.min_selections.max(if g.is_required { 1 } else { 0 });
            let too_few = selected < i64::from(min);
            let too_many = g.max_selections.is_some_and(|m| selected > i64::from(m));
            (too_few || too_many).then(|| GroupViolationView {
                group_id: g.group_id.clone(),
                group_name: g.name.clone(),
                min_required: min,
                max_allowed: g.max_selections,
                selected,
            })
        })
        .collect()
}

// ── operations (store in, updated views out) ─────────────────────────────────

pub(crate) fn lines(store: &Store, ctx: Ctx<'_>) -> CoreResult<Vec<CartLineView>> {
    let mut views = view(&load(store, ctx)?);
    let notes = kitchen_notes_map(store, ctx)?;
    for v in &mut views {
        v.kitchen_note = notes.get(&v.key).cloned();
    }
    Ok(views)
}

// ── kitchen-only notes (local; never checkout, never the receipt) ────────────

fn kitchen_notes_map(store: &Store, ctx: Ctx<'_>) -> CoreResult<HashMap<String, String>> {
    Ok(match store.kv_get(&ctx_key(ctx, K_KITCHEN_NOTES)?)? {
        Some(j) => serde_json::from_str(&j).unwrap_or_default(),
        None => HashMap::new(),
    })
}

fn save_kitchen_notes_map(
    store: &Store,
    ctx: Ctx<'_>,
    map: &HashMap<String, String>,
) -> CoreResult<()> {
    store.kv_put(
        &ctx_key(ctx, K_KITCHEN_NOTES)?,
        &serde_json::to_string(map)?,
    )
}

/// Set (or, blank/`None`, clear) ONE line's kitchen-only note, by its cart
/// line key. Local only — never part of the checkout payload, never on the
/// customer receipt.
pub(crate) fn set_line_kitchen_note(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
    note: Option<&str>,
) -> CoreResult<()> {
    let mut map = kitchen_notes_map(store, ctx)?;
    match note.map(str::trim).filter(|s| !s.is_empty()) {
        Some(n) => {
            map.insert(line_key.to_string(), n.to_string());
        }
        None => {
            map.remove(line_key);
        }
    }
    save_kitchen_notes_map(store, ctx, &map)
}

/// Clear one line's kitchen note: the line is gone, or somebody deleted it.
pub(crate) fn clear_line_kitchen_note(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
) -> CoreResult<()> {
    set_line_kitchen_note(store, ctx, line_key, None)
}

/// Set (or clear) the CART-level kitchen note — the whole-cart kitchen
/// print's own note, distinct from the order note ([`set_note`]). Local
/// only, same rule as the per-line note.
pub(crate) fn set_kitchen_note(store: &Store, ctx: Ctx<'_>, note: Option<&str>) -> CoreResult<()> {
    let note = note.map(str::trim).unwrap_or("");
    store.kv_put(&ctx_key(ctx, K_KITCHEN_NOTE)?, note)
}

/// The cart's kitchen-only note, or `None` when blank.
pub(crate) fn kitchen_note(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<String>> {
    Ok(store
        .kv_get(&ctx_key(ctx, K_KITCHEN_NOTE)?)?
        .filter(|s| !s.trim().is_empty()))
}

/// Clear the cart-level kitchen note.
pub(crate) fn clear_kitchen_note(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    set_kitchen_note(store, ctx, None)
}

/// Clear EVERY kitchen note in this context — the cart-level one and every
/// line's own — in one go: the order they were written for is over.
pub(crate) fn clear_all_kitchen_notes(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    clear_kitchen_note(store, ctx)?;
    save_kitchen_notes_map(store, ctx, &HashMap::new())
}

/// Push a resolved line, merging into an identical existing line (same key).
/// A line may never come to less than nothing (owner, 2026-09-18).
///
/// The teller cannot cause this: it takes a menu price or an extra that is
/// itself negative — a swap delta is already floored at zero, but a plain
/// addon, an optional field or a base price is whatever the dashboard stored.
/// Caught HERE, as the line is put down, rather than at Charge: a cart that
/// only refuses at the end is a cart the teller has already read out to a
/// customer. The detail is English so a log reads it; `coreDetailKeys` in
/// `rust_bridge` turns it into the teller's language.
pub(crate) fn reject_if_negative(line: &StoredLine) -> CoreResult<()> {
    if line_total(line) < 0 {
        return Err(CoreError::Validation {
            field: "line".into(),
            detail: "This item works out to less than nothing. Check its price and its extras."
                .into(),
        });
    }
    Ok(())
}

/// What the cart says when one line's quantity is over `LINE_QTY_MAX`. English
/// so a log reads it; `coreDetailKeys` (rust_bridge `failure.dart`) maps it to
/// `cart.line_qty_max` for the teller. Refused, never clamped.
pub const LINE_QTY_OVER_CAP: &str = "At most 10,000 on one line.";
/// The same for an add-on quantity per unit over `ADDON_QTY_MAX`
/// (`cart.addon_qty_max`).
pub const ADDON_QTY_OVER_CAP: &str = "At most 99 of one add-on per item.";

/// Refuse a line whose quantity, or any add-on's quantity per unit, is over
/// the shared caps (`madar_money::caps`, the same limits the server enforces).
/// The cart stays as it was: the number is refused, never cut down.
pub(crate) fn reject_over_cap(line: &StoredLine) -> CoreResult<()> {
    check_line_qty(line.qty)?;
    for a in &line.addons {
        if madar_money::caps::addon_qty("addon_qty", a.qty).is_err() {
            return Err(CoreError::Validation {
                field: "addon_qty".into(),
                detail: ADDON_QTY_OVER_CAP.into(),
            });
        }
    }
    Ok(())
}

fn check_line_qty(qty: i64) -> CoreResult<()> {
    if madar_money::caps::line_qty("quantity", qty).is_err() {
        return Err(CoreError::Validation {
            field: "quantity".into(),
            detail: LINE_QTY_OVER_CAP.into(),
        });
    }
    Ok(())
}

/// Two lines that merge into one add their quantities; the sum is held to the
/// same cap (saturating, so a stored absurd figure cannot overflow).
fn merged_qty(a: i64, b: i64) -> CoreResult<i64> {
    let sum = a.saturating_add(b);
    check_line_qty(sum)?;
    Ok(sum)
}

pub(crate) fn add_resolved(
    store: &Store,
    ctx: Ctx<'_>,
    line: StoredLine,
) -> CoreResult<Vec<CartLineView>> {
    reject_if_negative(&line)?;
    reject_over_cap(&line)?;
    let mut lines = load(store, ctx)?;
    let sig = signature(&line);
    match lines.iter_mut().find(|l| signature(l) == sig) {
        Some(l) => l.qty = merged_qty(l.qty, line.qty)?,
        None => lines.push(line),
    }
    save(store, ctx, &lines)?;
    Ok(view(&lines))
}

/// Replace the line keyed `line_key` with `line`, in ONE write.
///
/// Editing a line used to be two bridge calls — remove, then add — so an add
/// that failed (an item gone from the menu, a stale catalogue) left the cart
/// with the line DELETED and nothing in its place. Here the old line is only
/// dropped in the same save that puts the new one down; a key that is no
/// longer in the cart refuses before anything is touched.
///
/// The edited line keeps its position. If the new configuration is identical
/// to ANOTHER line already in the cart, it merges into that one (qty added),
/// exactly as a fresh add would.
pub(crate) fn replace_resolved(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
    line: StoredLine,
) -> CoreResult<Vec<CartLineView>> {
    reject_if_negative(&line)?;
    reject_over_cap(&line)?;
    let mut lines = load(store, ctx)?;
    let Some(at) = lines.iter().position(|l| signature(l) == line_key) else {
        return Err(CoreError::Validation {
            field: "line".into(),
            detail: "that line is no longer in the cart".into(),
        });
    };
    // An edited staff drink is still one: the mark follows the line. Its comp
    // is recomputed by the caller.
    let old = lines.remove(at);
    let mut line = line;
    if line.item_id == old.item_id {
        line.staff_drink = old.staff_drink;
    }
    // Where the line is going is not part of what was picked: an edit keeps it.
    line.dine_in = old.dine_in;
    put_back_as(store, ctx, line_key, lines, at, line)
}

/// Put a line taken out of `lines` at `at` back under what it now is: merged
/// into an identical one if there is one, and what was kept under its old key
/// (the cook's note, its deals) moved with it.
fn put_back_as(
    store: &Store,
    ctx: Ctx<'_>,
    old_key: &str,
    mut lines: Vec<StoredLine>,
    at: usize,
    line: StoredLine,
) -> CoreResult<Vec<CartLineView>> {
    let sig = signature(&line);
    match lines.iter_mut().find(|l| signature(l) == sig) {
        Some(l) => l.qty = merged_qty(l.qty, line.qty)?,
        None => lines.insert(at.min(lines.len()), line),
    }
    save(store, ctx, &lines)?;
    rekey_line(store, ctx, old_key, &sig)?;
    self::lines(store, ctx)
}

/// Say ONE line's own dine-in (true) / takeaway (false), or `None` to let it
/// go the cart's way again. The line keeps its place; if that makes it the
/// same as another line, the two merge (qty added), as an edit does.
pub(crate) fn set_line_dine_in(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
    dine_in: Option<bool>,
) -> CoreResult<Vec<CartLineView>> {
    let mut lines = load(store, ctx)?;
    let Some(at) = lines.iter().position(|l| signature(l) == line_key) else {
        return Err(CoreError::Validation {
            field: "line".into(),
            detail: "that line is no longer in the cart".into(),
        });
    };
    let mut line = lines.remove(at);
    line.dine_in = dine_in;
    put_back_as(store, ctx, line_key, lines, at, line)
}

/// Every line goes the cart's way again (the cart's own switch was flipped).
pub(crate) fn clear_line_modes(store: &Store, ctx: Ctx<'_>) -> CoreResult<Vec<CartLineView>> {
    let mut merged: Vec<StoredLine> = Vec::new();
    let mut rekeyed: Vec<(String, String)> = Vec::new();
    for mut line in load(store, ctx)? {
        let old = signature(&line);
        line.dine_in = None;
        let sig = signature(&line);
        match merged.iter_mut().find(|l| signature(l) == sig) {
            Some(l) => l.qty += line.qty,
            None => merged.push(line),
        }
        rekeyed.push((old, sig));
    }
    save(store, ctx, &merged)?;
    for (old, new) in rekeyed {
        rekey_line(store, ctx, &old, &new)?;
    }
    lines(store, ctx)
}

/// What a configured line WOULD cost, without adding it — the item sheet's
/// header and footer figures.
///
/// The sheet used to add the charged prices up itself, and got a different
/// number from the cart whenever a swap family collapsed (the recipe's milk
/// plus the picked milk). This resolves through the same [resolve_line] the
/// add uses, so the sheet and the cart can never disagree.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LinePreviewView {
    /// One unit: the size's price plus every extra.
    pub unit_total_minor: i64,
    /// One unit's extras only (addons + optionals).
    pub extras_minor: i64,
    /// The whole line at its quantity.
    pub line_total_minor: i64,
    /// The quantity the line was priced at (the core's floor of one applied).
    pub qty: i64,
    /// The item's from price: one unit with no size named and no option —
    /// the first row of the footer's breakdown.
    pub base_minor: i64,
    /// The size the line is made in, in the cart line's word.
    pub size_label: Option<String>,
    /// What that size adds over [`Self::base_minor`] (0 = nothing).
    pub size_delta_minor: i64,
    /// Every option that costs something, per unit, in summary order. With
    /// the base and the size difference it adds up to `unit_total_minor`.
    pub paid: Vec<LinePriceRowView>,
    /// The line's choices in the cart line's and the receipt's words.
    pub summary: Vec<LineSummaryPartView>,
}

/// One word of a line's summary: the size, an add-on, an optional field.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LineSummaryPartView {
    /// `"size"`, `"addon"` or `"optional"`.
    pub kind: String,
    /// What it names: the size label, the addon item id, the optional field id.
    pub ref_id: String,
    /// The word, exactly as the cart line and the receipt print it.
    pub text: String,
}

/// One paid option in a line's price breakdown, for ONE unit.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LinePriceRowView {
    /// The option's summary word.
    pub text: String,
    /// What it adds to one unit (its charged price × its count).
    pub amount_minor: i64,
}

/// An add-on as a line names it: `Extra shot`, or `Extra shot ×2` past one.
/// The cart line, the receipt and the item sheet's summary all say this.
pub(crate) fn addon_word(name: &str, qty: i64) -> String {
    if qty > 1 {
        format!("{name} ×{qty}")
    } else {
        name.to_string()
    }
}

/// A line's choices in words: its size, each add-on, each optional field —
/// the order the cart line lists them in. A combo names its choices under
/// its parts, so it has none of its own here.
pub(crate) fn line_words(l: &CartLineView) -> Vec<LineSummaryPartView> {
    let word = |kind: &str, ref_id: &str, text: String| LineSummaryPartView {
        kind: kind.to_string(),
        ref_id: ref_id.to_string(),
        text,
    };
    let size = l
        .size_label
        .as_deref()
        .filter(|s| !s.is_empty() && l.kind != menu::KIND_COMBO);
    size.map(|s| word("size", s, s.to_string()))
        .into_iter()
        .chain(
            l.addons
                .iter()
                .map(|a| word("addon", &a.addon_item_id, addon_word(&a.name, a.qty))),
        )
        .chain(
            l.optionals
                .iter()
                .map(|o| word("optional", &o.optional_field_id, o.name.clone())),
        )
        .collect()
}

/// A configured line's figures and words for the item sheet, resolved by the
/// add's own [`resolve_line`]. `base_minor` is the from price the breakdown
/// starts at.
pub(crate) fn preview_line(line: &StoredLine, base_minor: i64) -> LinePreviewView {
    let shown = view(std::slice::from_ref(line)).remove(0);
    if line.combo.is_some() {
        let total = line_total(line);
        let unit = total / line.qty.max(1);
        return LinePreviewView {
            unit_total_minor: unit,
            extras_minor: unit - line.unit_price_minor,
            line_total_minor: total,
            qty: line.qty,
            base_minor: unit,
            size_label: None,
            size_delta_minor: 0,
            paid: vec![],
            summary: vec![],
        };
    }
    let extras = line_extras(line);
    let size_label = line.size_label.clone().filter(|s| !s.is_empty());
    let paid = shown
        .addons
        .iter()
        .map(|a| LinePriceRowView {
            text: addon_word(&a.name, a.qty),
            amount_minor: Minor::new(a.price_modifier_minor)
                .saturating_times(a.qty)
                .get(),
        })
        .chain(shown.optionals.iter().map(|o| LinePriceRowView {
            text: o.name.clone(),
            amount_minor: o.price_minor,
        }))
        .filter(|r| r.amount_minor != 0)
        .collect();
    LinePreviewView {
        unit_total_minor: Minor::new(line.unit_price_minor)
            .saturating_add(Minor::new(extras))
            .get(),
        extras_minor: extras,
        line_total_minor: line_total(line),
        qty: line.qty,
        // No size named: the unit IS the from price, whatever the mirror says.
        base_minor: if size_label.is_some() {
            base_minor
        } else {
            line.unit_price_minor
        },
        size_delta_minor: if size_label.is_some() {
            line.unit_price_minor - base_minor
        } else {
            0
        },
        size_label,
        paid,
        summary: line_words(&shown),
    }
}

/// What a configured line WOULD be — its figures, its breakdown, its words —
/// resolved exactly as the add resolves it, and never added.
#[allow(clippy::too_many_arguments)]
pub(crate) fn preview_configured(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
    size_label: Option<String>,
    addon_sels: &[AddonSelection],
    doses: &[DoseSelection],
    optional_ids: &[String],
    qty: i64,
) -> LinePreviewView {
    let line = resolve_line_dosed(
        item,
        addon_catalog,
        pricing,
        size_label,
        addon_sels,
        doses,
        optional_ids,
        qty,
        None,
    );
    let view = pricing.view_for(item, addon_catalog);
    let base = madar_catalog::unit_price(&view.item, None).unwrap_or(item.base_price_minor);
    preview_line(&line, base)
}

/// Add one unit of an option-less item (the basic catalog tap).
pub(crate) fn add(
    store: &Store,
    ctx: Ctx<'_>,
    item_id: &str,
    name: &str,
    unit_price_minor: i64,
) -> CoreResult<Vec<CartLineView>> {
    add_resolved(
        store,
        ctx,
        StoredLine {
            item_id: item_id.to_string(),
            name: name.to_string(),
            unit_price_minor,
            qty: 1,
            size_label: None,
            addons: vec![],
            optionals: vec![],
            notes: None,
            staff_drink: None,
            combo: None,
            deal_cut: 0,
            deal_name: None,
            dine_in: None,
        },
    )
}

/// Set the absolute quantity for a line (by its key); `qty <= 0` removes it;
/// `qty` over `LINE_QTY_MAX` is refused and the cart is left as it was.
pub(crate) fn set_qty(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
    qty: i64,
) -> CoreResult<Vec<CartLineView>> {
    check_line_qty(qty)?;
    let mut lines = load(store, ctx)?;
    if qty <= 0 {
        lines.retain(|l| signature(l) != line_key);
        clear_line_kitchen_note(store, ctx, line_key)?;
    } else if let Some(l) = lines.iter_mut().find(|l| signature(l) == line_key) {
        l.qty = qty;
    }
    save(store, ctx, &lines)?;
    Ok(view(&lines))
}

/// Where a swiped-away line is stashed so `restore_last_removed` can undo it.
const K_LAST_REMOVED: &str = "cart:last_removed";

/// What a swipe took off, for its Undo. (`[]`, what forgets it, reads as none.)
#[derive(Serialize, Deserialize, Default)]
#[serde(default)]
struct Removed {
    lines: Vec<StoredLine>,
    /// The cook's note on that line.
    kitchen_note: Option<String>,
    /// The swipe emptied the cart: what [`forget_order`] forgot, by key.
    order: HashMap<String, String>,
}

/// The rows [`forget_order`] resets, except the lines' kitchen notes (an
/// emptied cart has only its last line's, kept beside the line).
const ORDER_ROWS: [&str; 10] = [
    K_DISCOUNT,
    K_DISCOUNT_MANUAL,
    K_DISCOUNT_APPROVAL,
    K_NOTE,
    K_KITCHEN_NOTE,
    K_KITCHEN_KEY,
    K_KITCHEN_SENT,
    K_KITCHEN_PAPER,
    K_KITCHEN_NOTED,
    K_KITCHEN_BUILT,
];

/// Remove a line entirely (by its key), stashing it so the host can offer an
/// "Undo" (see `restore_last_removed`).
pub(crate) fn remove(store: &Store, ctx: Ctx<'_>, line_key: &str) -> CoreResult<Vec<CartLineView>> {
    let mut lines = load(store, ctx)?;
    let removed: Vec<StoredLine> = lines
        .iter()
        .filter(|l| signature(l) == line_key)
        .cloned()
        .collect();
    lines.retain(|l| signature(l) != line_key);
    if !removed.is_empty() {
        let mut stash = Removed {
            lines: removed,
            kitchen_note: kitchen_notes_map(store, ctx)?.remove(line_key),
            order: HashMap::new(),
        };
        if lines.is_empty() {
            for row in ORDER_ROWS {
                if let Some(v) = store.kv_get(&key_for(ctx, row))? {
                    stash.order.insert(row.to_string(), v);
                }
            }
        }
        store.kv_put(
            &ctx_key(ctx, K_LAST_REMOVED)?,
            &serde_json::to_string(&stash)?,
        )?;
        clear_line_kitchen_note(store, ctx, line_key)?;
    }
    save(store, ctx, &lines)?;
    Ok(view(&lines))
}

/// Re-insert the most recently `remove`d line(s) — the Undo for a swipe-delete.
/// Merges back into an identical line (same signature) if one exists, else
/// re-appends. Clears the stash; a no-op when nothing was stashed. What was
/// said about the order comes back too, unless another was started here since.
pub(crate) fn restore_last_removed(store: &Store, ctx: Ctx<'_>) -> CoreResult<Vec<CartLineView>> {
    let stash: Removed = match store.kv_get(&ctx_key(ctx, K_LAST_REMOVED)?)? {
        Some(j) => serde_json::from_str(&j).unwrap_or_default(),
        None => Removed::default(),
    };
    let mut lines = load(store, ctx)?;
    if lines.is_empty() {
        for (row, v) in &stash.order {
            store.kv_put(&key_for(ctx, row), v)?;
        }
    }
    if let (Some(l), Some(note)) = (stash.lines.first(), stash.kitchen_note) {
        let mut notes = kitchen_notes_map(store, ctx)?;
        add_note(&mut notes, signature(l), note);
        save_kitchen_notes_map(store, ctx, &notes)?;
    }
    for r in stash.lines {
        match lines.iter_mut().find(|l| signature(l) == signature(&r)) {
            Some(l) => l.qty += r.qty,
            None => lines.push(r),
        }
    }
    store.kv_put(&ctx_key(ctx, K_LAST_REMOVED)?, "[]")?; // consume the stash (no double-undo)
    save(store, ctx, &lines)?;
    settle_chit(store, ctx)?;
    Ok(view(&lines))
}

/// Empty the cart + its discount (e.g. after checkout or on sign-out).
pub(crate) fn clear(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    forget_order(store, ctx)?;
    crate::deals::clear(store, ctx)?;
    store.kv_put(&ctx_key(ctx, K_LAST_REMOVED)?, "[]")?; // a stale undo must not resurrect a sold line
    store.kv_put(&key_for(ctx, K_META), "{}")?; // the spent cart forgets its name/draft/booking
    store.kv_put(&key_for(ctx, K_OWNER), "")?; // and whose it was
    store.kv_put(&key_for(ctx, K_PHONE), "")?; // and the caller it was for
    save(store, ctx, &[])
}

// ── staff drinks (a line put on the branch's pool) ───────────────────────────
//
// The MARK lives on the stored line. This module only keeps it and prices it;
// who may mark, whether the pool allows it and what the comp is are decided by
// `staff_drink.rs` (the pool) and `staff_comp.rs` (the rule), which hand the
// per-unit comp back through [`set_staff_comps`].

/// Why a mark left a line by itself. The host toasts the translated reason.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum StaffMarkDrop {
    /// The item is no longer on the pool's list (a settings sync), or the pool
    /// was switched off.
    NotEligible,
    /// The cart became a table's bill: a ticket never carries a staff drink.
    TableBill,
    /// The cart became a caller's: a delivery never carries one either.
    PhoneOrder,
    /// The line holds more than the manager approved.
    OverApproved,
}

impl StaffMarkDrop {
    pub fn key(self) -> &'static str {
        match self {
            Self::NotEligible => "staff_pool.dropped.not_eligible",
            Self::TableBill => "staff_pool.dropped.table",
            Self::PhoneOrder => "staff_pool.dropped.phone",
            Self::OverApproved => "staff_pool.dropped.approved",
        }
    }
}

/// The core's refusal of a staff drink on a combo line (`combo.staff_drink`).
pub const STAFF_DRINK_IN_COMBO: &str = "A staff drink can't be part of a combo.";
/// The core's refusal of a staff drink on a line in a deal (`deal.staff_drink`).
pub const STAFF_DRINK_IN_DEAL: &str =
    "This item is in a deal. Remove the deal before making it a staff drink.";

/// A marked line as the pool and the comp rule need to see it.
#[derive(Clone, Debug)]
pub(crate) struct StaffMarkedLine {
    pub key: String,
    pub index: usize,
    pub item_id: String,
    pub name: String,
    pub size_label: Option<String>,
    pub qty: i64,
    pub mark: StoredStaffMark,
    pub line_total_minor: i64,
    pub comp_minor: i64,
}

/// The cart's staff drinks in one figure — what the Charge sheet states beside
/// the subtotal: how many units are on the pool, what the pool comps, and what
/// those lines still pay.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CartStaffSummary {
    pub units: i64,
    pub comp_minor: i64,
    pub charged_minor: i64,
}

/// `None` when nothing in the context is marked.
pub(crate) fn staff_summary(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<CartStaffSummary>> {
    let marked = staff_marked(store, ctx)?;
    Ok((!marked.is_empty()).then(|| CartStaffSummary {
        units: marked.iter().map(|m| m.qty).sum(),
        comp_minor: sum_minor(marked.iter().map(|m| m.comp_minor)),
        charged_minor: sum_minor(marked.iter().map(|m| {
            Minor::new(m.line_total_minor)
                .saturating_sub(Minor::new(m.comp_minor))
                .get()
        })),
    }))
}

/// Every marked line of the context, in cart order.
pub(crate) fn staff_marked(store: &Store, ctx: Ctx<'_>) -> CoreResult<Vec<StaffMarkedLine>> {
    Ok(load(store, ctx)?
        .iter()
        .enumerate()
        .filter_map(|(index, l)| {
            let mark = l.staff_drink.clone()?;
            Some(StaffMarkedLine {
                key: signature(l),
                index,
                item_id: l.item_id.clone(),
                name: l.name.clone(),
                size_label: l.size_label.clone(),
                qty: l.qty,
                mark,
                line_total_minor: line_total(l),
                comp_minor: staff_comp(l),
            })
        })
        .collect())
}

/// Put `mark` on the line keyed `line_key`. A key no longer in the cart
/// refuses. Returns the lines (the marked line has a NEW key).
pub(crate) fn mark_staff(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
    mark: StoredStaffMark,
) -> CoreResult<Vec<CartLineView>> {
    let mut lines = load(store, ctx)?;
    let Some(l) = lines.iter_mut().find(|l| signature(l) == line_key) else {
        return Err(CoreError::Validation {
            field: "line".into(),
            detail: "that line is no longer in the cart".into(),
        });
    };
    // C15: never inside a combo; and a line never carries both a deal and a
    // staff comp (contract §1.2).
    if l.combo.is_some() {
        return Err(CoreError::Validation {
            field: "line".into(),
            detail: STAFF_DRINK_IN_COMBO.into(),
        });
    }
    if l.deal_cut > 0 {
        return Err(CoreError::Validation {
            field: "line".into(),
            detail: STAFF_DRINK_IN_DEAL.into(),
        });
    }
    l.staff_drink = Some(mark);
    let new_key = signature(l);
    save(store, ctx, &lines)?;
    rekey_line(store, ctx, line_key, &new_key)?;
    Ok(view(&lines))
}

/// A line's key says what the line is, so changing the line changes its key:
/// what is kept under the key (the cook's note, the deals it is in) follows.
/// Called once the changed line is saved.
fn rekey_line(store: &Store, ctx: Ctx<'_>, old: &str, new: &str) -> CoreResult<()> {
    if old == new {
        return Ok(());
    }
    let mut map = kitchen_notes_map(store, ctx)?;
    if let Some(note) = map.remove(old) {
        add_note(&mut map, new.to_string(), note);
        save_kitchen_notes_map(store, ctx, &map)?;
    }
    if food_key(old) == food_key(new) {
        // The kitchen had it under the old key: not asked for again.
        for of in [K_KITCHEN_SENT, K_KITCHEN_PAPER] {
            let mut had = kitchen_map(store, ctx, of)?;
            if let Some(qty) = had.remove(old) {
                *had.entry(new.to_string()).or_default() += qty;
                store.kv_put(&key_for(ctx, of), &serde_json::to_string(&had)?)?;
            }
        }
        let mut noted = notes_had(store, ctx)?;
        for notes in noted.values_mut() {
            if let Some(note) = notes.remove(old) {
                notes.entry(new.to_string()).or_insert(note);
            }
        }
        store.kv_put(
            &key_for(ctx, K_KITCHEN_NOTED),
            &serde_json::to_string(&noted)?,
        )?;
    }
    crate::deals::rekey(store, ctx, old, new)
}

/// A line's key without its staff-drink mark, which is about who pays: the
/// kitchen makes the same dish ([`config_signature`]).
fn food_key(key: &str) -> String {
    match key.rsplit_once("|staff:") {
        Some((food, id)) => format!("{food}{}", id.find('#').map_or("", |at| &id[at..])),
        None => key.to_string(),
    }
}

/// Two lines became one: what was written on either still counts.
fn add_note(notes: &mut HashMap<String, String>, key: String, note: String) {
    let there = notes.get(&key).filter(|n| **n != note).cloned();
    let both = crate::receipt::joined_notes(there.as_deref(), Some(&note));
    notes.insert(key, both.unwrap_or(note));
}

/// Change the note of a marked line. `false` when the line is not marked.
pub(crate) fn set_staff_note(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
    note: &str,
) -> CoreResult<bool> {
    let mut lines = load(store, ctx)?;
    let Some(m) = lines
        .iter_mut()
        .find(|l| signature(l) == line_key)
        .and_then(|l| l.staff_drink.as_mut())
    else {
        return Ok(false);
    };
    m.note = note.trim().to_string();
    save(store, ctx, &lines)?;
    Ok(true)
}

/// Take the mark off a line: it rings at its normal price again. If an
/// identical paid line already sits in the cart the two merge, as any two
/// identical lines do.
pub(crate) fn unmark_staff(
    store: &Store,
    ctx: Ctx<'_>,
    line_key: &str,
) -> CoreResult<Vec<CartLineView>> {
    let mut lines = load(store, ctx)?;
    if let Some(at) = lines
        .iter()
        .position(|l| signature(l) == line_key && l.staff_drink.is_some())
    {
        let mut l = lines.remove(at);
        l.staff_drink = None;
        let sig = signature(&l);
        match lines.iter_mut().find(|x| signature(x) == sig) {
            Some(x) => x.qty += l.qty,
            None => lines.insert(at.min(lines.len()), l),
        }
        save(store, ctx, &lines)?;
        rekey_line(store, ctx, line_key, &sig)?;
    }
    Ok(view(&lines))
}

/// Re-decide every mark of the context: `decide` answers, per marked line,
/// either the per-unit comp or why the mark must go. Dropped marks are
/// returned (line name + reason); nothing is written when nothing changed.
pub(crate) fn set_staff_comps(
    store: &Store,
    ctx: Ctx<'_>,
    mut decide: impl FnMut(&StaffCompLine<'_>) -> Result<i64, StaffMarkDrop>,
) -> CoreResult<Vec<(String, StaffMarkDrop)>> {
    let mut lines = load(store, ctx)?;
    let mut dropped = Vec::new();
    let mut rekeyed: Vec<(String, String)> = Vec::new();
    let mut changed = false;
    for l in lines.iter_mut() {
        let Some(mark) = l.staff_drink.clone() else {
            continue;
        };
        let verdict = if mark.approved_qty.is_some_and(|n| l.qty > n) {
            Err(StaffMarkDrop::OverApproved)
        } else {
            decide(&StaffCompLine { line: l })
        };
        match verdict {
            Ok(free) if free == mark.free_per_unit_minor => {}
            Ok(free) => {
                if let Some(m) = l.staff_drink.as_mut() {
                    m.free_per_unit_minor = free;
                }
                changed = true;
            }
            Err(why) => {
                let old = signature(l);
                l.staff_drink = None;
                rekeyed.push((old, signature(l)));
                dropped.push((l.name.clone(), why));
                changed = true;
            }
        }
    }
    if changed {
        // Two lines a dropped mark made identical merge, as everywhere else.
        let mut merged: Vec<StoredLine> = Vec::new();
        for l in lines {
            let sig = signature(&l);
            match merged.iter_mut().find(|x| signature(x) == sig) {
                Some(x) => x.qty += l.qty,
                None => merged.push(l),
            }
        }
        save(store, ctx, &merged)?;
        for (old, new) in rekeyed {
            rekey_line(store, ctx, &old, &new)?;
        }
    }
    Ok(dropped)
}

/// Take every mark off the context's lines for one reason (a cart that became
/// a table's bill). Returns the names of the lines that lost one.
pub(crate) fn strip_staff_marks(
    store: &Store,
    ctx: Ctx<'_>,
    why: StaffMarkDrop,
) -> CoreResult<Vec<(String, StaffMarkDrop)>> {
    set_staff_comps(store, ctx, |_| Err(why))
}

/// A stored line, opened just far enough for the comp rule's input builder.
pub(crate) struct StaffCompLine<'a> {
    line: &'a StoredLine,
}

impl StaffCompLine<'_> {
    pub fn item_id(&self) -> &str {
        &self.line.item_id
    }

    /// The comp rule's input for this line: madar-shared's
    /// `madar_catalog::staff::comp_input` (the server's builder) over this
    /// item's catalogue view — the sizes only when the line NAMES one, the
    /// attached required groups that are not swap groups, each option at its
    /// price with the branch's beside it, its default flag and whether it is
    /// on; the picks, optionals and quantity as the line carries them.
    ///
    /// The groups are the ones the server ships in the item's `pricing`
    /// (its own rows, so the till judges a staff drink on exactly the server's
    /// input). A server older than that sends none; the view then takes them
    /// from this till's mirror ([`legacy_comp_groups`]), as it always did.
    pub fn comp_input(
        &self,
        item: &menu::MenuItemView,
        addon_catalog: &[menu::AddonItemView],
        pricing: &PricingMirror,
        unified: Option<&[menu::UnifiedGroup]>,
        eligible: bool,
    ) -> crate::staff_comp::CompInput {
        // Counts stay the rule's `i32`; money is `i64` (madar-shared v0.27.0),
        // held to the same [0, i32::MAX] bounds as before (value-identical).
        let m = |v: i64| v.clamp(0, i32::MAX as i64) as i32;
        let money = |v: i64| v.clamp(0, i64::from(i32::MAX));
        let l = self.line;
        let mut view = pricing.view_for(item, addon_catalog);
        if view.item.groups.is_empty() {
            view.item.groups = legacy_comp_groups(item, addon_catalog, pricing, &view, unified);
        }
        let line = madar_catalog::staff::StaffLine {
            size_label: l.size_label.clone(),
            eligible,
            unit_price: money(l.unit_price_minor),
            picks: l
                .addons
                .iter()
                // A dose of nothing is not on the server's sale, unless an
                // optional one was asked for (a free line there too).
                .filter(|a| !a.is_unasked_zero_dose())
                .map(|a| crate::staff_comp::CompPick {
                    option_id: a.addon_item_id.clone(),
                    unit_price: money(a.price_modifier_minor),
                    quantity: m(a.qty),
                })
                .collect(),
            optionals_per_unit: money(l.optionals.iter().map(|o| o.price_minor).sum()),
            quantity: m(l.qty),
        };
        madar_catalog::staff::comp_input(&view.item, &line)
    }
}

/// An item's choice groups as this till's mirror knows them, for a server
/// that does not ship them in `pricing` (older than madar-shared v0.4.0). The
/// till's reading of those rows, as before: an option at the price the cart
/// rings it, never an item-private optional; a group holding a swap option
/// is a swap family; the legacy projection has no "default" flag (the rule
/// then takes the cheapest active option).
fn legacy_comp_groups(
    item: &menu::MenuItemView,
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
    view: &madar_catalog::CatalogView,
    unified: Option<&[menu::UnifiedGroup]>,
) -> Vec<madar_catalog::GroupView> {
    use madar_catalog::{GroupOption, GroupView};
    let flat = item_addons(item, addon_catalog, pricing);
    let rings_at = |id: &str, fallback: i64| {
        flat.iter()
            .find(|a| a.addon_item_id == id)
            .map(|a| a.charged_price_minor)
            .unwrap_or(fallback)
    };
    let is_swap_option = |id: &str| catalog_pricing::is_swap(view, id);
    match unified.filter(|u| !u.is_empty()) {
        Some(unified) => unified
            .iter()
            .filter(|g| !g.options.iter().any(|o| is_swap_option(&o.id)))
            .map(|g| GroupView {
                id: g.group_id.clone(),
                min: i64::from(g.min),
                is_required: g.is_required,
                effect: g.effect.clone(),
                legacy_type: g.legacy_addon_type.clone(),
                included: None,
                amount: None,
                options: g
                    .options
                    .iter()
                    .filter(|o| !is_private_optional(item, addon_catalog, &o.id))
                    .map(|o| GroupOption {
                        id: o.id.clone(),
                        price: rings_at(&o.id, o.price),
                        branch_price: None,
                        is_default: o.is_default,
                        is_active: o.is_available,
                    })
                    .collect(),
            })
            .collect(),
        None => item_modifier_groups(item, addon_catalog, pricing)
            .into_iter()
            .filter(|g| g.kind == ModifierGroupKind::Addon)
            .filter(|g| !g.options.iter().any(|o| is_swap_option(&o.id)))
            .map(|g| GroupView {
                id: g.group_id,
                min: i64::from(g.min_selections),
                is_required: g.is_required,
                effect: "adds".into(),
                legacy_type: g.addon_type,
                included: None,
                amount: None,
                options: g
                    .options
                    .into_iter()
                    .map(|o| GroupOption {
                        id: o.id,
                        price: o.charged_price_minor,
                        branch_price: None,
                        is_default: false,
                        is_active: true,
                    })
                    .collect(),
            })
            .collect(),
    }
}

// ── deals (a line's cut; `deals.rs` decides it) ──────────────────────────────

/// One cart line as a deal reads it (COMBOS_CONTRACT §5): only a plain line
/// takes part — never a combo, never a staff drink.
#[derive(Clone, Debug)]
pub(crate) struct DealCandidate {
    pub key: String,
    /// Its position in the cart (= its index in the order's `items[]`).
    pub index: usize,
    pub item_id: String,
    pub size_label: Option<String>,
    /// One unit at its size, no add-ons (a deal covers the item price only).
    pub unit_price_minor: i64,
    pub qty: i64,
    pub eligible: bool,
}

pub(crate) fn deal_candidates(store: &Store, ctx: Ctx<'_>) -> CoreResult<Vec<DealCandidate>> {
    Ok(load(store, ctx)?
        .iter()
        .enumerate()
        .map(|(index, l)| DealCandidate {
            key: signature(l),
            index,
            item_id: l.item_id.clone(),
            size_label: l.size_label.clone(),
            unit_price_minor: l.unit_price_minor,
            qty: l.qty,
            eligible: l.combo.is_none() && l.staff_drink.is_none(),
        })
        .collect())
}

/// Rewrite every line's deal cut: `cuts` maps a line key to (cut, deal name);
/// a line not named carries none. Nothing is written when nothing changed.
pub(crate) fn set_deal_cuts(
    store: &Store,
    ctx: Ctx<'_>,
    cuts: &HashMap<String, (i64, String)>,
) -> CoreResult<()> {
    let mut lines = load(store, ctx)?;
    let mut changed = false;
    for l in lines.iter_mut() {
        let (cut, name) = match cuts.get(&signature(l)) {
            Some((c, n)) => (*c, Some(n.clone())),
            None => (0, None),
        };
        if l.deal_cut != cut || l.deal_name != name {
            l.deal_cut = cut;
            l.deal_name = name;
            changed = true;
        }
    }
    if changed {
        save(store, ctx, &lines)?;
    }
    Ok(())
}

// ── cart payload (the wire shape a held order carries) ───────────────────────
//
// A held order stores the WHOLE working cart as one opaque JSON payload: the
// raw `StoredLine`s plus the selected discount. These functions are the only
// (de)serialization boundary, so a payload restores bit-identically on the
// device that parked it, across app versions.

/// Snapshot the current cart (lines + discount) as the held-order payload.
pub(crate) fn cart_payload(store: &Store, ctx: Ctx<'_>) -> CoreResult<serde_json::Value> {
    let lines = load(store, ctx)?;
    let m = meta(store, ctx)?;
    Ok(serde_json::json!({
        // Additive: who the order is for parks with it, so the resumed order
        // still names them (and earns them their points). Always written, so
        // a resume knows "nobody" from a payload that predates the key.
        "customer_id": m.customer_id,
        "customer_name": m.customer_name,
        "lines": serde_json::to_value(&lines)?,
        "discount_id": discount_id(store, ctx)?,
        // Additive: a hand-typed discount and its approval park with the cart.
        "discount_manual": manual_discount(store, ctx)?,
        "discount_approval": discount_approval(store, ctx)?,
        "note": note(store, ctx)?,
        // Additive: the deals applied on it park with it (`deals.rs`).
        "deals": crate::deals::apps_json(store, ctx),
        // Additive: the guest, covers and booking, and the cook's notes,
        // park with it. They lived only in the context's meta and
        // kitchen-note rows, so a resumed order came back without them and
        // the notes stayed behind on the next order rung there. (The
        // customer is fix/a1-customer's: `customer_id` / `customer_name`.)
        "meta": {
            "guest_name": m.guest_name,
            "covers": m.covers,
            "booking_id": m.booking_id,
            "dine_in": m.dine_in,
        },
        "kitchen_notes": kitchen_notes_map(store, ctx)?,
        "kitchen_note": kitchen_note(store, ctx)?,
        // Additive: a cart already sent to the kitchen parks with the key
        // its kitchen ticket is under and what it sent, so the resumed
        // order's sale takes that ticket over and never re-prints those chits.
        "kitchen_key": kitchen_key(store, ctx)?.map(|k| k.to_string()),
        "kitchen_sent": kitchen_map(store, ctx, K_KITCHEN_SENT)?,
        "kitchen_paper": kitchen_map(store, ctx, K_KITCHEN_PAPER)?,
        "kitchen_noted": notes_had(store, ctx)?,
        // Additive: its chit may still be printing.
        "kitchen_built": store.kv_get(&key_for(ctx, K_KITCHEN_BUILT))?,
        // Additive: the caller parks with their order.
        "phone_order": phone(store, ctx)?,
    }))
}

/// The order's guest, covers and booking a held-order payload carries, onto
/// the cart's meta it is resumed into. They belong to the table as much as
/// the order: the payload's value when it has one, else the table's stays.
pub(crate) fn apply_payload_meta(payload: &serde_json::Value, meta: &mut CartMeta) {
    let m = payload.get("meta");
    // The order's alone, never the table's: one parked without it goes the
    // cart's default way.
    meta.dine_in = m
        .and_then(|m| m.get("dine_in"))
        .and_then(serde_json::Value::as_bool);
    let text = |k: &str| {
        m.and_then(|m| m.get(k))
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
            .map(str::to_string)
    };
    if let Some(g) = text("guest_name") {
        meta.guest_name = Some(g);
    }
    if let Some(b) = text("booking_id") {
        meta.booking_id = Some(b);
    }
    if let Some(c) = m
        .and_then(|m| m.get("covers"))
        .and_then(|v| v.as_i64())
        .and_then(|c| i32::try_from(c).ok())
        .filter(|c| *c > 0)
    {
        meta.covers = Some(c);
    }
}

/// Replace the cart with a held-order payload (lines + discount). Malformed
/// lines are dropped defensively — a corrupt payload must not wedge the till.
/// Returns the restored cart view.
pub(crate) fn set_cart_payload(
    store: &Store,
    ctx: Ctx<'_>,
    payload: &serde_json::Value,
) -> CoreResult<Vec<CartLineView>> {
    let lines: Vec<StoredLine> = payload
        .get("lines")
        .cloned()
        .map(|v| serde_json::from_value(v).unwrap_or_default())
        .unwrap_or_default();
    match payload.get("discount_id").and_then(|v| v.as_str()) {
        Some(d) if !d.is_empty() => set_discount(store, ctx, d)?,
        _ => clear_discount(store, ctx)?,
    }
    if let Some(m) = payload
        .get("discount_manual")
        .and_then(|v| serde_json::from_value::<ManualDiscount>(v.clone()).ok())
    {
        set_manual_discount(store, ctx, &m)?;
    }
    if let Some(a) = payload
        .get("discount_approval")
        .and_then(|v| serde_json::from_value::<crate::approvals::ApprovalView>(v.clone()).ok())
    {
        set_discount_approval(store, ctx, Some(&a))?;
    }
    set_note(store, ctx, payload.get("note").and_then(|v| v.as_str()))?;
    crate::deals::restore_apps(store, ctx, payload.get("deals"))?;
    // The customer the order was parked with — and only theirs: a resumed
    // order never picks up whoever this context's empty cart was holding for
    // the next sale. A payload that predates the key was parked by a build
    // that never kept the customer (the spent cart dropped them), so it names
    // nobody (review A.1, S3).
    let s = |k: &str| payload.get(k).and_then(|v| v.as_str()).map(str::to_string);
    let mut m = meta(store, ctx)?;
    let customer_id = s("customer_id").filter(|c| !c.trim().is_empty());
    let customer_name = s("customer_name").filter(|_| customer_id.is_some());
    if (m.customer_id.as_ref(), m.customer_name.as_ref())
        != (customer_id.as_ref(), customer_name.as_ref())
    {
        m.customer_id = customer_id;
        m.customer_name = customer_name;
        set_meta(store, ctx, &m)?;
    }
    // The cook's notes come back with the order (none, from a payload parked
    // before it carried them — never the last order's left in this cart).
    let kitchen: HashMap<String, String> = payload
        .get("kitchen_notes")
        .and_then(|v| serde_json::from_value(v.clone()).ok())
        .unwrap_or_default();
    save_kitchen_notes_map(store, ctx, &kitchen)?;
    set_kitchen_note(
        store,
        ctx,
        payload.get("kitchen_note").and_then(|v| v.as_str()),
    )?;
    // Sent to the kitchen before it was parked: the same key and what went
    // (none, from a payload that predates them: a new order for the kitchen).
    let key = payload
        .get("kitchen_key")
        .and_then(|v| v.as_str())
        .and_then(|k| uuid::Uuid::parse_str(k).ok())
        .map(|k| k.to_string())
        .unwrap_or_default();
    store.kv_put(&key_for(ctx, K_KITCHEN_KEY), &key)?;
    for (name, of) in [
        ("kitchen_sent", K_KITCHEN_SENT),
        ("kitchen_paper", K_KITCHEN_PAPER),
    ] {
        let had: HashMap<String, i64> = payload
            .get(name)
            .and_then(|v| serde_json::from_value(v.clone()).ok())
            .unwrap_or_default();
        store.kv_put(&key_for(ctx, of), &serde_json::to_string(&had)?)?;
    }
    let noted: HashMap<String, Notes> = payload
        .get("kitchen_noted")
        .and_then(|v| serde_json::from_value(v.clone()).ok())
        .unwrap_or_default();
    store.kv_put(
        &key_for(ctx, K_KITCHEN_NOTED),
        &serde_json::to_string(&noted)?,
    )?;
    let built = payload.get("kitchen_built").and_then(|v| v.as_str());
    store.kv_put(&key_for(ctx, K_KITCHEN_BUILT), built.unwrap_or_default())?;
    // Its caller, or nobody: never the one this cart was last for.
    let caller = payload
        .get("phone_order")
        .and_then(|v| serde_json::from_value(v.clone()).ok());
    set_phone(store, ctx, caller.as_ref())?;
    // A held order is in the cart now: another order than whatever it held.
    bump_epoch(store, ctx)?;
    store.kv_put(&ctx_key(ctx, K_LAST_REMOVED)?, "[]")?; // a stale undo must not leak across orders
    save(store, ctx, &lines)?;
    settle_chit(store, ctx)?;
    Ok(view(&lines))
}

/// `(item_count, total_minor)` of a held-order payload — the strip/list badges,
/// computed without touching the live cart. The total is the cart's subtotal:
/// net of its deals and its staff drinks.
pub(crate) fn payload_counts(payload: &serde_json::Value) -> (i64, i64) {
    let lines: Vec<StoredLine> = payload
        .get("lines")
        .cloned()
        .map(|v| serde_json::from_value(v).unwrap_or_default())
        .unwrap_or_default();
    (
        lines.iter().map(|l| l.qty).sum(),
        sum_minor(
            lines
                .iter()
                .map(|l| line_total(l) - deal_cut(l) - staff_comp(l)),
        ),
    )
}

/// What bringing a resumed order to today's menu found on one line.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum Repriced {
    /// The line's price per unit moved since it was parked; it now rings at
    /// today's.
    Moved { name: String, was: i64, now: i64 },
    /// The item, its size or one of its choices is no longer sold: the line
    /// is kept exactly as parked (never dropped), for the teller to check.
    Gone { name: String },
}

/// Bring a resumed cart's lines to today's catalogue.
///
/// A parked order can sit for hours, or across a till close into the next
/// day, and its lines carried the prices of the moment they were added: a
/// menu change in between was charged at the old price with nobody the
/// wiser. Each plain line is resolved again from the catalogue with its own
/// selection — size, add-ons, dialled doses, optional fields, quantity —
/// exactly as adding it fresh would, and takes the new prices when its price
/// per unit moved. A line the menu can no longer make as parked keeps its
/// prices and is reported. Combo lines keep the figures they were quoted at
/// (their quote is the combo's own contract).
pub(crate) fn reprice_lines(
    store: &Store,
    ctx: Ctx<'_>,
    items: &[menu::MenuItemView],
    addon_catalog: &[menu::AddonItemView],
    pricing: &PricingMirror,
) -> CoreResult<Vec<Repriced>> {
    let mut lines = load(store, ctx)?;
    let mut found = Vec::new();
    let mut rekeyed: Vec<(String, String)> = Vec::new();
    for l in lines.iter_mut().filter(|l| l.combo.is_none()) {
        let gone = || Repriced::Gone {
            name: l.name.clone(),
        };
        // A switched-off item keeps its row on this till.
        let Some(item) = items.iter().find(|i| i.id == l.item_id && i.is_active) else {
            found.push(gone());
            continue;
        };
        // Asked here: the price rule falls back to another size's price.
        let size_gone = l.size_label.as_deref().is_some_and(|size| {
            !is_one_size(size) && !item.sizes.iter().any(|s| s.label == size && s.is_active)
        });
        let view = pricing.view_for(item, addon_catalog);
        if size_gone || madar_catalog::unit_price(&view.item, l.size_label.as_deref()).is_err() {
            found.push(gone());
            continue;
        }
        let (picks, doses) = resubmit(&addon_views(&l.addons));
        let optional_ids: Vec<String> = l
            .optionals
            .iter()
            .map(|o| o.optional_field_id.clone())
            .collect();
        let fresh = resolve_line_dosed(
            item,
            addon_catalog,
            pricing,
            l.size_label.clone(),
            &picks,
            &doses,
            &optional_ids,
            l.qty,
            l.notes.clone(),
        );
        // A choice the menu no longer sells would vanish from the line: the
        // order would change, not just its price. Kept as parked, and said.
        let keys = |x: &StoredLine| {
            let mut a: Vec<String> = x.addons.iter().map(|a| a.addon_item_id.clone()).collect();
            a.extend(x.optionals.iter().map(|o| o.optional_field_id.clone()));
            a.sort();
            a
        };
        if keys(&fresh) != keys(l) {
            found.push(gone());
            continue;
        }
        let per_unit = |x: &StoredLine| x.unit_price_minor + line_extras(x);
        let (was, now) = (per_unit(l), per_unit(&fresh));
        if was == now {
            continue;
        }
        let old_key = signature(l);
        l.unit_price_minor = fresh.unit_price_minor;
        l.addons = fresh.addons;
        l.optionals = fresh.optionals;
        let new_key = signature(l);
        if new_key != old_key {
            rekeyed.push((old_key, new_key));
        }
        found.push(Repriced::Moved {
            name: l.name.clone(),
            was,
            now,
        });
    }
    if found.iter().any(|f| matches!(f, Repriced::Moved { .. })) {
        save(store, ctx, &lines)?;
        for (old, new) in rekeyed {
            rekey_line(store, ctx, &old, &new)?;
        }
    }
    Ok(found)
}

// ── drafts (parked / held carts) ─────────────────────────────────────────────
//
// LEGACY drafts (the first format). Superseded by the `held` module (still
// device-local, but table-owning and attributed); these remain only so
// `held::migrate_legacy` can lift pre-existing parked carts into it.

#[derive(Serialize, Deserialize, Clone, Debug)]
struct StoredDraft {
    id: String,
    name: String,
    created_at: String,
    lines: Vec<StoredLine>,
}

/// A parked cart, summarized for the drafts list. `table_*` come from the
/// held-order model; `locked_by_other` is kept for older hosts and is never set
/// by a device-local queue (see `held::drafts`).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DraftView {
    pub id: String,
    pub name: String,
    pub item_count: i64,
    pub total_minor: i64,
    pub created_at: String,
    /// The floor table this held order owns, if any.
    pub table_id: Option<String>,
    pub table_label: Option<String>,
    /// True when ANOTHER till is editing this order right now (resume claim
    /// held elsewhere) — the chip renders locked and cannot be restored.
    pub locked_by_other: bool,
    /// Someone other than the signed-in person started this order (queue
    /// rule 2): the strip shows [`Self::created_by_name`] on it, and resuming
    /// it goes through `decide_draft_act`.
    pub by_other: bool,
    /// Who started it, when known.
    pub created_by_name: Option<String>,
}

/// The identity a cart is parked under: its free-text name (may be empty), the
/// draft it was restored from (a re-park keeps that draft), and when it was
/// started (the strip's order).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HeldParkInput {
    pub name: String,
    pub draft_id: Option<String>,
    pub started_at: Option<String>,
}

/// What `switch_to_draft` left in hand: the restored lines and the order's own
/// identity, so the host adopts it without a second read.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DraftSwitchView {
    pub lines: Vec<CartLineView>,
    /// The context now active — the draft's table, or `None` for the counter.
    pub table_id: Option<String>,
    pub table_label: Option<String>,
    pub name: String,
    pub created_at: String,
    /// A cart parked on the way asked for a table that was already taken; it
    /// parked without it.
    pub table_taken: bool,
    /// What the till must tell the teller about the resumed order, already in
    /// the till's language: prices that moved since it was parked (it now
    /// rings at today's), lines the menu can no longer make as parked. Empty
    /// when nothing changed.
    pub notices: Vec<String>,
}

fn load_drafts(store: &Store) -> CoreResult<Vec<StoredDraft>> {
    match store.kv_get(K_DRAFTS)? {
        Some(json) => Ok(serde_json::from_str(&json).unwrap_or_default()),
        None => Ok(Vec::new()),
    }
}
fn save_drafts(store: &Store, drafts: &[StoredDraft]) -> CoreResult<()> {
    store.kv_put(K_DRAFTS, &serde_json::to_string(drafts)?)
}

/// Park the current cart as a named draft and empty the cart. `id`/`now` are
/// host-supplied (the core stays free of clock/uuid). Errors if the cart is empty.
#[cfg_attr(not(test), allow(dead_code))] // legacy path: exercised by tests + kept for reference
pub(crate) fn hold(
    store: &Store,
    ctx: Ctx<'_>,
    id: String,
    name: String,
    now: String,
) -> CoreResult<()> {
    let lines = load(store, ctx)?;
    if lines.is_empty() {
        return Err(crate::error::CoreError::Validation {
            field: "cart".into(),
            detail: "cart is empty".into(),
        });
    }
    let mut drafts = load_drafts(store)?;
    drafts.push(StoredDraft {
        id,
        name,
        created_at: now,
        lines,
    });
    save_drafts(store, &drafts)?;
    clear(store, ctx)
}

/// The parked drafts, newest first.
#[cfg_attr(not(test), allow(dead_code))] // legacy path: exercised by tests + kept for reference
pub(crate) fn drafts(store: &Store) -> CoreResult<Vec<DraftView>> {
    let mut out: Vec<DraftView> = load_drafts(store)?
        .iter()
        .map(|d| DraftView {
            id: d.id.clone(),
            name: d.name.clone(),
            item_count: d.lines.iter().map(|l| l.qty).sum(),
            total_minor: sum_minor(d.lines.iter().map(line_total)),
            created_at: d.created_at.clone(),
            table_id: None,
            table_label: None,
            locked_by_other: false,
            by_other: false,
            created_by_name: None,
        })
        .collect();
    out.reverse();
    Ok(out)
}

/// Drain the LEGACY local drafts for migration into the held model: returns `(id, name, created_at, payload)` per draft and clears the
/// legacy key, so the lift happens exactly once.
pub(crate) fn take_legacy_drafts(
    store: &Store,
) -> CoreResult<Vec<(String, String, String, serde_json::Value)>> {
    let drafts = load_drafts(store)?;
    if drafts.is_empty() {
        return Ok(Vec::new());
    }
    let out = drafts
        .iter()
        .map(|d| {
            Ok((
                d.id.clone(),
                d.name.clone(),
                d.created_at.clone(),
                serde_json::json!({
                    "lines": serde_json::to_value(&d.lines)?,
                    "discount_id": serde_json::Value::Null,
                }),
            ))
        })
        .collect::<CoreResult<Vec<_>>>()?;
    save_drafts(store, &[])?;
    Ok(out)
}

/// Restore a draft into the cart (replacing any current lines) and drop it from
/// the drafts list. Returns the new cart view.
#[cfg_attr(not(test), allow(dead_code))] // legacy path: exercised by tests + kept for reference
pub(crate) fn restore_draft(
    store: &Store,
    ctx: Ctx<'_>,
    id: &str,
) -> CoreResult<Vec<CartLineView>> {
    let mut drafts = load_drafts(store)?;
    let Some(pos) = drafts.iter().position(|d| d.id == id) else {
        return Ok(view(&load(store, ctx)?));
    };
    let draft = drafts.remove(pos);
    save_drafts(store, &drafts)?;
    clear_discount(store, ctx)?;
    save(store, ctx, &draft.lines)?;
    Ok(view(&draft.lines))
}

/// Discard a parked draft without restoring it.
#[cfg_attr(not(test), allow(dead_code))] // legacy path: exercised by tests + kept for reference
pub(crate) fn discard_draft(store: &Store, id: &str) -> CoreResult<()> {
    let mut drafts = load_drafts(store)?;
    drafts.retain(|d| d.id != id);
    save_drafts(store, &drafts)
}

// ── discount ─────────────────────────────────────────────────────────────────

pub(crate) fn set_discount(store: &Store, ctx: Ctx<'_>, discount_id: &str) -> CoreResult<()> {
    store.kv_put(&ctx_key(ctx, K_DISCOUNT_MANUAL)?, "")?;
    store.kv_put(&ctx_key(ctx, K_DISCOUNT_APPROVAL)?, "")?;
    store.kv_put(&ctx_key(ctx, K_DISCOUNT)?, discount_id)
}
pub(crate) fn clear_discount(store: &Store, ctx: Ctx<'_>) -> CoreResult<()> {
    store.kv_put(&ctx_key(ctx, K_DISCOUNT_MANUAL)?, "")?;
    store.kv_put(&ctx_key(ctx, K_DISCOUNT_APPROVAL)?, "")?;
    store.kv_put(&ctx_key(ctx, K_DISCOUNT)?, "")
}

/// A discount typed by hand: an amount in minor units, or a percentage in
/// basis points (1250 = 12.5%). Order-level, like a preset.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) struct ManualDiscount {
    /// `manual_amount` | `manual_percent`
    pub kind: String,
    #[serde(default)]
    pub amount_minor: Option<i64>,
    #[serde(default)]
    pub percent_bps: Option<i64>,
}

/// Put a hand-typed discount on the cart (replacing any preset). Figures are
/// clamped: an amount is never negative, a percentage never over 100%.
pub(crate) fn set_manual_discount(
    store: &Store,
    ctx: Ctx<'_>,
    m: &ManualDiscount,
) -> CoreResult<()> {
    let m = ManualDiscount {
        kind: m.kind.clone(),
        amount_minor: m.amount_minor.map(|a| a.max(0)),
        percent_bps: m.percent_bps.map(|p| p.clamp(0, 10_000)),
    };
    store.kv_put(&ctx_key(ctx, K_DISCOUNT)?, "")?;
    store.kv_put(&ctx_key(ctx, K_DISCOUNT_APPROVAL)?, "")?;
    store.kv_put(
        &ctx_key(ctx, K_DISCOUNT_MANUAL)?,
        &serde_json::to_string(&m)?,
    )
}

/// The cart's hand-typed discount, if any.
pub(crate) fn manual_discount(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<ManualDiscount>> {
    Ok(store
        .kv_get(&ctx_key(ctx, K_DISCOUNT_MANUAL)?)?
        .filter(|s| !s.is_empty())
        .and_then(|s| serde_json::from_str(&s).ok()))
}

/// Keep (or with `None`, drop) the approval for the cart's discount.
pub(crate) fn set_discount_approval(
    store: &Store,
    ctx: Ctx<'_>,
    approval: Option<&crate::approvals::ApprovalView>,
) -> CoreResult<()> {
    let v = match approval {
        Some(a) => serde_json::to_string(a)?,
        None => String::new(),
    };
    store.kv_put(&ctx_key(ctx, K_DISCOUNT_APPROVAL)?, &v)
}

/// The approval kept for the cart's discount, if any.
pub(crate) fn discount_approval(
    store: &Store,
    ctx: Ctx<'_>,
) -> CoreResult<Option<crate::approvals::ApprovalView>> {
    Ok(store
        .kv_get(&ctx_key(ctx, K_DISCOUNT_APPROVAL)?)?
        .filter(|s| !s.is_empty())
        .and_then(|s| serde_json::from_str(&s).ok()))
}

/// Which discount act the cart carries — `preset`, `manual_amount` or
/// `manual_percent` — or `None`.
pub(crate) fn discount_act(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<String>> {
    if let Some(m) = manual_discount(store, ctx)? {
        return Ok(Some(m.kind));
    }
    Ok(match discount(store, ctx)? {
        (DiscountKind::None, _) => None,
        _ => Some("preset".into()),
    })
}
/// Set (or, with `None` / blank, clear) the order note of the cart in hand.
pub(crate) fn set_note(store: &Store, ctx: Ctx<'_>, note: Option<&str>) -> CoreResult<()> {
    let note = note.map(str::trim).unwrap_or("");
    store.kv_put(&ctx_key(ctx, K_NOTE)?, note)
}
/// The cart's order note, or `None` when blank.
pub(crate) fn note(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<String>> {
    Ok(store
        .kv_get(&ctx_key(ctx, K_NOTE)?)?
        .filter(|s| !s.trim().is_empty()))
}
/// The selected discount id, or `None`.
pub(crate) fn discount_id(store: &Store, ctx: Ctx<'_>) -> CoreResult<Option<String>> {
    Ok(store
        .kv_get(&ctx_key(ctx, K_DISCOUNT)?)?
        .filter(|s| !s.is_empty() && s != "null"))
}

/// Resolve the cart's selected discount → (kind, value) from the cached catalog.
/// Inactive / absent / unknown → no discount. The pricing engine then clamps it.
///
/// The stored value of a discount — a FRACTION for a percentage, minor units
/// for a fixed one.
///
/// Read `value_rate`, never `value`. `value` is the LEGACY spelling on the
/// wire: an integer, 0-100 for a percentage, kept because every till in the
/// field was generated against `integer` and a double there fails to
/// deserialise the whole object rather than reading as a small number.
/// Reading `value` as if it were the fraction charges 1400% instead of 14%.
///
/// The fallback is for a server that predates the split, not a preference:
/// if `value_rate` is absent, `value` still carries 0-100 and has to come
/// back down. A percentage is told apart by `dtype` here because we have it.
pub(crate) fn discount_rate(d: &models::Discount) -> f64 {
    if let Some(r) = d.value_rate {
        return r;
    }
    if d.dtype == "percentage" {
        d.value as f64 / 100.0
    } else {
        d.value as f64
    }
}

pub(crate) fn discount(store: &Store, ctx: Ctx<'_>) -> CoreResult<(DiscountKind, f64)> {
    if let Some(m) = manual_discount(store, ctx)? {
        return Ok(match (m.kind.as_str(), m.amount_minor, m.percent_bps) {
            ("manual_amount", Some(a), _) if a > 0 => (DiscountKind::Fixed, a as f64),
            ("manual_percent", _, Some(p)) if p > 0 => {
                (DiscountKind::Percentage, p as f64 / 10_000.0)
            }
            _ => (DiscountKind::None, 0.0),
        });
    }
    let id = match discount_id(store, ctx)? {
        Some(id) => id,
        None => return Ok((DiscountKind::None, 0.0)),
    };
    let raw: Vec<models::Discount> = match store.kv_get(menu::K_DISCOUNTS)? {
        Some(j) => serde_json::from_str(&j).unwrap_or_default(),
        None => Vec::new(),
    };
    match raw.iter().find(|d| d.id.to_string() == id && d.is_active) {
        Some(d) => Ok((kind_from_dtype(&d.dtype), discount_rate(d))),
        None => Ok((DiscountKind::None, 0.0)),
    }
}

fn kind_from_dtype(dtype: &str) -> DiscountKind {
    match dtype {
        "percentage" => DiscountKind::Percentage,
        "fixed" => DiscountKind::Fixed,
        _ => DiscountKind::None,
    }
}

/// Map a stored line to the pricing engine's `CartLine`s (the money input):
/// one for a plain line, one per part for a combo ([`bill_lines_of_view`]).
fn priced(l: &StoredLine) -> Vec<pricing::CartLine> {
    let v = view(std::slice::from_ref(l)).remove(0);
    let mut out = bill_lines_of_view(&v);
    if l.combo.is_none() {
        if let Some(first) = out.first_mut() {
            first.staff_comp_minor = staff_comp(l);
        }
    }
    out
}

/// Price the cart under `policy` via the pricing engine, applying the selected
/// discount before tax.
pub(crate) fn totals(
    store: &Store,
    ctx: Ctx<'_>,
    policy: &crate::tax::TaxPolicy,
) -> CoreResult<CartTotals> {
    totals_with_rewards(store, ctx, policy, &Default::default())
}

/// [`totals`] with loyalty rewards covering units of some lines (by cart
/// position): covered first, then the discount on what is left — the
/// Charge screen's hero, change and split all read this.
pub(crate) fn totals_with_rewards(
    store: &Store,
    ctx: Ctx<'_>,
    policy: &crate::tax::TaxPolicy,
    reward_units: &std::collections::HashMap<usize, i64>,
) -> CoreResult<CartTotals> {
    use rust_decimal::prelude::ToPrimitive;
    let lines = load(store, ctx)?;
    let item_count = lines.iter().map(|l| l.qty).sum();
    let (discount_kind, discount_value) = discount(store, ctx)?;
    let priced = pricing::price_cart(PriceCartInput {
        lines: lines
            .iter()
            .enumerate()
            .flat_map(|(i, l)| {
                let mut out = priced(l);
                // A reward covers units of a plain line only: never a staff
                // drink, a combo (C7) or a line in a deal.
                let rewardable = l.staff_drink.is_none() && l.combo.is_none() && deal_cut(l) == 0;
                if let (true, Some(line)) = (rewardable, out.first_mut()) {
                    if line.staff_comp_minor == 0 {
                        line.reward_units = reward_units.get(&i).copied().unwrap_or(0);
                    }
                }
                out
            })
            .collect(),
        discount_kind,
        discount_value,
        tax_rate: policy.tax_rate.to_f64().unwrap_or(0.0),
        tax_inclusive: policy.tax_inclusive,
        service_charge_rate: policy.service_charge_rate.to_f64().unwrap_or(0.0),
        service_charge_taxable: policy.service_charge_taxable,
        amount_tendered: None,
        cash_tip: 0,
    });
    Ok(CartTotals {
        item_count,
        subtotal_minor: priced.subtotal_minor,
        discount_minor: priced.discount_minor,
        tax_minor: priced.tax_minor,
        service_charge_minor: priced.service_charge_minor,
        total_minor: priced.total_minor,
    })
}

#[cfg(test)]
#[allow(dead_code)]
fn tax_policy_at(rate: f64) -> crate::tax::TaxPolicy {
    use std::str::FromStr;
    crate::tax::TaxPolicy {
        tax_rate: rust_decimal::Decimal::from_str(&rate.to_string()).unwrap(),
        ..Default::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store() -> Store {
        Store::open("").unwrap()
    }

    // ── Who the order is for (2026-12-13: a detach leaves nothing behind) ──

    #[test]
    fn taking_the_customer_off_leaves_nothing_of_them() {
        let on = with_customer(
            CartMeta::default(),
            Some(" c1 ".into()),
            Some(" Mona ".into()),
            None,
        );
        assert_eq!(
            (
                on.customer_id.as_deref(),
                on.customer_name.as_deref(),
                on.name.as_str()
            ),
            (Some("c1"), Some("Mona"), "Mona")
        );
        // Off: the id, the snapshot and the name their pick gave the order.
        let off = with_customer(on.clone(), None, None, None);
        assert_eq!(
            (off.customer_id, off.customer_name, off.name.as_str()),
            (None, None, "")
        );
        // A name typed since is the teller's, and stays.
        let typed = CartMeta {
            name: "Table by the door".into(),
            ..on.clone()
        };
        assert_eq!(
            with_customer(typed, None, None, None).name,
            "Table by the door"
        );
        // An order named before the snapshot was kept: the till's row says whose the name is.
        let legacy = CartMeta {
            name: "Omar".into(),
            customer_id: Some("c2".into()),
            ..CartMeta::default()
        };
        assert_eq!(
            with_customer(legacy.clone(), None, None, Some("Omar".into())).name,
            ""
        );
        assert_eq!(
            with_customer(legacy, None, None, None).name,
            "Omar",
            "unknown whose: the name stays"
        );
        // Nobody on the order: taking nobody off touches nothing.
        let named = CartMeta {
            name: "Omar".into(),
            ..CartMeta::default()
        };
        assert_eq!(
            with_customer(named, None, None, Some("Omar".into())).name,
            "Omar"
        );
        // Someone new replaces the old one, name and all; a nameless pick keeps the name.
        let other = with_customer(on.clone(), Some("c3".into()), Some("Sara".into()), None);
        assert_eq!(
            (other.customer_id.as_deref(), other.name.as_str()),
            (Some("c3"), "Sara")
        );
        let nameless = with_customer(on, Some("c4".into()), None, None);
        assert_eq!(
            (
                nameless.customer_id.as_deref(),
                nameless.customer_name,
                nameless.name.as_str()
            ),
            (Some("c4"), None, "Mona")
        );
    }

    /// A parked order keeps who it is for; resumed, it names them again and
    /// never inherits whoever the empty cart held for the next sale.
    #[test]
    fn a_parked_order_keeps_its_customer() {
        let s = store();
        add(&s, None, "latte", "Latte", 500).unwrap();
        set_meta(
            &s,
            None,
            &with_customer(
                CartMeta::default(),
                Some("c1".into()),
                Some("Mona".into()),
                None,
            ),
        )
        .unwrap();
        let parked = cart_payload(&s, None).unwrap();
        assert_eq!(
            (
                parked["customer_id"].as_str(),
                parked["customer_name"].as_str()
            ),
            (Some("c1"), Some("Mona"))
        );
        clear(&s, None).unwrap();
        // The empty cart now holds someone else for the next sale (a tap).
        set_meta(
            &s,
            None,
            &with_customer(
                CartMeta::default(),
                Some("c9".into()),
                Some("Tapped".into()),
                None,
            ),
        )
        .unwrap();
        set_cart_payload(&s, None, &parked).unwrap();
        let m = meta(&s, None).unwrap();
        assert_eq!(
            (m.customer_id.as_deref(), m.customer_name.as_deref()),
            (Some("c1"), Some("Mona"))
        );
        // Parked with nobody: resumed with nobody.
        clear(&s, None).unwrap();
        add(&s, None, "latte", "Latte", 500).unwrap();
        let nobody = cart_payload(&s, None).unwrap();
        set_meta(
            &s,
            None,
            &with_customer(CartMeta::default(), Some("c9".into()), None, None),
        )
        .unwrap();
        set_cart_payload(&s, None, &nobody).unwrap();
        assert_eq!(meta(&s, None).unwrap().customer_id, None);
        // A payload that predates the key was parked by a build that never
        // kept the customer: it names nobody, never the one the cart held.
        set_meta(
            &s,
            None,
            &with_customer(CartMeta::default(), Some("c9".into()), None, None),
        )
        .unwrap();
        set_cart_payload(&s, None, &serde_json::json!({"lines": []})).unwrap();
        assert_eq!(meta(&s, None).unwrap().customer_id, None);
    }

    /// Which order a cart holds moves when the cart is spent or a held order
    /// is put in it, and never with a pick or an edit: an Undo raised for one
    /// order can tell it is still looking at that order (review A.1, S2).
    #[test]
    fn the_order_count_moves_only_when_the_order_does() {
        let s = store();
        let e = |s: &Store| meta(s, None).unwrap().order_epoch.unwrap();
        let start = e(&s);
        set_meta(
            &s,
            None,
            &with_customer(
                CartMeta::default(),
                Some("c1".into()),
                Some("Mona".into()),
                None,
            ),
        )
        .unwrap();
        assert_eq!(
            e(&s),
            start,
            "a customer on an empty cart is the same (next) order"
        );
        add(&s, None, "latte", "Latte", 500).unwrap();
        add(&s, None, "latte", "Latte", 500).unwrap();
        assert_eq!(e(&s), start, "ringing is the same order");
        set_meta(
            &s,
            None,
            &CartMeta {
                order_epoch: Some(99),
                ..meta(&s, None).unwrap()
            },
        )
        .unwrap();
        assert_eq!(e(&s), start, "a host's copy never writes it");
        clear(&s, None).unwrap();
        let spent = e(&s);
        assert!(spent > start, "a spent cart holds the next order");
        clear(&s, None).unwrap();
        assert_eq!(e(&s), spent, "emptying an empty cart is no new order");
        let parked = serde_json::json!({"lines": [], "customer_id": null});
        set_cart_payload(&s, None, &parked).unwrap();
        assert!(
            e(&s) > spent,
            "a held order put in the cart is another order"
        );
        // Every context counts its own.
        let t = e(&s);
        add(&s, Some("t1"), "tea", "Tea", 300).unwrap();
        clear(&s, Some("t1")).unwrap();
        assert_eq!(e(&s), t);
    }

    // ── A line may never come to less than nothing (owner, 2026-09-18) ──

    fn neg_line(unit: i64, addon_delta: i64, optional: i64, qty: i64) -> StoredLine {
        StoredLine {
            item_id: "latte".into(),
            name: "Latte".into(),
            unit_price_minor: unit,
            qty,
            size_label: None,
            addons: vec![StoredAddon {
                addon_item_id: "a1".into(),
                name: "Odd".into(),
                price_modifier_minor: addon_delta,
                qty: 1,
                dose: None,
            }],
            optionals: vec![StoredOptional {
                optional_field_id: "o1".into(),
                name: "Odd".into(),
                price_minor: optional,
            }],
            notes: None,
            staff_drink: None,
            combo: None,
            deal_cut: 0,
            deal_name: None,
            dine_in: None,
        }
    }

    #[test]
    fn a_negative_unit_price_never_enters_the_cart() {
        let s = store();
        let err = add(&s, None, "latte", "Latte", -1000).unwrap_err();
        assert!(matches!(&err, CoreError::Validation { detail, .. }
            if detail.contains("less than nothing")));
        assert!(lines(&s, None).unwrap().is_empty());
    }

    #[test]
    fn a_modifier_priced_below_the_item_it_modifies_never_enters_the_cart() {
        // The one shape a swap delta's `.max(0)` does not cover: a plain addon
        // or an optional field whose stored price is itself below zero.
        let s = store();
        assert!(add_resolved(&s, None, neg_line(100, -500, 0, 1)).is_err());
        assert!(add_resolved(&s, None, neg_line(100, 0, -500, 1)).is_err());
        assert!(lines(&s, None).unwrap().is_empty());
    }

    #[test]
    fn a_line_that_lands_exactly_on_zero_is_allowed() {
        // Zero is a real bill (a fully covered reward, a free item); only
        // BELOW zero is refused.
        let s = store();
        assert!(add_resolved(&s, None, neg_line(500, -500, 0, 1)).is_ok());
        assert_eq!(lines(&s, None).unwrap().len(), 1);
    }

    #[test]
    fn editing_a_line_into_a_negative_one_is_refused_and_leaves_the_old_one() {
        let s = store();
        add_resolved(&s, None, neg_line(500, 0, 0, 1)).unwrap();
        let key = lines(&s, None).unwrap()[0].key.clone();
        assert!(replace_resolved(&s, None, &key, neg_line(100, -900, 0, 1)).is_err());
        let after = lines(&s, None).unwrap();
        assert_eq!(after.len(), 1);
        assert_eq!(after[0].line_total_minor, 500);
    }

    fn addon(id: &str, kind: &str, price: i64) -> menu::AddonItemView {
        menu::AddonItemView {
            id: id.into(),
            name: id.into(),
            addon_type: kind.into(),
            default_price_minor: price,
            is_active: true,
            ingredients: vec![],
        }
    }

    fn item() -> menu::MenuItemView {
        menu::MenuItemView {
            id: "latte".into(),
            name: "Latte".into(),
            description: None,
            category_id: None,
            base_price_minor: 5000,
            image_url: None,
            local_image_path: None,
            is_active: true,
            default_milk_addon_id: Some("oat".into()), // base milk = oat @1500
            allowed_addon_ids: vec![],
            // A real multi-size item: `base_price_minor` is the server's mirror
            // of the LOWEST size price, so Small must be 5000. An item with no
            // size of its own is modelled by `sizes: vec![]` (the legacy
            // projection hides the `one_size` row), and then base_price IS its
            // one price — see `a_sizeless_item_charges_its_own_price`.
            sizes: vec![
                menu::ItemSizeView {
                    id: "sm".into(),
                    label: "Small".into(),
                    price_minor: 5000,
                    is_active: true,
                },
                menu::ItemSizeView {
                    id: "lg".into(),
                    label: "Large".into(),
                    price_minor: 6000,
                    is_active: true,
                },
            ],
            addon_slots: vec![],
            optional_fields: vec![menu::OptionalFieldView {
                id: "van".into(),
                name: "Vanilla".into(),
                price_minor: 300,
                is_active: true,
                ingredient_name: None,
                ingredient_unit: None,
                quantity_used: None,
                org_ingredient_id: None,
            }],
            // The recipe's milk is oat: the milk every swap is charged over
            // (the server's rule — the recipe's ingredient, not a flag).
            recipes: vec![menu::RecipeLineView {
                ingredient_name: "Oat milk".into(),
                quantity: 200.0,
                unit: "ml".into(),
                size_label: None,
                category: "milk".into(),
                org_ingredient_id: Some("ing-oat".into()),
            }],
            recipe_steps: vec![],
            kind: "item".into(),
        }
    }

    fn milk(id: &str, price: i64) -> menu::AddonItemView {
        let mut a = addon(id, "milk_type", price);
        a.ingredients = vec![menu::AddonIngredientView {
            ingredient_name: format!("{id} milk"),
            unit: "ml".into(),
            quantity: 200.0,
            org_ingredient_id: Some(format!("ing-{id}")),
        }];
        a
    }

    fn catalog() -> Vec<menu::AddonItemView> {
        vec![
            milk("oat", 1500),           // the recipe's milk: the base
            milk("almond", 2000),        // swap → delta 500
            milk("whole", 0),            // downgrade → 0
            addon("shot", "extra", 800), // additive → full
        ]
    }

    /// Two groups can each offer an option for the recipe's bean (Coffee
    /// Beans' "Colombian", Espresso Beans' "Colombian Espresso"). Each group
    /// preselects ITS OWN match — not the catalog's first, which the other
    /// group doesn't carry.
    #[test]
    fn swap_default_picks_the_match_this_group_offers() {
        let bean = |id: &str| {
            let mut a = addon(id, "coffee_type", 0);
            a.ingredients = vec![menu::AddonIngredientView {
                ingredient_name: "Colombian Espresso".into(),
                unit: "g".into(),
                quantity: 18.0,
                org_ingredient_id: Some("ing-col".into()),
            }];
            a
        };
        let catalog = vec![bean("colombian"), bean("colombian-espresso")];
        let mut espresso = item();
        espresso.recipes = vec![menu::RecipeLineView {
            ingredient_name: "Colombian Espresso".into(),
            quantity: 18.0,
            unit: "g".into(),
            size_label: None,
            category: "coffee_bean".into(),
            org_ingredient_id: Some("ing-col".into()),
        }];
        // The recipe's own choice is madar-catalog's (the server's): an option
        // whose ingredient IS the recipe's, charged nothing.
        let view = crate::catalog_pricing::PricingMirror::default().view_for(&espresso, &catalog);
        let offered = ["colombian-espresso", "decaf"];
        assert_eq!(
            crate::catalog_pricing::recipe_choice_in(&view, offered),
            Some("colombian-espresso".to_string())
        );
        let none: [&str; 1] = ["decaf"];
        assert_eq!(crate::catalog_pricing::recipe_choice_in(&view, none), None);

        // Both options in ONE group carry the bean: the GROUP's order decides
        // (the unified wire sends options by `sort`, then name), not the addon
        // catalog's arbitrary row order.
        let both = ["colombian-espresso", "colombian"];
        assert_eq!(
            crate::catalog_pricing::recipe_choice_in(&view, both),
            Some("colombian-espresso".to_string())
        );
    }

    fn names(v: &[CartLineView]) -> Vec<String> {
        v.iter().map(|l| format!("{}x{}", l.name, l.qty)).collect()
    }

    /// Every table and the counter keep their own cart; nothing is "active".
    #[test]
    fn each_context_keeps_its_own_cart() {
        let s = store();
        let (t1, t2) = (Some("t1"), Some("t2"));
        add(&s, None, "c", "Cookie", 300).unwrap();
        add(&s, t1, "a", "Latte", 5000).unwrap();
        add(&s, t1, "a", "Latte", 5000).unwrap();
        add(&s, t1, "b", "Mocha", 4000).unwrap();
        set_discount(&s, t1, "d1").unwrap();
        set_note(&s, t1, Some("window")).unwrap();

        // T2: empty, and no T1 discount / note leaks in.
        assert!(lines(&s, t2).unwrap().is_empty());
        assert_eq!(discount_id(&s, t2).unwrap(), None);
        assert_eq!(note(&s, t2).unwrap(), None);
        assert_eq!(note(&s, None).unwrap(), None);

        // Takeaway untouched; an empty-string context is takeaway.
        assert_eq!(names(&lines(&s, None).unwrap()), vec!["Cookiex1"]);
        assert_eq!(names(&lines(&s, Some("")).unwrap()), vec!["Cookiex1"]);
        assert_eq!(discount_id(&s, None).unwrap(), None);

        // qty / remove / undo act on their context only.
        set_qty(&s, None, "c", 3).unwrap();
        assert_eq!(names(&lines(&s, t1).unwrap()), vec!["Lattex2", "Mochax1"]);
        remove(&s, t1, "b").unwrap();
        assert!(restore_last_removed(&s, None).unwrap().len() == 1); // no stash here
        assert_eq!(
            names(&restore_last_removed(&s, t1).unwrap()),
            vec!["Lattex2", "Mochax1"]
        );
        assert_eq!(names(&lines(&s, None).unwrap()), vec!["Cookiex3"]);
        assert_eq!(cart_payload(&s, t1).unwrap()["discount_id"], "d1");

        // Firing T1 clears only T1.
        clear(&s, t1).unwrap();
        assert!(lines(&s, t1).unwrap().is_empty());
        assert_eq!(discount_id(&s, t1).unwrap(), None);
        assert_eq!(names(&lines(&s, None).unwrap()), vec!["Cookiex3"]);
    }

    /// Meta lives per context, survives a reopen of the same db, and is
    /// forgotten when that cart is spent.
    #[test]
    fn meta_is_per_context_and_persists() {
        let dir = std::env::temp_dir().join(format!("cartmeta-{}", uuid::Uuid::new_v4()));
        let path = dir.to_string_lossy().to_string();
        {
            let s = Store::open(&path).unwrap();
            s.kv_put(K_LEGACY_CONTEXT, "t1").unwrap();
            add(&s, None, "c", "Cookie", 300).unwrap();
            add(&s, Some("t1"), "a", "Latte", 5000).unwrap();
            let m = CartMeta {
                name: "Sara".into(),
                draft_id: Some("d9".into()),
                booking_id: Some("b1".into()),
                table_label: Some("T1".into()),
                guest_name: Some("Sara".into()),
                started_at: Some("2026-09-13T10:00:00Z".into()),
                covers: Some(4),
                customer_id: Some("c1".into()),
                customer_name: None,
                dine_in: Some(false),
                order_epoch: None,
            };
            set_meta(&s, Some("t1"), &m).unwrap();
            set_meta(
                &s,
                None,
                &CartMeta {
                    name: "Walk-in".into(),
                    ..Default::default()
                },
            )
            .unwrap();
        }
        let s = Store::open(&path).unwrap();
        forget_legacy_context(&s).unwrap();
        assert_eq!(s.kv_get(K_LEGACY_CONTEXT).unwrap(), None);
        assert_eq!(names(&lines(&s, None).unwrap()), vec!["Cookiex1"]);
        assert_eq!(names(&lines(&s, Some("t1")).unwrap()), vec!["Lattex1"]);
        assert_eq!(meta(&s, Some("t1")).unwrap().covers, Some(4));
        assert_eq!(
            meta(&s, Some("t1")).unwrap().draft_id.as_deref(),
            Some("d9")
        );
        assert_eq!(meta(&s, None).unwrap().name, "Walk-in");
        assert_eq!(
            meta(&s, Some("t2")).unwrap().without_epoch(),
            CartMeta::default()
        );
        assert_eq!(
            table_contexts_with_lines(&s).unwrap(),
            vec!["t1".to_string()]
        );
        clear(&s, Some("t1")).unwrap();
        assert_eq!(
            meta(&s, Some("t1")).unwrap().without_epoch(),
            CartMeta::default()
        );
        assert_eq!(meta(&s, None).unwrap().name, "Walk-in");
        let _ = std::fs::remove_file(&path);
    }

    /// Sign-out / shift close empties every context and its meta.
    #[test]
    fn clear_all_empties_every_context() {
        let s = store();
        add(&s, None, "c", "Cookie", 300).unwrap();
        add(&s, Some("t1"), "a", "Latte", 5000).unwrap();
        set_meta(
            &s,
            Some("t1"),
            &CartMeta {
                name: "x".into(),
                ..Default::default()
            },
        )
        .unwrap();
        clear_all(&s).unwrap();
        assert!(lines(&s, None).unwrap().is_empty());
        assert!(lines(&s, Some("t1")).unwrap().is_empty());
        assert_eq!(
            meta(&s, Some("t1")).unwrap().without_epoch(),
            CartMeta::default()
        );
    }
    #[test]
    fn add_merges_and_appends() {
        let s = store();
        assert!(lines(&s, None).unwrap().is_empty());
        add(&s, None, "a", "Latte", 5000).unwrap();
        let v = add(&s, None, "a", "Latte", 5000).unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 2);
        assert_eq!(v[0].line_total_minor, 10_000);
        assert_eq!(v[0].key, "a"); // option-less → key is item_id
        let v = add(&s, None, "b", "Tea", 3000).unwrap();
        assert_eq!(v.len(), 2);
    }

    #[test]
    fn set_qty_and_remove_by_key() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        let v = set_qty(&s, None, "a", 4).unwrap();
        assert_eq!(v[0].qty, 4);
        assert!(set_qty(&s, None, "a", 0).unwrap().is_empty());
        add(&s, None, "a", "Latte", 5000).unwrap();
        assert!(remove(&s, None, "a").unwrap().is_empty());
    }

    #[test]
    fn resolve_line_prices_size_swap_additive_and_optionals() {
        // Large(6000) + almond(milk swap: 2000-1500=500) + 2×shot(additive 800)
        // + vanilla optional(300), qty 2.
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[
                AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                },
                AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: 2,
                },
            ],
            &["van".into()],
            2,
            None,
        );
        assert_eq!(line.unit_price_minor, 6000);
        assert_eq!(line.addons.len(), 2);
        let almond = line
            .addons
            .iter()
            .find(|a| a.addon_item_id == "almond")
            .unwrap();
        assert_eq!(almond.price_modifier_minor, 500); // swap delta over oat base
        let shot = line
            .addons
            .iter()
            .find(|a| a.addon_item_id == "shot")
            .unwrap();
        assert_eq!(shot.price_modifier_minor, 800); // additive: full
        assert_eq!(shot.qty, 2);
        assert_eq!(line.optionals[0].price_minor, 300);
        // line unit = 6000 + (500*1 + 800*2) + 300 = 8400 ; ×2 = 16800
        assert_eq!(line_total(&line), 16_800);
    }

    #[test]
    fn milk_downgrade_is_free_not_negative() {
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[AddonSelection {
                addon_item_id: "whole".into(),
                qty: 1,
            }],
            &[],
            1,
            None,
        );
        // whole(0) - oat base(1500) = -1500 → clamped to 0.
        assert_eq!(line.addons[0].price_modifier_minor, 0);
        assert_eq!(line.unit_price_minor, 5000); // no size → base
    }

    #[test]
    fn no_milk_base_treats_swap_as_full() {
        let mut it = item();
        it.recipes.clear(); // no milk in the recipe → a milk swap charges full
        let line = resolve_line(
            &it,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[AddonSelection {
                addon_item_id: "almond".into(),
                qty: 1,
            }],
            &[],
            1,
            None,
        );
        assert_eq!(line.addons[0].price_modifier_minor, 2000);
    }

    fn coffee(id: &str, price: i64, ing: &str) -> menu::AddonItemView {
        menu::AddonItemView {
            id: id.into(),
            name: id.into(),
            addon_type: "coffee_type".into(),
            default_price_minor: price,
            is_active: true,
            ingredients: vec![menu::AddonIngredientView {
                ingredient_name: ing.into(),
                unit: "g".into(),
                quantity: 18.0,
                org_ingredient_id: Some(ing.into()),
            }],
        }
    }

    #[test]
    fn coffee_swap_charges_delta_over_recipe_base_not_full() {
        // The item's recipe uses the house bean; its coffee_type addon (1200) is the
        // DEFAULT. Swapping to a single-origin bean (1800) costs the delta 600 — not
        // the full 1800 (the POS bug) — and re-selecting the house bean costs 0.
        let mut it = item();
        it.recipes = vec![menu::RecipeLineView {
            ingredient_name: "House Bean".into(),
            quantity: 18.0,
            unit: "g".into(),
            size_label: None,
            category: "coffee_bean".into(),
            org_ingredient_id: Some("bean-house".into()),
        }];
        let catalog = vec![
            coffee("house", 1200, "bean-house"),
            coffee("single", 1800, "bean-single"),
        ];

        let line = resolve_line(
            &it,
            &catalog,
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[AddonSelection {
                addon_item_id: "single".into(),
                qty: 1,
            }],
            &[],
            1,
            None,
        );
        assert_eq!(
            line.addons[0].price_modifier_minor, 600,
            "coffee swap = 1800 - 1200 base"
        );

        let line = resolve_line(
            &it,
            &catalog,
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[AddonSelection {
                addon_item_id: "house".into(),
                qty: 1,
            }],
            &[],
            1,
            None,
        );
        assert_eq!(
            line.addons[0].price_modifier_minor, 0,
            "re-selecting the default coffee is free"
        );
    }

    #[test]
    fn coffee_swap_without_recipe_base_falls_back_to_full() {
        // No coffee_bean recipe line → no base derivable → full price (best-effort).
        let line = resolve_line(
            &item(),
            &[coffee("single", 1800, "bean-single")],
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[AddonSelection {
                addon_item_id: "single".into(),
                qty: 1,
            }],
            &[],
            1,
            None,
        );
        assert_eq!(line.addons[0].price_modifier_minor, 1800);
    }

    #[test]
    fn configured_lines_merge_only_when_identical() {
        let s = store();
        let mk = |milk: &str| {
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                Some("Large".into()),
                &[AddonSelection {
                    addon_item_id: milk.into(),
                    qty: 1,
                }],
                &[],
                1,
                None,
            )
        };
        add_resolved(&s, None, mk("almond")).unwrap();
        let v = add_resolved(&s, None, mk("almond")).unwrap(); // same config → merge
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 2);
        let v = add_resolved(&s, None, mk("whole")).unwrap(); // different milk → new line
        assert_eq!(v.len(), 2);
        // qty + remove by the configured key.
        let key = v[0].key.clone();
        assert!(key.contains("latte|Large"));
        let v = set_qty(&s, None, &key, 5).unwrap();
        assert_eq!(v.iter().find(|l| l.key == key).unwrap().qty, 5);
    }

    fn configured(milk: &str, qty: i64) -> StoredLine {
        resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[AddonSelection {
                addon_item_id: milk.into(),
                qty: 1,
            }],
            &[],
            qty,
            None,
        )
    }

    /// An edit replaces the line where it stood, in one write.
    #[test]
    fn replace_swaps_the_line_in_place() {
        let s = store();
        add(&s, None, "tea", "Tea", 2000).unwrap();
        let v = add_resolved(&s, None, configured("almond", 1)).unwrap();
        add(&s, None, "cake", "Cake", 3000).unwrap();
        let key = v[1].key.clone();
        let v = replace_resolved(&s, None, &key, configured("whole", 2)).unwrap();
        assert_eq!(names(&v), vec!["Teax1", "Lattex2", "Cakex1"]);
        assert!(v[1].key.contains("whole"), "the new milk: {}", v[1].key);
        assert!(!v.iter().any(|l| l.key == key), "the old line is gone");
    }

    /// Dine in or takeaway per line: a line that says its own way keeps its
    /// place and gets its own key, so the same drink rung again is a second
    /// line going the cart's way; saying the same for both merges them; an
    /// edit keeps the line's way; flipping the cart's switch clears them all.
    #[test]
    fn a_line_says_its_own_dine_in_and_the_same_drink_can_go_both_ways() {
        let s = store();
        add(&s, None, "tea", "Tea", 2000).unwrap();
        let v = add(&s, None, "cake", "Cake", 3000).unwrap();
        assert!(v.iter().all(|l| l.dine_in.is_none()));
        let v = set_line_dine_in(&s, None, "tea", Some(true)).unwrap();
        assert_eq!(names(&v), vec!["Teax1", "Cakex1"]);
        assert_eq!((v[0].key.as_str(), v[0].dine_in), ("tea#in", Some(true)));
        // The same tea again: a second line, going the cart's way.
        let v = add(&s, None, "tea", "Tea", 2000).unwrap();
        assert_eq!(names(&v), vec!["Teax1", "Cakex1", "Teax1"]);
        assert_eq!(v[2].dine_in, None);
        // The wire: only the line that said so carries a mode.
        let wire = crate::checkout::lines_to_wire_items(&v).unwrap();
        assert_eq!(wire[0].service_mode, Some(Some("dine_in".to_string())));
        assert_eq!(wire[2].service_mode, None);
        // It also going in: one line of two.
        let v = set_line_dine_in(&s, None, "tea", Some(true)).unwrap();
        assert_eq!(names(&v), vec!["Teax2", "Cakex1"]);
        // "Takeaway" said outright is its own way too.
        let v = set_line_dine_in(&s, None, "cake", Some(false)).unwrap();
        assert_eq!((v[1].key.as_str(), v[1].dine_in), ("cake#out", Some(false)));
        // A line that is gone refuses.
        assert!(matches!(
            set_line_dine_in(&s, None, "tea", None),
            Err(CoreError::Validation { .. })
        ));
        // An edit keeps the line's way.
        let v = add_resolved(&s, None, configured("almond", 1)).unwrap();
        let key = v[2].key.clone();
        let v = set_line_dine_in(&s, None, &key, Some(true)).unwrap();
        let v = replace_resolved(&s, None, &v[2].key.clone(), configured("whole", 1)).unwrap();
        assert_eq!(v[2].dine_in, Some(true));
        assert!(v[2].key.ends_with("#in"), "{}", v[2].key);
        // The cart's own switch flipped: every line goes its way again.
        add(&s, None, "tea", "Tea", 2000).unwrap();
        let v = clear_line_modes(&s, None).unwrap();
        assert!(v.iter().all(|l| l.dine_in.is_none()));
        assert_eq!(names(&v), vec!["Teax3", "Cakex1", "Lattex1"]);
        // A stored cart from before this reads as before.
        let old: StoredLine = serde_json::from_str(
            r#"{"item_id":"tea","name":"Tea","unit_price_minor":2000,"qty":1}"#,
        )
        .unwrap();
        assert_eq!((old.dine_in, signature(&old)), (None, "tea".to_string()));
    }

    /// The bug: a failed edit used to delete the line. A key the cart no longer
    /// holds refuses and leaves every line exactly as it was.
    #[test]
    fn replace_of_a_missing_line_refuses_and_keeps_the_cart() {
        let s = store();
        let before = add_resolved(&s, None, configured("almond", 1)).unwrap();
        let err = replace_resolved(&s, None, "not-a-key", configured("whole", 1));
        assert!(matches!(err, Err(CoreError::Validation { .. })));
        assert_eq!(lines(&s, None).unwrap(), before);
    }

    /// An edit that makes a line identical to another one merges, like an add.
    #[test]
    fn replace_into_an_identical_line_merges() {
        let s = store();
        add_resolved(&s, None, configured("whole", 1)).unwrap();
        let v = add_resolved(&s, None, configured("almond", 1)).unwrap();
        let almond = v.iter().find(|l| l.key.contains("almond")).unwrap();
        let v = replace_resolved(&s, None, &almond.key.clone(), configured("whole", 3)).unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 4);
    }

    /// The sheet's figure is the cart's figure, swap collapse included.
    #[test]
    fn preview_matches_what_the_cart_charges() {
        let s = store();
        // The recipe's oat AND a picked almond: the core keeps one milk.
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[
                AddonSelection {
                    addon_item_id: "oat".into(),
                    qty: 1,
                },
                AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                },
            ],
            &["van".into()],
            2,
            None,
        );
        let p = preview_line(&line, 5000);
        let v = add_resolved(&s, None, line).unwrap();
        assert_eq!(p.line_total_minor, v[0].line_total_minor);
        assert_eq!(p.extras_minor, 500 + 300);
        assert_eq!(p.unit_total_minor, 6000 + 800);
        assert_eq!(p.line_total_minor, 13_600);
    }

    fn configured_preview(size: Option<&str>, qty: i64) -> LinePreviewView {
        preview_configured(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            size.map(str::to_string),
            &[
                AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                },
                AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: 2,
                },
            ],
            &[],
            &["van".into()],
            qty,
        )
    }

    /// The item sheet's summary line is the cart line's words — the size,
    /// each add-on (`×n` past one), each optional field, in that order — each
    /// word tagged with what it names so the sheet can find its group.
    #[test]
    fn preview_summary_is_the_cart_lines_words() {
        let p = configured_preview(Some("Large"), 1);
        let words: Vec<(&str, &str, &str)> = p
            .summary
            .iter()
            .map(|w| (w.kind.as_str(), w.ref_id.as_str(), w.text.as_str()))
            .collect();
        assert_eq!(
            words,
            [
                ("size", "Large", "Large"),
                ("addon", "almond", "almond"),
                ("addon", "shot", "shot ×2"),
                ("optional", "van", "Vanilla"),
            ]
        );
        // The very words the cart line shows once the line is added.
        let s = store();
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[
                AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                },
                AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: 2,
                },
            ],
            &["van".into()],
            1,
            None,
        );
        let v = add_resolved(&s, None, line).unwrap();
        assert_eq!(line_words(&v[0]), p.summary);
        // No size: no size word.
        let p = configured_preview(None, 1);
        assert_eq!(p.summary[0].kind, "addon");
    }

    /// The footer's breakdown: the from price, what the size adds, each PAID
    /// option per unit — adding up to the unit total, times the quantity to
    /// the line. Free options (the recipe's own milk, a downgrade) are not
    /// rows.
    #[test]
    fn preview_breakdown_adds_up_to_the_unit_and_the_line() {
        let p = configured_preview(Some("Large"), 3);
        assert_eq!(p.base_minor, 5000); // the from price: Small
        assert_eq!(p.size_label.as_deref(), Some("Large"));
        assert_eq!(p.size_delta_minor, 1000);
        let rows: Vec<(&str, i64)> = p
            .paid
            .iter()
            .map(|r| (r.text.as_str(), r.amount_minor))
            .collect();
        assert_eq!(rows, [("almond", 500), ("shot ×2", 1600), ("Vanilla", 300)]);
        let sum =
            p.base_minor + p.size_delta_minor + p.paid.iter().map(|r| r.amount_minor).sum::<i64>();
        assert_eq!(sum, p.unit_total_minor);
        assert_eq!(p.unit_total_minor, 8400);
        assert_eq!(p.qty, 3);
        assert_eq!(p.unit_total_minor * p.qty, p.line_total_minor);
        assert_eq!(p.extras_minor, 2400);

        // A free choice is a word but not a price row.
        let free = preview_configured(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[AddonSelection {
                addon_item_id: "whole".into(),
                qty: 1,
            }],
            &[],
            &[],
            1,
        );
        assert_eq!(free.summary.len(), 1);
        assert!(free.paid.is_empty());
        assert_eq!(free.size_delta_minor, 0);
        assert_eq!(free.base_minor, free.unit_total_minor);
    }

    #[test]
    fn totals_include_addon_and_optional_money() {
        let s = store();
        // base 5000 + almond(500) + vanilla(300) = 5800, qty 2 → 11600 subtotal.
        add_resolved(
            &s,
            None,
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                }],
                &["van".into()],
                2,
                None,
            ),
        )
        .unwrap();
        let t = totals(&s, None, &tax_policy_at(0.14)).unwrap();
        assert_eq!(t.item_count, 2);
        assert_eq!(t.subtotal_minor, 11_600);
        assert_eq!(t.tax_minor, 1624); // round(11600 * 0.14)
        assert_eq!(t.total_minor, 13_224);
    }

    #[test]
    fn modifier_groups_project_slots_types_and_optionals() {
        // A configured milk slot (required, exactly one) + an allowlist limited to
        // oat/almond/shot. Expect: [slot milk (oat, almond)], [type:extra (shot)],
        // [optionals (vanilla)] — with charged prices identical to the flat sheet.
        let mut it = item();
        it.addon_slots = vec![menu::AddonSlotView {
            id: "slot-milk".into(),
            label: Some("Milk".into()),
            addon_type: "milk_type".into(),
            is_required: true,
            min_selections: 1,
            max_selections: Some(1),
        }];
        it.allowed_addon_ids = vec!["oat".into(), "almond".into(), "shot".into()];
        let groups = item_modifier_groups(
            &it,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
        );
        assert_eq!(groups.len(), 3);

        let milk = &groups[0];
        assert_eq!(milk.group_id, "slot-milk");
        assert_eq!(milk.name, "Milk");
        assert_eq!(
            (milk.is_required, milk.min_selections, milk.max_selections),
            (true, 1, Some(1))
        );
        let ids: Vec<&str> = milk.options.iter().map(|o| o.id.as_str()).collect();
        assert_eq!(ids, ["oat", "almond"], "allowlist filters 'whole' out");

        // Grouped charged prices == flat-sheet charged prices (same swap rules) —
        // the grouped view must be money-identical to the parity-proven flat path.
        let flat = item_addons(
            &it,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
        );
        for o in groups
            .iter()
            .filter(|g| g.kind == ModifierGroupKind::Addon)
            .flat_map(|g| &g.options)
        {
            let f = flat.iter().find(|a| a.addon_item_id == o.id).unwrap();
            assert_eq!(
                o.charged_price_minor, f.charged_price_minor,
                "option {}",
                o.id
            );
        }

        let extra = &groups[1];
        assert_eq!(extra.group_id, "type:extra");
        assert_eq!(extra.options.len(), 1);
        assert_eq!(extra.options[0].id, "shot");
        assert_eq!(extra.options[0].charged_price_minor, 800);

        let opts = &groups[2];
        assert_eq!(opts.kind, ModifierGroupKind::Optional);
        assert_eq!(opts.options[0].id, "van");
        assert_eq!(opts.options[0].charged_price_minor, 300);
    }

    #[test]
    fn modifier_groups_default_when_unslotted_milk_single_select() {
        // No slots, no allowlist: milk becomes a default single-select group and
        // extras an uncapped one; group order is milk → extra → optionals.
        let groups = item_modifier_groups(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
        );
        let ids: Vec<&str> = groups.iter().map(|g| g.group_id.as_str()).collect();
        assert_eq!(ids, ["type:milk_type", "type:extra", "options"]);
        assert_eq!(
            groups[0].max_selections,
            Some(1),
            "milk family is single-select"
        );
        assert_eq!(groups[1].max_selections, None);
        // The oat default costs 0, almond the 500 delta (swap rules intact).
        let p = |g: &ModifierGroupView, id: &str| {
            g.options
                .iter()
                .find(|o| o.id == id)
                .unwrap()
                .charged_price_minor
        };
        assert_eq!(p(&groups[0], "oat"), 0);
        assert_eq!(p(&groups[0], "almond"), 500);
    }

    #[test]
    fn validate_group_selections_enforces_min_and_max() {
        let mut it = item();
        it.addon_slots = vec![menu::AddonSlotView {
            id: "slot-milk".into(),
            label: None,
            addon_type: "milk_type".into(),
            is_required: true,
            min_selections: 1,
            max_selections: Some(1),
        }];
        let groups = item_modifier_groups(
            &it,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
        );

        // Nothing selected → the required milk group is violated (0 < 1).
        let v = validate_group_selections(&groups, &[], &[]);
        assert_eq!(v.len(), 1);
        assert_eq!(
            (
                v[0].group_id.as_str(),
                v[0].selected,
                v[0].min_required,
                v[0].max_allowed
            ),
            ("slot-milk", 0, 1, Some(1))
        );

        // Exactly one milk → valid (extras/optionals stay optional).
        let one = [AddonSelection {
            addon_item_id: "almond".into(),
            qty: 1,
        }];
        assert!(validate_group_selections(&groups, &one, &[]).is_empty());

        // qty 2 of a milk → exceeds max 1.
        let two = [AddonSelection {
            addon_item_id: "almond".into(),
            qty: 2,
        }];
        let v = validate_group_selections(&groups, &two, &[]);
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].selected, 2);

        // Selections outside any group (unknown id) are ignored, not counted.
        let stray = [
            AddonSelection {
                addon_item_id: "ghost".into(),
                qty: 9,
            },
            AddonSelection {
                addon_item_id: "almond".into(),
                qty: 1,
            },
        ];
        assert!(validate_group_selections(&groups, &stray, &[]).is_empty());
    }

    fn uopt(id: &str) -> menu::UnifiedOption {
        menu::UnifiedOption {
            id: id.into(),
            name: id.into(),
            name_translations: serde_json::json!({}),
            price: 0,
            is_available: true,
            is_default: false,
        }
    }

    #[test]
    fn unified_multi_configured_milk_group_becomes_single() {
        // What the backend backfill writes: milk as `multi`, max NULL — once by
        // legacy type, once as a renamed group recognised only by its options.
        let groups = item_modifier_groups_unified(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            vec![
                menu::UnifiedGroup {
                    group_id: "g-milk".into(),
                    name: "Milk".into(),
                    name_translations: serde_json::json!({}),
                    selection_type: "multi".into(),
                    min: 0,
                    max: None,
                    is_required: false,
                    legacy_addon_type: Some("milk_type".into()),
                    effect: String::new(),
                    options: vec![uopt("oat"), uopt("almond")],
                },
                menu::UnifiedGroup {
                    group_id: "g-dairy".into(),
                    name: "Dairy".into(),
                    name_translations: serde_json::json!({}),
                    selection_type: "multi".into(),
                    min: 0,
                    max: Some(3),
                    is_required: false,
                    legacy_addon_type: None,
                    effect: String::new(),
                    options: vec![uopt("whole"), uopt("almond")],
                },
                menu::UnifiedGroup {
                    group_id: "g-extra".into(),
                    name: "Extras".into(),
                    name_translations: serde_json::json!({}),
                    selection_type: "multi".into(),
                    min: 0,
                    max: None,
                    is_required: false,
                    legacy_addon_type: Some("extra".into()),
                    effect: String::new(),
                    options: vec![uopt("shot")],
                },
            ],
            "en",
        );
        assert_eq!(groups[0].max_selections, Some(1));
        assert_eq!(groups[1].max_selections, Some(1));
        assert_eq!(groups[1].addon_type.as_deref(), Some("milk_type"));
        assert_eq!(groups[2].max_selections, None); // additive stays multi

        // Two milks (the default beside the pick) is a violation, one is not.
        let two = [
            AddonSelection {
                addon_item_id: "oat".into(),
                qty: 1,
            },
            AddonSelection {
                addon_item_id: "almond".into(),
                qty: 1,
            },
        ];
        let v = validate_group_selections(&groups[..1], &two, &[]);
        assert_eq!(v.len(), 1);
        assert_eq!((v[0].selected, v[0].max_allowed), (2, Some(1)));
        assert!(validate_group_selections(&groups[..1], &two[1..], &[]).is_empty());
    }

    #[test]
    fn swap_family_selections_replace_not_append() {
        let sels = [
            AddonSelection {
                addon_item_id: "oat".into(),
                qty: 1,
            },
            AddonSelection {
                addon_item_id: "shot".into(),
                qty: 2,
            },
            AddonSelection {
                addon_item_id: "almond".into(),
                qty: 3,
            },
        ];
        // The server's rule (madar-catalog): the LAST pick of a family wins, at
        // quantity 1, where it was picked; an add-on keeps its quantity.
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &sels,
            &[],
            1,
            None,
        );
        let got: Vec<(&str, i64)> = line
            .addons
            .iter()
            .map(|a| (a.addon_item_id.as_str(), a.qty))
            .collect();
        assert_eq!(got, vec![("shot", 2), ("almond", 1)]);
    }

    #[test]
    fn unified_modifier_groups_map_wire_constraints_and_swap_prices() {
        // The unified wire is authoritative for grouping/naming/constraints;
        // charged prices still ride the flat sheet's swap rules by stable id.
        let unified = vec![
            menu::UnifiedGroup {
                group_id: "g-milk".into(),
                name: "milk_type".into(), // type-y name → host localizes
                name_translations: serde_json::json!({}),
                selection_type: "single".into(),
                min: 1,
                max: None,
                is_required: true,
                legacy_addon_type: Some("milk_type".into()),
                effect: String::new(),
                options: vec![
                    menu::UnifiedOption {
                        id: "oat".into(),
                        name: "Oat".into(),
                        name_translations: serde_json::json!({}),
                        price: 1500,
                        is_available: true,
                        is_default: false,
                    },
                    menu::UnifiedOption {
                        id: "almond".into(),
                        name: "Almond".into(),
                        name_translations: serde_json::json!({}),
                        price: 2000,
                        is_available: true,
                        is_default: false,
                    },
                    menu::UnifiedOption {
                        id: "soy".into(),
                        name: "Soy".into(),
                        name_translations: serde_json::json!({}),
                        price: 1800,
                        is_available: false,
                        is_default: false,
                    },
                ],
            },
            menu::UnifiedGroup {
                group_id: "g-custom".into(),
                name: "Spice level".into(),
                name_translations: serde_json::json!({"ar": "الحرارة"}),
                selection_type: "multi".into(),
                min: 0,
                max: Some(2),
                is_required: false,
                legacy_addon_type: None,
                effect: String::new(),
                options: vec![menu::UnifiedOption {
                    id: "hot".into(),
                    name: "Hot".into(),
                    name_translations: serde_json::json!({}),
                    price: 250,
                    is_available: true,
                    is_default: false,
                }],
            },
        ];
        let groups = item_modifier_groups_unified(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            unified,
            "en",
        );

        let p = |g: &ModifierGroupView, id: &str| {
            g.options
                .iter()
                .find(|o| o.id == id)
                .unwrap()
                .charged_price_minor
        };
        // Milk: single → max 1; swap deltas from the flat catalog by stable id.
        let milk = &groups[0];
        assert_eq!(milk.group_id, "g-milk");
        assert_eq!(
            (milk.is_required, milk.min_selections, milk.max_selections),
            (true, 1, Some(1))
        );
        assert_eq!(p(milk, "oat"), 0, "re-selecting the default milk is free");
        assert_eq!(
            milk.default_option_id.as_deref(),
            Some("oat"),
            "the unified path preselects the recipe's own milk, like the legacy one"
        );
        assert_eq!(p(milk, "almond"), 500, "swap delta over the 1500 oat base");
        assert!(
            milk.options.iter().all(|o| o.id != "soy"),
            "effectively-unavailable options are dropped"
        );
        // Custom group: authored name; option unknown to the flat catalog keeps
        // its unified effective price.
        let custom = &groups[1];
        assert_eq!(custom.name, "Spice level");
        assert_eq!(custom.max_selections, Some(2));
        assert_eq!(p(custom, "hot"), 250);
        // Priced optionals still appended, same as the legacy projection.
        assert_eq!(groups.last().unwrap().kind, ModifierGroupKind::Optional);
        assert_eq!(groups.last().unwrap().options[0].id, "van");
    }

    /// F17: the item-private "Options" group (backend `legacy_origin='options'`,
    /// options `legacy_source='optional'`) is ALSO in `/catalog/sync`'s
    /// modifier_groups — with `legacy_addon_type` NULL and option ids equal to
    /// the item's `optional_field` ids. Rendered as an Addon group it listed
    /// "Vanilla" twice, and the addon copy submitted an `addon_item_id` the
    /// server does not know as an addon (404 → order fails).
    #[test]
    fn unified_private_options_group_is_listed_once_as_optional() {
        let unified = vec![
            menu::UnifiedGroup {
                group_id: "g-milk".into(),
                name: "Milk".into(),
                name_translations: serde_json::json!({}),
                selection_type: "single".into(),
                min: 0,
                max: Some(1),
                is_required: false,
                legacy_addon_type: Some("milk_type".into()),
                effect: String::new(),
                options: vec![uopt("oat"), uopt("almond")],
            },
            menu::UnifiedGroup {
                group_id: "g-options-latte".into(),
                name: "Options".into(),
                name_translations: serde_json::json!({}),
                selection_type: "multi".into(),
                min: 0,
                max: None,
                is_required: false,
                legacy_addon_type: None,
                effect: String::new(),
                options: vec![menu::UnifiedOption {
                    id: "van".into(),
                    name: "Vanilla".into(),
                    name_translations: serde_json::json!({}),
                    price: 300,
                    is_available: true,
                    is_default: false,
                }],
            },
        ];
        let groups = item_modifier_groups_unified(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            unified,
            "en",
        );
        // (a) exactly once, and in the Optional-kind group.
        let hits: Vec<(&ModifierGroupView, &ModifierOptionView)> = groups
            .iter()
            .flat_map(|g| g.options.iter().map(move |o| (g, o)))
            .filter(|(_, o)| o.id == "van")
            .collect();
        assert_eq!(hits.len(), 1, "private option listed once: {groups:?}");
        assert_eq!(hits[0].0.kind, ModifierGroupKind::Optional);
        assert!(groups.iter().all(|g| g.group_id != "g-options-latte"));
        assert!(groups.iter().any(|g| g.group_id == "g-milk"));

        // (b) payload: picked through the Optional group → optional-field slot.
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[],
            &["van".into()],
            1,
            None,
        );
        assert!(line.addons.is_empty());
        assert_eq!(line.optionals.len(), 1);
        assert_eq!(line.optionals[0].optional_field_id, "van");
        assert_eq!(line.optionals[0].price_minor, 300);

        // A host holding a stale sheet that submits it as an ADDON still lands
        // in the optional slot (never an addon id), without double-counting.
        let stale = [AddonSelection {
            addon_item_id: "van".into(),
            qty: 1,
        }];
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &stale,
            &["van".into()],
            1,
            None,
        );
        assert!(line.addons.is_empty());
        assert_eq!(line.optionals.len(), 1);
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &stale,
            &[],
            1,
            None,
        );
        assert!(line.addons.iter().all(|a| a.addon_item_id != "van"));
        assert_eq!(
            line.optionals
                .iter()
                .map(|o| o.optional_field_id.as_str())
                .collect::<Vec<_>>(),
            vec!["van"]
        );
    }

    #[test]
    fn unified_mirror_helpers_parse_and_gate() {
        let s = store();
        assert_eq!(menu::unified_revision(&s), None, "no mirror yet");
        assert!(
            !menu::unified_unchanged(r#"{"catalog_revision":7,"changed":true}"#),
            "changed:true carries a payload"
        );
        assert!(
            menu::unified_unchanged(r#"{"catalog_revision":7,"changed":false}"#),
            "changed:false = keep the current mirror"
        );
        s.kv_put(
            menu::K_UNIFIED,
            r#"{"catalog_revision":42,"changed":true,"items":[{"id":"latte","modifier_groups":[{"group_id":"g1","name":"Milk","selection_type":"single","min":0,"max":1,"is_required":false,"legacy_addon_type":"milk_type","options":[{"id":"oat","name":"Oat","price":1500,"is_available":true}]}]},{"id":"water","modifier_groups":[]}]}"#,
        )
        .unwrap();
        assert_eq!(menu::unified_revision(&s), Some(42));
        let g = menu::unified_groups_for(&s, "latte").unwrap();
        assert_eq!(g.len(), 1);
        assert_eq!(g[0].group_id, "g1");
        assert_eq!(g[0].options[0].id, "oat");
        assert!(
            menu::unified_groups_for(&s, "ghost").is_none(),
            "unknown item ⇒ fall back to the legacy projection"
        );
        assert!(
            menu::unified_groups_for(&s, "water").is_none(),
            "item with NO attached groups (implicit-all-addons default, not yet \
             authored) ⇒ fall back too — the flat catalog keeps the full offer"
        );
    }

    #[test]
    fn item_addons_resolve_charged_prices_for_display() {
        let v = item_addons(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
        );
        let p = |id: &str| {
            v.iter()
                .find(|a| a.addon_item_id == id)
                .unwrap()
                .charged_price_minor
        };
        assert_eq!(p("almond"), 500); // milk swap delta over oat base
        assert_eq!(p("whole"), 0); // downgrade clamped
        assert_eq!(p("oat"), 0); // the default milk itself is free
        assert_eq!(p("shot"), 800); // additive full
    }

    #[test]
    fn empty_cart_totals_are_zero() {
        let s = store();
        let t = totals(&s, None, &tax_policy_at(0.14)).unwrap();
        assert_eq!(
            t,
            CartTotals {
                service_charge_minor: 0,
                item_count: 0,
                subtotal_minor: 0,
                discount_minor: 0,
                tax_minor: 0,
                total_minor: 0
            }
        );
    }

    fn seed_discounts(s: &Store) {
        // The wire as the server now speaks it: `value` is the LEGACY
        // integer every shipped till was built for, `value_rate` the stored
        // fraction beside it. See `discount_rate`.
        s.kv_put(menu::K_DISCOUNTS, r#"[
          {"created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z","dtype":"percentage","id":"00000000-0000-0000-0000-0000000000d1","is_active":true,"name":"10% off","name_translations":{},"org_id":"00000000-0000-0000-0000-0000000000ff","value":10,"value_rate":0.10},
          {"created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z","dtype":"fixed","id":"00000000-0000-0000-0000-0000000000d2","is_active":true,"name":"250 off","name_translations":{},"org_id":"00000000-0000-0000-0000-0000000000ff","value":250,"value_rate":250}
        ]"#).unwrap();
    }

    #[test]
    fn a_hand_typed_discount_prices_like_a_preset_and_replaces_it() {
        let s = store();
        seed_discounts(&s);
        add(&s, None, "a", "Latte", 1000).unwrap();
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        let amount = ManualDiscount {
            kind: "manual_amount".into(),
            amount_minor: Some(250),
            percent_bps: None,
        };
        set_manual_discount(&s, None, &amount).unwrap();
        assert_eq!(
            discount_id(&s, None).unwrap(),
            None,
            "a typed discount replaces the preset"
        );
        assert_eq!(
            discount_act(&s, None).unwrap().as_deref(),
            Some("manual_amount")
        );
        let t = totals(&s, None, &tax_policy_at(0.14)).unwrap();
        assert_eq!((t.discount_minor, t.total_minor), (250, 855));

        let pct = ManualDiscount {
            kind: "manual_percent".into(),
            amount_minor: None,
            percent_bps: Some(1250),
        };
        set_manual_discount(&s, None, &pct).unwrap();
        let t = totals(&s, None, &tax_policy_at(0.0)).unwrap();
        assert_eq!(t.discount_minor, 125, "12.5% of 10.00");

        // It parks with the cart and comes back.
        let payload = cart_payload(&s, None).unwrap();
        clear_discount(&s, None).unwrap();
        assert_eq!(discount_act(&s, None).unwrap(), None);
        set_cart_payload(&s, None, &payload).unwrap();
        assert_eq!(manual_discount(&s, None).unwrap(), Some(pct));

        // A preset replaces it again.
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        assert_eq!(discount_act(&s, None).unwrap().as_deref(), Some("preset"));
    }

    #[test]
    fn percentage_discount_applies_before_tax() {
        let s = store();
        seed_discounts(&s);
        add(&s, None, "a", "Latte", 1000).unwrap();
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        let t = totals(&s, None, &tax_policy_at(0.14)).unwrap();
        assert_eq!(t.subtotal_minor, 1000);
        assert_eq!(t.discount_minor, 100); // 10%
        assert_eq!(t.tax_minor, 126); // round((1000-100) * 0.14)
        assert_eq!(t.total_minor, 1026);
    }

    #[test]
    fn fixed_discount_taxes_the_discounted_base() {
        let s = store();
        seed_discounts(&s);
        add(&s, None, "a", "Latte", 1000).unwrap();
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d2").unwrap();
        let t = totals(&s, None, &tax_policy_at(0.14)).unwrap();
        assert_eq!(t.discount_minor, 250);
        assert_eq!(t.tax_minor, 105); // round(750 * 0.14)
        assert_eq!(t.total_minor, 855);
    }

    #[test]
    fn unknown_or_cleared_discount_is_none() {
        let s = store();
        seed_discounts(&s);
        add(&s, None, "a", "Latte", 1000).unwrap();
        set_discount(&s, None, "not-a-real-id").unwrap(); // not in the catalog → ignored
        assert_eq!(
            totals(&s, None, &tax_policy_at(0.0))
                .unwrap()
                .discount_minor,
            0
        );
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        assert_eq!(
            totals(&s, None, &tax_policy_at(0.0))
                .unwrap()
                .discount_minor,
            100
        );
        clear_discount(&s, None).unwrap();
        assert_eq!(
            totals(&s, None, &tax_policy_at(0.0))
                .unwrap()
                .discount_minor,
            0
        );
    }

    #[test]
    fn hold_then_restore_roundtrips_the_cart() {
        let s = store();
        add(&s, None, "latte", "Latte", 5000).unwrap();
        add(&s, None, "bun", "Bun", 2000).unwrap();
        hold(
            &s,
            None,
            "d1".into(),
            "Table 4".into(),
            "2026-06-21T10:00:00Z".into(),
        )
        .unwrap();
        // Held → cart empty, one draft summarizing the two lines.
        assert!(lines(&s, None).unwrap().is_empty());
        let ds = drafts(&s).unwrap();
        assert_eq!(ds.len(), 1);
        assert_eq!(ds[0].name, "Table 4");
        assert_eq!(ds[0].item_count, 2);
        assert_eq!(ds[0].total_minor, 7000);
        // Restore → cart back, draft gone.
        let restored = restore_draft(&s, None, "d1").unwrap();
        assert_eq!(restored.len(), 2);
        assert!(drafts(&s).unwrap().is_empty());
        // Holding an empty cart is rejected.
        clear(&s, None).unwrap();
        assert!(hold(&s, None, "d2".into(), "x".into(), "t".into()).is_err());
    }

    #[test]
    fn remove_then_restore_brings_the_line_back() {
        let s = store();
        add(&s, None, "latte", "Latte", 5000).unwrap();
        set_qty(&s, None, &lines(&s, None).unwrap()[0].key, 3).unwrap(); // a 3× line
        add(&s, None, "bun", "Bun", 2000).unwrap();
        let key = lines(&s, None)
            .unwrap()
            .iter()
            .find(|l| l.name == "Latte")
            .unwrap()
            .key
            .clone();
        // Swipe-remove the latte → one line left.
        let after = remove(&s, None, &key).unwrap();
        assert_eq!(after.len(), 1);
        assert_eq!(after[0].name, "Bun");
        // Undo → the 3× latte is back (qty preserved).
        let restored = restore_last_removed(&s, None).unwrap();
        assert_eq!(restored.len(), 2);
        let latte = restored.iter().find(|l| l.name == "Latte").unwrap();
        assert_eq!(latte.qty, 3);
        // The stash is consumed — a second undo is a no-op.
        let again = restore_last_removed(&s, None).unwrap();
        assert_eq!(again.iter().find(|l| l.name == "Latte").unwrap().qty, 3);
    }

    #[test]
    fn clearing_the_cart_resets_the_discount() {
        let s = store();
        seed_discounts(&s);
        add(&s, None, "a", "Latte", 1000).unwrap();
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        clear(&s, None).unwrap();
        assert!(discount_id(&s, None).unwrap().is_none());
    }

    // ── add / merge edge cases ────────────────────────────────────────────────

    #[test]
    fn add_to_empty_creates_single_line() {
        let s = store();
        let v = add(&s, None, "a", "Latte", 5000).unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 1);
        assert_eq!(v[0].line_total_minor, 5000);
        assert_eq!(v[0].key, "a");
    }

    #[test]
    fn add_resolved_merges_on_matching_signature() {
        let s = store();
        // Two option-less lines for the same item id merge regardless of name/price
        // because the signature for an option-less line is just the item_id.
        add_resolved(
            &s,
            None,
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                1,
                None,
            ),
        )
        .unwrap();
        let v = add_resolved(
            &s,
            None,
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                1,
                None,
            ),
        )
        .unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 2);
        assert_eq!(v[0].key, "latte"); // option-less → key is item_id
    }

    // ── set_qty boundaries ────────────────────────────────────────────────────

    #[test]
    fn set_qty_to_one_keeps_line() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        let v = set_qty(&s, None, "a", 1).unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 1);
    }

    #[test]
    fn set_qty_negative_removes_line() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        assert!(set_qty(&s, None, "a", -5).unwrap().is_empty());
    }

    #[test]
    fn set_qty_refuses_past_the_line_cap_and_accepts_the_cap() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        let v = set_qty(&s, None, "a", 10_000).unwrap();
        assert_eq!(v[0].qty, 10_000);
        let err = set_qty(&s, None, "a", 10_001).unwrap_err();
        assert!(matches!(&err, CoreError::Validation { detail, .. }
            if detail == LINE_QTY_OVER_CAP));
        // Refused, never clamped: the cart is as it was.
        assert_eq!(lines(&s, None).unwrap()[0].qty, 10_000);
    }

    #[test]
    fn a_merge_past_the_line_cap_is_refused() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        set_qty(&s, None, "a", 10_000).unwrap();
        let err = add(&s, None, "a", "Latte", 5000).unwrap_err();
        assert!(matches!(&err, CoreError::Validation { detail, .. }
            if detail == LINE_QTY_OVER_CAP));
        assert_eq!(lines(&s, None).unwrap()[0].qty, 10_000);
    }

    #[test]
    fn a_line_over_the_cap_never_enters_the_cart() {
        let s = store();
        let big = |qty: i64| {
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                qty,
                None,
            )
        };
        let err = add_resolved(&s, None, big(10_001)).unwrap_err();
        assert!(matches!(&err, CoreError::Validation { detail, .. }
            if detail == LINE_QTY_OVER_CAP));
        assert!(lines(&s, None).unwrap().is_empty());
        let v = add_resolved(&s, None, big(10_000)).unwrap();
        assert_eq!(v[0].qty, 10_000);
    }

    #[test]
    fn an_addon_over_the_cap_is_refused_and_the_cap_is_accepted() {
        let s = store();
        let with_shots = |qty: i64| {
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[AddonSelection {
                    addon_item_id: "shot".into(),
                    qty,
                }],
                &[],
                1,
                None,
            )
        };
        let err = add_resolved(&s, None, with_shots(100)).unwrap_err();
        assert!(matches!(&err, CoreError::Validation { detail, .. }
            if detail == ADDON_QTY_OVER_CAP));
        assert!(lines(&s, None).unwrap().is_empty());
        let v = add_resolved(&s, None, with_shots(99)).unwrap();
        assert_eq!(v.len(), 1);
    }

    #[test]
    fn set_qty_on_missing_key_is_noop() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        // A positive qty on a non-existent key changes nothing.
        let v = set_qty(&s, None, "nope", 9).unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 1);
    }

    #[test]
    fn set_qty_zero_on_missing_key_leaves_others() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        add(&s, None, "b", "Tea", 3000).unwrap();
        // qty<=0 only retains lines whose signature differs from the key; an
        // unknown key removes nothing.
        let v = set_qty(&s, None, "nope", 0).unwrap();
        assert_eq!(v.len(), 2);
    }

    #[test]
    fn set_qty_on_empty_cart_is_noop() {
        let s = store();
        assert!(set_qty(&s, None, "a", 3).unwrap().is_empty());
        assert!(set_qty(&s, None, "a", 0).unwrap().is_empty());
    }

    // ── remove edge cases ─────────────────────────────────────────────────────

    #[test]
    fn remove_missing_key_does_not_stash() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        let v = remove(&s, None, "nope").unwrap();
        assert_eq!(v.len(), 1); // nothing removed
                                // Nothing was stashed, so undo is a no-op (cart unchanged).
        let after = restore_last_removed(&s, None).unwrap();
        assert_eq!(after.len(), 1);
        assert_eq!(after[0].qty, 1);
    }

    #[test]
    fn remove_from_empty_cart_is_noop() {
        let s = store();
        assert!(remove(&s, None, "a").unwrap().is_empty());
    }

    // ── undo (restore_last_removed) edge cases ───────────────────────────────

    #[test]
    fn restore_with_no_stash_is_noop() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        let v = restore_last_removed(&s, None).unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].qty, 1);
    }

    #[test]
    fn restore_merges_back_into_matching_line() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        set_qty(&s, None, "a", 2).unwrap(); // 2× in cart
                                            // Remove it (stash = 2×), then re-add one fresh, then undo: the stashed 2
                                            // merges into the existing 1× for qty 3 in a single line.
        remove(&s, None, "a").unwrap();
        add(&s, None, "a", "Latte", 5000).unwrap();
        let restored = restore_last_removed(&s, None).unwrap();
        assert_eq!(restored.len(), 1);
        assert_eq!(restored[0].qty, 3);
    }

    #[test]
    fn clear_drops_the_undo_stash() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        remove(&s, None, "a").unwrap(); // stash now holds the latte
        clear(&s, None).unwrap(); // a stale undo must not resurrect a sold line
        let after = restore_last_removed(&s, None).unwrap();
        assert!(after.is_empty());
    }

    // ── signature determinism ─────────────────────────────────────────────────

    #[test]
    fn signature_is_order_independent_for_addons_and_optionals() {
        // Same selection, different option ORDER → identical signature → merge.
        let mut it = item();
        it.optional_fields.push(menu::OptionalFieldView {
            id: "cin".into(),
            name: "Cinnamon".into(),
            price_minor: 100,
            is_active: true,
            ingredient_name: None,
            ingredient_unit: None,
            quantity_used: None,
            org_ingredient_id: None,
        });
        let a = resolve_line(
            &it,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[
                AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                },
                AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: 1,
                },
            ],
            &["van".into(), "cin".into()],
            1,
            None,
        );
        let b = resolve_line(
            &it,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[
                AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: 1,
                },
                AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                },
            ],
            &["cin".into(), "van".into()],
            1,
            None,
        );
        let s = store();
        add_resolved(&s, None, a).unwrap();
        let v = add_resolved(&s, None, b).unwrap();
        assert_eq!(v.len(), 1, "reordered options must merge");
        assert_eq!(v[0].qty, 2);
    }

    #[test]
    fn signature_distinguishes_notes() {
        // Same item, different notes → distinct lines.
        let s = store();
        add_resolved(
            &s,
            None,
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                1,
                Some("no sugar".into()),
            ),
        )
        .unwrap();
        add_resolved(
            &s,
            None,
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                1,
                Some("extra hot".into()),
            ),
        )
        .unwrap();
        assert_eq!(lines(&s, None).unwrap().len(), 2);
    }

    #[test]
    fn signature_distinguishes_addon_qty() {
        // Same addon, different qty → distinct lines (qty is in the signature).
        let s = store();
        let mk = |q: i64| {
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: q,
                }],
                &[],
                1,
                None,
            )
        };
        add_resolved(&s, None, mk(1)).unwrap();
        let v = add_resolved(&s, None, mk(2)).unwrap();
        assert_eq!(v.len(), 2);
    }

    #[test]
    fn signature_distinguishes_size() {
        let s = store();
        add_resolved(
            &s,
            None,
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                Some("Large".into()),
                &[],
                &[],
                1,
                None,
            ),
        )
        .unwrap();
        // No size → falls back to the option-less item_id signature, distinct from
        // the sized line.
        add_resolved(
            &s,
            None,
            resolve_line(
                &item(),
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                1,
                None,
            ),
        )
        .unwrap();
        assert_eq!(lines(&s, None).unwrap().len(), 2);
    }

    // ── resolve_line boundaries / malformed input ─────────────────────────────

    #[test]
    fn resolve_line_clamps_qty_floor_to_one() {
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[],
            &[],
            0,
            None,
        );
        assert_eq!(line.qty, 1);
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[],
            &[],
            -3,
            None,
        );
        assert_eq!(line.qty, 1);
    }

    #[test]
    fn resolve_line_clamps_addon_qty_floor_to_one() {
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[AddonSelection {
                addon_item_id: "shot".into(),
                qty: 0,
            }],
            &[],
            1,
            None,
        );
        assert_eq!(line.addons.len(), 1);
        assert_eq!(line.addons[0].qty, 1);
    }

    #[test]
    fn resolve_line_unknown_size_falls_back_to_the_from_price() {
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Gigantic".into()),
            &[],
            &[],
            1,
            None,
        );
        // A label the cached catalog does not know means a stale cache, not a
        // free drink: it charges what a sizeless line does — the item's own
        // price (the branch's, else the cheapest size), as the server does.
        assert_eq!(line.unit_price_minor, 5000);
        // The bogus size label is still recorded (and so part of the signature).
        assert_eq!(line.size_label.as_deref(), Some("Gigantic"));
    }

    // ── price lives in sizes: the POS resolves it the way the server does ──

    #[test]
    fn a_sizeless_tap_charges_the_items_own_price() {
        // No size chosen ⇒ the server's price for a sizeless line (madar-catalog,
        // M5): the branch's item price, else the lowest active size. From a
        // server without `pricing` that figure is the mirrored item price —
        // `base_price` is exactly COALESCE(branch price, lowest active size).
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[],
            &[],
            1,
            None,
        );
        assert_eq!(line.unit_price_minor, 5000);

        // The cheapest size dearer than the item's price means the branch sells
        // the item below it: the item's price is charged (was 5500, the lowest
        // size, before the shared rule).
        let mut dearer = item();
        dearer.sizes[0].price_minor = 5500;
        let line = resolve_line(
            &dearer,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[],
            &[],
            1,
            None,
        );
        assert_eq!(line.unit_price_minor, 5000);
    }

    #[test]
    fn the_lowest_price_wins_whatever_order_the_sizes_arrive_in() {
        // There is no default-size marker, so nothing about ordering may matter.
        let mut reversed = item();
        reversed.sizes.reverse();
        assert_eq!(
            resolve_line(
                &reversed,
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                1,
                None
            )
            .unit_price_minor,
            5000
        );
    }

    #[test]
    fn a_sizeless_item_charges_its_own_price() {
        // A simple item: the legacy projection hides its `one_size` row, so the
        // POS sees no sizes and the mirrored item price is the one price.
        let mut simple = item();
        simple.sizes.clear();
        simple.base_price_minor = 9500;
        let line = resolve_line(
            &simple,
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[],
            &[],
            1,
            None,
        );
        assert_eq!(line.unit_price_minor, 9500);
    }

    #[test]
    fn a_sizeless_line_is_the_branchs_item_price_a_sized_one_its_size() {
        // The branch prices the item at 4000 (the mirrored item price) while its
        // sizes read 5000 / 6000: a sizeless line is 4000, as the server charges
        // it (M5; was 5000, the lowest size, before the shared rule); a sized
        // line is its size's price.
        let mut branch_priced = item();
        branch_priced.base_price_minor = 4000;
        assert_eq!(
            resolve_line(
                &branch_priced,
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                None,
                &[],
                &[],
                1,
                None
            )
            .unit_price_minor,
            4000
        );
        assert_eq!(
            resolve_line(
                &branch_priced,
                &catalog(),
                &crate::catalog_pricing::PricingMirror::default(),
                Some("Large".into()),
                &[],
                &[],
                1,
                None
            )
            .unit_price_minor,
            6000
        );
    }

    #[test]
    fn resolve_line_drops_unknown_addon_and_optional_ids() {
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[
                AddonSelection {
                    addon_item_id: "ghost".into(),
                    qty: 1,
                },
                AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: 1,
                },
            ],
            &["nope".into(), "van".into()],
            1,
            None,
        );
        assert_eq!(line.addons.len(), 1); // only "shot" survives
        assert_eq!(line.addons[0].addon_item_id, "shot");
        assert_eq!(line.optionals.len(), 1); // only "van" survives
        assert_eq!(line.optionals[0].optional_field_id, "van");
    }

    #[test]
    fn resolve_line_with_no_options_keys_by_item_id() {
        let line = resolve_line(
            &item(),
            &catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            None,
            &[],
            &[],
            1,
            None,
        );
        assert_eq!(signature(&line), "latte");
    }

    // ── item_addons filtering ─────────────────────────────────────────────────

    #[test]
    fn item_addons_drops_inactive_entries() {
        let mut cat = catalog();
        cat.push(menu::AddonItemView {
            id: "retired".into(),
            name: "Retired".into(),
            addon_type: "extra".into(),
            default_price_minor: 999,
            is_active: false,
            ingredients: vec![],
        });
        let v = item_addons(
            &item(),
            &cat,
            &crate::catalog_pricing::PricingMirror::default(),
        );
        assert!(v.iter().all(|a| a.addon_item_id != "retired"));
    }

    // ── drafts ────────────────────────────────────────────────────────────────

    #[test]
    fn hold_empty_cart_errors_with_validation() {
        let s = store();
        let err = hold(&s, None, "d1".into(), "x".into(), "now".into()).unwrap_err();
        match err {
            crate::error::CoreError::Validation { field, detail } => {
                assert_eq!(field, "cart");
                assert_eq!(detail, "cart is empty");
            }
            other => panic!("expected Validation, got {other:?}"),
        }
    }

    #[test]
    fn drafts_are_listed_newest_first() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        hold(
            &s,
            None,
            "d1".into(),
            "First".into(),
            "2026-06-21T10:00:00Z".into(),
        )
        .unwrap();
        add(&s, None, "b", "Tea", 3000).unwrap();
        hold(
            &s,
            None,
            "d2".into(),
            "Second".into(),
            "2026-06-21T11:00:00Z".into(),
        )
        .unwrap();
        let ds = drafts(&s).unwrap();
        assert_eq!(ds.len(), 2);
        assert_eq!(ds[0].name, "Second"); // newest first (reversed)
        assert_eq!(ds[1].name, "First");
    }

    #[test]
    fn drafts_empty_when_none_held() {
        let s = store();
        assert!(drafts(&s).unwrap().is_empty());
    }

    #[test]
    fn restore_draft_replaces_current_cart_lines() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        hold(&s, None, "d1".into(), "Held".into(), "t".into()).unwrap();
        // Build a new, different cart, then restore — the draft REPLACES it.
        add(&s, None, "b", "Tea", 3000).unwrap();
        let restored = restore_draft(&s, None, "d1").unwrap();
        assert_eq!(restored.len(), 1);
        assert_eq!(restored[0].name, "Latte"); // the held line, not the Tea
        assert!(drafts(&s).unwrap().is_empty()); // draft consumed
    }

    #[test]
    fn restore_draft_clears_any_selected_discount() {
        let s = store();
        seed_discounts(&s);
        add(&s, None, "a", "Latte", 1000).unwrap();
        hold(&s, None, "d1".into(), "Held".into(), "t".into()).unwrap();
        // Pick a discount on the (now empty) cart, then restore the draft.
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        restore_draft(&s, None, "d1").unwrap();
        assert!(discount_id(&s, None).unwrap().is_none());
    }

    #[test]
    fn restore_unknown_draft_is_noop_returning_current_cart() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        let v = restore_draft(&s, None, "ghost").unwrap();
        assert_eq!(v.len(), 1);
        assert_eq!(v[0].name, "Latte"); // current cart unchanged
    }

    #[test]
    fn discard_draft_removes_only_the_target() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        hold(&s, None, "d1".into(), "One".into(), "t".into()).unwrap();
        add(&s, None, "b", "Tea", 3000).unwrap();
        hold(&s, None, "d2".into(), "Two".into(), "t".into()).unwrap();
        discard_draft(&s, "d1").unwrap();
        let ds = drafts(&s).unwrap();
        assert_eq!(ds.len(), 1);
        assert_eq!(ds[0].id, "d2");
    }

    #[test]
    fn discard_unknown_draft_is_noop() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        hold(&s, None, "d1".into(), "One".into(), "t".into()).unwrap();
        discard_draft(&s, "ghost").unwrap();
        assert_eq!(drafts(&s).unwrap().len(), 1);
    }

    #[test]
    fn hold_clears_the_cart_and_its_discount() {
        let s = store();
        seed_discounts(&s);
        add(&s, None, "a", "Latte", 1000).unwrap();
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        hold(&s, None, "d1".into(), "Held".into(), "t".into()).unwrap();
        assert!(lines(&s, None).unwrap().is_empty());
        assert!(discount_id(&s, None).unwrap().is_none()); // hold → clear → clear_discount
    }

    #[test]
    fn draft_summary_counts_quantities_and_totals() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        set_qty(&s, None, "a", 3).unwrap();
        add(&s, None, "b", "Tea", 2000).unwrap();
        hold(&s, None, "d1".into(), "Table".into(), "t".into()).unwrap();
        let ds = drafts(&s).unwrap();
        assert_eq!(ds[0].item_count, 4); // 3 + 1
        assert_eq!(ds[0].total_minor, 17000); // 5000*3 + 2000
    }

    // ── discount set / clear / resolve ────────────────────────────────────────

    #[test]
    fn the_order_note_persists_rides_the_payload_and_clears_with_the_cart() {
        let s = store();
        assert!(note(&s, None).unwrap().is_none());
        set_note(&s, None, Some("  no onions for the table  ")).unwrap();
        assert_eq!(
            note(&s, None).unwrap().as_deref(),
            Some("no onions for the table")
        );
        let payload = cart_payload(&s, None).unwrap();
        clear(&s, None).unwrap();
        assert!(note(&s, None).unwrap().is_none());
        set_cart_payload(&s, None, &payload).unwrap();
        assert_eq!(
            note(&s, None).unwrap().as_deref(),
            Some("no onions for the table")
        );
        set_note(&s, None, Some("   ")).unwrap();
        assert!(note(&s, None).unwrap().is_none());
    }

    #[test]
    fn discount_id_none_when_unset() {
        let s = store();
        assert!(discount_id(&s, None).unwrap().is_none());
    }

    #[test]
    fn set_then_clear_discount_id() {
        let s = store();
        set_discount(&s, None, "abc").unwrap();
        assert_eq!(discount_id(&s, None).unwrap().as_deref(), Some("abc"));
        clear_discount(&s, None).unwrap();
        assert!(discount_id(&s, None).unwrap().is_none());
    }

    #[test]
    fn discount_id_treats_literal_null_as_none() {
        let s = store();
        set_discount(&s, None, "null").unwrap(); // the string "null" is filtered out
        assert!(discount_id(&s, None).unwrap().is_none());
    }

    #[test]
    fn discount_resolves_kind_and_value_from_catalog() {
        let s = store();
        seed_discounts(&s);
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        let (kind, value) = discount(&s, None).unwrap();
        assert_eq!(kind, DiscountKind::Percentage);
        assert_eq!(value, 0.10);
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d2").unwrap();
        let (kind, value) = discount(&s, None).unwrap();
        assert_eq!(kind, DiscountKind::Fixed);
        assert_eq!(value, 250.0);
    }

    #[test]
    fn discount_none_when_nothing_selected() {
        let s = store();
        seed_discounts(&s);
        let (kind, value) = discount(&s, None).unwrap();
        assert_eq!(kind, DiscountKind::None);
        assert_eq!(value, 0.0);
    }

    #[test]
    fn discount_none_when_catalog_missing() {
        // A selected id but no discounts catalog seeded → resolves to none.
        let s = store();
        set_discount(&s, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        let (kind, value) = discount(&s, None).unwrap();
        assert_eq!(kind, DiscountKind::None);
        assert_eq!(value, 0.0);
    }

    // ── clear ─────────────────────────────────────────────────────────────────

    #[test]
    fn clear_empties_lines_and_keeps_drafts() {
        let s = store();
        add(&s, None, "a", "Latte", 5000).unwrap();
        hold(&s, None, "d1".into(), "Held".into(), "t".into()).unwrap(); // parks + clears
        add(&s, None, "b", "Tea", 3000).unwrap();
        clear(&s, None).unwrap();
        assert!(lines(&s, None).unwrap().is_empty());
        // clear() empties the live cart but does NOT touch the drafts stash.
        assert_eq!(drafts(&s).unwrap().len(), 1);
    }
    /// A milk SLOT with no maximum set used to make milk additive: the group
    /// came out multi-select, the sheet preselected the recipe's default, and
    /// the teller's alternative landed BESIDE it. The cup was charged for two
    /// milks and the kitchen was told to pour two.
    ///
    /// The unslotted path never had this bug, so whether a shop hit it came
    /// down to whether it happened to configure a slot for milk.
    #[test]
    fn a_milk_slot_with_no_maximum_is_still_choose_one() {
        let mut i = item();
        i.addon_slots = vec![menu::AddonSlotView {
            id: "slot-milk".into(),
            label: Some("Milk".into()),
            addon_type: "milk_type".into(),
            is_required: false,
            min_selections: 0,
            // The shape that did it: nobody set a cap, and `None` means
            // "no cap" everywhere else in this model.
            max_selections: None,
        }];
        let catalog = vec![
            addon("oat", "milk_type", 1500),
            addon("full_fat", "milk_type", 1000),
        ];
        let groups = item_modifier_groups(
            &i,
            &catalog,
            &crate::catalog_pricing::PricingMirror::default(),
        );
        let milk = groups
            .iter()
            .find(|g| g.addon_type.as_deref() == Some("milk_type"))
            .expect("the slot is offered");
        assert_eq!(
            milk.max_selections,
            Some(1),
            "a swap family replaces part of the recipe, so exactly one of it \
             can be chosen — the slot does not get a say"
        );
    }

    /// Coffee is the other swap family and was never capped at all, slotted
    /// or not: `adjusted_addon_price` charges it as a delta over the base,
    /// which only means anything when one is selected.
    #[test]
    fn coffee_is_choose_one_too_slotted_or_not() {
        let mut i = item();
        let catalog = vec![
            addon("house", "coffee_type", 0),
            addon("single_origin", "coffee_type", 800),
        ];

        let unslotted = item_modifier_groups(
            &i,
            &catalog,
            &crate::catalog_pricing::PricingMirror::default(),
        );
        let g = unslotted
            .iter()
            .find(|g| g.addon_type.as_deref() == Some("coffee_type"))
            .expect("offered without a slot");
        assert_eq!(g.max_selections, Some(1));

        i.addon_slots = vec![menu::AddonSlotView {
            id: "slot-coffee".into(),
            label: None,
            addon_type: "coffee_type".into(),
            is_required: true,
            min_selections: 1,
            max_selections: Some(3),
        }];
        let slotted = item_modifier_groups(
            &i,
            &catalog,
            &crate::catalog_pricing::PricingMirror::default(),
        );
        let g = slotted
            .iter()
            .find(|g| g.addon_type.as_deref() == Some("coffee_type"))
            .expect("offered with a slot");
        assert_eq!(
            g.max_selections,
            Some(1),
            "a slot asking for three is still asking for three of a thing \
             that replaces one"
        );
    }

    /// The ordinary families keep their slot's own answer — this narrows
    /// swap families and nothing else.
    #[test]
    fn an_additive_family_keeps_whatever_its_slot_asked_for() {
        let mut i = item();
        i.addon_slots = vec![menu::AddonSlotView {
            id: "slot-extra".into(),
            label: None,
            addon_type: "extra".into(),
            is_required: false,
            min_selections: 0,
            max_selections: None,
        }];
        let catalog = vec![addon("shot", "extra", 500), addon("syrup", "extra", 300)];
        let groups = item_modifier_groups(
            &i,
            &catalog,
            &crate::catalog_pricing::PricingMirror::default(),
        );
        let g = groups
            .iter()
            .find(|g| g.addon_type.as_deref() == Some("extra"))
            .expect("offered");
        assert_eq!(g.max_selections, None, "extras still stack");
    }

    /// The incident: `value` went back to an integer on the wire, so reading
    /// it as the fraction charges 1400% instead of 14%. Every read goes
    /// through `discount_rate`.
    #[test]
    fn a_discount_reads_its_rate_and_not_the_spelling_kept_for_old_tills() {
        let now = madar_time::ext::InstantExt::rfc3339_z(madar_time::OffsetDateTime::now_utc());
        let mut d = models::Discount::new(
            now.clone(),
            "percentage".into(),
            uuid::Uuid::nil(),
            true,
            "Staff".into(),
            serde_json::json!({}),
            uuid::Uuid::nil(),
            now,
            14,
        );
        d.value_rate = Some(0.14);
        assert_eq!(discount_rate(&d), 0.14);

        // A server that predates the split sends only the legacy integer.
        d.value_rate = None;
        assert_eq!(
            discount_rate(&d),
            0.14,
            "the legacy spelling still has to come back down"
        );

        // A fixed discount is minor units in BOTH spellings — never divided.
        d.dtype = "fixed".into();
        d.value = 5000;
        assert_eq!(discount_rate(&d), 5000.0);
    }

    // ── kitchen-only notes: local, kitchen-chit only, cleared on print ────────

    #[test]
    fn a_line_kitchen_note_joins_the_view_and_clears_independently_of_the_order_note() {
        let s = store();
        let views = add(&s, None, "latte", "Latte", 5000).unwrap();
        let key = views[0].key.clone();
        set_note(&s, None, Some("extra hot")).unwrap(); // the ORDER note

        assert_eq!(lines(&s, None).unwrap()[0].kitchen_note, None);
        set_line_kitchen_note(&s, None, &key, Some("  no salt  ")).unwrap();
        assert_eq!(
            lines(&s, None).unwrap()[0].kitchen_note.as_deref(),
            Some("no salt"),
            "trimmed, and joined onto the view by line key"
        );
        // The order note is untouched by the kitchen note and vice versa.
        assert_eq!(note(&s, None).unwrap().as_deref(), Some("extra hot"));

        clear_line_kitchen_note(&s, None, &key).unwrap();
        assert_eq!(
            lines(&s, None).unwrap()[0].kitchen_note,
            None,
            "cleared on print"
        );
        assert_eq!(
            note(&s, None).unwrap().as_deref(),
            Some("extra hot"),
            "clearing the kitchen note must not touch the order note"
        );
    }

    /// Two lines that become one keep both notes, and a dish the kitchen had is
    /// not asked for again because somebody else pays for it.
    #[test]
    fn a_line_that_becomes_another_keeps_its_note_and_what_the_kitchen_had() {
        let s = store();
        let (paid, staff) = ("latte", "latte|staff:m1");
        set_line_kitchen_note(&s, None, paid, Some("nuts")).unwrap();
        set_line_kitchen_note(&s, None, staff, Some("no ice")).unwrap();
        s.kv_put(K_KITCHEN_SENT, r#"{"latte":1,"latte|staff:m1":2}"#)
            .unwrap();
        rekey_line(&s, None, staff, paid).unwrap();
        assert_eq!(kitchen_notes_map(&s, None).unwrap()[paid], "nuts — no ice");
        let had = kitchen_map(&s, None, K_KITCHEN_SENT).unwrap();
        assert_eq!((had.len(), had[paid]), (1, 3));
        // Another dish: the kitchen has not had it.
        rekey_line(&s, None, paid, "latte|Large|||").unwrap();
        assert_eq!(
            kitchen_map(&s, None, K_KITCHEN_SENT)
                .unwrap()
                .get("latte|Large|||"),
            None
        );
    }

    #[test]
    fn a_blank_kitchen_note_is_the_same_as_no_note() {
        let s = store();
        let views = add(&s, None, "latte", "Latte", 5000).unwrap();
        let key = views[0].key.clone();
        set_line_kitchen_note(&s, None, &key, Some("   ")).unwrap();
        assert_eq!(lines(&s, None).unwrap()[0].kitchen_note, None);
    }

    #[test]
    fn the_cart_level_kitchen_note_is_its_own_slot() {
        let s = store();
        assert_eq!(kitchen_note(&s, None).unwrap(), None);
        set_kitchen_note(&s, None, Some("fire on the pass call")).unwrap();
        assert_eq!(
            kitchen_note(&s, None).unwrap().as_deref(),
            Some("fire on the pass call")
        );
        clear_kitchen_note(&s, None).unwrap();
        assert_eq!(kitchen_note(&s, None).unwrap(), None);
    }

    #[test]
    fn clear_all_kitchen_notes_wipes_the_cart_note_and_every_line_note() {
        let s = store();
        let views = add(&s, None, "latte", "Latte", 5000).unwrap();
        let key = views[0].key.clone();
        set_line_kitchen_note(&s, None, &key, Some("no salt")).unwrap();
        set_kitchen_note(&s, None, Some("rush")).unwrap();
        set_note(&s, None, Some("extra hot")).unwrap(); // untouched by this call

        clear_all_kitchen_notes(&s, None).unwrap();
        assert_eq!(kitchen_note(&s, None).unwrap(), None);
        assert_eq!(lines(&s, None).unwrap()[0].kitchen_note, None);
        assert_eq!(
            note(&s, None).unwrap().as_deref(),
            Some("extra hot"),
            "the order note is a different thing entirely"
        );
    }

    #[test]
    fn clear_all_wipes_every_context_kitchen_note() {
        let s = store();
        let views = add(&s, None, "latte", "Latte", 5000).unwrap();
        set_line_kitchen_note(&s, None, &views[0].key, Some("no salt")).unwrap();
        set_kitchen_note(&s, None, Some("rush")).unwrap();
        clear_all(&s).unwrap();
        assert_eq!(kitchen_note(&s, None).unwrap(), None);
        assert!(lines(&s, None).unwrap().is_empty());
    }

    /// madar-catalog's staff input vectors (the SERVER's input for 75 staff
    /// lines) through this till: the item's `pricing` row in the mirror, a
    /// stored staff line, and the line's `comp_input` — the server's input,
    /// groups and all.
    #[test]
    fn a_staff_lines_input_is_the_servers_through_the_mirror() {
        use madar_catalog::staff::vectors::StaffInputVector;
        let vectors: Vec<StaffInputVector> =
            serde_json::from_str(madar_catalog::vectors::STAFF_INPUT).unwrap();
        let template = madar_catalog::vectors::Vectors::load().items[0]
            .menu_item
            .clone();
        assert!(vectors.len() >= 50);
        for v in &vectors {
            let mut row = template.clone();
            row["id"] = serde_json::json!(v.item.id);
            row["pricing"] = serde_json::to_value(&v.item).unwrap();
            let store = Store::open("").unwrap();
            store
                .kv_put(menu::K_MENU_ITEMS, &serde_json::json!([row]).to_string())
                .unwrap();
            let items = menu::menu_items(&store, "en").unwrap();
            let item = items.iter().find(|i| i.id == v.item.id).unwrap();
            let pricing = PricingMirror::load(&store);
            let line: StoredLine = serde_json::from_value(serde_json::json!({
                "item_id": v.item.id,
                "name": "Staff",
                "unit_price_minor": v.line.unit_price,
                "qty": v.line.quantity,
                "size_label": v.line.size_label,
                "addons": v.line.picks.iter().map(|p| serde_json::json!({
                    "addon_item_id": p.option_id, "name": "pick",
                    "price_modifier_minor": p.unit_price, "qty": p.quantity
                })).collect::<Vec<_>>(),
                "optionals": if v.line.optionals_per_unit == 0 {
                    serde_json::json!([])
                } else {
                    serde_json::json!([{
                        "optional_field_id": "o", "name": "o",
                        "price_minor": v.line.optionals_per_unit
                    }])
                },
            }))
            .unwrap();
            let input = StaffCompLine { line: &line }.comp_input(
                item,
                &[],
                &pricing,
                None,
                v.line.eligible,
            );
            assert_eq!(input, v.expected, "{}", v.name);
        }
    }
}
