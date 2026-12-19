# PutMappingRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**account_id** | Option<**uuid::Uuid**> | The account to map; `null` removes the row (it falls back to the default). | [optional]
**r#ref** | Option<**String**> | What narrows the role (see [`MappingRow::ref_`]). | [optional]
**role** | [**models::Role**](Role.md) | The role. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


