# ServeBasisLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**item** | Option<**uuid::Uuid**> | The line's stored row (a combo: its header). | [optional]
**key** | **String** | What names the line in a pick: a counter sale's position in its lines (`\"0\"`, `\"1\"`, …), a dine-in bill's line id (`open_ticket_items.id`). | 
**quantity** | **i64** |  | 
**unit** | Option<**uuid::Uuid**> | The order-flow unit whose handover names this line's people. | [optional]
**value** | **i64** | What the line adds to the subtotal (comps, rewards and deals out). | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


