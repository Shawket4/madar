# \RiderPageApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**rider_page**](RiderPageApi.md#rider_page) | **GET** /public/rider/page | Everything a rider's page draws. The key comes in `X-Rider-Token`.



## rider_page

> models::RiderPage rider_page(x_rider_token)
Everything a rider's page draws. The key comes in `X-Rider-Token`.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_rider_token** | **String** | The key from the link (after the #) | [required] |

### Return type

[**models::RiderPage**](RiderPage.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

