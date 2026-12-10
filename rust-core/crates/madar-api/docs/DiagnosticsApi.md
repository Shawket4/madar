# \DiagnosticsApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**close_request**](DiagnosticsApi.md#close_request) | **POST** /admin/diag/requests/{id}/close | 
[**complete_upload**](DiagnosticsApi.md#complete_upload) | **POST** /diag/uploads/{id}/complete | 
[**list_diag_requests**](DiagnosticsApi.md#list_diag_requests) | **GET** /admin/diag/requests | 
[**list_dumps**](DiagnosticsApi.md#list_dumps) | **GET** /admin/diag/dumps | 
[**list_releases**](DiagnosticsApi.md#list_releases) | **GET** /admin/diag/releases | 
[**list_targets**](DiagnosticsApi.md#list_targets) | **GET** /admin/diag/targets | 
[**open_request**](DiagnosticsApi.md#open_request) | **POST** /admin/diag/requests | 
[**put_chunk**](DiagnosticsApi.md#put_chunk) | **PUT** /diag/uploads/{id} | 
[**register_release**](DiagnosticsApi.md#register_release) | **POST** /internal/diag/releases | 
[**revoke_release**](DiagnosticsApi.md#revoke_release) | **POST** /admin/diag/releases/{id}/revoke | 
[**start_upload**](DiagnosticsApi.md#start_upload) | **POST** /diag/uploads | 
[**upload_status**](DiagnosticsApi.md#upload_status) | **GET** /diag/uploads/{id} | 



## close_request

> models::DiagRequest close_request(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The request | [required] |

### Return type

[**models::DiagRequest**](DiagRequest.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## complete_upload

> models::UploadDone complete_upload(id, x_madar_diag_release)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The upload | [required] |
**x_madar_diag_release** | **String** | The build's diagnostics secret | [required] |

### Return type

[**models::UploadDone**](UploadDone.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_diag_requests

> models::DiagRequestList list_diag_requests(state, org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**state** | Option<**String**> | `open` | `all` (default). |  |
**org_id** | Option<**uuid::Uuid**> |  |  |

### Return type

[**models::DiagRequestList**](DiagRequestList.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_dumps

> models::DiagDumpList list_dumps(org_id, state)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | Option<**uuid::Uuid**> |  |  |
**state** | Option<**String**> | `receiving` | `complete` | `abandoned` | `expired`. |  |

### Return type

[**models::DiagDumpList**](DiagDumpList.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_releases

> models::DiagReleaseList list_releases()


### Parameters

This endpoint does not need any parameter.

### Return type

[**models::DiagReleaseList**](DiagReleaseList.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_targets

> models::DiagTargets list_targets(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |

### Return type

[**models::DiagTargets**](DiagTargets.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## open_request

> models::DiagRequest open_request(open_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**open_request** | [**OpenRequest**](OpenRequest.md) |  | [required] |

### Return type

[**models::DiagRequest**](DiagRequest.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_chunk

> serde_json::Value put_chunk(id, offset, x_madar_diag_release, body)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The upload | [required] |
**offset** | **i64** | Where this chunk starts; must equal the bytes already stored. | [required] |
**x_madar_diag_release** | **String** | The build's diagnostics secret | [required] |
**body** | **String** | Raw bytes of the encrypted file, at most chunk_size | [required] |

### Return type

[**serde_json::Value**](serde_json::Value.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/octet-stream
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## register_release

> models::RegisteredRelease register_release(register_release)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**register_release** | [**RegisterRelease**](RegisterRelease.md) |  | [required] |

### Return type

[**models::RegisteredRelease**](RegisteredRelease.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## revoke_release

> models::DiagRelease revoke_release(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The release | [required] |

### Return type

[**models::DiagRelease**](DiagRelease.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## start_upload

> models::UploadStarted start_upload(x_madar_diag_release, start_upload, x_madar_device, x_madar_device_token)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_diag_release** | **String** | The build's diagnostics secret | [required] |
**start_upload** | [**StartUpload**](StartUpload.md) |  | [required] |
**x_madar_device** | Option<**String**> | The device id, with its credential or a session |  |
**x_madar_device_token** | Option<**String**> | The credential issued at activation |  |

### Return type

[**models::UploadStarted**](UploadStarted.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upload_status

> models::UploadProgress upload_status(id, x_madar_diag_release)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The upload | [required] |
**x_madar_diag_release** | **String** | The build's diagnostics secret | [required] |

### Return type

[**models::UploadProgress**](UploadProgress.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

