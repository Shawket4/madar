# ProspectBatchPick

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**channel** | Option<[**models::ProspectChannel**](ProspectChannel.md)> | Absent: derived from the handle and phone. | [optional]
**draft_message** | **String** |  | 
**followups** | Option<[**Vec<models::ProspectFollowup>**](ProspectFollowup.md)> | Follow-up drafts (at most 5); absent keeps what is stored. | [optional]
**id** | **uuid::Uuid** |  | 
**instagram** | Option<**String**> |  | [optional]
**instagram_source** | Option<**String**> | Where `instagram` came from; `web_search` when absent. | [optional]
**research** | Option<[**models::ProspectResearch**](ProspectResearch.md)> | The pitch research (at most 16 KB); absent keeps what is stored. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


