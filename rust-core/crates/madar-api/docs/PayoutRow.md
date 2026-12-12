# PayoutRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | **i64** | Positive: the cash that left. | 
**branch_code** | **String** |  | 
**branch_id** | **uuid::Uuid** |  | 
**branch_name** | **String** |  | 
**business_date** | **String** | The till's business date (the day it opened, branch zone). | 
**corrected** | **bool** | A correction reversed it: it is out of every total. | 
**created_at** | **String** |  | 
**expense_advance** | **bool** | Handed to an employee as a Dawam expense advance. | 
**id** | **uuid::Uuid** |  | 
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**payout_item_name** | Option<**String**> |  | [optional]
**payout_type** | Option<**String**> | `null` = Unspecified. | [optional]
**teller_id** | **uuid::Uuid** | Who recorded it. | 
**teller_name** | **String** |  | 
**till_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


