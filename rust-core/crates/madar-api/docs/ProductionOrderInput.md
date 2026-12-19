# ProductionOrderInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**actual_qty** | **f64** |  | 
**bom_qty** | Option<**f64**> | The BOM line per batch, frozen on the order; `None` on an added input. | [optional]
**expected_qty** | **f64** |  | 
**from_bom** | **bool** |  | 
**id** | **uuid::Uuid** |  | 
**name** | **String** |  | 
**on_hand** | Option<**f64**> | At the location, while the order is open. | [optional]
**org_ingredient_id** | **uuid::Uuid** |  | 
**short** | Option<**f64**> | `max(0, actual − on_hand)`, while open. | [optional]
**unit** | **String** |  | 
**unit_cost** | Option<**f64**> | Current while open; frozen once done. | [optional]
**value** | Option<**i64**> | `actual × unit_cost`, piastres. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


