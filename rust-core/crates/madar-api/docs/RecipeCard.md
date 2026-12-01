# RecipeCard

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**category_id** | Option<**uuid::Uuid**> | `null` when the item has no (live) category. | [optional]
**follows_item_name** | Option<**String**> | A linked copy: the name of the item whose recipe it follows. | [optional]
**is_active** | **bool** |  | 
**menu_item_id** | **uuid::Uuid** |  | 
**name** | **String** |  | 
**name_translations** | Option<**serde_json::Value**> |  | 
**rows** | [**Vec<models::RecipeCardRow>**](RecipeCardRow.md) | Empty when the item has no recipe yet. | 
**sizes** | [**Vec<models::RecipeCardSize>**](RecipeCardSize.md) |  | 
**steps** | [**Vec<models::RecipeCardStep>**](RecipeCardStep.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


