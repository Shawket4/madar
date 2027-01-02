# PayOutActFix

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**cancel_reason** | Option<**String**> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> |  | [optional]
**legs** | Option<[**Vec<models::MoneyLeg>**](MoneyLeg.md)> | What really left, by each way: the amount and the ways together. | [optional]
**note** | Option<**String**> |  | [optional]
**payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**payout_type** | Option<[**models::PayoutType**](PayoutType.md)> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


