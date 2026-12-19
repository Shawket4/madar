# BalanceSheet

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**as_of** | **String** | The day it is as of. | 
**assets** | [**Vec<models::BsRow>**](BsRow.md) | Asset rows. | 
**balanced** | **bool** | Assets = liabilities + equity (always true unless a bug). | 
**branch_id** | Option<**uuid::Uuid**> | The location filter. | [optional]
**current_year_earnings** | **i64** | Profit of the current fiscal year to `as_of`. | 
**equity** | [**Vec<models::BsRow>**](BsRow.md) | Equity rows, ending with the two earnings lines. | 
**liabilities** | [**Vec<models::BsRow>**](BsRow.md) | Liability rows. | 
**posted_through** | Option<**String**> | The day the books are posted through. | [optional]
**prior_years_earnings** | **i64** | Profit before the fiscal year (never closed to retained earnings). | 
**total_assets** | **i64** | Σ assets. | 
**total_equity** | **i64** | Σ equity including both earnings lines. | 
**total_liabilities** | **i64** | Σ liabilities. | 
**total_liabilities_and_equity** | **i64** | Liabilities plus equity. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


