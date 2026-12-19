# DocMatchLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**bill_line_total** | **i64** |  | 
**bill_unit_price** | **f64** |  | 
**billed_qty** | **f64** | All non-cancelled documents including this one, net of debit notes. | 
**doc_line_id** | **uuid::Uuid** |  | 
**item_name** | **String** |  | 
**ordered_qty** | **f64** |  | 
**po_line_total** | **i64** |  | 
**po_unit_price** | **f64** |  | 
**purchase_order_id** | **uuid::Uuid** |  | 
**purchase_order_line_id** | **uuid::Uuid** |  | 
**purchase_unit** | **String** |  | 
**receipt_line_total** | Option<**i64**> |  | [optional]
**receipt_unit_price** | Option<**f64**> |  | [optional]
**received_qty** | **f64** |  | 
**returned_qty** | **f64** |  | 
**to_bill_qty** | **f64** |  | 
**warnings** | [**Vec<models::MatchWarning>**](MatchWarning.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


