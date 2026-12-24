# \RiderAppApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**pair_rider_phone**](RiderAppApi.md#pair_rider_phone) | **POST** /rider/pair | Connect a phone to a rider, by the code the till shows.
[**rider_map**](RiderAppApi.md#rider_map) | **GET** /rider/map | The branch's map file (PMTiles), to keep on the phone.
[**rider_road**](RiderAppApi.md#rider_road) | **POST** /rider/orders/{id}/road | The road from the rider to where this order goes.
[**rider_state**](RiderAppApi.md#rider_state) | **GET** /rider/state | Everything the app draws.
[**say_at_the_door**](RiderAppApi.md#say_at_the_door) | **PUT** /rider/orders/{id}/door | Say how it went at one door, or take it back.
[**set_rider_push**](RiderAppApi.md#set_rider_push) | **PUT** /rider/push | Where this phone's notifications go, and in which language.
[**sign_out_rider_phone**](RiderAppApi.md#sign_out_rider_phone) | **DELETE** /rider/phone | Sign this phone out.



## pair_rider_phone

> models::RiderPaired pair_rider_phone(rider_pair_input)
Connect a phone to a rider, by the code the till shows.

It takes the place of the phone they had, and leaves the rider it was with.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**rider_pair_input** | [**RiderPairInput**](RiderPairInput.md) |  | [required] |

### Return type

[**models::RiderPaired**](RiderPaired.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_map

> Vec<u32> rider_map()
The branch's map file (PMTiles), to keep on the phone.

Asked for again only when its `ETag` is not the one in the state. A download that broke off goes on with `Range` and `If-Range`.

### Parameters

This endpoint does not need any parameter.

### Return type

**Vec<u32>**

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/vnd.pmtiles, application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_road

> models::RiderRoad rider_road(id, rider_road_input)
The road from the rider to where this order goes.

That is its customer, or back to the shop when it was cancelled or they said it was not delivered. The server picks the other end, so this is no routing service.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The order | [required] |
**rider_road_input** | [**RiderRoadInput**](RiderRoadInput.md) |  | [required] |

### Return type

[**models::RiderRoad**](RiderRoad.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_state

> models::RiderAppState rider_state()
Everything the app draws.

### Parameters

This endpoint does not need any parameter.

### Return type

[**models::RiderAppState**](RiderAppState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## say_at_the_door

> models::RiderAppState say_at_the_door(id, rider_door_input)
Say how it went at one door, or take it back.

`word: null` takes it back. It is about the trip named by `out_at`: when that is over (counted, cancelled, taken back, with another rider, out again) the answer is 409 `RIDER_ORDER_MOVED`, for good. Sent again, or arriving after a later one (`n`), it changes nothing.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The order | [required] |
**rider_door_input** | [**RiderDoorInput**](RiderDoorInput.md) |  | [required] |

### Return type

[**models::RiderAppState**](RiderAppState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## set_rider_push

> set_rider_push(rider_push_input)
Where this phone's notifications go, and in which language.

Sent again whenever either changes.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**rider_push_input** | [**RiderPushInput**](RiderPushInput.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## sign_out_rider_phone

> sign_out_rider_phone()
Sign this phone out.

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

