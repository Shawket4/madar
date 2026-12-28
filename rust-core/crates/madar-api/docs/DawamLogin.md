# DawamLogin

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**employee_id** | Option<**uuid::Uuid**> |  | [optional]
**employee_name** | Option<**String**> |  | [optional]
**enabled** | **bool** |  | 
**id** | **uuid::Uuid** |  | 
**number_also_used** | **bool** | Someone else was given this number since: they can't get a WhatsApp code while the login is on. | 
**phone** | **String** | `+` and the canonical digits. | 
**problem** | Option<**String**> | Why it signs nobody in though switched on: `org_suspended`, `dawam_off`, `person_gone` or `app_off`. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


