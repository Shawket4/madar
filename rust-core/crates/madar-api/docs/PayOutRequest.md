# PayOutRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**created_at** | Option<**String**> |  | [optional]
**expense_advance_to** | Option<**uuid::Uuid**> |  | [optional]
**id** | **uuid::Uuid** | The act: made once per press, sent again unchanged. | 
**legs** | [**Vec<models::MoneyLeg>**](MoneyLeg.md) |  | 
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> |  | [optional]
**payout_type** | Option<[**models::PayoutType**](PayoutType.md)> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


