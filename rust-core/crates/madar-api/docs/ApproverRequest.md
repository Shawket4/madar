# ApproverRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**act** | Option<**String**> | What it is for: `order:<id>`, `ticket:<id>`, `line:<item_id>`, `till:<id>` or `flags:<branch>`; absent when the till does not know yet (a sale not rung, a waste). | [optional]
**age_minutes** | Option<**i64**> |  | [optional]
**amount_minor** | Option<**i64**> | The act's figures as the till framed them; the server judges the act it is spent on by its own, never more than these. | [optional]
**branch_id** | **uuid::Uuid** | The till's branch. The organization is derived from it. | 
**capability** | Option<**String**> | The act to approve, e.g. `orders.void`. Absent: identify only. | [optional]
**own** | Option<**bool**> |  | [optional]
**percent_bps** | Option<**i64**> |  | [optional]
**pin** | **String** | The PIN the approver typed. | 
**subject_user_id** | Option<**uuid::Uuid**> | Who the approval is FOR (the person doing the act). Default: the caller. | [optional]
**value_minor** | Option<**i64**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


