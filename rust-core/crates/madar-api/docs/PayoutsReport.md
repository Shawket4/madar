# PayoutsReport

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**by_branch** | [**Vec<models::PayoutBranchTotal>**](PayoutBranchTotal.md) |  | 
**by_teller** | [**Vec<models::PayoutTellerTotal>**](PayoutTellerTotal.md) |  | 
**cash_flow** | [**models::PayoutsCashFlow**](PayoutsCashFlow.md) |  | 
**granularity** | **String** | `day` | `week` | `month`. | 
**previous_from** | Option<**String**> | The previous period of equal length (`from − (to − from)` to `from`), when both `from` and `to` were given. | [optional]
**previous_to** | Option<**String**> |  | [optional]
**previous_totals** | [**Vec<models::PayoutTypeTotal>**](PayoutTypeTotal.md) | Per type over the previous period; empty without one. | 
**stock_items** | [**Vec<models::PayoutItemTotal>**](PayoutItemTotal.md) | Stock purchases by item, largest first. | 
**totals** | [**Vec<models::PayoutTypeTotal>**](PayoutTypeTotal.md) | Per type, largest first. | 
**trend** | [**Vec<models::PayoutTrendPoint>**](PayoutTrendPoint.md) | Per period and type, oldest first. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


