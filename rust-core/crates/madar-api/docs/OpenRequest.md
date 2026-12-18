# OpenRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | Required for `branch`; for `device`, taken from the device. | [optional]
**device_id** | Option<**uuid::Uuid**> | Required for `device`. | [optional]
**minutes** | Option<**i64**> | 5 to 120; default 30. | [optional]
**mode** | **String** | `device` (only this device, which must prove itself) | `branch` (a device of this branch) | `anyone` (any genuine build). | 
**note** | Option<**String**> |  | [optional]
**org_id** | **uuid::Uuid** | Where a dump that fills it is filed. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


