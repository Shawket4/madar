# TransferDifference

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**charged_to** | Option<[**models::ChargedTo**](ChargedTo.md)> |  | [optional]
**closed_at** | **String** | When the transfer was closed. | 
**closed_by_name** | Option<**String**> | Who closed the transfer (the early close, else the final receive). | [optional]
**destination_branch_id** | **uuid::Uuid** |  | 
**destination_branch_name** | **String** |  | 
**difference** | **f64** | received − sent; negative = short. | 
**follow_up_reference** | Option<**String**> |  | [optional]
**follow_up_transfer_id** | Option<**uuid::Uuid**> | The draft a `resend` made. | [optional]
**id** | **uuid::Uuid** |  | 
**ingredient_name** | **String** |  | 
**line_id** | **uuid::Uuid** |  | 
**note** | Option<**String**> |  | [optional]
**org_ingredient_id** | **uuid::Uuid** |  | 
**qty_received** | **f64** |  | 
**qty_sent** | **f64** |  | 
**reference** | **String** |  | 
**resolution** | Option<[**models::DifferenceResolution**](DifferenceResolution.md)> |  | [optional]
**resolved** | Option<[**models::TransferStamp**](TransferStamp.md)> |  | [optional]
**source_branch_id** | **uuid::Uuid** |  | 
**source_branch_name** | **String** |  | 
**state** | [**models::DifferenceState**](DifferenceState.md) |  | 
**transfer_id** | **uuid::Uuid** |  | 
**unit** | **String** |  | 
**unit_cost** | Option<**f64**> |  | [optional]
**value** | Option<**i64**> | `difference × unit_cost`, piastres; `None` when the cost is unknown. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


