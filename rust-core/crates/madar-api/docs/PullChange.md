# PullChange

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**data** | **serde_json::Value** | The row as it is now; null for a deletion. In a branch whose hub is on, a deleted `open_ticket` says what became of the bill: `status` (`settled` | `voided`), its keys, when and by whom, and its payments. | 
**id** | **uuid::Uuid** |  | 
**op** | **String** | `upsert` | `delete`. | 
**seq** | **i64** |  | 
**r#type** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


