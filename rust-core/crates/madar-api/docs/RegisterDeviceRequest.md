# RegisterDeviceRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**app_version** | Option<**String**> |  | [optional]
**branch_id** | **uuid::Uuid** |  | 
**code** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**kind** | [**models::DeviceKind**](DeviceKind.md) | `pos` | `kds` | `waiter` | 
**label** | Option<**String**> |  | [optional]
**platform** | Option<**String**> |  | [optional]
**stays_in_shop** | Option<**bool**> | Does it stay in the shop? Kept only until somebody has answered: a manager's correction is not undone by the next sign-in. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


