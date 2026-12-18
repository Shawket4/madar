# BranchDoseStops

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**drinks_with_own** | **i64** | Drinks with a list of their own for this group: theirs wins at every branch, this one too. | 
**group_id** | **uuid::Uuid** |  | 
**group_name** | **String** |  | 
**rule** | [**models::GroupAmount**](GroupAmount.md) | The group's rule, with the organisation's stops. | 
**stops** | [**Vec<models::DoseStop>**](DoseStop.md) | What this branch's dials show for a drink with no list of its own: the branch's list, else the organisation's. | 
**stops_source** | **String** | Where `stops` come from: `branch`, `organisation` or `none`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


