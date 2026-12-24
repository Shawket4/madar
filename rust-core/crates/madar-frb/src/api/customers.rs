//! Manual customers on the till (phase 6). Pure delegation to madar-core;
//! owns the `CustomerView` mirror.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

pub use madar_core::customer_profile::{
    CustomerPageView, CustomerProfileView, CustomerRowView, ProfileInsightView, ProfileLineView,
    ProfilePickView,
};
pub use madar_core::customers::{
    BalanceCardView, CustomerAddressView, CustomerBalanceView, CustomerView,
};

use crate::api::cart::AddonSelection;

/// A customer as the till shows it.
#[frb(mirror(CustomerView))]
pub struct _CustomerView {
    pub id: String,
    pub name: String,
    /// `None` without `customers.view`, or when there is no phone.
    pub phone: Option<String>,
    /// Masked for someone who may not see the phone, e.g. `•••• 4567`.
    pub phone_hint: Option<String>,
    /// The id their loyalty lives under, when they are a member (`id` itself
    /// under the shared key). `Some` means "offer their loyalty".
    pub loyalty_customer_id: Option<String>,
    /// Added on this till and not yet confirmed by the server.
    pub pending: bool,
    /// A loyalty member.
    pub is_member: bool,
    /// The balance the feed last carried, in words ("120 points"). A hint for
    /// the picker; spending goes through a live lookup.
    pub balance_label: Option<String>,
    /// Where the customer first came from (`pos`, `online`, `loyalty`, …).
    pub source: Option<String>,
}

/// A member's loyalty balance as the profile shows it, in the programme's
/// own terms, from the till's own rows.
#[frb(mirror(CustomerBalanceView))]
pub struct _CustomerBalanceView {
    /// `points` | `visits`.
    pub mode: String,
    /// The programme's own card first, then the stamp tracks 2-4.
    pub cards: Vec<BalanceCardView>,
    /// "As of …" when the till has not heard the server for a while.
    pub as_of_label: Option<String>,
}

/// One card of a member's balance.
#[frb(mirror(BalanceCardView))]
pub struct _BalanceCardView {
    /// "Points", "Stamps", or a stamp track's own name.
    pub title: String,
    pub balance: i64,
    /// What a reward takes on this card; 0 when unknown.
    pub goal: i64,
    /// "120 points", "6 stamps".
    pub value_label: String,
    /// Toward the next reward, `0..=goal`.
    pub progress: i64,
    /// "2 more to a reward", "A reward is ready"; empty without a goal.
    pub progress_label: String,
}

/// A saved address on the customer card.
#[frb(mirror(CustomerAddressView))]
pub struct _CustomerAddressView {
    pub id: String,
    /// "Home", "Work" — what the customer called it, when they did.
    pub label: Option<String>,
    /// The address on one line.
    pub line: String,
    /// What the driver was told, when anything.
    pub notes: Option<String>,
    /// How many orders went there; the list is most-used first.
    pub use_count: i32,
    /// The delivery zone it was in, when a branch's zone took it there.
    pub zone_id: Option<String>,
}

/// One row of the Customers table.
#[frb(mirror(CustomerRowView))]
pub struct _CustomerRowView {
    pub customer: CustomerView,
    /// Sales that were not voided (the server's count plus this till's newer ones).
    pub visits: i64,
    /// What they spent, minor units.
    pub spent_minor: i64,
    /// The day of their last visit (`YYYY-MM-DD`, shop-local), `None` before
    /// their first. A day, never a time.
    pub last_visit_at: Option<String>,
    /// "Today", "3 days ago", "Mar 12"; empty before a visit.
    pub last_visit_label: String,
    /// When they were added (RFC 3339), when the feed says.
    pub added_at: Option<String>,
    /// What they order most, by name.
    pub favorite: Option<String>,
    /// `new` | `regular` | `loyal` | `lapsed`, or empty.
    pub tier: String,
    /// The tier in the till's language.
    pub tier_label: String,
    /// The visits in words: the count, or "3+" / "…" while the server has
    /// not worked their history out yet.
    pub visits_label: String,
    /// The server has not worked their history out yet.
    pub history_pending: bool,
}

