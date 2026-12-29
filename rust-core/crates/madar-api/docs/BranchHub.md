# BranchHub

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**always_on_device** | Option<**uuid::Uuid**> |  | [optional]
**branch_id** | **uuid::Uuid** |  | 
**changed_at** | Option<**String**> |  | [optional]
**devices** | [**Vec<models::HubDevice>**](HubDevice.md) |  | 
**log_not_sent** | **bool** | Switched off less than a week ago, and no device has handed over the shop's log since: what only a lost device had may not be here yet. | 
**main_device** | Option<**uuid::Uuid**> | The device that is the hub, as the server last heard. Null: none yet. | [optional]
**main_heard_at** | Option<**String**> | When it last spoke to the server. A shop without internet works on, and is not heard from. | [optional]
**not_ready** | **Vec<String>** | Why it cannot be switched on yet, one line each; empty when it can. | 
**nothing_stays** | **bool** | No till or computer here is said to stay in the shop: nothing can be the hub. | 
**reason** | Option<**String**> |  | [optional]
**state** | [**models::HubState**](HubState.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


