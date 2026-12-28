//! Kitchen Display System bindings — station picker, ticket feed, bump/unbump.
//! Pure delegation into `madar-core`; the KDS view mirrors live here.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

pub use madar_core::kds::{KdsComboTag, KdsLineView, KdsStationView, KdsTicketView};

/// A kitchen station (Grill, Bar…) for the KDS station picker + chit printing.
#[frb(mirror(KdsStationView))]
pub struct _KdsStationView {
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
#[frb(mirror(KdsTicketView))]
pub struct _KdsTicketView {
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

/// One kitchen line (NO prices — the kitchen copy is slim by design).
#[frb(mirror(KdsLineView))]
pub struct _KdsLineView {
    pub id: String,
    pub name: String,
    pub qty: i32,
    pub size_label: Option<String>,
    pub modifiers: Vec<String>,
    pub notes: Option<String>,
    pub station_id: Option<String>,
    pub station_name: Option<String>,
    pub bumped: bool,
    /// The combo this line is one item of (C12).
    pub combo: Option<KdsComboTag>,
}

/// A kitchen line's combo: every item of one combo shares `line_id`.
#[frb(mirror(KdsComboTag))]
pub struct _KdsComboTag {
    pub line_id: String,
    pub name: String,
}

impl MadarBridge {
    /// The branch's kitchen stations (the KDS device-setup / chit-routing picker).
    pub async fn kds_list_stations(&self) -> Result<Vec<KdsStationView>, MadarError> {
        self.inner
            .kds_list_stations()
            .await
            .map_err(MadarError::from)
    }

    /// The KDS feed: outstanding kitchen tickets for the branch (optionally
    /// filtered to a `station_id`), oldest-first, ready tickets last.
    pub async fn kds_list(
        &self,
        station_id: Option<String>,
    ) -> Result<Vec<KdsTicketView>, MadarError> {
        self.inner
            .kds_list(station_id)
            .await
            .map_err(MadarError::from)
    }

    /// The short number a person reads for a kitchen ticket (`36B-12`,
    /// `T-10`), as its receipt and the kitchen app show it; `None` when it has
    /// no reference yet.
    #[frb(sync)]
    pub fn kds_display_ref(
        &self,
        kitchen_ref: Option<String>,
        source_type: String,
    ) -> Option<String> {
        madar_core::kds::display_ref(kitchen_ref.as_deref(), &source_type)
    }

    /// The counter cart's "Send to kitchen": puts it on the kitchen screens
    /// now, and on the server, when the branch has a screen. `false` when
    /// nothing went.
    pub async fn kitchen_send_cart(&self, table_id: Option<String>) -> Result<bool, MadarError> {
        self.inner
            .kitchen_send_cart(table_id)
            .await
            .map_err(MadarError::from)
    }

    /// Bump a kitchen line (mark it done at its station). Outbox-first.
    pub async fn kds_bump(&self, item_id: String) -> Result<(), MadarError> {
        self.inner.kds_bump(item_id).await.map_err(MadarError::from)
    }

    /// Un-bump a kitchen line (undo a mistaken bump). Same outbox-first path.
    pub async fn kds_unbump(&self, item_id: String) -> Result<(), MadarError> {
        self.inner
            .kds_unbump(item_id)
            .await
            .map_err(MadarError::from)
    }

    /// Where the branch expects a fired round to be seen: `kds`, `till`,
    /// `both`, or `off`. `null` means this device has never reached the
    /// server — hide kitchen work rather than guess a mode.
    pub async fn kitchen_routing_mode(&self) -> Result<Option<String>, MadarError> {
        self.inner
            .kitchen_routing_mode()
            .await
            .map_err(MadarError::from)
    }

    /// Set the branch's routing mode; `null` clears the override back to auto.
    /// Returns the effective mode the server resolved. Online-only.
    pub async fn set_kitchen_routing_mode(
        &self,
        mode: Option<String>,
    ) -> Result<String, MadarError> {
        self.inner
            .set_kitchen_routing_mode(mode)
            .await
            .map_err(MadarError::from)
    }
}
