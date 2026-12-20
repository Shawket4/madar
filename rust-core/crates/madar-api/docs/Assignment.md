# Assignment

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**cash** | **bool** | The customer said cash, so the rider brings it back. | 
**collect** | **i64** | What the customer pays at the door: the order's total. | 
**delivered_at** | Option<**String**> |  | [optional]
**delivery_order_id** | **uuid::Uuid** |  | 
**expires_at** | **String** | After this an unanswered offer is over. | 
**fail_reason** | Option<[**models::FailReason**](FailReason.md)> |  | [optional]
**id** | **uuid::Uuid** |  | 
**offered_at** | **String** |  | 
**pay** | Option<**i64**> | What this delivery earns the rider; `None` when no rule says. | [optional]
**rider_id** | **uuid::Uuid** |  | 
**rider_name** | **String** |  | 
**rider_phone** | **String** |  | 
**status** | [**models::AssignmentStatus**](AssignmentStatus.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


