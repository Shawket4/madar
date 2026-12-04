# FlowTrackUnit

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**done_at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**items** | [**Vec<models::FlowTrackItem>**](FlowTrackItem.md) |  | 
**kind** | **String** | `counter` or `round`. | 
**ready_at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**round_number** | Option<**i32**> |  | [optional]
**started_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**step** | **String** | `preparing`, `ready`, `handed_over`, `closed_at_till_close`, `cancelled`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


