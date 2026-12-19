# CreateSupplierPayment

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**allocations** | Option<[**Vec<models::AllocationInput>**](AllocationInput.md)> |  | [optional]
**amount** | **i64** |  | 
**auto_allocate** | Option<**bool**> | Default true: oldest due first. | [optional]
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> |  | [optional]
**method** | [**models::PaymentMethod**](PaymentMethod.md) |  | 
**note** | Option<**String**> |  | [optional]
**paid_on** | Option<**String**> |  | [optional]
**post** | Option<**bool**> | Default false. | [optional]
**reference** | Option<**String**> |  | [optional]
**scheduled_for** | Option<**String**> |  | [optional]
**supplier_id** | **uuid::Uuid** |  | 
**till_id** | Option<**uuid::Uuid**> | Required for `till_cash`. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


