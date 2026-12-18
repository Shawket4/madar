# TemplateOffer

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**doc** | Option<[**models::ChoiceDoc**](ChoiceDoc.md)> | The new document it starts (no id, no revision, no `used_on` unless opened from a drink: then that drink). Absent when it does not fit. | [optional]
**fits** | **bool** | It can be used here. | 
**key** | [**models::TemplateKey**](TemplateKey.md) |  | 
**kind** | [**models::ChoiceKind**](ChoiceKind.md) |  | 
**reason** | Option<**String**> | Why not, as a code the clients word (`choices.template.why.<code>`): `no_milk_category`, `no_bean_category`, `drink_has_no_milk`, `drink_has_no_beans`. Absent when it fits. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


