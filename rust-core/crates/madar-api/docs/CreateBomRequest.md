# CreateBomRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> |  | [optional]
**extra_cost_per_batch** | Option<**i64**> | Piastres per batch; absent = 0. | [optional]
**lines** | [**Vec<models::BomLineInput>**](BomLineInput.md) |  | 
**note** | Option<**String**> |  | [optional]
**output_item_id** | **uuid::Uuid** |  | 
**output_qty** | **f64** |  | 
**shelf_life_days** | Option<**i32**> | `null` clears the item's shelf life; absent leaves it. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


