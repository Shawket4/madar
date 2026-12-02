# GroupAmount

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**decimals** | Option<**u32**> | How many decimal places an amount has: 0 (whole) or 1 (to a tenth). Every number of the rule has at most this many. | [optional]
**default** | **f64** | Where the dial starts when a size names no amount of its own. | 
**max** | **f64** |  | 
**min** | Option<**f64**> | The least a dose may be. 0 lets the drink be made without. | [optional]
**step** | Option<**f64**> | The dial moves in multiples of this, counted from `min` (1, 0.5, 0.1…). | [optional]
**unit** | Option<**String**> | What one unit is called on the till and the chit (\"g\"). Display only. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


