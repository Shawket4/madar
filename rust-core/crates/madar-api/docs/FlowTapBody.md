# FlowTapBody

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**action** | **String** |  | 
**at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**branch_id** | **uuid::Uuid** |  | 
**event_id** | **uuid::Uuid** |  | 
**serve** | Option<**serde_json::Value**> | Who served what this tap hands over, on a branch that asks \"Who's serving?\" at the handover: `{\"charger\": true}` (whoever charged), `{\"person\": id}`, or `{\"lines\": [{\"key\", \"served_by\": [{\"person\", \"units\"}]}]}` (split by item; a counter sale's line key is its position, a bill's its line id). Read on `hand_over` and `close_all` only, leniently: one that cannot be read names nobody. Additive. | [optional]
**track_token** | Option<**uuid::Uuid**> |  | [optional]
**unit_id** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


