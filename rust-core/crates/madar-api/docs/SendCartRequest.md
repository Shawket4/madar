# SendCartRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**cart_key** | **uuid::Uuid** |  | 
**kitchen_ref** | Option<**String**> | The order number the board calls out, when the till has one yet. | [optional]
**lines** | [**Vec<models::CartKitchenLine>**](CartKitchenLine.md) |  | 
**sent_at** | Option<**String**> | When the till sent it (RFC 3339, on the server's clock), so a send that waited in a queue is aged from then, as a replayed sale is from when it was sold; one too old to be work any more is history and does nothing. `None` reads as now. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


