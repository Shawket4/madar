# CheckOutRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**accuracy_meters** | Option<**f64**> | The fix's reported accuracy, metres (CL-9). | [optional]
**client_ref** | Option<**uuid::Uuid**> | The staff app's queued op id, its idempotency key (sweep T4): a check-out sent again after its first try landed is answered with that first answer. | [optional]
**is_mock** | Option<**bool**> | The OS's mock-location marker for this fix (CL-9). | [optional]
**latitude** | Option<**f64**> |  | [optional]
**longitude** | Option<**f64**> |  | [optional]
**offline** | Option<[**models::OfflineStamp**](OfflineStamp.md)> | Set when the punch was queued offline; the server rebuilds its time (CL-11). | [optional]
**tapped_at** | Option<**String**> | The phone's own clock when the person tapped (review r3 S4). Never dates the punch: only proposed to a manager when a queued check-out after a reboot can't be placed by the server. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


