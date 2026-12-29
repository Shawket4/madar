# \AccountingApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**create_account**](AccountingApi.md#create_account) | **POST** /accounting/orgs/{org_id}/accounts | 
[**create_journal_entry**](AccountingApi.md#create_journal_entry) | **POST** /accounting/orgs/{org_id}/entries | 
[**delete_account**](AccountingApi.md#delete_account) | **DELETE** /accounting/accounts/{id} | 
[**delete_journal_entry**](AccountingApi.md#delete_journal_entry) | **DELETE** /accounting/entries/{id} | 
[**export_general_ledger**](AccountingApi.md#export_general_ledger) | **GET** /accounting/orgs/{org_id}/export/general-ledger | Every account's ledger lines from `from` to `to` (one account with `account_id`), flat, ordered by account code, date, entry number and position, with the running balance per account starting from its opening balance (profit and loss accounts from the fiscal year start). No row cap. With a `branch_id`, org-level lines are excluded.
[**export_journal**](AccountingApi.md#export_journal) | **GET** /accounting/orgs/{org_id}/export/journal | Every line of every entry from `from` to `to` that matches the journal list's filters, flat, ordered by date, entry number and line position; with no `status`, the posted and reversed ones. No row cap. With a `branch_id`, org-level lines are excluded.
[**get_account_mapping**](AccountingApi.md#get_account_mapping) | **GET** /accounting/orgs/{org_id}/mapping | 
[**get_accounting_settings**](AccountingApi.md#get_accounting_settings) | **GET** /accounting/orgs/{org_id}/settings | 
[**get_journal_entry**](AccountingApi.md#get_journal_entry) | **GET** /accounting/entries/{id} | 
[**list_accounts**](AccountingApi.md#list_accounts) | **GET** /accounting/orgs/{org_id}/accounts | 
[**list_journal_entries**](AccountingApi.md#list_journal_entries) | **GET** /accounting/orgs/{org_id}/entries | 
[**list_unposted_documents**](AccountingApi.md#list_unposted_documents) | **GET** /accounting/orgs/{org_id}/unposted | 
[**post_journal_entry**](AccountingApi.md#post_journal_entry) | **POST** /accounting/entries/{id}/post | 
[**put_account_mapping**](AccountingApi.md#put_account_mapping) | **PUT** /accounting/orgs/{org_id}/mapping | 
[**put_accounting_settings**](AccountingApi.md#put_accounting_settings) | **PUT** /accounting/orgs/{org_id}/settings | 
[**report_balance_sheet**](AccountingApi.md#report_balance_sheet) | **GET** /accounting/orgs/{org_id}/reports/balance-sheet | Balance sheet as of a day: assets, liabilities and equity from the beginning to `as_of`; **current-year earnings** = profit and loss from the fiscal year start of `as_of` to `as_of`; **prior years' earnings** = profit and loss before that fiscal year start (no closing entry exists, so it is shown here instead of in retained earnings). `balanced` = assets = liabilities + equity. With a `branch_id`, org-level lines are excluded (so a single branch rarely balances: AP and VAT sit at org level).
[**report_general_ledger**](AccountingApi.md#report_general_ledger) | **GET** /accounting/orgs/{org_id}/reports/general-ledger | One account's ledger from `from` to `to`: the opening balance (profit and loss accounts from the fiscal year start), every line in date and entry number order with a running balance signed by the account's normal side, the period totals and the closing balance. 404 when the account is not this org's. `branch_id` and `supplier_id` narrow the lines (and the opening); with `branch_id`, org-level lines are excluded.
[**report_profit_loss**](AccountingApi.md#report_profit_loss) | **GET** /accounting/orgs/{org_id}/reports/profit-loss | Profit and loss for `from..=to`, optionally against a comparison range (`compare_from` and `compare_to` together) and split by branch.
[**report_trial_balance**](AccountingApi.md#report_trial_balance) | **GET** /accounting/orgs/{org_id}/reports/trial-balance | Trial balance of the accounts with any figure from `from` to `to`.
[**report_vat_summary**](AccountingApi.md#report_vat_summary) | **GET** /accounting/orgs/{org_id}/reports/vat | VAT by month: output VAT (credits less debits of `vat_output` accounts) and input VAT (debits less credits of `vat_input` accounts), and what is due (output less input), with totals. With a `branch_id`, org-level lines (central bills' input VAT) are excluded.
[**reverse_journal_entry**](AccountingApi.md#reverse_journal_entry) | **POST** /accounting/entries/{id}/reverse | 
[**run_accounting_poster**](AccountingApi.md#run_accounting_poster) | **POST** /accounting/orgs/{org_id}/post-now | 
[**update_account**](AccountingApi.md#update_account) | **PATCH** /accounting/accounts/{id} | 
[**update_journal_entry**](AccountingApi.md#update_journal_entry) | **PATCH** /accounting/entries/{id} | 



## create_account

> models::Account create_account(org_id, create_account)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**create_account** | [**CreateAccount**](CreateAccount.md) |  | [required] |

### Return type

[**models::Account**](Account.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_journal_entry

> models::JournalEntry create_journal_entry(org_id, create_journal_entry)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**create_journal_entry** | [**CreateJournalEntry**](CreateJournalEntry.md) |  | [required] |

### Return type

[**models::JournalEntry**](JournalEntry.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_account

> delete_account(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Account ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_journal_entry

> delete_journal_entry(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Journal entry ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## export_general_ledger

> Vec<models::LedgerExportRow> export_general_ledger(org_id, from, to, branch_id, account_id)
Every account's ledger lines from `from` to `to` (one account with `account_id`), flat, ordered by account code, date, entry number and position, with the running balance per account starting from its opening balance (profit and loss accounts from the fiscal year start). No row cap. With a `branch_id`, org-level lines are excluded.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | **String** | First day. | [required] |
**to** | **String** | Last day. | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |
**account_id** | Option<**uuid::Uuid**> | Only this account (general-ledger export). |  |

### Return type

[**Vec<models::LedgerExportRow>**](LedgerExportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## export_journal

> Vec<models::JournalExportRow> export_journal(org_id, from, to, branch_id, account_id, source_type, kind, status, q)
Every line of every entry from `from` to `to` that matches the journal list's filters, flat, ordered by date, entry number and line position; with no `status`, the posted and reversed ones. No row cap. With a `branch_id`, org-level lines are excluded.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | **String** | First day. | [required] |
**to** | **String** | Last day. | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |
**account_id** | Option<**uuid::Uuid**> | Only entries with a line on this account. |  |
**source_type** | Option<[**SourceType**](SourceType.md)> | Only this source type. |  |
**kind** | Option<[**EntryKind**](EntryKind.md)> | Only this kind. |  |
**status** | Option<[**EntryStatus**](EntryStatus.md)> | Only this status; drafts are left out unless they are asked for. |  |
**q** | Option<**String**> | Search the reference, memo and source reference. |  |

### Return type

[**Vec<models::JournalExportRow>**](JournalExportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_account_mapping

> models::AccountMapping get_account_mapping(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::AccountMapping**](AccountMapping.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_accounting_settings

> models::AccountingSettings get_accounting_settings(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::AccountingSettings**](AccountingSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_journal_entry

> models::JournalEntry get_journal_entry(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Journal entry ID | [required] |

### Return type

[**models::JournalEntry**](JournalEntry.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_accounts

> Vec<models::Account> list_accounts(org_id, include_archived)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**include_archived** | Option<**bool**> | Also list archived accounts (default false). |  |

### Return type

[**Vec<models::Account>**](Account.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_journal_entries

> models::JournalEntryPage list_journal_entries(org_id, from, to, source_type, kind, status, account_id, branch_id, q, limit, offset)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | Option<**String**> | Entries dated on or after this day. |  |
**to** | Option<**String**> | Entries dated on or before this day. |  |
**source_type** | Option<[**SourceType**](SourceType.md)> | Only this source type. |  |
**kind** | Option<[**EntryKind**](EntryKind.md)> | Only this kind. |  |
**status** | Option<[**EntryStatus**](EntryStatus.md)> | Only this status. |  |
**account_id** | Option<**uuid::Uuid**> | Only entries with a line on this account. |  |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |
**q** | Option<**String**> | Search the reference, memo and source reference. |  |
**limit** | Option<**i64**> | Page size (default 50, max 500). |  |
**offset** | Option<**i64**> | Rows to skip. |  |

### Return type

[**models::JournalEntryPage**](JournalEntryPage.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_unposted_documents

> Vec<models::UnpostedDocument> list_unposted_documents(org_id, branch_id, source_type)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |
**source_type** | Option<[**SourceType**](SourceType.md)> | Only this source type. |  |

### Return type

[**Vec<models::UnpostedDocument>**](UnpostedDocument.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## post_journal_entry

> models::JournalEntry post_journal_entry(id, body)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Journal entry ID | [required] |
**body** | **serde_json::Value** |  | [required] |

### Return type

[**models::JournalEntry**](JournalEntry.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_account_mapping

> models::AccountMapping put_account_mapping(org_id, put_account_mapping)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**put_account_mapping** | [**PutAccountMapping**](PutAccountMapping.md) |  | [required] |

### Return type

[**models::AccountMapping**](AccountMapping.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_accounting_settings

> models::AccountingSettings put_accounting_settings(org_id, update_accounting_settings)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**update_accounting_settings** | [**UpdateAccountingSettings**](UpdateAccountingSettings.md) |  | [required] |

### Return type

[**models::AccountingSettings**](AccountingSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_balance_sheet

> models::BalanceSheet report_balance_sheet(org_id, as_of, branch_id)
Balance sheet as of a day: assets, liabilities and equity from the beginning to `as_of`; **current-year earnings** = profit and loss from the fiscal year start of `as_of` to `as_of`; **prior years' earnings** = profit and loss before that fiscal year start (no closing entry exists, so it is shown here instead of in retained earnings). `balanced` = assets = liabilities + equity. With a `branch_id`, org-level lines are excluded (so a single branch rarely balances: AP and VAT sit at org level).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**as_of** | **String** | The day the balance sheet is as of. | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |

### Return type

[**models::BalanceSheet**](BalanceSheet.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_general_ledger

> models::GeneralLedger report_general_ledger(org_id, account_id, from, to, branch_id, supplier_id)
One account's ledger from `from` to `to`: the opening balance (profit and loss accounts from the fiscal year start), every line in date and entry number order with a running balance signed by the account's normal side, the period totals and the closing balance. 404 when the account is not this org's. `branch_id` and `supplier_id` narrow the lines (and the opening); with `branch_id`, org-level lines are excluded.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**account_id** | **uuid::Uuid** | The account. | [required] |
**from** | **String** | First day. | [required] |
**to** | **String** | Last day. | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |
**supplier_id** | Option<**uuid::Uuid**> | Only this supplier. |  |

### Return type

[**models::GeneralLedger**](GeneralLedger.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_profit_loss

> models::ProfitLoss report_profit_loss(org_id, from, to, branch_id, compare_from, compare_to, by_branch)
Profit and loss for `from..=to`, optionally against a comparison range (`compare_from` and `compare_to` together) and split by branch.

Sections: revenue (sales less discounts and refunds), cost of sales, operating expenses, other income, other expenses. With `by_branch=true` every row carries its per-branch amounts and `branches` lists them; lines with no branch (org-level) appear under the nil-UUID branch \"Unassigned\", so the split always sums to the consolidated figure. With a `branch_id`, org-level lines are excluded.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | **String** | First day. | [required] |
**to** | **String** | Last day. | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |
**compare_from** | Option<**String**> | First day of the comparison period. |  |
**compare_to** | Option<**String**> | Last day of the comparison period. |  |
**by_branch** | Option<**bool**> | Split every row by location. |  |

### Return type

[**models::ProfitLoss**](ProfitLoss.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_trial_balance

> models::TrialBalance report_trial_balance(org_id, from, to, branch_id)
Trial balance of the accounts with any figure from `from` to `to`.

Opening = everything before `from` (income and expense accounts only from the fiscal year start of `from`); period = `from..=to`; closing = opening + period. Prior years' income and expense (before the fiscal year start, never closed by an entry) open in Retained earnings, so the opening balances. Opening and closing are shown on the account's net side (debit column when the net is a debit, credit column when it is a credit); the period columns are the raw period debit and credit. With a `branch_id`, org-level lines (no branch) are excluded.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | **String** | First day. | [required] |
**to** | **String** | Last day. | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |

### Return type

[**models::TrialBalance**](TrialBalance.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_vat_summary

> models::VatSummary report_vat_summary(org_id, from, to, branch_id)
VAT by month: output VAT (credits less debits of `vat_output` accounts) and input VAT (debits less credits of `vat_input` accounts), and what is due (output less input), with totals. With a `branch_id`, org-level lines (central bills' input VAT) are excluded.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | **String** | First day. | [required] |
**to** | **String** | Last day. | [required] |
**branch_id** | Option<**uuid::Uuid**> | Only this location. |  |

### Return type

[**models::VatSummary**](VatSummary.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reverse_journal_entry

> models::JournalEntry reverse_journal_entry(id, reverse_journal_entry)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Journal entry ID | [required] |
**reverse_journal_entry** | [**ReverseJournalEntry**](ReverseJournalEntry.md) |  | [required] |

### Return type

[**models::JournalEntry**](JournalEntry.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## run_accounting_poster

> models::PosterRunResult run_accounting_poster(org_id, post_now_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**post_now_request** | [**PostNowRequest**](PostNowRequest.md) |  | [required] |

### Return type

[**models::PosterRunResult**](PosterRunResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_account

> models::Account update_account(id, update_account)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Account ID | [required] |
**update_account** | [**UpdateAccount**](UpdateAccount.md) |  | [required] |

### Return type

[**models::Account**](Account.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_journal_entry

> models::JournalEntry update_journal_entry(id, update_journal_entry)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Journal entry ID | [required] |
**update_journal_entry** | [**UpdateJournalEntry**](UpdateJournalEntry.md) |  | [required] |

### Return type

[**models::JournalEntry**](JournalEntry.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

