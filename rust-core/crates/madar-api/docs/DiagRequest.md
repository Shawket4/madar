# DiagRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**branch_name** | Option<**String**> |  | [optional]
**close_reason** | Option<**String**> | `dump` | `closed` | `expired`. | [optional]
**closed_at** | Option<**chrono::DateTime<chrono::FixedOffset>**> |  | [optional]
**device_code** | Option<**String**> |  | [optional]
**device_id** | Option<**uuid::Uuid**> |  | [optional]
**dump_id** | Option<**uuid::Uuid**> | The live (receiving or complete) upload into it. | [optional]
**expires_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**id** | **uuid::Uuid** |  | 
**mode** | **String** | `device` | `branch` | `anyone`. | 
**note** | Option<**String**> |  | [optional]
**opened_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**org_id** | **uuid::Uuid** |  | 
**org_name** | **String** |  | 
**state** | **String** | `open` | `filled` | `expired` | `closed`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


