//! Generated-client models the core STORES, written as the 7.25 client wrote
//! them.
//!
//! openapi-generator 7.28 keeps a field's `nullable` through `allOf`, so these
//! fields are `Option<Option<T>>` (serde_with `double_option`) where 7.25 had
//! `Option<T>`. Read through `.flatten()` they mean what they did. Written back
//! they would not: a `null` the server sent now serializes as `"key": null`,
//! where the old client left the key out. A stored response keeps its old
//! bytes by putting an explicit `null` back to "not there" before it is
//! written. The lists are the fields that changed shape (MadarRust main's
//! openapi.json, 7.25 against 7.28); a field that was already double in 7.25
//! keeps its `null`.
use madar_api::models::{OrderFull, OrderItemFull, TillReportResponse};

/// `Some(None)` (an explicit `null`) → `None` (left out), for each field.
macro_rules! absent_when_null {
    ($v:expr; $($f:ident),+ $(,)?) => {
        $( if matches!($v.$f, Some(None)) { $v.$f = None; } )+
    };
}

/// A till report as the 7.25 client serialized it (`till_reports.raw`).
pub(crate) fn till_report(mut r: TillReportResponse) -> TillReportResponse {
    absent_when_null!(r; standard_float, suggested_safe_drop, timezone);
    r
}

/// A sale's full record as the 7.25 client serialized it (`order_details.raw`).
pub(crate) fn order_full(mut o: OrderFull) -> OrderFull {
    absent_when_null!(o;
        amount_tendered, change_given, customer_id, customer_name, delivery_channel,
        delivery_lat, delivery_lng, delivery_order_id, device_code, device_id,
        discount_applied_by, discount_applied_by_name, discount_approval_id,
        discount_approved_by_name, discount_id, discount_kind, discount_percent_bps,
        discount_type, idempotency_key, loyalty_customer_id, loyalty_member_name, notes,
        open_ticket_id, order_ref, price_expected_total, serve_basis, serve_shares,
        service_charge_rate_applied, service_charge_taxable_applied,
        service_charge_waived_amount, service_charge_waived_at, service_charge_waived_by,
        service_charge_waived_by_name, sold_by, sold_by_name, started_by, started_by_name,
        tax_inclusive, tax_rate_applied, timezone, tip_amount, tip_payment_method,
        verification, void_note, void_reason, voided_at, voided_by, waiter_id, waiter_name,
    );
    o.items = o.items.into_iter().map(order_item_full).collect();
    o
}

fn order_item_full(mut it: OrderItemFull) -> OrderItemFull {
    absent_when_null!(it;
        combo_line_id, combo_slot_id, combo_slot_name, combo_unit_price, line_cost,
        menu_item_id, notes, reward_track, size_label, staff_drink_id, unit_cost,
    );
    it
}

#[cfg(test)]
mod tests {
    use super::*;

    /// What the server sends (`null` for an unset optional) is stored as the
    /// 7.25 client stored it: the key left out. A value, and a field that was
    /// already double in 7.25 (`delivery`), are kept as they were.
    #[test]
    fn a_null_the_server_sent_is_stored_as_the_old_client_stored_it() {
        let sent = serde_json::json!({
            "notes": null, "tip_amount": null, "order_ref": "CAI-260911-0001",
            "delivery": null,
            "items": [{ "size_label": null, "notes": "no ice" }],
        });
        let it = OrderItemFull {
            size_label: Some(None),
            notes: Some(Some("no ice".into())),
            ..Default::default()
        };
        let o = OrderFull {
            notes: Some(None),
            tip_amount: Some(None),
            order_ref: Some(Some("CAI-260911-0001".into())),
            delivery: Some(None),
            items: vec![it],
            ..Default::default()
        };
        let before = serde_json::to_value(&o).unwrap();
        assert_eq!(before["notes"], sent["notes"], "7.28 writes the null back");
        let stored = serde_json::to_value(order_full(o)).unwrap();
        for gone in ["notes", "tip_amount"] {
            assert!(stored.get(gone).is_none(), "{gone}");
        }
        assert_eq!(stored["order_ref"], sent["order_ref"]);
        assert_eq!(
            stored["delivery"],
            serde_json::Value::Null,
            "already double in 7.25"
        );
        assert!(stored.as_object().unwrap().contains_key("delivery"));
        assert!(stored["items"][0].get("size_label").is_none());
        assert_eq!(stored["items"][0]["notes"], "no ice");

        let r = TillReportResponse {
            timezone: Some(None),
            standard_float: Some(Some(50_000)),
            ..Default::default()
        };
        let stored = serde_json::to_value(till_report(r)).unwrap();
        assert!(stored.get("timezone").is_none());
        assert_eq!(stored["standard_float"], 50_000);
    }
}
