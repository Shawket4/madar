# PayoutsCashFlow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**cash_adjustments** | **i64** | Corrections that name no pay-in, pay-out or drop. Signed. | 
**left_in_drawers** | **i64** | `net_cash_payment + pay_ins − pay_outs − safe_drops + cash_adjustments`: what stayed in the drawers. | 
**net_cash_payment** | **i64** | Cash taken at the counter: cash payments and cash tips on tendered sales, less cash refunds from these drawers (the Tills report's `net_cash_payment`). | 
**pay_ins** | **i64** | Cash put in that is not a sale, net of corrections. | 
**pay_outs** | **i64** | Cash paid out (every type), net of corrections. Positive. | 
**safe_drops** | **i64** | Cash moved to the safe, net of corrections. Positive. | 
**tills** | **i64** | The tills these figures cover. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


