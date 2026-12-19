# \ProductionApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**cancel_production_order**](ProductionApi.md#cancel_production_order) | **POST** /production/orders/{id}/cancel | 
[**complete_production_order**](ProductionApi.md#complete_production_order) | **POST** /production/orders/{id}/complete | 
[**create_production_bom**](ProductionApi.md#create_production_bom) | **POST** /production/orgs/{org_id}/boms | 
[**create_production_bom_version**](ProductionApi.md#create_production_bom_version) | **POST** /production/boms/{id}/versions | 
[**create_production_order**](ProductionApi.md#create_production_order) | **POST** /production/branches/{branch_id}/orders | 
[**get_factory_today**](ProductionApi.md#get_factory_today) | **GET** /production/branches/{branch_id}/today | `GET /production/branches/{branch_id}/today`: the factory's day.
[**get_production_bom**](ProductionApi.md#get_production_bom) | **GET** /production/boms/{id} | 
[**get_production_labels**](ProductionApi.md#get_production_labels) | **GET** /production/orders/{id}/labels | `GET /production/orders/{id}/labels?lang=en|ar&copies=`: the batch's labels.
[**get_production_order**](ProductionApi.md#get_production_order) | **GET** /production/orders/{id} | 
[**get_production_plan**](ProductionApi.md#get_production_plan) | **GET** /production/branches/{branch_id}/plan | `GET /production/branches/{branch_id}/plan`: what to make, a list only.
[**get_stock_age**](ProductionApi.md#get_stock_age) | **GET** /production/branches/{branch_id}/stock-age | `GET /production/branches/{branch_id}/stock-age`: how old each shelf-life item's stock is at any location.
[**list_production_boms**](ProductionApi.md#list_production_boms) | **GET** /production/orgs/{org_id}/boms | 
[**list_production_locations**](ProductionApi.md#list_production_locations) | **GET** /production/orgs/{org_id}/locations | 
[**list_production_orders**](ProductionApi.md#list_production_orders) | **GET** /production/branches/{branch_id}/orders | 
[**list_production_products**](ProductionApi.md#list_production_products) | **GET** /production/orgs/{org_id}/products | 
[**preview_production_order**](ProductionApi.md#preview_production_order) | **POST** /production/orders/{id}/preview | 
[**production_report_consumption**](ProductionApi.md#production_report_consumption) | **GET** /production/orgs/{org_id}/reports/consumption | `GET /production/orgs/{org_id}/reports/consumption`: what production used, by ingredient.
[**production_report_cost_trend**](ProductionApi.md#production_report_cost_trend) | **GET** /production/orgs/{org_id}/reports/cost-trend | `GET /production/orgs/{org_id}/reports/cost-trend`: each done order's unit cost over time.
[**production_report_output**](ProductionApi.md#production_report_output) | **GET** /production/orgs/{org_id}/reports/output | `GET /production/orgs/{org_id}/reports/output`: what was made, by product and day.
[**production_report_variance**](ProductionApi.md#production_report_variance) | **GET** /production/orgs/{org_id}/reports/variance | `GET /production/orgs/{org_id}/reports/variance`: expected against actual use, by product and ingredient.
[**production_report_yield**](ProductionApi.md#production_report_yield) | **GET** /production/orgs/{org_id}/reports/yield | `GET /production/orgs/{org_id}/reports/yield`: planned against good and scrap, by product.
[**start_production_order**](ProductionApi.md#start_production_order) | **POST** /production/orders/{id}/start | 
[**update_production_bom**](ProductionApi.md#update_production_bom) | **PATCH** /production/boms/{id} | 
[**update_production_item**](ProductionApi.md#update_production_item) | **PATCH** /production/items/{org_ingredient_id} | 
[**update_production_order**](ProductionApi.md#update_production_order) | **PATCH** /production/orders/{id} | 
[**void_production_order**](ProductionApi.md#void_production_order) | **POST** /production/orders/{id}/void | 



## cancel_production_order

> models::ProductionOrder cancel_production_order(id, cancel_production_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Production order ID | [required] |
**cancel_production_request** | [**CancelProductionRequest**](CancelProductionRequest.md) |  | [required] |

### Return type

[**models::ProductionOrder**](ProductionOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## complete_production_order

> models::ProductionCompleted complete_production_order(id, complete_production_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Production order ID | [required] |
**complete_production_request** | [**CompleteProductionRequest**](CompleteProductionRequest.md) |  | [required] |

### Return type

[**models::ProductionCompleted**](ProductionCompleted.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_production_bom

> models::ProductionBom create_production_bom(org_id, create_bom_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**create_bom_request** | [**CreateBomRequest**](CreateBomRequest.md) |  | [required] |

### Return type

[**models::ProductionBom**](ProductionBom.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_production_bom_version

> models::ProductionBom create_production_bom_version(id, create_bom_version_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | BOM ID (any version of the product) | [required] |
**create_bom_version_request** | [**CreateBomVersionRequest**](CreateBomVersionRequest.md) |  | [required] |

### Return type

[**models::ProductionBom**](ProductionBom.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_production_order

> models::ProductionOrder create_production_order(branch_id, create_production_order_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | The producing location | [required] |
**create_production_order_request** | [**CreateProductionOrderRequest**](CreateProductionOrderRequest.md) |  | [required] |

### Return type

[**models::ProductionOrder**](ProductionOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_factory_today

> models::FactoryToday get_factory_today(branch_id)
`GET /production/branches/{branch_id}/today`: the factory's day.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | The producing location | [required] |

### Return type

[**models::FactoryToday**](FactoryToday.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_production_bom

> models::ProductionBom get_production_bom(id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | BOM ID | [required] |
**branch_id** | Option<**uuid::Uuid**> | Show costs at this location (else the org's cost). |  |

### Return type

[**models::ProductionBom**](ProductionBom.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_production_labels

> Vec<u32> get_production_labels(id, lang, copies)
`GET /production/orders/{id}/labels?lang=en|ar&copies=`: the batch's labels.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The production order | [required] |
**lang** | Option<**String**> | `en` (default) or `ar`. |  |
**copies** | Option<**i64**> | How many labels; default = the good quantity rounded up, at most 500. |  |

### Return type

**Vec<u32>**

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/pdf, application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_production_order

> models::ProductionOrder get_production_order(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Production order ID | [required] |

### Return type

[**models::ProductionOrder**](ProductionOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_production_plan

> Vec<models::ProductionPlanRow> get_production_plan(branch_id)
`GET /production/branches/{branch_id}/plan`: what to make, a list only.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | The producing location | [required] |

### Return type

[**Vec<models::ProductionPlanRow>**](ProductionPlanRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_stock_age

> Vec<models::StockAgeRow> get_stock_age(branch_id)
`GET /production/branches/{branch_id}/stock-age`: how old each shelf-life item's stock is at any location.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Any location | [required] |

### Return type

[**Vec<models::StockAgeRow>**](StockAgeRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_production_boms

> Vec<models::ProductionBom> list_production_boms(org_id, output_item_id, include_inactive, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**output_item_id** | Option<**uuid::Uuid**> | Only this product's versions. |  |
**include_inactive** | Option<**bool**> | Include versions that are not active (default: active only). |  |
**branch_id** | Option<**uuid::Uuid**> | Show costs at this location (else the org's cost). |  |

### Return type

[**Vec<models::ProductionBom>**](ProductionBom.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_production_locations

> Vec<models::ProductionLocation> list_production_locations(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**Vec<models::ProductionLocation>**](ProductionLocation.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_production_orders

> Vec<models::ProductionOrder> list_production_orders(branch_id, status, from, to, limit, offset)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID; the nil UUID = every producing location of the caller's org | [required] |
**status** | Option<**String**> | draft | in_progress | done | cancelled | voided; absent = all. |  |
**from** | Option<**String**> | Created at or after this instant (RFC 3339). |  |
**to** | Option<**String**> | Created before this instant (RFC 3339). |  |
**limit** | Option<**i64**> | Default 100, at most 500. |  |
**offset** | Option<**i64**> |  |  |

### Return type

[**Vec<models::ProductionOrder>**](ProductionOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_production_products

> Vec<models::ProductionProduct> list_production_products(org_id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**branch_id** | Option<**uuid::Uuid**> | Show costs at this location (else the org's cost). |  |

### Return type

[**Vec<models::ProductionProduct>**](ProductionProduct.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## preview_production_order

> models::ProductionPreview preview_production_order(id, complete_production_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Production order ID | [required] |
**complete_production_request** | [**CompleteProductionRequest**](CompleteProductionRequest.md) |  | [required] |

### Return type

[**models::ProductionPreview**](ProductionPreview.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## production_report_consumption

> Vec<models::ConsumptionReportRow> production_report_consumption(org_id, from, to, branch_id, output_item_id)
`GET /production/orgs/{org_id}/reports/consumption`: what production used, by ingredient.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | The organization | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> | One producing location; default every one the caller may read. |  |
**output_item_id** | Option<**uuid::Uuid**> | One product. |  |

### Return type

[**Vec<models::ConsumptionReportRow>**](ConsumptionReportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## production_report_cost_trend

> Vec<models::CostTrendReportRow> production_report_cost_trend(org_id, from, to, branch_id, output_item_id)
`GET /production/orgs/{org_id}/reports/cost-trend`: each done order's unit cost over time.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | The organization | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> | One producing location; default every one the caller may read. |  |
**output_item_id** | Option<**uuid::Uuid**> | One product. |  |

### Return type

[**Vec<models::CostTrendReportRow>**](CostTrendReportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## production_report_output

> Vec<models::OutputReportRow> production_report_output(org_id, from, to, branch_id, output_item_id)
`GET /production/orgs/{org_id}/reports/output`: what was made, by product and day.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | The organization | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> | One producing location; default every one the caller may read. |  |
**output_item_id** | Option<**uuid::Uuid**> | One product. |  |

### Return type

[**Vec<models::OutputReportRow>**](OutputReportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## production_report_variance

> Vec<models::VarianceReportRow> production_report_variance(org_id, from, to, branch_id, output_item_id)
`GET /production/orgs/{org_id}/reports/variance`: expected against actual use, by product and ingredient.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | The organization | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> | One producing location; default every one the caller may read. |  |
**output_item_id** | Option<**uuid::Uuid**> | One product. |  |

### Return type

[**Vec<models::VarianceReportRow>**](VarianceReportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## production_report_yield

> Vec<models::YieldReportRow> production_report_yield(org_id, from, to, branch_id, output_item_id)
`GET /production/orgs/{org_id}/reports/yield`: planned against good and scrap, by product.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | The organization | [required] |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> | One producing location; default every one the caller may read. |  |
**output_item_id** | Option<**uuid::Uuid**> | One product. |  |

### Return type

[**Vec<models::YieldReportRow>**](YieldReportRow.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## start_production_order

> models::ProductionOrder start_production_order(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Production order ID | [required] |

### Return type

[**models::ProductionOrder**](ProductionOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_production_bom

> models::ProductionBom update_production_bom(id, update_bom_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | BOM ID | [required] |
**update_bom_request** | [**UpdateBomRequest**](UpdateBomRequest.md) |  | [required] |

### Return type

[**models::ProductionBom**](ProductionBom.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_production_item

> models::ProductionProduct update_production_item(org_ingredient_id, update_production_item_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_ingredient_id** | **uuid::Uuid** | Ingredient ID | [required] |
**update_production_item_request** | [**UpdateProductionItemRequest**](UpdateProductionItemRequest.md) |  | [required] |

### Return type

[**models::ProductionProduct**](ProductionProduct.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_production_order

> models::ProductionOrder update_production_order(id, update_production_order_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Production order ID | [required] |
**update_production_order_request** | [**UpdateProductionOrderRequest**](UpdateProductionOrderRequest.md) |  | [required] |

### Return type

[**models::ProductionOrder**](ProductionOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## void_production_order

> models::ProductionOrder void_production_order(id, void_production_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Production order ID | [required] |
**void_production_request** | [**VoidProductionRequest**](VoidProductionRequest.md) |  | [required] |

### Return type

[**models::ProductionOrder**](ProductionOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

