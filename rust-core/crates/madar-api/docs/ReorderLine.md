# ReorderLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | The location this line is for (the same as its group's `branch_id`), so a flat list or an export needs no group lookup. | 
**branch_name** | **String** |  | 
**covered** | **bool** | Low on the shelf, but what is on order or on the way already covers it (`suggested_qty` is 0). Only returned with `include_covered=true`. | 
**in_transit** | **f64** | Base units on the way here in dispatched transfers. | 
**ingredient_name** | **String** |  | 
**on_hand** | **f64** |  | 
**on_order** | **f64** | Base units on open purchase orders at this location (drafts and to-approve orders included). | 
**on_order_draft** | **f64** | The part of `on_order` that sits in DRAFT orders, shown apart. | 
**open_orders** | [**Vec<models::OpenOrder>**](OpenOrder.md) | The open purchase orders behind `on_order`. | 
**org_ingredient_id** | **uuid::Uuid** |  | 
**pack_size** | Option<**f64**> | Base units per pack; set together with `pack_unit`. | [optional]
**pack_unit** | Option<**String**> | The named pack the item is bought in (for example \"case\"), if any. | [optional]
**par_max** | Option<**f64**> | The order-up-to level; `null` when only a reorder point is set. | [optional]
**par_min** | **f64** | The reorder point (`par_min`) the item is at or below. | 
**suggested_packs** | Option<**f64**> | `suggested_qty / pack_size` when the item has a pack. | [optional]
**suggested_qty** | **f64** | Quantity (in base units) still to order: the shortfall to the order-up-to level after on-order and on-the-way, rounded up to whole packs. 0 when the line is `covered`. | 
**unit** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


