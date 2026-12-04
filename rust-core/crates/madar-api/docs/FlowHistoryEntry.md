# FlowHistoryEntry

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**action** | **String** | `ready`, `unready`, `hand_over`, `close_all`, `reopen`, `till_close`, `cancel`. | 
**applied** | **bool** | Whether it changed the unit. An event that did not (a second tap, a close that found nothing open) stays in the history, unapplied. | 
**at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**by** | Option<**uuid::Uuid**> |  | [optional]
**by_name** | Option<**String**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**source** | **String** | `till`, `kitchen`, `dashboard`, `system`. | 
**step** | **String** | The unit's step after this event. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


