//! Manual customers on the till (phase 6): search, add and attach, offline.
//!
//! The list is the feed's `customer` rows (org-wide). A customer added here is
//! written into that same local list at once and queued as `create_customer`
//! with a client-minted id, so it can be attached to a sale before the server
//! has heard of it. The server stores a duplicate phone merged into the live
//! holder and resolves the id on the order, so nothing here dedupes.
//!
//! PDPL: the phone is shown only to `customers.view` holders. Anyone who may
//! attach may still FIND a customer by typing their phone.

use madar_time::ext::*;
use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::MadarCore;

const TYPE: &str = "customer";
const MAX_RESULTS: usize = 50;
/// kv prefix: the customer this device attached to a rung sale, by order key.
const ORDER_CUSTOMER_KV: &str = "order_customer:";
/// kv prefix: the customer this device chose for an OPEN bill, by ticket id.
/// `{"customer_id": null}` is a choice too: the teller took the customer off.
const TICKET_CUSTOMER_KV: &str = "ticket_customer:";
/// The queued choice for a bill the server already has: one op per bill.
pub(crate) const TICKET_CUSTOMER_OP: &str = "ticket-customer:";
/// A customer edited at the till (`update_customer`), queued per edit. Its
/// row is kept the ledger's way while it is queued (`customer_sync`).
pub(crate) const EDIT_OP: &str = crate::customer_sync::EDIT_OP;
pub(crate) const EDIT_OP_PREFIX: &str = "customer-edit:";

/// Who a settle says the bill is for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum BillCustomer {
    /// Nobody spoke: the server carries the bill's own customer onto the sale.
    Unsaid,
    /// This customer, sent on the settle itself.
    Chosen(uuid::Uuid),
    /// The teller took the customer off a bill that had one.
    Removed,
}

/// A saved address on the customer card.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomerAddressView {
    pub id: String,
    /// "Home", "Work" — what the customer called it, when they did.
    pub label: Option<String>,
    /// The address on one line, built from the parts the customer gave.
    pub line: String,
    /// What the driver was told ("ring twice"), when anything.
    pub notes: Option<String>,
    /// How many orders went there; the list is most-used first.
    pub use_count: i32,
    /// The delivery zone it was in, when a branch's zone took it there.
    #[serde(default)]
    pub zone_id: Option<String>,
}

fn kv_choice(raw: Option<String>) -> Option<Option<String>> {
    raw.and_then(|raw| serde_json::from_str::<serde_json::Value>(&raw).ok())
        .map(|v| {
            v.get("customer_id")
                .and_then(|c| c.as_str())
                .map(str::to_string)
        })
}

/// Inside a pull's transaction, after bills changed: the server wins once it
/// has heard this device. A choice still on its way (a queued op) stands; one
/// the server answered stands until the feed shows the bill at or past that
/// answer; a bill from a server that predates `customer_id` keeps the choice,
/// which then rides the settle; a bill settled or voided elsewhere forgets it.
pub(crate) fn feed_settles_ticket_customers(
    tx: &rusqlite::Connection,
    branch: &str,
) -> Result<(), CoreError> {
    use rusqlite::OptionalExtension;
    let choices: Vec<(String, String)> = {
        let mut stmt = tx.prepare("SELECT k, v FROM kv WHERE k LIKE ?1 || '%'")?;
        let rows = stmt.query_map([TICKET_CUSTOMER_KV], |r| Ok((r.get(0)?, r.get(1)?)))?;
        rows.collect::<Result<_, _>>()?
    };
    for (k, v) in choices {
        let Some(ticket) = k.strip_prefix(TICKET_CUSTOMER_KV) else {
            continue;
        };
        let row: Option<(i64, String)> = tx
            .query_row(
                "SELECT seq, data FROM sync_rows WHERE branch_id=?1 AND type='open_ticket' AND id=?2",
                rusqlite::params![branch, ticket],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        let Some((seq, data)) = row else { continue };
        let Ok(data) = serde_json::from_str::<serde_json::Value>(&data) else {
            continue;
        };
        let closed = matches!(
            data.get("status").and_then(|s| s.as_str()),
            Some("settled" | "voided")
        );
        if !closed {
            if data.get("customer_id").is_none() {
                continue;
            }
            let waiting: bool = tx.query_row(
                "SELECT EXISTS(SELECT 1 FROM outbox WHERE (id=?1 OR id LIKE ?1 || ':%') AND status IN ('pending','inflight','dead'))",
                [format!("{TICKET_CUSTOMER_OP}{ticket}")],
                |r| r.get(0),
            )?;
            let sent_seq = serde_json::from_str::<serde_json::Value>(&v)
                .ok()
                .and_then(|v| v.get("sent_seq").and_then(|s| s.as_i64()))
                .unwrap_or(0);
            if waiting || seq < sent_seq {
                continue;
            }
        }
        tx.execute("DELETE FROM kv WHERE k=?1", [&k])?;
    }
    Ok(())
}

/// A customer as the till shows it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomerView {
    pub id: String,
    pub name: String,
    /// `None` without `customers.view`, or when there is no phone.
    pub phone: Option<String>,
    /// Masked for someone who may not see it, e.g. `•••• 4567`.
    pub phone_hint: Option<String>,
    /// The id their loyalty balance lives under, when they are a member. Under
    /// the shared key this IS `id`; a server that predates it may still name a
    /// different one. Either way: `Some` means "offer their loyalty".
    pub loyalty_customer_id: Option<String>,
    /// Added on this till and not yet confirmed by the server.
    pub pending: bool,
    /// A loyalty member. A server that predates the flag says it by sending
    /// `loyalty_customer_id` alone.
    pub is_member: bool,
    /// The balance as the feed last carried it, in words ("120 points").
    /// `None` for a non-member and for a server that does not send balances.
    /// A hint for the picker only — spending goes through a live lookup.
    pub balance_label: Option<String>,
    /// Where the customer first came from (`pos`, `online`, `loyalty`, …).
    pub source: Option<String>,
}

/// A member's loyalty balance as the till's profile shows it, in the
/// programme's own terms. Read from the `customer` feed row (the server keeps
/// it fresh within a minute of a movement) and the branch's programme
/// (`branch_settings.loyalty`): local, so it shows offline.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomerBalanceView {
    /// `points` | `visits`: what the programme collects.
    pub mode: String,
    /// The programme's own card first, then the stamp tracks 2-4 the feed
    /// carries (by position).
    pub cards: Vec<BalanceCardView>,
    /// "As of Dec 12 · 02:05 PM" when this till has not heard the server for
    /// a while (offline, or a feed that stopped); `None` while it is fresh.
    pub as_of_label: Option<String>,
}

/// One card of a member's balance.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct BalanceCardView {
    /// "Points", "Stamps", or a stamp track's own name.
    pub title: String,
    pub balance: i64,
    /// What a reward takes on this card; 0 when the till does not know.
    pub goal: i64,
    /// The balance in words: "120 points", "6 stamps".
    pub value_label: String,
    /// Toward the next reward, `0..=goal` (the rewards earned set aside).
    pub progress: i64,
    /// "2 more to a reward", "A reward is ready", "2 rewards ready"; empty
    /// without a goal.
    pub progress_label: String,
}

/// A feed that has not answered for this long makes the balance "as of".
const BALANCE_STALE_SECS: i64 = 5 * 60;

/// A card's figures in words, from its balance and what a reward takes.
fn balance_card(
    title: String,
    value_label: String,
    balance: i64,
    goal: i64,
    locale: &str,
) -> BalanceCardView {
    let as_i32 = |n: i64| i32::try_from(n.clamp(0, i64::from(i32::MAX))).unwrap_or(i32::MAX);
    let (progress, progress_label) = if goal > 0 {
        let card = madar_loyalty::card::card(as_i32(balance), as_i32(goal));
        let label = if card.rewards_ready > 0 {
            crate::i18n::tr_count(
                locale,
                "customers.rewards_ready",
                i64::from(card.rewards_ready),
            )
            .replace("{n}", &card.rewards_ready.to_string())
        } else {
            crate::i18n::tr(locale, "customers.to_reward")
                .replace("{n}", &card.points_to_next_reward.to_string())
        };
        (i64::from(card.progress_to_next), label)
    } else {
        (0, String::new())
    };
    BalanceCardView {
        title,
        balance: balance.max(0),
        goal: goal.max(0),
        value_label,
        progress,
        progress_label,
    }
}

