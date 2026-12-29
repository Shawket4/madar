//! Kitchen Display System — client side (PLAN §"Kitchen Display System").
//!
//! A KDS device subscribes to the `kitchen` topic on the unified bus (one SSE,
//! `realtime.rs`) and shows the branch's outstanding kitchen tickets — fed by BOTH
//! waiter rounds AND teller counter orders (the source-agnostic substrate). Each
//! station bumps its own lines; a ticket is "ready" when every line is bumped. The
//! seed/refresh list is `GET /kitchen/orders` (cached so the board survives a
//! reconnect); bump/unbump are online-direct writes.
//!
//! This module holds the FFI view DTOs + pure mappers + the feed sort. The exported
//! `MadarCore` methods (list_stations / feed / bump / unbump) live in `lib.rs`.
//!
//! Bump/unbump are OUTBOX-BACKED (Phase E §2): each tap writes a durable replay op
//! first, then drains to `POST /sync/replay` (online-direct when connected), so a
//! network blip never loses a bump. A read-time overlay of the still-pending bumps
//! ([`overlay_pending_bumps`]) reflects the cook's latest tap on the board instantly,
//! even offline, before the op syncs.

use crate::time_compat::OwnOffset;
use madar_api::models;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

// ── Outbox command (durable bump intent) ──────────────────────────────────────

/// The payload of a queued bump/unbump op. The direction lives in the outbox
/// `op_type` (`bump_kitchen` / `unbump_kitchen`); the kitchen line `item_id` is the
/// natural idempotency key (re-bumping a bumped line is a server-side no-op).
#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct BumpCommand {
    pub item_id: String,
    /// `None` for a bill's round, whose places never change.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub dish: Option<TapDish>,
}

/// The dish a tap was made on. A line's id is its PLACE in a cart sent ahead of
/// its sale, and another dish may stand there by now: the tap is not that one's.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct TapDish {
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size_label: Option<String>,
    /// How many the screen showed, which is what the cook made: the order may
    /// ask for more by now. An older screen does not say.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub qty: Option<i32>,
}

impl TapDish {
    pub(crate) fn of(l: &KdsLineView) -> Self {
        TapDish {
            name: l.name.clone(),
            size_label: l.size_label.clone(),
            qty: Some(l.qty),
        }
    }

    /// Are they one dish? A size only one of them names says nothing, as at the
    /// server; and one may have the till's language, the other the server's.
    pub(crate) fn same(&self, other: &TapDish, store: &crate::store::Store) -> bool {
        (other.size_label == self.size_label
            || other.size_label.is_none()
            || self.size_label.is_none())
            && (other.name == self.name || crate::menu::one_dish(store, &self.name, &other.name))
    }

    /// The dish a LAN tap (its data, or its replay op) names. An older screen
    /// names none.
    pub(crate) fn said(v: &serde_json::Value) -> Option<Self> {
        serde_json::from_value(v.get("dish")?.clone()).ok()
    }
}

// ── FFI view DTOs ─────────────────────────────────────────────────────────────

/// A kitchen station (Grill, Bar…) for the KDS station picker + chit printing.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct KdsStationView {
    pub id: String,
    pub name: String,
    pub is_default: bool,
    pub is_active: bool,
    /// Wire name of the station's printer brand (e.g. "star", "epson"), if set.
    pub printer_brand: Option<String>,
    pub printer_ip: Option<String>,
    pub printer_port: Option<i32>,
}

/// One outstanding kitchen ticket (a fired waiter round or a teller order).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct KdsTicketView {
    pub id: String,
    pub kitchen_ref: Option<String>,
    pub table_label: Option<String>,
    pub round_number: i32,
    /// `order` (teller) | `open_ticket` (waiter).
    pub source_type: String,
    /// firing | ready | voided.
    pub status: String,
    pub created_at: String,
    pub items: Vec<KdsLineView>,
}

/// A kitchen screen's board row (sweep APPS-W2-1): an open ticket, or one the
/// kitchen finished a moment ago (`finished_at`), so the Expo's Ready lane and
/// Recall can show it. The POS board keeps [`KdsTicketView`] via `kds_list`.
#[derive(Clone, Debug)]
pub struct KdsBoardTicket {
    pub ticket: KdsTicketView,
    /// When its last line was bumped (the server's close, or this device's
    /// record of a LAN copy going done). `None` while it is open.
    pub finished_at: Option<String>,
}

/// The short number a person reads for a kitchen ticket, the way the POS
/// prints it: a till sale's receipt number (`36B-12`, madar-shared's
/// `display_number_from_ref` over its `<BR>-<YYMMDD>-<DEV>-<RRRR>` ref), and a
/// waiter's ticket as `T-` and its number of the day (`T-TESTBR-261011-0010` →
/// `T-10`). `None` when the ticket has no reference yet (fired offline).
pub fn display_ref(kitchen_ref: Option<&str>, source_type: &str) -> Option<String> {
    let r = kitchen_ref.map(str::trim).filter(|r| !r.is_empty())?;
    let seq = |s: &str| s.split('~').next().and_then(|n| n.parse::<i64>().ok());
    let last = r.rsplit('-').next().unwrap_or(r);
    if source_type == "open_ticket" || r.starts_with("T-") {
        return Some(match seq(last) {
            Some(n) => format!("T-{n}"),
            None => r.to_string(),
        });
    }
    Some(match seq(last) {
        Some(n) => madar_ids::order_ref::display_number_from_ref(Some(r), n),
        None => r.to_string(),
    })
}

#[cfg(test)]
mod display_ref_tests {
    use super::display_ref;

    #[test]
    fn a_till_sale_reads_like_its_receipt() {
        assert_eq!(
            display_ref(Some("ARK-261011-36B-0012"), "order").as_deref(),
            Some("36B-12")
        );
        // A real device-numbered ref from a POS: the receipt reads "Order #244-6".
        assert_eq!(
            display_ref(Some("TEST2-260915-244-0006"), "order").as_deref(),
            Some("244-6")
        );
        // An old server-numbered ref (3-digit sequence): the plain number, as the receipt.
        assert_eq!(
            display_ref(Some("MAADIB-260811-C3423C-011"), "order").as_deref(),
            Some("11")
        );
        // Two devices shared a code offline: the suffix stays on the number.
        assert_eq!(
            display_ref(Some("ARK-261011-36B-0012~a1b2"), "order").as_deref(),
            Some("36B-12~a1b2")
        );
    }

    #[test]
    fn a_waiters_ticket_is_t_and_its_number() {
        assert_eq!(
            display_ref(Some("T-TESTBR-261011-0010"), "open_ticket").as_deref(),
            Some("T-10")
        );
        assert_eq!(
            display_ref(Some("T-DOWNTO-261008-0042"), "order").as_deref(),
            Some("T-42")
        );
    }

    #[test]
    fn no_reference_yet_is_none_and_an_odd_one_is_shown_whole() {
        assert_eq!(display_ref(None, "order"), None);
        assert_eq!(display_ref(Some("  "), "open_ticket"), None);
        assert_eq!(display_ref(Some("ODD"), "order").as_deref(), Some("ODD"));
    }
}

/// One kitchen line (NO prices — the kitchen copy is slim by design).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct KdsLineView {
    pub id: String,
    pub name: String,
    pub qty: i32,
    pub size_label: Option<String>,
    pub modifiers: Vec<String>,
    pub notes: Option<String>,
    pub station_id: Option<String>,
    pub station_name: Option<String>,
    pub bumped: bool,
    /// The combo this line is one item of (C12): the station makes only its
    /// part, tagged with the combo so the pass can bring the rest together.
    pub combo: Option<KdsComboTag>,
}

/// A kitchen line's combo (`KitchenLine.combo`, contract §3.3).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct KdsComboTag {
    /// The combo's header line id: every item of one combo shares it.
    pub line_id: String,
    pub name: String,
}

