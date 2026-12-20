# RiderOrder

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**area** | Option<**String**> | The zone's name: all an offer says about where. | [optional]
**branch_id** | **uuid::Uuid** |  | 
**customer** | Option<[**models::RiderCustomer**](RiderCustomer.md)> |  | [optional]
**distance_meters** | Option<**i32**> |  | [optional]
**done_at** | Option<**String**> | Delivered or brought back. | [optional]
**expires_at** | **String** |  | 
**fail_reason** | Option<[**models::FailReason**](FailReason.md)> |  | [optional]
**fee** | **i64** |  | 
**id** | **uuid::Uuid** | The assignment's id: every act names it. | 
**lines** | [**Vec<models::RiderLine>**](RiderLine.md) |  | 
**order_ref** | **String** |  | 
**pay** | Option<**i64**> | What this delivery earns; `None` when the business set no rule. | [optional]
**payment_hint** | Option<**String**> | What the customer said they would pay with; `None` when they did not. | [optional]
**ready** | **bool** | The shop has packed it. | 
**source** | **String** | `phone` (written by the till) or `online`. | 
**status** | [**models::AssignmentStatus**](AssignmentStatus.md) |  | 
**total** | **i64** | What the customer owes in all. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


