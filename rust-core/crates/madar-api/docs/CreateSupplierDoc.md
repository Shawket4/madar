# CreateSupplierDoc

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**applies_to_doc_id** | Option<**uuid::Uuid**> | Debit note: the bill it is set against. | [optional]
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> |  | [optional]
**doc_date** | Option<**String**> |  | [optional]
**due_date** | Option<**String**> |  | [optional]
**eta_uuid** | Option<**String**> |  | [optional]
**kind** | [**models::DocKind**](DocKind.md) |  | 
**lines** | Option<[**Vec<models::DocLineInput>**](DocLineInput.md)> | May be empty for an opening balance or a debit note that prefills from `return_id`. | [optional]
**note** | Option<**String**> |  | [optional]
**payment_term_id** | Option<**uuid::Uuid**> |  | [optional]
**return_id** | Option<**uuid::Uuid**> | Debit note: prefills the lines when `lines` is empty. | [optional]
**single_payment** | Option<**bool**> | `true`: one payment on the due date (else the document date), whatever the order's or the supplier's terms; not together with `payment_term_id`. | [optional]
**supplier_id** | **uuid::Uuid** |  | 
**supplier_number** | Option<**String**> |  | [optional]
**total** | Option<**i64**> | Opening balance only, signed. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


