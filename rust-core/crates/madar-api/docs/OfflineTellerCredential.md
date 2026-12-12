# OfflineTellerCredential

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**is_active** | **bool** |  | 
**name** | **String** |  | 
**offline_pin_hash** | Option<**String**> | argon2id verifier of the user's PIN (derived at online login). `null` until the user has logged in online at least once. Always `null` in a bundle served to a device (sweep 2026-12-11, AUTH-3): its verifier is `offline_pin_v2`, which only that device can use. | [optional]
**offline_pin_v2** | Option<[**models::OfflinePinV2**](OfflinePinV2.md)> | This device's own verifier for the person (see `auth::offline`): recompute `pre` from the typed PIN, then check `phc` with the device's key. Additive; absent when the person has no verifier yet. | [optional]
**role** | **String** | PIN-login role: `teller`, `waiter`, or `kitchen`. The device uses this to route the offline session (a waiter lands on tickets, a kitchen device on the KDS) without re-querying the backend. | 
**user_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


