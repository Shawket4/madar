# CreatePurchaseOrderRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**alternative_of** | Option<**uuid::Uuid**> | Another order this one is a competing quote for: both join one group, and confirming one cancels the other drafts. Needs Suppliers and payables. | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**expected_at** | Option<**String**> |  | [optional]
**lines** | [**Vec<models::PoLineInput>**](POLineInput.md) |  | 
**note** | Option<**String**> |  | [optional]
**payment_term_id** | Option<**uuid::Uuid**> | Needs Suppliers and payables. | [optional]
**reference** | Option<**String**> |  | [optional]
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]
**supplier_ref** | Option<**String**> | The supplier's own reference. Needs Suppliers and payables. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


