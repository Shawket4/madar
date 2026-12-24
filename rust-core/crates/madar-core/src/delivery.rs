//! Delivery-order management for the teller — the staff side of the delivery
//! stack (the customer-facing guest/OTP create flow lives elsewhere). The teller
//! *receives* and *works* a branch's delivery queue: list, advance status
//! (received → confirmed → preparing → ready → out_for_delivery → delivered),
//! set prep time, cancel, and finalize (replay the frozen snapshot into a real
//! sale on the open shift). Mirrors Flutter's `delivery_order_repository.dart` /
//! `delivery_api.dart`.
//!
//! These are inherently ONLINE operations (you're working a live queue), so the
//! FFIs hit the network directly via the generated client rather than the
//! offline outbox. Projection here is pure + unit-testable.

use crate::time_compat::OwnOffset;
use madar_api::models;

/// One delivery order, projected for the queue list + detail. Money is minor
/// units; `channel`/`status` are wire strings the host localizes.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct DeliveryOrderView {
    pub id: String,
    pub order_ref: Option<String>,
    /// "in_mall" | "outside".
    pub channel: String,
    /// received | confirmed | preparing | ready | out_for_delivery | delivered |
    /// cancelled | rejected.
    pub status: String,
    pub customer_name: String,
    pub customer_phone: String,
    /// One-line composed address (place, line, unit, floor, landmark).
    pub address: Option<String>,
    pub delivery_notes: Option<String>,
    pub payment_hint: Option<String>,
    pub subtotal_minor: i64,
    pub discount_minor: i64,
    pub delivery_fee_minor: i64,
    /// The tax as priced at intake (CUST-D8): on top of the subtotal when
    /// `tax_inclusive` is false — the row that makes Subtotal, Discount,
    /// Delivery fee and Tax add up to the Total the teller collects — inside
    /// the prices when it is true.
    #[serde(default)]
    pub tax_minor: i64,
    #[serde(default)]
    pub tax_inclusive: bool,
    pub total_minor: i64,
    pub item_count: i64,
    /// The order's actual priced lines, projected from the frozen `cart.lines`
    /// snapshot into the SAME shape tickets use — so both render identically.
    pub lines: Vec<crate::tickets::TicketLineView>,
    pub created_at: String,
    /// When the shop ACCEPTED it. The promise starts here, not at `created_at`:
    /// an order that sat unaccepted for ten minutes is not ten minutes late.
    #[serde(default)]
    pub confirmed_at: Option<String>,
    /// When the kitchen started, and when it finished. Both null until they
    /// happen; `ready_at` is the truth that replaces the promise.
    #[serde(default)]
    pub preparing_at: Option<String>,
    #[serde(default)]
    pub ready_at: Option<String>,
    /// Minutes the teller added on top of the branch's base prep time when
    /// they accepted ("this one needs 20").
    #[serde(default)]
    pub extra_prep_minutes: i64,
    /// When the shop said it would be ready — `confirmed_at` plus the branch
    /// base plus [`Self::extra_prep_minutes`]. Null before it is accepted
    /// (nothing was promised yet) and once [`Self::ready_at`] exists (a
    /// promise is not worth showing beside the fact).
    #[serde(default)]
    pub promised_ready_at: Option<String>,
    /// `true` once the order reached a terminal state (delivered/cancelled/rejected).
    pub is_terminal: bool,
    /// The customer the order belongs to, when the server links one. The name
    /// and phone above stay the SNAPSHOT — what was typed, what the driver
    /// calls, what the receipt prints — whoever this is.
    #[serde(default)]
    pub customer_id: Option<String>,
    /// "Ordered by X for Y": the snapshot contact is not the customer's own.
    #[serde(default)]
    pub contact_override: bool,
    /// The number on the bag (`D42`): one number on the slip, the kitchen
    /// ticket, the till and the rider's page.
    #[serde(default)]
    pub number: Option<String>,
    /// The delivery zone, in the till's language, while the branch has it.
    #[serde(default)]
    pub zone_name: Option<String>,
    /// Taken on the phone at a till, not placed by the customer online.
    #[serde(default)]
    pub by_phone: Option<bool>,
    /// The method it was already paid with, by name; `None`: collect the total.
    #[serde(default)]
    pub prepaid_method: Option<String>,
    /// [`Self::prepaid_method`] in the till's language.
    #[serde(default)]
    pub prepaid_label: Option<String>,
    /// Who had it LAST; who has it now is [`Self::with_rider`]. It stays when
    /// the order comes back ("Was with Ahmed").
    #[serde(default)]
    pub rider_id: Option<String>,
    #[serde(default)]
    pub rider_name: Option<String>,
    /// That rider has it now.
    #[serde(default)]
    pub with_rider: Option<bool>,
    /// When it left the shop.
    #[serde(default)]
    pub out_at: Option<String>,
    /// A rider may take it (one another rider has is not offered).
    #[serde(default)]
    pub can_send: Option<bool>,
}

