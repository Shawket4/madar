# PhoneOrderQuoteInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**delivery_fee** | Option<**i64**> | The delivery fee, typed. Without it, the zone's. | [optional]
**items** | [**Vec<models::CartLineInput>**](CartLineInput.md) |  | 
**zone_id** | Option<**uuid::Uuid**> | The delivery zone, when the shop has zones and one was picked. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