/// [`CustomerBalanceView`] from a member's feed row and the branch's
/// programme, `None` for anyone who is not a member and for a row from a
/// server that does not send balances.
pub(crate) fn balance_view(
    row: &serde_json::Value,
    loyalty: Option<&serde_json::Value>,
    as_of_label: Option<String>,
    locale: &str,
) -> Option<CustomerBalanceView> {
    member_id(row)?;
    let mode = loyalty
        .map(|v| crate::loyalty::settings_from_value(Some(v)).mode)
        .filter(|m| !m.is_empty())
        .unwrap_or_else(|| "points".into());
    let visits = mode == "visits";
    let balance = row
        .get(if visits {
            "visits_balance"
        } else {
            "points_balance"
        })?
        .as_i64()?;
    let tracks = loyalty
        .and_then(|v| v.get("tracks"))
        .and_then(|t| t.as_array())
        .cloned()
        .unwrap_or_default();
    let size_of = |pos: i64| {
        tracks
            .iter()
            .find(|t| t.get("position").and_then(|p| p.as_i64()) == Some(pos))
            .and_then(|t| t.get("size").and_then(|s| s.as_i64()))
    };
    // Track 1 is the programme's own card: its size is the programme's.
    let goal = loyalty
        .and_then(|v| v.get("card_size"))
        .and_then(|s| s.as_i64())
        .or_else(|| size_of(1))
        .unwrap_or(0);
    let stamps = |n: i64| {
        crate::i18n::tr_count(locale, "customers.n_stamps", n).replace("{n}", &n.to_string())
    };
    let (title, words) = if visits {
        (
            crate::i18n::tr(locale, "customers.balance_stamps"),
            stamps(balance),
        )
    } else {
        (
            crate::i18n::tr(locale, "customers.balance_points"),
            format!("{balance} {}", crate::loyalty::balance_label(&mode, locale)),
        )
    };
    let mut cards = vec![balance_card(title, words, balance, goal, locale)];
    // The stamp tracks 2-4, only from a server that sends their balances.
    if visits && row.get("track_balances").is_some() {
        let held = row.get("track_balances").and_then(|t| t.as_object());
        for t in tracks.iter().filter(|t| {
            t.get("position")
                .and_then(|p| p.as_i64())
                .is_some_and(|p| p > 1)
        }) {
            let pos = t
                .get("position")
                .and_then(|p| p.as_i64())
                .unwrap_or_default();
            let name = |k: &str| {
                t.get(k)
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
            };
            let title = crate::menu::pick_lang(
                name("name_en").unwrap_or_default(),
                name("name_ar").unwrap_or_default(),
                locale,
            );
            let title = if title.trim().is_empty() {
                crate::i18n::tr(locale, "customers.balance_stamps")
            } else {
                title
            };
            let n = held
                .and_then(|h| h.get(&pos.to_string()))
                .and_then(|v| v.as_i64())
                .unwrap_or(0);
            cards.push(balance_card(
                title,
                stamps(n),
                n,
                size_of(pos).unwrap_or(0),
                locale,
            ));
        }
    }
    Some(CustomerBalanceView {
        mode,
        cards,
        as_of_label,
    })
}

/// The canonical key a phone is matched by (see [`crate::phone`]).
pub(crate) fn phone_key(phone: &str) -> Option<String> {
    crate::phone::canonical(phone)
}

/// A number as somebody types it to ring it: `01001234567`, and `00…` for one
/// from abroad. The stored form (`201001234567`) rings nobody. Typed back at a
/// till it is the same customer ([`phone_key`]).
pub(crate) fn dialled(phone: &str) -> String {
    match crate::phone::canonical(phone) {
        Some(p) if p.starts_with("20") => format!("0{}", &p[2..]),
        Some(p) => format!("00{p}"),
        None => phone.to_string(),
    }
}

/// The key a ROW is matched by. Derived from its `phone` rather than trusted
/// from its stored `phone_key`: a server that predates the canonical form still
/// sends the local `01…` key, and both must meet a query in the same form.
pub(crate) fn row_key(row: &serde_json::Value) -> Option<String> {
    let s = |k: &str| row.get(k).and_then(|v| v.as_str());
    s("phone")
        .and_then(phone_key)
        .or_else(|| s("phone_key").and_then(phone_key))
        // Not a number the rule accepts: still findable by the digits it has.
        .or_else(|| {
            s("phone_key")
                .or(s("phone"))
                .map(crate::phone::digits)
                .filter(|d| !d.is_empty())
        })
}

/// The customer the SERVER's copy of a sale names: `None` when the row does
/// not say (a server that predates the field, or a local row), `Some(None)`
/// when it says nobody. The id is read through the typed model. The model
/// cannot tell "nobody" from "not said" (one `Option`), and that difference is
/// exactly a server that predates the field — so only THAT is asked of the raw
/// row, as is a row the model cannot decode (a sale rung here, not yet synced).
fn server_customer(row: &serde_json::Value) -> Option<Option<String>> {
    match crate::ledger::views::decode_order_full(row).and_then(|full| full.customer_id.flatten()) {
        Some(id) => Some(Some(id.to_string())),
        None => row
            .get("customer_id")
            .map(|c| c.as_str().map(str::to_string)),
    }
}

/// One saved address in words: the place, then the unit and floor inside it,
/// then the street line and the landmark — whichever of them were given.
fn address_view(a: &madar_api::models::CustomerAddress) -> CustomerAddressView {
    let part = |o: &Option<Option<String>>| {
        o.clone()
            .flatten()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
    };
    let line = [
        &a.place_name,
        &a.unit_number,
        &a.floor,
        &a.address_line,
        &a.landmark,
    ]
    .into_iter()
    .filter_map(part)
    .collect::<Vec<_>>()
    .join(" · ");
    CustomerAddressView {
        id: a.id.to_string(),
        label: part(&a.label),
        line,
        notes: part(&a.delivery_notes),
        use_count: a.use_count,
        zone_id: a.delivery_zone_id.flatten().map(|z| z.to_string()),
    }
}

fn hint(phone: &str) -> Option<String> {
    let d = crate::phone::digits(phone);
    (d.len() >= 4).then(|| format!("•••• {}", &d[d.len() - 4..]))
}

/// The id a row's loyalty lives under: the one it names, else its own when the
/// server flags it a member (the shared key).
pub(crate) fn member_id(row: &serde_json::Value) -> Option<String> {
    let s = |k: &str| row.get(k).and_then(|v| v.as_str()).map(str::to_string);
    s("loyalty_customer_id").or_else(|| {
        row.get("is_member")
            .and_then(|v| v.as_bool())
            .unwrap_or(false)
            .then(|| s("id"))
            .flatten()
    })
}

/// `mode` is the branch's programme (`points` / `visits`): which of the two
/// balances the row carries is the one this shop's customers count.
#[cfg(test)]
fn view(
    row: &serde_json::Value,
    may_see_phone: bool,
    pending: bool,
    mode: &str,
    locale: &str,
) -> Option<CustomerView> {
    view_with_goal(row, may_see_phone, pending, mode, None, locale)
}

/// Queue `op` in place of the one of its id that waits: a new row, so a reader of
/// the queue meets it as the act it is.
fn queue_instead(
    tx: &rusqlite::Connection,
    op: &crate::store::NewOutboxOp,
) -> rusqlite::Result<()> {
    use rusqlite::OptionalExtension;
    let old: Option<i64> = tx
        .query_row(
            "DELETE FROM outbox WHERE id=?1 AND status IN ('pending','dead','acked') RETURNING seq",
            [&op.id],
            |r| r.get(0),
        )
        .optional()?;
    let seq = crate::store::enqueue_on(tx, op)?;
    if let Some(old) = old {
        tx.execute(
            "UPDATE outbox SET depends_on_seq=?2 WHERE depends_on_seq=?1",
            rusqlite::params![old, seq],
        )?;
    }
    Ok(())
}

/// A member's balance in the programme's own terms: points as points; a
/// visits programme as stamps, and as progress to its reward when the card
/// has a goal ("6 / 8 to a reward"). Never a bare count of "orders" beside a
/// different count of visits (owner, 2026-12-12).
fn balance_words(balance: i64, mode: &str, goal: Option<i64>, locale: &str) -> String {
    match (mode, goal.filter(|g| *g > 0)) {
        // A full card says what it is worth now, never "18 / 8".
        ("visits", Some(goal)) if balance >= goal => {
            let ready = balance / goal;
            crate::i18n::tr_count(locale, "customers.rewards_ready", ready)
                .replace("{n}", &ready.to_string())
        }
        ("visits", Some(goal)) => crate::i18n::tr(locale, "customers.stamps_progress")
            .replace("{n}", &balance.to_string())
            .replace("{goal}", &goal.to_string()),
        ("visits", None) => crate::i18n::tr_count(locale, "customers.n_stamps", balance)
            .replace("{n}", &balance.to_string()),
        _ => format!("{balance} {}", crate::loyalty::balance_label(mode, locale)),
    }
}

/// [`view`], with the stamp card's goal (track 1's size) when the branch's
/// programme has one.
fn view_with_goal(
    row: &serde_json::Value,
    may_see_phone: bool,
    pending: bool,
    mode: &str,
    goal: Option<i64>,
    locale: &str,
) -> Option<CustomerView> {
    let s = |k: &str| row.get(k).and_then(|v| v.as_str()).map(str::to_string);
    let phone = s("phone").filter(|p| !p.trim().is_empty());
    let loyalty_customer_id = member_id(row);
    let balance = row
        .get(if mode == "visits" {
            "visits_balance"
        } else {
            "points_balance"
        })
        .and_then(|v| v.as_i64());
    Some(CustomerView {
        id: s("id")?,
        name: s("name")?,
        phone_hint: phone.as_deref().and_then(hint),
        phone: phone.filter(|_| may_see_phone),
        is_member: loyalty_customer_id.is_some(),
        balance_label: balance
            .filter(|_| loyalty_customer_id.is_some())
            .map(|b| balance_words(b, mode, goal, locale)),
        loyalty_customer_id,
        pending,
        source: s("source"),
    })
}

/// The row a loyalty member is: their own id first (the shared key), else the
/// row that names them.
fn member_row<'a>(rows: &'a [serde_json::Value], member_id: &str) -> Option<&'a serde_json::Value> {
    let s = |r: &'a serde_json::Value, k: &str| r.get(k).and_then(|v| v.as_str());
    rows.iter()
        .find(|r| s(r, "id") == Some(member_id))
        .or_else(|| {
            rows.iter()
                .find(|r| s(r, "loyalty_customer_id") == Some(member_id))
        })
}

