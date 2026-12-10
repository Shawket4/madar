# DiagDump

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**branch_name** | Option<**String**> |  | [optional]
**claims** | **serde_json::Value** | What the device said about itself. | 
**client_ip** | Option<**String**> |  | [optional]
**completed_at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**device_id** | Option<**uuid::Uuid**> |  | [optional]
**file_name** | **String** | The file on the API host: `<DIAG_DIR>/dumps/<file_name>` (complete dumps). | 
**id** | **uuid::Uuid** |  | 
**org_id** | **uuid::Uuid** |  | 
**org_name** | **String** |  | 
**received** | **i64** |  | 
**release** | [**models::DiagReleaseRef**](DiagReleaseRef.md) |  | 
**request_id** | **uuid::Uuid** |  | 
**sha256** | **String** |  | 
**size** | **i64** |  | 
**started_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**state** | **String** | `receiving` | `complete` | `abandoned` | `expired`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


