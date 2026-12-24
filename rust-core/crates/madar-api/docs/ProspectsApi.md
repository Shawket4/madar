# \ProspectsApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**add_note**](ProspectsApi.md#add_note) | **POST** /admin/prospects/{id}/notes | Add a note to a prospect's history.
[**approve_batch**](ProspectsApi.md#approve_batch) | **POST** /admin/prospects/batch/approve | Approve a week's batch: stamps its picked rows (the collector then makes their demo shops).
[**collector_token**](ProspectsApi.md#collector_token) | **POST** /admin/prospects/collector-token | Mint the collector's token: a `service` session of the calling super admin, 90 days, whose token reaches only `/admin/prospects*` (JwtMiddleware refuses it anywhere else, and it cannot mint another).
[**delete_demo**](ProspectsApi.md#delete_demo) | **DELETE** /admin/prospects/{id}/demo | Put the demo shop away (once the real shop is live): the org is soft-deleted, the link cleared, `demo_deleted` written.
[**funnel**](ProspectsApi.md#funnel) | **GET** /admin/prospects/funnel | The weekly funnel: per week (Saturday, Cairo), how many prospects entered each stage, from the `stage_changed` events; plus by area, and the current stage totals.
[**get_prospect**](ProspectsApi.md#get_prospect) | **GET** /admin/prospects/{id} | One prospect with its history, newest first.
[**import_prospects**](ProspectsApi.md#import_prospects) | **POST** /admin/prospects/import | The collector's list: upsert by Google place id, else Talabat link. An update writes only the fields sent non-null and never the pipeline's (stage, notes, follow-up, draft, batch, demo, converted).
[**list_prospects**](ProspectsApi.md#list_prospects) | **GET** /admin/prospects | The pipeline, best fit first.
[**message_opened**](ProspectsApi.md#message_opened) | **POST** /admin/prospects/{id}/message-opened | The owner opened Instagram or WhatsApp to send the draft (logged only: the server never sends anything).
[**patch_prospect**](ProspectsApi.md#patch_prospect) | **PATCH** /admin/prospects/{id} | Move a prospect, or edit what the owner keeps on it.
[**pick_batch**](ProspectsApi.md#pick_batch) | **POST** /admin/prospects/batch | The week's batch: each pick still in `new` moves to `picked` with its draft (others are skipped).
[**put_menu**](ProspectsApi.md#put_menu) | **PUT** /admin/prospects/{id}/menu | Store a café's Talabat menu (and its photos' CDN URLs) for its demo shop. Replaces the one stored before.
[**request_demo**](ProspectsApi.md#request_demo) | **POST** /admin/prospects/{id}/demo | Make the demo shop now: the first one, or a retry after a failure.



## add_note

> models::ProspectEvent add_note(id, prospect_note_request)
Add a note to a prospect's history.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Prospect id | [required] |
**prospect_note_request** | [**ProspectNoteRequest**](ProspectNoteRequest.md) |  | [required] |

### Return type

[**models::ProspectEvent**](ProspectEvent.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## approve_batch

> models::ProspectApproveResult approve_batch(prospect_approve_request)
Approve a week's batch: stamps its picked rows (the collector then makes their demo shops).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**prospect_approve_request** | [**ProspectApproveRequest**](ProspectApproveRequest.md) |  | [required] |

### Return type

[**models::ProspectApproveResult**](ProspectApproveResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## collector_token

> models::ProspectCollectorToken collector_token(prospect_collector_token_request)
Mint the collector's token: a `service` session of the calling super admin, 90 days, whose token reaches only `/admin/prospects*` (JwtMiddleware refuses it anywhere else, and it cannot mint another).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**prospect_collector_token_request** | [**ProspectCollectorTokenRequest**](ProspectCollectorTokenRequest.md) |  | [required] |

### Return type

[**models::ProspectCollectorToken**](ProspectCollectorToken.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_demo

> models::Prospect delete_demo(id)
Put the demo shop away (once the real shop is live): the org is soft-deleted, the link cleared, `demo_deleted` written.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Prospect id | [required] |

### Return type

[**models::Prospect**](Prospect.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## funnel

> models::ProspectFunnel funnel(weeks)
The weekly funnel: per week (Saturday, Cairo), how many prospects entered each stage, from the `stage_changed` events; plus by area, and the current stage totals.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**weeks** | Option<**i64**> | Default 12, at most 52. |  |

### Return type

[**models::ProspectFunnel**](ProspectFunnel.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_prospect

> models::ProspectDetail get_prospect(id)
One prospect with its history, newest first.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Prospect id | [required] |

### Return type

[**models::ProspectDetail**](ProspectDetail.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## import_prospects

> models::ProspectImportResult import_prospects(prospect_import_request)
The collector's list: upsert by Google place id, else Talabat link. An update writes only the fields sent non-null and never the pipeline's (stage, notes, follow-up, draft, batch, demo, converted).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**prospect_import_request** | [**ProspectImportRequest**](ProspectImportRequest.md) |  | [required] |

### Return type

[**models::ProspectImportResult**](ProspectImportResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_prospects

> models::ProspectPage list_prospects(stage, area, batch_week, due, q, limit, offset)
The pipeline, best fit first.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**stage** | Option<**String**> | A stage (`new`, `picked`, …). |  |
**area** | Option<**String**> | An area (`october_zayed`, `new_cairo`, `maadi`, `central`). |  |
**batch_week** | Option<**String**> | A week's Saturday, `YYYY-MM-DD`. |  |
**due** | Option<**bool**> | `true`: only rows whose next follow-up is today (Cairo) or earlier. |  |
**q** | Option<**String**> | Matches the name (English or Arabic). |  |
**limit** | Option<**i64**> | Default 50, at most 500. |  |
**offset** | Option<**i64**> |  |  |

### Return type

[**models::ProspectPage**](ProspectPage.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## message_opened

> models::ProspectEvent message_opened(id, prospect_message_opened_request)
The owner opened Instagram or WhatsApp to send the draft (logged only: the server never sends anything).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Prospect id | [required] |
**prospect_message_opened_request** | [**ProspectMessageOpenedRequest**](ProspectMessageOpenedRequest.md) |  | [required] |

### Return type

[**models::ProspectEvent**](ProspectEvent.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## patch_prospect

> models::Prospect patch_prospect(id, patch_prospect)
Move a prospect, or edit what the owner keeps on it.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Prospect id | [required] |
**patch_prospect** | [**PatchProspect**](PatchProspect.md) |  | [required] |

### Return type

[**models::Prospect**](Prospect.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## pick_batch

> models::ProspectBatchResult pick_batch(prospect_batch_request)
The week's batch: each pick still in `new` moves to `picked` with its draft (others are skipped).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**prospect_batch_request** | [**ProspectBatchRequest**](ProspectBatchRequest.md) |  | [required] |

### Return type

[**models::ProspectBatchResult**](ProspectBatchResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_menu

> models::ProspectMenuResult put_menu(id, prospect_menu_request)
Store a café's Talabat menu (and its photos' CDN URLs) for its demo shop. Replaces the one stored before.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Prospect id | [required] |
**prospect_menu_request** | [**ProspectMenuRequest**](ProspectMenuRequest.md) |  | [required] |

### Return type

[**models::ProspectMenuResult**](ProspectMenuResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## request_demo

> models::ProspectDemoQueued request_demo(id)
Make the demo shop now: the first one, or a retry after a failure.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Prospect id | [required] |

### Return type

[**models::ProspectDemoQueued**](ProspectDemoQueued.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

