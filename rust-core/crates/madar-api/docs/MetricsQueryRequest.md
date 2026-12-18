# MetricsQueryRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | The scope, as the dashboard's scope bar says it: a branch id, or the nil id for every branch the caller may see. A branch the caller cannot see is refused (403). Omit it and the `X-Branch-Id` header decides, as before. | [optional]
**locale** | Option<**String**> | Answer language for translated labels (\"en\" or \"ar\"). | [optional]
**period** | Option<[**models::Period**](Period.md)> | Default window for every widget that does not set its own. | [optional]
**widgets** | [**Vec<models::WidgetRequest>**](WidgetRequest.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


