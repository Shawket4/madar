# OpenTicketView

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**added_after** | Option<**uuid::Uuid**> | The id of the closed bill this one was opened after (`added_after_payment` says it in words). | [optional]
**added_after_payment** | Option<**String**> | \"Added after payment\": the bill was opened by a round that came after its party had paid. The table they paid at, else that bill's number. Left out of every other bill, as before there were any. | [optional]
**added_after_void** | Option<**bool**> | That bill was voided, not paid. Left out when false. | [optional]
**bill** | Option<[**models::TicketBill**](TicketBill.md)> | The bill as the SERVER prices it — see [`TicketBill`]. This is the figure the till shows and the drawer collects, because it is the figure the settle will book; `subtotal` above is only its first line. | [optional]
**booking_id** | Option<**uuid::Uuid**> | The booking this ticket seated, if the party had one. | [optional]
**branch_id** | **uuid::Uuid** |  | 
**client_key** | Option<**uuid::Uuid**> | The bill's own key, made by the device that opened it. Only in a branch whose hub is on, as are `rounds` and `added_after`. | [optional]
**customer_id** | Option<**uuid::Uuid**> | The customer this bill belongs to, when one is known (design §2.5): a table-QR guest who gave a phone, the party's booking, or one the waiter attached. `customer_name` is the free-text snapshot and may be set without it. Settling carries it onto the sale. | [optional]
**customer_name** | Option<**String**> |  | [optional]
**discount_id** | Option<**uuid::Uuid**> | The discount the waiter put on the bill at fire time, if any. Shown so the cashier can SEE what a settle will inherit — and clear it with an explicit `discount_type: \"none\"` rather than have it applied silently. | [optional]
**discount_type** | Option<**String**> |  | [optional]
**discount_value** | Option<**f64**> |  | [optional]
**guest_count** | Option<**i32**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**items** | [**Vec<models::OpenTicketItemView>**](OpenTicketItemView.md) |  | 
**notes** | Option<**String**> |  | [optional]
**opened_at** | **String** |  | 
**opened_by** | **uuid::Uuid** |  | 
**opened_by_name** | Option<**String**> |  | [optional]
**order_id** | Option<**uuid::Uuid**> |  | [optional]
**ready** | Option<**bool**> | The kitchen has plated every line of every round. DERIVED from the ticket's `kitchen_tickets` at read time, so it is always what the KDS says now. `false` for a ticket nothing was ever fired to the kitchen for (routing mode `off`): there is nothing to be ready. | [optional]
**ready_at** | Option<**String**> | The last moment the kitchen had the whole ticket plated. History for the timing reports; `ready` is the live fact. | [optional]
**rounds** | Option<[**Vec<models::OpenTicketRoundView>**](OpenTicketRoundView.md)> |  | [optional]
**settled_at** | Option<**String**> |  | [optional]
**status** | **String** | The bill: `open`, `settled` or `voided`. Never `ready` — see [`Self::ready`]. | 
**subtotal** | **i64** |  | 
**table_id** | Option<**uuid::Uuid**> |  | [optional]
**ticket_ref** | Option<**String**> |  | [optional]
**timezone** | Option<**String**> | The branch's effective IANA timezone (see `crate::tz`) — the zone this ticket's times are shown in. Additive. | [optional]
**void_note** | Option<**String**> |  | [optional]
**void_reason** | Option<**String**> | Categorised like an order void, so void-rate reports read dine-in and counter alike. | [optional]
**voided_at** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


