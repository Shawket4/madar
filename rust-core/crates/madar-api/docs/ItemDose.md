# ItemDose

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**by_size** | **std::collections::HashMap<String, f64>** | The starting amount for a size, by the size's label. A size not named starts at the rule's default. | 
**doubles_up** | **bool** | The drink's own recipe already holds an ingredient of the kind the dose deducts (its coffee): selling a dose would deduct it twice. Take it out of the recipe. | 
**group_id** | **uuid::Uuid** |  | 
**group_name** | **String** |  | 
**max_by_size** | **std::collections::HashMap<String, f64>** | The most a size may be dialled to, by the size's label, where it has a ceiling of its own under the rule's `max`. A size not named goes up to the rule's `max`. | 
**option_id** | Option<**uuid::Uuid**> | The option the dose sells: one unit of it is what one unit of the dose deducts. Absent when the group has no live option yet (nothing can be sold or deducted until it has one with a recipe). | [optional]
**option_name** | Option<**String**> |  | [optional]
**rule** | [**models::GroupAmount**](GroupAmount.md) |  | 
**stops** | Option<[**Vec<models::DoseStop>**](DoseStop.md)> | The named stops this drink's dial shows wherever a branch has no list of its own: the drink's own list, else the organisation's (`rule.stops`). Always answered by this server; optional in the schema so a client still reads a server that predates named stops. | [optional]
**stops_source** | Option<**String**> | Where `stops` come from: `drink` (its own list, which also wins over any branch's), `organisation`, or `none`. Always answered by this server; optional in the schema, like `stops`. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


