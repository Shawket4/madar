# ReorderSuggestion

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | The location (branch, warehouse or factory) the lines are for. | 
**branch_kind** | **String** | `branch`, `warehouse` or `factory` (a factory is its own kind and buys like a warehouse, RELEASE-D §5.1b). | 
**branch_name** | **String** |  | 
**lines** | [**Vec<models::ReorderLine>**](ReorderLine.md) |  | 
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]
**supplier_name** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