/// The branch's delivery configuration + the POS-owned accepting overrides.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeliverySettingsView {
    pub in_mall_enabled: bool,
    /// "auto" | "open" | "closed".
    pub in_mall_override: String,
    pub in_mall_fee_minor: i64,
    pub outside_enabled: bool,
    pub outside_override: String,
    pub prep_time_minutes: i64,
}

/// Result of finalizing a delivery order into a real sale.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeliveryFinalizeView {
    pub order_id: String,
    pub order_ref: Option<String>,
    pub warnings: Vec<String>,
}

/// Project a wire `DeliveryOrder` into the view. `locale` localizes the address
/// "Unit"/"Floor" prefixes.
pub(crate) fn order_view(
    o: &models::DeliveryOrder,
    locale: &str,
    base_prep_minutes: i64,
) -> DeliveryOrderView {
    // The frozen snapshot stores its priced lines under `cart.lines` (a
    // `CartSnapshot`), NOT `cart.items` — reading the wrong key left every delivery
    // order showing "0 items" with no line detail.
    let lines = cart_lines(&o.cart);
    let carry = madar_delivery::carry::Order {
        status: &o.status,
        channel: &o.channel,
        rider: o.rider_id.flatten(),
    };
    let order_ref = o.delivery_ref.clone().flatten().filter(|s| !s.is_empty());
    DeliveryOrderView {
        id: o.id.to_string(),
        number: order_ref.as_deref().map(madar_delivery::carry::bag_number),
        order_ref,
        channel: o.channel.clone(),
        status: o.status.clone(),
        customer_name: o.customer_name.clone(),
        customer_phone: crate::customers::dialled(&o.customer_phone),
        address: address_line(
            locale,
            [
                &o.place_name,
                &o.address_line,
                &o.unit_number,
                &o.floor,
                &o.landmark,
            ],
        ),
        delivery_notes: o.delivery_notes.clone().flatten().filter(|s| !s.is_empty()),
        // The RAW code the customer picked; the caller words it in the till's
        // language through the payment-method catalog (`localize_delivery`).
        payment_hint: o
            .payment_method_hint
            .clone()
            .flatten()
            .or_else(|| o.payment_method.clone().flatten())
            .filter(|s| !s.trim().is_empty()),
        subtotal_minor: o.subtotal,
        discount_minor: o.discount_amount.unwrap_or(0),
        delivery_fee_minor: o.delivery_fee,
        tax_minor: o.tax_amount.unwrap_or(0),
        tax_inclusive: o.tax_inclusive.unwrap_or(false),
        total_minor: o.total,
        item_count: lines.len() as i64,
        lines,
        created_at: o.created_at.rfc3339_own(),
        confirmed_at: stamp(&o.confirmed_at),
        preparing_at: stamp(&o.preparing_at),
        ready_at: stamp(&o.ready_at),
        extra_prep_minutes: o.extra_prep_minutes as i64,
        promised_ready_at: match stamp(&o.ready_at) {
            // It IS ready. A promise beside the fact is noise at best and a
            // contradiction at worst.
            Some(_) => None,
            None => promised_ready_at(
                stamp(&o.confirmed_at).as_deref(),
                base_prep_minutes,
                o.extra_prep_minutes as i64,
            ),
        },
        is_terminal: matches!(o.status.as_str(), "delivered" | "cancelled" | "rejected"),
        customer_id: o.customer_id.flatten().map(|u| u.to_string()),
        contact_override: o.contact_override.unwrap_or(false),
        // The zone's id and the method's name; the caller words both
        // (`localize_delivery`).
        zone_name: o.delivery_zone_id.flatten().map(|z| z.to_string()),
        prepaid_label: o.prepaid_method.clone().flatten(),
        by_phone: Some(o.taken_by.flatten().is_some()),
        prepaid_method: o.prepaid_method.clone().flatten(),
        rider_id: carry.rider.map(|r| r.to_string()),
        rider_name: o.rider_name.clone().flatten(),
        with_rider: Some(carry.carrier().is_some()),
        out_at: stamp(&o.out_for_delivery_at),
        can_send: Some(carry.may_send(None).is_ok()),
    }
}

