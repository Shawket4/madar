# PayoutsReport

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**by_branch** | [**Vec<models::PayoutBranchTotal>**](PayoutBranchTotal.md) |  | 
**by_method** | Option<[**Vec<models::PayoutMethodTotal>**](PayoutMethodTotal.md)> | By way of paying, largest first. Sent when some was not cash. | [optional]
**by_teller** | [**Vec<models::PayoutTellerTotal>**](PayoutTellerTotal.md) |  | 
**cash_flow** | [**models::PayoutsCashFlow**](PayoutsCashFlow.md) |  | 
**granularity** | **String** | `day` | `week` | `month`. | 
**payout_rows** | Option<**i64**> | How many rows `payouts/rows` holds for this scope and range (every pay-out, corrected ones included): the export's exact size. Additive. | [optional]
**previous_from** | Option<**String**> | The period the change is measured against: the same span of the shop's calendar just before `from` (a calendar month for a calendar month, else as many days), and while the period is still running only as much of it as has elapsed (today so far against yesterday up to the same time). `previous_to` is the last instant included. | [optional]
**previous_to** | Option<**String**> |  | [optional]
**previous_totals** | [**Vec<models::PayoutTypeTotal>**](PayoutTypeTotal.md) | Per type over the previous period; empty without one. | 
**stock_items** | [**Vec<models::PayoutItemTotal>**](PayoutItemTotal.md) | Stock purchases by item, largest first. | 
**totals** | [**Vec<models::PayoutTypeTotal>**](PayoutTypeTotal.md) | Per type, largest first. | 
**trend** | [**Vec<models::PayoutTrendPoint>**](PayoutTrendPoint.md) | Per period and type, oldest first. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


