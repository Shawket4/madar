//! The item sheet's "Last: Large · Oat milk" chip: an item's most recent
//! configuration sold ON THIS DEVICE, read from the local order rows. A synced
//! sale answers from the feed's `items`; a sale still queued from the lines it
//! was rung with (`ledger::local::LOCAL_ITEMS`), so the sale just rung counts
//! at once, online or not. Reads never touch the network.

use rusqlite::params;
use serde_json::Value;

use crate::cart::AddonSelection;
use crate::customer_profile::{Menu, SoldLine};
use crate::dose::DoseSelection;
use crate::i18n;
use crate::ledger::local::LOCAL_ITEMS;

/// An item as this device last sold it, ready to apply on its sheet.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LastItemConfig {
    pub size_label: Option<String>,
    pub addons: Vec<AddonSelection>,
    /// The doses, in the amounts they were sold in.
    pub doses: Vec<DoseSelection>,
    pub optional_field_ids: Vec<String>,
    /// In the cart line's words: the size, each add-on (`×n` past one), each
    /// optional field, joined by " · ".
    pub words: String,
    /// The chip, in the till's language: "Last: Large · Oat milk".
    pub text: String,
}

/// How many of this device's sales carrying the item the chip looks through
/// for a plain line of it (a combo part or a staff drink is skipped).
const LOOKBACK: i64 = 50;

/// One line of an order row as sold: the feed's named `items` row or the
/// command's own line (`LOCAL_ITEMS`) — the menu item, the size, the add-ons
/// with their counts and amounts, the options, how many, and whether it is PLAIN. A combo's part, a
/// staff drink and a loyalty reward are not the item as a customer ordered
/// it, so they are not plain. `None` for a line that names no menu item.
pub(crate) fn sold_line(l: &Value) -> Option<SoldLine> {
    let item_id = l.get("menu_item_id").and_then(Value::as_str)?.to_string();
    let set = |k: &str| l.get(k).is_some_and(|v| !v.is_null());
    let reward = l.get("is_reward").and_then(Value::as_bool) == Some(true);
    let combo_header = l.get("line_kind").and_then(Value::as_str) == Some("combo");
    if combo_header {
        return None;
    }
    let plain = !reward
        && !["combo", "combo_line_id", "staff_drink", "staff_drink_id"]
            .into_iter()
            .any(set);
    let size = l
        .get("size_label")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let rows = |k: &str| l.get(k).and_then(Value::as_array).into_iter().flatten();
    let addon_id = |a: &Value| Some(a.get("addon_item_id")?.as_str()?.to_string());
    let addons = rows("addons")
        .filter_map(|a| {
            Some(AddonSelection {
                addon_item_id: addon_id(a)?,
                qty: a
                    .get("quantity")
                    .and_then(Value::as_i64)
                    .unwrap_or(1)
                    .max(1),
            })
        })
        .collect();
    let amounts = rows("addons")
        .filter_map(|a| Some((addon_id(a)?, a.get("amount")?.as_f64()?)))
        .collect();
    // The command names them `optional_field_ids`; the feed's lines carry
    // `optionals` rows.
    let optionals = rows("optional_field_ids")
        .chain(rows("optionals").filter_map(|o| o.get("optional_field_id")))
        .filter_map(|id| id.as_str().map(str::to_string))
        .collect();
    let qty = l
        .get("quantity")
        .and_then(Value::as_i64)
        .unwrap_or(1)
        .max(1);
    Some(SoldLine {
        item_id,
        size,
        addons,
        amounts,
        optionals,
        qty,
        plain,
    })
}

/// The last plain line of `item_id` in an order row.
fn sold_in(raw: &Value, item_id: &str) -> Option<SoldLine> {
    let fed = raw
        .get("items")
        .and_then(Value::as_array)
        .filter(|a| !a.is_empty());
    let lines = fed.or_else(|| raw.get(LOCAL_ITEMS).and_then(Value::as_array))?;
    lines
        .iter()
        .rev()
        .filter_map(sold_line)
        .find(|x| x.plain && x.item_id == item_id)
}

impl crate::MadarCore {
    /// This item's most recent configuration sold on THIS device (its device
    /// code, or a row it wrote), newest sale first, voided sales aside — kept
    /// to what the menu still sells, in the cart line's words. `None` when
    /// this device never sold it, or the configuration has nothing to show.
    pub fn last_item_config(&self, item_id: String) -> Option<LastItemConfig> {
        // This device: its code on a synced sale, or a row it wrote itself and
        // the feed has not confirmed yet (a sale rung before the device had a
        // number carries no code).
        let device = self
            .store
            .kv_get(crate::checkout::KEY_DEVICE_CODE)
            .ok()
            .flatten()
            .unwrap_or_default();
        let catalog = self.catalog().ok()?;
        catalog.items.iter().find(|i| i.id == item_id)?;
        let rows: Vec<String> = self
            .store
            .with_conn(|c| {
                let mut st = c.prepare(
                    "SELECT raw FROM ledger_orders
                      WHERE (device_code=?1 AND ?1 <> '' OR origin='local') AND status NOT IN ('voided','cancelled')
                        AND instr(raw, ?2) > 0
                      ORDER BY julianday(created_at) DESC, local_updated_at DESC
                      LIMIT ?3",
                )?;
                let rows = st
                    .query_map(params![device, item_id, LOOKBACK], |r| r.get::<_, String>(0))?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(rows)
            })
            .ok()?;
        let sold = rows
            .iter()
            .find_map(|raw| sold_in(&serde_json::from_str(raw).ok()?, &item_id))?;
        // What the menu still sells; the rest of the sale is dropped.
        let menu = Menu {
            items: &catalog.items,
            addons: &catalog.addons,
            pricing: &catalog.pricing,
        };
        let line = menu.line(&sold, "");
        if line.words.is_empty() {
            return None;
        }
        let text = i18n::tr(&catalog.locale, "order.last_config").replace("{config}", &line.words);
        Some(LastItemConfig {
            size_label: line.size_label,
            addons: line.addons,
            doses: line.doses,
            optional_field_ids: line.optional_field_ids,
            words: line.words,
            text,
        })
    }
}
