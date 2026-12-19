# ProductionPlanRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**batch_qty** | **f64** |  | 
**batches** | **i32** |  | 
**bom_id** | **uuid::Uuid** |  | 
**bom_version** | **i32** |  | 
**name** | **String** |  | 
**need** | **f64** |  | 
**on_hand** | **f64** |  | 
**open_requests** | **f64** |  | 
**output_item_id** | **uuid::Uuid** |  | 
**par_max** | Option<**f64**> |  | [optional]
**par_min** | **f64** |  | 
**planned** | **f64** |  | 
**shortages** | [**Vec<models::PlanShort>**](PlanShort.md) |  | 
**suggested** | **f64** |  | 
**unit** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


