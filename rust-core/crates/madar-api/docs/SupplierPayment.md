# SupplierPayment

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**allocated** | **i64** |  | 
**allocations** | [**Vec<models::AllocationView>**](AllocationView.md) |  | 
**amount** | **i64** |  | 
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**branch_name** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**created_by** | **uuid::Uuid** |  | 
**id** | **uuid::Uuid** |  | 
**method** | [**models::PaymentMethod**](PaymentMethod.md) |  | 
**note** | Option<**String**> |  | [optional]
**number** | **i32** |  | 
**org_id** | **uuid::Uuid** |  | 
**paid_on** | Option<**String**> |  | [optional]
**posted_at** | Option<**String**> |  | [optional]
**posted_by** | Option<**uuid::Uuid**> |  | [optional]
**r#ref** | **String** | `PY-44`. | 
**reference** | Option<**String**> |  | [optional]
**reverse_reason** | Option<**String**> |  | [optional]
**reversed_on** | Option<**String**> |  | [optional]
**scheduled_for** | Option<**String**> |  | [optional]
**status** | [**models::PaymentStatus**](PaymentStatus.md) |  | 
**supplier_id** | **uuid::Uuid** |  | 
**supplier_name** | **String** |  | 
**till_cash_movement_id** | Option<**uuid::Uuid**> |  | [optional]
**till_id** | Option<**uuid::Uuid**> |  | [optional]
**unallocated** | **i64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


