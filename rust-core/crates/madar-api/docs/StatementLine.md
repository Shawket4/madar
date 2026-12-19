# StatementLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**balance** | **i64** |  | 
**credit** | **i64** |  | 
**date** | **String** |  | 
**debit** | **i64** |  | 
**delivered_to** | **Vec<String>** |  | 
**doc_id** | Option<**uuid::Uuid**> |  | [optional]
**kind** | [**models::LedgerKind**](LedgerKind.md) |  | 
**method** | Option<[**models::PaymentMethod**](PaymentMethod.md)> |  | [optional]
**note** | Option<**String**> |  | [optional]
**payment_id** | Option<**uuid::Uuid**> |  | [optional]
**purchase_orders** | [**Vec<models::PoRef>**](PoRef.md) |  | 
**r#ref** | **String** |  | 
**reference** | Option<**String**> |  | [optional]
**return_ref** | Option<**String**> |  | [optional]
**reverses_ref** | Option<**String**> |  | [optional]
**supplier_number** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


