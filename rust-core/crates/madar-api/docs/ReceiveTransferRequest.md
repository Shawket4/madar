# ReceiveTransferRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | The client's id for this receipt, so a retry is not counted twice. | [optional]
**close** | Option<**bool**> | `None` = `true` = today: this receipt closes the transfer. `false` leaves it open for another receipt (needs partial receipts on). | [optional]
**lines** | [**Vec<models::ReceiveTransferLine>**](ReceiveTransferLine.md) |  | 
**note** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