/// A page of the Customers table.
#[frb(mirror(CustomerPageView))]
pub struct _CustomerPageView {
    pub rows: Vec<CustomerRowView>,
    /// Customers matching the search in the whole list.
    pub total: u32,
    pub has_more: bool,
    /// The person may see what customers spend (`customers.view`).
    pub spend_visible: bool,
}

/// A line the teller can ring again (the usual, the last order, a favourite).
#[frb(mirror(ProfileLineView))]
pub struct _ProfileLineView {
    pub item_id: String,
    pub name: String,
    pub size_label: Option<String>,
    pub addons: Vec<AddonSelection>,
    /// The doses, in the amounts they were sold in.
    pub doses: Vec<crate::api::cart::DoseSelection>,
    pub optional_field_ids: Vec<String>,
    pub qty: i64,
    /// Size · add-ons · doses · options, in the cart line's words.
    pub words: String,
    /// The menu still sells the item.
    pub available: bool,
}

/// A favourite item or add-on, with how strong the habit is.
#[frb(mirror(ProfilePickView))]
pub struct _ProfilePickView {
    pub id: String,
    pub name: String,
    pub count: i64,
    pub share_pct: u32,
    /// `always` | `often` | `sometimes`.
    pub strength: String,
    pub strength_label: String,
    pub detail: String,
    pub line: Option<ProfileLineView>,
}

/// One thing worth knowing about a customer.
#[frb(mirror(ProfileInsightView))]
pub struct _ProfileInsightView {
    /// `due` | `cadence` | `daypart` | `mode` | `pay` | `new`.
    pub key: String,
    pub text: String,
    /// `warning` | `success` | `accent` | `info` | `neutral`.
    pub tone: String,
}

/// A customer's profile: who they are and what they usually have.
#[frb(mirror(CustomerProfileView))]
pub struct _CustomerProfileView {
    pub row: CustomerRowView,
    pub has_history: bool,
    pub avg_ticket_minor: i64,
    pub since_label: String,
    /// The server has not worked their history out yet; `history_note` says
    /// what is shown instead.
    pub history_pending: bool,
    pub history_note: String,
    /// The person may see what they spend (`customers.view`).
    pub spend_visible: bool,
    /// The Last visit figure ("Today, 09:41 AM" when this till rang it; a
    /// day word, or the date beyond a week).
    pub last_visit_value: String,
    /// The date and their rhythm ("Sat 12 Dec · usually every 6 days").
    pub last_visit_caption: String,
    /// Past their usual gap: coloured as due back.
    pub last_visit_due: bool,
    pub usual: Option<ProfileLineView>,
    pub usual_detail: String,
    /// The usual's share of their visits, 0–100.
    pub usual_share_pct: u32,
    pub last_order: Vec<ProfileLineView>,
    pub last_order_label: String,
    pub top_items: Vec<ProfilePickView>,
    pub top_addons: Vec<ProfilePickView>,
    pub insights: Vec<ProfileInsightView>,
    pub may_edit: bool,
    pub includes_local: bool,
}

impl MadarBridge {
    /// Choose the customer an OPEN bill is for (or take them off with `None`).
    /// Kept on the device, carried by the bill's settle, and by its fire while
    /// that is still queued. Needs `customers.attach`.
    #[frb(sync)]
    pub fn set_ticket_customer(
        &self,
        ticket_id: String,
        customer_id: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .set_ticket_customer(ticket_id, customer_id)
            .map_err(MadarError::from)
    }

    /// A customer's saved addresses, most used first. ONLINE, and only when a
    /// person opens the card; needs `customers.addresses.view`. Offline it
    /// fails with a worded error the card shows in place of the list.
    pub async fn customer_addresses(
        &self,
        customer_id: String,
    ) -> Result<Vec<CustomerAddressView>, MadarError> {
        self.inner
            .customer_addresses(customer_id)
            .await
            .map_err(MadarError::from)
    }

