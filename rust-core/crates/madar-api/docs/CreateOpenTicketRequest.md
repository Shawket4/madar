# CreateOpenTicketRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**booking_id** | Option<**uuid::Uuid**> | The booking this party arrived under: the ticket links to it and the booking moves to `seated` in the same transaction. | [optional]
**branch_id** | **uuid::Uuid** |  | 
**customer_id** | Option<**uuid::Uuid**> | The customer this bill is for, when the waiter picked one. Honoured when the actor holds `customers.attach`; a merged id resolves and an unknown one is ignored — a bill is never refused over its customer. Absent, a bill opened for a booking takes the booking's customer. | [optional]
**customer_name** | Option<**String**> |  | [optional]
**discount_id** | Option<**uuid::Uuid**> | Optional discount the waiter applied at order time (overridable at settle). | [optional]
**discount_type** | Option<**String**> |  | [optional]
**discount_value** | Option<**f64**> |  | [optional]
**guest_count** | Option<**i32**> |  | [optional]
**idempotency_key** | Option<**uuid::Uuid**> | Client-minted dedup key for the ticket (exactly-once across LAN + cloud). | [optional]
**items** | [**Vec<models::OrderItemInput>**](OrderItemInput.md) | Client-priced items (same shape as a POS order line) — recorded verbatim. | 
**kitchen_notes** | Option<**Vec<String>**> | What only the kitchen reads, one entry per item in the order of `items` (blank for none). It is on the kitchen's screens and never on the bill. | [optional]
**notes** | Option<**String**> |  | [optional]
**round_idempotency_key** | Option<**uuid::Uuid**> | Per-round dedup key for the first round. | [optional]
**table_id** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


