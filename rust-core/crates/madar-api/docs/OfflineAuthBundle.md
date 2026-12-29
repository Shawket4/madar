# OfflineAuthBundle

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | The device's branch. | [optional]
**device_list** | Option<**serde_json::Value**> | The branch's signed list of devices (`madar_link::SignedList`), where the branch hub is on, being prepared, or was. Absent everywhere else. | [optional]
**generated_at** | **String** |  | 
**hub_pull_past** | Option<**i64**> | While the branch's hub is on: how far this device's pull must have got before it works with it (`HubList.pull_past`). | [optional]
**lan_branch_key** | Option<**String**> | The branch's LAN key, hex: `HMAC-SHA256(org secret, branch_id)`, exactly the key a till used to derive from the org secret, so old and new tills of one branch still talk. | [optional]
**lan_secret** | **String** | Empty: the org-wide LAN secret no longer leaves the server (sweep 2026-12-11). Kept on the wire for old readers; see `lan_branch_key`. | 
**org_id** | **uuid::Uuid** |  | 
**tellers** | [**Vec<models::OfflineTellerCredential>**](OfflineTellerCredential.md) | All PIN-login credentials for the org (tellers, waiters, and kitchen devices). Field name kept as `tellers` for wire compatibility; it carries every offline-capable role, distinguished by `role`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


