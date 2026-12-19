# UpdateInventorySettingsRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**stocktake_variance_threshold_pct** | **f64** |  | 
**transfer_approve_over** | Option<**i64**> | Absent keeps it, `null` clears it, a number (> 0, piastres) sets it. | [optional]
**transfer_difference_review** | Option<**bool**> |  | [optional]
**transfer_location_markups** | Option<[**Vec<models::LocationMarkupInput>**](LocationMarkupInput.md)> | Sets each listed location's markup override (`markup_bp: null` clears it). Locations not listed keep theirs. | [optional]
**transfer_markup_bp** | Option<**i32**> | Basis points, 0..=50000. | [optional]
**transfer_overdue_hours** | Option<**i32**> | Hours, 1..=720. | [optional]
**transfer_partial_receive** | Option<**bool**> |  | [optional]
**transfer_pricing** | Option<[**models::TransferPricing**](TransferPricing.md)> |  | [optional]
**transfer_rule** | Option<[**models::TransferRule**](TransferRule.md)> | Absent = unchanged (every field below). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


