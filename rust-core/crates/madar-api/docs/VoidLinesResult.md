# VoidLinesResult

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**act_id** | **uuid::Uuid** |  | 
**all_voided** | **bool** | Nothing is left on the sale and all of it was voided: it reads Voided. | 
**amount** | **i64** | What went back of the sale. | 
**legs** | [**Vec<models::PaidLeg>**](PaidLeg.md) |  | 
**lines** | [**Vec<models::VoidedLine>**](VoidedLine.md) |  | 
**order_id** | **uuid::Uuid** |  | 
**order_status** | **String** | `orders.status` now. A sale voided whole by its lines is `refunded` there, with `all_voided`. | 
**refundable_remaining** | **i64** |  | 
**tip_amount** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


