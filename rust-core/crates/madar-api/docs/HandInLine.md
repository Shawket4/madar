# HandInLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**cash** | Option<**i64**> | The part in cash beside a method that is not cash. | [optional]
**method** | **String** | One of the shop's payment methods, by name. | 
**order_id** | **uuid::Uuid** |  | 
**prepaid** | Option<**String**> | The order's \"already paid\" mark as this line was drawn. When somebody set or cleared it since, the count is refused and drawn again: a transfer that never came must not be booked as one. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


