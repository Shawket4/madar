# UnpostedDocument

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**attempts** | **i32** | How many times it tried. | 
**branch_id** | Option<**uuid::Uuid**> | The location. | [optional]
**branch_name** | Option<**String**> | The location's name. | [optional]
**business_date** | Option<**String**> | The business date. | [optional]
**first_seen_at** | **String** | When the poster first saw it. | 
**last_checked_at** | **String** | When it last tried. | 
**reason_code** | **String** | `ACC_MAPPING_MISSING`, `ACC_ACCOUNT_ARCHIVED` or `ACC_RULE_FAILED`. | 
**reason_vars** | **serde_json::Value** | The reason's variables (`{role, ref}`...). | 
**source_id** | **uuid::Uuid** | The source document or day stream. | 
**source_ref** | **String** | Its display reference. | 
**source_type** | [**models::SourceType**](SourceType.md) | The source type. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


