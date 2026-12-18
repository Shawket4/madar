# TapStandInfo

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**active** | **bool** | The stand is live: its branch has taps on. `false` for an unknown or retired stand too; the page says the same thing for all of them. | 
**branch_id** | Option<**uuid::Uuid**> | The branch, for the page's branding and its join link. Absent when not active. | [optional]
**linked** | **bool** | This browser is linked to a member of this shop. | 
**name** | Option<**String**> | The linked member's name, to greet them and to offer \"not you?\". | [optional]
**org_id** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


