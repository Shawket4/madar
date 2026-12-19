# OrderHistorySummary

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address_line** | Option<**String**> |  | [optional]
**branch_id** | **uuid::Uuid** |  | 
**branch_name** | **String** |  | 
**channel** | **String** |  | 
**created_at** | **String** |  | 
**customer_lat** | Option<**f64**> |  | [optional]
**customer_lng** | Option<**f64**> |  | [optional]
**customer_name** | **String** |  | 
**delivery_fee** | **i64** |  | 
**delivery_ref** | Option<**String**> |  | [optional]
**discount_amount** | **i64** |  | 
**id** | **uuid::Uuid** |  | 
**items** | Option<**serde_json::Value**> | Frozen cart snapshot: the items at the time of the order (for display). | 
**place_name** | Option<**String**> |  | [optional]
**status** | **String** |  | 
**subtotal** | **i64** |  | 
**tax_amount** | **i64** | Tax as frozen at intake: inside `total` when `tax_inclusive`, added to it otherwise. | 
**tax_inclusive** | **bool** |  | 
**total** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