/// The combo tag a slim `KitchenLine` JSON carries, if any.
fn combo_tag(line: Option<&serde_json::Value>) -> Option<KdsComboTag> {
    let c = line?.get("combo").filter(|c| c.is_object())?;
    Some(KdsComboTag {
        line_id: c.get("line_id")?.as_str()?.to_string(),
        name: c
            .get("name")
            .and_then(|n| n.as_str())
            .unwrap_or_default()
            .to_string(),
    })
}

// ── Mappers ───────────────────────────────────────────────────────────────────

fn flat<T: Clone>(o: &Option<Option<T>>) -> Option<T> {
    o.as_ref().and_then(|x| x.clone())
}

pub(crate) fn station_view(s: &models::KitchenStation) -> KdsStationView {
    let printer_brand = flat(&s.printer_brand)
        .and_then(|b| serde_json::to_value(b).ok())
        .and_then(|v| v.as_str().map(|x| x.to_string()));
    KdsStationView {
        id: s.id.to_string(),
        name: s.name.clone(),
        is_default: s.is_default,
        is_active: s.is_active,
        printer_brand,
        printer_ip: flat(&s.printer_ip),
        printer_port: flat(&s.printer_port),
    }
}

pub(crate) fn ticket_view(t: &models::KitchenTicketView) -> KdsTicketView {
    KdsTicketView {
        id: t.id.to_string(),
        kitchen_ref: flat(&t.kitchen_ref),
        table_label: flat(&t.table_label),
        round_number: t.round_number,
        source_type: t.source_type.clone(),
        status: t.status.clone(),
        created_at: t.created_at.rfc3339_own(),
        items: t.items.iter().map(line_view).collect(),
    }
}

fn line_view(it: &models::KitchenTicketItemView) -> KdsLineView {
    // The slim `line` JSON is the `KitchenLine` shape (name/qty/size/modifiers/notes).
    let line = it.line.as_ref();
    let s = |k: &str| {
        line.and_then(|l| l.get(k))
            .and_then(|v| v.as_str())
            .map(|x| x.to_string())
    };
    let modifiers = line
        .and_then(|l| l.get("modifiers"))
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|m| m.as_str().map(|s| s.to_string()))
                .collect()
        })
        .unwrap_or_default();
    KdsLineView {
        id: it.id.to_string(),
        name: s("name").unwrap_or_else(|| "Item".to_string()),
        qty: it.qty,
        size_label: crate::cart::real_size(s("size_label")),
        modifiers,
        notes: s("notes"),
        station_id: flat(&it.station_id).map(|u| u.to_string()),
        station_name: flat(&it.station_name),
        bumped: it.bumped,
        combo: combo_tag(line),
    }
}

// ── Chit printer routing ──────────────────────────────────────────────────────

/// Where a kitchen chit for one item goes: its station's printer, or — when the
/// item has no station with a printer — the device's own till printer.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct ChitPrinterTarget {
    /// The station the item routes to, when that station has a printer.
    pub station_id: Option<String>,
    pub station_name: Option<String>,
    /// The station printer's LAN address. `None` = print on the till printer.
    pub host: Option<String>,
    pub port: Option<u16>,
    /// The station printer's brand wire name (`epson` / `star`), if set.
    pub brand: Option<String>,
}

impl ChitPrinterTarget {
    /// The device's own till printer.
    pub fn till() -> Self {
        ChitPrinterTarget {
            station_id: None,
            station_name: None,
            host: None,
            port: None,
            brand: None,
        }
    }
    pub fn is_till(&self) -> bool {
        self.host.is_none()
    }
}

/// JetDirect default when a station printer has an address but no port.
pub const DEFAULT_PRINTER_PORT: u16 = 9100;

/// The branch's station routes (`kitchen_routes` on the settings row).
pub(crate) const F_ROUTES: (&str, &str) = ("kitchen_routes", "cache:kitchen_routes");

/// Resolve the printer for ONE item's chit, the way a fired round routes it:
/// the item's own route, else its category's route, else the branch's default
/// station. The station must be active and have a printer; otherwise the chit
/// falls back to the till printer. Pure — the caller supplies synced data.
pub fn resolve_chit_printer(
    item_id: &str,
    category_id: Option<&str>,
    routes: &models::StationRoutes,
    stations: &[KdsStationView],
) -> ChitPrinterTarget {
    let station = routed_station(item_id, category_id, routes, stations);
    match station {
        Some(s) if s.is_active => match s
            .printer_ip
            .as_deref()
            .map(str::trim)
            .filter(|h| !h.is_empty())
        {
            Some(host) => ChitPrinterTarget {
                station_id: Some(s.id.clone()),
                station_name: Some(s.name.clone()),
                host: Some(host.to_string()),
                port: Some(
                    s.printer_port
                        .and_then(|p| u16::try_from(p).ok())
                        .filter(|p| *p != 0)
                        .unwrap_or(DEFAULT_PRINTER_PORT),
                ),
                brand: s.printer_brand.clone(),
            },
            None => ChitPrinterTarget::till(),
        },
        _ => ChitPrinterTarget::till(),
    }
}

/// The station an item routes to: its own route, else its category's, else
/// the branch's default station. `None` when nothing routes it (an unrouted
/// item and no default station, or a route to a station that is gone).
fn routed_station<'a>(
    item_id: &str,
    category_id: Option<&str>,
    routes: &models::StationRoutes,
    stations: &'a [KdsStationView],
) -> Option<&'a KdsStationView> {
    let routed = routes
        .items
        .iter()
        .find(|r| r.menu_item_id.to_string() == item_id)
        .map(|r| r.station_id.to_string())
        .or_else(|| {
            category_id.and_then(|c| {
                routes
                    .categories
                    .iter()
                    .find(|r| r.category_id.to_string() == c)
                    .map(|r| r.station_id.to_string())
            })
        });
    match routed {
        Some(id) => stations.iter().find(|s| s.id == id),
        None => stations.iter().find(|s| s.is_default),
    }
}

// ── Automatic kitchen chits (after the receipt) ───────────────────────────────

/// The branch's rule value that turns automatic chits on.
pub const CHIT_AUTO: &str = "auto_after_receipt";

/// The till's own say on automatic chits (Settings > Printer). Device-local;
/// it never goes on the wire.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum KitchenChitOverride {
    /// Use the branch's rule (the default).
    #[default]
    Follow,
    /// Automatic, whatever the branch says.
    Always,
    /// Tap only, whatever the branch says.
    Never,
}

impl KitchenChitOverride {
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "follow" => Some(Self::Follow),
            "always" => Some(Self::Always),
            "never" => Some(Self::Never),
            _ => None,
        }
    }
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Follow => "follow",
            Self::Always => "always",
            Self::Never => "never",
        }
    }
}

/// Do kitchen chits print by themselves after a sale on this till? A branch
/// row without the key (an older backend, or a never-synced till) reads as
/// "tap only", exactly as before.
pub fn auto_chits_on(branch_rule: Option<&str>, till: KitchenChitOverride) -> bool {
    match till {
        KitchenChitOverride::Always => true,
        KitchenChitOverride::Never => false,
        KitchenChitOverride::Follow => branch_rule == Some(CHIT_AUTO),
    }
}

/// Where the automatic chit of ONE item goes, or `None` when the item gets no
/// automatic chit. `off`, `kds` (screens instead of paper: no duplicates) and
/// an unknown mode print nothing. In `till` / `both`, a branch with at least
/// one active station sends only the items an ACTIVE station takes (item
/// route, category route, else the default station; a route to an inactive
/// station falls through to the default); an unrouted bottle of water gets
/// none. A branch with no active station sends every item to the till.
/// `routes` is `None` when this till does not know the branch's routes (an
/// older backend): the filter is skipped, every item is bound, and the target
/// is what the Kitchen button gives with no routes (default station, else the
/// till printer). The target is always [`resolve_chit_printer`]'s.
pub fn kitchen_bound_target(
    mode: Option<&str>,
    routes: Option<&models::StationRoutes>,
    stations: &[KdsStationView],
    item_id: &str,
    category_id: Option<&str>,
) -> Option<ChitPrinterTarget> {
    if !till_shows_kitchen(mode) {
        return None;
    }
    let empty = models::StationRoutes {
        categories: vec![],
        items: vec![],
    };
    if let Some(known) = routes {
        if stations.iter().any(|s| s.is_active) && !takes_it(item_id, category_id, known, stations)
        {
            return None;
        }
    }
    Some(resolve_chit_printer(
        item_id,
        category_id,
        routes.unwrap_or(&empty),
        stations,
    ))
}

