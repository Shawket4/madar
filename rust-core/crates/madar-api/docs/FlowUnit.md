# FlowUnit

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**customer_name** | Option<**String**> |  | [optional]
**delivery_order_id** | Option<**uuid::Uuid**> |  | [optional]
**done_at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**done_by** | Option<**uuid::Uuid**> |  | [optional]
**done_by_name** | Option<**String**> |  | [optional]
**id** | **uuid::Uuid** | The unit's id (derived from the till's key). For an online order: the delivery order's id. | 
**kind** | **String** | `counter` (a counter sale), `round` (one fired round of a dine-in bill) or `online` (a pickup or delivery order, read from its own steps). | 
**late** | **bool** | Waiting longer than the branch's threshold (madar-flow's `late` rule), as of the answer's time. | 
**on_the_way** | **bool** | An online order that has left for delivery (shown as ready). | 
**open_ticket_id** | Option<**uuid::Uuid**> |  | [optional]
**order_id** | Option<**uuid::Uuid**> |  | [optional]
**order_number** | Option<**i32**> |  | [optional]
**order_ref** | Option<**String**> |  | [optional]
**ready_at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**round_id** | Option<**uuid::Uuid**> |  | [optional]
**round_number** | Option<**i32**> |  | [optional]
**started_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**step** | **String** | `preparing`, `ready`, `handed_over`, `closed_at_till_close`, `cancelled`. | 
**table_label** | Option<**String**> |  | [optional]
**track_token** | Option<**uuid::Uuid**> | The receipt's tracking token; also what groups the rounds of one bill (\"close all\" names it). Absent for an online order. | [optional]
**updated_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


