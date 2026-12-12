# ReplayFlag

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**approver_name** | Option<**String**> | The person whose approval the flag is about (an `approved_offline` flag), by name. Additive. | [optional]
**author_id** | **uuid::Uuid** |  | 
**author_name** | Option<**String**> |  | [optional]
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**capability** | **String** | The `resource:action` cell the author did not hold. | 
**created_at** | **String** | When it reached us. The gap is the offline window. | 
**details** | **serde_json::Value** | What the owner needs beside the reason (additive, sweep 2026-12-11): `bill_mismatch` both totals and why; `settled_twice` both tills and the amount; `approved_offline` the approver and the figures; `author_not_on_device` who the op named and the device; `discarded` the op, its amount and whose approval; `pin_wrong_branch` the attempts; `value_unknown` `stated_value_minor` and the approver. `{}` when there is nothing more to say. A reader opened by a server-checked approval gets no `envelope`; a bare one from a till before tokens gets `{}`. | 
**id** | **i64** |  | 
**occurred_at** | **String** | When the act happened on the device. | 
**op** | **String** | The replayed op, e.g. `CashMovement`. | 
**reason** | **String** | `stale_snapshot` — they held it when they acted and the device had not heard the revocation yet. `unauthorized_offline` — nothing explains it. `pin_wrong_branch` — their correct PIN was typed at a branch they may not sign in at (`op` = `PinSignIn`, `details.attempts` counts the tries). About a BILL, not a permission: `bill_mismatch` — a queued sale or settle whose total differed from the server's bill, booked at what the till took (`details`: both totals and why); `settled_twice` — one bill paid on two tills offline (`details`: both tills and the amount). About trust (sweep 2026-12-11): `approved_offline` — a manager's approval the server did not check (no token), booked; `details` name the approver; `author_not_on_device` — the op named someone not signed in on that till, booked under the sender; `discarded` — a refused record was thrown away on the till; `value_unknown` (review round 1) — a waste the server could not value, approved (server-checked) for the till's figure. | 
**reviewed_at** | Option<**String**> |  | [optional]
**reviewed_by** | Option<**uuid::Uuid**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


