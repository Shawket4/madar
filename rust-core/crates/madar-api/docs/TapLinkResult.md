# TapLinkResult

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**linked** | **bool** | This browser is now linked. `false`: the phone is proved but holds no card at this shop yet; send them to the join page. | 
**name** | Option<**String**> |  | [optional]
**tap** | Option<[**models::WaitingTap**](WaitingTap.md)> | The tap this browser made before it was linked, rung now: the page says its outcome instead of asking for another tap. Absent when no tap was waiting. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


