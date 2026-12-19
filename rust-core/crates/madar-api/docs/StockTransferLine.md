# StockTransferLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | 
**ingredient_name** | **String** |  | 
**note** | Option<**String**> |  | [optional]
**org_ingredient_id** | **uuid::Uuid** |  | 
**qty_received** | Option<**f64**> | `None` until received. | [optional]
**qty_requested** | Option<**f64**> | What was first asked for, once the source has changed `qty_sent`. | [optional]
**qty_sent** | **f64** | Asked for while `requested`, planned while `draft`, sent from dispatch on. | 
**source_on_hand** | Option<**f64**> | The source's stock, filled only while `requested` / `draft`. | [optional]
**transfer_price** | Option<**f64**> | Piastres per unit between locations (`cost_plus`), frozen at dispatch. | [optional]
**unit** | **String** |  | 
**unit_cost** | Option<**f64**> | Frozen at dispatch from the source's cost; `None` before dispatch or unknown. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


