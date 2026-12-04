# \OrderFlowPublicApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**order_flow_track**](OrderFlowPublicApi.md#order_flow_track) | **GET** /public/order-flow/{token} | The order a receipt's tracking QR points at: its steps, for the customer.



## order_flow_track

> models::FlowTrack order_flow_track(token)
The order a receipt's tracking QR points at: its steps, for the customer.

The token is on the receipt and names nothing else. 404 for a token that was never issued.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**token** | **uuid::Uuid** | The receipt's tracking token | [required] |

### Return type

[**models::FlowTrack**](FlowTrack.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

