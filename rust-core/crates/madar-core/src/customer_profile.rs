//! The Customers tab and the customer's profile (owner, 2026-12-12): every
//! customer as a table, most recent first, and what a regular usually has.
//!
//! Everything here is a LOCAL read. The list is the feed's `customer` rows
//! (org-wide, as for the picker). Each row carries the server's figures —
//! `visit_count`, `total_spent`, `last_visit_on`, `created_at` — and a taste
//! `profile` built from the customer's last 50 sales (MadarRust
//! `customer_profile_compute`): the items they order most and how, the add-ons
//! they pick, the exact line they keep ordering ("the usual"), their last
//! order, their usual time of day and how often they come, pickup or dine in,
//! how they pay. No visit times travel: the first and the last visit are
//! shop-local DATES (owner, 2026-12-12); the till reasons with each as that
//! day's noon in the branch zone, so only its day is ever read.
//!
//! `visit_count` null (or absent: an older server) means the server has not
//! worked their history out yet. Then nothing here pretends this till's own
//! sales are the whole of it: no standing, no "customer since", no cadence,
//! and the count reads as "at least" (review U1, S11).
//!
//! What they spend (the totals, the average, how they pay) is shown only to
//! someone who may see customers on the dashboard (`customers.view`, the
//! dashboard's own gate); everyone else sees what they like (S6).
//!
//! The server folds a sale in a minute or so after it lands. Until then, and
//! all the while this till is offline, the sales rung HERE (or mirrored here
//! by a LAN peer) that the profile has not counted yet are folded in on top:
//! a customer served a minute ago shows that visit, their last order, and the
//! drink counted, before any of it syncs. A sale counts as not yet folded in
//! when it is newer than the profile's last visit.
//!
//! The words a teller acts on are decided here, never in Dart: the strength of
//! a habit (`always` / `often` / `sometimes`, colour-coded by the host), the
//! customer's standing (`new` / `regular` / `loyal` / `lapsed`), and the
//! insights ("Usually every 4 days, last seen 12 days ago"). Lines are checked
//! against the menu as it is now: an item no longer sold is shown and cannot
//! be added; a size or add-on no longer sold is left out of what is added.

use std::collections::{BTreeMap, HashMap};

use madar_time::{wire, OffsetDateTime, Tz};
use rusqlite::params;
use serde::Deserialize;
use serde_json::Value;

use crate::cart::{self, AddonSelection};
use crate::catalog_pricing::PricingMirror;
use crate::customers::CustomerView;
use crate::dose::{self, DoseSelection};
use crate::error::CoreError;
use crate::i18n::{tr, tr_count};
use crate::MadarCore;

/// Rows per page of the Customers table.
pub const PAGE_DEFAULT: u32 = 60;
/// The most a page asks for: a re-read keeps every row already shown.
const PAGE_MAX: u32 = 2_000;

// ── The server's profile, as it rides the feed row ──────────────────────────

#[derive(Deserialize, Default, Clone, Debug, PartialEq)]
#[serde(default)]
pub(crate) struct ServerProfile {
    pub visits: i64,
    pub spent: i64,
    pub avg: i64,
    /// The first and the last visit, shop-local dates (`YYYY-MM-DD`).
    pub first_on: Option<String>,
    pub last_on: Option<String>,
    /// Sales the taste figures were built from (at most 50).
    pub window: i64,
    /// Lines in those sales.
    pub lines: i64,
    /// The mean gap between those sales, in days (three sales at least).
    pub cadence_days: Option<f64>,
    /// The part of the day half their visits fall in, when one does.
    pub daypart: Option<String>,
    pub items: Vec<SrvItem>,
    pub addons: Vec<SrvAddon>,
    pub usual: Option<SrvLine>,
    pub last: Vec<SrvLine>,
    pub modes: BTreeMap<String, i64>,
    pub pay: BTreeMap<String, i64>,
}

#[derive(Deserialize, Default, Clone, Debug, PartialEq)]
#[serde(default)]
pub(crate) struct SrvItem {
    pub id: Option<String>,
    pub name: String,
    pub size: Option<String>,
    /// Sales it was on.
    pub n: i64,
    pub qty: i64,
    /// How they usually have it.
    pub way: Option<SrvWay>,
}

#[derive(Deserialize, Default, Clone, Debug, PartialEq)]
#[serde(default)]
pub(crate) struct SrvWay {
    pub size: Option<String>,
    pub addons: Vec<SrvAddonQty>,
}

#[derive(Deserialize, Default, Clone, Debug, PartialEq)]
#[serde(default)]
pub(crate) struct SrvAddonQty {
    pub id: String,
    pub qty: i64,
}

#[derive(Deserialize, Default, Clone, Debug, PartialEq)]
#[serde(default)]
pub(crate) struct SrvAddon {
    pub id: Option<String>,
    pub name: String,
    /// Lines it was on.
    pub n: i64,
}

#[derive(Deserialize, Default, Clone, Debug, PartialEq)]
#[serde(default)]
pub(crate) struct SrvLine {
    pub id: Option<String>,
    pub name: String,
    pub size: Option<String>,
    pub addons: Vec<SrvAddonQty>,
    /// Sales it was on (the usual).
    pub n: i64,
    pub qty: i64,
}

pub(crate) fn server_profile(row: &Value) -> Option<ServerProfile> {
    row.get("profile")
        .filter(|p| p.is_object())
        .and_then(|p| serde_json::from_value::<ServerProfile>(p.clone()).ok())
        .filter(|p| p.visits > 0)
}

// ── The sales this till holds that the profile has not counted ──────────────

/// One line of a sale, as sold.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct SoldLine {
    pub item_id: String,
    pub size: Option<String>,
    pub addons: Vec<AddonSelection>,
    /// What the doses among `addons` were sold in, in real units, by option.
    /// A dose the row gives no amount for is not here.
    pub amounts: Vec<(String, f64)>,
    pub optionals: Vec<String>,
    pub qty: i64,
    /// Not a combo's part, a staff drink or a reward: a line that can be rung
    /// again as it is.
    pub plain: bool,
}

/// One sale this device holds for a customer.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct LocalVisit {
    pub at: OffsetDateTime,
    /// The feed carries the sale: the server has it (its profile counts it
    /// within a tick of the worker).
    pub confirmed: bool,
    pub total: i64,
    pub lines: Vec<SoldLine>,
}

/// Every line of a sale row: the feed's named `items` once synced, else the
/// lines it was rung with (`ledger::local::LOCAL_ITEMS`).
pub(crate) fn sold_lines(raw: &Value) -> Vec<SoldLine> {
    let fed = raw
        .get("items")
        .and_then(Value::as_array)
        .filter(|a| !a.is_empty());
    let Some(lines) = fed.or_else(|| {
        raw.get(crate::ledger::local::LOCAL_ITEMS)
            .and_then(Value::as_array)
    }) else {
        return Vec::new();
    };
    lines
        .iter()
        .filter_map(crate::last_config::sold_line)
        .collect()
}

// ── What the host shows ─────────────────────────────────────────────────────

/// One row of the Customers table.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CustomerRowView {
    pub customer: CustomerView,
    /// Sales that were not voided: the server's count, plus this till's sales
    /// it has not counted yet.
    pub visits: i64,
    /// What they spent, minor units.
    pub spent_minor: i64,
    /// The day of their last visit (`YYYY-MM-DD`, shop-local), `None` before
    /// their first. A day, never a time.
    pub last_visit_at: Option<String>,
    /// "Today", "Yesterday", "3 days ago", "Mar 12" — empty before a visit.
    pub last_visit_label: String,
    /// When they were added (RFC 3339), when the feed says.
    pub added_at: Option<String>,
    /// What they order most, by name.
    pub favorite: Option<String>,
    /// `new` | `regular` | `loyal` | `lapsed`, or empty: nothing to say yet.
    pub tier: String,
    /// The tier in the till's language (empty with it).
    pub tier_label: String,
    /// The visits, in words for the table: the count, or, while the server
    /// has not worked their history out yet, "at least" this till's ("3+"),
    /// "…" with none.
    pub visits_label: String,
    /// The server has not worked their history out yet (`visit_count` null).
    pub history_pending: bool,
}

/// A page of the Customers table.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CustomerPageView {
    pub rows: Vec<CustomerRowView>,
    /// Customers matching the search in the whole list (all of them, unsearched).
    pub total: u32,
    pub has_more: bool,
    /// The person may see what customers spend (`customers.view`); without it
    /// `spent_minor` is 0 and the column is not shown.
    pub spend_visible: bool,
}