/// Flatten a wire double-option timestamp into an RFC 3339 string, written
/// as the old typed field's `to_rfc3339()` wrote it (`+00:00`).
fn stamp(t: &Option<Option<String>>) -> Option<String> {
    t.as_ref()
        .and_then(|i| i.as_deref())
        .map(|d| d.rfc3339_own())
}

/// When the shop said it would be ready: the moment it was accepted, plus the
/// branch's base prep time, plus whatever the teller added for this one.
///
/// `None` before it is accepted — an order sitting in the queue has not been
/// promised anything, and dating the promise from `created_at` would make the
/// shop late for a delay that is its own answer time, not the kitchen's.
/// Negative minutes are clamped to zero rather than promising the past.
pub fn promised_ready_at(
    confirmed_at: Option<&str>,
    base_minutes: i64,
    extra_minutes: i64,
) -> Option<String> {
    let at = madar_time::wire::parse_rfc3339(confirmed_at?)?;
    let minutes = (base_minutes + extra_minutes).max(0);
    Some((at + madar_time::Duration::minutes(minutes)).rfc3339_own())
}

/// Project the frozen cart's priced `lines` into display lines, reusing the ticket
/// line shape so the tickets + delivery details render through one component.
/// Tolerant of field-name variants so it works with the wire snapshot and tests.
fn cart_lines(cart: &serde_json::Value) -> Vec<crate::tickets::TicketLineView> {
    cart.get("lines")
        .and_then(|v| v.as_array())
        .map(|arr| arr.iter().map(project_line).collect())
        .unwrap_or_default()
}

pub(crate) fn project_line(l: &serde_json::Value) -> crate::tickets::TicketLineView {
    let str_of = |k: &str| {
        l.get(k)
            .and_then(|v| v.as_str())
            .map(str::to_string)
            .filter(|s| !s.is_empty())
    };
    let name = str_of("item_name")
        .or_else(|| str_of("name"))
        .unwrap_or_default();
    let qty = l
        .get("quantity")
        .or_else(|| l.get("qty"))
        .and_then(serde_json::Value::as_i64)
        .unwrap_or(1) as i32;
    let line_total = l
        .get("line_total")
        .or_else(|| l.get("line_total_minor"))
        .and_then(serde_json::Value::as_i64)
        .unwrap_or(0);
    // Modifiers: addon names (× qty when > 1), then chosen optional/field names.
    let mut modifiers: Vec<String> = Vec::new();
    if let Some(addons) = l.get("addons").and_then(|v| v.as_array()) {
        for a in addons {
            if let Some(n) = a
                .get("addon_name")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
            {
                let q = a
                    .get("quantity")
                    .and_then(serde_json::Value::as_i64)
                    .unwrap_or(1);
                modifiers.push(if q > 1 {
                    format!("{n} ×{q}")
                } else {
                    n.to_string()
                });
            }
        }
    }
    if let Some(opts) = l.get("optionals").and_then(|v| v.as_array()) {
        for opt in opts {
            if let Some(n) = opt
                .get("field_name")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
            {
                modifiers.push(n.to_string());
            }
        }
    }
    crate::tickets::TicketLineView {
        // A delivery line is not an open-ticket line and has no id to name — it
        // is never a redemption target, and an empty id is what says so.
        id: String::new(),
        menu_item_id: None,
        name,
        qty,
        size_label: str_of("size_label"),
        modifiers,
        line_total_minor: line_total,
        voided: false,
        // A delivery order arrives whole. There are no rounds to a bill nobody
        // sat down for, so every line is "round one" and shares the order's
        // own clock, which the caller already shows above the list.
        round_number: 1,
        round_fired_at: String::new(),
        is_combo: false,
        // The cart line's own note (`SnapshotLine.notes`), as the chit prints it.
        note: crate::checkout::note_text(l.get("notes").and_then(|v| v.as_str())),
    }
}

type Part = Option<Option<String>>;

