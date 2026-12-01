# \ExportsApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**render_pdf**](ExportsApi.md#render_pdf) | **POST** /exports/pdf | Print a dashboard's export as a PDF.



## render_pdf

> Vec<u32> render_pdf(print_doc)
Print a dashboard's export as a PDF.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**print_doc** | [**PrintDoc**](PrintDoc.md) |  | [required] |

### Return type

**Vec<u32>**

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/pdf, application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

