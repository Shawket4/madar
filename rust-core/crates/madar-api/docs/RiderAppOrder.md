# RiderAppOrder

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
**door** | Option<[**models::RiderDoorWord**](RiderDoorWord.md)> | Their word about this trip, as the server has it. | [optional]
**door_at** | Option<**String**> |  | [optional]
**door_n** | Option<**i64**> | How many words about this trip the shop has had, one taken back included. | [optional]
**out_at** | **String** | When it left the shop: the trip's name. | 
**prepaid** | Option<**String**> | Paid before it left, by this method. | [optional]
**said** | Option<**String**> | How the customer said they would pay, by the method's name. | [optional]
**total** | **i64** | The bill, delivery included, paid already or not. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


