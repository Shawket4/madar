# ProductionVarianceRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**actual_qty** | **f64** |  | 
**expected_qty** | **f64** | BOM × (good + scrap) ÷ output. | 
**name** | **String** |  | 
**on_hand** | **f64** |  | 
**org_ingredient_id** | **uuid::Uuid** |  | 
**short** | **f64** |  | 
**unit** | **String** |  | 
**unit_cost** | Option<**f64**> |  | [optional]
**variance** | **f64** | actual − expected. | 
**variance_value** | Option<**i64**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


