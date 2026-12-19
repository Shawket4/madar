# UpdateAccount

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**code** | Option<**String**> | The new code. | [optional]
**is_active** | Option<**bool**> | Archive (false) or restore (true) the account. | [optional]
**name_ar** | Option<**String**> | The new Arabic name. | [optional]
**name_en** | Option<**String**> | The new English name. | [optional]
**parent_id** | Option<**uuid::Uuid**> | The new parent; `null` clears it. | [optional]
**subtype** | Option<[**models::Subtype**](Subtype.md)> | The new subtype (refused when it changes the type of a used account). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


