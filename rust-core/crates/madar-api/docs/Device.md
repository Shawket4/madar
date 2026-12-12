# Device

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**app_version** | Option<**String**> |  | [optional]
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**code** | **String** |  | 
**code_conflict** | **bool** | Another live device at the same branch uses the same code. | 
**credential_keyed_at** | Option<**String**> |  | [optional]
**credential_keyed_by_name** | Option<**String**> | Who keyed this till by signing in on it (a tablet bound the old way; review round 1, S1), and when. Null for a key an activation code gave. | [optional]
**first_seen_at** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**kind** | [**models::DeviceKind**](DeviceKind.md) |  | 
**label** | Option<**String**> |  | [optional]
**last_seen_at** | **String** |  | 
**org_id** | **uuid::Uuid** |  | 
**plan_inactive** | Option<**bool**> | The Free plan switched this till off (it is not its branch's active one): it shows \"This till isn't active\" instead of the sell screen. Always `false` on Paid. | [optional]
**platform** | Option<**String**> |  | [optional]
**retired_at** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


