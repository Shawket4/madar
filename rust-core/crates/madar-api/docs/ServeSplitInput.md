# ServeSplitInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**lines** | Option<[**Vec<models::ServeSplitLineInput>**](ServeSplitLineInput.md)> | The lines that have people on them. A line left out, or units left without a person, go to `sold_by`. | [optional]
**tips** | Option<[**Vec<models::ServeTipInput>**](ServeTipInput.md)> | The tip, by person. Used when it names only people of the split and adds up to `tip_amount`; otherwise the tip is shared in proportion to each person's items. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


