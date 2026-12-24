# PatchProspect

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_count** | Option<**i32**> | The collector may set it. Null clears. | [optional]
**converted_org_id** | Option<**uuid::Uuid**> |  | [optional]
**demo_org_id** | Option<**uuid::Uuid**> |  | [optional]
**draft_message** | Option<**String**> |  | [optional]
**followups** | Option<[**Vec<models::ProspectFollowup>**](ProspectFollowup.md)> | Replaced whole; null clears. At most 5. | [optional]
**instagram** | Option<**String**> | A handle (`@` and an instagram.com link are accepted). | [optional]
**lost_reason** | Option<**String**> |  | [optional]
**next_follow_up** | Option<**String**> | `YYYY-MM-DD`; null clears it. | [optional]
**notes** | Option<**String**> |  | [optional]
**phone** | Option<**String**> | Any common form; stored canonical. | [optional]
**research** | Option<[**models::ProspectResearch**](ProspectResearch.md)> | Replaced whole; null clears. At most 16 KB. | [optional]
**stage** | Option<[**models::ProspectStage**](ProspectStage.md)> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


