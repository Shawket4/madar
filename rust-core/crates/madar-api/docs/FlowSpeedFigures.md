# FlowSpeedFigures

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**avg_ready_seconds** | Option<**i64**> | Start to ready, where something set ready. | [optional]
**avg_seconds** | Option<**i64**> |  | [optional]
**closed_at_till_close** | **u32** | Nobody tapped them; the last till's close closed them. Not timed. | 
**handed_over** | **u32** | Units handed over: the only ones that are timed. | 
**late** | **u32** | Handed over after the branch's late threshold. | 
**median_seconds** | Option<**i64**> |  | [optional]
**open** | **u32** | Still waiting. | 
**p90_seconds** | Option<**i64**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


