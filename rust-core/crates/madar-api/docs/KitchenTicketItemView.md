# KitchenTicketItemView

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**bumped** | **bool** |  | 
**id** | **uuid::Uuid** |  | 
**line** | Option<**serde_json::Value**> |  | 
**open_ticket_item_id** | Option<**uuid::Uuid**> | The bill line it was fired from: with the internet down, a line taken off the bill comes off the kitchen screens by it. | [optional]
**qty** | **i32** |  | 
**station_id** | Option<**uuid::Uuid**> |  | [optional]
**station_name** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


