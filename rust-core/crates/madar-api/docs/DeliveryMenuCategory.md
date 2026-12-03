# DeliveryMenuCategory

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**display_order** | **i32** | The dashboard's drag-and-drop position (lower first). `categories` already comes in the POS's order (madar-catalog `order`: this, then the English name, then `id`); a page shown in another language re-orders by the name it shows (madar-web `category_order`). | 
**id** | **uuid::Uuid** |  | 
**image_url** | Option<**String**> |  | [optional]
**name** | **String** |  | 
**name_translations** | **serde_json::Value** |  | 
**resolved_image** | Option<[**models::CategoryImage**](CategoryImage.md)> | The picture the category resolves to (`menu::category_image`): the shop's catalogue pick, its own upload (`image_url`), the automatic match, one of its items' pictures, or none. Additive: a page that shows only `image_url` is unchanged. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


