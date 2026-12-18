# ChoiceSummary

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**effect** | [**models::StockEffect**](StockEffect.md) |  | 
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**kind** | [**models::ChoiceKind**](ChoiceKind.md) |  | 
**legacy_private** | **bool** | A drink's private \"Options\" set from before choices. | 
**name** | **String** |  | 
**name_ar** | Option<**String**> |  | [optional]
**option_count** | **i64** | Live options (a dose has its one unit option). | 
**owner_item_id** | Option<**uuid::Uuid**> | The drink it is private to (a choice made on a drink's page). | [optional]
**sold** | **bool** | An option of it has been sold: its kind is fixed. | 
**template** | Option<[**models::TemplateKey**](TemplateKey.md)> |  | [optional]
**till_type** | Option<**String**> | The type old tills see. | [optional]
**used_on_count** | **i64** | Drinks it is on. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


