# GoodsReceipt

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**delivery_note_ref** | Option<**String**> | The supplier's delivery note number (D2). | [optional]
**for_credit** | Option<**bool**> | A return only: true = credit note due, false = replacement goods (D2). | [optional]
**id** | **uuid::Uuid** |  | 
**is_return** | **bool** | true ⟹ a return to supplier (negative stock effect). | 
**lines** | [**Vec<models::GoodsReceiptLine>**](GoodsReceiptLine.md) |  | 
**note** | Option<**String**> |  | [optional]
**over_note** | Option<**String**> | A delivery above the ordered quantity: why it was accepted (D2). | [optional]
**po_reference** | Option<**String**> | The purchase order's own reference (D2). | [optional]
**purchase_order_id** | Option<**uuid::Uuid**> |  | [optional]
**reason** | Option<**String**> | A return only: why the goods went back (D2). | [optional]
**received_at** | **String** |  | 
**received_by** | **uuid::Uuid** |  | 
**received_by_name** | Option<**String**> |  | [optional]
**reference** | Option<**String**> |  | [optional]
**returned_from_received_at** | Option<**String**> | A return only: when the delivery it sends back was received (the earliest, when it spans several) (D2). | [optional]
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]
**supplier_name** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


