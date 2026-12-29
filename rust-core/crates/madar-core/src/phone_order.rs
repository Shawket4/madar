//! A caller's order: the counter's cart, delivered to a number and an address
//! typed at the till. The draft lives beside the cart and goes where it goes;
//! the server prices and saves the order.

use madar_api::models;
use madar_time::ext::*;
use reqwest::Method;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;

use crate::branch_reads::F_DELIVERY;
use crate::cart::{self, CartLineView};
use crate::checkout::{self, ReceiptView};
use crate::customers::phone_key;
use crate::delivery::DeliveryOrderView;
use crate::error::{CoreError, CoreResult};
use crate::receipt::{self, CartLineChit, PrinterBrand};
use crate::reservations::parse_uuid;
use crate::riders::Methods;
use crate::time_compat::api_instant;
use crate::{i18n, MadarCore};

/// What was typed for the caller. Kept as it changes.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct PhoneDraft {
    pub phone: String,
    pub name: String,
    pub address: String,
    /// A saved address, when one was picked.
    pub address_id: Option<String>,
    pub note: String,
    pub zone_id: Option<String>,
    pub fee_minor: Option<i64>,
    /// A method's wire name (`delivery_methods`).
    pub method: Option<String>,
    pub prepaid: bool,
}

/// One of the branch's delivery zones: a quick pick for the fee.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeliveryZoneView {
    pub id: String,
    pub name: String,
    pub fee_minor: i64,
}

/// What the server says the order comes to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PhoneQuoteView {
    pub subtotal_minor: i64,
    pub discount_minor: i64,
    pub tax_minor: i64,
    pub tax_inclusive: bool,
    pub delivery_fee_minor: i64,
    pub total_minor: i64,
    /// What differs from the cart on screen, in words.
    pub notices: Vec<String>,
}

/// The order as saved, and its paper.
#[derive(Clone, Debug)]
pub struct PhonePlacedView {
    pub order: DeliveryOrderView,
    /// The kitchen has it, or gets it now: a screen, these chits, or the cart
    /// was sent before. `false`: nothing prints by itself here, and the cook
    /// hears of the order when somebody prints [`Self::chits`].
    pub in_kitchen: bool,
    pub chits: Vec<CartLineChit>,
    pub slip: Option<ReceiptView>,
}

/// What went out under a cart's key: a second tap after a lost answer may be
/// about an order that is already saved.
#[derive(Clone, Debug, Serialize, Deserialize)]
struct Sent {
    key: Uuid,
    /// When it was first tried.
    at: String,
    /// The numbers it was tried with, as the server matches them.
    phones: Vec<String>,
}

const K_SENT: &str = "phone_order:sent";
/// How long the server remembers a key.
const KEYS_LIVE: madar_time::Duration = madar_time::Duration::hours(24);

/// The cart as it stood when Place order was tapped.
struct Ring {
    key: Uuid,
    /// The lines the kitchen has had no paper of.
    unsent: Vec<CartLineView>,
    /// The same once the chit still at the printer, by its id, has printed.
    unsent_after: Option<(String, Vec<CartLineView>)>,
    kitchen_notes: Vec<String>,
}

impl MadarCore {
    /// May this till take a phone order: the plan has online orders, the
    /// person may manage them, and the branch's switch is on. Local.
    pub fn phone_orders_on(&self) -> bool {
        self.has_plan_feature("online")
            && self.can(madar_authz::Cap::DeliveryOrdersManage.meta().key.into())
            && self
                .branch_field::<Value>(F_DELIVERY)
                .ok()
                .and_then(|s| s.value())
                .and_then(|d| d.get("phone_orders_enabled")?.as_bool())
                .unwrap_or(false)
    }

    /// The branch's delivery zones as the settings row lists them, cheapest
    /// first. Local.
    pub fn delivery_zones(&self) -> Vec<DeliveryZoneView> {
        let delivery = self
            .branch_field::<Value>(F_DELIVERY)
            .ok()
            .and_then(|s| s.value());
        zones_of(delivery.as_ref(), &self.current_locale())
    }

    /// The counter cart's caller, when it has one. Local.
    pub fn phone_draft(&self) -> Option<PhoneDraft> {
        cart::phone(&self.store, None).ok().flatten()
    }

