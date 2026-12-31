# PayoutRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**act_id** | Option<**uuid::Uuid**> | `POST /tills/{id}/pay-outs/{act_id}/fix` changes it, where present. | [optional]
**amount** | **i64** | Positive: what left, by `method`. | 
**branch_code** | **String** |  | 
**branch_id** | **uuid::Uuid** |  | 
**branch_name** | **String** |  | 
**business_date** | **String** | The till's business date (the day it opened, branch zone). | 
**can_fix_amount** | Option<**bool**> | May THIS caller fix the amount or cancel it, now? | [optional]
**can_fix_labels** | Option<**bool**> | May THIS caller change its type and note? | [optional]
**cancel_reason** | Option<**String**> |  | [optional]
**cancelled** | Option<**bool**> | Cancelled: it never happened, and why. | [optional]
**corrected** | **bool** | A correction reversed it: it is out of every total. | 
**created_at** | **String** |  | 
**edited** | Option<**bool**> | It has a history (`GET /tills/{id}/cash-movements/{id}/history`). | [optional]
**expense_advance** | **bool** | Handed to an employee as a Dawam expense advance. | 
**fixes_id** | Option<**uuid::Uuid**> | The first pay-out of the chain this one replaces. | [optional]
**id** | **uuid::Uuid** |  | 
**is_cash** | Option<**bool**> |  | [optional]
**method** | Option<**String**> | The way it was paid. A pay-out by several ways is a row for each, with the same `act_id`. Additive, as `is_cash` and `act_id`. | [optional]
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**payout_item_name** | Option<**String**> |  | [optional]
**payout_type** | Option<**String**> | `null` = Unspecified. | [optional]
**replaced** | Option<**bool**> | Its amount was fixed: a newer row stands for it. Additive, as all below. | [optional]
**teller_id** | **uuid::Uuid** | Who recorded it. | 
**teller_name** | **String** |  | 
**till_id** | **uuid::Uuid** |  | 
**till_open** | Option<**bool**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


