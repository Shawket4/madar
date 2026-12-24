# UpdateBranchRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address** | Option<**String**> |  | [optional]
**geo_radius_meters** | Option<**i32**> |  | [optional]
**is_active** | Option<**bool**> |  | [optional]
**kind** | Option<[**models::BranchKind**](BranchKind.md)> | Turn a branch into a warehouse or back (WAREHOUSE_DESIGN.md §4.3). | [optional]
**kitchen_chit_print** | Option<[**models::KitchenChitPrint**](KitchenChitPrint.md)> | When a till here prints kitchen chits. Absent leaves it as it is; an explicit `null` returns the branch to the business's rule; a value overrides it. Saved alone, without the branch plan. | [optional]
**latitude** | Option<**f64**> |  | [optional]
**longitude** | Option<**f64**> |  | [optional]
**name** | Option<**String**> |  | [optional]
**old_bill_hours** | Option<**u32**> | Hours after which an open bill counts as old (1..168). | [optional]
**order_flow_enabled** | Option<**bool**> | The order flow's switch (see [`Branch`]). Absent (or `null`) leaves it as it is. Turning it off closes what is still waiting. | [optional]
**order_flow_late_minutes** | Option<**u32**> | Minutes before a waiting order shows as late, 1..240. Explicit `null` returns the branch to the default; absent leaves it as it is. | [optional]
**order_flow_receipt_qr** | Option<**bool**> | The receipt's tracking QR. Absent (or `null`) leaves it as it is. | [optional]
**phone** | Option<**String**> |  | [optional]
**pick_teller_at_checkout** | Option<**bool**> | Superseded by `serve_pick`, kept for older dashboards. Read only when `serve_pick` is absent, and only when it changes whether this branch asks: `true` then asks at Charge here, `false` asks nobody here. The same answer re-sent with every save changes nothing. | [optional]
**printer_brand** | Option<[**models::PrinterBrand**](PrinterBrand.md)> |  | [optional]
**printer_ip** | Option<**String**> |  | [optional]
**printer_port** | Option<**i32**> |  | [optional]
**require_table_for_orders** | Option<**bool**> |  | [optional]
**serve_pick** | Option<[**models::ServePick**](ServePick.md)> | When to ask \"Who's serving?\" here. Absent leaves it as it is; an explicit `null` returns the branch to the organisation's rule; a value overrides it. | [optional]
**service_charge_rate** | Option<**f64**> |  | [optional]
**service_charge_taxable** | Option<**bool**> |  | [optional]
**standard_float** | Option<**u64**> | Standard opening float in minor units (>= 0); explicit `null` clears it. | [optional]
**tax_inclusive** | Option<**bool**> |  | [optional]
**tax_rate** | Option<**f64**> |  | [optional]
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | What a till here shows after a close (Release D, A1). Absent leaves it as it is; an explicit `null` returns the branch to the business's rule; a value overrides it. The same column the branch plan's save writes. | [optional]
**timezone** | Option<**String**> | Absent (or `\"\"`) = leave the zone as it is; an IANA name = the branch's own zone; explicit `null` = follow the organisation's zone again (sweep FDASH-U7: `null` used to be ignored like absent, so no client sent it). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


