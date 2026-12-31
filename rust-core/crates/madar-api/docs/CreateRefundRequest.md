# CreateRefundRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | **i64** | Minor units, > 0. Together with every refund already on the order it may not exceed `orders.total_amount`. | 
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key. A retried request or a replayed offline queue carrying the same key gets the original refund back instead of handing the money out again. | [optional]
**device_id** | Option<**uuid::Uuid**> | The device issuing the refund (else the `X-Madar-Device` header). | [optional]
**issued_at** | Option<**String**> | When the refund was issued. Omit for live requests — the server stamps `now()`. An offline till sends the real time; future values are rejected. | [optional]
**legs** | Option<[**Vec<models::MoneyLeg>**](MoneyLeg.md)> | The ways it goes back, when they are several: one act, together `amount`. `method` is then the first of them. Its `client_ref` is the act. | [optional]
**lines** | Option<[**Vec<models::RefundLineInput>**](RefundLineInput.md)> |  | [optional]
**live_approval** | Option<[**models::ReplayApproval**](ReplayApproval.md)> | A manager's on-the-spot unlock for a refund over the issuer's own `max_amount` (the teller default is 0, so every refund asks). Additive. | [optional]
**method** | **String** | How the money went back — a name from the org's payment-method vocabulary. One tender per refund; a split is two refunds. | 
**note** | Option<**String**> | Free-text explanation. Required when `reason` is `other`. | [optional]
**order_id** | **uuid::Uuid** | The settled sale the money goes back against. | 
**payment_id** | Option<**uuid::Uuid**> | The payment it gives back, by its own id: a bill paid twice has more than one. Read in a branch with a hub only. | [optional]
**reason** | [**models::RefundReason**](RefundReason.md) |  | 
**till_id** | Option<**uuid::Uuid**> | The shift whose drawer the money leaves. Omit for a live request and the actor's own open shift at the order's branch is used; a replayed offline refund must name the shift it was issued in, the way a queued sale does. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


