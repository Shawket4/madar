# BookingView

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**cancel_reason** | Option<**String**> |  | [optional]
**cancelled_at** | Option<**String**> |  | [optional]
**cancelled_by** | Option<**String**> |  | [optional]
**completed_at** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**created_by** | Option<**uuid::Uuid**> |  | [optional]
**customer_id** | Option<**uuid::Uuid**> | The customer who booked (design §2.5); `guest_name` / `guest_phone` beside it are the snapshot of what was typed. `None` for a booking from before customers existed whose phone is not a valid number. | [optional]
**ends_at** | **String** |  | 
**guest_name** | **String** |  | 
**guest_phone** | **String** |  | 
**held_from** | **String** | The floor shows the claimed tables as held from here (branch `hold_minutes` before the start). Clients compare with their clock. | 
**id** | **uuid::Uuid** |  | 
**locale** | **String** |  | 
**needs_table** | **bool** | Active but holding no table: the host must assign one. | 
**no_show_at** | Option<**String**> |  | [optional]
**notes** | Option<**String**> |  | [optional]
**open_ticket_id** | Option<**uuid::Uuid**> | The ticket this party is (or was) eating on. DERIVED from `open_tickets.booking_id` — the live one if there is one, else the latest — never stored on the booking. | [optional]
**party_size** | **i32** |  | 
**phone_verified** | **bool** |  | 
**reminder_sent_at** | Option<**String**> |  | [optional]
**seated_at** | Option<**String**> |  | [optional]
**section_id** | Option<**uuid::Uuid**> |  | [optional]
**source** | **String** | `public` | `host`. | 
**starts_at** | **String** |  | 
**status** | **String** | `confirmed` | `seated` | `completed` | `no_show` | `cancelled`. | 
**table_ids** | **Vec<uuid::Uuid>** |  | 
**table_labels** | **Vec<String>** |  | 
**updated_at** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


