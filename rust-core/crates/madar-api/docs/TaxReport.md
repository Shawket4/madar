# TaxReport

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**discount_amount** | **i64** |  | 
**from** | Option<**String**> |  | [optional]
**net_revenue** | **i64** | `total_amount`, net of refunds, across every branch. | 
**net_tax_due** | **i64** | `tax_collected - refunded_tax` — what is actually owed for the period. | 
**order_count** | **i64** |  | 
**org_tax_rate** | **f64** | The org's current tax rate, as a decimal fraction. Informational only — individual orders carry the rate that was actually applied at sale time (`tax_rate_applied`), which may differ if the rate changed since. | 
**refunded_tax** | **i64** |  | 
**service_charge_amount** | **i64** | Net of refunded service charge. | 
**subtotal** | **i64** | Sum of `orders.subtotal` across every branch, before discount or tax. | 
**tax_collected** | **i64** | Tax on every non-voided sale in the range, before refunds (a sale later refunded in full included). | 
**taxable_sales_net** | **i64** | The base `tax_collected` was charged on, WITHOUT the VAT, in both tax modes: an inclusive sale's figure excludes the tax inside its price. `total_amount - tax_amount - delivery_fee`, less a service charge that was not taxed, over the same sales as `tax_collected` (every non-voided sale, before refunds), so `tax_collected / taxable_sales_net` reads the rate. `subtotal - discount_amount` still contains an inclusive sale's tax (sweep WEB-U17). Added in the 2026-12 release: older servers omit it. | 
**to** | Option<**String**> |  | [optional]
**voided_orders** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


