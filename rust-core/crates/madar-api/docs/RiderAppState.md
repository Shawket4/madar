# RiderAppState

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_name** | **String** |  | 
**counts** | [**Vec<models::RiderAppCount>**](RiderAppCount.md) | The counts since [`counts_from`], the newest first. | 
**currency** | **String** | `EGP`. | 
**map** | Option<[**models::RiderAppMap**](RiderAppMap.md)> |  | [optional]
**methods** | [**Vec<models::RiderAppMethod>**](RiderAppMethod.md) | The ways this branch takes money. | 
**newer** | Option<**String**> | Where to get a newer app, when this one is older than Madar asks for. A rider installs it by hand, so nobody else would tell them. | [optional]
**orders** | [**Vec<models::RiderAppOrder>**](RiderAppOrder.md) | In the order they left; the cancelled ones first. | 
**rider_name** | **String** |  | 
**server_time** | **String** |  | 
**shop_lat** | Option<**f64**> | Both or neither. | [optional]
**shop_lng** | Option<**f64**> |  | [optional]
**shop_name** | **String** |  | 
**shop_phone** | Option<**String**> |  | [optional]
**timezone** | **String** | The branch's IANA zone: every time in the app is on its clock. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


