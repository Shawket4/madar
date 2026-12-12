# PastOrder

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_name** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**items** | **Vec<String>** | What they had. The customer asked for this to be here; see the note on the handler about who else can see it. | 
**placed_at** | **String** |  | 
**timezone** | **String** | The branch's IANA zone, where `placed_at` happened (WEB-U3). Additive. | 
**total** | **i32** | In piastres, like every other figure on the wire. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


