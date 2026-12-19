# ProductionPreview

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**consumed_cost** | Option<**i64**> |  | [optional]
**cost_missing** | **bool** |  | 
**extra_cost** | **i64** |  | 
**good_qty** | **f64** |  | 
**inputs** | [**Vec<models::ProductionVarianceRow>**](ProductionVarianceRow.md) |  | 
**planned_qty** | **f64** |  | 
**planned_unit_cost** | Option<**f64**> | Planned batch cost ÷ planned. | [optional]
**scrap_qty** | **f64** |  | 
**scrap_rate** | **f64** |  | 
**shortfall_qty** | **f64** | `max(0, planned − good − scrap)`. | 
**total_cost** | Option<**i64**> |  | [optional]
**unit_cost** | Option<**f64**> |  | [optional]
**warnings** | [**Vec<models::ProductionWarning>**](ProductionWarning.md) |  | 
**yield_ratio** | **f64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


