# LedgerRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_name** | Option<**String**> |  | [optional]
**category** | [**models::LedgerCategory**](LedgerCategory.md) |  | 
**credit** | **i64** |  | 
**date** | **String** |  | 
**debit** | **i64** |  | 
**kind** | [**models::LedgerKind**](LedgerKind.md) |  | 
**method** | Option<[**models::PaymentMethod**](PaymentMethod.md)> |  | [optional]
**note** | Option<**String**> |  | [optional]
**r#ref** | **String** |  | 
**reference** | Option<**String**> |  | [optional]
**subtotal** | **i64** |  | 
**supplier_id** | **uuid::Uuid** |  | 
**supplier_name** | **String** |  | 
**supplier_number** | Option<**String**> |  | [optional]
**supplier_tax_id** | Option<**String**> |  | [optional]
**vat** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


