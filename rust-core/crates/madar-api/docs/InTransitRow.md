# InTransitRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**age_minutes** | **i64** |  | 
**destination_branch_id** | **uuid::Uuid** |  | 
**destination_branch_name** | **String** |  | 
**dispatched_at** | **String** |  | 
**expected_at** | Option<**String**> |  | [optional]
**ingredient_name** | **String** |  | 
**line_id** | **uuid::Uuid** |  | 
**org_ingredient_id** | **uuid::Uuid** |  | 
**overdue** | **bool** | Older than the org's overdue hours, or past `expected_at`. | 
**qty_open** | **f64** | Sent − received so far, 0 or more. | 
**qty_received** | **f64** |  | 
**qty_sent** | **f64** |  | 
**reference** | **String** |  | 
**source_branch_id** | **uuid::Uuid** |  | 
**source_branch_name** | **String** |  | 
**transfer_id** | **uuid::Uuid** |  | 
**unit** | **String** |  | 
**unit_cost** | Option<**f64**> |  | [optional]
**value** | Option<**i64**> | `qty_open × unit_cost`, piastres; `None` when the cost is unknown. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


