# CreateCombinedCategoryRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | Omit for the organization's; name a branch for one of its own. | [optional]
**category_ids** | Option<**Vec<uuid::Uuid>**> | The member categories, in order. | [optional]
**image_catalog_key** | Option<**String**> | A key of the built-in catalogue of category pictures, if one is picked. | [optional]
**name** | **String** |  | 
**name_translations** | Option<**serde_json::Value**> |  | [optional]
**org_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


