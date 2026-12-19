# ProductionOrder

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**bom_id** | **uuid::Uuid** |  | 
**bom_output_qty** | **f64** |  | 
**bom_version** | **i32** |  | 
**branch_id** | **uuid::Uuid** |  | 
**branch_name** | **String** |  | 
**cancelled** | Option<[**models::ProductionStamp**](ProductionStamp.md)> |  | [optional]
**completed** | Option<[**models::ProductionStamp**](ProductionStamp.md)> |  | [optional]
**consumed_cost** | Option<**i64**> |  | [optional]
**cost_missing** | **bool** |  | 
**created** | [**models::ProductionStamp**](ProductionStamp.md) |  | 
**due_date** | Option<**String**> |  | [optional]
**expires_on** | Option<**String**> | `made_on + shelf_life_days`. | [optional]
**extra_cost** | Option<**i64**> |  | [optional]
**extra_cost_per_batch** | **i64** |  | 
**good_qty** | Option<**f64**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**inputs** | [**Vec<models::ProductionOrderInput>**](ProductionOrderInput.md) | Empty in lists. | 
**made_on** | Option<**String**> |  | [optional]
**note** | Option<**String**> |  | [optional]
**number** | **i32** |  | 
**org_id** | **uuid::Uuid** |  | 
**output_item_id** | **uuid::Uuid** |  | 
**output_name** | **String** |  | 
**planned_batch_cost** | Option<**i64**> | Open orders: Σ expected × current cost + extra × planned ÷ output; frozen once done. | [optional]
**planned_qty** | **f64** |  | 
**reference** | **String** | `PR-14`. | 
**scrap_qty** | Option<**f64**> |  | [optional]
**scrap_rate** | Option<**f64**> | scrap ÷ (good + scrap). | [optional]
**shortfall_of** | Option<**uuid::Uuid**> | The order this one was opened for after a short completion. | [optional]
**started** | Option<[**models::ProductionStamp**](ProductionStamp.md)> |  | [optional]
**status** | [**models::ProductionOrderStatus**](ProductionOrderStatus.md) |  | 
**total_cost** | Option<**i64**> |  | [optional]
**unit** | **String** |  | 
**unit_cost** | Option<**f64**> |  | [optional]
**void_note** | Option<**String**> |  | [optional]
**void_until** | Option<**String**> | Completed + 24 h (done orders only). | [optional]
**voided** | Option<[**models::ProductionStamp**](ProductionStamp.md)> |  | [optional]
**yield_ratio** | Option<**f64**> | good ÷ planned. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


