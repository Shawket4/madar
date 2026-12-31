# RefundIssued

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**act_id** | Option<**uuid::Uuid**> | What went back at one time, by several ways or as a void: the rows of it share this. Sent only then. | [optional]
**amount** | **i64** |  | 
**branch_id** | **uuid::Uuid** |  | 
**client_ref** | Option<**uuid::Uuid**> |  | [optional]
**created_at** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**is_cash** | **bool** | Whether `method` meant cash when the refund was issued. Snapshotted. | 
**issued_at** | **String** |  | 
**issued_by** | **uuid::Uuid** |  | 
**issued_by_name** | **String** |  | 
**kind** | Option<**String**> | `void`: items of the sale were voided, not refunded. Sent only then. | [optional]
**method** | **String** |  | 
**note** | Option<**String**> |  | [optional]
**order_id** | **uuid::Uuid** |  | 
**reason** | **String** | One of the [`RefundReason`] spellings. | 
**service_charge_amount** | Option<**i64**> | How much of `amount` was service charge, the same way. Additive. | [optional]
**shift_id** | **uuid::Uuid** | DEPRECATED: same value as `till_id`. | 
**tax_amount** | Option<**i64**> | How much of `amount` was tax, taken back pro rata of the order's own tax (filled by the database, cumulatively across the order's refunds, so a full refund takes back exactly the order's tax). Additive. | [optional]
**till_id** | **uuid::Uuid** | The shift the refund was ISSUED in — the drawer the money left. Not necessarily the till the order was sold in. | 
**tip_amount** | Option<**i64**> | The guest's tip in `amount`. Sent only when some went back. | [optional]
**lines** | [**Vec<models::RefundLine>**](RefundLine.md) |  | 
**refund_count** | **i64** |  | 
**refunded_amount** | **i64** |  | 
**refunded_cash** | **i64** | The cash slice of `refunded_amount` — what left a drawer. | 
**legs** | Option<[**Vec<models::PaidLeg>**](PaidLeg.md)> | Every way it went back, when they were several; `amount` above is then the first one's. | [optional]
**order_status** | **String** | `orders.status` after this refund — `refunded` only when the cumulative amount reached the total (the trigger's rule, not this module's). | 
**refundable_remaining** | **i64** | `total_amount − refunded_amount`: what may still be returned. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