/// A line the teller can ring again: the usual, a line of the last order, or
/// how they have one of their favourites.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProfileLineView {
    pub item_id: String,
    /// The menu's name now (the name it was sold under, for an item gone).
    pub name: String,
    /// What is added: a size the menu still sells.
    pub size_label: Option<String>,
    /// What is added: the add-ons the menu still sells.
    pub addons: Vec<AddonSelection>,
    /// What is added: the doses, in the amounts they were sold in.
    pub doses: Vec<DoseSelection>,
    pub optional_field_ids: Vec<String>,
    pub qty: i64,
    /// Size · add-ons · doses · options, in the cart line's words: what
    /// adding it puts on the cart, and no more.
    pub words: String,
    /// The menu still sells the item: it can be added.
    pub available: bool,
}

/// One of their favourite items or add-ons, with how strong the habit is.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProfilePickView {
    pub id: String,
    pub name: String,
    /// Sales it was on (an item), or lines it was on (an add-on).
    pub count: i64,
    /// Of their sales (an item) or of their lines (an add-on), 0–100.
    pub share_pct: u32,
    /// `always` | `often` | `sometimes` — the host colours it.
    pub strength: String,
    pub strength_label: String,
    /// "8 of 10 visits" / "on 6 of 9 drinks".
    pub detail: String,
    /// How they have it, ready to add (an item they still can).
    pub line: Option<ProfileLineView>,
}

/// One thing worth knowing about them, coloured by the host.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProfileInsightView {
    /// `due` | `cadence` | `daypart` | `mode` | `pay` | `new` | `first`.
    pub key: String,
    pub text: String,
    /// `warning` | `success` | `accent` | `info` | `neutral`.
    pub tone: String,
}

/// A customer's profile: who they are and what they usually have.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CustomerProfileView {
    pub row: CustomerRowView,
    /// They have bought something (the rest is empty otherwise).
    pub has_history: bool,
    /// 0 without `spend_visible`.
    pub avg_ticket_minor: i64,
    /// "Customer since Mar 12, 2025" (their first visit, else when added);
    /// empty while their history is pending.
    pub since_label: String,
    /// The server has not worked their history out yet: what is shown is this
    /// till's own sales, and `history_note` says so.
    pub history_pending: bool,
    pub history_note: String,
    /// The person may see what they spend (`customers.view`).
    pub spend_visible: bool,
    /// The Last visit figure: "Today", "Yesterday", "3 days ago", the date
    /// beyond a week; with the time when THIS till rang that sale ("Today,
    /// 09:41 AM"). The server sends days, never times.
    pub last_visit_value: String,
    /// Under it: the date and their rhythm ("Sat 12 Dec · usually every 6
    /// days"), the due-back words when they are past it, the date alone with
    /// no rhythm yet. Empty before a first visit.
    pub last_visit_caption: String,
    /// Past their usual gap (the Due back standing): the host colours it.
    pub last_visit_due: bool,
    /// The exact line they keep ordering (at least twice).
    pub usual: Option<ProfileLineView>,
    /// "7 of 10 visits".
    pub usual_detail: String,
    /// The usual's share of their visits, 0–100 (the bar under it).
    pub usual_share_pct: u32,
    /// Their last order's lines, to ring again.
    pub last_order: Vec<ProfileLineView>,
    pub last_order_label: String,
    pub top_items: Vec<ProfilePickView>,
    pub top_addons: Vec<ProfilePickView>,
    pub insights: Vec<ProfileInsightView>,
    /// The person signed in may edit the name and phone (`customers.edit`),
    /// and the server takes a till's edit (`server_features`).
    pub may_edit: bool,
    /// Some of it is from this till's sales the server has not counted yet.
    pub includes_local: bool,
}

// ── Pure rules ──────────────────────────────────────────────────────────────

/// A habit is `always` from this share of their visits on.
pub(crate) const ALWAYS_PCT: u32 = 60;
/// A habit is `often` from this share of their visits on (`sometimes` below).
pub(crate) const OFTEN_PCT: u32 = 30;

/// How strong a habit is, from the share SHOWN beside it alone, so a higher
/// share never wears a lower word. The server's `customer_habit_tier`
/// (MadarRust migration 20261213090000) has the same thresholds; both suites
/// pin the same table.
pub(crate) fn strength_of(share_pct: u32) -> &'static str {
    if share_pct >= ALWAYS_PCT {
        "always"
    } else if share_pct >= OFTEN_PCT {
        "often"
    } else {
        "sometimes"
    }
}

/// A habit's share of their visits, a whole percent rounded half up: the ONE
/// base of every share on the profile (an item, an add-on, the usual). The
/// server's `customer_habit_share` rounds the same way.
fn pct(count: i64, of: i64) -> u32 {
    if of <= 0 {
        0
    } else {
        ((count * 100 + of / 2) / of).clamp(0, 100) as u32
    }
}

/// Days between visits, over the sales the profile was built from.
pub(crate) fn cadence_days(
    first: Option<OffsetDateTime>,
    last: Option<OffsetDateTime>,
    visits: i64,
) -> Option<f64> {
    let (first, last) = (first?, last?);
    if visits < 3 {
        return None;
    }
    let days = (last - first).as_seconds_f64() / 86_400.0;
    (days > 0.0).then(|| days / (visits - 1) as f64)
}

/// The customer's standing. `lapsed`: a regular who has not been back for
/// well past their usual gap (at least three weeks). `loyal`: ten visits or
/// more. `regular`: three or more. `new`: first seen in the last two weeks.
pub(crate) fn tier(
    visits: i64,
    days_since_last: Option<i64>,
    cadence: Option<f64>,
    days_since_first: Option<i64>,
) -> &'static str {
    if visits >= 3 {
        if let Some(since) = days_since_last {
            let gap = cadence.map(|c| c * 2.5).unwrap_or(0.0).max(21.0);
            if since as f64 > gap {
                return "lapsed";
            }
        }
        return if visits >= 10 { "loyal" } else { "regular" };
    }
    match days_since_first {
        Some(d) if d <= 14 => "new",
        _ => "",
    }
}

/// Calendar days between two instants, in the branch zone.
fn days_between(tz: Tz, from: OffsetDateTime, to: OffsetDateTime) -> i64 {
    let a = madar_time::local_datetime(tz, from).date();
    let b = madar_time::local_datetime(tz, to).date();
    (b - a).whole_days()
}

/// "Today", "Yesterday", "3 days ago", "2 weeks ago", else the date.
pub(crate) fn relative_day(
    tz: Tz,
    at: OffsetDateTime,
    now: OffsetDateTime,
    locale: &str,
) -> String {
    let days = days_between(tz, at, now);
    match days {
        i64::MIN..=0 => tr(locale, "customers.day_today"),
        1 => tr(locale, "customers.day_yesterday"),
        2..=13 => tr_count(locale, "customers.days_ago", days).replace("{n}", &days.to_string()),
        14..=55 => tr_count(locale, "customers.weeks_ago", days / 7)
            .replace("{n}", &(days / 7).to_string()),
        _ => crate::timefmt::strftime_in(
            madar_time::local_datetime(tz, at),
            date_pattern(locale, days > 300),
            locale,
        ),
    }
}

/// A date's pattern in the till's language: Arabic reads the day first
/// ("12 مارس 2026"), so a month name never ends up between two figures the
/// bidi rules then reorder.
fn date_pattern(locale: &str, with_year: bool) -> &'static str {
    match (locale.starts_with("ar"), with_year) {
        (true, true) => "%-d %b %Y",
        (true, false) => "%-d %b",
        (false, true) => "%b %-d, %Y",
        (false, false) => "%b %-d",
    }
}

fn parse(s: Option<&str>) -> Option<OffsetDateTime> {
    s.and_then(wire::parse_rfc3339)
}

fn rfc(at: OffsetDateTime) -> String {
    use madar_time::ext::InstantExt;
    at.rfc3339()
}

/// What a row and the sales this till holds for it say together.
#[derive(Clone, Debug, Default)]
pub(crate) struct Figures {
    /// The server's figures are in (`visit_count` on the row).
    pub known: bool,
    pub visits: i64,
    pub spent: i64,
    pub last: Option<OffsetDateTime>,
    pub first: Option<OffsetDateTime>,
    pub added: Option<OffsetDateTime>,
    /// The visits not yet in the server's profile.
    pub local: Vec<LocalVisit>,
    /// When THIS till rang the last visit, its exact time (the server sends
    /// the day alone).
    pub last_exact: Option<OffsetDateTime>,
}

/// A server date (`YYYY-MM-DD`, shop-local) as the instant the till reasons
/// with: that day's noon in the branch zone. Only its day is ever read.
pub(crate) fn day_noon(tz: Tz, day: Option<&str>) -> Option<OffsetDateTime> {
    let d = wire::parse_date(day?)?;
    Some(madar_time::local_instant(tz, d, 12, 0))
}

