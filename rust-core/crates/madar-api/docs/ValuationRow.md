# ValuationRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**cost_missing** | Option<**bool**> | Some location holding the item has no known cost: `value` counts only the others (Release D: a made product is costed per location, so one costless location no longer blanks the org's figure). Older servers omit it. | [optional]
**cost_per_unit** | Option<**i64**> | Piastres per unit; `null` ⟺ unknown. | [optional]
**ingredient_name** | **String** |  | 
**on_hand** | **f64** |  | 
**org_ingredient_id** | **uuid::Uuid** |  | 
**unit** | **String** |  | 
**value** | Option<**i64**> | on_hand × cost_per_unit in piastres, summed over the locations whose cost is known; `null` when no location's cost is known. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


