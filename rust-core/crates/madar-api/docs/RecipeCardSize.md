# RecipeCardSize

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**base_name** | Option<**String**> | The recipe base this size expands, if any. | [optional]
**cost_incomplete** | **bool** |  | 
**cost_piastres** | Option<**i64**> | The recipe's cost in piastres; `null` when there is no recipe or no line is costed. With `cost_incomplete` it is the sum of the known lines. | [optional]
**food_cost_pct** | Option<**f64**> | `cost / price` as a fraction (0–1), only for a complete cost and a price above 0. | [optional]
**is_active** | **bool** |  | 
**label** | **String** | `one_size` for a single-price item. | 
**margin_pct** | Option<**f64**> | `(price − cost) / price` as a fraction, on the same terms. | [optional]
**price** | **i32** | The org's price, in piastres. | 
**size_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


