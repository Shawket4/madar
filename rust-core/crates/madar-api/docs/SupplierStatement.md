# SupplierStatement

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**closing_balance** | **i64** |  | 
**from** | **String** |  | 
**lines** | [**Vec<models::StatementLine>**](StatementLine.md) |  | 
**opening_balance** | **i64** |  | 
**supplier_id** | **uuid::Uuid** |  | 
**supplier_name** | **String** |  | 
**supplier_tax_id** | Option<**String**> |  | [optional]
**to** | **String** |  | 
**total_credit** | **i64** |  | 
**total_debit** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


