# HandInInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**back** | Option<**Vec<uuid::Uuid>**> | Not delivered, and back at the shop. | [optional]
**cash_counted** | **i64** | The cash taken. More than expected is refused: one of these was paid in cash after all, or it is the rider's change. | 
**cash_expected** | **i64** | The cash the till showed for these lines. Another figure on the server is refused, never booked as a shortage. | 
**client_ref** | **uuid::Uuid** | Idempotency key: one per count, kept until it is answered. It becomes the hand-in's id. | 
**lines** | Option<[**Vec<models::HandInLine>**](HandInLine.md)> | Delivered. | [optional]
**rider_id** | **uuid::Uuid** |  | 
**short_reason** | Option<[**models::ShortReason**](ShortReason.md)> | Needed when the cash is short. | [optional]
**till_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