    /// Keep what was typed (`None`: a counter sale again). A caller's cart
    /// carries no staff drink; the host says which ones went, as it does for a
    /// table's bill (`take_staff_drink_notices`). Local.
    pub fn set_phone_draft(&self, draft: Option<PhoneDraft>) -> Result<(), CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let was = cart::phone(&self.store, None)?;
        cart::set_phone(&self.store, None, draft.as_ref())?;
        // The order is called by its caller, so a parked one is found again. A
        // name the teller gave it stays; with no caller it is its customer's.
        let name_of = |d: &PhoneDraft| d.name.trim().to_string();
        let mut meta = cart::meta(&self.store, None)?;
        if meta.name.trim().is_empty()
            || was.as_ref().map(name_of).as_deref() == Some(meta.name.trim())
        {
            let customer = meta.customer_id.as_ref().and(meta.customer_name.clone());
            meta.name = draft
                .as_ref()
                .map_or_else(|| customer.unwrap_or_default(), name_of);
            cart::set_meta(&self.store, None, &meta)?;
        }
        if draft.is_some() {
            let gone = cart::strip_staff_marks(&self.store, None, cart::StaffMarkDrop::PhoneOrder)?;
            self.note_staff_drops(None, gone);
        }
        Ok(())
    }

    /// What is not typed yet, in words.
    fn missing(&self, key: &str) -> CoreError {
        CoreError::Validation {
            field: String::new(),
            detail: i18n::tr(&self.current_locale(), key),
        }
    }

    /// The caller, their fee, and the cart as the server prices it. A zone the
    /// branch no longer has is not sent: the fee on screen stands without it.
    fn phone_lines(&self) -> Result<(PhoneDraft, Vec<models::CartLineInput>), CoreError> {
        let mut draft = self.phone_draft().unwrap_or_default();
        draft.zone_id = draft
            .zone_id
            .filter(|id| self.delivery_zones().iter().any(|z| z.id == *id));
        let lines = cart::lines(&self.store, None)?;
        if lines.is_empty() {
            return Err(self.missing("phone_order.pick_items"));
        }
        if draft.fee_minor.is_none() && draft.zone_id.is_none() {
            return Err(self.missing("phone_order.need_fee"));
        }
        Ok((draft, wire_lines(&lines)?))
    }

    /// Price the cart as this caller's order. Saves nothing.
    pub async fn phone_order_quote(&self) -> Result<PhoneQuoteView, CoreError> {
        let (draft, items) = self.phone_lines()?;
        let branch = parse_uuid("branch_id", &self.session_branch_id()?)?;
        let mut input = models::PhoneOrderQuoteInput::new(branch, items);
        input.delivery_fee = draft.fee_minor.map(Some);
        input.zone_id = zone_of(&draft)?.map(Some);
        let answer = self
            .live_act(
                Method::POST,
                "/delivery-orders/quote",
                Some(&serde_json::to_value(&input)?),
                "phone_order.offline",
                None,
            )
            .await
            .map_err(|r| r.error)?;
        let quote: models::PhoneOrderQuote = serde_json::from_value(answer)?;
        let mut notices = Vec::new();
        let cart = self.cart_totals(None)?;
        let tr = |k: &str| i18n::tr(&self.current_locale(), k);
        if cart.discount_minor > 0 {
            notices.push(tr("phone_order.no_discount"));
        }
        if cart.subtotal_minor != quote.subtotal {
            notices.push(tr("phone_order.delivery_prices"));
        }
        Ok(PhoneQuoteView {
            subtotal_minor: quote.subtotal,
            discount_minor: quote.discount_amount,
            tax_minor: quote.tax_amount,
            tax_inclusive: quote.tax_inclusive,
            delivery_fee_minor: quote.delivery_fee,
            total_minor: quote.total,
            notices,
        })
    }

    /// Save the cart as this caller's order, at the total they were told.
    pub async fn place_phone_order(
        &self,
        quoted_total_minor: i64,
        width: u32,
        till_brand: PrinterBrand,
    ) -> Result<PhonePlacedView, CoreError> {
        let (ring, input) = self.ring_phone_order(quoted_total_minor)?;
        let again = self.note_sent(ring.key, &input.customer_phone)?;
        let sent = self
            .live_act(
                Method::POST,
                "/delivery-orders",
                Some(&serde_json::to_value(&input)?),
                "phone_order.offline",
                None,
            )
            .await;
        let answer = match sent {
            Ok(a) => a,
            Err(r)
                if matches!(
                    r.code.as_deref(),
                    Some("IDEMPOTENCY_KEY_REUSED" | "ALREADY_SAVED")
                ) =>
            {
                return Err(self.already_saved(&ring).await.unwrap_or(r.error));
            }
            Err(r) => return Err(r.error),
        };
        self.adopt_orders(std::slice::from_ref(&answer), again, false)
            .await;
        // It is saved: whatever is wrong with the paper or the cart from here
        // is not a reason to say otherwise.
        self.spend(&ring);
        let order =
            crate::feed_reads::delivery_model(&answer).ok_or_else(|| CoreError::Internal {
                detail: "the order in the answer could not be read".into(),
            })?;
        let by_itself = self.kitchen_hears_by_itself();
        // The chit may have printed while the server answered.
        let unsent = match &ring.unsent_after {
            Some((chit, left)) if cart::chit_printed(&self.store, chit) => left,
            _ => &ring.unsent,
        };
        Ok(PhonePlacedView {
            in_kitchen: by_itself || unsent.is_empty(),
            chits: self.cart_order_slips(
                &order,
                unsent,
                ring.kitchen_notes,
                width,
                till_brand,
                by_itself,
            ),
            slip: self.bag_slip(&order),
            order: self.delivery_view(&order),
        })
    }

    /// Everything the order needs, read off the cart in one go.
    fn ring_phone_order(
        &self,
        quoted_total_minor: i64,
    ) -> Result<(Ring, models::PhoneOrderInput), CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let (draft, items) = self.phone_lines()?;
        for (typed, needed) in [
            (&draft.phone, "phone_order.need_phone"),
            (&draft.name, "phone_order.need_name"),
            (&draft.address, "phone_order.need_address"),
        ] {
            if typed.trim().is_empty() {
                return Err(self.missing(needed));
            }
        }
        let order_note = cart::note(&self.store, None)?;
        // The cart's own key: if the kitchen already has this cart, its ticket
        // becomes this order's instead of a second one.
        let key = cart::kitchen_key_or_new(&self.store, None)?;
        let (loc, again) = (self.current_locale(), self.chit_again());
        let ring = Ring {
            key,
            unsent: self.unsent_to_kitchen(None)?,
            unsent_after: cart::unsent_after_chit(&self.store, None, &loc, &again)?
                .map(|(chit, left)| (chit, left.all())),
            kitchen_notes: receipt::top_notes(
                order_note.clone(),
                cart::kitchen_note(&self.store, None)?,
            ),
        };
        let methods = Methods::of(&self.store);
        let method = draft
            .method
            .clone()
            .unwrap_or_else(|| methods.cash().to_string());
        let mut input = models::PhoneOrderInput::new(
            parse_uuid("branch_id", &self.session_branch_id()?)?,
            key,
            draft.name.trim().to_string(),
            draft.phone.trim().to_string(),
            items,
            method.clone(),
        );
        input.address_line = Some(Some(draft.address.trim().to_string()));
        input.address_id = draft
            .address_id
            .as_deref()
            .map(|id| parse_uuid("address_id", id).map(Some))
            .transpose()?;
        input.delivery_fee = draft.fee_minor.map(Some);
        input.zone_id = zone_of(&draft)?.map(Some);
        // Two notes: the server keeps the rider's with the address for the next
        // call, and the order's own with this order alone.
        input.delivery_notes = checkout::note_text(Some(&draft.note)).map(Some);
        input.order_note = checkout::note_text(order_note.as_deref()).map(Some);
        // For the kitchen's screens, in the words a cart sent ahead has there.
        let (noted, note) = cart::noted_for_screen(&self.store, None, &self.current_locale())?;
        let whole = receipt::joined_notes(order_note.as_deref(), note.as_deref());
        let for_kitchen = crate::kds::kitchen_notes(&noted, whole.as_deref());
        input.kitchen_notes = (!for_kitchen.is_empty()).then_some(for_kitchen);
        input.prepaid_method = (draft.prepaid && !methods.is_cash(&method)).then_some(Some(method));
        input.quoted_total = Some(Some(quoted_total_minor));
        Ok((ring, input))
    }

    /// Remember what goes out under this key. True: something already did.
    fn note_sent(&self, key: Uuid, phone: &str) -> Result<bool, CoreError> {
        let now = self.corrected_now();
        let mut all = self.sent_lately();
        all.retain(|s| {
            madar_time::wire::parse_rfc3339(&s.at).is_some_and(|at| now - at < KEYS_LIVE)
        });
        let (mut sent, again) = match all.iter().position(|s| s.key == key) {
            Some(i) => (all.remove(i), true),
            None => (
                Sent {
                    key,
                    at: now.rfc3339(),
                    phones: Vec::new(),
                },
                false,
            ),
        };
        let phone = phone_key(phone).unwrap_or_else(|| phone.to_string());
        if !sent.phones.contains(&phone) {
            sent.phones.push(phone);
        }
        all.push(sent);
        self.store.kv_put(K_SENT, &serde_json::to_string(&all)?)?;
        Ok(again)
    }

    /// Several calls may be waiting for their answers, each in its own cart.
    fn sent_lately(&self) -> Vec<Sent> {
        self.store
            .kv_get(K_SENT)
            .ok()
            .flatten()
            .and_then(|j| serde_json::from_str(&j).ok())
            .unwrap_or_default()
    }

    /// Is this order's cart still the one on the counter?
    fn at_the_counter(&self, ring: &Ring) -> bool {
        cart::kitchen_key(&self.store, None).ok().flatten() == Some(ring.key)
    }

    /// The order is on the server: its cart is done with, on the counter or
    /// parked meanwhile. What is on the counter now may be another order.
    fn spend(&self, ring: &Ring) {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let _ = self.store.kv_atomic(|| {
            if !self.at_the_counter(ring) {
                let now = self.corrected_now().rfc3339();
                return crate::held::retire_cart(&self.store, ring.key, &now);
            }
            self.retire_draft_in(None)?;
            cart::clear(&self.store, None)
        });
    }

    /// This cart was saved before its last change, and the answer was lost.
    /// Name that order, and let the cart go on as a new one. `None` when it
    /// cannot be named: with no order to point to, a new key would quietly make
    /// a second one.
    async fn already_saved(&self, ring: &Ring) -> Option<CoreError> {
        self.pull_soon().await;
        let sent = self.sent_lately().into_iter().find(|s| s.key == ring.key)?;
        let first_tried = madar_time::wire::parse_rfc3339(&sent.at)?;
        let branch = self.session_branch_id().ok()?;
        let saved = crate::feed_reads::delivery_rows(&self.store, &branch)
            .into_iter()
            .filter(|o| o.taken_by.flatten().is_some())
            .filter(|o| phone_key(&o.customer_phone).is_some_and(|p| sent.phones.contains(&p)))
            .filter_map(|o| Some((api_instant(&o.created_at)?, o)))
            .filter(|(at, _)| *at >= first_tried - CLOCKS_APART)
            // They may have ordered again since.
            .min_by_key(|(at, _)| (*at - first_tried).abs())?
            .1;
        let number = self.delivery_view(&saved).number?;
        {
            let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
            if self.at_the_counter(ring) {
                cart::forget_kitchen_key(&self.store, None).ok()?;
            }
        }
        Some(CoreError::Server {
            status: 422,
            code: "IDEMPOTENCY_KEY_REUSED".into(),
            detail: i18n::tr(&self.current_locale(), "phone_order.saved_already")
                .replace("{number}", &number),
        })
    }
}

