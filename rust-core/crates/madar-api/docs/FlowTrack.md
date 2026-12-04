# FlowTrack

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_name** | **String** |  | 
**now** | **chrono::DateTime<chrono::FixedOffset>** | The server's clock for this answer. | 
**order_number** | Option<**i32**> |  | [optional]
**order_ref** | Option<**String**> |  | [optional]
**shop_name** | **String** |  | 
**timezone** | **String** | The branch's effective time zone (IANA name): the page shows every time on the shop's clock, never the phone's. | 
**units** | [**Vec<models::FlowTrackUnit>**](FlowTrackUnit.md) | The order's units, oldest first (one for a counter sale; one per fired round for a dine-in bill). | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


