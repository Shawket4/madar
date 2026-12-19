# ProfitLoss

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | The location filter. | [optional]
**branches** | Option<[**Vec<models::PlBranch>**](PlBranch.md)> | The locations of the split, when asked for. | [optional]
**compare_from** | Option<**String**> | First day of the comparison period. | [optional]
**compare_gross_profit** | Option<**i64**> | Comparison gross profit. | [optional]
**compare_net_profit** | Option<**i64**> | Comparison net profit. | [optional]
**compare_net_sales** | Option<**i64**> | Comparison net sales. | [optional]
**compare_operating_profit** | Option<**i64**> | Comparison operating profit. | [optional]
**compare_to** | Option<**String**> | Last day of the comparison period. | [optional]
**from** | **String** | First day. | 
**gross_profit** | **i64** | Net sales less cost of sales. | 
**net_profit** | **i64** | Operating profit plus other income less other expenses. | 
**net_sales** | **i64** | Revenue total. | 
**operating_profit** | **i64** | Gross profit less operating expenses. | 
**posted_through** | Option<**String**> | The day the books are posted through. | [optional]
**sections** | [**Vec<models::PlSection>**](PlSection.md) | The five sections in order. | 
**to** | **String** | Last day. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


