# ServeShare

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**delivery_fee** | **i64** |  | 
**discount** | **i64** |  | 
**name** | Option<**String**> | The person's name; `null` when they are gone. | [optional]
**person** | **uuid::Uuid** |  | 
**refunded** | **i64** | Their part of the money refunded against the sale so far. | 
**service_charge** | **i64** |  | 
**subtotal** | **i64** |  | 
**tax** | **i64** |  | 
**tip** | **i64** | Their part of `tip_amount`. | 
**total** | **i64** | Their part of `total_amount`. | 
**units** | **i64** | The units they served. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


