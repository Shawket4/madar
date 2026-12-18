# CreateChoiceRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | Option<[**models::AmountRule**](AmountRule.md)> | Amount choices only. | [optional]
**branches** | Option<[**Vec<models::BranchSetting>**](BranchSetting.md)> | Amount choices: branches with levels of their own. | [optional]
**facts** | Option<[**models::ChoiceFacts**](ChoiceFacts.md)> |  | [optional]
**id** | Option<**String**> | Absent on a choice not saved yet. | [optional]
**is_active** | Option<**bool**> |  | [optional]
**kind** | [**models::ChoiceKind**](ChoiceKind.md) |  | 
**name** | **String** |  | 
**name_ar** | Option<**String**> |  | [optional]
**options** | Option<[**Vec<models::ChoiceOption>**](ChoiceOption.md)> | List choices only (an amount's unit option is in [`AmountRule`]). | [optional]
**owner_item_id** | Option<**String**> | Private to one drink (D4). Set when the choice is made; never moved. | [optional]
**pick** | Option<[**models::PickRule**](PickRule.md)> | List choices only. | [optional]
**prices** | Option<[**Vec<models::OptionPrice>**](OptionPrice.md)> |  | [optional]
**revision** | Option<**String**> | Opaque. A save that sends the revision it read is refused (409 `CHOICE_CHANGED`) when someone saved in between. | [optional]
**sort** | Option<**i32**> |  | [optional]
**stock** | [**models::StockRule**](StockRule.md) |  | 
**template** | Option<[**models::TemplateKey**](TemplateKey.md)> |  | [optional]
**used_on** | Option<[**Vec<models::UsedOn>**](UsedOn.md)> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (a v4 UUID made once per act and kept across its retries). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


