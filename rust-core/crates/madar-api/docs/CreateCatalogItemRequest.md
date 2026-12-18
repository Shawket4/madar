# CreateCatalogItemRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**category_id** | Option<**uuid::Uuid**> | Omitted ⟹ the org's `general` category. | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**cost_per_unit** | Option<**f64**> |  | [optional]
**density_g_per_ml** | Option<**f64**> |  | [optional]
**description** | Option<**String**> |  | [optional]
**name** | **String** |  | 
**pack_size** | Option<**f64**> |  | [optional]
**pack_unit** | Option<**String**> |  | [optional]
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]
**unit** | **String** |  | 
**yield_pct** | Option<**f64**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


