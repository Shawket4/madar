# CreateReturnRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**for_credit** | Option<**bool**> | D2: true = the supplier owes a credit (a debit note is drafted), false = a replacement is owed. Default true when lines name receipt lines. | [optional]
**lines** | [**Vec<models::ReturnLineInput>**](ReturnLineInput.md) |  | 
**note** | Option<**String**> |  | [optional]
**purchase_order_id** | Option<**uuid::Uuid**> |  | [optional]
**reason** | Option<**String**> | D2: why the goods went back. | [optional]
**reference** | Option<**String**> |  | [optional]
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


