# AmountRule

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**if_untouched** | [**models::Untouched**](Untouched.md) |  | 
**max** | **f64** |  | 
**min** | **f64** |  | 
**price_per_unit** | Option<**i64**> | The price of ONE unit, piastres (the unit option's price). | [optional]
**start** | **f64** | Where the dial starts (stored `amount_default`). | 
**step** | **f64** |  | 
**stops** | Option<[**Vec<models::Level>**](Level.md)> | The choice's own named levels (the organisation's). | [optional]
**unit** | Option<**String**> |  | [optional]
**unit_ar** | Option<**String**> |  | [optional]
**unit_option_id** | Option<**String**> | The hidden unit option's id (read only; the server creates and keeps it). Absent on a choice not saved yet. | [optional]
**unit_recipe** | Option<[**Vec<models::RecipeLine>**](RecipeLine.md)> | What ONE unit deducts (the unit option's recipe). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