/// Does an ACTIVE station take the item: its own route, else its category's
/// (each only when that station is active), else the default station.
fn takes_it(
    item_id: &str,
    category_id: Option<&str>,
    routes: &models::StationRoutes,
    stations: &[KdsStationView],
) -> bool {
    let active = |id: String| stations.iter().any(|s| s.id == id && s.is_active);
    routes
        .items
        .iter()
        .any(|r| r.menu_item_id.to_string() == item_id && active(r.station_id.to_string()))
        || category_id.is_some_and(|c| {
            routes
                .categories
                .iter()
                .any(|r| r.category_id.to_string() == c && active(r.station_id.to_string()))
        })
        || stations.iter().any(|s| s.is_default && s.is_active)
}

// ── Routing mode ──────────────────────────────────────────────────────────────

/// kv key for the branch's last-known kitchen routing mode.
pub(crate) const K_ROUTING_MODE: &str = "cache:kitchen_routing_mode";

/// Does the TILL show kitchen work in this mode?
///
/// `till` and `both` are the two modes where a fired round is expected to be
/// seen and bumped at the counter. In `kds` the kitchen owns the board, and a
/// till that bumps is bumping behind the cook's back — the line goes dark on a
/// screen someone is still working from. In `off` nothing is routed anywhere,
/// so there is no work to show.
///
/// `None` is "we have never asked the server" — a device bound but not yet
/// synced. It answers `false`, deliberately: hiding a segment costs a tap,
/// showing it in `kds` mode costs the kitchen a ticket.
pub fn till_shows_kitchen(mode: Option<&str>) -> bool {
    matches!(mode, Some("till") | Some("both"))
}

/// Is anything routed to a kitchen at all?
///
/// `off` means the shop does not fire rounds anywhere — no chit, no board, no
/// readiness. A screen that draws "ready" states in `off` mode is describing a
/// workflow the shop does not run.
pub fn kitchen_is_routed(mode: Option<&str>) -> bool {
    !matches!(mode, Some("off"))
}

// ── Offline fire projection (Phase E) ─────────────────────────────────────────
//
// When a waiter fires while offline, the KDS must still show the ticket NOW. The
// fire publishes a projection of itself over the LAN; the KDS overlays it on the
// (stale) cached feed until the real server ticket arrives on reconnect. The ids are
// DERIVED from the round's client idempotency key by the SAME rule the backend uses
// (`kitchen::derive_*`), so the projection dedups against the server feed by id and a
// bump on a derived line id reconciles once the fire syncs.

/// The kitchen-ticket id a fire WILL create, from the round's client idempotency key
/// (madar-shared `madar_sync::kitchen`, the server's rule). Pinned here by
/// `kitchen_id_derivation_matches_backend`.
pub(crate) fn derive_kitchen_ticket_id(round_idem: &str) -> Option<String> {
    let seed = uuid::Uuid::parse_str(round_idem).ok()?;
    Some(madar_sync::kitchen::derive_kitchen_ticket_id(seed).to_string())
}

/// The kitchen-line id for the line at `index` within its derived kitchen ticket.
pub(crate) fn derive_kitchen_item_id(kitchen_ticket_id: &str, index: usize) -> String {
    let kt = uuid::Uuid::parse_str(kitchen_ticket_id).unwrap_or(uuid::Uuid::nil());
    madar_sync::kitchen::derive_kitchen_item_id(kt, index).to_string()
}

/// How a LAN projection routes its lines: the server's rule
/// (`kitchen::resolve_stations`) over the synced routes and stations, under the
/// branch's routing mode (`emit_kitchen_ticket`). The default knows nothing: no
/// station, every line kept (an unknown mode with no stations reads as `till`).
#[derive(Clone, Debug, Default)]
pub(crate) struct ProjectionRouting {
    /// `kitchen_routing_effective` (`kds` | `till` | `both` | `off`), if known.
    pub mode: Option<String>,
    /// The branch's stations as synced (deleted ones are not listed).
    pub stations: Vec<KdsStationView>,
    pub routes: Option<models::StationRoutes>,
    /// Menu item id → its category id.
    pub categories: std::collections::HashMap<String, String>,
}

impl ProjectionRouting {
    /// The station the server would freeze for this menu item
    /// (`kitchen::resolve_stations`): the item's own route, then its
    /// category's, then the default station — each only while that station is
    /// active and listed (a deleted station is not).
    pub(crate) fn station_for(&self, item_id: &str) -> Option<&KdsStationView> {
        let live = |id: String| self.stations.iter().find(|s| s.id == id && s.is_active);
        let routes = self.routes.as_ref();
        routes
            .and_then(|r| {
                r.items
                    .iter()
                    .find(|x| x.menu_item_id.to_string() == item_id)
            })
            .and_then(|x| live(x.station_id.to_string()))
            .or_else(|| {
                let cat = self.categories.get(item_id)?;
                routes
                    .and_then(|r| {
                        r.categories
                            .iter()
                            .find(|x| &x.category_id.to_string() == cat)
                    })
                    .and_then(|x| live(x.station_id.to_string()))
            })
            .or_else(|| self.stations.iter().find(|s| s.is_default && s.is_active))
    }

    /// The mode `emit_kitchen_ticket` applies: the synced one, else the server's
    /// own default (`kds` when the branch has an active station, else `till`).
    fn mode(&self) -> &str {
        match self.mode.as_deref() {
            Some(m) => m,
            None if self.stations.iter().any(|s| s.is_active) => "kds",
            None => "till",
        }
    }

    /// Route a projection's dishes (`item_ids[i]` is dish `i`'s menu item),
    /// AFTER their ids were numbered, as the server numbers them before it
    /// drops a line: `off` projects nothing, `kds` drops the lines no station
    /// takes (nothing left, nothing projected), `till` / `both` keep them all.
    fn route(&self, mut t: KdsTicketView, item_ids: &[String]) -> Option<KdsTicketView> {
        let mode = self.mode();
        if mode == "off" {
            return None;
        }
        let mut items = Vec::with_capacity(t.items.len());
        for (mut line, item) in t.items.into_iter().zip(item_ids) {
            match self.station_for(item) {
                Some(s) => {
                    line.station_id = Some(s.id.clone());
                    line.station_name = Some(s.name.clone());
                }
                None if mode == "kds" => continue,
                None => {}
            }
            items.push(line);
        }
        if items.is_empty() {
            return None;
        }
        t.items = items;
        Some(t)
    }
}

/// How long the kitchen screen's board keeps a ticket the kitchen finished
/// (sweep APPS-W2-1): the Expo's Ready lane shows it until handed off or this
/// long; Recall offers the last ten minutes of it (KB-4, in the app).
pub(crate) const FINISHED_WINDOW_MS: i64 = 30 * 60 * 1000;

/// What goes in or on a dish, worded as the server words its kitchen lines
/// (its copy replaces this one on the same ticket): `2× Oat milk` past one.
fn dish_modifiers(
    addons: &[crate::cart::CartAddonView],
    optionals: &[crate::cart::CartOptionalView],
) -> Vec<String> {
    addons
        .iter()
        .map(|a| {
            if a.qty > 1 {
                format!("{}× {}", a.qty, a.name)
            } else {
                a.name.clone()
            }
        })
        .chain(optionals.iter().map(|o| o.name.clone()))
        .collect()
}

/// What a request says for the kitchen only, one entry per line (blank for
/// none): the cart's kitchen note, then the line's own. Empty when nothing was
/// written, so an ordinary request is the one it always was.
pub(crate) fn kitchen_notes(
    lines: &[crate::cart::CartLineView],
    cart_kitchen_note: Option<&str>,
) -> Vec<String> {
    let notes: Vec<String> = lines
        .iter()
        .map(|l| {
            crate::receipt::joined_notes(cart_kitchen_note, l.kitchen_note.as_deref())
                .unwrap_or_default()
        })
        .collect();
    if notes.iter().all(String::is_empty) {
        return vec![];
    }
    notes
}

