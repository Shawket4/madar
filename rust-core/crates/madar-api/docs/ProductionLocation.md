# ProductionLocation

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**kind** | [**models::BranchKind**](BranchKind.md) | Always `factory` today; kept so a client can group locations by kind. | 
**name** | **String** |  | 
**open_orders** | **i64** | Draft + in-progress orders. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