/// A row's figures with this till's not-yet-counted sales on top. The counts
/// and the last visit's DAY come from the row (cheap, for the whole list);
/// `local` holds every sale this till has for the customer. One counts as
/// not yet in the server's figures when the feed does not carry it yet, or
/// when it is on a later day than the server's last visit (the server sends
/// days, never times).
#[allow(clippy::too_many_arguments)]
pub(crate) fn figures(
    known: bool,
    tz: Tz,
    server_last_day: Option<OffsetDateTime>,
    orders: i64,
    spent: i64,
    first: Option<OffsetDateTime>,
    added: Option<OffsetDateTime>,
    local: &[LocalVisit],
) -> Figures {
    let day = |t: OffsetDateTime| madar_time::business_date_of(tz, t);
    let fresh: Vec<LocalVisit> = local
        .iter()
        .filter(|v| !v.confirmed || server_last_day.is_none_or(|l| day(v.at) > day(l)))
        .cloned()
        .collect();
    let last = fresh.iter().map(|v| v.at).chain(server_last_day).max();
    let first = first.or_else(|| fresh.iter().map(|v| v.at).min());
    // The till's own sale on the last visit's day, synced or not.
    let last_exact = last.and_then(|l| {
        local
            .iter()
            .map(|v| v.at)
            .filter(|at| day(*at) == day(l))
            .max()
    });
    Figures {
        known,
        visits: orders + fresh.len() as i64,
        spent: spent + fresh.iter().map(|v| v.total).sum::<i64>(),
        last,
        first,
        added,
        local: fresh,
        last_exact,
    }
}

// ── The menu as it is now ───────────────────────────────────────────────────

/// What the menu can tell about a line: its current name, the size and add-ons
/// it still sells, the cart line's words.
pub(crate) struct Menu<'a> {
    pub items: &'a [crate::menu::MenuItemView],
    pub addons: &'a [crate::menu::AddonItemView],
    pub pricing: &'a PricingMirror,
}

impl Menu<'_> {
    fn addon_name(&self, id: &str) -> Option<String> {
        self.addons
            .iter()
            .find(|a| a.id == id && a.is_active)
            .map(|a| a.name.clone())
    }

    fn item_name(&self, id: &str) -> Option<String> {
        self.items
            .iter()
            .find(|i| i.id == id)
            .map(|i| i.name.clone())
    }

    /// A line as it can be added now. `fallback` names an item the menu no
    /// longer has.
    pub fn line(&self, sold: &SoldLine, fallback: &str) -> ProfileLineView {
        let item = self.items.iter().find(|i| i.id == sold.item_id);
        let available = item.is_some_and(|i| i.is_active);
        let size = sold
            .size
            .as_deref()
            .filter(|s| !cart::is_one_size(s))
            .filter(|s| item.is_some_and(|i| i.sizes.iter().any(|z| z.is_active && &z.label == s)))
            .map(str::to_string);
        let view = item.map(|i| self.pricing.view_for(i, self.addons));
        // A dose is not an add-on to tick: it comes back in the amount it was
        // sold in, or, with no amount known, neither added nor named.
        let dosed = view.as_ref().map(dose::option_ids).unwrap_or_default();
        let addons: Vec<AddonSelection> = sold
            .addons
            .iter()
            .filter(|a| {
                self.addon_name(&a.addon_item_id).is_some() && !dosed.contains(&a.addon_item_id)
            })
            .cloned()
            .collect();
        let mut words: Vec<String> = size.iter().cloned().collect();
        for a in &addons {
            let name = self.addon_name(&a.addon_item_id).unwrap_or_default();
            words.push(if a.qty > 1 {
                format!("{name} ×{}", a.qty)
            } else {
                name
            });
        }
        let mut doses: Vec<DoseSelection> = Vec::new();
        for (_, rule, option) in view
            .iter()
            .flat_map(|v| madar_catalog::dose::doses(&v.item))
        {
            let amount = sold.amounts.iter().find(|(id, _)| id == option);
            let (Some((_, amount)), Some(name)) = (amount, self.addon_name(option)) else {
                continue;
            };
            let asked = madar_catalog::dose::to_ticks(rule.decimals, *amount);
            let ticks = madar_catalog::dose::amount(rule, size.as_deref(), Some(asked));
            // The size's own amount is how it is made anyway: nothing dialled.
            if !rule.optional && ticks == madar_catalog::dose::default_for(rule, size.as_deref()) {
                continue;
            }
            words.push(dose::named(&name, rule, size.as_deref(), ticks));
            doses.push(DoseSelection {
                option_id: option.to_string(),
                ticks,
            });
        }
        let fields = item
            .iter()
            .flat_map(|i| &i.optional_fields)
            .filter(|f| f.is_active && sold.optionals.contains(&f.id));
        let mut optional_field_ids = Vec::new();
        for f in fields {
            words.push(f.name.clone());
            optional_field_ids.push(f.id.clone());
        }
        ProfileLineView {
            item_id: sold.item_id.clone(),
            name: item
                .map(|i| i.name.clone())
                .filter(|n| !n.trim().is_empty())
                .unwrap_or_else(|| fallback.to_string()),
            size_label: size,
            addons,
            doses,
            optional_field_ids,
            qty: sold.qty.max(1),
            words: words.join(" · "),
            available,
        }
    }
}

/// A line as the server's profile tells it: ids and counts, no amounts.
fn told(id: &str, size: Option<&str>, addons: &[SrvAddonQty], qty: i64) -> SoldLine {
    SoldLine {
        item_id: id.to_string(),
        size: size.map(str::to_string),
        addons: selections(addons),
        qty,
        ..Default::default()
    }
}

fn selections(addons: &[SrvAddonQty]) -> Vec<AddonSelection> {
    addons
        .iter()
        .filter(|a| !a.id.is_empty())
        .map(|a| AddonSelection {
            addon_item_id: a.id.clone(),
            qty: a.qty.max(1),
        })
        .collect()
}

/// Two lines are the same order: item, size, and add-ons with their counts.
fn same_way(a_item: &str, a_size: Option<&str>, a_addons: &[AddonSelection], b: &SoldLine) -> bool {
    let norm = |v: &[AddonSelection]| {
        let mut v: Vec<(String, i64)> =
            v.iter().map(|a| (a.addon_item_id.clone(), a.qty)).collect();
        v.sort();
        v
    };
    a_item == b.item_id
        && a_size.filter(|s| !s.is_empty()) == b.size.as_deref().filter(|s| !s.is_empty())
        && norm(a_addons) == norm(&b.addons)
}

