# GroupAmount

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**decimals** | Option<**u32**> | How many decimal places an amount has: 0 (whole) or 1 (to a tenth). Every number of the rule has at most this many. | [optional]
**default** | **f64** | Where the dial starts when a size names no amount of its own. | 
**max** | **f64** |  | 
**min** | Option<**f64**> | The least a dose may be. 0 lets the drink be made without. | [optional]
**optional** | Option<**bool**> | An OPTIONAL dose (sugar in a Turkish coffee): a line that says nothing about it sells none, not the default (the default is only where the dial opens); a dialled zero is sold as a free line, so \"no sugar\" is on the chit. Always answered; left out of a save (an editor that predates it), what is stored stays. | [optional]
**step** | Option<**f64**> | The dial moves in multiples of this, counted from `min` (1, 0.5, 0.1…). | [optional]
**stops** | Option<[**Vec<models::DoseStop>**](DoseStop.md)> | The organisation's named stops on the dial, least first. A branch or a drink may replace them (`/branch-dose-stops`, `/menu-items/{id}/doses/{gid}/stops`). Always answered; left out of a save, what is stored stays; `[]` clears them. Each must be inside the range and on the step (400 `DOSE_STOP_INVALID`). | [optional]
**unit** | Option<**String**> | What one unit is called on the till and the chit (\"g\"). Display only. | [optional]
**unit_ar** | Option<**String**> | The unit's Arabic word (\"معلقة\"): Arabic lines read it in place of `unit`; without one `unit` is read in every language. Answered when set; left out of a save (an older editor), what is stored stays; `\"\"` clears it. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


