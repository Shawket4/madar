# Branch

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address** | Option<**String**> |  | [optional]
**code** | Option<**String**> | Short org-unique branch prefix (A-Z0-9) embedded in every order_ref (`<CODE>-YYMMDD-…`). Exposed so an offline device can mint the same ref the server would, from first boot, without waiting for a synced order. | [optional]
**created_at** | **String** |  | 
**geo_radius_meters** | Option<**i32**> | Radius in meters within which this branch is considered a match. Defaults to 200. | [optional]
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**kind** | [**models::BranchKind**](BranchKind.md) | `branch` sells; `warehouse` only holds stock (WAREHOUSE_DESIGN.md); `factory` holds stock and makes goods. Neither sells. | 
**kitchen_chit_print** | Option<[**models::KitchenChitPrint**](KitchenChitPrint.md)> | This branch's own rule for when a till prints kitchen chits. `null` inherits the organisation's (`Org::kitchen_chit_print`). Additive. | [optional]
**kitchen_chit_print_effective** | Option<[**models::KitchenChitPrint**](KitchenChitPrint.md)> | The rule that applies here: the branch's own, else the organisation's. Additive. | [optional]
**latitude** | Option<**f64**> | WGS-84 latitude for geofenced branch resolution. | [optional]
**longitude** | Option<**f64**> | WGS-84 longitude for geofenced branch resolution. | [optional]
**name** | **String** |  | 
**old_bill_hours** | **u32** | A bill left open longer than this many hours is flagged as OLD (till open notice, close warning, Z report). 1..168, default 3. | 
**order_flow_enabled** | Option<**bool**> | The order flow (paid, preparing, ready, handed over) is on at this branch: sales and fired rounds are tracked until handed over. Off by default; while off the branch behaves exactly as before. Additive. | [optional]
**order_flow_late_minutes** | Option<**u32**> | Minutes an order may wait before it shows as late. `null` = the default (10). Additive. | [optional]
**order_flow_receipt_qr** | Option<**bool**> | Print the order's tracking QR on the receipt. Its own switch, read only while `order_flow_enabled` is on. Additive. | [optional]
**org_id** | **uuid::Uuid** |  | 
**org_logo_url** | Option<**String**> | Convenience field — populated from the parent org's `logo_url`. | [optional]
**org_receipt_footer** | Option<**String**> | Convenience field — the parent org's receipt footer text (dashboard org settings). `None` → the POS prints its default footer. | [optional]
**phone** | Option<**String**> |  | [optional]
**pick_teller_at_checkout** | Option<**bool**> | Superseded by `serve_pick_effective`: true when a till here asks who is serving at all (at Charge or at the handover). Kept for clients older than `serve_pick`; a till that knows only this key asks at Charge. | [optional]
**printer_brand** | Option<[**models::PrinterBrand**](PrinterBrand.md)> |  | [optional]
**printer_ip** | Option<**String**> |  | [optional]
**printer_port** | Option<**i32**> |  | [optional]
**require_table_for_orders** | Option<**bool**> | Whether every dine-in sale here must belong to a table. Same shape as the tax overrides: `null` inherits the organisation, which is not the same as `false`. An explicit `false` lets a counter with two stools by the window keep ringing walk-ups while the org's dining rooms seat everyone; an explicit `true` does the reverse. This is the OVERRIDE — the resolved answer is `branches::policy::require_table_for_orders`. | [optional]
**serve_pick** | Option<[**models::ServePick**](ServePick.md)> | This branch's own rule for when to ask \"Who's serving?\". `null` inherits the organisation's (`Org::serve_pick`), which is not the same as `off`. Additive. | [optional]
**serve_pick_effective** | Option<[**models::ServePick**](ServePick.md)> | The rule that applies here: the branch's own, else the organisation's. Additive. | [optional]
**service_charge_rate** | Option<**f64**> |  | [optional]
**service_charge_taxable** | Option<**bool**> |  | [optional]
**standard_float** | Option<**u64**> | The drawer's standard opening float in minor units; drives the till report's `standard_float` / `suggested_safe_drop`. `null` = none set. | [optional]
**tax_inclusive** | Option<**bool**> |  | [optional]
**tax_rate** | Option<**f64**> | Tax policy OVERRIDES. `null` means inherit the organisation's setting — which is not the same as `0`. An org that changes its rate still moves every branch that never asked to differ; a branch that genuinely charges no tax says so with an explicit `0`. | [optional]
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | This branch's own rule for what the till shows after a close. `null` inherits the organisation's (`Org::till_close_report`). Additive. | [optional]
**till_close_report_effective** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | The rule that applies here: the branch's own, else the organisation's. Additive. | [optional]
**timezone** | **String** | Effective IANA timezone name for this branch, resolved as `branch.timezone → org.timezone → Africa/Cairo`. Always present; clients should format all of this branch's timestamps in this zone. | 
**timezone_own** | Option<**String**> | The branch's OWN zone: `null` when it follows the organisation's (then `timezone` is the org's). `timezone` alone cannot say which, so an editor that sent it back pinned the org's zone on an inheriting branch (sweep FDASH-U7). Added in the 2026-12 release: older servers omit it. | [optional]
**updated_at** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