/// The whole profile, from the row's server profile and this till's sales on
/// top. Pure: everything it needs is passed in.
#[allow(clippy::too_many_arguments)]
pub(crate) fn build_profile(
    row: CustomerRowView,
    srv: Option<&ServerProfile>,
    figs: &Figures,
    menu: &Menu<'_>,
    tz: Tz,
    now: OffsetDateTime,
    locale: &str,
    may_edit: bool,
    spend_visible: bool,
    pay_label: &dyn Fn(&str) -> String,
) -> CustomerProfileView {
    let empty = ServerProfile::default();
    let p = srv.unwrap_or(&empty);
    let local = &figs.local;
    // A line rung here carries no name: the menu's, else the name the server
    // last saw it sold under.
    let known_name = |id: &str| -> String {
        menu.item_name(id)
            .filter(|n| !n.trim().is_empty())
            .or_else(|| {
                p.items
                    .iter()
                    .find(|i| i.id.as_deref() == Some(id))
                    .map(|i| i.name.clone())
            })
            .or_else(|| {
                p.last
                    .iter()
                    .chain(p.usual.iter())
                    .find(|l| l.id.as_deref() == Some(id))
                    .map(|l| l.name.clone())
            })
            .unwrap_or_default()
    };
    // The sales the taste figures stand on: the profile's window plus this
    // till's newer sales.
    let window = p.window.max(0) + local.len() as i64;

    // Items: the server's top list, this till's sales counted in, plus any item
    // only this till has seen.
    // How they have each: the server's way, else (a server that sends none)
    // its usual size alone, so a favourite is always one tap (review U1, S9).
    let mut items: Vec<(String, String, i64, Option<SrvWay>)> = p
        .items
        .iter()
        .filter_map(|i| {
            let way = i.way.clone().or_else(|| {
                Some(SrvWay {
                    size: i.size.clone(),
                    addons: Vec::new(),
                })
            });
            Some((i.id.clone()?, i.name.clone(), i.n, way))
        })
        .collect();
    for v in local {
        let mut seen: Vec<&str> = Vec::new();
        for l in &v.lines {
            if seen.contains(&l.item_id.as_str()) {
                continue;
            }
            seen.push(&l.item_id);
            match items.iter_mut().find(|i| i.0 == l.item_id) {
                Some(i) => i.2 += 1,
                None => items.push((
                    l.item_id.clone(),
                    known_name(&l.item_id),
                    1,
                    l.plain.then(|| SrvWay {
                        size: l.size.clone(),
                        addons: l
                            .addons
                            .iter()
                            .map(|a| SrvAddonQty {
                                id: a.addon_item_id.clone(),
                                qty: a.qty,
                            })
                            .collect(),
                    }),
                )),
            }
        }
    }
    items.retain(|i| !i.1.trim().is_empty() || menu.item_name(&i.0).is_some());
    items.sort_by_key(|a| std::cmp::Reverse(a.2));
    items.truncate(5);
    let visits_word = |n: i64, of: i64| {
        tr_count(locale, "customers.of_visits", of)
            .replace("{n}", &n.to_string())
            .replace("{of}", &of.to_string())
    };
    let top_items: Vec<ProfilePickView> = items
        .iter()
        .map(|(id, name, n, way)| {
            let s = strength_of(pct(*n, window));
            let line = way
                .as_ref()
                .map(|w| menu.line(&told(id, w.size.as_deref(), &w.addons, 1), name));
            ProfilePickView {
                id: id.clone(),
                name: menu
                    .item_name(id)
                    .filter(|n| !n.trim().is_empty())
                    .unwrap_or_else(|| name.clone()),
                count: *n,
                share_pct: pct(*n, window),
                strength: s.into(),
                strength_label: tr(locale, &format!("customers.strength_{s}")),
                detail: visits_word(*n, window),
                line: line.filter(|l| l.available),
            }
        })
        .collect();

    // Add-ons, on the same base: their visits that had it (a visit with two
    // oat lattes is one visit with oat milk). So an add-on of the usual is
    // never on fewer of their visits than the usual itself.
    let mut addons: Vec<(String, String, i64)> = p
        .addons
        .iter()
        .filter_map(|a| Some((a.id.clone()?, a.name.clone(), a.n)))
        .collect();
    for v in local {
        let mut seen: Vec<&str> = Vec::new();
        for a in v.lines.iter().flat_map(|l| l.addons.iter()) {
            if seen.contains(&a.addon_item_id.as_str()) {
                continue;
            }
            seen.push(&a.addon_item_id);
            match addons.iter_mut().find(|x| x.0 == a.addon_item_id) {
                Some(x) => x.2 += 1,
                None => addons.push((
                    a.addon_item_id.clone(),
                    menu.addon_name(&a.addon_item_id).unwrap_or_default(),
                    1,
                )),
            }
        }
    }
    addons.retain(|a| !a.1.trim().is_empty() || menu.addon_name(&a.0).is_some());
    addons.sort_by_key(|a| std::cmp::Reverse(a.2));
    addons.truncate(5);
    let top_addons: Vec<ProfilePickView> = addons
        .iter()
        .map(|(id, name, n)| {
            let s = strength_of(pct(*n, window));
            ProfilePickView {
                id: id.clone(),
                name: menu.addon_name(id).unwrap_or_else(|| name.clone()),
                count: *n,
                share_pct: pct(*n, window),
                strength: s.into(),
                strength_label: tr(locale, &format!("customers.strength_{s}")),
                detail: visits_word(*n, window),
                line: None,
            }
        })
        .collect();

    // The usual: the server's, counted again over this till's newer sales.
    let (usual, usual_detail, usual_share_pct) = match p.usual.as_ref().filter(|u| u.id.is_some()) {
        Some(u) => {
            let id = u.id.clone().unwrap_or_default();
            let sel = selections(&u.addons);
            let more = local
                .iter()
                .filter(|v| {
                    v.lines
                        .iter()
                        .any(|l| l.plain && same_way(&id, u.size.as_deref(), &sel, l))
                })
                .count() as i64;
            let n = u.n + more;
            if n >= 2 {
                (
                    Some(menu.line(&told(&id, u.size.as_deref(), &u.addons, 1), &u.name)),
                    visits_word(n, window),
                    pct(n, window),
                )
            } else {
                (None, String::new(), 0)
            }
        }
        None => (None, String::new(), 0),
    };

    // The last order: this till's newest sale when it is newer, else the server's.
    let (last_order, last_at) = match local.iter().max_by_key(|v| v.at) {
        Some(v) => (
            v.lines
                .iter()
                .filter(|l| l.plain)
                .map(|l| menu.line(l, &known_name(&l.item_id)))
                .collect::<Vec<_>>(),
            Some(v.at),
        ),
        None => (
            p.last
                .iter()
                .filter_map(|l| {
                    let line = told(l.id.as_deref()?, l.size.as_deref(), &l.addons, l.qty);
                    Some(menu.line(&line, &l.name))
                })
                .collect(),
            day_noon(tz, p.last_on.as_deref()),
        ),
    };
    let last_order_label = match (last_at, last_order.is_empty()) {
        (Some(at), false) => tr(locale, "customers.last_order_on")
            .replace("{when}", &relative_day(tz, at, now, locale)),
        _ => String::new(),
    };

    let avg = if figs.visits > 0 && spend_visible {
        if p.avg > 0 && local.is_empty() {
            p.avg
        } else {
            figs.spent / figs.visits.max(1)
        }
    } else {
        0
    };

    let insights = if figs.known {
        insights(p, figs, window, tz, now, locale, spend_visible, pay_label)
    } else {
        Vec::new()
    };

    // The Last visit figure and its caption: the date and their rhythm.
    let cadence = p.cadence_days.filter(|c| *c > 0.0 && figs.known);
    let since_last = figs.last.map(|l| days_between(tz, l, now));
    let since_first = figs.first.map(|f| days_between(tz, f, now));
    let last_visit_due =
        figs.known && tier(figs.visits, since_last, cadence, since_first) == "lapsed";
    let last_visit_value = match (figs.last_exact, figs.last) {
        (Some(at), _) => last_visit_value(tz, at, now, true, locale),
        (None, Some(l)) => last_visit_value(tz, l, now, false, locale),
        (None, None) => String::new(),
    };
    let last_visit_caption = match (figs.last, cadence) {
        (None, _) => String::new(),
        (Some(l), None) => weekday_date(tz, l, now, locale),
        (Some(l), Some(c)) => {
            let key = if last_visit_due {
                "customers.last_due"
            } else {
                "customers.last_usually"
            };
            format!(
                "{} · {}",
                weekday_date(tz, l, now, locale),
                tr(locale, key).replace("{every}", &every_days(locale, c))
            )
        }
    };
    let since = figs.first.or(figs.added).filter(|_| figs.known);
    let since_label = since
        .map(|s| {
            tr(locale, "customers.since").replace(
                "{date}",
                &crate::timefmt::strftime_in(
                    madar_time::local_datetime(tz, s),
                    date_pattern(locale, true),
                    locale,
                ),
            )
        })
        .unwrap_or_default();

    CustomerProfileView {
        has_history: figs.visits > 0,
        avg_ticket_minor: avg,
        since_label,
        history_pending: !figs.known,
        history_note: if figs.known {
            String::new()
        } else {
            tr(locale, "customers.history_pending")
        },
        spend_visible,
        last_visit_value,
        last_visit_caption,
        last_visit_due,
        usual,
        usual_detail,
        usual_share_pct,
        last_order,
        last_order_label,
        top_items,
        top_addons,
        insights,
        may_edit,
        includes_local: !local.is_empty(),
        row,
    }
}

fn top_of(m: &BTreeMap<String, i64>, local: &[(String, i64)]) -> Option<(String, i64, i64)> {
    let mut all: BTreeMap<String, i64> = m.clone();
    for (k, n) in local {
        *all.entry(k.clone()).or_default() += n;
    }
    let total: i64 = all.values().sum();
    let (k, n) = all
        .into_iter()
        .max_by(|a, b| a.1.cmp(&b.1).then_with(|| b.0.cmp(&a.0)))?;
    Some((k, n, total))
}

