# MethodPayoutRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**act_id** | **uuid::Uuid** |  | 
**amount** | **i64** |  | 
**can_fix_amount** | Option<**bool**> |  | [optional]
**can_fix_labels** | Option<**bool**> |  | [optional]
**cancel_reason** | Option<**String**> |  | [optional]
**cancelled** | Option<**bool**> |  | [optional]
**corrects_id** | Option<**uuid::Uuid**> |  | [optional]
**created_at** | **String** |  | 
**edited** | Option<**bool**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**kind** | **String** | `pay_out` | `correction` | 
**method** | **String** |  | 
**moved_by** | **uuid::Uuid** |  | 
**moved_by_name** | **String** |  | 
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**payout_item_name** | Option<**String**> |  | [optional]
**payout_type** | Option<**String**> |  | [optional]
**replaced** | Option<**bool**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


