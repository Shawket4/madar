# PayoutFixRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | Option<**i64**> | The cash that really left, positive (as the pay-outs report shows it). | [optional]
**cancel_reason** | Option<**String**> | Cancels the pay-out: it never happened. Says why. | [optional]
**client_ref** | Option<**uuid::Uuid**> | A resend with the same one answers the first result. | [optional]
**note** | Option<**String**> |  | [optional]
**payout_item_id** | Option<**uuid::Uuid**> | The inventory item a stock purchase bought; `null` clears it. | [optional]
**payout_type** | Option<[**models::PayoutType**](PayoutType.md)> | `null` = Unspecified; left out = unchanged. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


