# TrialBalance

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | The location filter. | [optional]
**from** | **String** | First day. | 
**posted_through** | Option<**String**> | The day the books are posted through. | [optional]
**rows** | [**Vec<models::TrialBalanceRow>**](TrialBalanceRow.md) | One row per account with activity or a balance. | 
**to** | **String** | Last day. | 
**totals** | [**models::TrialBalanceTotals**](TrialBalanceTotals.md) | The column totals. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


