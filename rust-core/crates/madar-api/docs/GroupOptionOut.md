# GroupOptionOut

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**is_default** | **bool** |  | 
**name** | **String** |  | 
**name_translations** | Option<**serde_json::Value**> |  | 
**price** | **i32** |  | 
**recipe** | Option<[**Vec<models::GroupOptionRecipeLine>**](GroupOptionRecipeLine.md)> | The option's recipe lines (base unit), ordered by ingredient name. | [optional]
**removes_ingredient_id** | Option<**uuid::Uuid**> | The ingredient picking this option takes out of the drink (\"Without cashews\"): the item's own recipe lines of it are not deducted. | [optional]
**replaces_ingredient_id** | Option<**uuid::Uuid**> |  | [optional]
**sort** | **i32** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


