# OpenOrder

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | 
**quantity** | **f64** | Base units this order still owes for the ingredient. | 
**reference** | Option<**String**> | The order's reference, when it has one. | [optional]
**status** | **String** | `draft`, `to_approve`, `ordered` or `partially_received`. | 
**supplier_name** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


