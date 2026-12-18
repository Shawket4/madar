# StaffOtpVerify

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**code** | **String** |  | 
**install_id** | Option<**String**> | This install of the app, made once and kept across sign-outs (review N2): signing in again from it reuses its device, so a punch parked at sign-out still carries a signed time that verifies. Older apps send none: a new device each time, as before. | [optional]
**model** | Option<**String**> |  | [optional]
**org_id** | Option<**uuid::Uuid**> | The business to sign in to, when the number works at more than one (RO-5). | [optional]
**phone** | **String** |  | 
**platform** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


