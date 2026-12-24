# SupplierDocFull

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**allocated** | **i64** |  | 
**allocations** | [**Vec<models::AllocationView>**](AllocationView.md) |  | 
**applies_to_doc_id** | Option<**uuid::Uuid**> |  | [optional]
**applies_to_ref** | Option<**String**> |  | [optional]
**approved_by** | Option<**uuid::Uuid**> |  | [optional]
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**branch_name** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**created_by** | **uuid::Uuid** |  | 
**delivered_to** | **Vec<String>** |  | 
**doc_date** | **String** |  | 
**due_date** | Option<**String**> |  | [optional]
**eta_uuid** | Option<**String**> |  | [optional]
**hold_note** | Option<**String**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**installments** | [**Vec<models::DocInstallment>**](DocInstallment.md) |  | 
**kind** | [**models::DocKind**](DocKind.md) |  | 
**lines** | [**Vec<models::SupplierDocLine>**](SupplierDocLine.md) |  | 
**match_warning_count** | **i32** |  | 
**note** | Option<**String**> |  | [optional]
**number** | **i32** |  | 
**on_hold** | **bool** |  | 
**org_id** | **uuid::Uuid** |  | 
**pay_state** | Option<[**models::PayState**](PayState.md)> | Posted bills and positive openings only. | [optional]
**payment_term_id** | Option<**uuid::Uuid**> |  | [optional]
**posted_at** | Option<**String**> |  | [optional]
**posted_by** | Option<**uuid::Uuid**> |  | [optional]
**purchase_orders** | [**Vec<models::PoRef>**](PoRef.md) |  | 
**r#ref** | **String** | `BL-124`, `DN-9`, `OB-1`. | 
**residual** | **i64** | For a debit note or negative opening: the credit not yet set against a bill (on account). | 
**return_id** | Option<**uuid::Uuid**> |  | [optional]
**reversed_by_id** | Option<**uuid::Uuid**> |  | [optional]
**reverses_id** | Option<**uuid::Uuid**> |  | [optional]
**reverses_ref** | Option<**String**> |  | [optional]
**single_payment** | Option<**bool**> | One payment on the due date (else the document date), whatever the order's or the supplier's terms. Additive. | [optional]
**status** | [**models::DocStatus**](DocStatus.md) |  | 
**subtotal** | **i64** |  | 
**supplier_id** | **uuid::Uuid** |  | 
**supplier_name** | **String** |  | 
**supplier_number** | Option<**String**> | The supplier's own number for it. | [optional]
**total** | **i64** | An opening may be negative. | 
**vat** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


