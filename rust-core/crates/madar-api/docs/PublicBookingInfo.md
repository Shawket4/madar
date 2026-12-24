# PublicBookingInfo

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**blackout_dates** | **Vec<String>** |  | 
**branch_id** | **uuid::Uuid** |  | 
**branch_name** | **String** |  | 
**branch_phone** | Option<**String**> | The branch's own number, for what can't be booked online (a larger group). `null` when it has none. Additive. | [optional]
**default_duration_minutes** | **i32** |  | 
**enabled** | **bool** |  | 
**horizon_days** | **i32** |  | 
**hours** | [**Vec<models::HoursEntry>**](HoursEntry.md) |  | 
**lead_time_minutes** | **i32** |  | 
**max_party** | **i32** |  | 
**min_party** | **i32** |  | 
**org_id** | **uuid::Uuid** | The shop the branch belongs to: the booking page shows \"not found\" when it differs from the shop in its address, rather than one shop's branding over another's branch (sweep 2026-12-12, CUST-U20). Additive. | 
**org_name** | **String** |  | 
**require_otp** | **bool** |  | 
**slot_minutes** | **i32** |  | 
**timezone** | **String** |  | 
**today** | **String** | Today's service date in the branch zone (the picker's floor). | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


