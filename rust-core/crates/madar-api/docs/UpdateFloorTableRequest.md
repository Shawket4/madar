# UpdateFloorTableRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**height** | Option<**f64**> |  | [optional]
**is_active** | Option<**bool**> |  | [optional]
**joins_with** | Option<**Vec<uuid::Uuid>**> | Every table this one can be pushed together with (replaces the list; each named table lists this one back). Empty: none. | [optional]
**label** | Option<**String**> |  | [optional]
**pos_x** | Option<**f64**> |  | [optional]
**pos_y** | Option<**f64**> |  | [optional]
**rotation** | Option<**f64**> |  | [optional]
**seats** | Option<**i32**> |  | [optional]
**section_id** | Option<**uuid::Uuid**> |  | [optional]
**shape** | Option<**String**> |  | [optional]
**width** | Option<**f64**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


