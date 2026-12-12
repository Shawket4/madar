# PayrollPeriod

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**closed_at** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**employee_count** | **i32** |  | 
**end_date** | **String** |  | 
**full_end** | Option<**String**> |  | [optional]
**full_start** | Option<**String**> | A bridge after the pay day changed (STAFF-8): the whole month it is part of, first and last day. Its base and monthly lines are paid for its days over that month's days. `null` = a full period. | [optional]
**generated_at** | Option<**String**> |  | [optional]
**generated_by** | Option<**uuid::Uuid**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**name** | **String** |  | 
**org_id** | **uuid::Uuid** |  | 
**paid_at** | Option<**String**> |  | [optional]
**start_date** | **String** |  | 
**status** | **String** |  | 
**total_net_piastres** | **i64** |  | 
**updated_at** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