/// The lines as a kitchen SCREEN reads them. A board's card has no place of its
/// own for the order's note, and each section sees only its dishes: so what was
/// written for the whole order ("Allergy: nuts") is on every dish, as it is on
/// every paper. The server words its own copy the same (`fire_round`).
pub(crate) fn noted(
    lines: &[crate::cart::CartLineView],
    order_note: Option<&str>,
    kitchen_notes: &[String],
) -> Vec<crate::cart::CartLineView> {
    lines
        .iter()
        .enumerate()
        .map(|(i, l)| {
            let mut l = l.clone();
            let whole = note_for_line(order_note, kitchen_notes.get(i).map(String::as_str));
            l.notes = crate::receipt::joined_notes(whole.as_deref(), l.notes.as_deref());
            l
        })
        .collect()
}

fn note_for_line(order_note: Option<&str>, kitchen_note: Option<&str>) -> Option<String> {
    crate::receipt::joined_notes(order_note, kitchen_note)
}

/// A fire's dishes in the order the server numbers kitchen lines (a combo is
/// never fired itself: each of its items goes, tagged with it, C12), each with
/// its derived id, and each dish's menu item (what routes it). Unrouted: the
/// ids are numbered before any line is dropped, as the server numbers them.
fn fire_dishes(
    kt: &str,
    round_idem: &str,
    lines: &[crate::cart::CartLineView],
) -> (Vec<KdsLineView>, Vec<String>) {
    // Each dish's menu item, in dish order: what routes it (a combo's parts
    // each to their own station, as the server fires them).
    let item_ids: Vec<String> = lines
        .iter()
        .flat_map(|l| -> Vec<String> {
            if l.kind == crate::menu::KIND_COMBO {
                l.parts.iter().map(|p| p.item_id.clone()).collect()
            } else {
                vec![l.item_id.clone()]
            }
        })
        .collect();
    // A combo is never fired itself: each of its items goes to the kitchen,
    // tagged with it (C12), in the order the server numbers kitchen lines.
    let dishes: Vec<KdsLineView> = lines
        .iter()
        .enumerate()
        .flat_map(|(li, l)| -> Vec<KdsLineView> {
            if l.kind == crate::menu::KIND_COMBO {
                // The same tag the catch-up projection gives it
                // ([`projection_from_envelope`]): the round and the line's
                // index in its `items[]` (the cart position).
                let tag = KdsComboTag {
                    line_id: format!("{round_idem}:{li}"),
                    name: l.name.clone(),
                };
                return l
                    .parts
                    .iter()
                    .map(|p| KdsLineView {
                        id: String::new(),
                        name: p.item_name.clone(),
                        qty: (p.qty.max(1) * l.qty.max(1)) as i32,
                        size_label: p.size_label.clone(),
                        modifiers: dish_modifiers(&p.addons, &p.optionals),
                        notes: crate::receipt::joined_notes(p.notes.as_deref(), l.notes.as_deref()),
                        station_id: None,
                        station_name: None,
                        bumped: false,
                        combo: Some(tag.clone()),
                    })
                    .collect();
            }
            vec![KdsLineView {
                id: String::new(),
                name: l.name.clone(),
                qty: l.qty as i32,
                size_label: l.size_label.clone(),
                modifiers: dish_modifiers(&l.addons, &l.optionals),
                notes: l.notes.clone(),
                station_id: None, // set by `routing` below
                station_name: None,
                bumped: false,
                combo: None,
            }]
        })
        .collect();
    let dishes = dishes
        .into_iter()
        .enumerate()
        .map(|(i, mut d)| {
            d.id = derive_kitchen_item_id(kt, i);
            d
        })
        .collect();
    (dishes, item_ids)
}

/// Build the KDS projection of a just-fired round from the cart lines, with the
/// SAME ids the server will mint (so reconnect dedups it). `None` if the round id
/// isn't a UUID (a non-client fire — no projection to predict).
pub(crate) fn build_fire_projection(
    round_idem: &str,
    lines: &[crate::cart::CartLineView],
    table_label: Option<String>,
    round_number: i32,
    created_at: String,
    routing: &ProjectionRouting,
) -> Option<KdsTicketView> {
    let kt = derive_kitchen_ticket_id(round_idem)?;
    let (items, item_ids) = fire_dishes(&kt, round_idem, lines);
    routing.route(
        KdsTicketView {
            id: kt,
            kitchen_ref: None,
            table_label,
            round_number,
            source_type: "open_ticket".into(),
            status: "firing".into(),
            created_at,
            items,
        },
        &item_ids,
    )
}

/// The `send_cart_to_kitchen` request (madar-shared `SendCartRequest`) for a
/// counter cart (from madar #21): EVERY dish, unrouted, in the order the
/// server numbers a sale's kitchen lines, so the server's line `i` is the
/// LAN copy's line `i` (`derive_kitchen_item_id(cart_key, i)`) and the sale
/// that takes the ticket over numbers its lines the same. The server routes
/// them itself. A combo's parts are its lines, as on the board.
pub(crate) fn cart_send_request(
    branch_id: &str,
    cart_key: &str,
    lines: &[crate::cart::CartLineView],
    kitchen_ref: Option<&str>,
    sent_at: &str,
) -> Option<serde_json::Value> {
    let kt = derive_kitchen_ticket_id(cart_key)?;
    let (dishes, item_ids) = fire_dishes(&kt, cart_key, lines);
    let wire: Vec<serde_json::Value> = dishes
        .iter()
        .zip(&item_ids)
        .map(|(d, item)| {
            serde_json::json!({
                "menu_item_id": uuid::Uuid::parse_str(item).ok(),
                "name": d.name,
                "qty": d.qty.max(1),
                "size_label": d.size_label,
                "modifiers": d.modifiers,
                "notes": d.notes,
            })
        })
        .collect();
    Some(serde_json::json!({
        "branch_id": branch_id,
        "cart_key": cart_key,
        "kitchen_ref": kitchen_ref,
        "lines": wire,
        "sent_at": sent_at,
    }))
}

