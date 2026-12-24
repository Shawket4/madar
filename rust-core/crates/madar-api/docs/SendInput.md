# SendInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**client_ref** | **uuid::Uuid** | Idempotency key: one per tap on Send, kept across its retries. | 
**from_rider** | Option<**uuid::Uuid**> | Change the rider: whom these orders are being taken from, as the screen showed it. An order out with anybody else is refused, so a till whose screen is old never takes a bag off the wrong person. Absent: they are in the shop, or out with nobody. | [optional]
**order_ids** | **Vec<uuid::Uuid>** |  | 
**rider_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


