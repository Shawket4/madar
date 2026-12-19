# UpdateProductionOrderRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**due_date** | Option<**String**> | `null` clears the due date; absent leaves it. | [optional]
**good_qty** | Option<**f64**> | In progress only; saved, not posted. | [optional]
**inputs** | Option<[**Vec<models::ProductionInputEdit>**](ProductionInputEdit.md)> | In progress only. | [optional]
**note** | Option<**String**> | `null` clears the note; absent leaves it. | [optional]
**planned_qty** | Option<**f64**> | Draft only; re-scales the inputs. | [optional]
**scrap_qty** | Option<**f64**> | In progress only; saved, not posted. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


