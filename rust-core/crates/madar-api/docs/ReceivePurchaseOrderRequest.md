# ReceivePurchaseOrderRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**delivery_note_ref** | Option<**String**> | The supplier's delivery note number. | [optional]
**lines** | [**Vec<models::ReceiveLineInput>**](ReceiveLineInput.md) |  | 
**over_note** | Option<**String**> | Why an over-delivery is accepted (required with `accept_over`). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


