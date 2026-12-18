# \OrderFlowApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**order_flow_live**](OrderFlowApi.md#order_flow_live) | **GET** /order-flow/live | A branch's orders not yet handed over (the dashboards' live view; the till reads the same rows from its feed, type `order_flow`).
[**order_flow_order_steps**](OrderFlowApi.md#order_flow_order_steps) | **GET** /order-flow/orders/{order_id} | The steps of one sale, with times and who tapped.
[**order_flow_tap**](OrderFlowApi.md#order_flow_tap) | **POST** /order-flow/events | Tap an order: hand it over, undo that, or close every round of a bill.



## order_flow_live

> models::FlowLive order_flow_live(branch_id)
A branch's orders not yet handed over (the dashboards' live view; the till reads the same rows from its feed, type `order_flow`).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::FlowLive**](FlowLive.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## order_flow_order_steps

> models::FlowOrderSteps order_flow_order_steps(order_id)
The steps of one sale, with times and who tapped.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**order_id** | **uuid::Uuid** | Order ID | [required] |

### Return type

[**models::FlowOrderSteps**](FlowOrderSteps.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## order_flow_tap

> models::FlowTapResponse order_flow_tap(flow_tap_body)
Tap an order: hand it over, undo that, or close every round of a bill.

Needs `orders.create` at the branch, or `tickets.edit` (a waiter). Never refused for state: a tap that changes nothing answers 200 with no units.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**flow_tap_body** | [**FlowTapBody**](FlowTapBody.md) |  | [required] |

### Return type

[**models::FlowTapResponse**](FlowTapResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

