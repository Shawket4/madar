# AccountingSettings

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**entries_count** | **i64** | How many posted or reversed entries exist. | 
**fiscal_year_start_month** | **i32** | The month (1 to 12) the fiscal year starts in. | 
**last_error** | Option<**String**> | The poster's last error, if its last run failed. | [optional]
**last_run_at** | Option<**String**> | When the poster last ran for this org. | [optional]
**lock_date** | Option<**String**> | The lock date: no entry may be dated on or before it. | [optional]
**org_id** | **uuid::Uuid** | The organisation. | 
**posted_through** | Option<**String**> | The last day every automatic stream is fully posted through. | [optional]
**set_up** | **bool** | True once a start date is set (the poster only works for set-up orgs). | 
**start_date** | Option<**String**> | The accounting start date: nothing before it is posted. | [optional]
**template** | **String** | The chart template the books were seeded from (`eg_fnb_v1`). | 
**unposted_count** | **i64** | How many documents are on the not-posted list. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


