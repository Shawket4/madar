# PurchaseOrderFull

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**alternative_group_id** | Option<**uuid::Uuid**> | Quotes for the same need share this id. | [optional]
**approved_at** | Option<**String**> |  | [optional]
**approved_by** | Option<**uuid::Uuid**> |  | [optional]
**approved_by_name** | Option<**String**> |  | [optional]
**branch_id** | **uuid::Uuid** |  | 
**branch_name** | Option<**String**> | Branch label — populated by the order lists so the \"All branches\" view can show which branch each PO belongs to; other endpoints leave it null. | [optional]
**cancel_note** | Option<**String**> |  | [optional]
**closed_short** | Option<**bool**> |  | [optional]
**closed_short_at** | Option<**String**> |  | [optional]
**closed_short_by** | Option<**uuid::Uuid**> |  | [optional]
**closed_short_by_name** | Option<**String**> |  | [optional]
**closed_short_reason** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**created_by** | **uuid::Uuid** |  | 
**created_by_name** | Option<**String**> |  | [optional]
**expected_at** | Option<**String**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**is_late** | Option<**bool**> | Past its expected date and still waiting for goods (ordered or partly received). | [optional]
**note** | Option<**String**> |  | [optional]
**org_id** | **uuid::Uuid** |  | 
**payment_term_id** | Option<**uuid::Uuid**> |  | [optional]
**received_at** | Option<**String**> |  | [optional]
**received_by** | Option<**uuid::Uuid**> |  | [optional]
**reference** | Option<**String**> |  | [optional]
**reject_note** | Option<**String**> | Why an approver sent the order back. | [optional]
**rejected_at** | Option<**String**> |  | [optional]
**rejected_by** | Option<**uuid::Uuid**> |  | [optional]
**rejected_by_name** | Option<**String**> |  | [optional]
**sent_at** | Option<**String**> |  | [optional]
**sent_by** | Option<**uuid::Uuid**> |  | [optional]
**sent_by_name** | Option<**String**> |  | [optional]
**status** | **String** |  | 
**submitted_at** | Option<**String**> |  | [optional]
**submitted_by** | Option<**uuid::Uuid**> |  | [optional]
**submitted_by_name** | Option<**String**> |  | [optional]
**supplier_id** | Option<**uuid::Uuid**> |  | [optional]
**supplier_name** | Option<**String**> |  | [optional]
**supplier_ref** | Option<**String**> | The supplier's own reference for the order. | [optional]
**total** | Option<**i64**> | Piastres: the sum of the lines' `line_cost`. | [optional]
**updated_at** | **String** |  | 
**approval_line** | Option<**i64**> | The organisation's approval line in piastres (a total above it needs an approver); `null` when none is set or Suppliers and payables is off. | [optional]
**lines** | [**Vec<models::PurchaseOrderLine>**](PurchaseOrderLine.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