    /// Customers matching a name or phone digits, best first. Offline.
    #[frb(sync)]
    pub fn search_customers(&self, query: String) -> Result<Vec<CustomerView>, MadarError> {
        self.inner.search_customers(query).map_err(MadarError::from)
    }

    /// One customer from the till's list.
    #[frb(sync)]
    pub fn customer_by_id(&self, id: String) -> Result<Option<CustomerView>, MadarError> {
        self.inner.customer_by_id(id).map_err(MadarError::from)
    }

    /// A member's loyalty balance for their profile, from the till's own rows
    /// (offline too, marked "as of" when stale). `None` for a non-member or
    /// where the server sends no balance.
    #[frb(sync)]
    pub fn customer_balance(
        &self,
        customer_id: String,
    ) -> Result<Option<CustomerBalanceView>, MadarError> {
        self.inner
            .customer_balance(customer_id)
            .map_err(MadarError::from)
    }

    /// Add a customer; usable at once, synced through the queue.
    #[frb(sync)]
    pub fn create_customer(
        &self,
        name: String,
        phone: Option<String>,
    ) -> Result<CustomerView, MadarError> {
        self.inner
            .create_customer(name, phone)
            .map_err(MadarError::from)
    }

    /// The customer this till holds under a phone number, however typed:
    /// "New customer" offers them instead of adding a second one.
    #[frb(sync)]
    pub fn customer_with_phone(&self, phone: String) -> Result<Option<CustomerView>, MadarError> {
        self.inner
            .customer_with_phone(phone)
            .map_err(MadarError::from)
    }

    /// The customer a scanned loyalty member IS, from the till's list — so a
    /// scan attaches the person, not just a balance. `None` when the list does
    /// not hold them.
    #[frb(sync)]
    pub fn customer_for_member(
        &self,
        member_id: String,
    ) -> Result<Option<CustomerView>, MadarError> {
        self.inner
            .customer_for_member(member_id)
            .map_err(MadarError::from)
    }

    /// Attach a customer to a sale already rung (a settled bill by its ticket
    /// id, a finalized online order, a sale in the history), or take them off
    /// with `None`. Offline: queued behind the sale. True while still queued.
    #[frb(sync)]
    pub fn attach_customer(
        &self,
        order_id: String,
        customer_id: Option<String>,
    ) -> Result<bool, MadarError> {
        self.inner
            .attach_customer(order_id, customer_id)
            .map_err(MadarError::from)
    }

    /// The customer on a rung sale, by any of its ids. Offline.
    #[frb(sync)]
    pub fn order_customer(&self, order_id: String) -> Result<Option<CustomerView>, MadarError> {
        self.inner
            .order_customer(order_id)
            .map_err(MadarError::from)
    }
    /// A page of the Customers table: every customer this till holds, most
    /// recent first, narrowed by a name or phone search. Offline. Off the UI
    /// thread: it reads the whole list.
    pub fn customers_page(
        &self,
        query: String,
        offset: u32,
        limit: u32,
    ) -> Result<CustomerPageView, MadarError> {
        self.inner
            .customers_page(query, offset, limit)
            .map_err(MadarError::from)
    }

    /// A customer's profile: figures, their usual, favourites coloured by how
    /// strong the habit is, and what is worth knowing. Offline. `None` when
    /// this till does not hold them. Off the UI thread.
    pub fn customer_profile(
        &self,
        customer_id: String,
    ) -> Result<Option<CustomerProfileView>, MadarError> {
        self.inner
            .customer_profile(customer_id)
            .map_err(MadarError::from)
    }

    /// Edit a customer's name and/or phone (`None` leaves it; an empty phone
    /// takes it off). Needs `customers.edit`. Shows at once, queued for the
    /// server, told to LAN peers.
    #[frb(sync)]
    pub fn update_customer(
        &self,
        customer_id: String,
        name: Option<String>,
        phone: Option<String>,
    ) -> Result<CustomerView, MadarError> {
        self.inner
            .update_customer(customer_id, name, phone)
            .map_err(MadarError::from)
    }
}
