# \TillsApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**add_cash_movement**](TillsApi.md#add_cash_movement) | **POST** /tills/{till_id}/cash-movements | 
[**add_pay_out**](TillsApi.md#add_pay_out) | **POST** /tills/{till_id}/pay-outs | 
[**close_preview**](TillsApi.md#close_preview) | **GET** /tills/{till_id}/close-preview | 
[**close_till**](TillsApi.md#close_till) | **POST** /tills/{till_id}/close | 
[**create_spot_view**](TillsApi.md#create_spot_view) | **POST** /tills/{till_id}/spot-views | 
[**delete_till**](TillsApi.md#delete_till) | **DELETE** /tills/{till_id} | 
[**fix_pay_out_act**](TillsApi.md#fix_pay_out_act) | **POST** /tills/{till_id}/pay-outs/{act_id}/fix | 
[**fix_payout**](TillsApi.md#fix_payout) | **POST** /tills/{till_id}/cash-movements/{movement_id}/fix | 
[**force_close_till**](TillsApi.md#force_close_till) | **POST** /tills/{till_id}/force-close | 
[**get_current_till**](TillsApi.md#get_current_till) | **GET** /tills/branches/{branch_id}/current | 
[**get_open_bills_notice**](TillsApi.md#get_open_bills_notice) | **GET** /tills/branches/{branch_id}/open-bills-notice | 
[**get_till**](TillsApi.md#get_till) | **GET** /tills/{till_id} | 
[**get_till_report**](TillsApi.md#get_till_report) | **GET** /tills/{till_id}/report | 
[**legacy_list_till_entities**](TillsApi.md#legacy_list_till_entities) | **GET** /tills | `GET /tills` — the removed entity list, synthesized (one \"Till 1\" per branch).
[**list_cash_movements**](TillsApi.md#list_cash_movements) | **GET** /tills/{till_id}/cash-movements | 
[**list_open_tills**](TillsApi.md#list_open_tills) | **GET** /tills/branches/{branch_id}/open | 
[**list_spot_views**](TillsApi.md#list_spot_views) | **GET** /tills/{till_id}/spot-views | 
[**list_tills**](TillsApi.md#list_tills) | **GET** /tills/branches/{branch_id} | 
[**open_till**](TillsApi.md#open_till) | **POST** /tills/branches/{branch_id}/open | 
[**pay_out_act_history**](TillsApi.md#pay_out_act_history) | **GET** /tills/{till_id}/pay-outs/{act_id}/history | 
[**payout_history**](TillsApi.md#payout_history) | **GET** /tills/{till_id}/cash-movements/{movement_id}/history | 



## add_cash_movement

> models::CashMovement add_cash_movement(till_id, cash_movement_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**cash_movement_request** | [**CashMovementRequest**](CashMovementRequest.md) |  | [required] |

### Return type

[**models::CashMovement**](CashMovement.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## add_pay_out

> models::PayOutAct add_pay_out(till_id, pay_out_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**pay_out_request** | [**PayOutRequest**](PayOutRequest.md) |  | [required] |

### Return type

[**models::PayOutAct**](PayOutAct.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## close_preview

> models::CloseTillPreview close_preview(till_id, x_madar_approval)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**x_madar_approval** | Option<**String**> | A one-time manager-PIN unlock (a `ReplayApproval` as JSON) for the expected figures before a close, when the caller does not hold `till.cash_spot_check`. Read from POS/KDS clients >= 0.7.11 only. |  |

### Return type

[**models::CloseTillPreview**](CloseTillPreview.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## close_till

> models::CloseTillResponse close_till(till_id, close_till_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**close_till_request** | [**CloseTillRequest**](CloseTillRequest.md) |  | [required] |

### Return type

[**models::CloseTillResponse**](CloseTillResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_spot_view

> models::TillSpotView create_spot_view(till_id, spot_view_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**spot_view_request** | [**SpotViewRequest**](SpotViewRequest.md) |  | [required] |

### Return type

[**models::TillSpotView**](TillSpotView.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_till

> delete_till(till_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## fix_pay_out_act

> models::PayOutAct fix_pay_out_act(till_id, act_id, pay_out_act_fix)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**act_id** | **uuid::Uuid** | The pay-out's act | [required] |
**pay_out_act_fix** | [**PayOutActFix**](PayOutActFix.md) |  | [required] |

### Return type

[**models::PayOutAct**](PayOutAct.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## fix_payout

> models::PayoutFixResult fix_payout(till_id, movement_id, payout_fix_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**movement_id** | **uuid::Uuid** | The pay-out | [required] |
**payout_fix_request** | [**PayoutFixRequest**](PayoutFixRequest.md) |  | [required] |

### Return type

[**models::PayoutFixResult**](PayoutFixResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## force_close_till

> models::Till force_close_till(till_id, force_close_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**force_close_request** | [**ForceCloseRequest**](ForceCloseRequest.md) |  | [required] |

### Return type

[**models::Till**](Till.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_current_till

> models::TillPreFill get_current_till(branch_id, teller_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |
**teller_id** | Option<**uuid::Uuid**> | Non-teller roles may ask about another person. |  |

### Return type

[**models::TillPreFill**](TillPreFill.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_open_bills_notice

> models::OpenBillsNotice get_open_bills_notice(branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |

### Return type

[**models::OpenBillsNotice**](OpenBillsNotice.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_till

> models::Till get_till(till_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |

### Return type

[**models::Till**](Till.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_till_report

> models::TillReportResponse get_till_report(till_id, x_madar_approval)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**x_madar_approval** | Option<**String**> | A one-time manager-PIN unlock (a `ReplayApproval` as JSON) for an OPEN till's figures, when the caller does not hold `till.cash_spot_check`. Read from POS/KDS clients >= 0.7.11 only; a closed till's report never needs it (403 `TILL_FIGURES_HIDDEN` where the close report is hidden from the caller). |  |

### Return type

[**models::TillReportResponse**](TillReportResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## legacy_list_till_entities

> Vec<models::LegacyTill> legacy_list_till_entities(branch_id)
`GET /tills` — the removed entity list, synthesized (one \"Till 1\" per branch).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::LegacyTill>**](LegacyTill.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_cash_movements

> Vec<models::CashMovement> list_cash_movements(till_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |

### Return type

[**Vec<models::CashMovement>**](CashMovement.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_open_tills

> Vec<models::Till> list_open_tills(branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |

### Return type

[**Vec<models::Till>**](Till.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_spot_views

> Vec<models::TillSpotView> list_spot_views(till_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |

### Return type

[**Vec<models::TillSpotView>**](TillSpotView.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_tills

> models::PaginatedTills list_tills(branch_id, status, teller_id, device_id, flagged, from, to, page, per_page)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID (nil UUID = all branches in org) | [required] |
**status** | Option<**String**> |  |  |
**teller_id** | Option<**uuid::Uuid**> |  |  |
**device_id** | Option<**uuid::Uuid**> |  |  |
**flagged** | Option<**bool**> | Only tills opened while another was open, or with a disagreed reconciliation. |  |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**page** | Option<**i64**> |  |  |
**per_page** | Option<**i64**> |  |  |

### Return type

[**models::PaginatedTills**](PaginatedTills.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## open_till

> models::Till open_till(branch_id, open_till_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |
**open_till_request** | [**OpenTillRequest**](OpenTillRequest.md) |  | [required] |

### Return type

[**models::Till**](Till.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## pay_out_act_history

> Vec<models::PayOutActEdit> pay_out_act_history(till_id, act_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**act_id** | **uuid::Uuid** | The pay-out's act | [required] |

### Return type

[**Vec<models::PayOutActEdit>**](PayOutActEdit.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## payout_history

> Vec<models::PayoutEdit> payout_history(till_id, movement_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**till_id** | **uuid::Uuid** | Till ID | [required] |
**movement_id** | **uuid::Uuid** | Any pay-out of the chain | [required] |

### Return type

[**Vec<models::PayoutEdit>**](PayoutEdit.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

