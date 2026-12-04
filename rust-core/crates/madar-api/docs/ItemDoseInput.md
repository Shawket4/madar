# ItemDoseInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**by_size** | **std::collections::HashMap<String, f64>** | The starting amount for each size, by the size's label. A size left out starts at the group's default. Replaces what was stored. | 
**max_by_size** | Option<**std::collections::HashMap<String, f64>**> | The most each size may be dialled to, by the size's label, inside the group's range. A size left out goes up to the group's `max`. Replaces what was stored; LEFT OUT altogether (an editor that predates it), the stored ceilings stay. A size's starting amount (its own, else the group's default) must not be above it. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


