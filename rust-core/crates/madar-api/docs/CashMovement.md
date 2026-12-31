# CashMovement

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**act_id** | Option<**uuid::Uuid**> | The cash part of a pay-out by several ways (`…/pay-outs`), which this is the act of. Sent only then. | [optional]
**amount** | **i64** |  | 
**can_fix_amount** | Option<**bool**> | On a pay-out in that list: may THIS caller fix the amount (or cancel it), and its type and note? The till report says the same, but an open till's report is kept from a cashier who may not see its figures. | [optional]
**can_fix_labels** | Option<**bool**> |  | [optional]
**cancel_reason** | Option<**String**> |  | [optional]
**cancelled** | Option<**bool**> | `true` when it was cancelled (it never happened). Sent only then. | [optional]
**client_ref** | Option<**uuid::Uuid**> |  | [optional]
**corrects_id** | Option<**uuid::Uuid**> |  | [optional]
**created_at** | **String** |  | 
**device_id** | Option<**uuid::Uuid**> |  | [optional]
**edited** | Option<**bool**> | It has a history (`GET …/cash-movements/{id}/history`). | [optional]
**fixes_id** | Option<**uuid::Uuid**> | This pay-out replaces one whose amount was wrong: the FIRST of the chain (`GET …/cash-movements/{id}/history` tells it). Sent only then. | [optional]
**id** | **uuid::Uuid** |  | 
**kind** | **String** |  | 
**moved_by** | **uuid::Uuid** |  | 
**moved_by_name** | **String** |  | 
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> | A stock purchase's inventory item (a label only). Additive. | [optional]
**payout_item_name** | Option<**String**> | That item's current name. Additive. | [optional]
**payout_type** | Option<**String**> | A pay-out's type (`PayoutType`'s words); `null` = Unspecified. A plain string, like `kind`, so a word added later never breaks a decode. Additive. | [optional]
**replaced** | Option<**bool**> | In `GET /tills/{id}/cash-movements` only, as on [`CashMovementSummaryRow`]: its amount was fixed, a newer row stands. | [optional]
**shift_id** | **uuid::Uuid** | DEPRECATED: same value as `till_id` (kept for POS v0.5.1/v0.6.0). | 
**till_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


