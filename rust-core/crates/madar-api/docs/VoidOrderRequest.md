# VoidOrderRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**live_approval** | Option<[**models::ReplayApproval**](ReplayApproval.md)> | A manager's on-the-spot unlock for a void the teller's own limits do not allow (someone else's sale, or one older than their window). Additive: an older till never sends it and is refused exactly as before. | [optional]
**note** | Option<**String**> | Free-text explanation. Required when `reason` is \"other\". | [optional]
**reason** | **String** |  | 
**restore_inventory** | Option<**bool**> | Ignored: a void always puts the sale's stock back. Kept so older tills that still send it are read, not refused. | [optional]
**void_id** | Option<**uuid::Uuid**> | This void's own id, made once when it is asked for and the same if it is sent again. In a branch with a hub, a void of the same sale with another id (a till's, done before it heard of this one) gave the money back too, and is booked and told. Left out: the server names it. | [optional]
**voided_at** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


