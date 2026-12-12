# ApproverResponse

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**approval_id** | Option<**uuid::Uuid**> | The approval's id, when `capability` was asked (= the token's). | [optional]
**approval_token** | Option<**String**> | The signed approval to carry on the act (`ReplayApproval.token`). Opaque to the till. | [optional]
**expires_at** | Option<**String**> | When the approval stops covering an act done after it. | [optional]
**name** | **String** |  | 
**user_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


