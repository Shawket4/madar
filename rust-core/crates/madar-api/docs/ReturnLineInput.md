# ReturnLineInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**org_ingredient_id** | **uuid::Uuid** |  | 
**quantity** | **f64** | Base stock units to return (must be ≤ on hand). | 
**receipt_line_id** | Option<**uuid::Uuid**> | The delivery line being returned (D2, needs Suppliers and payables). Caps the quantity at what it still holds and costs it at its own cost. | [optional]
**unit_cost** | Option<**i64**> | Piastres per base stock unit; defaults to the branch's actual cost. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


