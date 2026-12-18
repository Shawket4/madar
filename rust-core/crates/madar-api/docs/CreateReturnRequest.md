# CreateReturnRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**lines** | [**Vec<models::ReturnLineInput>**](ReturnLineInput.md) |  | 
**note** | Option<**String**> |  | [optional]
**purchase_order_id** | Option<**uuid::Uuid**> |  | [optional]
**reference** | Option<**String**> |  | [optional]
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


