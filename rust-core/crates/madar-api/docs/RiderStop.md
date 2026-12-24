# RiderStop

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**cancelled** | **bool** | The shop cancelled it after it left: bring it back. | 
**collect** | **i64** | What to take at the door, delivery included. Zero: already paid. | 
**customer** | Option<[**models::RiderStopCustomer**](RiderStopCustomer.md)> | Who and where, while there is a door to find: `null` once it is cancelled, and on an order that left more than a day ago. | [optional]
**lines** | [**Vec<models::RiderStopLine>**](RiderStopLine.md) |  | 
**number** | **String** | The number on the bag ([`crate::carry::bag_number`]). | 
**order_id** | **uuid::Uuid** |  | 
**pays_by** | Option<[**models::RiderStopPay**](RiderStopPay.md)> | How it was paid already, or how the customer said they would pay. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


