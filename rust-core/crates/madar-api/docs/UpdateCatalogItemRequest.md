# UpdateCatalogItemRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**category_id** | Option<**uuid::Uuid**> |  | [optional]
**cost_per_unit** | Option<**f64**> |  | [optional]
**density_g_per_ml** | Option<**f64**> |  | [optional]
**description** | Option<**String**> |  | [optional]
**is_active** | Option<**bool**> |  | [optional]
**name** | Option<**String**> |  | [optional]
**null_clears** | Option<**bool**> | `true`: an explicit `null` below empties that field. Without it a `null` changes nothing, because older dashboards send one for every blank box. A field left out never changes. | [optional]
**pack_size** | Option<**f64**> |  | [optional]
**pack_unit** | Option<**String**> |  | [optional]
**supplier_id** | Option<**uuid::Uuid**> | Set/replace the default supplier (omitted = unchanged). | [optional]
**unit** | Option<**String**> |  | [optional]
**yield_pct** | Option<**f64**> | Emptied = 100%: recipes are rebased as for any other change. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


