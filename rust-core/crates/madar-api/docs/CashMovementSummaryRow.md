# CashMovementSummaryRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | **i32** |  | 
**corrects_id** | Option<**uuid::Uuid**> |  | [optional]
**corrects_kind** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**kind** | **String** |  | 
**moved_by_name** | **String** |  | 
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> | A stock purchase's inventory item and its name (labels). Additive. | [optional]
**payout_item_name** | Option<**String**> |  | [optional]
**payout_type** | Option<**String**> | A pay-out's type (`PayoutType`'s words); `null` = Unspecified. A label: no figure of the report reads it. Additive. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


