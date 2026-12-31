# PayOutActEdit

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**action** | **String** | `fix` | `cancel` | 
**edited_at** | **String** |  | 
**edited_by** | **uuid::Uuid** |  | 
**edited_by_name** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**new_legs** | [**Vec<models::PaidLeg>**](PaidLeg.md) | Empty when cancelled. | 
**new_note** | **String** |  | 
**new_payout_item_name** | Option<**String**> |  | [optional]
**new_payout_type** | Option<**String**> |  | [optional]
**old_legs** | [**Vec<models::PaidLeg>**](PaidLeg.md) |  | 
**old_note** | **String** |  | 
**old_payout_item_name** | Option<**String**> |  | [optional]
**old_payout_type** | Option<**String**> |  | [optional]
**reason** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


