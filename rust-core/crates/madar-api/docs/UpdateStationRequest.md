# UpdateStationRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**is_active** | Option<**bool**> |  | [optional]
**is_default** | Option<**bool**> |  | [optional]
**name** | Option<**String**> |  | [optional]
**null_clears** | Option<**bool**> | The caller means its `null`s: they empty the printer fields. | [optional]
**printer_brand** | Option<[**models::PrinterBrand**](PrinterBrand.md)> | The three printer fields: with `null_clears`, `null` = no printer. Without it `null` = unchanged: older dashboards send all three as `null` on every save of a section whose printer has no brand. Left out = unchanged. | [optional]
**printer_ip** | Option<**String**> |  | [optional]
**printer_port** | Option<**i32**> |  | [optional]
**sort_order** | Option<**i32**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