/// A delivery address on one line: place, street, flat, floor, landmark, the
/// blank ones left out. Each part keeps its own direction ([`display::typed`]).
///
/// [`display::typed`]: crate::display::typed
pub(crate) fn address_line(
    locale: &str,
    [place, street, unit, floor, landmark]: [&Part; 5],
) -> Option<String> {
    let rtl = crate::i18n::is_arabic(locale);
    let said = |part: &Part| {
        let words = part.as_ref()?.as_deref()?.trim();
        (!words.is_empty()).then(|| crate::display::typed(words, rtl))
    };
    let named = |key: &str, part: &Part| {
        said(part).map(|s| format!("{} {s}", crate::i18n::tr(locale, key)))
    };
    let parts: Vec<String> = [
        said(place),
        said(street),
        named("delivery.unit", unit),
        named("delivery.floor", floor),
        said(landmark),
    ]
    .into_iter()
    .flatten()
    .collect();
    (!parts.is_empty()).then(|| parts.join(", "))
}

/// Project the branch delivery settings.
pub(crate) fn settings_view(s: &models::BranchDeliverySettings) -> DeliverySettingsView {
    DeliverySettingsView {
        in_mall_enabled: s.in_mall_enabled,
        in_mall_override: s.in_mall_override.clone(),
        in_mall_fee_minor: s.in_mall_fee,
        outside_enabled: s.outside_enabled,
        outside_override: s.outside_override.clone(),
        prep_time_minutes: s.prep_time_minutes as i64,
    }
}

/// The settings as the synced branch row carries them (`delivery`), or a
/// legacy fill of `/delivery/settings`. `None` = the branch has no delivery
/// row: the server's defaults (channels off, overrides auto, 20 minutes).
pub(crate) fn settings_view_from_value(v: Option<&serde_json::Value>) -> DeliverySettingsView {
    let v = v.filter(|v| v.is_object());
    let b = |k: &str| {
        v.and_then(|v| v.get(k))
            .and_then(serde_json::Value::as_bool)
            .unwrap_or(false)
    };
    let st = |k: &str| {
        v.and_then(|v| v.get(k))
            .and_then(serde_json::Value::as_str)
            .unwrap_or("auto")
            .to_string()
    };
    let n = |k: &str, d: i64| {
        v.and_then(|v| v.get(k))
            .and_then(serde_json::Value::as_i64)
            .unwrap_or(d)
    };
    DeliverySettingsView {
        in_mall_enabled: b("in_mall_enabled"),
        in_mall_override: st("in_mall_override"),
        in_mall_fee_minor: n("in_mall_fee", 0),
        outside_enabled: b("outside_enabled"),
        outside_override: st("outside_override"),
        prep_time_minutes: n("prep_time_minutes", 20),
    }
}

