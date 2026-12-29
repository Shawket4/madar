# HubDevice

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**has_key** | **bool** | It handed in its key: its app knows about the hub. | 
**id** | **uuid::Uuid** |  | 
**kind** | **String** |  | 
**name** | **String** |  | 
**speaks** | **i32** | The version of the hub its app speaks; 0: none. | 
**standing** | **String** | `always_on` | `fixed` | `while_in_front` | `last_while_in_front` | `carried` | 
**waits_for** | Option<[**models::HubWait**](HubWait.md)> | Why it is not ready. Null: it is. While the hub is on: why it works outside it. It sells as ever, but hears nothing on the shop's network. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


