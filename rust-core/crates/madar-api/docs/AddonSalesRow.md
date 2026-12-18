# AddonSalesRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**addon_item_id** | **uuid::Uuid** |  | 
**addon_name** | **String** |  | 
**addon_name_translations** | **serde_json::Value** |  | 
**addon_type** | **String** |  | 
**dose_decimals** | Option<**i32**> | DOSE rows only: the group's decimals (a tick is 10^-decimals of the unit). | [optional]
**dose_ticks** | Option<**i64**> | DOSE rows only: the total amount dialled over every unit sold, in the group's ticks (amount x 10^`dose_decimals`). Every amount of one dose option merges into one row. | [optional]
**dose_unit** | Option<**String**> | DOSE rows only: the group's unit word (\"g\", \"ml\"). | [optional]
**dose_unit_ar** | Option<**String**> | DOSE rows only: the unit's Arabic word, when the group sets one. | [optional]
**group_id** | Option<**uuid::Uuid**> | The choice (modifier group) the row was sold under: the group recorded on the sale, else the option's current group. Null for an option deleted before choices were recorded: the row stays name-only. | [optional]
**group_name** | Option<**String**> | That group's current name. | [optional]
**group_name_translations** | Option<**serde_json::Value**> | That group's current name in each language. | [optional]
**quantity_sold** | **i64** | How many were sold, per unit: a line of 3 lattes with the add-on once counts 3 (each add-on row × its line's quantity), like `revenue`. | 
**revenue** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


