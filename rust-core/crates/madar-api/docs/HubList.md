# HubList

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**again_in_seconds** | Option<**u32**> | Ask again after this long. Null: the hub is switched off, stop asking. | [optional]
**list** | **serde_json::Value** | The branch's signed list of devices, as the offline bundle carries it. | 
**pull_past** | Option<**i64**> | While the hub is on: a device works with it only once its pull of the branch answered a `next` of this or more. Until then its open bills may lack the keys the shop's log names them by. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