/// The forward status step after `current` (single-step advance). `None` at a
/// terminal/last-workable state. NOTE: `out_for_delivery` is the LAST step the
/// `/status` endpoint accepts — it only validates the line steps received→
/// out_for_delivery. `delivered` is reached ONLY by `finalize` (which records the
/// sale), so advancing into it via `/status` 400s. The board therefore stops the
/// Advance action at out_for_delivery and offers Finalize for the terminal step.
pub fn next_status(current: &str) -> Option<&'static str> {
    match current {
        "received" => Some("confirmed"),
        "confirmed" => Some("preparing"),
        "preparing" => Some("ready"),
        "ready" => Some("out_for_delivery"),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use madar_time::ext::InstantExt;

    #[test]
    fn status_advances_through_the_lifecycle_then_stops() {
        assert_eq!(next_status("received"), Some("confirmed"));
        assert_eq!(next_status("preparing"), Some("ready"));
        // out_for_delivery is the last /status step — `delivered` is finalize-only.
        assert_eq!(next_status("out_for_delivery"), None);
        assert_eq!(next_status("delivered"), None);
        assert_eq!(next_status("cancelled"), None);
    }

    // ---- builders -------------------------------------------------------

    fn uid(b: u8) -> uuid::Uuid {
        let mut bytes = [0u8; 16];
        bytes[15] = b;
        uuid::Uuid::from_bytes(bytes)
    }

    fn ts() -> madar_time::OffsetDateTime {
        madar_time::wire::parse_rfc3339("2026-06-21T10:00:00+00:00").unwrap()
    }

    fn cart_with_lines(n: usize) -> serde_json::Value {
        let lines: Vec<serde_json::Value> = (0..n)
            .map(|i| serde_json::json!({ "item_name": format!("Item {i}"), "quantity": 1, "line_total": 1000 }))
            .collect();
        serde_json::json!({ "lines": lines })
    }

    fn order(status: &str, channel: &str, cart: serde_json::Value) -> models::DeliveryOrder {
        models::DeliveryOrder::new(
            uid(1), // branch_id
            cart,
            channel.into(),
            ts().rfc3339_z(), // created_at, as the server sends it
            "Carol".into(),
            "01000000000".into(),
            1500,   // delivery_fee
            0,      // extra_prep_minutes
            uid(2), // id
            uid(3), // org_id
            true,   // otp_verified
            status.into(),
            10000,            // subtotal
            11500,            // total
            ts().rfc3339_z(), // updated_at
        )
    }

    fn settings() -> models::BranchDeliverySettings {
        models::BranchDeliverySettings::new(
            uid(9),
            true,            // in_mall_enabled
            500,             // in_mall_fee
            "auto".into(),   // in_mall_override
            true,            // in_mall_require_location
            true,            // otp_required
            false,           // outside_enabled
            "closed".into(), // outside_override
            false,           // pickup_enabled
            0,               // pickup_fee
            "closed".into(), // pickup_override
            25,              // prep_time_minutes
            false,           // umbrella_enabled
            0,               // umbrella_fee
            "closed".into(), // umbrella_override
        )
    }

    // ---- order_view: projection ----------------------------------------

    /// The linked customer and the "for someone else" flag are additive: an
    /// older server sends neither, and the snapshot contact never changes.
    #[test]
    fn order_view_carries_the_linked_customer_beside_the_snapshot() {
        let mut o = order("received", "outside", cart_with_lines(1));
        let old = order_view(&o, "en", 0);
        assert_eq!(
            (old.customer_id.clone(), old.contact_override),
            (None, false)
        );
        o.customer_id = Some(Some(uid(7)));
        o.contact_override = Some(true);
        let v = order_view(&o, "en", 0);
        assert_eq!(v.customer_id, Some(uid(7).to_string()));
        assert!(v.contact_override);
        assert_eq!(
            (v.customer_name.as_str(), v.customer_phone.as_str()),
            ("Carol", "01000000000")
        );
        // A view cached before the fields existed still reads.
        let mut cached = serde_json::to_value(&old).unwrap();
        cached
            .as_object_mut()
            .unwrap()
            .retain(|k, _| k != "customer_id" && k != "contact_override");
        assert_eq!(
            serde_json::from_value::<DeliveryOrderView>(cached).unwrap(),
            old
        );
    }

    /// The riders' fields: who has it now is not who had it last, and a
    /// view cached before they existed still reads.
    #[test]
    fn order_view_says_who_has_it_and_whether_it_may_go() {
        let mut o = order("out_for_delivery", "outside", cart_with_lines(1));
        o.delivery_ref = Some(Some("D-OCT-261223-0042".into()));
        o.taken_by = Some(Some(uid(3)));
        o.prepaid_method = Some(Some("instapay".into()));
        o.rider_id = Some(Some(uid(5)));
        o.rider_name = Some(Some("Ahmed".into()));
        o.out_for_delivery_at = Some(Some("2026-12-23T18:00:00Z".into()));
        let v = order_view(&o, "en", 0);
        assert_eq!(v.number.as_deref(), Some("D42"));
        assert_eq!((v.by_phone, v.with_rider), (Some(true), Some(true)));
        assert_eq!(v.prepaid_method.as_deref(), Some("instapay"));
        assert_eq!(v.rider_id, Some(uid(5).to_string()));
        assert_eq!(v.out_at.as_deref(), Some("2026-12-23T18:00:00+00:00"));
        assert_eq!(v.can_send, Some(false), "another rider's bag");

        // Back at the shop: theirs once, not now, and it may go again.
        o.status = "ready".into();
        let v = order_view(&o, "en", 0);
        assert_eq!((v.with_rider, v.can_send), (Some(false), Some(true)));
        assert_eq!(v.rider_name.as_deref(), Some("Ahmed"));

        // An older server's order: nobody has it, and nobody took it by phone.
        let old = order_view(&order("received", "outside", cart_with_lines(1)), "en", 0);
        assert_eq!((old.by_phone, old.with_rider), (Some(false), Some(false)));
        assert_eq!((old.rider_id, old.number), (None, None));

        let mut cached = serde_json::to_value(&v).unwrap();
        cached.as_object_mut().unwrap().retain(|k, _| {
            ![
                "number",
                "zone_name",
                "by_phone",
                "prepaid_method",
                "prepaid_label",
                "rider_id",
                "rider_name",
                "with_rider",
                "out_at",
                "can_send",
            ]
            .contains(&k.as_str())
        });
        let cached = serde_json::from_value::<DeliveryOrderView>(cached).unwrap();
        assert_eq!((cached.with_rider, cached.can_send), (None, None));
    }

    #[test]
    fn order_view_maps_core_fields() {
        let o = order("received", "outside", cart_with_lines(3));
        let v = order_view(&o, "en", 0);
        assert_eq!(v.id, o.id.to_string());
        assert_eq!(v.channel, "outside");
        assert_eq!(v.status, "received");
        assert_eq!(v.customer_name, "Carol");
        assert_eq!(v.customer_phone, "01000000000");
        let mut stored = o.clone();
        stored.customer_phone = "201001234567".into();
        assert_eq!(order_view(&stored, "en", 0).customer_phone, "01001234567");
        assert_eq!(v.subtotal_minor, 10000);
        assert_eq!(v.delivery_fee_minor, 1500);
        assert_eq!(v.total_minor, 11500);
        assert_eq!(v.discount_minor, 0); // discount_amount None → 0
        assert_eq!(v.item_count, 3);
        assert_eq!(v.created_at, ts().rfc3339_own());
        assert_eq!(v.payment_hint, None); // no hint on the wire, none on the card
        assert!(!v.is_terminal);
    }

    /// CUST-D8: the till's online-order bill carries its tax, so under
    /// exclusive tax its rows add up to the Total the teller collects.
    #[test]
    fn order_view_carries_the_tax_the_total_holds() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.subtotal = 10_000;
        o.delivery_fee = 1_000;
        o.tax_amount = Some(1_400);
        o.tax_inclusive = Some(false);
        o.total = 12_400;
        let v = order_view(&o, "en", 0);
        assert_eq!((v.tax_minor, v.tax_inclusive), (1_400, false));
        assert_eq!(
            v.subtotal_minor - v.discount_minor + v.delivery_fee_minor + v.tax_minor,
            v.total_minor
        );
        o.tax_inclusive = Some(true);
        assert!(order_view(&o, "en", 0).tax_inclusive);
    }

    #[test]
    fn order_view_discount_amount_passed_through() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.discount_amount = Some(750);
        let v = order_view(&o, "en", 0);
        assert_eq!(v.discount_minor, 750);
    }

    #[test]
    fn order_view_item_count_zero_when_no_lines_key() {
        let mut o = order("received", "in_mall", serde_json::json!({}));
        let v = order_view(&o, "en", 0);
        assert_eq!(v.item_count, 0);
        assert!(v.lines.is_empty());
        // also when lines is not an array
        o.cart = serde_json::json!({ "lines": "nope" });
        assert_eq!(order_view(&o, "en", 0).item_count, 0);
        // and an empty lines array
        o.cart = serde_json::json!({ "lines": [] });
        assert_eq!(order_view(&o, "en", 0).item_count, 0);
    }

    #[test]
    fn order_view_projects_cart_lines_from_snapshot() {
        // The real frozen shape: cart.lines[] of SnapshotLine (item_name/quantity/
        // line_total/size_label/addons/optionals).
        let cart = serde_json::json!({ "lines": [
            {
                "item_name": "Burger", "size_label": "Large", "quantity": 2, "line_total": 4500,
                "addons": [{ "addon_name": "Extra cheese", "quantity": 2 }],
                "optionals": [{ "field_name": "No onion" }]
            },
            { "item_name": "Fries", "quantity": 1, "line_total": 1500 }
        ]});
        let o = order("received", "outside", cart);
        let v = order_view(&o, "en", 0);
        assert_eq!(v.item_count, 2, "count is the number of priced lines");
        assert_eq!(v.lines.len(), 2);
        let l = &v.lines[0];
        assert_eq!(l.name, "Burger");
        assert_eq!(l.qty, 2);
        assert_eq!(l.size_label.as_deref(), Some("Large"));
        assert_eq!(l.line_total_minor, 4500);
        assert_eq!(
            l.modifiers,
            vec!["Extra cheese ×2".to_string(), "No onion".to_string()]
        );
        assert!(!l.voided);
        assert_eq!(v.lines[1].name, "Fries");
        assert!(v.lines[1].modifiers.is_empty());
    }

    #[test]
    fn order_view_order_ref_blank_filtered() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.delivery_ref = Some(Some(String::new()));
        assert_eq!(order_view(&o, "en", 0).order_ref, None);
        o.delivery_ref = Some(Some("D-DT-0042".into()));
        assert_eq!(
            order_view(&o, "en", 0).order_ref.as_deref(),
            Some("D-DT-0042")
        );
        o.delivery_ref = None; // absent
        assert_eq!(order_view(&o, "en", 0).order_ref, None);
    }

    #[test]
    fn order_view_delivery_notes_blank_filtered() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.delivery_notes = Some(Some(String::new()));
        assert_eq!(order_view(&o, "en", 0).delivery_notes, None);
        o.delivery_notes = Some(Some("Leave at door".into()));
        assert_eq!(
            order_view(&o, "en", 0).delivery_notes.as_deref(),
            Some("Leave at door")
        );
    }

    // ---- order_view: is_terminal ---------------------------------------

    #[test]
    fn order_view_terminal_states() {
        for s in ["delivered", "cancelled", "rejected"] {
            let o = order(s, "outside", cart_with_lines(1));
            assert!(
                order_view(&o, "en", 0).is_terminal,
                "{s} should be terminal"
            );
        }
    }

    #[test]
    fn order_view_non_terminal_states() {
        for s in [
            "received",
            "confirmed",
            "preparing",
            "ready",
            "out_for_delivery",
        ] {
            let o = order(s, "outside", cart_with_lines(1));
            assert!(
                !order_view(&o, "en", 0).is_terminal,
                "{s} should not be terminal"
            );
        }
    }

    // ---- order_view: address composition -------------------------------

    #[test]
    fn order_view_address_full_order_and_prefixes() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.place_name = Some(Some("Tower A".into()));
        o.address_line = Some(Some("12 Main St".into()));
        o.unit_number = Some(Some("4B".into()));
        o.floor = Some(Some("3".into()));
        o.landmark = Some(Some("Near park".into()));
        let v = order_view(&o, "en", 0);
        assert_eq!(
            v.address.as_deref(),
            Some("Tower A, 12 Main St, Unit 4B, Floor 3, Near park")
        );
    }

    #[test]
    fn order_view_address_arabic_prefixes() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.unit_number = Some(Some("4B".into()));
        o.floor = Some(Some("3".into()));
        let v = order_view(&o, "ar", 0);
        assert_eq!(
            v.address.as_deref(),
            Some("وحدة \u{2068}4B\u{2069}, طابق 3")
        );
    }

    #[test]
    fn order_view_address_skips_blanks_and_whitespace() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.place_name = Some(Some("Tower A".into()));
        o.address_line = Some(Some(String::new())); // blank skipped
        o.unit_number = Some(Some("   ".into())); // whitespace skipped
        o.landmark = Some(Some("Gate 2".into()));
        let v = order_view(&o, "en", 0);
        // place, then landmark — line/unit/floor all blank/absent.
        assert_eq!(v.address.as_deref(), Some("Tower A, Gate 2"));
    }

    #[test]
    fn order_view_address_none_when_all_absent() {
        let o = order("received", "outside", cart_with_lines(1));
        assert_eq!(order_view(&o, "en", 0).address, None);
    }

    #[test]
    fn order_view_address_none_when_all_blank() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.place_name = Some(Some("  ".into()));
        o.address_line = Some(Some(String::new()));
        o.floor = Some(Some(" ".into()));
        assert_eq!(order_view(&o, "en", 0).address, None);
    }

    #[test]
    fn order_view_address_unit_only() {
        let mut o = order("received", "outside", cart_with_lines(1));
        o.unit_number = Some(Some("9".into()));
        let v = order_view(&o, "en", 0);
        assert_eq!(v.address.as_deref(), Some("Unit 9"));
    }

    // ---- settings_view --------------------------------------------------

    #[test]
    fn settings_view_projects_fields() {
        let v = settings_view(&settings());
        assert!(v.in_mall_enabled);
        assert_eq!(v.in_mall_override, "auto");
        assert_eq!(v.in_mall_fee_minor, 500);
        assert!(!v.outside_enabled);
        assert_eq!(v.outside_override, "closed");
        assert_eq!(v.prep_time_minutes, 25);
    }

    #[test]
    fn settings_view_zero_prep_and_fee() {
        let mut s = settings();
        s.in_mall_fee = 0;
        s.prep_time_minutes = 0;
        let v = settings_view(&s);
        assert_eq!(v.in_mall_fee_minor, 0);
        assert_eq!(v.prep_time_minutes, 0);
    }

    // ---- next_status: full lifecycle -----------------------------------

    #[test]
    fn next_status_each_forward_step() {
        assert_eq!(next_status("confirmed"), Some("preparing"));
        assert_eq!(next_status("ready"), Some("out_for_delivery"));
    }

    #[test]
    fn next_status_terminal_and_unknown_yield_none() {
        assert_eq!(next_status("rejected"), None);
        assert_eq!(next_status(""), None);
        assert_eq!(next_status("bogus"), None);
        assert_eq!(next_status("DELIVERED"), None); // case-sensitive
    }

    #[test]
    fn next_status_walks_the_whole_chain() {
        let mut cur = "received".to_string();
        let mut seen = vec![cur.clone()];
        while let Some(n) = next_status(&cur) {
            cur = n.to_string();
            seen.push(cur.clone());
        }
        assert_eq!(
            seen,
            // Stops at out_for_delivery — `delivered` is reached via finalize, not /status.
            vec![
                "received",
                "confirmed",
                "preparing",
                "ready",
                "out_for_delivery"
            ]
        );
    }

    #[test]
    fn the_promise_dates_from_acceptance_not_arrival() {
        // Accepted at 19:00, a 15-minute base, 10 added for this one.
        assert_eq!(
            promised_ready_at(Some("2026-09-12T19:00:00+00:00"), 15, 10),
            Some("2026-09-12T19:25:00+00:00".to_string())
        );
    }

    #[test]
    fn an_unaccepted_order_has_been_promised_nothing() {
        assert_eq!(promised_ready_at(None, 15, 0), None);
        // An order that sat ten minutes waiting for an answer is not ten
        // minutes late; dating the promise from `created_at` would say it was.
        assert_eq!(promised_ready_at(Some("not a date"), 15, 0), None);
    }

    #[test]
    fn a_promise_is_never_in_the_past() {
        assert_eq!(
            promised_ready_at(Some("2026-09-12T19:00:00+00:00"), 5, -30),
            Some("2026-09-12T19:00:00+00:00".to_string()),
            "clamped to now, not dated backwards"
        );
    }

    #[test]
    fn a_ready_order_shows_the_fact_not_the_promise() {
        let mut o = order("confirmed", "outside", cart_with_lines(1));
        o.confirmed_at = Some(Some("2026-09-12T19:00:00+00:00".to_string()));
        o.extra_prep_minutes = 10;
        let waiting = order_view(&o, "en", 15);
        assert_eq!(
            waiting.promised_ready_at.as_deref(),
            Some("2026-09-12T19:25:00+00:00")
        );
        assert_eq!(waiting.extra_prep_minutes, 10);

        o.ready_at = Some(Some("2026-09-12T19:19:00+00:00".to_string()));
        let done = order_view(&o, "en", 15);
        assert_eq!(done.ready_at.as_deref(), Some("2026-09-12T19:19:00+00:00"));
        assert_eq!(
            done.promised_ready_at, None,
            "the fact replaces the promise"
        );
    }

    /// Customer sweep review F4: an order past preparing (409
    /// DELIVERY_PAST_PREPARING) reaches the teller in the till's language, not
    /// as the server's English.
    #[tokio::test]
    async fn prep_time_on_an_order_past_preparing_is_worded_by_the_core() {
        use crate::testkit::{self, Stub, StubResponse};
        let stub = Stub::start(|r| {
            r.path.ends_with("/prep-time").then(|| {
                StubResponse::json(
                    409,
                    serde_json::json!({ "error": "This order is past preparing; its time can no longer change.",
                                         "code": "DELIVERY_PAST_PREPARING" }),
                )
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        core.set_locale("ar".into());
        match core
            .delivery_set_prep_time("00000000-0000-0000-0000-000000000001".into(), 15)
            .await
        {
            Err(crate::CoreError::Server { code, detail, .. }) => {
                assert_eq!(code, "DELIVERY_PAST_PREPARING");
                assert_eq!(detail, crate::i18n::tr("ar", "err.delivery_past_preparing"));
            }
            other => panic!("{other:?}"),
        }
    }
}
