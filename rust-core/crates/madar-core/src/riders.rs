//! Tayar on the till: an order taken by phone, and who carries it.
//!
//! Everything here needs the server (a phone order's price and number, a
//! rider's answer), so it is called live, never queued. An order taken by
//! phone joins the delivery queue like an online one; a ride is read beside
//! it, by order id.

use crate::{cart, checkout, delivery, ledger_ops, net, CoreError, MadarCore};
use madar_api::apis::{delivery_api as d, riders_api as r};
use madar_api::models;

/// A delivery zone the teller can pick for a phone order.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PhoneZoneView {
    pub id: String,
    pub name: String,
    pub fee_minor: i64,
}

/// What a phone order will cost, priced by the server.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PhoneQuoteView {
    pub subtotal_minor: i64,
    pub discount_minor: i64,
    pub tax_minor: i64,
    pub tax_inclusive: bool,
    pub delivery_fee_minor: i64,
    pub total_minor: i64,
}

/// What the teller typed for a phone order.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PhoneOrderDraft {
    pub zone_id: String,
    pub customer_name: String,
    pub customer_phone: String,
    pub address: String,
    pub landmark: Option<String>,
    pub notes: Option<String>,
    /// "cash" | "card".
    pub payment_hint: String,
    /// The total read out to the customer; another one now is refused.
    pub quoted_total_minor: Option<i64>,
    /// One per order form: sending it again never makes a second order.
    pub key: String,
}

/// A rider who delivers for this branch.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RiderView {
    pub id: String,
    pub name: String,
    pub phone: String,
    pub online: bool,
    /// Orders of this business in their hands now.
    pub carrying: i64,
}

/// An order's latest rider, and how far they took it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RideView {
    pub order_id: String,
    pub rider_id: String,
    pub rider_name: String,
    pub rider_phone: String,
    /// `madar_riders::step`'s words: offered | accepted | picked_up |
    /// delivered | returning | declined | expired | withdrawn | returned.
    pub status: String,
    /// They have it or were asked: no one else can be, until it is taken back.
    pub is_live: bool,
    /// The teller may take the order back (it is not with the customer).
    pub can_take_back: bool,
    pub fail_reason: Option<String>,
    /// When an unanswered offer lapses (RFC 3339).
    pub expires_at: String,
}

pub(crate) fn ride_view(a: &models::Assignment) -> RideView {
    let status = a.status.to_string();
    let is_live = matches!(
        status.as_str(),
        "offered" | "accepted" | "picked_up" | "delivered" | "returning"
    );
    RideView {
        order_id: a.delivery_order_id.to_string(),
        rider_id: a.rider_id.to_string(),
        rider_name: a.rider_name.clone(),
        rider_phone: a.rider_phone.clone(),
        can_take_back: is_live && status != "delivered",
        is_live,
        status,
        fail_reason: a.fail_reason.flatten().map(|f| f.to_string()),
        expires_at: a.expires_at.clone(),
    }
}

fn said(s: Option<String>) -> Option<Option<String>> {
    s.map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .map(Some)
}

fn uuid_of(field: &str, s: &str) -> Result<uuid::Uuid, CoreError> {
    uuid::Uuid::parse_str(s).map_err(|_| CoreError::Validation {
        field: field.into(),
        detail: format!("bad {field}"),
    })
}

