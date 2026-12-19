# \PurchasingApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**approve_purchase_order**](PurchasingApi.md#approve_purchase_order) | **POST** /purchasing/orders/{id}/approve | Approve an order that waits for approval: `to_approve → ordered`. The order's competing quotes are cancelled.
[**cancel_purchase_order**](PurchasingApi.md#cancel_purchase_order) | **POST** /purchasing/orders/{id}/cancel | 
[**close_purchase_order_short**](PurchasingApi.md#close_purchase_order_short) | **POST** /purchasing/orders/{id}/close-short | Close a part-received order without the rest: `partially_received → received`, with the reason. What is missing stays recorded as not received.
[**create_price_line**](PurchasingApi.md#create_price_line) | **POST** /purchasing/orgs/{org_id}/price-lines | 
[**create_purchase_order**](PurchasingApi.md#create_purchase_order) | **POST** /purchasing/branches/{branch_id}/orders | 
[**create_return**](PurchasingApi.md#create_return) | **POST** /purchasing/branches/{branch_id}/returns | Return stock to a supplier: decrements branch stock and posts a 'purchase_return' movement per line, recorded as a goods receipt with is_return = true. Returns remove stock at its current cost (WAC unchanged).
[**create_supplier**](PurchasingApi.md#create_supplier) | **POST** /purchasing/orgs/{org_id}/suppliers | 
[**delete_price_line**](PurchasingApi.md#delete_price_line) | **DELETE** /purchasing/price-lines/{id} | 
[**delete_supplier**](PurchasingApi.md#delete_supplier) | **DELETE** /purchasing/suppliers/{id} | 
[**get_purchase_order**](PurchasingApi.md#get_purchase_order) | **GET** /purchasing/orders/{id} | 
[**get_purchase_price**](PurchasingApi.md#get_purchase_price) | **GET** /purchasing/orgs/{org_id}/price | What an order line should cost: the supplier price list, else the item's last price, else nothing. `qty` is in `purchase_unit`; the list is asked in stock units (`qty × the unit's factor`), so a minimum set in sacks is met by the same amount asked in kilos.
[**list_org_purchase_orders**](PurchasingApi.md#list_org_purchase_orders) | **GET** /purchasing/orgs/{org_id}/orders | 
[**list_po_receipts**](PurchasingApi.md#list_po_receipts) | **GET** /purchasing/orders/{id}/receipts | Per-delivery goods-receipt records for a purchase order (multi-shipment audit trail, each with the actual received quantity + cost per line).
[**list_price_lines**](PurchasingApi.md#list_price_lines) | **GET** /purchasing/orgs/{org_id}/price-lines | 
[**list_purchase_last_prices**](PurchasingApi.md#list_purchase_last_prices) | **GET** /purchasing/orgs/{org_id}/last-prices | The last price paid per ingredient, to prefill a new purchase order line.
[**list_purchase_order_alternatives**](PurchasingApi.md#list_purchase_order_alternatives) | **GET** /purchasing/orders/{id}/alternatives | The order and the competing quotes of the same need (one group), each with its total, so they can be compared side by side.
[**list_purchase_orders**](PurchasingApi.md#list_purchase_orders) | **GET** /purchasing/branches/{branch_id}/orders | 
[**list_purchase_returns**](PurchasingApi.md#list_purchase_returns) | **GET** /purchasing/branches/{branch_id}/returns | Supplier returns of a branch (the nil UUID: every branch the caller may read), newest first, optionally one supplier and a time window.
[**list_suppliers**](PurchasingApi.md#list_suppliers) | **GET** /purchasing/orgs/{org_id}/suppliers | 
[**receive_purchase_order**](PurchasingApi.md#receive_purchase_order) | **POST** /purchasing/orders/{id}/receive | 
[**reject_purchase_order**](PurchasingApi.md#reject_purchase_order) | **POST** /purchasing/orders/{id}/reject | Send an order that waits for approval back to its author with a note: `to_approve → draft`.
[**reorder_suggestions**](PurchasingApi.md#reorder_suggestions) | **GET** /purchasing/branches/{branch_id}/reorder-suggestions | Ingredients at/below their reorder point (`par_min`), with the quantity to reach the order-up-to level (`par_max`) after what is already on order or on the way, rounded up to whole packs, grouped by location and the ingredient's default supplier: the basis for one-click \"create PO\". The nil UUID means every location the caller may read.
[**send_purchase_order**](PurchasingApi.md#send_purchase_order) | **POST** /purchasing/orders/{id}/send | Record that the order (or the quote request, while it is a draft) was sent to the supplier. The status does not change.
[**submit_purchase_order**](PurchasingApi.md#submit_purchase_order) | **POST** /purchasing/orders/{id}/submit | Place a draft PO with the supplier: `draft → ordered`. Makes \"ordered, awaiting goods\" a distinct, queryable state (outstanding-orders views) vs a draft still being built. Receiving is still allowed directly from draft for workflows that don't formally place orders first.
[**update_price_line**](PurchasingApi.md#update_price_line) | **PATCH** /purchasing/price-lines/{id} | 
[**update_purchase_order**](PurchasingApi.md#update_purchase_order) | **PATCH** /purchasing/orders/{id} | Edit a draft, or an order waiting for approval (which goes back to draft: submit it again). A field left out is unchanged, a nullable one sent as `null` is cleared; `lines`, when sent, replaces every line.
[**update_supplier**](PurchasingApi.md#update_supplier) | **PATCH** /purchasing/suppliers/{id} | 



## approve_purchase_order

> models::PurchaseOrderFull approve_purchase_order(id, approve_purchase_order_request)
Approve an order that waits for approval: `to_approve → ordered`. The order's competing quotes are cancelled.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**approve_purchase_order_request** | [**ApprovePurchaseOrderRequest**](ApprovePurchaseOrderRequest.md) |  | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## cancel_purchase_order

> models::PurchaseOrder cancel_purchase_order(id, cancel_purchase_order_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**cancel_purchase_order_request** | Option<[**CancelPurchaseOrderRequest**](CancelPurchaseOrderRequest.md)> | Optional: why it is cancelled |  |

### Return type

[**models::PurchaseOrder**](PurchaseOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## close_purchase_order_short

> models::PurchaseOrderFull close_purchase_order_short(id, close_purchase_order_short_request)
Close a part-received order without the rest: `partially_received → received`, with the reason. What is missing stays recorded as not received.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**close_purchase_order_short_request** | [**ClosePurchaseOrderShortRequest**](ClosePurchaseOrderShortRequest.md) |  | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_price_line

> models::SupplierPriceLine create_price_line(org_id, create_price_line_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**create_price_line_request** | [**CreatePriceLineRequest**](CreatePriceLineRequest.md) |  | [required] |

### Return type

[**models::SupplierPriceLine**](SupplierPriceLine.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_purchase_order

> models::PurchaseOrderFull create_purchase_order(branch_id, create_purchase_order_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |
**create_purchase_order_request** | [**CreatePurchaseOrderRequest**](CreatePurchaseOrderRequest.md) |  | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_return

> models::GoodsReceipt create_return(branch_id, create_return_request)
Return stock to a supplier: decrements branch stock and posts a 'purchase_return' movement per line, recorded as a goods receipt with is_return = true. Returns remove stock at its current cost (WAC unchanged).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |
**create_return_request** | [**CreateReturnRequest**](CreateReturnRequest.md) |  | [required] |

### Return type

[**models::GoodsReceipt**](GoodsReceipt.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_supplier

> models::Supplier create_supplier(org_id, create_supplier_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**create_supplier_request** | [**CreateSupplierRequest**](CreateSupplierRequest.md) |  | [required] |

### Return type

[**models::Supplier**](Supplier.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_price_line

> delete_price_line(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Price line ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_supplier

> delete_supplier(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_purchase_order

> models::PurchaseOrderFull get_purchase_order(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_purchase_price

> models::PriceQuote get_purchase_price(org_id, org_ingredient_id, qty, purchase_unit, supplier_id, date)
What an order line should cost: the supplier price list, else the item's last price, else nothing. `qty` is in `purchase_unit`; the list is asked in stock units (`qty × the unit's factor`), so a minimum set in sacks is met by the same amount asked in kilos.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**org_ingredient_id** | **uuid::Uuid** |  | [required] |
**qty** | **f64** |  | [required] |
**purchase_unit** | **String** |  | [required] |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**date** | Option<**String**> |  |  |

### Return type

[**models::PriceQuote**](PriceQuote.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_org_purchase_orders

> Vec<models::PurchaseOrder> list_org_purchase_orders(org_id, status, expected_before)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**status** | Option<**String**> | Filter by status: draft | ordered | partially_received | received | cancelled. |  |
**expected_before** | Option<**String**> | Only orders expected on or before this instant (for \"arriving by\" views). |  |

### Return type

[**Vec<models::PurchaseOrder>**](PurchaseOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_po_receipts

> Vec<models::GoodsReceipt> list_po_receipts(id)
Per-delivery goods-receipt records for a purchase order (multi-shipment audit trail, each with the actual received quantity + cost per line).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |

### Return type

[**Vec<models::GoodsReceipt>**](GoodsReceipt.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_price_lines

> Vec<models::SupplierPriceLine> list_price_lines(org_id, supplier_id, org_ingredient_id, include_inactive)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**org_ingredient_id** | Option<**uuid::Uuid**> |  |  |
**include_inactive** | Option<**bool**> | Default false: switched-off lines are hidden. |  |

### Return type

[**Vec<models::SupplierPriceLine>**](SupplierPriceLine.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_purchase_last_prices

> Vec<models::LastPrice> list_purchase_last_prices(org_id, supplier_id, ingredient_ids)
The last price paid per ingredient, to prefill a new purchase order line.

For each ingredient: the most recent PO line from `supplier_id`, preferring a received line (at the price its delivery was invoiced at) over one only ordered, and either over a cancelled order's; failing that, the same pick over every supplier (`source = \"any\"`). Ingredients never purchased are absent. Read-only, derived from purchase orders and goods receipts.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |
**supplier_id** | Option<**uuid::Uuid**> | The supplier the order is for. Its own last price wins; when it never sold the ingredient (or none is given) the last price from any supplier is returned, with `source = \"any\"`. |  |
**ingredient_ids** | Option<**String**> | Comma-separated ingredient ids. Omitted: every ingredient the org has ever put on a purchase order. |  |

### Return type

[**Vec<models::LastPrice>**](LastPrice.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_purchase_order_alternatives

> Vec<models::PurchaseOrder> list_purchase_order_alternatives(id)
The order and the competing quotes of the same need (one group), each with its total, so they can be compared side by side.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |

### Return type

[**Vec<models::PurchaseOrder>**](PurchaseOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_purchase_orders

> Vec<models::PurchaseOrder> list_purchase_orders(branch_id, status, expected_before)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |
**status** | Option<**String**> | Filter by status: draft | ordered | partially_received | received | cancelled. |  |
**expected_before** | Option<**String**> | Only orders expected on or before this instant (for \"arriving by\" views). |  |

### Return type

[**Vec<models::PurchaseOrder>**](PurchaseOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_purchase_returns

> Vec<models::GoodsReceipt> list_purchase_returns(branch_id, supplier_id, from, to)
Supplier returns of a branch (the nil UUID: every branch the caller may read), newest first, optionally one supplier and a time window.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID, or the nil UUID for all | [required] |
**supplier_id** | Option<**uuid::Uuid**> |  |  |
**from** | Option<**String**> |  |  |
**to** | Option<**String**> |  |  |

### Return type

[**Vec<models::GoodsReceipt>**](GoodsReceipt.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_suppliers

> Vec<models::Supplier> list_suppliers(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**Vec<models::Supplier>**](Supplier.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## receive_purchase_order

> models::PurchaseOrderFull receive_purchase_order(id, receive_purchase_order_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**receive_purchase_order_request** | [**ReceivePurchaseOrderRequest**](ReceivePurchaseOrderRequest.md) |  | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reject_purchase_order

> models::PurchaseOrderFull reject_purchase_order(id, reject_purchase_order_request)
Send an order that waits for approval back to its author with a note: `to_approve → draft`.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**reject_purchase_order_request** | [**RejectPurchaseOrderRequest**](RejectPurchaseOrderRequest.md) |  | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reorder_suggestions

> Vec<models::ReorderSuggestion> reorder_suggestions(branch_id, include_covered)
Ingredients at/below their reorder point (`par_min`), with the quantity to reach the order-up-to level (`par_max`) after what is already on order or on the way, rounded up to whole packs, grouped by location and the ingredient's default supplier: the basis for one-click \"create PO\". The nil UUID means every location the caller may read.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Location ID, or the all-zeros UUID for every location the caller may read | [required] |
**include_covered** | Option<**bool**> | Also return the items that are low on the shelf but already covered by what is on order or on the way, as `suggested_qty: 0, covered: true`. Default false: only items that still need ordering. |  |

### Return type

[**Vec<models::ReorderSuggestion>**](ReorderSuggestion.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## send_purchase_order

> models::PurchaseOrderFull send_purchase_order(id, send_purchase_order_request)
Record that the order (or the quote request, while it is a draft) was sent to the supplier. The status does not change.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**send_purchase_order_request** | [**SendPurchaseOrderRequest**](SendPurchaseOrderRequest.md) |  | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## submit_purchase_order

> models::PurchaseOrder submit_purchase_order(id, submit_purchase_order_request)
Place a draft PO with the supplier: `draft → ordered`. Makes \"ordered, awaiting goods\" a distinct, queryable state (outstanding-orders views) vs a draft still being built. Receiving is still allowed directly from draft for workflows that don't formally place orders first.

With Suppliers and payables on, an order whose total is above the organisation's approval line goes to `to_approve` unless the caller may approve; submitting stamps who and when, and confirming the order cancels the other open quotes of its group.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**submit_purchase_order_request** | Option<[**SubmitPurchaseOrderRequest**](SubmitPurchaseOrderRequest.md)> | Optional: a note for the other quotes of the group |  |

### Return type

[**models::PurchaseOrder**](PurchaseOrder.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_price_line

> models::SupplierPriceLine update_price_line(id, update_price_line_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Price line ID | [required] |
**update_price_line_request** | [**UpdatePriceLineRequest**](UpdatePriceLineRequest.md) |  | [required] |

### Return type

[**models::SupplierPriceLine**](SupplierPriceLine.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_purchase_order

> models::PurchaseOrderFull update_purchase_order(id, update_purchase_order_request)
Edit a draft, or an order waiting for approval (which goes back to draft: submit it again). A field left out is unchanged, a nullable one sent as `null` is cleared; `lines`, when sent, replaces every line.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Purchase order ID | [required] |
**update_purchase_order_request** | [**UpdatePurchaseOrderRequest**](UpdatePurchaseOrderRequest.md) |  | [required] |

### Return type

[**models::PurchaseOrderFull**](PurchaseOrderFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_supplier

> models::Supplier update_supplier(id, update_supplier_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Supplier ID | [required] |
**update_supplier_request** | [**UpdateSupplierRequest**](UpdateSupplierRequest.md) |  | [required] |

### Return type

[**models::Supplier**](Supplier.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