/// How far this till's clock may be from the server's when the two are
/// compared.
const CLOCKS_APART: madar_time::Duration = madar_time::Duration::minutes(5);

fn zone_of(draft: &PhoneDraft) -> CoreResult<Option<Uuid>> {
    draft
        .zone_id
        .as_deref()
        .map(|z| parse_uuid("zone_id", z))
        .transpose()
}

/// The cart's lines for the server to price: what was chosen, and the notes on
/// each line. The mapping is the counter sale's, less the prices.
fn wire_lines(lines: &[CartLineView]) -> CoreResult<Vec<models::CartLineInput>> {
    let sale = checkout::lines_to_wire_items(lines)?;
    lines
        .iter()
        .zip(sale)
        .map(|(l, item)| {
            let mut out =
                models::CartLineInput::new(parse_uuid("menu_item_id", &l.item_id)?, item.quantity);
            out.size_label = cart::real_size(l.size_label.clone()).map(Some);
            out.addons = item.addons;
            out.optional_field_ids = item.optional_field_ids;
            out.notes = checkout::note_text(l.notes.as_deref()).map(Some);
            out.combo = item.combo;
            Ok(out)
        })
        .collect()
}

fn zones_of(delivery: Option<&Value>, locale: &str) -> Vec<DeliveryZoneView> {
    let zones = delivery
        .and_then(|d| d.get("zones"))
        .and_then(Value::as_array);
    zones
        .into_iter()
        .flatten()
        .filter_map(|z| {
            Some(DeliveryZoneView {
                id: z.get("id")?.as_str()?.to_string(),
                name: crate::menu::resolve(
                    z.get("name_translations").unwrap_or(&Value::Null),
                    z.get("name")?.as_str()?,
                    locale,
                ),
                fee_minor: z.get("fee")?.as_i64()?,
            })
        })
        .collect()
}

#[cfg(test)]
#[path = "phone_order_tests.rs"]
mod acts;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zones_come_from_the_settings_row_in_the_tills_language() {
        let row = serde_json::json!({ "zones": [
            { "id": "z1", "name": "Maadi", "name_translations": { "ar": "المعادي" }, "fee": 2500 },
            { "id": "z2", "name": "Zamalek", "name_translations": null, "fee": 4000 },
        ]});
        let ar = zones_of(Some(&row), "ar");
        assert_eq!(
            ar.iter()
                .map(|z| (z.name.as_str(), z.fee_minor))
                .collect::<Vec<_>>(),
            [("المعادي", 2500), ("Zamalek", 4000)]
        );
        // A server that sends no zones, or a branch with no delivery at all.
        assert!(zones_of(Some(&serde_json::json!({})), "en").is_empty());
        assert!(zones_of(None, "en").is_empty());
    }
}
