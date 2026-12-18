# ManualRecordRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**business_date** | **String** |  | 
**check_in_at** | Option<**String**> |  | [optional]
**check_out_at** | Option<**String**> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**employee_id** | **uuid::Uuid** |  | 
**notes** | Option<**String**> |  | [optional]
**reason** | **String** | Required: a hand-written attendance row always says why it exists. | 
**status** | Option<**String**> | Force a status instead of deriving one — the only way to record an `absent` or `on_leave` day by hand. | [optional]
**work_shift_id** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


