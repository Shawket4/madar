# SupplierPriceLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**created_at** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**ingredient_name** | Option<**String**> |  | [optional]
**is_active** | **bool** |  | 
**lead_days** | Option<**i32**> |  | [optional]
**min_qty** | **f64** | In the purchase unit. | 
**org_id** | **uuid::Uuid** |  | 
**org_ingredient_id** | **uuid::Uuid** |  | 
**price_exact** | **f64** | Piastres per purchase unit (8 dp). | 
**priority** | **i32** |  | 
**purchase_unit** | **String** |  | 
**supplier_code** | Option<**String**> |  | [optional]
**supplier_id** | **uuid::Uuid** |  | 
**supplier_name** | Option<**String**> |  | [optional]
**unit** | Option<**String**> | The item's stock unit. | [optional]
**units_per_purchase_unit** | **f64** | Stock units per purchase unit. | 
**updated_at** | **String** |  | 
**valid_from** | Option<**String**> |  | [optional]
**valid_to** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