/// The cart as the server prices it: what was picked, never a price.
fn cart_items(lines: &[cart::CartLineView]) -> Result<Vec<models::CartLineInput>, CoreError> {
    if lines.is_empty() {
        return Err(CoreError::Validation {
            field: "cart".into(),
            detail: "cart is empty".into(),
        });
    }
    lines
        .iter()
        .zip(checkout::lines_to_wire_items(lines)?)
        .map(|(line, item)| {
            let mut input = models::CartLineInput::new(
                uuid_of("menu_item_id", &line.item_id)?,
                item.quantity,
            );
            input.addons = item.addons;
            input.combo = item.combo;
            input.optional_field_ids = item.optional_field_ids;
            input.size_label = item.size_label;
            input.notes = said(line.notes.clone());
            Ok(input)
        })
        .collect()
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// A key for one phone order form (see [`PhoneOrderDraft::key`]).
    pub fn phone_order_key(&self) -> String {
        uuid::Uuid::new_v4().to_string()
    }

    /// The branch's delivery zones, nearest first.
    pub async fn phone_order_zones(&self) -> Result<Vec<PhoneZoneView>, CoreError> {
        let branch_id = self.session_branch_id()?;
        let locale = self.current_locale();
        let zones = ledger_ops::within(d::phone_order_zones(
            &self.api.config(),
            d::PhoneOrderZonesParams { branch_id },
        ))
        .await?;
        Ok(zones
            .into_iter()
            .map(|z| PhoneZoneView {
                id: z.id.to_string(),
                name: crate::menu::resolve(
                    &serde_json::json!(z.name_translations),
                    &z.name,
                    &locale,
                ),
                fee_minor: z.fee,
            })
            .collect())
    }

    /// Price this cart as a phone order to `zone_id`.
    pub async fn phone_order_quote(
        &self,
        table_id: Option<String>,
        zone_id: String,
    ) -> Result<PhoneQuoteView, CoreError> {
        let branch = uuid_of("branch_id", &self.session_branch_id()?)?;
        let items = cart_items(&cart::lines(&self.store, table_id.as_deref())?)?;
        let q = ledger_ops::within(d::quote_phone_order(
            &self.api.config(),
            d::QuotePhoneOrderParams {
                phone_order_quote_input: models::PhoneOrderQuoteInput::new(
                    branch,
                    items,
                    uuid_of("zone_id", &zone_id)?,
                ),
            },
        ))
        .await?;
        Ok(PhoneQuoteView {
            subtotal_minor: q.subtotal,
            discount_minor: q.discount_amount,
            tax_minor: q.tax_amount,
            tax_inclusive: q.tax_inclusive,
            delivery_fee_minor: q.delivery_fee,
            total_minor: q.total,
        })
    }

    /// Save this cart as a phone order. The cart is emptied only once the
    /// server has the order.
    pub async fn phone_order_create(
        &self,
        table_id: Option<String>,
        draft: PhoneOrderDraft,
    ) -> Result<delivery::DeliveryOrderView, CoreError> {
        let branch = uuid_of("branch_id", &self.session_branch_id()?)?;
        // A delivery order is never a staff drink: marked lines ring in full.
        self.drop_staff_marks_for_bill(table_id.clone());
        let items = cart_items(&cart::lines(&self.store, table_id.as_deref())?)?;
        let mut input = models::PhoneOrderInput::new(
            draft.address.trim().into(),
            branch,
            draft.customer_name.trim().into(),
            draft.customer_phone.trim().into(),
            items,
            draft.payment_hint,
            uuid_of("zone_id", &draft.zone_id)?,
        );
        input.landmark = said(draft.landmark);
        // The order's own note rides along with what the teller typed.
        let note = cart::note(&self.store, table_id.as_deref())?;
        let notes: Vec<String> = [said(draft.notes), said(note)]
            .into_iter()
            .flatten()
            .flatten()
            .collect();
        input.delivery_notes = said(Some(notes.join(" · ")));
        input.quoted_total = draft.quoted_total_minor.map(Some);
        let o = d::create_phone_order(
            &self.api.config(),
            d::CreatePhoneOrderParams {
                phone_order_input: input,
                idempotency_key: Some(draft.key),
            },
        )
        .await
        .map_err(net::map_api_error)?;
        self.fold_delivery_answer(&o);
        let _ = self.retire_draft_in(table_id.as_deref());
        cart::clear(&self.store, table_id.as_deref())?;
        Ok(delivery::order_view(
            &o,
            &self.current_locale(),
            self.cached_prep_minutes(),
        ))
    }

    /// The riders who deliver for this branch: online first.
    pub async fn available_riders(&self) -> Result<Vec<RiderView>, CoreError> {
        let branch_id = self.session_branch_id()?;
        let riders = ledger_ops::within(r::list_available_riders(
            &self.api.config(),
            r::ListAvailableRidersParams { branch_id },
        ))
        .await?;
        Ok(riders
            .into_iter()
            .map(|r| RiderView {
                id: r.id.to_string(),
                name: r.name,
                phone: r.phone,
                online: r.online,
                carrying: r.carrying,
            })
            .collect())
    }

    /// The latest ride of every order on the branch's line.
    pub async fn delivery_rides(&self) -> Result<Vec<RideView>, CoreError> {
        let branch_id = self.session_branch_id()?;
        let rides = ledger_ops::within(r::list_delivery_assignments(
            &self.api.config(),
            r::ListDeliveryAssignmentsParams { branch_id },
        ))
        .await?;
        Ok(rides.iter().map(ride_view).collect())
    }

    /// Offer an order to a rider; they have two minutes to answer.
    pub async fn rider_assign(
        &self,
        order_id: String,
        rider_id: String,
    ) -> Result<RideView, CoreError> {
        let a = r::assign_rider(
            &self.api.config(),
            r::AssignRiderParams {
                id: order_id,
                assign_input: models::AssignInput::new(uuid_of("rider_id", &rider_id)?),
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(ride_view(&a))
    }

    /// Take an order back from its rider.
    pub async fn rider_take_back(&self, order_id: String) -> Result<(), CoreError> {
        r::unassign_rider(
            &self.api.config(),
            r::UnassignRiderParams { id: order_id },
        )
        .await
        .map_err(net::map_api_error)
    }
}
