# RiderAppCount

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**at** | **String** |  | 
**by** | **String** | Who took it. | 
**cash_counted** | **i64** | What came in, as it stands now: a pay-out for what was short may have been fixed or cancelled since. | 
**cash_expected** | **i64** |  | 
**id** | **uuid::Uuid** |  | 
**orders** | **i64** |  | 
**short** | Option<**String**> | Why it was short, when it was: `owes` or `pay` ([`crate::api::ShortReason`]). A word and not the enum: a phone that was never updated must still read a count that names a reason of tomorrow. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