#[allow(clippy::too_many_arguments)]
fn insights(
    p: &ServerProfile,
    figs: &Figures,
    window: i64,
    tz: Tz,
    now: OffsetDateTime,
    locale: &str,
    spend_visible: bool,
    pay_label: &dyn Fn(&str) -> String,
) -> Vec<ProfileInsightView> {
    let mut out = Vec::new();
    let mut say = |key: &str, text: String, tone: &str| {
        out.push(ProfileInsightView {
            key: key.into(),
            text,
            tone: tone.into(),
        })
    };
    let cadence = p.cadence_days.filter(|c| *c > 0.0).or_else(|| {
        let first_local = figs.local.iter().map(|v| v.at).min();
        cadence_days(first_local, figs.last, figs.local.len() as i64)
    });
    let since_last = figs.last.map(|l| days_between(tz, l, now));
    let since_first = figs.first.map(|f| days_between(tz, f, now));
    let standing = tier(figs.visits, since_last, cadence, since_first);
    match (standing, cadence, since_last) {
        ("lapsed", c, Some(days)) => {
            let ago =
                tr_count(locale, "customers.days_ago", days).replace("{n}", &days.to_string());
            let text = match c {
                Some(c) => tr(locale, "customers.insight_due")
                    .replace("{every}", &every_days(locale, c))
                    .replace("{ago}", &ago),
                None => tr(locale, "customers.insight_away").replace("{ago}", &ago),
            };
            say("due", text, "warning");
        }
        (_, Some(c), _) if c < 1.5 => {
            say("cadence", tr(locale, "customers.insight_daily"), "success")
        }
        (_, Some(c), _) => say(
            "cadence",
            tr(locale, "customers.insight_every").replace("{every}", &every_days(locale, c)),
            "accent",
        ),
        _ => {}
    }
    if standing == "new" {
        say("new", tr(locale, "customers.insight_new"), "info");
    }
    if window >= 3 {
        // Their usual time of day: the server's (it alone saw every visit),
        // else this till's own, when half its sales fall in one part.
        let local_parts: Vec<(String, i64)> = figs
            .local
            .iter()
            .map(|v| {
                let h = madar_time::local_datetime(tz, v.at).hour();
                let part = match h {
                    5..=11 => "morning",
                    12..=16 => "afternoon",
                    17..=21 => "evening",
                    _ => "night",
                };
                (part.to_string(), 1)
            })
            .collect();
        let part = p.daypart.clone().filter(|d| !d.is_empty()).or_else(|| {
            let (part, n, total) = top_of(&BTreeMap::new(), &local_parts)?;
            (total >= 3 && n * 2 >= total).then_some(part)
        });
        if let Some(part) =
            part.filter(|d| ["morning", "afternoon", "evening", "night"].contains(&d.as_str()))
        {
            say(
                "daypart",
                tr(locale, &format!("customers.insight_{part}")),
                "info",
            );
        }
        if let Some((mode, n, total)) = top_of(&p.modes, &[]) {
            if n * 10 >= total * 6 {
                let key = match mode.as_str() {
                    "dine_in" => "customers.insight_dine_in",
                    "delivery" => "customers.insight_delivery",
                    _ => "customers.insight_takeaway",
                };
                say("mode", tr(locale, key), "neutral");
            }
        }
        if let Some((method, n, total)) = top_of(&p.pay, &[]).filter(|_| spend_visible) {
            if n * 10 >= total * 6 {
                say(
                    "pay",
                    tr(locale, "customers.insight_pays").replace("{method}", &pay_label(&method)),
                    "neutral",
                );
            }
        }
    }
    out
}

/// The Last visit figure: a day word up to a week back, the date beyond, and
/// the time when the visit is one this till rang (`exact`).
fn last_visit_value(
    tz: Tz,
    at: OffsetDateTime,
    now: OffsetDateTime,
    exact: bool,
    locale: &str,
) -> String {
    let days = days_between(tz, at, now);
    let local = madar_time::local_datetime(tz, at);
    let day = match days {
        i64::MIN..=0 => tr(locale, "customers.day_today"),
        1 => tr(locale, "customers.day_yesterday"),
        2..=6 => tr_count(locale, "customers.days_ago", days).replace("{n}", &days.to_string()),
        _ => crate::timefmt::strftime_in(local, date_pattern(locale, days > 300), locale),
    };
    if exact {
        tr(locale, "customers.day_at")
            .replace("{day}", &day)
            .replace("{time}", &crate::display::hhmm12(local, locale))
    } else {
        day
    }
}

/// A visit's date with its weekday: "Sat 12 Dec" (the year when not this
/// one), Arabic "سبت 12 ديسمبر".
fn weekday_date(tz: Tz, at: OffsetDateTime, now: OffsetDateTime, locale: &str) -> String {
    let local = madar_time::local_datetime(tz, at);
    let wd = usize::from(local.weekday().number_days_from_sunday());
    let weekday = if crate::i18n::is_arabic(locale) {
        crate::display::AR_WEEKDAYS_SHORT[wd]
    } else {
        crate::display::EN_WEEKDAYS_SHORT[wd]
    };
    let other_year = local.year() != madar_time::local_datetime(tz, now).year();
    let pattern = match other_year {
        true => "%-d %b %Y",
        false => "%-d %b",
    };
    format!(
        "{weekday} {}",
        crate::timefmt::strftime_in(local, pattern, locale)
    )
}

/// "every 4 days", "every day", in the till's language and plural forms.
fn every_days(locale: &str, cadence: f64) -> String {
    let n = cadence.round().max(1.0) as i64;
    tr_count(locale, "customers.every_n_days", n).replace("{n}", &n.to_string())
}

/// A row for the table, from the feed row and its figures. `spend_visible`:
/// the person may see what customers spend.
pub(crate) fn row_view(
    customer: CustomerView,
    row: &Value,
    figs: &Figures,
    tz: Tz,
    now: OffsetDateTime,
    locale: &str,
    spend_visible: bool,
) -> CustomerRowView {
    let srv = server_profile(row);
    let cadence = srv
        .as_ref()
        .and_then(|p| p.cadence_days)
        .filter(|c| *c > 0.0);
    let since_last = figs.last.map(|l| days_between(tz, l, now));
    let since_first = figs.first.map(|f| days_between(tz, f, now));
    // No standing until the server's figures are in: two visits here in a
    // fortnight is not "new" for a customer of years.
    let t = if figs.known {
        tier(figs.visits, since_last, cadence, since_first)
    } else {
        ""
    };
    let favorite = srv
        .as_ref()
        .and_then(|p| p.items.first())
        .map(|i| i.name.clone())
        .filter(|n| !n.trim().is_empty());
    let visits_label = match (figs.known, figs.visits) {
        (true, n) => n.to_string(),
        (false, 0) => "…".to_string(),
        (false, n) => format!("{n}+"),
    };
    CustomerRowView {
        customer,
        visits: figs.visits,
        spent_minor: if spend_visible { figs.spent } else { 0 },
        // The day only: no visit time leaves the core either.
        last_visit_at: figs
            .last
            .map(|l| wire::date(madar_time::business_date_of(tz, l))),
        last_visit_label: figs
            .last
            .map(|l| relative_day(tz, l, now, locale))
            .unwrap_or_default(),
        added_at: figs.added.map(rfc),
        favorite,
        tier: t.into(),
        tier_label: if t.is_empty() {
            String::new()
        } else {
            tr(locale, &format!("customers.tier_{t}"))
        },
        visits_label,
        history_pending: !figs.known,
    }
}

// ── Reads ───────────────────────────────────────────────────────────────────

/// The cheap part of every row, for searching and sorting the whole list.
struct Head {
    id: String,
    name: String,
    phone: Option<String>,
    phone_key: Option<String>,
    last: Option<OffsetDateTime>,
    added: Option<OffsetDateTime>,
    updated: Option<OffsetDateTime>,
}

