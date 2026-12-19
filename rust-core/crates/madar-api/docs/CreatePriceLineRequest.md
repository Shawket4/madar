# CreatePriceLineRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | Makes a retried create idempotent. | [optional]
**lead_days** | Option<**i32**> |  | [optional]
**min_qty** | Option<**f64**> | Default 0. | [optional]
**org_ingredient_id** | **uuid::Uuid** |  | 
**price_exact** | **f64** | Piastres per purchase unit. | 
**priority** | Option<**i32**> | Default 1. | [optional]
**purchase_unit** | **String** |  | 
**supplier_code** | Option<**String**> |  | [optional]
**supplier_id** | **uuid::Uuid** |  | 
**units_per_purchase_unit** | Option<**f64**> | The server derives it for a known unit, or from the item's pack, as a PO line does. | [optional]
**valid_from** | Option<**String**> |  | [optional]
**valid_to** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


