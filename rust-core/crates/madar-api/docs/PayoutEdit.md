# PayoutEdit

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**action** | **String** | `fix` | `cancel` | 
**edited_at** | **String** |  | 
**edited_by** | **uuid::Uuid** |  | 
**edited_by_name** | **String** |  | 
**from_movement_id** | **uuid::Uuid** | The pay-out as it was, and the one that stands after it: the same unless the amount changed. | 
**id** | **uuid::Uuid** |  | 
**new_amount** | **i64** | 0 when cancelled. | 
**new_note** | **String** |  | 
**new_payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**new_payout_item_name** | Option<**String**> |  | [optional]
**new_payout_type** | Option<**String**> |  | [optional]
**old_amount** | **i64** |  | 
**old_note** | **String** |  | 
**old_payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**old_payout_item_name** | Option<**String**> |  | [optional]
**old_payout_type** | Option<**String**> |  | [optional]
**reason** | Option<**String**> | Why it was cancelled. | [optional]
**to_movement_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


