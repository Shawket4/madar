# Category

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**created_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**deleted_at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**display_order** | **i32** | Drag-and-drop position (lower first); ties break on name. Set via `PUT /categories/order`. | 
**id** | **uuid::Uuid** |  | 
**image** | Option<[**models::AssetGroupRef**](AssetGroupRef.md)> | Asset refs (Track B4, §11.10); null when no asset or not attached by this endpoint. | [optional]
**image_catalog_key** | Option<**String**> | The kind of the built-in catalogue the shop pinned this category to (`PUT /categories/{id}/image`); null when it pinned none. | [optional]
**image_url** | Option<**String**> |  | [optional]
**is_active** | **bool** |  | 
**name** | **String** |  | 
**name_translations** | **serde_json::Value** |  | 
**org_id** | **uuid::Uuid** |  | 
**resolved_image** | Option<[**models::CategoryImage**](CategoryImage.md)> | The picture the category shows and why (`menu::category_image`): the shop's catalogue pick, its own upload (`image`), the automatic match, one of its items' pictures, or none. Absent from a server older than the feature. | [optional]
**updated_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


