# SpotViewApproval

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**approver_id** | **uuid::Uuid** |  | 
**capability** | **String** | Always `till.cash_spot_check`. | 
**id** | **uuid::Uuid** |  | 
**token** | Option<**String**> | The server's token for it (`POST /auth/approver`): required live since the sweep 2026-12-11 (`authz::approval`). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