/// A name as every search compares it, never as it is shown: lower case, no
/// accents, and Arabic as people type it: no vowel marks or tatweel, one alef
/// for every alef, haa for taa marbuta, yaa for alef maqsura, a hamza left off
/// its seat, digits as 0-9. The same rule as Flutter's `foldForSearch`.
pub(crate) fn search_text(s: &str) -> String {
    let folded: String = s
        .to_lowercase()
        .chars()
        .filter_map(|c| {
            Some(match c {
                '\u{0300}'..='\u{036F}'
                | '\u{0610}'..='\u{061A}'
                | '\u{0640}'
                | '\u{064B}'..='\u{065F}'
                | '\u{0670}'
                | '\u{06D6}'..='\u{06ED}' => return None,
                'أ' | 'إ' | 'آ' | 'ٱ' => 'ا',
                'ة' => 'ه',
                'ى' | 'ئ' => 'ي',
                'ؤ' => 'و',
                '٠'..='٩' => char::from(b'0' + (c as u32 - 0x0660) as u8),
                '۰'..='۹' => char::from(b'0' + (c as u32 - 0x06F0) as u8),
                'à'..='å' => 'a',
                'ç' => 'c',
                'è'..='ë' => 'e',
                'ì'..='ï' => 'i',
                'ñ' => 'n',
                'ò'..='ö' => 'o',
                'ù'..='ü' => 'u',
                'ý' | 'ÿ' => 'y',
                _ => c,
            })
        })
        .collect();
    folded.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Rank rows for a query: phone digits match by key; text by name prefix, then
/// word prefix, then contains. An empty query lists by name.
pub(crate) fn search_rows(rows: &[serde_json::Value], query: &str) -> Vec<serde_json::Value> {
    let mut hits: Vec<(u8, String, serde_json::Value)> = rank_rows(rows, query)
        .into_iter()
        .map(|(rank, r)| {
            let lname = r
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_lowercase();
            (rank, lname, r)
        })
        .collect();
    hits.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    hits.into_iter()
        .map(|(_, _, r)| r)
        .take(MAX_RESULTS)
        .collect()
}

/// Every row `query` matches, with its rank: 0 is the best (a whole phone
/// number, or a name that starts with the query), then word prefix (1) and
/// contains (2); an empty query matches everyone at 3. Unsorted and uncapped:
/// the picker sorts by rank then name ([`search_rows`]), the Customers tab by
/// recency (`customer_profile::customers_page`).
pub(crate) fn rank_rows(rows: &[serde_json::Value], query: &str) -> Vec<(u8, serde_json::Value)> {
    let q = query.trim().to_lowercase();
    let digits = crate::phone::digits(&q);
    // A part of a number typed the international way (`0020…`) sits in the key
    // without its `00`.
    let part = digits.strip_prefix("00").unwrap_or(&digits).to_string();
    let phone_query =
        digits.len() >= 3 && digits.len() * 2 >= q.chars().filter(|c| !c.is_whitespace()).count();
    let key_q = phone_key(&q);
    let words = search_text(query);
    rows.iter()
        .filter_map(|r| {
            let name = r.get("name").and_then(|v| v.as_str())?.to_string();
            let lname = search_text(&name);
            let rank = if q.is_empty() {
                3
            } else if phone_query {
                let key = row_key(r)?;
                // A whole number meets the key in canonical form. A part of one
                // (the last four, or a local `010…` still being typed) is found
                // inside it: `0` + national is always inside `20` + national.
                match &key_q {
                    Some(k) if key == *k => 0,
                    _ if key.contains(&part) => 1,
                    _ => return None,
                }
            } else if lname.starts_with(&words) {
                0
            } else if lname.split_whitespace().any(|w| w.starts_with(&words)) {
                1
            } else if lname.contains(&words) {
                2
            } else {
                return None;
            };
            Some((rank, r.clone()))
        })
        .collect()
}

impl MadarCore {
    /// Every customer row, without the taste profile each carries (the
    /// picker, the tap and the name lookups read names and numbers only, and
    /// a profile is a few KB a row: review U1, S7).
    pub(crate) fn customer_rows(&self, branch: &str) -> Vec<serde_json::Value> {
        self.store
            .with_conn(|c| {
                let mut st = c.prepare_cached(
                    "SELECT json_remove(data, '$.profile') FROM sync_rows WHERE branch_id=?1 AND type=?2 ORDER BY id",
                )?;
                let v = st
                    .query_map(rusqlite::params![branch, TYPE], |r| r.get::<_, String>(0))?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(v)
            })
            .unwrap_or_default()
            .into_iter()
            .filter_map(|s| serde_json::from_str(&s).ok())
            .collect()
    }

    /// One customer row by its id (the primary key), without its profile.
    pub(crate) fn customer_row_slim(&self, branch: &str, id: &str) -> Option<serde_json::Value> {
        use rusqlite::OptionalExtension;
        self.store
            .with_conn(|c| {
                Ok(c.prepare_cached(
                    "SELECT json_remove(data, '$.profile') FROM sync_rows WHERE branch_id=?1 AND type=?2 AND id=?3",
                )?
                .query_row(rusqlite::params![branch, TYPE, id], |r| r.get::<_, String>(0))
                .optional()?)
            })
            .ok()
            .flatten()
            .and_then(|s| serde_json::from_str(&s).ok())
    }

    /// The customers with an add or an edit of this device's still queued
    /// (the "not synced" mark).
    fn pending_customer_ids(&self) -> std::collections::HashSet<String> {
        self.store
            .with_conn(crate::customer_sync::pending_ids)
            .unwrap_or_default()
    }

    fn require_cap(&self, key: &str) -> Result<(), CoreError> {
        if self.can(key.to_string()) {
            Ok(())
        } else {
            Err(CoreError::Forbidden {
                resource: "customers".into(),
                action: key.to_string(),
            })
        }
    }

    /// What every projection of a row needs: may the phone be shown, which ids
    /// are still queued, and the programme + language a balance is worded in.
    pub(crate) fn view_of(&self) -> impl Fn(&serde_json::Value) -> Option<CustomerView> {
        let see = self.can("customers.view".into());
        let pending = self.pending_customer_ids();
        let locale = self.current_locale();
        let loyalty = self
            .branch_field::<serde_json::Value>(crate::branch_reads::F_LOYALTY)
            .ok()
            .and_then(|f| f.value());
        let mode = loyalty
            .as_ref()
            .map(|v| crate::loyalty::settings_from_value(Some(v)).mode)
            .unwrap_or_default();
        // The stamp card's goal: the programme's own card size (the feed's
        // `card_size`), else track 1's size, when the feed says either.
        let goal = loyalty
            .as_ref()
            .and_then(|v| v.get("card_size"))
            .and_then(|s| s.as_i64())
            .or_else(|| {
                loyalty
                    .as_ref()
                    .and_then(|v| v.get("tracks"))
                    .and_then(|t| t.as_array())
                    .and_then(|t| {
                        t.iter()
                            .find(|x| x.get("position").and_then(|p| p.as_i64()) == Some(1))
                    })
                    .and_then(|x| x.get("size").and_then(|s| s.as_i64()))
            });
        move |r| {
            let id = r.get("id").and_then(|v| v.as_str()).unwrap_or_default();
            view_with_goal(r, see, pending.contains(id), &mode, goal, &locale)
        }
    }

    /// Customers matching `query` (name, or phone digits), best first. Needs
    /// `customers.attach` or `customers.view`.
    pub fn search_customers(&self, query: String) -> Result<Vec<CustomerView>, CoreError> {
        if !self.can("customers.attach".into()) {
            self.require_cap("customers.view")?;
        }
        let branch = self.session_branch_id()?;
        let view = self.view_of();
        Ok(search_rows(&self.customer_rows(&branch), &query)
            .iter()
            .filter_map(view)
            .collect())
    }

    /// A member's loyalty balance for their profile, in the programme's own
    /// terms (points; or stamps with what is left to a reward), from the
    /// till's own rows: it shows offline, marked "as of" when the till has
    /// not heard the server for a while. `None` for anyone who is not a
    /// member, and wherever the server has not sent a balance (an older
    /// server: the profile then says "Member" alone). Spending still re-reads
    /// the card live (`loyalty_refresh`). Local; no network.
    pub fn customer_balance(
        &self,
        customer_id: String,
    ) -> Result<Option<CustomerBalanceView>, CoreError> {
        let branch = self.session_branch_id()?;
        let row = self
            .customer_row_slim(&branch, &customer_id)
            .or_else(|| member_row(&self.customer_rows(&branch), &customer_id).cloned());
        let Some(row) = row else { return Ok(None) };
        let loyalty = self
            .branch_field::<serde_json::Value>(crate::branch_reads::F_LOYALTY)
            .ok()
            .and_then(|f| f.value());
        let as_of = self
            .store
            .kv_get(&format!("{}{branch}", crate::sync_pull::K_LAST_OK))
            .ok()
            .flatten()
            .filter(|at| {
                madar_time::wire::parse_rfc3339(at).is_some_and(|t| {
                    (self.corrected_now() - t).whole_seconds() > BALANCE_STALE_SECS
                })
            })
            .map(|at| {
                crate::i18n::tr(&self.current_locale(), "customers.balance_as_of")
                    .replace("{time}", &self.format_stamp(at))
            });
        Ok(balance_view(
            &row,
            loyalty.as_ref(),
            as_of,
            &self.current_locale(),
        ))
    }

    /// One customer from the local list (an attached sale shows its name).
    pub fn customer_by_id(&self, id: String) -> Result<Option<CustomerView>, CoreError> {
        let branch = self.session_branch_id()?;
        Ok(self
            .customer_row_slim(&branch, &id)
            .as_ref()
            .and_then(self.view_of()))
    }

    /// The customer this till holds under a phone number, whichever way it is
    /// typed: "New customer" offers them instead of adding a second one the
    /// server would only merge into them (review U1, S10). `None` for a
    /// number nobody here has, or one the phone rule refuses.
    pub fn customer_with_phone(&self, phone: String) -> Result<Option<CustomerView>, CoreError> {
        if !self.can("customers.attach".into()) {
            self.require_cap("customers.view")?;
        }
        let Some(key) = phone_key(phone.trim()) else {
            return Ok(None);
        };
        let branch = self.session_branch_id()?;
        Ok(self
            .customer_rows(&branch)
            .iter()
            .find(|r| row_key(r).as_deref() == Some(key.as_str()))
            .and_then(self.view_of()))
    }

    /// The customer a loyalty member IS, from the local list: the row under the
    /// member's own id (the shared key), else the row a server that predates it
    /// linked to the member. `None` when this till holds neither — the member
    /// is then known to the sale by their loyalty id alone.
    pub fn customer_for_member(
        &self,
        member_id: String,
    ) -> Result<Option<CustomerView>, CoreError> {
        let branch = self.session_branch_id()?;
        Ok(member_row(&self.customer_rows(&branch), &member_id).and_then(self.view_of()))
    }

    /// The name of the customer an "add points" press is for, when this till's
    /// own list knows them: the row under `customer_id` (a member's shared key,
    /// or the row linked to them), else the one row a typed phone belongs to.
    /// `None` for anyone this till has not been sent, and for a card token: the
    /// list holds no card tokens, so only the server can say whose a card is.
    /// Local; no network.
    pub(crate) fn known_customer_name(
        &self,
        customer_id: Option<&str>,
        phone: Option<&str>,
    ) -> Option<String> {
        let branch = self.session_branch_id().ok()?;
        let rows = self.customer_rows(&branch);
        let by_id = customer_id.and_then(|id| member_row(&rows, id));
        let by_phone = || {
            let key = phone.and_then(phone_key)?;
            rows.iter()
                .find(|r| row_key(r).as_deref() == Some(key.as_str()))
        };
        by_id
            .or_else(by_phone)
            .and_then(|r| r.get("name").and_then(|v| v.as_str()))
            .map(str::trim)
            .filter(|n| !n.is_empty())
            .map(str::to_string)
    }

    /// The ONE person a sale names, as the pair the wire still carries.
    ///
    /// `loyalty_customer_id` is the member whose balance the sale spends (only
    /// ever sent with redemptions); `customer_id` is who bought it. They must
    /// never name two people, so the member decides: the customer becomes the
    /// member's own row. A server that predates the shared key may hold the
    /// member under an id `customers` has never heard of, so the member's id is
    /// sent as `customer_id` ONLY when the local list has that row; failing
    /// that the row linked to the member; failing that, nobody — the sale goes
    /// out with the loyalty id alone, as it always has. Never an error: a sale
    /// is not refused over who bought it.
    pub(crate) fn one_person(
        &self,
        customer_id: Option<String>,
        loyalty_customer_id: Option<String>,
    ) -> (Option<String>, Option<String>) {
        let Some(member) = loyalty_customer_id.filter(|m| !m.trim().is_empty()) else {
            return (customer_id, None);
        };
        let rows = self
            .session_branch_id()
            .map(|b| self.customer_rows(&b))
            .unwrap_or_default();
        let resolved = member_row(&rows, &member)
            .and_then(|r| r.get("id").and_then(|v| v.as_str()).map(str::to_string));
        if customer_id.is_some() && customer_id != resolved {
            crate::obs::capture_bg_warning(
                "customers.one_person",
                "a sale named a customer who is not its member; the member stands",
            );
        }
        (resolved, Some(member))
    }

    /// Attach a customer to a sale that is already rung — a settled bill, a
    /// finalized online order, a sale in the history — or, with no
    /// `customer_id`, take the customer off it. Needs `customers.attach`.
    ///
    /// Offline-first: the choice shows at once and reaches the server through
    /// the queue (`attach_customer`), behind the sale itself when that sale —
    /// or the customer — has not synced yet. `order_id` is whatever names the
    /// sale here: its server id, its client key, or the ticket it settled.
    /// One op per sale: choosing again before it is sent replaces the choice.
    /// Returns true while the attach is still queued.
    pub fn attach_customer(
        &self,
        order_id: String,
        customer_id: Option<String>,
    ) -> Result<bool, CoreError> {
        self.require_cap("customers.attach")?;
        let order_id = order_id.trim().to_string();
        if order_id.is_empty() {
            return Err(CoreError::Validation {
                field: "order_id".into(),
                detail: "no order to attach to".into(),
            });
        }
        let customer_id = customer_id
            .map(|c| c.trim().to_string())
            .filter(|c| !c.is_empty());
        // The sale's own key on this device, when it holds the row.
        let okey = self
            .order_key_of(&order_id)?
            .unwrap_or_else(|| order_id.clone());
        self.queue_attach(&okey, customer_id)
    }

    /// Queue the attach for the sale keyed `okey` (no permission asked: the
    /// callers have). One op per sale; the latest choice replaces a waiting one.
    pub(crate) fn queue_attach(
        &self,
        okey: &str,
        customer_id: Option<String>,
    ) -> Result<bool, CoreError> {
        let okey = okey.to_string();
        let op_id = format!("attach:{okey}");
        // Behind the sale's own create (a counter sale is queued under its key,
        // a settle under `<ticket>:settle`) and behind the customer's: the one
        // queued last is named here, `Store::must_wait` asks for the others.
        let mut gates = vec![
            self.store.live_seq_of(&okey)?,
            self.store.live_seq_of(&format!("{okey}:settle"))?,
        ];
        if let Some(c) = &customer_id {
            gates.push(self.store.live_seq_of(&format!("customer:{c}"))?);
        }
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op = crate::store::NewOutboxOp {
            id: op_id.clone(),
            op_type: "attach_customer".into(),
            idempotency_key: op_id.clone(),
            payload: serde_json::json!({ "order_id": okey, "customer_id": customer_id })
                .to_string(),
            event_at: self.corrected_now().rfc3339(),
            depends_on_seq: gates.into_iter().flatten().max(),
            user_id,
            clock_offset_ms,
            entity_type: Some("order_customer".into()),
            entity_id: Some(okey.clone()),
            ..Default::default()
        };
        // Where the branch has a hub, what was chosen before may be in the shop's
        // log already: every choice is a row of its own, and the last one stands.
        let each = self.hub_on();
        let reading = self.hub_not_following();
        self.store.with_tx_touch(|tx, touched| {
            // An attach this sale already SENT is history: the new choice is a
            // new op under the same key. One still waiting is simply replaced
            // (the latest choice wins); one in flight is left to land and the
            // new choice follows it.
            tx.execute("DELETE FROM outbox WHERE id=?1 AND status='acked'", [&op_id])?;
            let inflight: Option<i64> = {
                use rusqlite::OptionalExtension;
                tx.query_row("SELECT seq FROM outbox WHERE id=?1 AND status='inflight'", [&op_id], |r| r.get(0)).optional()?
            };
            match inflight {
                Some(seq) => {
                    let id = format!("{op_id}:{}", uuid::Uuid::new_v4());
                    crate::store::enqueue_on(tx, &crate::store::NewOutboxOp {
                        id: id.clone(),
                        idempotency_key: id,
                        depends_on_seq: Some(op.depends_on_seq.map_or(seq, |d| d.max(seq))),
                        ..op.clone()
                    })?;
                }
                None if each => queue_instead(tx, &op)?,
                None => {
                    crate::store::enqueue_on(tx, &op)?;
                    tx.execute(
                        "UPDATE outbox SET payload=?2, event_at=?3, depends_on_seq=?4, status='pending',
                                attempts=0, next_attempt_at=0, last_error=NULL, failing_since=NULL
                          WHERE id=?1 AND status IN ('pending','dead')",
                        rusqlite::params![op_id, op.payload, op.event_at, op.depends_on_seq],
                    )?;
                }
            }
            // What this device shows for the sale until the server's row says it.
            tx.execute(
                "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                 ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                rusqlite::params![
                    format!("{ORDER_CUSTOMER_KV}{okey}"),
                    serde_json::json!({ "customer_id": customer_id }).to_string(),
                    op.event_at
                ],
            )?;
            touched.extend(crate::changes::tables_for_op("attach_customer"));
            Ok(())
        })?;
        drop(reading);
        self.send_in_background(Vec::new());
        Ok(self.store.live_seq_of(&op_id)?.is_some())
    }

    /// The customer on a rung sale, by any of its ids. This device's own choice
    /// stands while it is queued, and after that wherever the server's row does
    /// not carry `customer_id` at all (a server that predates it).
    pub fn order_customer(&self, order_id: String) -> Result<Option<CustomerView>, CoreError> {
        let okey = self
            .order_key_of(&order_id)?
            .unwrap_or_else(|| order_id.clone());
        let chosen = kv_choice(self.store.kv_get(&format!("{ORDER_CUSTOMER_KV}{okey}"))?);
        // Still on its way: an attach, or the settle that carries the choice.
        let queued = self.store.live_seq_of(&format!("attach:{okey}"))?.is_some()
            || self.store.live_seq_of(&format!("{okey}:settle"))?.is_some();
        let synced: Option<Option<String>> = self.store.with_conn(|c| {
            use rusqlite::OptionalExtension;
            let raw: Option<String> = c
                .query_row(
                    "SELECT raw FROM ledger_orders WHERE okey=?1",
                    [&okey],
                    |r| r.get(0),
                )
                .optional()?;
            Ok(raw
                .and_then(|r| serde_json::from_str::<serde_json::Value>(&r).ok())
                .and_then(|v| server_customer(&v)))
        })?;
        let id = match (queued, chosen, synced) {
            (true, Some(mine), _) => mine,
            (_, _, Some(server)) => server,
            (_, mine, None) => mine.flatten(),
        };
        match id {
            Some(id) => self.customer_by_id(id),
            None => Ok(None),
        }
    }

    /// Choose the customer an OPEN bill is for — or, with no `customer_id`,
    /// take them off it. Needs `customers.attach`.
    ///
    /// The choice is kept on this device (it survives a restart and shows on
    /// the bill at once) and rides the bill's settle. A fire still waiting in
    /// the queue takes it along, so the server's bill — and every other till —
    /// knows the customer from the first round.
    pub fn set_ticket_customer(
        &self,
        ticket_id: String,
        customer_id: Option<String>,
    ) -> Result<(), CoreError> {
        self.require_cap("customers.attach")?;
        let ticket_id = ticket_id.trim().to_string();
        if ticket_id.is_empty() {
            return Err(CoreError::Validation {
                field: "ticket_id".into(),
                detail: "no bill to attach to".into(),
            });
        }
        let customer_id = customer_id
            .map(|c| c.trim().to_string())
            .filter(|c| !c.is_empty());
        let customer_gate = match &customer_id {
            Some(c) => self.store.live_seq_of(&format!("customer:{c}"))?,
            None => None,
        };
        let now = self.corrected_now().rfc3339();
        // The server's bill is known to name nobody: taking the customer off
        // is then just forgetting this device's choice, not an act to send.
        let server_names_nobody = self
            .bill_source()
            .iter()
            .find(|v| v.id.to_string() == ticket_id)
            .is_some_and(|v| v.customer_id.flatten().is_none())
            // Unless this till has told it somebody since that copy came down.
            && !self
                .store
                .kv_get(&format!("{TICKET_CUSTOMER_KV}{ticket_id}"))?
                .and_then(|raw| serde_json::from_str::<serde_json::Value>(&raw).ok())
                .is_some_and(|kept| {
                    kept["customer_id"].is_string() && kept.get("sent_seq").is_some()
                });
        // Behind the bill's own fire (in flight, or dead and waiting for a
        // retry) and behind a customer added here whom the server has not met.
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = format!("{TICKET_CUSTOMER_OP}{ticket_id}");
        let op = crate::store::NewOutboxOp {
            id: op_id.clone(),
            op_type: "set_ticket_customer".into(),
            idempotency_key: op_id,
            payload: serde_json::json!({ "ticket_id": ticket_id, "customer_id": customer_id })
                .to_string(),
            event_at: now.clone(),
            depends_on_seq: [self.store.live_seq_of(&ticket_id)?, customer_gate]
                .into_iter()
                .flatten()
                .max(),
            user_id,
            clock_offset_ms,
            ..Default::default()
        };
        // The same: a row the shop's log has read is not changed under it.
        let reading = self.hub_not_following();
        let followed = self.hub_followed();
        self.store.with_tx_touch(|tx, touched| {
            let mut fire_carries = false;
            tx.execute(
                "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                 ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                rusqlite::params![
                    format!("{TICKET_CUSTOMER_KV}{ticket_id}"),
                    serde_json::json!({ "customer_id": customer_id }).to_string(),
                    now
                ],
            )?;
            let mut names_nobody = server_names_nobody;
            // The fire has not left yet: it carries the choice itself.
            let waiting: Option<(i64, String, Option<i64>)> = {
                use rusqlite::OptionalExtension;
                tx.query_row(
                    "SELECT seq, payload, depends_on_seq FROM outbox
                      WHERE id=?1 AND op_type='open_ticket' AND status IN ('pending','dead')",
                    [&ticket_id],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()?
            };
            // The shop knows the bill as it was fired: the choice follows it.
            let waiting = waiting.filter(|(seq, ..)| followed.is_none_or(|at| *seq > at));
            if let Some((seq, payload, dep)) = waiting {
                if let Ok(mut cmd) = serde_json::from_str::<serde_json::Value>(&payload) {
                    if let Some(req) = cmd.get_mut("request").and_then(|r| r.as_object_mut()) {
                        match &customer_id {
                            Some(c) => req.insert("customer_id".into(), serde_json::json!(c)),
                            None => req.remove("customer_id"),
                        };
                        let dep = [dep, customer_gate].into_iter().flatten().max();
                        tx.execute(
                            "UPDATE outbox SET payload=?2, depends_on_seq=?3 WHERE seq=?1",
                            rusqlite::params![seq, cmd.to_string(), dep],
                        )?;
                        names_nobody = true;
                        fire_carries = true;
                    }
                }
            }
            // The server already has the bill: the choice is sent now, so every
            // other till shows it before the settle. One op per bill — a choice
            // still waiting is replaced, one in flight is followed.
            let waiting_choice = "id=?1 OR id LIKE ?1 || ':%'";
            if fire_carries {
                tx.execute(&format!("DELETE FROM outbox WHERE ({waiting_choice}) AND status IN ('pending','dead')"), [&op.id])?;
            } else {
                tx.execute(&format!("DELETE FROM outbox WHERE ({waiting_choice}) AND status='acked'"), [&op.id])?;
                let inflight: Option<i64> = {
                    use rusqlite::OptionalExtension;
                    tx.query_row(
                        &format!("SELECT MAX(seq) FROM outbox WHERE ({waiting_choice}) AND status='inflight'"),
                        [&op.id],
                        |r| r.get::<_, Option<i64>>(0),
                    )
                    .optional()?
                    .flatten()
                };
                if let Some(seq) = inflight {
                    names_nobody = false; // it may be naming somebody right now
                    tx.execute(&format!("DELETE FROM outbox WHERE ({waiting_choice}) AND status IN ('pending','dead')"), [&op.id])?;
                    let id = format!("{}:{}", op.id, uuid::Uuid::new_v4());
                    crate::store::enqueue_on(tx, &crate::store::NewOutboxOp {
                        id: id.clone(),
                        idempotency_key: id,
                        depends_on_seq: Some(op.depends_on_seq.map_or(seq, |d| d.max(seq))),
                        ..op.clone()
                    })?;
                } else if followed.is_some() {
                    names_nobody = false; // an earlier choice may be in the log
                    queue_instead(tx, &op)?;
                } else if customer_id.is_none() && names_nobody {
                    // Nobody there and nobody chosen: a choice never sent is just dropped.
                    tx.execute(&format!("DELETE FROM outbox WHERE ({waiting_choice}) AND status IN ('pending','dead')"), [&op.id])?;
                } else {
                    crate::store::enqueue_on(tx, &op)?;
                    tx.execute(
                        "UPDATE outbox SET payload=?2, event_at=?3, depends_on_seq=?4, status='pending',
                                attempts=0, next_attempt_at=0, last_error=NULL, failing_since=NULL
                          WHERE id=?1 AND status IN ('pending','dead')",
                        rusqlite::params![op.id, op.payload, op.event_at, op.depends_on_seq],
                    )?;
                }
            }
            // "Removed" is kept only where there may be someone to remove.
            if customer_id.is_none() && names_nobody {
                tx.execute("DELETE FROM kv WHERE k=?1", [format!("{TICKET_CUSTOMER_KV}{ticket_id}")])?;
            }
            touched.extend(crate::changes::tables_for_op("set_ticket_customer"));
            Ok(())
        })?;
        drop(reading);
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// The fire was answered: the bill is the server's now, under the server's
    /// id. This device's choice follows it there, marked as sent (the fire
    /// carried it) — a server that ignored it still gets it with the settle.
    pub(crate) fn rekey_ticket_customer(
        &self,
        fired_as: &str,
        server_id: &str,
        horizon: Option<i64>,
    ) {
        let from = format!("{TICKET_CUSTOMER_KV}{fired_as}");
        let Some(choice) = kv_choice(self.store.kv_get(&from).ok().flatten()) else {
            return;
        };
        let moved = self.store.with_tx(|tx| {
            tx.execute("DELETE FROM kv WHERE k=?1", [&from])?;
            tx.execute(
                "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                 ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                rusqlite::params![
                    format!("{TICKET_CUSTOMER_KV}{server_id}"),
                    serde_json::json!({ "customer_id": choice, "sent_seq": horizon.unwrap_or(0) })
                        .to_string(),
                    madar_time::OffsetDateTime::now_utc().rfc3339()
                ],
            )?;
            Ok(())
        });
        if let Err(e) = moved {
            crate::obs::capture_bg_warning("customers.rekey_ticket_customer", e.to_string());
        }
    }

    /// A queued choice was answered. From the answer's horizon on, the bill's
    /// row in the feed is the truth; until that row arrives the choice stands.
    pub(crate) fn note_ticket_customer_sent(&self, payload: &str, horizon: Option<i64>) {
        let Ok(cmd) = serde_json::from_str::<serde_json::Value>(payload) else {
            return;
        };
        let Some(ticket) = cmd.get("ticket_id").and_then(|t| t.as_str()) else {
            return;
        };
        let key = format!("{TICKET_CUSTOMER_KV}{ticket}");
        let Some(choice) = kv_choice(self.store.kv_get(&key).ok().flatten()) else {
            return;
        };
        // A later choice is already waiting: that one speaks for the bill.
        if choice.as_deref() != cmd.get("customer_id").and_then(|c| c.as_str()) {
            return;
        }
        let _ = self.store.kv_put(
            &key,
            &serde_json::json!({ "customer_id": choice, "sent_seq": horizon.unwrap_or(0) })
                .to_string(),
        );
    }

    /// This device's own choice for an open bill: `None` when it never spoke,
    /// `Some(None)` when it took the customer off.
    pub(crate) fn ticket_customer_choice(&self, ticket_id: &str) -> Option<Option<String>> {
        kv_choice(
            self.store
                .kv_get(&format!("{TICKET_CUSTOMER_KV}{ticket_id}"))
                .ok()
                .flatten(),
        )
    }

    /// Bills as this device shows them: its own choice of customer stands over
    /// the server's until the settle carries it there.
    pub(crate) fn with_ticket_customers(
        &self,
        mut bills: Vec<crate::tickets::TicketView>,
    ) -> Vec<crate::tickets::TicketView> {
        let choices: std::collections::HashMap<String, Option<String>> = self
            .store
            .kv_list_prefix(TICKET_CUSTOMER_KV)
            .unwrap_or_default()
            .into_iter()
            .filter_map(|(k, v)| {
                Some((
                    k.strip_prefix(TICKET_CUSTOMER_KV)?.to_string(),
                    kv_choice(Some(v))?,
                ))
            })
            .collect();
        for bill in &mut bills {
            if let Some(choice) = choices.get(&bill.id) {
                bill.customer_id = choice.clone();
            }
        }
        bills
    }

    /// Who a settle names. `explicit` is the caller's pick; without one, this
    /// device's standing choice for the bill. Anyone without
    /// `customers.attach` says nothing — the server would ignore it.
    pub(crate) fn settle_customer(
        &self,
        ticket_id: &str,
        explicit: Option<String>,
    ) -> BillCustomer {
        if !self.can("customers.attach".into()) {
            return BillCustomer::Unsaid;
        }
        let explicit = explicit
            .map(|c| c.trim().to_string())
            .filter(|c| !c.is_empty());
        let choice = match explicit {
            Some(c) => Some(Some(c)),
            // The choice follows a bill that landed to the server's id.
            None => self
                .ticket_customer_choice(ticket_id)
                .or_else(|| self.ticket_customer_choice(&self.server_ticket_id(ticket_id))),
        };
        match choice {
            Some(Some(c)) => uuid::Uuid::parse_str(&c)
                .map(BillCustomer::Chosen)
                .unwrap_or(BillCustomer::Unsaid),
            Some(None) => BillCustomer::Removed,
            _ => BillCustomer::Unsaid,
        }
    }

    /// Inside the settle's own transaction: what this device shows for the
    /// sale from now on, and the open bill's choice is spent.
    pub(crate) fn record_settled_customer(
        tx: &rusqlite::Transaction<'_>,
        ticket_id: &str,
        who: &BillCustomer,
        at: &str,
    ) -> Result<(), CoreError> {
        let id = match who {
            BillCustomer::Unsaid => None,
            BillCustomer::Chosen(c) => Some(Some(c.to_string())),
            BillCustomer::Removed => Some(None),
        };
        if let Some(id) = id {
            tx.execute(
                "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                 ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                rusqlite::params![
                    format!("{ORDER_CUSTOMER_KV}{ticket_id}"),
                    serde_json::json!({ "customer_id": id }).to_string(),
                    at
                ],
            )?;
        }
        tx.execute(
            "DELETE FROM kv WHERE k=?1",
            [format!("{TICKET_CUSTOMER_KV}{ticket_id}")],
        )?;
        // A pick: the settle speaks for the bill now, and a choice still
        // waiting to be sent ahead of it would only say the same thing twice.
        // A removal cannot ride the settle (no customer there means "the
        // bill's own"), so a removal still waiting STAYS ahead of it: the
        // server's bill names nobody by the time the settle lands, and the
        // sale is never theirs, not even until the attach that follows it.
        match who {
            BillCustomer::Chosen(_) => {
                tx.execute(
                    "DELETE FROM outbox WHERE (id=?1 OR id LIKE ?1 || ':%') AND status IN ('pending','dead')",
                    [format!("{TICKET_CUSTOMER_OP}{ticket_id}")],
                )?;
            }
            BillCustomer::Removed => {
                tx.execute(
                    "DELETE FROM outbox WHERE (id=?1 OR id LIKE ?1 || ':%') AND status='dead'",
                    [format!("{TICKET_CUSTOMER_OP}{ticket_id}")],
                )?;
            }
            BillCustomer::Unsaid => {}
        }
        Ok(())
    }

    /// A settle was answered. The settle carried the customer, so normally
    /// there is nothing to do. A server that predates `customer_id` on a
    /// settle ignored it and answers with no customer: the choice then follows
    /// as the queued attach it always was. Never twice — an attach already
    /// waiting (a later choice) is left alone, and it lands after the settle.
    pub(crate) fn reconcile_settled_customer(&self, ticket_id: &str, answer: &serde_json::Value) {
        let Some(Some(mine)) = kv_choice(
            self.store
                .kv_get(&format!("{ORDER_CUSTOMER_KV}{ticket_id}"))
                .ok()
                .flatten(),
        ) else {
            return;
        };
        if answer.get("customer_id").and_then(|c| c.as_str()).is_some() {
            return; // the server spoke (a merged id may read differently; it is the same person)
        }
        if self
            .store
            .live_seq_of(&format!("attach:{ticket_id}"))
            .ok()
            .flatten()
            .is_some()
        {
            return;
        }
        if let Err(e) = self.queue_attach(ticket_id, Some(mine)) {
            crate::obs::capture_bg_warning("customers.reconcile_settle", e.to_string());
        }
    }

    /// A customer's saved addresses, most used first. Online by nature — a
    /// person opened the card — so it goes through the read timeout and fails
    /// offline with a clear error the card words as "not available offline".
    /// Needs `customers.addresses.view`.
    pub async fn customer_addresses(
        &self,
        customer_id: String,
    ) -> Result<Vec<CustomerAddressView>, CoreError> {
        self.require_cap("customers.addresses.view")?;
        if !self.current_session().map(|s| s.online).unwrap_or(false) {
            return Err(CoreError::Offline {
                detail: crate::i18n::tr(&self.current_locale(), "customers.addresses_offline"),
            });
        }
        use madar_api::apis::customers_api as api;
        let config = self.api.config();
        let rows = crate::ledger_ops::within(api::list_customer_addresses(
            &config,
            api::ListCustomerAddressesParams { id: customer_id },
        ))
        .await?;
        Ok(rows.iter().map(address_view).collect())
    }

    /// A sale's key in the local ledger, from its key or its server id.
    fn order_key_of(&self, order_id: &str) -> Result<Option<String>, CoreError> {
        self.store.with_conn(|c| {
            use rusqlite::OptionalExtension;
            Ok(c.query_row(
                "SELECT okey FROM ledger_orders WHERE okey=?1 OR server_id=?1 LIMIT 1",
                [order_id],
                |r| r.get(0),
            )
            .optional()?)
        })
    }

    /// Add a customer on the till. Works offline: the customer is usable at
    /// once and reaches the server through the queue. Needs `customers.create`.
    pub fn create_customer(
        &self,
        name: String,
        phone: Option<String>,
    ) -> Result<CustomerView, CoreError> {
        self.require_cap("customers.create")?;
        let name = name.trim().chars().take(120).collect::<String>();
        if name.is_empty() {
            return Err(CoreError::Validation {
                field: "name".into(),
                detail: crate::i18n::tr(&self.current_locale(), "customers.name_required"),
            });
        }
        // Sent as typed (the server keeps it for display and canonicalises its
        // own key). A number the shared rule refuses is said so here, where it
        // can be retyped, rather than silently dropped.
        let phone = phone
            .map(|p| p.trim().to_string())
            .filter(|p| !p.is_empty());
        if phone.as_deref().is_some_and(|p| phone_key(p).is_none()) {
            return Err(CoreError::Validation {
                field: "phone".into(),
                detail: crate::i18n::tr(&self.current_locale(), "customers.phone_invalid"),
            });
        }
        let branch = self.session_branch_id()?;
        // A number someone here already has: they are the customer (the
        // server would store this one merged into them, and a later edit of
        // "this" customer would rename them). Said by name, as an edit says it.
        if let Some(key) = phone.as_deref().and_then(phone_key) {
            if let Some(holder) = self
                .customer_rows(&branch)
                .iter()
                .find(|r| row_key(r).as_deref() == Some(key.as_str()))
            {
                let who = holder
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or_default();
                return Err(CoreError::Validation {
                    field: "phone".into(),
                    detail: crate::i18n::tr(&self.current_locale(), "customers.phone_taken")
                        .replace("{name}", who),
                });
            }
        }
        let id = uuid::Uuid::new_v4().to_string();
        // The till's clock as corrected against the server, like a sale's: a
        // peer weighs a later edit against it (review U1, S3).
        let now = self.corrected_now().rfc3339();
        let row = serde_json::json!({
            "id": id,
            "name": name,
            "phone": phone,
            "phone_key": phone.as_deref().and_then(phone_key),
            "loyalty_customer_id": null,
            "source": "pos",
            "created_at": now,
            "updated_at": now,
            "_name_at": now,
            "_phone_at": now,
        });
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let payload = serde_json::json!({
            "id": id, "name": name, "phone": phone, "branch_id": branch,
        });
        self.store.enqueue(&crate::store::NewOutboxOp {
            id: format!("customer:{id}"),
            op_type: "create_customer".into(),
            idempotency_key: format!("customer:{id}"),
            payload: payload.to_string(),
            event_at: now,
            user_id,
            clock_offset_ms,
            entity_type: Some(TYPE.into()),
            entity_id: Some(id.clone()),
            ..Default::default()
        })?;
        // Seq 0: any server copy of the row replaces it.
        self.store.with_conn(|c| {
            c.execute(
                "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,0,?4)
                 ON CONFLICT(branch_id,type,id) DO NOTHING",
                rusqlite::params![TYPE, id, branch, row.to_string()],
            )?;
            Ok(())
        })?;
        self.store
            .emit_changes(crate::changes::tables_for_op("create_customer"));
        // The other devices on the LAN list them at once, and keep a backup of
        // the create (`lan_mirror_publish`), like a sale.
        self.send_in_background(vec![format!("customer:{id}")]);
        Ok(self.view_of()(&row).expect("row has id and name"))
    }

    /// Edit a customer's name and/or phone on the till. Needs `customers.edit`.
    ///
    /// `None` leaves a field as it is; an empty phone takes it off (never a
    /// loyalty member's: their card is found by it). A number another customer
    /// already has is refused HERE, by name, from this till's own list — the
    /// server keeps one live customer per number and would otherwise keep the
    /// old one quietly.
    ///
    /// Offline-first, like a sale: the row changes at once, the edit is queued
    /// (`update_customer`, behind the customer's own create when that has not
    /// synced yet) and protects the row from the feed until it lands, LAN peers
    /// show it at once and keep a backup of it, and the server applies it as
    /// of when it was made (a later edit of the same field wins). Returns the
    /// customer as the till now shows them.
    pub fn update_customer(
        &self,
        customer_id: String,
        name: Option<String>,
        phone: Option<String>,
    ) -> Result<CustomerView, CoreError> {
        self.require_cap("customers.edit")?;
        let locale = self.current_locale();
        // An older server refuses the op and would dead-letter it on this
        // till and on every peer that backs it up (review U1, B1).
        if !self.server_takes(EDIT_OP) {
            return Err(CoreError::Validation {
                field: "customer_id".into(),
                detail: crate::i18n::tr(&locale, "customers.edit_not_yet"),
            });
        }
        let branch = self.session_branch_id()?;
        let rows = self.customer_rows(&branch);
        let id_of =
            |r: &serde_json::Value| r.get("id").and_then(|v| v.as_str()).map(str::to_string);
        let Some(cur) = rows
            .iter()
            .find(|r| id_of(r).as_deref() == Some(customer_id.as_str()))
            .cloned()
        else {
            return Err(CoreError::Validation {
                field: "customer_id".into(),
                detail: crate::i18n::tr(&locale, "customers.not_found"),
            });
        };
        let text = |k: &str| cur.get(k).and_then(|v| v.as_str()).map(str::to_string);
        let name = name
            .map(|n| n.trim().chars().take(120).collect::<String>())
            .filter(|n| Some(n.as_str()) != text("name").as_deref());
        if name.as_deref() == Some("") {
            return Err(CoreError::Validation {
                field: "name".into(),
                detail: crate::i18n::tr(&locale, "customers.name_required"),
            });
        }
        let old_phone = text("phone").filter(|p| !p.trim().is_empty());
        let phone = phone.map(|p| p.trim().to_string()).filter(|p| {
            // The same number, however it is typed, is no edit.
            match (phone_key(p), old_phone.as_deref().and_then(phone_key)) {
                (Some(a), Some(b)) => a != b,
                _ => {
                    Some(p.as_str()) != old_phone.as_deref()
                        && !(p.is_empty() && old_phone.is_none())
                }
            }
        });
        if let Some(p) = &phone {
            if p.is_empty() {
                if member_id(&cur).is_some() {
                    return Err(CoreError::Validation {
                        field: "phone".into(),
                        detail: crate::i18n::tr(&locale, "customers.member_needs_phone"),
                    });
                }
            } else {
                let Some(key) = phone_key(p) else {
                    return Err(CoreError::Validation {
                        field: "phone".into(),
                        detail: crate::i18n::tr(&locale, "customers.phone_invalid"),
                    });
                };
                if let Some(holder) = rows.iter().find(|r| {
                    id_of(r).as_deref() != Some(customer_id.as_str())
                        && row_key(r).as_deref() == Some(key.as_str())
                }) {
                    let who = holder
                        .get("name")
                        .and_then(|v| v.as_str())
                        .unwrap_or_default();
                    return Err(CoreError::Validation {
                        field: "phone".into(),
                        detail: crate::i18n::tr(&locale, "customers.phone_taken")
                            .replace("{name}", who),
                    });
                }
            }
        }
        if name.is_none() && phone.is_none() {
            return self.view_of()(&cur).ok_or_else(|| CoreError::Internal {
                detail: "customer row has no name".into(),
            });
        }

        let edit_id = uuid::Uuid::new_v4().to_string();
        let now = self.corrected_now().rfc3339();
        let mut request = serde_json::Map::new();
        if let Some(n) = &name {
            request.insert("name".into(), serde_json::json!(n));
        }
        if let Some(p) = &phone {
            // `""` takes the number off (the server's PATCH rule).
            request.insert("phone".into(), serde_json::json!(p));
        }
        let payload = serde_json::json!({
            "customer_id": customer_id, "edit_id": edit_id, "branch_id": branch,
            "edited_at": now, "request": request,
        });
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = format!("{EDIT_OP_PREFIX}{edit_id}");
        let mut op = crate::store::NewOutboxOp {
            id: op_id.clone(),
            op_type: EDIT_OP.into(),
            idempotency_key: op_id.clone(),
            payload: payload.to_string(),
            event_at: now.clone(),
            user_id,
            clock_offset_ms,
            entity_type: Some(TYPE.into()),
            entity_id: Some(customer_id.clone()),
            ..Default::default()
        };
        self.store.with_tx_touch(|tx, touched| {
            // Behind whatever is live on the customer: their create (this
            // device's, or a peer's backup) and any earlier edit.
            op.depends_on_seq = crate::customer_sync::last_live_seq(tx, &customer_id)?;
            crate::store::enqueue_on(tx, &op)?;
            crate::customer_sync::queued(tx, &branch, &customer_id)?;
            touched.extend(crate::changes::tables_for_op(EDIT_OP));
            Ok(())
        })?;
        self.send_in_background(vec![op_id]);
        self.customer_by_id(customer_id)?
            .ok_or_else(|| CoreError::Internal {
                detail: "customer row has no name".into(),
            })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn rows() -> Vec<serde_json::Value> {
        vec![
            json!({"id": "1", "name": "Mona Adel", "phone": "+20 100 123 4567", "phone_key": "01001234567"}),
            json!({"id": "2", "name": "Omar", "phone": "0111 222 3333", "phone_key": "01112223333"}),
            json!({"id": "3", "name": "Ahmed Monir", "phone": null, "phone_key": null}),
        ]
    }

    fn ids(v: Vec<serde_json::Value>) -> Vec<String> {
        v.iter()
            .map(|r| r["id"].as_str().unwrap().to_string())
            .collect()
    }

    #[test]
    fn search_finds_by_name_prefix_word_and_phone() {
        assert_eq!(
            ids(search_rows(&rows(), "mon")),
            vec!["1", "3"],
            "prefix before word prefix"
        );
        assert_eq!(ids(search_rows(&rows(), "+201001234567")), vec!["1"]);
        assert_eq!(
            ids(search_rows(&rows(), "4567")),
            vec!["1"],
            "the last digits find it"
        );
        assert_eq!(ids(search_rows(&rows(), "")).len(), 3);
        assert!(search_rows(&rows(), "zzz").is_empty());
    }

    #[test]
    fn a_name_is_found_however_it_is_typed() {
        let rows = |name: &str| vec![json!({"id": "1", "name": name})];
        for (typed, name) in [
            ("احمد", "أحمد فؤاد"),
            ("فواد", "أحمد فؤاد"),
            ("فاطمه", "فاطمة"),
            ("مصطفي", "مُصطفى"),
            ("ابراهيم", "إبراهيم"),
            ("renee", "Renée"),
        ] {
            assert_eq!(search_rows(&rows(name), typed).len(), 1, "{typed}: {name}");
        }
        assert!(search_rows(&rows("أحمد"), "حمدي").is_empty());
        assert_eq!(search_text("  شـــاي ٧ "), "شاي 7");
    }

    #[test]
    fn the_phone_is_hidden_without_view_but_hinted() {
        let v = view(&rows()[0], false, false, "points", "en").unwrap();
        assert_eq!(v.phone, None);
        assert_eq!(v.phone_hint.as_deref(), Some("•••• 4567"));
        assert_eq!(
            view(&rows()[0], true, false, "points", "en")
                .unwrap()
                .phone
                .as_deref(),
            Some("+20 100 123 4567")
        );
    }

    /// One query meets every shape a row's key has had: the old server's local
    /// `01…`, the canonical `20…`, and a row with no stored key at all.
    #[test]
    fn a_phone_is_found_whichever_form_the_server_keyed_it_by() {
        let rows = vec![
            json!({"id": "old", "name": "A", "phone": "0100 123 4567", "phone_key": "01001234567"}),
            json!({"id": "new", "name": "B", "phone": "201112223333", "phone_key": "201112223333"}),
            json!({"id": "bare", "name": "C", "phone": "+20 122 333 4444"}),
            // The phone is hidden upstream but the key is not: still found.
            json!({"id": "keyonly", "name": "D", "phone": null, "phone_key": "01555555555"}),
        ];
        for (q, id) in [
            ("01001234567", "old"),
            ("+201001234567", "old"),
            ("00201001234567", "old"),
            ("٠١٠٠١٢٣٤٥٦٧", "old"),
            ("01112223333", "new"),
            ("201112223333", "new"),
            ("1112223333", "new"),
            ("01223334444", "bare"),
            ("01555555555", "keyonly"),
            ("+201555555555", "keyonly"),
        ] {
            assert_eq!(ids(search_rows(&rows, q)), vec![id], "{q}");
        }
        // Still being typed, the local way and the international way.
        assert_eq!(ids(search_rows(&rows, "0100123")), vec!["old"]);
        assert_eq!(ids(search_rows(&rows, "+20111")), vec!["new"]);
        assert_eq!(ids(search_rows(&rows, "0020111")), vec!["new"]);
        assert_eq!(phone_key("0100 123 4567").as_deref(), Some("201001234567"));
    }

    #[test]
    fn a_number_is_shown_as_it_is_dialled() {
        for (stored, shown) in [
            ("201001234567", "01001234567"),
            ("+201001234567", "01001234567"),
            ("20238271234", "0238271234"),
            ("971501234567", "00971501234567"),
            ("by the gate", "by the gate"),
        ] {
            assert_eq!(dialled(stored), shown);
            assert_eq!(phone_key(shown), phone_key(stored), "the same person");
        }
    }

    #[test]
    fn a_member_is_told_by_either_server() {
        // A server that predates the shared key: a separate member id, no flag.
        let old = json!({"id": "c1", "name": "Mona", "loyalty_customer_id": "m9"});
        let v = view(&old, true, false, "points", "en").unwrap();
        assert!(v.is_member);
        assert_eq!(v.loyalty_customer_id.as_deref(), Some("m9"));
        assert_eq!((v.balance_label, v.source), (None, None));
        // The shared key: the member IS the customer, with a balance in the feed.
        let new = json!({"id": "c2", "name": "Omar", "is_member": true, "loyalty_customer_id": "c2",
                         "points_balance": 120, "visits_balance": 4, "source": "loyalty"});
        let v = view(&new, true, false, "points", "en").unwrap();
        assert_eq!(v.loyalty_customer_id.as_deref(), Some("c2"));
        assert_eq!(v.balance_label.as_deref(), Some("120 points"));
        assert_eq!(v.source.as_deref(), Some("loyalty"));
        // A visits programme counts stamps, as progress to its reward when
        // the card has a goal (owner, 2026-12-12: never a bare "orders").
        assert_eq!(
            view(&new, true, false, "visits", "ar")
                .unwrap()
                .balance_label
                .as_deref(),
            Some("4 أختام")
        );
        assert_eq!(
            view(&new, true, false, "visits", "en")
                .unwrap()
                .balance_label
                .as_deref(),
            Some("4 stamps")
        );
        assert_eq!(
            view_with_goal(&new, true, false, "visits", Some(8), "en")
                .unwrap()
                .balance_label
                .as_deref(),
            Some("4 / 8 to a reward")
        );
        // The flag alone is enough; a non-member shows no balance even if one rides along.
        let flagged = json!({"id": "c3", "name": "Sara", "is_member": true});
        assert_eq!(
            view(&flagged, true, false, "points", "en")
                .unwrap()
                .loyalty_customer_id
                .as_deref(),
            Some("c3")
        );
        let plain = json!({"id": "c4", "name": "Ali", "is_member": false, "points_balance": 0});
        let v = view(&plain, true, false, "points", "en").unwrap();
        assert!(!v.is_member && v.balance_label.is_none() && v.loyalty_customer_id.is_none());
    }

    #[test]
    fn a_member_is_their_own_row_first_then_the_row_that_names_them() {
        let rows = vec![
            json!({"id": "c1", "name": "Linked", "loyalty_customer_id": "m1"}),
            json!({"id": "m1", "name": "Shared key"}),
        ];
        assert_eq!(member_row(&rows, "m1").unwrap()["id"], "m1");
        assert_eq!(member_row(&rows[..1], "m1").unwrap()["id"], "c1");
        assert!(member_row(&rows, "m2").is_none());
    }

    /// A member's balance on the profile, in the programme's own terms: points
    /// as points with what is left to a reward; stamps as stamps; the stamp
    /// tracks by their own names; nothing for a non-member or from a server
    /// that sends no balance (the profile then says "Member" alone).
    #[test]
    #[cfg_attr(feature = "edition", ignore = "the edition: it has no loyalty")]
    fn a_members_balance_reads_in_the_programmes_terms() {
        let omar = json!({"id": "c2", "name": "Omar", "is_member": true, "points_balance": 120, "visits_balance": 6});
        let points = json!({"enabled": true, "mode": "points", "card_size": 150});
        let b = balance_view(&omar, Some(&points), None, "en").unwrap();
        assert_eq!(b.mode, "points");
        let c = &b.cards[0];
        assert_eq!(
            (c.title.as_str(), c.value_label.as_str()),
            ("Points", "120 points")
        );
        assert_eq!((c.balance, c.goal, c.progress), (120, 150, 120));
        assert_eq!(c.progress_label, "30 more to a reward");
        assert_eq!(b.cards.len(), 1);

        // Stamps, two rewards earned and two toward the third; the tracks by name.
        let rich = json!({"id": "c2", "name": "Omar", "is_member": true, "visits_balance": 18,
                          "track_balances": {"2": 3}});
        let visits = json!({"enabled": true, "mode": "visits", "card_size": 8,
                            "tracks": [{"position": 1, "name_en": "", "size": null},
                                       {"position": 2, "name_en": "Cakes", "name_ar": "كيك", "size": 4},
                                       {"position": 3, "name_en": "Sandwiches", "size": 6}]});
        let b = balance_view(&rich, Some(&visits), None, "en").unwrap();
        assert_eq!(b.cards.len(), 3);
        assert_eq!(
            (b.cards[0].title.as_str(), b.cards[0].value_label.as_str()),
            ("Stamps", "18 stamps")
        );
        assert_eq!(
            (b.cards[0].progress, b.cards[0].progress_label.as_str()),
            (2, "2 rewards ready")
        );
        assert_eq!(
            (
                b.cards[1].title.as_str(),
                b.cards[1].balance,
                b.cards[1].goal
            ),
            ("Cakes", 3, 4)
        );
        assert_eq!(b.cards[1].progress_label, "1 more to a reward");
        assert_eq!(
            (b.cards[2].title.as_str(), b.cards[2].balance),
            ("Sandwiches", 0)
        );
        let ar = balance_view(&rich, Some(&visits), None, "ar").unwrap();
        assert_eq!(ar.cards[0].title, "الأختام");
        assert_eq!(ar.cards[1].title, "كيك");
        assert_eq!(ar.cards[1].progress_label, "باقي 1 للمكافأة");
        // The screenshots' Mona: 6 stamps on an 8-stamp card.
        let mona =
            json!({"id": "c-mona", "name": "Mona Adel", "is_member": true, "visits_balance": 6});
        let card = json!({"mode": "visits", "card_size": 8});
        let b = balance_view(&mona, Some(&card), None, "en").unwrap();
        assert_eq!(
            (
                b.cards[0].value_label.as_str(),
                b.cards[0].progress,
                b.cards[0].progress_label.as_str()
            ),
            ("6 stamps", 6, "2 more to a reward")
        );
        let b = balance_view(&mona, Some(&card), None, "ar").unwrap();
        assert_eq!(
            (
                b.cards[0].value_label.as_str(),
                b.cards[0].progress_label.as_str()
            ),
            ("6 أختام", "باقي 2 للمكافأة")
        );
        assert_eq!(
            view_with_goal(&mona, true, false, "visits", Some(8), "en")
                .unwrap()
                .balance_label
                .as_deref(),
            Some("6 / 8 to a reward")
        );
        // A card with no known size: the balance alone, no bar.
        let b = balance_view(&omar, Some(&json!({"mode": "visits"})), None, "en").unwrap();
        assert_eq!(
            (b.cards[0].goal, b.cards[0].progress_label.as_str()),
            (0, "")
        );
        // Tracks only from a server that sends their balances.
        assert_eq!(
            balance_view(&omar, Some(&visits), None, "en")
                .unwrap()
                .cards
                .len(),
            1
        );

        let plain = json!({"id": "c4", "name": "Ali", "is_member": false, "points_balance": 0});
        assert!(balance_view(&plain, Some(&points), None, "en").is_none());
        let old_server = json!({"id": "c5", "name": "Sara", "is_member": true});
        assert!(balance_view(&old_server, Some(&points), None, "en").is_none());
        // The chip's words take the programme's card size too.
        assert_eq!(
            view_with_goal(&rich, true, false, "visits", Some(8), "en")
                .unwrap()
                .balance_label
                .as_deref(),
            Some("2 rewards ready")
        );
    }
}