impl MadarCore {
    /// Every sale this device holds that names a customer, by customer: the
    /// teller's own choice on a sale (an attach still queued, or one the
    /// server's row does not carry) over the row's own `customer_id`. Voided
    /// and refunded sales are not visits.
    ///
    /// For the whole list (`only` = `None`) a sale is read slim: who, when and
    /// how much, never its lines (review U1, S7). With `only`, that customer's
    /// sales are read whole, lines and all, for their profile.
    pub(crate) fn local_visits(&self, only: Option<&str>) -> HashMap<String, Vec<LocalVisit>> {
        // Only the sales that name somebody (or that a teller attached
        // someone to) are read; with `only`, that one customer's.
        // (order key, the customer it names, its row when read whole, when,
        // total, the feed carries it, this device's own choice still speaks)
        type SaleRow = (
            String,
            Option<String>,
            Option<String>,
            String,
            i64,
            bool,
            bool,
        );
        let rows: Vec<SaleRow> = self
            .store
            .with_conn(|c| {
                let mut st = c.prepare_cached(
                    "SELECT okey, json_extract(raw,'$.customer_id'), CASE WHEN ?2 THEN raw END, created_at, total_amount,
                            srv_seq > 0,
                            json_type(raw,'$.customer_id') IS NULL
                              OR EXISTS (SELECT 1 FROM outbox WHERE status IN ('pending','inflight','dead')
                                            AND id IN ('attach:' || okey, okey || ':settle'))
                       FROM ledger_orders
                      WHERE status NOT IN ('voided','cancelled','refunded','failed')
                        AND ((json_extract(raw,'$.customer_id') IS NOT NULL
                              AND (?1 IS NULL OR json_extract(raw,'$.customer_id') = ?1))
                             OR EXISTS (SELECT 1 FROM kv WHERE kv.k = 'order_customer:' || ledger_orders.okey))",
                )?;
                let rows = st
                    .query_map(params![only, only.is_some()], |r| {
                        Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?))
                    })?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(rows)
            })
            .unwrap_or_default();
        let choices: HashMap<String, Option<String>> = self
            .store
            .kv_list_prefix("order_customer:")
            .unwrap_or_default()
            .into_iter()
            .filter_map(|(k, v)| {
                let okey = k.strip_prefix("order_customer:")?.to_string();
                let v: Value = serde_json::from_str(&v).ok()?;
                Some((
                    okey,
                    v.get("customer_id")
                        .and_then(Value::as_str)
                        .map(str::to_string),
                ))
            })
            .collect();
        let mut out: HashMap<String, Vec<LocalVisit>> = HashMap::new();
        for (okey, named, raw, created_at, total, confirmed, mine_speaks) in rows {
            let Some(at) = wire::parse_rfc3339(&created_at) else {
                continue;
            };
            // As `order_customer` reads the sale's own screen.
            let who = match choices.get(&okey).filter(|_| mine_speaks) {
                Some(choice) => choice.clone(),
                None => named,
            };
            let Some(who) = who.filter(|w| !w.is_empty()) else {
                continue;
            };
            if only.is_some_and(|o| o != who) {
                continue;
            }
            let lines = raw
                .and_then(|r| serde_json::from_str::<Value>(&r).ok())
                .map(|r| sold_lines(&r))
                .unwrap_or_default();
            out.entry(who).or_default().push(LocalVisit {
                at,
                confirmed,
                total,
                lines,
            });
        }
        out
    }

    fn customer_heads(&self, branch: &str) -> Vec<Head> {
        let tz = crate::timefmt::branch_tz(&self.store);
        self.store
            .with_conn(|c| {
                let mut st = c.prepare(
                    "SELECT id, json_extract(data,'$.name'), json_extract(data,'$.phone'),
                            json_extract(data,'$.phone_key'), json_extract(data,'$.last_visit_on'),
                            json_extract(data,'$.created_at'), json_extract(data,'$.updated_at')
                       FROM sync_rows WHERE branch_id=?1 AND type='customer'",
                )?;
                let rows = st
                    .query_map(params![branch], |r| {
                        Ok(Head {
                            id: r.get(0)?,
                            name: r.get::<_, Option<String>>(1)?.unwrap_or_default(),
                            phone: r.get(2)?,
                            phone_key: r.get(3)?,
                            last: day_noon(tz, r.get::<_, Option<String>>(4)?.as_deref()),
                            added: parse(r.get::<_, Option<String>>(5)?.as_deref()),
                            updated: parse(r.get::<_, Option<String>>(6)?.as_deref()),
                        })
                    })?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(rows)
            })
            .unwrap_or_default()
    }

    fn customer_row(&self, branch: &str, id: &str) -> Option<Value> {
        self.store
            .with_conn(|c| {
                use rusqlite::OptionalExtension;
                Ok(c.query_row(
                    "SELECT data FROM sync_rows WHERE branch_id=?1 AND type='customer' AND id=?2",
                    params![branch, id],
                    |r| r.get::<_, String>(0),
                )
                .optional()?)
            })
            .ok()
            .flatten()
            .and_then(|s| serde_json::from_str(&s).ok())
    }

    fn figures_of(&self, row: &Value, local: &[LocalVisit]) -> Figures {
        let n = |k: &str| row.get(k).and_then(Value::as_i64).unwrap_or(0);
        let s = |k: &str| row.get(k).and_then(Value::as_str);
        let srv = server_profile(row);
        let tz = crate::timefmt::branch_tz(&self.store);
        figures(
            row.get("visit_count").is_some_and(Value::is_i64),
            tz,
            day_noon(tz, s("last_visit_on"))
                .or_else(|| day_noon(tz, srv.as_ref().and_then(|p| p.last_on.as_deref()))),
            n("visit_count").max(srv.as_ref().map(|p| p.visits).unwrap_or(0)),
            n("total_spent").max(srv.as_ref().map(|p| p.spent).unwrap_or(0)),
            day_noon(tz, srv.as_ref().and_then(|p| p.first_on.as_deref())),
            parse(s("created_at")),
            local,
        )
    }

    fn require_customers_read(&self) -> Result<(), CoreError> {
        if self.can("customers.attach".into()) || self.can("customers.view".into()) {
            Ok(())
        } else {
            Err(CoreError::Forbidden {
                resource: "customers".into(),
                action: "customers.view".into(),
            })
        }
    }

    /// A page of the Customers table: every customer this till holds, most
    /// recent first (their last visit, or when they were added if later),
    /// narrowed by `query` (name, or phone digits; an exact number first).
    /// Local; works offline. Needs `customers.attach` or `customers.view`.
    pub fn customers_page(
        &self,
        query: String,
        offset: u32,
        limit: u32,
    ) -> Result<CustomerPageView, CoreError> {
        self.require_customers_read()?;
        let branch = self.session_branch_id()?;
        let locale = self.current_locale();
        let tz = crate::timefmt::branch_tz(&self.store);
        let now = self.corrected_now();
        let local = self.local_visits(None);
        let q = query.trim();
        let mut heads = self.customer_heads(&branch);
        // The search: the picker's own rule (`customers::search_rows`), over
        // the cheap columns only.
        let ranked: Option<HashMap<String, u8>> = (!q.is_empty()).then(|| {
            let slim: Vec<Value> = heads
                .iter()
                .map(|h| serde_json::json!({"id": h.id, "name": h.name, "phone": h.phone, "phone_key": h.phone_key}))
                .collect();
            crate::customers::rank_rows(&slim, q)
                .into_iter()
                .filter_map(|(rank, r)| Some((r.get("id")?.as_str()?.to_string(), rank)))
                .collect()
        });
        if let Some(ranked) = &ranked {
            heads.retain(|h| ranked.contains_key(&h.id));
        }
        let key = |h: &Head| -> Option<OffsetDateTime> {
            let local_last = local.get(&h.id).and_then(|v| v.iter().map(|x| x.at).max());
            [h.last, h.added, local_last]
                .into_iter()
                .flatten()
                .max()
                .or(h.updated)
        };
        // A whole phone number is the person asked for: first, whatever their
        // recency. Every other match is in recency order like the whole list.
        let whole_number = crate::phone::canonical(q).is_some();
        let mut keyed: Vec<(u8, Option<OffsetDateTime>, String, Head)> = heads
            .into_iter()
            .map(|h| {
                let exact = whole_number && ranked.as_ref().and_then(|r| r.get(&h.id)) == Some(&0);
                (u8::from(!exact), key(&h), h.name.to_lowercase(), h)
            })
            .collect();
        keyed.sort_by(|a, b| {
            a.0.cmp(&b.0)
                .then_with(|| b.1.cmp(&a.1))
                .then_with(|| a.2.cmp(&b.2))
        });
        let total = keyed.len() as u32;
        let limit = if limit == 0 {
            PAGE_DEFAULT
        } else {
            limit.min(PAGE_MAX)
        };
        let spend_visible = self.can("customers.view".into());
        let view = self.view_of();
        let rows: Vec<CustomerRowView> = keyed
            .iter()
            .skip(offset as usize)
            .take(limit as usize)
            .filter_map(|(_, _, _, h)| {
                let row = self.customer_row(&branch, &h.id)?;
                let customer = view(&row)?;
                let figs = self.figures_of(
                    &row,
                    local.get(&h.id).map(Vec::as_slice).unwrap_or_default(),
                );
                Some(row_view(
                    customer,
                    &row,
                    &figs,
                    tz,
                    now,
                    &locale,
                    spend_visible,
                ))
            })
            .collect();
        Ok(CustomerPageView {
            has_more: (offset as usize + rows.len()) < keyed.len(),
            rows,
            total,
            spend_visible,
        })
    }

    /// A customer's profile: who they are, their figures, what they usually
    /// have (ready to add), their favourites coloured by how strong the habit
    /// is, and what is worth knowing. Local; works offline. `None` when this
    /// till does not hold the customer. Needs `customers.attach` or
    /// `customers.view`.
    pub fn customer_profile(
        &self,
        customer_id: String,
    ) -> Result<Option<CustomerProfileView>, CoreError> {
        self.require_customers_read()?;
        let branch = self.session_branch_id()?;
        let Some(row) = self.customer_row(&branch, &customer_id) else {
            return Ok(None);
        };
        let Some(customer) = self.view_of()(&row) else {
            return Ok(None);
        };
        let locale = self.current_locale();
        let tz = crate::timefmt::branch_tz(&self.store);
        let now = self.corrected_now();
        let local = self
            .local_visits(Some(&customer_id))
            .remove(&customer_id)
            .unwrap_or_default();
        let figs = self.figures_of(&row, &local);
        let srv = server_profile(&row);
        let spend_visible = self.can("customers.view".into());
        let rv = row_view(customer, &row, &figs, tz, now, &locale, spend_visible);
        let catalog = self.catalog().ok();
        let (items, addons) = match &catalog {
            Some(c) => (c.items.as_slice(), c.addons.as_slice()),
            None => (&[][..], &[][..]),
        };
        let no_pricing = PricingMirror::default();
        let menu = Menu {
            items,
            addons,
            pricing: catalog.as_ref().map_or(&no_pricing, |c| &c.pricing),
        };
        let pay = |code: &str| self.payment_method_label(code.to_string());
        Ok(Some(build_profile(
            rv,
            srv.as_ref(),
            &figs,
            &menu,
            tz,
            now,
            &locale,
            self.can("customers.edit".into()) && self.server_takes(crate::customer_sync::EDIT_OP),
            spend_visible,
            &pay,
        )))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn t(s: &str) -> OffsetDateTime {
        wire::parse_rfc3339(s).unwrap()
    }

    fn cairo() -> Tz {
        madar_time::DEFAULT_ZONE
    }

    #[test]
    fn a_habits_strength_is_its_shown_share_alone() {
        // The same table as MadarRust's `customer_habit_tier` (customers_tests
        // `tier_of`): a higher share never wears a lower word.
        for (share, word) in [
            (0, "sometimes"),
            (29, "sometimes"),
            (30, "often"),
            (59, "often"),
            (60, "always"),
            (100, "always"),
        ] {
            assert_eq!(strength_of(share), word, "{share}%");
        }
        let rank = |w: &str| {
            ["sometimes", "often", "always"]
                .iter()
                .position(|x| *x == w)
                .unwrap()
        };
        for share in 0..100 {
            assert!(
                rank(strength_of(share)) <= rank(strength_of(share + 1)),
                "{share}%"
            );
        }
        // One base, rounded half up like the server's `customer_habit_share`.
        assert_eq!((pct(14, 23), pct(1, 2), pct(2, 0)), (61, 50, 0));
    }

    #[test]
    fn the_standing_follows_the_visits_and_the_gap() {
        assert_eq!(tier(0, None, None, None), "");
        assert_eq!(tier(1, Some(2), None, Some(2)), "new");
        assert_eq!(tier(2, Some(40), None, Some(60)), "");
        assert_eq!(tier(4, Some(3), Some(4.0), Some(30)), "regular");
        assert_eq!(tier(12, Some(3), Some(2.0), Some(90)), "loyal");
        // A weekly regular gone a month: lapsed. Three weeks is the floor.
        assert_eq!(tier(8, Some(30), Some(7.0), Some(120)), "lapsed");
        assert_eq!(
            tier(8, Some(20), Some(2.0), Some(120)),
            "regular",
            "under three weeks is not lapsed"
        );
    }

    #[test]
    fn this_tills_newer_sales_are_counted_once() {
        // The server sends the day of the last visit; the till reads it as
        // that day's noon in the branch zone.
        let srv_last = day_noon(cairo(), Some("2026-12-10")).unwrap();
        let local = vec![
            // On the server's last day, and the feed carries it: counted.
            LocalVisit {
                at: t("2026-12-10T08:00:00Z"),
                confirmed: true,
                total: 900,
                lines: vec![],
            },
            // A later day: not counted yet.
            LocalVisit {
                at: t("2026-12-12T09:00:00Z"),
                confirmed: true,
                total: 500,
                lines: vec![],
            },
            // The server's last day, but rung here and not synced: not counted.
            LocalVisit {
                at: t("2026-12-10T10:00:00Z"),
                confirmed: false,
                total: 300,
                lines: vec![],
            },
        ];
        let f = figures(
            true,
            cairo(),
            Some(srv_last),
            4,
            4000,
            None,
            Some(t("2026-01-01T00:00:00Z")),
            &local,
        );
        assert_eq!(f.visits, 6);
        assert_eq!(f.spent, 4800);
        assert_eq!(f.last, Some(t("2026-12-12T09:00:00Z")));
        assert_eq!(f.local.len(), 2);
        // No server profile yet: every local sale counts.
        let f = figures(false, cairo(), None, 0, 0, None, None, &local);
        assert_eq!(f.visits, 3);
        assert_eq!(f.first, Some(t("2026-12-10T08:00:00Z")));
    }

    /// The Last visit figure: a day word up to a week, the date beyond, the
    /// time only for a visit this till rang; its caption the weekday date.
    #[test]
    fn the_last_visit_reads_as_a_day_with_the_tills_own_time() {
        let now = t("2026-12-12T10:00:00Z");
        let morning = t("2026-12-12T07:41:00Z"); // 09:41 in Cairo
        assert_eq!(
            last_visit_value(cairo(), morning, now, true, "en"),
            "Today, 09:41 AM"
        );
        assert_eq!(
            last_visit_value(cairo(), morning, now, true, "ar"),
            "اليوم، 09:41 ص"
        );
        assert_eq!(
            last_visit_value(cairo(), morning, now, false, "en"),
            "Today"
        );
        assert_eq!(
            last_visit_value(cairo(), t("2026-12-09T10:00:00Z"), now, false, "en"),
            "3 days ago"
        );
        assert_eq!(
            last_visit_value(cairo(), t("2026-12-01T10:00:00Z"), now, false, "en"),
            "Dec 1"
        );
        assert_eq!(weekday_date(cairo(), morning, now, "en"), "Sat 12 Dec");
        assert_eq!(weekday_date(cairo(), morning, now, "ar"), "سبت 12 ديسمبر");
    }

    #[test]
    fn days_are_the_branch_calendar() {
        let now = t("2026-12-12T10:00:00Z"); // 12:00 in Cairo
        assert_eq!(
            relative_day(cairo(), t("2026-12-12T06:00:00Z"), now, "en"),
            "Today"
        );
        // 23:30 UTC on the 11th is already the 12th in Cairo.
        assert_eq!(
            relative_day(cairo(), t("2026-12-11T23:30:00Z"), now, "en"),
            "Today"
        );
        assert_eq!(
            relative_day(cairo(), t("2026-12-11T10:00:00Z"), now, "en"),
            "Yesterday"
        );
        assert_eq!(
            relative_day(cairo(), t("2026-12-08T10:00:00Z"), now, "en"),
            "4 days ago"
        );
        assert_eq!(
            relative_day(cairo(), t("2026-11-20T10:00:00Z"), now, "en"),
            "3 weeks ago"
        );
        assert_eq!(
            relative_day(cairo(), t("2026-09-01T10:00:00Z"), now, "en"),
            "Sep 1"
        );
        assert_eq!(
            relative_day(cairo(), t("2025-09-01T10:00:00Z"), now, "en"),
            "Sep 1, 2025"
        );
        assert!(
            relative_day(cairo(), t("2025-09-01T10:00:00Z"), now, "ar").starts_with("1 "),
            "the day first in Arabic"
        );
        // Arabic counts read in their own forms (review U1, N1).
        assert_eq!(
            relative_day(cairo(), t("2026-12-10T10:00:00Z"), now, "ar"),
            "منذ يومين"
        );
        assert_eq!(
            relative_day(cairo(), t("2026-12-07T10:00:00Z"), now, "ar"),
            "منذ 5 أيام"
        );
        assert_eq!(
            relative_day(cairo(), t("2026-12-01T10:00:00Z"), now, "ar"),
            "منذ 11 يومًا"
        );
        assert_eq!(
            relative_day(cairo(), t("2026-11-26T10:00:00Z"), now, "ar"),
            "منذ أسبوعين"
        );
    }

    fn menu_items() -> Vec<crate::menu::MenuItemView> {
        vec![crate::menu::MenuItemView {
            id: "latte".into(),
            name: "Latte".into(),
            description: None,
            category_id: None,
            base_price_minor: 500,
            image_url: None,
            local_image_path: None,
            is_active: true,
            default_milk_addon_id: None,
            allowed_addon_ids: vec![],
            sizes: vec![crate::menu::ItemSizeView {
                id: "s1".into(),
                label: "Large".into(),
                price_minor: 600,
                is_active: true,
            }],
            addon_slots: vec![],
            optional_fields: vec![],
            recipes: vec![],
            recipe_steps: vec![],
            kind: "item".into(),
        }]
    }

    #[test]
    fn the_profile_puts_this_tills_sale_on_top_of_the_servers() {
        let srv: ServerProfile = serde_json::from_value(json!({
            "v": 1, "visits": 4, "spent": 4000, "avg": 1000,
            "first_on": "2026-11-01", "last_on": "2026-12-08",
            "window": 4, "lines": 5, "cadence_days": 12.3, "daypart": "morning",
            "items": [{"id": "latte", "name": "Latte", "size": "Large", "n": 4, "qty": 4,
                       "way": {"size": "Large", "addons": [{"id": "oat", "qty": 1}]}},
                      {"id": "gone", "name": "Old cake", "size": null, "n": 1, "qty": 1, "way": null},
                      {"id": "latte2", "name": "Latte", "size": "Large", "n": 1, "qty": 1}],
            "addons": [{"id": "oat", "name": "Oat milk", "n": 3, "qty": 3}],
            "usual": {"id": "latte", "name": "Latte", "size": "Large", "addons": [{"id": "oat", "qty": 1}], "n": 3},
            "last": [{"id": "latte", "name": "Latte", "size": "Large", "addons": [], "qty": 1}],
            "modes": {"takeaway": 4}, "pay": {"card": 4}
        }))
        .unwrap();
        let oat = AddonSelection {
            addon_item_id: "oat".into(),
            qty: 1,
        };
        let local = vec![LocalVisit {
            at: t("2026-12-12T07:00:00Z"),
            confirmed: false,
            total: 1100,
            lines: vec![SoldLine {
                item_id: "latte".into(),
                size: Some("Large".into()),
                addons: vec![oat.clone()],
                qty: 1,
                plain: true,
                ..Default::default()
            }],
        }];
        let figs = figures(
            true,
            cairo(),
            day_noon(cairo(), srv.last_on.as_deref()),
            srv.visits,
            srv.spent,
            day_noon(cairo(), srv.first_on.as_deref()),
            None,
            &local,
        );
        let items = menu_items();
        let addons: Vec<crate::menu::AddonItemView> = vec![crate::menu::AddonItemView {
            id: "oat".into(),
            name: "Oat milk".into(),
            addon_type: "milk".into(),
            default_price_minor: 100,
            is_active: true,
            ingredients: vec![],
        }];
        let menu = Menu {
            items: &items,
            addons: &addons,
            pricing: &PricingMirror::default(),
        };
        let customer = CustomerView {
            id: "c1".into(),
            name: "Mona".into(),
            phone: None,
            phone_hint: None,
            loyalty_customer_id: None,
            pending: false,
            is_member: false,
            balance_label: None,
            source: None,
        };
        let now = t("2026-12-12T10:00:00Z");
        let row = row_view(
            customer.clone(),
            &json!({}),
            &figs,
            cairo(),
            now,
            "en",
            true,
        );
        let p = build_profile(
            row,
            Some(&srv),
            &figs,
            &menu,
            cairo(),
            now,
            "en",
            false,
            true,
            &|m| m.to_uppercase(),
        );
        assert!(p.has_history && p.includes_local);
        assert_eq!(p.row.visits, 5);
        assert_eq!(p.row.last_visit_label, "Today");
        assert_eq!(p.row.tier, "regular");
        let usual = p.usual.expect("the usual");
        assert_eq!(
            (usual.name.as_str(), usual.size_label.as_deref()),
            ("Latte", Some("Large"))
        );
        assert_eq!(usual.words, "Large · Oat milk");
        assert_eq!(p.usual_detail, "4 of 5 visits", "today's latte counted in");
        assert_eq!(p.usual_share_pct, 80);
        assert_eq!(p.top_items[0].count, 5);
        assert_eq!(p.top_items[0].strength, "always");
        assert!(
            p.top_items[0].line.is_some(),
            "how she has it, ready to add"
        );
        let cake = p.top_items.iter().find(|i| i.id == "gone").unwrap();
        assert!(
            cake.line.is_none(),
            "an item no longer sold is shown, not offered"
        );
        assert_eq!(p.top_addons[0].name, "Oat milk");
        assert_eq!(p.top_addons[0].count, 4);
        assert_eq!(p.last_order.len(), 1);
        assert_eq!(
            p.last_order[0].words, "Large · Oat milk",
            "the newest sale is this till's"
        );
        assert!(p.insights.iter().any(|i| i.key == "daypart"));
        assert!(p
            .insights
            .iter()
            .any(|i| i.key == "pay" && i.text.contains("CARD")));
        assert!(
            p.insights
                .iter()
                .any(|i| i.key == "cadence" && i.text.contains("every 12 days")),
            "{:?}",
            p.insights
        );
        assert!(!p.history_pending && p.history_note.is_empty());
        assert_eq!(p.avg_ticket_minor, 5100 / 5);

        // Without `customers.view`: what she likes, never what she spends (S6).
        let row = row_view(
            customer.clone(),
            &json!({}),
            &figs,
            cairo(),
            now,
            "en",
            false,
        );
        let p = build_profile(
            row,
            Some(&srv),
            &figs,
            &menu,
            cairo(),
            now,
            "en",
            false,
            false,
            &|m| m.to_uppercase(),
        );
        assert_eq!(
            (p.row.spent_minor, p.avg_ticket_minor, p.spend_visible),
            (0, 0, false)
        );
        assert!(!p.insights.iter().any(|i| i.key == "pay"));
        assert!(p.usual.is_some());

        // The server's history not in yet: this till's sale is all there is,
        // and nothing pretends it is the whole of it (S11).
        let figs = figures(
            false,
            cairo(),
            None,
            0,
            0,
            None,
            Some(t("2026-12-11T08:00:00Z")),
            &local,
        );
        let row = row_view(customer, &json!({}), &figs, cairo(), now, "en", true);
        assert_eq!(
            (
                row.tier.as_str(),
                row.visits_label.as_str(),
                row.history_pending
            ),
            ("", "1+", true)
        );
        let p = build_profile(
            row,
            None,
            &figs,
            &menu,
            cairo(),
            now,
            "en",
            false,
            true,
            &|m| m.to_uppercase(),
        );
        assert!(p.history_pending && !p.history_note.is_empty());
        assert!(p.since_label.is_empty() && p.insights.is_empty());
    }

    /// A favourite the server sends without a `way` is still one tap: its
    /// usual size, no add-ons (review U1, S9).
    #[test]
    fn a_favourite_without_a_way_is_still_one_tap() {
        let srv: ServerProfile = serde_json::from_value(json!({
            "visits": 3, "window": 3, "lines": 3,
            "items": [{"id": "latte", "name": "Latte", "size": "Large", "n": 3, "qty": 3}]
        }))
        .unwrap();
        let figs = figures(true, cairo(), None, 3, 0, None, None, &[]);
        let items = menu_items();
        let menu = Menu {
            items: &items,
            addons: &[],
            pricing: &PricingMirror::default(),
        };
        let customer = CustomerView {
            id: "c1".into(),
            name: "Mona".into(),
            phone: None,
            phone_hint: None,
            loyalty_customer_id: None,
            pending: false,
            is_member: false,
            balance_label: None,
            source: None,
        };
        let now = t("2026-12-12T10:00:00Z");
        let row = row_view(customer, &json!({}), &figs, cairo(), now, "en", true);
        let p = build_profile(
            row,
            Some(&srv),
            &figs,
            &menu,
            cairo(),
            now,
            "en",
            false,
            true,
            &|m| m.to_string(),
        );
        let line = p.top_items[0].line.as_ref().expect("addable");
        assert_eq!(line.size_label.as_deref(), Some("Large"));
    }

    #[test]
    fn a_lapsed_regular_is_said_with_their_usual_gap() {
        let srv: ServerProfile = serde_json::from_value(json!({
            "visits": 6, "spent": 6000, "first_on": "2026-09-01",
            "last_on": "2026-10-01", "window": 6, "cadence_days": 6.0
        }))
        .unwrap();
        let figs = figures(
            true,
            cairo(),
            day_noon(cairo(), srv.last_on.as_deref()),
            6,
            6000,
            day_noon(cairo(), srv.first_on.as_deref()),
            None,
            &[],
        );
        let now = t("2026-12-12T10:00:00Z");
        let out = insights(&srv, &figs, 6, cairo(), now, "en", true, &|m| m.to_string());
        assert_eq!(out[0].key, "due");
        assert_eq!(out[0].tone, "warning");
        assert!(out[0].text.contains("every 6 days"), "{}", out[0].text);
        let ar = insights(&srv, &figs, 6, cairo(), now, "ar", true, &|m| m.to_string());
        assert!(ar[0].text.contains("كل 6 أيام"), "{}", ar[0].text);
    }
}
