# OpenTicketItemView

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**deals_amount** | Option<**i64**> | This line's part of [`TicketBill::deals_amount`]; `line_total` is before it. A line with one takes no reward. Additive. | [optional]
**id** | **uuid::Uuid** |  | 
**item_name** | Option<**String**> | The line's name and quantity from its relational columns (DB Phase 5.1). Additive: older tills keep reading them out of `line`. | [optional]
**line** | Option<**serde_json::Value**> | The frozen priced SnapshotLine (name, size, addons, totals). | 
**line_no** | Option<**i32**> | The line's place in its round, from 0. Only in a branch whose hub is on: its devices name a line by its round and this. | [optional]
**line_total** | **i64** |  | 
**menu_item_id** | Option<**uuid::Uuid**> |  | [optional]
**quantity** | Option<**i32**> |  | [optional]
**round_fired_at** | **String** | When the round this line came in on was fired. A bill is read as a sequence of visits to the table — \"the drinks at seven, the food at half past\" — and without the clock a till can only show a flat list that says nothing about how the evening went. | 
**round_number** | **i32** |  | 
**void_reason** | Option<**String**> |  | [optional]
**voided** | **bool** |  | 
**voided_at** | Option<**String**> | When, by whom and why the line was taken off. Only in a branch whose hub is on: what is done on the dashboard goes into the shop's own log. | [optional]
**voided_by** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


