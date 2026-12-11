# ReplayApproval

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount_minor** | Option<**i64**> |  | [optional]
**approver_id** | **uuid::Uuid** |  | 
**capability** | **String** | Capability key, e.g. `orders.void`. | 
**id** | **uuid::Uuid** |  | 
**percent_bps** | Option<**i64**> | Basis points, for an act capped by `max_percent` (a discount). Additive. | [optional]
**token** | Option<**String**> | The server's signed proof that it checked the approver's PIN for this act (`POST /auth/approver`, sweep 2026-12-11, AUTH-8). Absent from an old till and from an approval made offline: such an approval is booked on replay and flagged for the owner, and refused on a live call (`authz::approval`). Additive. | [optional]
**value_minor** | Option<**i64**> | The value an approval covered (`max_value` limits, e.g. a waste). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


