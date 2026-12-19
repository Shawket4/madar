# GeneralLedger

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**account** | [**models::Account**](Account.md) | The account. | 
**closing_balance** | **i64** | The balance after the last line. | 
**from** | **String** | First day. | 
**lines** | [**Vec<models::GeneralLedgerLine>**](GeneralLedgerLine.md) | The lines in date order. | 
**opening_balance** | **i64** | The balance before `from`. | 
**to** | **String** | Last day. | 
**total_credit** | **i64** | Σ credit of the lines. | 
**total_debit** | **i64** | Σ debit of the lines. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


