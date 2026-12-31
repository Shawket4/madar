# VoidPreview

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | **i64** |  | 
**legs** | [**Vec<models::MoneyLeg>**](MoneyLeg.md) | The way the guest paid: what the sheet starts with. | 
**lines** | [**Vec<models::VoidableLine>**](VoidableLine.md) |  | 
**sale_till_open** | **bool** |  | 
**tills** | [**Vec<models::VoidTill>**](VoidTill.md) | The branch's open drawers the money may leave. | 
**tip_amount** | **i64** |  | 
**whole** | **bool** | Nothing would be left on the sale. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


