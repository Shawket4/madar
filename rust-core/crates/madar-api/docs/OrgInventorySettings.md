# OrgInventorySettings

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**stocktake_variance_threshold_pct** | **f64** | Stock-count variance tolerance (percent). A row counted short of book stock by at least this percent is flagged and needs a reason. A row counted above book stock is flagged only at double the book or more. | 
**transfer_approve_over** | Option<**i64**> | A transfer worth at least this (piastres) needs the approve capability to be accepted. `null` = no limit. | [optional]
**transfer_difference_review** | Option<**bool**> | Short or over lines wait for a settle. | [optional]
**transfer_location_markups** | Option<[**Vec<models::LocationMarkup>**](LocationMarkup.md)> | Every live location with its own markup (`null` follows the organisation), ordered kind then name. | [optional]
**transfer_markup_bp** | Option<**i32**> | The organisation's markup, basis points (0..=50000). | [optional]
**transfer_overdue_hours** | Option<**i32**> | Hours in transit before a transfer counts as late (1..=720). | [optional]
**transfer_partial_receive** | Option<**bool**> | A transfer may be received in several parts. | [optional]
**transfer_pricing** | Option<[**models::TransferPricing**](TransferPricing.md)> | `cost` or `cost_plus`. | [optional]
**transfer_rule** | Option<[**models::TransferRule**](TransferRule.md)> | Who may start a transfer: `open` (today) or `request_accept`. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


