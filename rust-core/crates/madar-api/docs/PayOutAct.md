# PayOutAct

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | **i64** | All of it, positive. As it was, when it was cancelled. | 
**cancel_reason** | Option<**String**> |  | [optional]
**cancelled** | **bool** |  | 
**cash_amount** | **i64** | What left the drawer. | 
**created_at** | **String** |  | 
**fixed** | **bool** | It has a history. | 
**id** | **uuid::Uuid** | The act. Of a cash pay-out with none of its own: its first movement. | 
**legs** | [**Vec<models::PaidLeg>**](PaidLeg.md) |  | 
**moved_by** | **uuid::Uuid** |  | 
**moved_by_name** | **String** |  | 
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**payout_item_name** | Option<**String**> |  | [optional]
**payout_type** | Option<**String**> |  | [optional]
**till_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


