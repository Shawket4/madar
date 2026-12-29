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
**credential_seen_at** | Option<**String**> | When this till first showed its own key (on replay or the offline bundle). From then on its ops vouch for who signed in on it only with the key (review round 3, R3-S2). Null until then, and after a new key or the owner's reset (T1b, R4-S2). | [optional]
**credential_seen_reset_at** | Option<**String**> |  | [optional]
**credential_seen_reset_by_name** | Option<**String**> | Who last reset that mark (the owner's reset), and when. Null for a till nobody reset (T1b review, N2). | [optional]
**first_seen_at** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**kind** | [**models::DeviceKind**](DeviceKind.md) |  | 
**label** | Option<**String**> |  | [optional]
**last_seen_at** | **String** |  | 
**org_id** | **uuid::Uuid** |  | 
**plan_inactive** | Option<**bool**> | The Free plan switched this till off (it is not its branch's active one): it shows \"This till isn't active\" instead of the sell screen. Always `false` on Paid. | [optional]
**platform** | Option<**String**> |  | [optional]
**retired_at** | Option<**String**> |  | [optional]
**stays_in_shop** | Option<**bool**> | Does it stay in the shop? `true`: fixed, powered, its app in front. `false`: carried around. Null: nobody was asked yet. A kitchen screen that stays also keeps its branch's PIN checks (the offline bundle). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


