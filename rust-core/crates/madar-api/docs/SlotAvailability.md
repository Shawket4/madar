# SlotAvailability

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**available** | **bool** |  | 
**ends_at** | **String** |  | 
**starts_at** | **String** |  | 
**table_ids** | **Vec<uuid::Uuid>** | The tables the auto-assigner would pick (host view only; empty when unavailable). | 
**tables_unconfirmed** | Option<**bool**> | The pick is two tables the branch has not said can be pushed together (it lists none on its floor plan): look before promising it. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


