# Rider

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**app** | Option<**bool**> | A phone with the riders' app is connected to them. | [optional]
**branch_id** | **uuid::Uuid** | The branch they carry for. | 
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** | `false`: stopped. A rider is never deleted: past orders name them. | 
**name** | **String** |  | 
**phone** | Option<**String**> | For the shop to call them. Nothing is ever sent to it. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


