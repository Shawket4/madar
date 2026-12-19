# PpvRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**bill_unit_price** | **f64** |  | 
**doc_date** | **String** |  | 
**doc_id** | **uuid::Uuid** |  | 
**item_name** | **String** |  | 
**po_unit_price** | **f64** |  | 
**purchase_order_line_id** | **uuid::Uuid** |  | 
**purchase_unit** | **String** |  | 
**quantity** | **f64** |  | 
**receipt_unit_price** | Option<**f64**> |  | [optional]
**r#ref** | **String** |  | 
**supplier_name** | **String** |  | 
**variance** | **i64** | Bill subtotal minus quantity times the receipt price, else the PO price. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


