# AddRoundRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**idempotency_key** | Option<**uuid::Uuid**> |  | [optional]
**items** | [**Vec<models::OrderItemInput>**](OrderItemInput.md) |  | 
**kitchen_notes** | Option<**Vec<String>**> | What only the kitchen reads, one entry per item in the order of `items` (blank for none). It is on the kitchen's screens and never on the bill. | [optional]
**notes** | Option<**String**> | The order's note typed with this round: added to the bill's own. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


