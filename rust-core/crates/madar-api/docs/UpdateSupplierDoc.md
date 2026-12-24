# UpdateSupplierDoc

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**applies_to_doc_id** | Option<**uuid::Uuid**> |  | [optional]
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**doc_date** | Option<**String**> |  | [optional]
**due_date** | Option<**String**> |  | [optional]
**eta_uuid** | Option<**String**> |  | [optional]
**lines** | Option<[**Vec<models::DocLineInput>**](DocLineInput.md)> |  | [optional]
**note** | Option<**String**> |  | [optional]
**payment_term_id** | Option<**uuid::Uuid**> |  | [optional]
**return_id** | Option<**uuid::Uuid**> |  | [optional]
**single_payment** | Option<**bool**> | `true`: one payment, dropping the term. `false`: back to the order's or the supplier's terms. A `payment_term_id` alone switches it off. Left out: unchanged. | [optional]
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]
**supplier_number** | Option<**String**> |  | [optional]
**total** | Option<**i64**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


