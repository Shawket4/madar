# PlRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**account_id** | **uuid::Uuid** | The account. | 
**amount** | **i64** | The amount (expenses positive, contra-sales negative). | 
**by_branch** | Option<[**Vec<models::PlBranchAmount>**](PlBranchAmount.md)> | The split by location, when asked for. | [optional]
**code** | **String** | Its code. | 
**compare_amount** | Option<**i64**> | The same row in the comparison period. | [optional]
**name** | **String** | Its name in the caller's language. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


