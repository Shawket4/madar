# \RidersApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**create_rider**](RidersApi.md#create_rider) | **POST** /riders | Add a rider. The name of someone who was stopped starts them again.
[**disconnect_rider_phone**](RidersApi.md#disconnect_rider_phone) | **DELETE** /riders/{id}/phone | Disconnect a rider's phone, at the till.
[**rider_link**](RidersApi.md#rider_link) | **GET** /riders/{id}/link | The address of a rider's page, for a code to scan. It opens for a day.
[**send_delivery_orders**](RidersApi.md#send_delivery_orders) | **POST** /delivery-orders/send | A rider takes these orders. All of them or none: an order that moved since the screen was drawn refuses the lot and is named. With `from_rider` they change hands; an order keeps the time it left the shop.
[**take_rider_hand_in**](RidersApi.md#take_rider_hand_in) | **POST** /rider-hand-ins | Take a rider's money.
[**update_rider**](RidersApi.md#update_rider) | **PATCH** /riders/{id} | Change a rider, or stop them. The orders they still have stay theirs until the money is in. Stopping them, or a new number, ends the links to their page made so far: that is what a lost phone needs. Stopping them also disconnects their phone; a new number does not.



## create_rider

> models::Rider create_rider(rider_input)
Add a rider. The name of someone who was stopped starts them again.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**rider_input** | [**RiderInput**](RiderInput.md) |  | [required] |

### Return type

[**models::Rider**](Rider.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## disconnect_rider_phone

> models::Rider disconnect_rider_phone(id)
Disconnect a rider's phone, at the till.

It is lost, or somebody else's now. One that is not connected stays so.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::Rider**](Rider.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## rider_link

> models::RiderLink rider_link(id)
The address of a rider's page, for a code to scan. It opens for a day.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::RiderLink**](RiderLink.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## send_delivery_orders

> models::OrdersSent send_delivery_orders(send_input)
A rider takes these orders. All of them or none: an order that moved since the screen was drawn refuses the lot and is named. With `from_rider` they change hands; an order keeps the time it left the shop.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**send_input** | [**SendInput**](SendInput.md) |  | [required] |

### Return type

[**models::OrdersSent**](OrdersSent.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## take_rider_hand_in

> models::HandInTaken take_rider_hand_in(hand_in_input)
Take a rider's money.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**hand_in_input** | [**HandInInput**](HandInInput.md) |  | [required] |

### Return type

[**models::HandInTaken**](HandInTaken.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_rider

> models::Rider update_rider(id, rider_patch)
Change a rider, or stop them. The orders they still have stay theirs until the money is in. Stopping them, or a new number, ends the links to their page made so far: that is what a lost phone needs. Stopping them also disconnects their phone; a new number does not.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**rider_patch** | [**RiderPatch**](RiderPatch.md) |  | [required] |

### Return type

[**models::Rider**](Rider.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

