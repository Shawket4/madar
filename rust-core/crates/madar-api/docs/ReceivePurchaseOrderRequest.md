# ReceivePurchaseOrderRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**lines** | [**Vec<models::ReceiveLineInput>**](ReceiveLineInput.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


