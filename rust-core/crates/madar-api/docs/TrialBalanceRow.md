# TrialBalanceRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**account_id** | **uuid::Uuid** | The account. | 
**closing_credit** | **i64** | Credit balance at `to`. | 
**closing_debit** | **i64** | Debit balance at `to`. | 
**code** | **String** | Its code. | 
**name** | **String** | Its name in the caller's language. | 
**opening_credit** | **i64** | Credit balance carried in at `from`. | 
**opening_debit** | **i64** | Debit balance carried in at `from`. | 
**period_credit** | **i64** | Credits in the period. | 
**period_debit** | **i64** | Debits in the period. | 
**subtype** | [**models::Subtype**](Subtype.md) | Its subtype. | 
**r#type** | [**models::AccountType**](AccountType.md) | Its type. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


