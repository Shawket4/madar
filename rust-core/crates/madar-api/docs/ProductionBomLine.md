# ProductionBomLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | 
**is_producible** | **bool** | The input is itself a made item (a prep item). | 
**line_cost** | Option<**i64**> |  | [optional]
**name** | **String** |  | 
**org_ingredient_id** | **uuid::Uuid** |  | 
**position** | **i32** |  | 
**quantity** | **f64** | What one batch takes from stock, after yield loss. | 
**unit** | **String** |  | 
**unit_cost** | Option<**f64**> |  | [optional]
**usable_quantity** | **f64** | The amount before yield loss: what an editor shows and sends back; a line sent back unchanged keeps its `quantity`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