/// The KDS projection of a fire or round from its replay envelope (catch-up of an
/// op rung while no relay ran): the SAME derived ids as the live projection, line
/// names from the catalogue.
pub(crate) fn projection_from_envelope(
    envelope: &serde_json::Value,
    names: &std::collections::HashMap<String, String>,
    created_at: &str,
    routing: &ProjectionRouting,
) -> Option<KdsTicketView> {
    let req = envelope.get("request")?;
    // Each dish's menu item, in dish order (a combo line's picks are its dishes).
    let menu_of = |v: &serde_json::Value| {
        v.get("menu_item_id")
            .and_then(|m| m.as_str())
            .unwrap_or("")
            .to_string()
    };
    let item_ids: Vec<String> = req
        .get("items")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .flat_map(
                    |it| match it.pointer("/combo/picks").and_then(|p| p.as_array()) {
                        Some(picks) => picks.iter().map(menu_of).collect::<Vec<_>>(),
                        None => vec![menu_of(it)],
                    },
                )
                .collect()
        })
        .unwrap_or_default();
    let round_idem = req
        .get("round_idempotency_key")
        .or_else(|| req.get("idempotency_key"))
        .and_then(|v| v.as_str())?;
    let kt = derive_kitchen_ticket_id(round_idem)?;
    let name_of = |id: &str| names.get(id).cloned().unwrap_or_else(|| "Item".into());
    // A line's note with the order's in front, as [`noted`] words it.
    let notes_of = |li: usize, own: Option<&serde_json::Value>| {
        let whole = note_for_line(
            req.get("notes").and_then(|n| n.as_str()),
            req.pointer(&format!("/kitchen_notes/{li}"))
                .and_then(|n| n.as_str()),
        );
        crate::receipt::joined_notes(whole.as_deref(), own.and_then(|x| x.as_str()))
    };
    let items = req
        .get("items")
        .and_then(|v| v.as_array())
        .map(|a| {
            a.iter()
                .enumerate()
                .flat_map(|(li, it)| -> Vec<KdsLineView> {
                    let menu = it
                        .get("menu_item_id")
                        .and_then(|m| m.as_str())
                        .unwrap_or("");
                    let qty = it.get("quantity").and_then(|q| q.as_i64()).unwrap_or(1);
                    // A combo line: its picks are the dishes (C12).
                    if let Some(picks) = it.pointer("/combo/picks").and_then(|p| p.as_array()) {
                        let tag = KdsComboTag {
                            line_id: format!("{round_idem}:{li}"),
                            name: name_of(menu),
                        };
                        return picks
                            .iter()
                            .map(|p| KdsLineView {
                                id: String::new(),
                                name: name_of(
                                    p.get("menu_item_id").and_then(|m| m.as_str()).unwrap_or(""),
                                ),
                                qty: (p
                                    .get("quantity")
                                    .and_then(|q| q.as_i64())
                                    .unwrap_or(1)
                                    .max(1)
                                    * qty.max(1)) as i32,
                                size_label: crate::cart::real_size(
                                    p.get("size_label")
                                        .and_then(|x| x.as_str())
                                        .map(str::to_string),
                                ),
                                modifiers: Vec::new(),
                                notes: crate::receipt::joined_notes(
                                    p.get("notes").and_then(|x| x.as_str()),
                                    notes_of(li, it.get("notes")).as_deref(),
                                ),
                                station_id: None,
                                station_name: None,
                                bumped: false,
                                combo: Some(tag.clone()),
                            })
                            .collect();
                    }
                    vec![KdsLineView {
                        id: String::new(),
                        name: name_of(menu),
                        qty: qty as i32,
                        size_label: crate::cart::real_size(
                            it.get("size_label")
                                .and_then(|x| x.as_str())
                                .map(str::to_string),
                        ),
                        modifiers: Vec::new(),
                        notes: notes_of(li, it.get("notes")),
                        station_id: None,
                        station_name: None,
                        bumped: false,
                        combo: None,
                    }]
                })
                .enumerate()
                .map(|(i, mut d)| {
                    d.id = derive_kitchen_item_id(&kt, i);
                    d
                })
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    if items.is_empty() {
        return None;
    }
    let is_round = envelope.get("op").and_then(|o| o.as_str()) == Some("add_ticket_round");
    routing.route(
        KdsTicketView {
            id: kt,
            kitchen_ref: None,
            table_label: None,
            // The envelope does not carry the round's number; it is never the first.
            round_number: if is_round { 2 } else { 1 },
            source_type: "open_ticket".into(),
            status: "firing".into(),
            created_at: created_at.to_string(),
            items,
        },
        &item_ids,
    )
}

/// Overlay LAN-received (un-synced) kitchen tickets onto the server feed: include a
/// projected ticket only when the server feed doesn't already have it (dedup by id —
/// the derived id == the eventual server id), and never a voided one. The host then
/// sees an offline fire instantly; on reconnect the server row replaces it cleanly.
pub(crate) fn overlay_lan_tickets(feed: &mut Vec<KdsTicketView>, lan: Vec<KdsTicketView>) {
    let have: std::collections::HashSet<String> = feed.iter().map(|t| t.id.clone()).collect();
    for t in lan {
        if !have.contains(&t.id) && t.status != "voided" {
            feed.push(t);
        }
    }
}

/// When a send of an order was made, by the corrected clock of the till that
/// made it: its version, the later one being the order as it stands.
pub(crate) fn sent_ms(t: &KdsTicketView) -> i64 {
    use madar_time::ext::*;
    madar_time::wire::parse_rfc3339(&t.created_at).map_or(0, |d| d.unix_millis())
}

/// Do two copies of one order ask for the very same dishes, made or not?
pub(crate) fn same_order(a: &KdsTicketView, b: &KdsTicketView) -> bool {
    let size = |l: &KdsLineView| crate::cart::real_size(l.size_label.clone());
    a.items.len() == b.items.len()
        && a.items.iter().all(|x| {
            b.items.iter().any(|y| {
                x.id == y.id
                    && x.name == y.name
                    && x.qty == y.qty
                    && size(x) == size(y)
                    && x.modifiers == y.modifiers
                    && x.notes == y.notes
            })
        })
}

/// Which dish of `before` each dish of `now` is. A line's id is its place in
/// the cart, so: the very same plate wherever it is now, else the same dish in
/// the same place (the server's rule, `refresh_kitchen_lines`).
pub(crate) fn same_plates(before: &[KdsLineView], now: &[KdsLineView]) -> Vec<Option<usize>> {
    let mut was: Vec<Option<usize>> = vec![None; now.len()];
    let mut taken = vec![false; before.len()];
    for (same_place, same_words) in [(true, true), (false, true), (true, false)] {
        for (was, l) in was.iter_mut().zip(now) {
            if was.is_some() {
                continue;
            }
            *was = before.iter().enumerate().position(|(i, o)| {
                !taken[i]
                    && o.name == l.name
                    && o.size_label == l.size_label
                    && (!same_place || o.id == l.id)
                    && (!same_words || (o.modifiers == l.modifiers && o.notes == l.notes))
            });
            if let Some(i) = *was {
                taken[i] = true;
            }
        }
    }
    was
}

/// The id of the line that asks for more of the dish on `line`.
pub(crate) fn more_id(line: &str) -> Option<String> {
    let line = uuid::Uuid::parse_str(line).ok()?;
    Some(madar_sync::kitchen::derive_kitchen_more_id(line).to_string())
}

/// Those ids, one after the other: as many as an order is ever changed by.
pub(crate) fn more_ids(line: &str) -> impl Iterator<Item = String> {
    std::iter::successors(more_id(line), |id| more_id(id)).take(16)
}

/// Lay an order sent whole, `t`, over the board's lines of it: what the cook
/// made stays made, more of it is a line of its own for the difference only, and
/// a dish not made yet has its new amount (the server's rule too,
/// `madar_sync::kitchen::change_lines`). `was` and the answer: line id → the
/// amount it asked for before it changed.
pub(crate) fn change_order(
    before: &[KdsLineView],
    was: &BTreeMap<String, i32>,
    t: &mut KdsTicketView,
) -> BTreeMap<String, i32> {
    use madar_sync::kitchen::{change_lines, Alike, BoardLine};
    let size = |l: &KdsLineView| crate::cart::real_size(l.size_label.clone());
    let board: Vec<BoardLine> = before
        .iter()
        .map(|l| BoardLine {
            qty: l.qty,
            made: l.bumped,
            was_qty: was.get(&l.id).copied(),
        })
        .collect();
    let asked: Vec<i32> = t.items.iter().map(|l| l.qty).collect();
    let after = change_lines(&board, &asked, |b, n| {
        let (b, l) = (&before[b], &t.items[n]);
        let dish = b.name == l.name && size(b) == size(l);
        Alike {
            dish,
            words: dish && b.modifiers == l.modifiers && b.notes == l.notes,
            place: b.id == l.id,
            more: dish && more_ids(&l.id).any(|id| id == b.id),
        }
    });
    let mut marks = BTreeMap::new();
    let mut items: Vec<KdsLineView> = Vec::new();
    for l in after {
        let mut line = t.items[l.line].clone();
        if l.nth > 0 {
            let Some(id) = items.last().and_then(|last| more_id(&last.id)) else {
                continue; // not a line id: never one of a cart's
            };
            line.id = id;
        }
        line.qty = l.qty;
        line.bumped = l.made;
        if let Some(q) = l.was_qty {
            marks.insert(line.id.clone(), q);
        }
        items.push(line);
    }
    t.items = items;
    if !t.items.is_empty() && t.items.iter().all(|l| l.bumped) && t.status != "voided" {
        t.status = "ready".into();
    }
    marks
}

/// Does the server's `row` have the order as `send` asked for it? Sent again,
/// it would change nothing there.
pub(crate) fn row_has(row: &KdsTicketView, send: &KdsTicketView) -> bool {
    let mut again = send.clone();
    change_order(&row.items, &BTreeMap::new(), &mut again);
    same_order(&again, row)
}

/// Finish the line `id`, or take that back. `showed`: the amount on the cook's
/// screen, which is what they made; the rest is still to be made, on a line of
/// its own (the server's rule too, `keep_rest_to_make`).
pub(crate) fn press_line(
    items: &mut Vec<KdsLineView>,
    id: &str,
    bumped: bool,
    showed: Option<i32>,
) {
    let Some(i) = items.iter().position(|l| l.id == id) else {
        return;
    };
    if bumped && !items[i].bumped {
        let (made, rest) = madar_sync::kitchen::press_made(items[i].qty, showed);
        let next = more_ids(id).find(|m| !items.iter().any(|l| l.id == *m && l.bumped));
        if rest == 0 {
            items[i].qty = made;
        } else if let Some(more) = next {
            items[i].qty = made;
            match items.iter_mut().find(|l| l.id == more) {
                Some(l) => l.qty += rest,
                None => {
                    let mut l = items[i].clone();
                    (l.id, l.qty) = (more, rest);
                    items.insert(i + 1, l);
                }
            }
        }
    }
    items[i].bumped = bumped;
}

/// Say on a card, in the line's note (the form every screen reads), which lines
/// changed after they were sent: more of a dish that was made, or a new amount.
pub(crate) fn say_changes(t: &mut KdsTicketView, was: &BTreeMap<String, i32>, locale: &str) {
    let more: std::collections::HashSet<String> =
        t.items.iter().filter_map(|l| more_id(&l.id)).collect();
    for l in t.items.iter_mut().filter(|l| !l.bumped) {
        let said = if more.contains(&l.id) {
            crate::i18n::tr(locale, "kitchen.line_more").replace("{n}", &l.qty.to_string())
        } else if let Some(q) = was.get(&l.id).filter(|q| **q != l.qty) {
            crate::i18n::tr(locale, "kitchen.line_changed").replace("{n}", &q.to_string())
        } else {
            continue;
        };
        l.notes = Some(match l.notes.take() {
            Some(note) => format!("{said} · {note}"),
            None => said,
        });
    }
}

/// Mark a line bumped/un-bumped across a set of (LAN-overlay) tickets — so a bump
/// relayed over the LAN greys the line on a peer's board too, not just the bumper's.
/// Only on a line that `still` holds the dish that was tapped.
pub(crate) fn apply_lan_bump(
    tickets: &mut [KdsTicketView],
    item_id: &str,
    bumped: bool,
    showed: Option<i32>,
    still: impl Fn(&KdsLineView) -> bool,
) {
    for t in tickets.iter_mut() {
        if t.items.iter().any(|l| l.id == item_id && still(l)) {
            press_line(&mut t.items, item_id, bumped, showed);
        }
        if t.status != "voided" {
            t.status = if !t.items.is_empty() && t.items.iter().all(|l| l.bumped) {
                "ready".into()
            } else {
                "firing".into()
            };
        }
    }
}

/// Overlay still-pending (un-synced) bumps onto a freshly-built feed so the board
/// reflects the cook's latest tap instantly — even offline, before the bump drains.
/// `bumps` is `(line_id, bumped)` in FIFO (enqueue) order, so a later tap on the
/// same line wins. A ticket whose lines are now all bumped is shown `ready` (unless
/// voided), keeping the optimistic state consistent with `sort_feed`'s grouping.
/// Pure + unit-tested.
pub(crate) fn overlay_pending_bumps(tickets: &mut [KdsTicketView], bumps: &[(String, bool)]) {
    if bumps.is_empty() {
        return;
    }
    for t in tickets.iter_mut() {
        let mut touched = false;
        for line in t.items.iter_mut() {
            // Last matching intent wins (FIFO order → fold left).
            for (id, bumped) in bumps.iter() {
                if *id == line.id {
                    line.bumped = *bumped;
                    touched = true;
                }
            }
        }
        // Re-derive display readiness from the overlaid lines (never resurrect a
        // voided ticket; never mark an empty ticket ready).
        if touched && t.status != "voided" {
            t.status = if !t.items.is_empty() && t.items.iter().all(|l| l.bumped) {
                "ready".to_string()
            } else {
                "firing".to_string()
            };
        }
    }
}

/// Order the feed for the board: OLDEST first (rush-to-top — the longest-waiting
/// ticket leads), still-firing ahead of already-ready at the same instant. Pure +
/// unit-tested; the host renders the result verbatim.
pub(crate) fn sort_feed(tickets: &mut [KdsTicketView]) {
    tickets.sort_by(|a, b| {
        // Ready tickets sink below still-firing ones; within a group, oldest first.
        let rank = |s: &str| if s == "ready" { 1 } else { 0 };
        rank(&a.status)
            .cmp(&rank(&b.status))
            .then(a.created_at.cmp(&b.created_at))
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The server's slim `KitchenLine` carries `combo` (contract §3.2, C12):
    /// the board tags the dish with it; an older line, or `null`, has none.
    #[test]
    fn a_kitchen_line_names_its_combo() {
        let line = serde_json::json!({ "name": "Latte", "qty": 2,
            "combo": { "line_id": "h1", "name": "Lunch deal", "name_translations": {} } });
        assert_eq!(
            combo_tag(Some(&line)),
            Some(KdsComboTag {
                line_id: "h1".into(),
                name: "Lunch deal".into()
            })
        );
        assert_eq!(
            combo_tag(Some(&serde_json::json!({ "name": "Tea", "combo": null }))),
            None
        );
        assert_eq!(combo_tag(Some(&serde_json::json!({ "name": "Tea" }))), None);
        assert_eq!(combo_tag(None), None);
    }

    fn tk(id: &str, status: &str, created_at: &str) -> KdsTicketView {
        KdsTicketView {
            id: id.into(),
            kitchen_ref: None,
            table_label: None,
            round_number: 1,
            source_type: "open_ticket".into(),
            status: status.into(),
            created_at: created_at.into(),
            items: vec![],
        }
    }

    #[test]
    fn sort_puts_oldest_firing_first_ready_last() {
        let mut v = vec![
            tk("new", "firing", "2026-06-25T10:05:00Z"),
            tk("ready_old", "ready", "2026-06-25T10:00:00Z"),
            tk("old", "firing", "2026-06-25T10:01:00Z"),
        ];
        sort_feed(&mut v);
        let order: Vec<&str> = v.iter().map(|t| t.id.as_str()).collect();
        // firing oldest → firing newer → ready (even though ready is chronologically oldest).
        assert_eq!(order, ["old", "new", "ready_old"]);
    }

    fn line(id: &str, bumped: bool) -> KdsLineView {
        KdsLineView {
            id: id.into(),
            name: "Item".into(),
            qty: 1,
            size_label: None,
            modifiers: vec![],
            notes: None,
            station_id: None,
            station_name: None,
            bumped,
            combo: None,
        }
    }

    #[test]
    fn overlay_applies_latest_pending_bump_and_rederives_ready() {
        let mut t = tk("t1", "firing", "2026-06-25T10:00:00Z");
        t.items = vec![line("a", false), line("b", false)];
        let mut feed = vec![t];

        // Bump both lines → ticket should flip to ready.
        overlay_pending_bumps(&mut feed, &[("a".into(), true), ("b".into(), true)]);
        assert!(feed[0].items.iter().all(|l| l.bumped));
        assert_eq!(feed[0].status, "ready", "all lines bumped → ready");

        // A later un-bump of one line wins over the earlier bump → back to firing.
        overlay_pending_bumps(&mut feed, &[("a".into(), true), ("a".into(), false)]);
        assert!(!feed[0].items.iter().find(|l| l.id == "a").unwrap().bumped);
        assert_eq!(feed[0].status, "firing", "a re-opened → not ready");
    }

    #[test]
    fn kitchen_id_derivation_matches_backend() {
        // CROSS-REPO CONTRACT: these MUST equal the backend's pinned values
        // (`kitchen::id_tests::kitchen_id_derivation_is_pinned`). Same namespace + v5.
        let nil = "00000000-0000-0000-0000-000000000000";
        let kt = derive_kitchen_ticket_id(nil).unwrap();
        assert_eq!(kt, "e9b2a598-f8ea-5510-8382-927f5e218fff");
        assert_eq!(
            derive_kitchen_item_id(&kt, 0),
            "0b40ac60-7d15-5bef-858f-849b09850f69"
        );
        assert_eq!(
            derive_kitchen_item_id(&kt, 1),
            "50cef3f1-fced-57d3-bb6c-daa1c917a8b6"
        );
    }

    #[test]
    fn lan_overlay_adds_unsynced_and_dedups_synced() {
        let mut feed = vec![tk("server-1", "firing", "2026-06-25T10:00:00Z")];
        let lan = vec![
            tk("server-1", "firing", "2026-06-25T10:00:00Z"), // already in feed → dropped
            tk("lan-2", "firing", "2026-06-25T10:01:00Z"),    // not synced → added
            tk("lan-void", "voided", "2026-06-25T10:02:00Z"), // voided → never shown
        ];
        overlay_lan_tickets(&mut feed, lan);
        let ids: Vec<&str> = feed.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, ["server-1", "lan-2"]);
    }

    #[test]
    fn overlay_never_resurrects_a_voided_ticket() {
        let mut t = tk("t1", "voided", "2026-06-25T10:00:00Z");
        t.items = vec![line("a", false)];
        let mut feed = vec![t];
        overlay_pending_bumps(&mut feed, &[("a".into(), true)]);
        assert_eq!(feed[0].status, "voided", "voided stays voided");
    }

    #[test]
    fn line_view_reads_slim_kitchen_json() {
        let it = models::KitchenTicketItemView {
            bumped: false,
            id: uuid::Uuid::new_v4(),
            line: Some(serde_json::json!({
                "name": "Steak", "size_label": null, "qty": 2,
                "modifiers": ["Medium rare"], "notes": "no salt"
            })),
            open_ticket_item_id: None,
            qty: 2,
            station_id: None,
            station_name: Some(Some("Grill".into())),
        };
        let lv = line_view(&it);
        assert_eq!(lv.name, "Steak");
        assert_eq!(lv.qty, 2);
        assert_eq!(lv.modifiers, vec!["Medium rare"]);
        assert_eq!(lv.notes.as_deref(), Some("no salt"));
        assert_eq!(lv.station_name.as_deref(), Some("Grill"));
        assert!(!lv.bumped);
    }

    #[test]
    fn only_till_modes_let_the_counter_bump() {
        assert!(till_shows_kitchen(Some("till")));
        assert!(till_shows_kitchen(Some("both")));
        assert!(
            !till_shows_kitchen(Some("kds")),
            "the kitchen owns the board"
        );
        assert!(!till_shows_kitchen(Some("off")));
        assert!(!till_shows_kitchen(None), "never asked → do not guess");
    }

    #[test]
    fn off_is_the_only_mode_with_no_kitchen() {
        assert!(!kitchen_is_routed(Some("off")));
        for m in ["kds", "till", "both"] {
            assert!(kitchen_is_routed(Some(m)));
        }
        assert!(
            kitchen_is_routed(None),
            "unknown is not off — a shop that routes must not lose its readiness"
        );
    }

    // ── chit printer routing ────────────────────────────────────────────────

    const ITEM: &str = "11111111-1111-1111-1111-111111111111";
    const CAT: &str = "22222222-2222-2222-2222-222222222222";
    const GRILL: &str = "33333333-3333-3333-3333-333333333333";
    const BAR: &str = "44444444-4444-4444-4444-444444444444";

    fn st(id: &str, name: &str, default: bool, ip: Option<&str>) -> KdsStationView {
        KdsStationView {
            id: id.into(),
            name: name.into(),
            is_default: default,
            is_active: true,
            printer_brand: Some("star".into()),
            printer_ip: ip.map(Into::into),
            printer_port: None,
        }
    }

    fn uid(s: &str) -> uuid::Uuid {
        uuid::Uuid::parse_str(s).unwrap()
    }

    fn no_routes() -> models::StationRoutes {
        models::StationRoutes {
            categories: vec![],
            items: vec![],
        }
    }

    #[test]
    fn a_chit_goes_to_its_stations_printer() {
        let routes = models::StationRoutes {
            categories: vec![],
            items: vec![models::ItemRoute::new(uid(ITEM), uid(GRILL))],
        };
        let stations = [
            st(BAR, "Bar", true, Some("10.0.0.9")),
            st(GRILL, "Grill", false, Some("10.0.0.5")),
        ];
        let t = resolve_chit_printer(ITEM, Some(CAT), &routes, &stations);
        assert!(!t.is_till());
        assert_eq!(t.station_name.as_deref(), Some("Grill"));
        assert_eq!(t.host.as_deref(), Some("10.0.0.5"));
        assert_eq!(t.port, Some(DEFAULT_PRINTER_PORT));
        assert_eq!(t.brand.as_deref(), Some("star"));

        // A category route answers for an item with no route of its own.
        let routes = models::StationRoutes {
            categories: vec![models::CategoryRoute::new(uid(CAT), uid(BAR))],
            items: vec![],
        };
        let t = resolve_chit_printer(ITEM, Some(CAT), &routes, &stations);
        assert_eq!(t.station_name.as_deref(), Some("Bar"));
    }

    #[test]
    fn no_station_printer_falls_back_to_the_till() {
        // No stations at all.
        assert_eq!(
            resolve_chit_printer(ITEM, None, &no_routes(), &[]),
            ChitPrinterTarget::till()
        );
        // Routed to a station that has no printer.
        let routes = models::StationRoutes {
            categories: vec![],
            items: vec![models::ItemRoute::new(uid(ITEM), uid(GRILL))],
        };
        let stations = [st(GRILL, "Grill", false, None)];
        assert!(resolve_chit_printer(ITEM, None, &routes, &stations).is_till());
        // Routed to an inactive station.
        let mut off = st(GRILL, "Grill", false, Some("10.0.0.5"));
        off.is_active = false;
        assert!(resolve_chit_printer(ITEM, None, &routes, &[off]).is_till());
        // Unrouted, and no default station.
        let stations = [st(GRILL, "Grill", false, Some("10.0.0.5"))];
        assert!(resolve_chit_printer(ITEM, Some(CAT), &no_routes(), &stations).is_till());
        // Unrouted items follow the default station, like a fired round.
        let stations = [st(BAR, "Bar", true, Some("10.0.0.9"))];
        assert_eq!(
            resolve_chit_printer(ITEM, None, &no_routes(), &stations)
                .host
                .as_deref(),
            Some("10.0.0.9")
        );
    }

    // ── Sweep 2026-12 (T6, APPS-W2-5): a LAN projection routes as the server ──

    fn routing(
        mode: &str,
        stations: Vec<KdsStationView>,
        routes: models::StationRoutes,
    ) -> ProjectionRouting {
        ProjectionRouting {
            mode: Some(mode.into()),
            stations,
            routes: Some(routes),
            categories: [(ITEM.to_string(), CAT.to_string())].into_iter().collect(),
        }
    }

    /// The server's `resolve_stations`: the item's route, then its category's,
    /// then the default station, each only while that station is active.
    #[test]
    fn a_projection_line_takes_the_station_the_server_would_freeze() {
        let mut inactive_grill = st(GRILL, "Grill", false, None);
        inactive_grill.is_active = false;
        let both = models::StationRoutes {
            categories: vec![models::CategoryRoute::new(uid(CAT), uid(BAR))],
            items: vec![models::ItemRoute::new(uid(ITEM), uid(GRILL))],
        };
        let r = routing(
            "kds",
            vec![st(GRILL, "Grill", false, None), st(BAR, "Bar", false, None)],
            both.clone(),
        );
        assert_eq!(
            r.station_for(ITEM).map(|s| s.id.as_str()),
            Some(GRILL),
            "the item's own route"
        );
        let r = routing(
            "kds",
            vec![inactive_grill.clone(), st(BAR, "Bar", false, None)],
            both.clone(),
        );
        assert_eq!(
            r.station_for(ITEM).map(|s| s.id.as_str()),
            Some(BAR),
            "an inactive station falls to the category's"
        );
        let r = routing("kds", vec![st(BAR, "Bar", false, None)], both);
        assert_eq!(
            r.station_for(ITEM).map(|s| s.id.as_str()),
            Some(BAR),
            "a deleted (unlisted) station too"
        );
        let r = routing("kds", vec![st(BAR, "Bar", true, None)], no_routes());
        assert_eq!(
            r.station_for(ITEM).map(|s| s.id.as_str()),
            Some(BAR),
            "else the default station"
        );
        let mut off_default = st(BAR, "Bar", true, None);
        off_default.is_active = false;
        let r = routing("kds", vec![off_default], no_routes());
        assert!(r.station_for(ITEM).is_none(), "an inactive default is none");
        assert!(ProjectionRouting::default().station_for(ITEM).is_none());
    }

    fn envelope(items: &[&str]) -> serde_json::Value {
        serde_json::json!({ "op": "fire_open_ticket", "request": {
            "round_idempotency_key": "55555555-5555-5555-5555-555555555555",
            "items": items.iter().map(|m| serde_json::json!({ "menu_item_id": m, "quantity": 1 })).collect::<Vec<_>>() } })
    }

    /// `kds` drops a line no station takes (the server's `emit_kitchen_ticket`)
    /// AFTER the ids are numbered, so the lines kept keep the server's ids;
    /// `off` projects nothing; `till` keeps every line.
    #[test]
    fn the_routing_mode_decides_which_lines_a_projection_keeps() {
        const WATER: &str = "66666666-6666-6666-6666-666666666666";
        let routes = models::StationRoutes {
            categories: vec![],
            items: vec![models::ItemRoute::new(uid(ITEM), uid(GRILL))],
        };
        let names = std::collections::HashMap::new();
        let env = envelope(&[WATER, ITEM]);
        let all =
            projection_from_envelope(&env, &names, "now", &ProjectionRouting::default()).unwrap();
        let kds = projection_from_envelope(
            &env,
            &names,
            "now",
            &routing("kds", vec![st(GRILL, "Grill", false, None)], routes.clone()),
        )
        .unwrap();
        assert_eq!(kds.items.len(), 1, "the water routes nowhere");
        assert_eq!(
            kds.items[0].id, all.items[1].id,
            "the burger keeps its server id"
        );
        assert_eq!(kds.items[0].station_id.as_deref(), Some(GRILL));
        assert_eq!(kds.items[0].station_name.as_deref(), Some("Grill"));
        let till = projection_from_envelope(
            &env,
            &names,
            "now",
            &routing(
                "till",
                vec![st(GRILL, "Grill", false, None)],
                routes.clone(),
            ),
        )
        .unwrap();
        assert_eq!(till.items.len(), 2);
        assert!(projection_from_envelope(
            &env,
            &names,
            "now",
            &routing("off", vec![], routes.clone())
        )
        .is_none());
        let only_water = envelope(&[WATER]);
        assert!(
            projection_from_envelope(
                &only_water,
                &names,
                "now",
                &routing("kds", vec![st(GRILL, "Grill", false, None)], routes)
            )
            .is_none(),
            "nothing left: no projection, as the server emits no ticket"
        );
    }

    #[test]
    fn the_effective_rule_follows_the_branch_unless_the_till_overrides() {
        use KitchenChitOverride::*;
        assert!(auto_chits_on(Some("auto_after_receipt"), Follow));
        assert!(!auto_chits_on(Some("on_tap"), Follow));
        assert!(
            !auto_chits_on(None, Follow),
            "a row without the key is today's tap"
        );
        assert!(!auto_chits_on(Some("something_new"), Follow));
        for rule in [Some("on_tap"), Some("auto_after_receipt"), None] {
            assert!(auto_chits_on(rule, Always));
            assert!(!auto_chits_on(rule, Never));
        }
        assert_eq!(KitchenChitOverride::parse("always"), Some(Always));
        assert_eq!(KitchenChitOverride::parse("Always"), None);
        assert_eq!(KitchenChitOverride::default(), Follow);
        for o in [Follow, Always, Never] {
            assert_eq!(KitchenChitOverride::parse(o.as_str()), Some(o));
        }
    }

    #[test]
    fn kitchen_bound_matrix() {
        let grill_routes = models::StationRoutes {
            categories: vec![],
            items: vec![models::ItemRoute::new(uid(ITEM), uid(GRILL))],
        };
        let stations = [st(GRILL, "Grill", false, Some("10.0.0.5"))];
        let bound = |mode, routes: &models::StationRoutes, stations: &[KdsStationView], item| {
            kitchen_bound_target(mode, Some(routes), stations, item, None)
        };
        // No kitchen, screens, or never asked: no chit at all.
        for mode in [Some("off"), Some("kds"), Some("weird"), None] {
            assert_eq!(
                bound(mode, &grill_routes, &stations, ITEM),
                None,
                "{mode:?}"
            );
        }
        // till / both, a routed item: its station's printer.
        for mode in [Some("till"), Some("both")] {
            let t = bound(mode, &grill_routes, &stations, ITEM).unwrap();
            assert_eq!(t.station_name.as_deref(), Some("Grill"));
            assert_eq!(t.host.as_deref(), Some("10.0.0.5"));
            // An unrouted item (water) with an active station and no default: none.
            assert_eq!(bound(mode, &grill_routes, &stations, CAT), None);
        }
        // A category route counts.
        let by_cat = models::StationRoutes {
            categories: vec![models::CategoryRoute::new(uid(CAT), uid(GRILL))],
            items: vec![],
        };
        assert!(
            kitchen_bound_target(Some("till"), Some(&by_cat), &stations, ITEM, Some(CAT)).is_some()
        );
        assert!(kitchen_bound_target(Some("till"), Some(&by_cat), &stations, ITEM, None).is_none());
        // The default station takes the unrouted.
        let with_default = [st(BAR, "Bar", true, Some("10.0.0.9"))];
        let t = bound(Some("both"), &no_routes(), &with_default, ITEM).unwrap();
        assert_eq!(t.station_name.as_deref(), Some("Bar"));
        // A routed station without a printer still takes the dish: the chit goes to the till.
        let no_printer = [st(GRILL, "Grill", false, None)];
        let t = bound(Some("till"), &grill_routes, &no_printer, ITEM).unwrap();
        assert!(t.is_till());
        // No active station at all: every line, on the till printer.
        let mut off = st(GRILL, "Grill", false, Some("10.0.0.5"));
        off.is_active = false;
        for set in [&[][..], &[off][..]] {
            let t = bound(Some("till"), &grill_routes, set, ITEM).unwrap();
            assert!(t.is_till());
            assert!(bound(Some("till"), &no_routes(), set, CAT).is_some());
        }
        // Routes UNKNOWN (an older backend): active stations, no default, every
        // line is bound; with no routes the chit goes to the till printer.
        for item in [ITEM, CAT] {
            let t = kitchen_bound_target(Some("till"), None, &stations, item, None).unwrap();
            assert!(t.is_till());
        }
        let t = kitchen_bound_target(Some("both"), None, &with_default, ITEM, None).unwrap();
        assert_eq!(
            t.station_name.as_deref(),
            Some("Bar"),
            "the default station, as the Kitchen button"
        );
        assert_eq!(
            kitchen_bound_target(Some("kds"), None, &stations, ITEM, None),
            None
        );
        // A route to an INACTIVE station does not count: the item falls through
        // to the default station, or gets none without one.
        let mut grill_off = st(GRILL, "Grill", false, Some("10.0.0.5"));
        grill_off.is_active = false;
        let bar = st(BAR, "Bar", false, Some("10.0.0.9"));
        assert_eq!(
            bound(
                Some("till"),
                &grill_routes,
                &[grill_off.clone(), bar.clone()],
                ITEM
            ),
            None
        );
        let bar_default = st(BAR, "Bar", true, Some("10.0.0.9"));
        assert!(bound(Some("till"), &grill_routes, &[grill_off, bar_default], ITEM).is_some());
    }
}
