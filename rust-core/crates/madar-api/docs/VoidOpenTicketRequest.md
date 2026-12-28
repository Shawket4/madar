# VoidOpenTicketRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**live_approval** | Option<[**models::ReplayApproval**](ReplayApproval.md)> | A manager's one-time PIN approval for the LIVE route, when the caller's own right is limited (a waiter's is). `/sync/replay` carries its own on the envelope and never reads this. Additive. | [optional]
**note** | Option<**String**> |  | [optional]
**reason** | Option<[**models::VoidReason**](VoidReason.md)> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


