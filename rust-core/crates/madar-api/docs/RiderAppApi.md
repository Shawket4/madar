# \RiderAppApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**rider_accept**](RiderAppApi.md#rider_accept) | **POST** /rider/assignments/{id}/accept | Take an offered order.
[**rider_decline**](RiderAppApi.md#rider_decline) | **POST** /rider/assignments/{id}/decline | Turn an offer down, or hand an order back before picking it up.
[**rider_deliver**](RiderAppApi.md#rider_deliver) | **POST** /rider/assignments/{id}/deliver | The customer has it. The sale is booked when the till takes the money in.
[**rider_fail**](RiderAppApi.md#rider_fail) | **POST** /rider/assignments/{id}/fail | The customer could not be reached, or would not take it.
[**rider_pickup**](RiderAppApi.md#rider_pickup) | **POST** /rider/assignments/{id}/pickup | The order left the branch with the rider.
[**rider_refresh**](RiderAppApi.md#rider_refresh) | **POST** /rider/refresh | A new hour on the same phone.
[**rider_request_code**](RiderAppApi.md#rider_request_code) | **POST** /rider/code | Send a sign-in code by WhatsApp.
[**rider_return**](RiderAppApi.md#rider_return) | **POST** /rider/assignments/{id}/return | The branch has the undelivered food back.
[**rider_road**](RiderAppApi.md#rider_road) | **POST** /rider/assignments/{id}/road | The road from the rider to the next stop of their own ride: the branch until pickup (and when bringing food back), then the customer. The server picks the stop, so this is never a free routing service.
[**rider_set_online**](RiderAppApi.md#rider_set_online) | **PUT** /rider/online | 
[**rider_sign_in**](RiderAppApi.md#rider_sign_in) | **POST** /rider/sign-in | Trade the code for a session on this phone; any other phone is signed out.
[**rider_sign_out**](RiderAppApi.md#rider_sign_out) | **POST** /rider/sign-out | Sign this phone out and go off shift.
[**rider_state**](RiderAppApi.md#rider_state) | **GET** /rider/state | Everything the app draws.



## rider_accept

> models::RiderState rider_accept(id)
Take an offered order.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_decline

> models::RiderState rider_decline(id)
Turn an offer down, or hand an order back before picking it up.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_deliver

> models::RiderState rider_deliver(id)
The customer has it. The sale is booked when the till takes the money in.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_fail

> models::RiderState rider_fail(id, fail_input)
The customer could not be reached, or would not take it.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**fail_input** | [**FailInput**](FailInput.md) |  | [required] |

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_pickup

> models::RiderState rider_pickup(id)
The order left the branch with the rider.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_refresh

> models::RiderSession rider_refresh(rider_refresh)
A new hour on the same phone.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**rider_refresh** | [**RiderRefresh**](RiderRefresh.md) |  | [required] |

### Return type

[**models::RiderSession**](RiderSession.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_request_code

> models::CodeSent rider_request_code(code_request)
Send a sign-in code by WhatsApp.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**code_request** | [**CodeRequest**](CodeRequest.md) |  | [required] |

### Return type

[**models::CodeSent**](CodeSent.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_return

> models::RiderState rider_return(id)
The branch has the undelivered food back.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_road

> models::RiderRoad rider_road(id, rider_position)
The road from the rider to the next stop of their own ride: the branch until pickup (and when bringing food back), then the customer. The server picks the stop, so this is never a free routing service.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**rider_position** | [**RiderPosition**](RiderPosition.md) |  | [required] |

### Return type

[**models::RiderRoad**](RiderRoad.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_set_online

> models::RiderState rider_set_online(online_input)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**online_input** | [**OnlineInput**](OnlineInput.md) |  | [required] |

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_sign_in

> models::RiderSession rider_sign_in(code_verify)
Trade the code for a session on this phone; any other phone is signed out.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**code_verify** | [**CodeVerify**](CodeVerify.md) |  | [required] |

### Return type

[**models::RiderSession**](RiderSession.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_sign_out

> rider_sign_out()
Sign this phone out and go off shift.

### Parameters

This endpoint does not need any parameter.

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_state

> models::RiderState rider_state()
Everything the app draws.

### Parameters

This endpoint does not need any parameter.

### Return type

[**models::RiderState**](RiderState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

