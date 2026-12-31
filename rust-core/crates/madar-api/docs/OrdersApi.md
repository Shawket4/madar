# \OrdersApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**create_order**](OrdersApi.md#create_order) | **POST** /orders | 
[**export_orders**](OrdersApi.md#export_orders) | **GET** /orders/export | 
[**get_order**](OrdersApi.md#get_order) | **GET** /orders/{order_id} | 
[**list_orders**](OrdersApi.md#list_orders) | **GET** /orders | 
[**preview_recipe**](OrdersApi.md#preview_recipe) | **POST** /orders/preview-recipe | 
[**preview_void_lines**](OrdersApi.md#preview_void_lines) | **POST** /orders/{order_id}/void-lines/preview | 
[**void_lines**](OrdersApi.md#void_lines) | **POST** /orders/{order_id}/void-lines | 
[**void_order**](OrdersApi.md#void_order) | **POST** /orders/{order_id}/void | 



## create_order

> models::OrderFull create_order(create_order_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_order_request** | [**CreateOrderRequest**](CreateOrderRequest.md) |  | [required] |

### Return type

[**models::OrderFull**](OrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## export_orders

> models::ExportResponse export_orders(branch_id, till_id, teller_name, waiter_name, payment_method, status, from, to, order_type, service_mode, channel, customer_id, limit, offset)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  |  |
**till_id** | Option<**uuid::Uuid**> |  |  |
**teller_name** | Option<**String**> |  |  |
**waiter_name** | Option<**String**> | Filter by the WAITER who opened the ticket (ILIKE, partial match). |  |
**payment_method** | Option<**String**> |  |  |
**status** | Option<**String**> |  |  |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**order_type** | Option<**String**> | Filter by order origin: \"dine_in\" or \"delivery\" (as the orders list). The dashboards always sent the list's filter here; until 2026-12-04 it was ignored and a list filtered to delivery exported every order. |  |
**service_mode** | Option<**String**> | Filter by how the customer takes it: \"dine_in\" or \"takeaway\", as each order's own `service_mode` says (a delivery is \"takeaway\"). Additive. |  |
**channel** | Option<**String**> | Filter delivery orders by channel: \"in_mall\" or \"outside\" (as the list). |  |
**customer_id** | Option<**uuid::Uuid**> | One customer's orders (as the list). Additive. |  |
**limit** | Option<**u64**> | Read the export a page at a time: at most this many orders (1 to [`EXPORT_ORDERS_MAX_PAGE`]; more is clamped), newest first. Absent, the answer is every matching order in one body, as it always was. `total` and `summary` describe the whole export on every page; `ingredient_costs` covers the orders of the page it comes with. |  |
**offset** | Option<**u64**> | Orders to skip before the page (with `limit`; default 0). |  |

### Return type

[**models::ExportResponse**](ExportResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_order

> models::OrderFull get_order(order_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**order_id** | **uuid::Uuid** | Order ID | [required] |

### Return type

[**models::OrderFull**](OrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_orders

> models::PaginatedOrders list_orders(branch_id, till_id, updated_after, page, per_page, teller_name, waiter_name, payment_method, status, from, to, order_type, service_mode, channel, customer_id, include_items, exclude_items)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  |  |
**till_id** | Option<**uuid::Uuid**> |  |  |
**updated_after** | Option<**String**> |  |  |
**page** | Option<**i64**> |  |  |
**per_page** | Option<**i64**> |  |  |
**teller_name** | Option<**String**> |  |  |
**waiter_name** | Option<**String**> | Filter by the WAITER who opened the ticket (ILIKE, partial match). Matches only orders that carry a waiter (dine-in settled from a waiter's ticket). |  |
**payment_method** | Option<**String**> |  |  |
**status** | Option<**String**> |  |  |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**order_type** | Option<**String**> | Filter by order origin: \"dine_in\" or \"delivery\". |  |
**service_mode** | Option<**String**> | Filter by how the customer takes it: \"dine_in\" or \"takeaway\", as each order's own `service_mode` says (a delivery is \"takeaway\"). Additive. |  |
**channel** | Option<**String**> | Filter delivery orders by channel: \"in_mall\" or \"outside\". |  |
**customer_id** | Option<**uuid::Uuid**> | One customer's orders. Additive. |  |
**include_items** | Option<**bool**> | When true, each order in `data` embeds its full line items (addons/optionals) — the response shape becomes [PaginatedOrdersFull]. Lets offline-first clients cache complete orders in one round trip instead of fetching each order separately. |  |
**exclude_items** | Option<**String**> | Comma-separated menu_item UUIDs left out of the summary's `line_items` count (units sold) — e.g. water bottles or service pseudo-items that inflate it. Affects ONLY that KPI: revenue, order counts, and the order rows themselves are untouched. |  |

### Return type

[**models::PaginatedOrders**](PaginatedOrders.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## preview_recipe

> Vec<models::PreviewIngredient> preview_recipe(preview_recipe_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**preview_recipe_request** | [**PreviewRecipeRequest**](PreviewRecipeRequest.md) |  | [required] |

### Return type

[**Vec<models::PreviewIngredient>**](PreviewIngredient.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## preview_void_lines

> models::VoidPreview preview_void_lines(order_id, void_preview_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**order_id** | **uuid::Uuid** | Order ID | [required] |
**void_preview_request** | [**VoidPreviewRequest**](VoidPreviewRequest.md) |  | [required] |

### Return type

[**models::VoidPreview**](VoidPreview.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## void_lines

> models::VoidLinesResult void_lines(order_id, void_lines_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**order_id** | **uuid::Uuid** | Order ID | [required] |
**void_lines_request** | [**VoidLinesRequest**](VoidLinesRequest.md) |  | [required] |

### Return type

[**models::VoidLinesResult**](VoidLinesResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## void_order

> models::Order void_order(order_id, void_order_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**order_id** | **uuid::Uuid** | Order ID | [required] |
**void_order_request** | [**VoidOrderRequest**](VoidOrderRequest.md) |  | [required] |

### Return type

[**models::Order**](Order.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

