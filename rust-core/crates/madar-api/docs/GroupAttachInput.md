# GroupAttachInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**group_id** | **uuid::Uuid** |  | 
**included_option_ids** | Option<**Vec<uuid::Uuid>**> | `null` = offer all of the group's options; else the allowlisted subset. | [optional]
**is_required_override** | Option<**bool**> |  | [optional]
**max_override** | Option<**i32**> | `null` with a `min_override` = any number; without one = the choice's own most. | [optional]
**min_override** | Option<**i32**> |  | [optional]
**sort** | Option<**i32**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


