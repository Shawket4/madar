# PhoneOrderInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address_line** | **String** | As the customer said it. | 
**branch_id** | **uuid::Uuid** |  | 
**customer_name** | **String** |  | 
**customer_phone** | **String** |  | 
**delivery_notes** | Option<**String**> |  | [optional]
**floor** | Option<**String**> |  | [optional]
**items** | [**Vec<models::CartLineInput>**](CartLineInput.md) |  | 
**landmark** | Option<**String**> |  | [optional]
**payment_method_hint** | **String** | \"cash\" | \"card\", as the customer said. | 
**place_name** | Option<**String**> |  | [optional]
**quoted_total** | Option<**i64**> | The total the teller read out. A different one now is refused (409 `DELIVERY_TOTAL_CHANGED`, with the new `total`) and nothing is saved. | [optional]
**unit_number** | Option<**String**> |  | [optional]
**zone_id** | **uuid::Uuid** | Sets the delivery fee. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


