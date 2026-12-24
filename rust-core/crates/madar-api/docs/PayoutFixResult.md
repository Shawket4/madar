# PayoutFixResult

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**edit** | [**models::PayoutEdit**](PayoutEdit.md) |  | 
**movement** | [**models::CashMovement**](CashMovement.md) | The pay-out as it stands: a new one when the amount changed, the cancelled one when it was cancelled. | 
**reversal** | Option<[**models::CashMovement**](CashMovement.md)> | The exact reversal, when the amount changed or it was cancelled. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


