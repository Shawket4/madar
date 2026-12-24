# RiderDoorWord

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**cash** | Option<**i64**> | The part in cash beside a method that is not cash. | [optional]
**method** | Option<**String**> | How it was paid: one of [`AppState::methods`], by name. Absent when it was paid before it left, or was not delivered. | [optional]
**outcome** | **String** | `delivered` or `not_delivered`. | 
**reason** | Option<**String**> | `no_answer`, `refused`, `wrong_address` or `other`. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


