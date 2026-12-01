# RecipeCardRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**cells** | [**Vec<models::RecipeCardCell>**](RecipeCardCell.md) | One per entry of `sizes`, in the same order. | 
**ingredient_id** | **uuid::Uuid** |  | 
**ingredient_name** | **String** |  | 
**source** | **String** | `own` (typed on the item), `linked` (the item it follows), `base` (a recipe base) or `rule` (a packaging rule). | 
**unit** | **String** | The base unit the amounts are in (`g`, `ml`, `pcs`, …). | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


