# ProductionBom

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**batch_cost** | Option<**i64**> |  | [optional]
**cost_missing** | **bool** |  | 
**created** | [**models::ProductionStamp**](ProductionStamp.md) |  | 
**extra_cost_per_batch** | **i64** |  | 
**id** | **uuid::Uuid** |  | 
**ingredients_cost** | Option<**i64**> |  | [optional]
**is_active** | **bool** |  | 
**lines** | [**Vec<models::ProductionBomLine>**](ProductionBomLine.md) |  | 
**note** | Option<**String**> |  | [optional]
**org_id** | **uuid::Uuid** |  | 
**output_item_id** | **uuid::Uuid** |  | 
**output_name** | **String** |  | 
**output_qty** | **f64** |  | 
**shelf_life_days** | Option<**i32**> |  | [optional]
**unit** | **String** |  | 
**version** | **i32** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


