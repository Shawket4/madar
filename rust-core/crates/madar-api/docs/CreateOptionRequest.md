# CreateOptionRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**is_active** | Option<**bool**> |  | [optional]
**is_default** | Option<**bool**> |  | [optional]
**name** | **String** |  | 
**name_translations** | Option<**serde_json::Value**> |  | [optional]
**price** | **i32** |  | 
**removes_ingredient_id** | Option<**uuid::Uuid**> | The ingredient this option takes out of the drink (same org). | [optional]
**replaces_ingredient_id** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


