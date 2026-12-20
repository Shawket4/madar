# \RidersApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**assign_rider**](RidersApi.md#assign_rider) | **POST** /delivery-orders/{id}/assign | Offer an order to a rider. They have two minutes to answer.
[**create_rider**](RidersApi.md#create_rider) | **POST** /riders | Link a rider by phone. Someone who already rides for another business keeps their own sign-in, and nothing of that business is shown here.
[**get_rider_rules**](RidersApi.md#get_rider_rules) | **GET** /riders/rules | What the business and its branches say about pay and past orders.
[**list_available_riders**](RidersApi.md#list_available_riders) | **GET** /riders/available | The riders linked to a branch: online first, then the least loaded.
[**list_delivery_assignments**](RidersApi.md#list_delivery_assignments) | **GET** /riders/assignments | Who has each order still on the branch's line.
[**list_riders**](RidersApi.md#list_riders) | **GET** /riders | The business's riders.
[**put_rider_rules**](RidersApi.md#put_rider_rules) | **PUT** /riders/rules | Set one level's rules, whole: a setting left out defers to the level above. Orders already offered keep the pay they were offered with.
[**rider_report**](RidersApi.md#rider_report) | **GET** /riders/report | How each rider did over a period, what they earned, and the cash they hold.
[**unassign_rider**](RidersApi.md#unassign_rider) | **POST** /delivery-orders/{id}/unassign | Take an order back from its rider, before the customer has it.
[**update_rider**](RidersApi.md#update_rider) | **PUT** /riders/{id} | Rename a rider, move them between branches, or stop offering them orders. Orders already in their hands are theirs to finish.



## assign_rider

> models::Assignment assign_rider(id, assign_input)
Offer an order to a rider. They have two minutes to answer.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**assign_input** | [**AssignInput**](AssignInput.md) |  | [required] |

### Return type

[**models::Assignment**](Assignment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_rider

> models::RiderRow create_rider(rider_create)
Link a rider by phone. Someone who already rides for another business keeps their own sign-in, and nothing of that business is shown here.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**rider_create** | [**RiderCreate**](RiderCreate.md) |  | [required] |

### Return type

[**models::RiderRow**](RiderRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_rider_rules

> models::RiderRulesView get_rider_rules()
What the business and its branches say about pay and past orders.

### Parameters

This endpoint does not need any parameter.

### Return type

[**models::RiderRulesView**](RiderRulesView.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_available_riders

> Vec<models::AvailableRider> list_available_riders(branch_id)
The riders linked to a branch: online first, then the least loaded.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::AvailableRider>**](AvailableRider.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_delivery_assignments

> Vec<models::Assignment> list_delivery_assignments(branch_id)
Who has each order still on the branch's line.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::Assignment>**](Assignment.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_riders

> Vec<models::RiderRow> list_riders()
The business's riders.

### Parameters

This endpoint does not need any parameter.

### Return type

[**Vec<models::RiderRow>**](RiderRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_rider_rules

> models::RiderRulesView put_rider_rules(rider_rules_input)
Set one level's rules, whole: a setting left out defers to the level above. Orders already offered keep the pay they were offered with.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**rider_rules_input** | [**RiderRulesInput**](RiderRulesInput.md) |  | [required] |

### Return type

[**models::RiderRulesView**](RiderRulesView.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_report

> Vec<models::RiderReportRow> rider_report(from, to, branch_id)
How each rider did over a period, what they earned, and the cash they hold.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**from** | **String** | First day, in each branch's own time zone. | [required] |
**to** | **String** | Last day, included. | [required] |
**branch_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**Vec<models::RiderReportRow>**](RiderReportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## unassign_rider

> unassign_rider(id)
Take an order back from its rider, before the customer has it.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_rider

> models::RiderRow update_rider(id, rider_update)
Rename a rider, move them between branches, or stop offering them orders. Orders already in their hands are theirs to finish.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**rider_update** | [**RiderUpdate**](RiderUpdate.md) |  | [required] |

### Return type

[**models::RiderRow**](RiderRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

