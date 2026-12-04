# ServeSplitLineInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**item_index** | Option<**u32**> | The line's position: in `items` on `POST /orders`, in the order's `cart.lines` on a delivery finalize (a combo: its header line). | [optional]
**served_by** | Option<[**Vec<models::ServedByInput>**](ServedByInput.md)> | Who served it. The units add up to the line's quantity. | [optional]
**ticket_line_id** | Option<**uuid::Uuid**> | `open_ticket_items.id`: how a ticket settle names the line (the till cannot see the order its rounds flatten into). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


