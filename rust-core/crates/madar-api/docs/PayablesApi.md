# \PayablesApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**bill_from_orders**](PayablesApi.md#bill_from_orders) | **POST** /purchasing/orgs/{org_id}/docs/from-orders | 
[**cancel_supplier_doc**](PayablesApi.md#cancel_supplier_doc) | **POST** /purchasing/docs/{id}/cancel | 
[**cancel_supplier_payment**](PayablesApi.md#cancel_supplier_payment) | **POST** /purchasing/payments/{id}/cancel | 
[**create_payment_term**](PayablesApi.md#create_payment_term) | **POST** /purchasing/orgs/{org_id}/payment-terms | 
[**create_supplier_doc**](PayablesApi.md#create_supplier_doc) | **POST** /purchasing/orgs/{org_id}/docs | 
[**create_supplier_payment**](PayablesApi.md#create_supplier_payment) | **POST** /purchasing/orgs/{org_id}/payments | 
[**delete_payment_term**](PayablesApi.md#delete_payment_term) | **DELETE** /purchasing/payment-terms/{id} | 
[**get_doc_match**](PayablesApi.md#get_doc_match) | **GET** /purchasing/docs/{id}/match | 
[**get_payables_aging**](PayablesApi.md#get_payables_aging) | **GET** /purchasing/orgs/{org_id}/aging | 
[**get_payables_due**](PayablesApi.md#get_payables_due) | **GET** /purchasing/orgs/{org_id}/due | 
[**get_payables_ledger**](PayablesApi.md#get_payables_ledger) | **GET** /purchasing/orgs/{org_id}/ledger | 
[**get_purchasing_settings**](PayablesApi.md#get_purchasing_settings) | **GET** /purchasing/orgs/{org_id}/settings | 
[**get_supplier_doc**](PayablesApi.md#get_supplier_doc) | **GET** /purchasing/docs/{id} | 
[**get_supplier_payment**](PayablesApi.md#get_supplier_payment) | **GET** /purchasing/payments/{id} | 
[**get_supplier_statement**](PayablesApi.md#get_supplier_statement) | **GET** /purchasing/suppliers/{id}/statement | 
[**hold_supplier_doc**](PayablesApi.md#hold_supplier_doc) | **POST** /purchasing/docs/{id}/hold | 
[**list_payment_terms**](PayablesApi.md#list_payment_terms) | **GET** /purchasing/orgs/{org_id}/payment-terms | 
[**list_supplier_balances**](PayablesApi.md#list_supplier_balances) | **GET** /purchasing/orgs/{org_id}/supplier-balances | 
[**list_supplier_docs**](PayablesApi.md#list_supplier_docs) | **GET** /purchasing/orgs/{org_id}/docs | 
[**list_supplier_payments**](PayablesApi.md#list_supplier_payments) | **GET** /purchasing/orgs/{org_id}/payments | 
[**post_supplier_doc**](PayablesApi.md#post_supplier_doc) | **POST** /purchasing/docs/{id}/post | 
[**post_supplier_payment**](PayablesApi.md#post_supplier_payment) | **POST** /purchasing/payments/{id}/post | 
[**put_doc_allocations**](PayablesApi.md#put_doc_allocations) | **PUT** /purchasing/docs/{id}/allocations | 
[**put_payment_allocations**](PayablesApi.md#put_payment_allocations) | **PUT** /purchasing/payments/{id}/allocations | 
[**put_purchasing_settings**](PayablesApi.md#put_purchasing_settings) | **PUT** /purchasing/orgs/{org_id}/settings | 
[**report_input_vat**](PayablesApi.md#report_input_vat) | **GET** /purchasing/orgs/{org_id}/reports/input-vat | 
[**report_match_exceptions**](PayablesApi.md#report_match_exceptions) | **GET** /purchasing/orgs/{org_id}/reports/match-exceptions | 
[**report_open_pos**](PayablesApi.md#report_open_pos) | **GET** /purchasing/orgs/{org_id}/reports/open-pos | 
[**report_ppv**](PayablesApi.md#report_ppv) | **GET** /purchasing/orgs/{org_id}/reports/ppv | 
[**report_purchases**](PayablesApi.md#report_purchases) | **GET** /purchasing/orgs/{org_id}/reports/by-supplier | 
[**report_supplier_performance**](PayablesApi.md#report_supplier_performance) | **GET** /purchasing/orgs/{org_id}/reports/performance | 
[**reverse_supplier_doc**](PayablesApi.md#reverse_supplier_doc) | **POST** /purchasing/docs/{id}/reverse | 
[**reverse_supplier_payment**](PayablesApi.md#reverse_supplier_payment) | **POST** /purchasing/payments/{id}/reverse | 
[**schedule_supplier_payments**](PayablesApi.md#schedule_supplier_payments) | **POST** /purchasing/orgs/{org_id}/payments/schedule | 
[**update_payment_term**](PayablesApi.md#update_payment_term) | **PATCH** /purchasing/payment-terms/{id} | 
[**update_supplier_doc**](PayablesApi.md#update_supplier_doc) | **PATCH** /purchasing/docs/{id} | 



## bill_from_orders

> models::SupplierDocFull bill_from_orders(org_id, bill_from_orders)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**bill_from_orders** | [**BillFromOrders**](BillFromOrders.md) |  | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## cancel_supplier_doc

> models::SupplierDocFull cancel_supplier_doc(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier document ID | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## cancel_supplier_payment

> models::SupplierPayment cancel_supplier_payment(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Payment ID | [required] |

### Return type

[**models::SupplierPayment**](SupplierPayment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_payment_term

> models::PaymentTerm create_payment_term(org_id, payment_term_input)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**payment_term_input** | [**PaymentTermInput**](PaymentTermInput.md) |  | [required] |

### Return type

[**models::PaymentTerm**](PaymentTerm.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_supplier_doc

> models::SupplierDocFull create_supplier_doc(org_id, create_supplier_doc)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**create_supplier_doc** | [**CreateSupplierDoc**](CreateSupplierDoc.md) |  | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_supplier_payment

> models::SupplierPayment create_supplier_payment(org_id, create_supplier_payment)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**create_supplier_payment** | [**CreateSupplierPayment**](CreateSupplierPayment.md) |  | [required] |

### Return type

[**models::SupplierPayment**](SupplierPayment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_payment_term

> delete_payment_term(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Payment term ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_doc_match

> models::DocMatch get_doc_match(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier document ID | [required] |

### Return type

[**models::DocMatch**](DocMatch.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_payables_aging

> models::AgingReport get_payables_aging(org_id, as_of, supplier_id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**as_of** | Option<**String**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**models::AgingReport**](AgingReport.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_payables_due

> models::DueSchedule get_payables_due(org_id, until, supplier_id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**until** | Option<**String**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**models::DueSchedule**](DueSchedule.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_payables_ledger

> Vec<models::LedgerRow> get_payables_ledger(org_id, from, to, supplier_id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | **String** |  | [required] |
**to** | **String** |  | [required] |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::LedgerRow>**](LedgerRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_purchasing_settings

> models::PurchasingSettings get_purchasing_settings(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::PurchasingSettings**](PurchasingSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_supplier_doc

> models::SupplierDocFull get_supplier_doc(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier document ID | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_supplier_payment

> models::SupplierPayment get_supplier_payment(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Payment ID | [required] |

### Return type

[**models::SupplierPayment**](SupplierPayment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_supplier_statement

> models::SupplierStatement get_supplier_statement(id, from, to, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier ID | [required] |
**from** | **String** |  | [required] |
**to** | **String** |  | [required] |
**branch_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**models::SupplierStatement**](SupplierStatement.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## hold_supplier_doc

> models::SupplierDocFull hold_supplier_doc(id, hold_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier document ID | [required] |
**hold_request** | [**HoldRequest**](HoldRequest.md) |  | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_payment_terms

> Vec<models::PaymentTerm> list_payment_terms(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**Vec<models::PaymentTerm>**](PaymentTerm.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_supplier_balances

> models::SupplierBalances list_supplier_balances(org_id, as_of, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**as_of** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**models::SupplierBalances**](SupplierBalances.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_supplier_docs

> models::SupplierDocPage list_supplier_docs(org_id, kind, status, supplier_id, branch_id, pay_state, on_hold, from, to, q, limit, offset)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**kind** | Option<[**DocKind**](DocKind.md)> |  |  |
**status** | Option<[**DocStatus**](DocStatus.md)> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**pay_state** | Option<[**PayState**](PayState.md)> |  |  |
**on_hold** | Option<**bool**> |  |  |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**q** | Option<**String**> |  |  |
**limit** | Option<**i64**> |  |  |
**offset** | Option<**i64**> |  |  |

### Return type

[**models::SupplierDocPage**](SupplierDocPage.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_supplier_payments

> models::SupplierPaymentPage list_supplier_payments(org_id, status, supplier_id, branch_id, method, from, to, limit, offset)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**status** | Option<[**PaymentStatus**](PaymentStatus.md)> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**method** | Option<[**PaymentMethod**](PaymentMethod.md)> |  |  |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**limit** | Option<**i64**> |  |  |
**offset** | Option<**i64**> |  |  |

### Return type

[**models::SupplierPaymentPage**](SupplierPaymentPage.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## post_supplier_doc

> models::SupplierDocFull post_supplier_doc(id, post_doc_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier document ID | [required] |
**post_doc_request** | [**PostDocRequest**](PostDocRequest.md) |  | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## post_supplier_payment

> models::SupplierPayment post_supplier_payment(id, post_payment_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Payment ID | [required] |
**post_payment_request** | [**PostPaymentRequest**](PostPaymentRequest.md) |  | [required] |

### Return type

[**models::SupplierPayment**](SupplierPayment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_doc_allocations

> models::SupplierDocFull put_doc_allocations(id, put_allocations)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Document ID | [required] |
**put_allocations** | [**PutAllocations**](PutAllocations.md) |  | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_payment_allocations

> models::SupplierPayment put_payment_allocations(id, put_allocations)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Payment ID | [required] |
**put_allocations** | [**PutAllocations**](PutAllocations.md) |  | [required] |

### Return type

[**models::SupplierPayment**](SupplierPayment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_purchasing_settings

> models::PurchasingSettings put_purchasing_settings(org_id, update_purchasing_settings)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**update_purchasing_settings** | [**UpdatePurchasingSettings**](UpdatePurchasingSettings.md) |  | [required] |

### Return type

[**models::PurchasingSettings**](PurchasingSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_input_vat

> Vec<models::InputVatRow> report_input_vat(org_id, from, to, branch_id, supplier_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::InputVatRow>**](InputVatRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_match_exceptions

> models::MatchExceptions report_match_exceptions(org_id, from, to, branch_id, supplier_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**models::MatchExceptions**](MatchExceptions.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_open_pos

> Vec<models::OpenPoRow> report_open_pos(org_id, from, to, branch_id, supplier_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::OpenPoRow>**](OpenPoRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_ppv

> Vec<models::PpvRow> report_ppv(org_id, from, to, branch_id, supplier_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::PpvRow>**](PpvRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_purchases

> Vec<models::PurchaseReportRow> report_purchases(org_id, from, to, branch_id, supplier_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::PurchaseReportRow>**](PurchaseReportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## report_supplier_performance

> Vec<models::SupplierPerformanceRow> report_supplier_performance(org_id, from, to, branch_id, supplier_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> |  |  |
**supplier_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::SupplierPerformanceRow>**](SupplierPerformanceRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reverse_supplier_doc

> models::ReverseDocResult reverse_supplier_doc(id, reverse_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier document ID | [required] |
**reverse_request** | [**ReverseRequest**](ReverseRequest.md) |  | [required] |

### Return type

[**models::ReverseDocResult**](ReverseDocResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reverse_supplier_payment

> models::SupplierPayment reverse_supplier_payment(id, reverse_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Payment ID | [required] |
**reverse_request** | [**ReverseRequest**](ReverseRequest.md) |  | [required] |

### Return type

[**models::SupplierPayment**](SupplierPayment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## schedule_supplier_payments

> Vec<models::SupplierPayment> schedule_supplier_payments(org_id, schedule_payments)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**schedule_payments** | [**SchedulePayments**](SchedulePayments.md) |  | [required] |

### Return type

[**Vec<models::SupplierPayment>**](SupplierPayment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_payment_term

> models::PaymentTerm update_payment_term(id, payment_term_input)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Payment term ID | [required] |
**payment_term_input** | [**PaymentTermInput**](PaymentTermInput.md) |  | [required] |

### Return type

[**models::PaymentTerm**](PaymentTerm.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_supplier_doc

> models::SupplierDocFull update_supplier_doc(id, update_supplier_doc)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier document ID | [required] |
**update_supplier_doc** | [**UpdateSupplierDoc**](UpdateSupplierDoc.md) |  | [required] |

### Return type

[**models::SupplierDocFull**](SupplierDocFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

