# CashMovementSummaryRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**act_id** | Option<**uuid::Uuid**> | The cash part of a pay-out by several ways (`…/pay-outs`), which this is the act of. Sent only then. | [optional]
**amount** | **i64** |  | 
**can_fix_amount** | Option<**bool**> | On a pay-out, in `GET /tills/{id}/report`: may THIS caller fix the amount (or cancel it), and its type and note? | [optional]
**can_fix_labels** | Option<**bool**> |  | [optional]
**cancel_reason** | Option<**String**> |  | [optional]
**cancelled** | Option<**bool**> |  | [optional]
**corrects_id** | Option<**uuid::Uuid**> |  | [optional]
**corrects_kind** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**edited** | Option<**bool**> | It has a history (`GET …/cash-movements/{id}/history`). | [optional]
**fixes_id** | Option<**uuid::Uuid**> | As on [`CashMovement`]; sent only when true of the row. | [optional]
**id** | **uuid::Uuid** |  | 
**kind** | **String** |  | 
**moved_by_name** | **String** |  | 
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> | A stock purchase's inventory item and its name (labels). Additive. | [optional]
**payout_item_name** | Option<**String**> |  | [optional]
**payout_type** | Option<**String**> | A pay-out's type (`PayoutType`'s words); `null` = Unspecified. A label: no figure of the report reads it. Additive. | [optional]
**replaced** | Option<**bool**> | Its amount was fixed: a newer row stands for it. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


