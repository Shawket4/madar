# CreateAdvanceRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount_piastres** | **i64** |  | 
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**employee_id** | Option<**uuid::Uuid**> | Admin-only; omitted on `/staff/me/_*`. | [optional]
**installments** | Option<**i32**> | Defaults to 1 — repaid in full from the next payslip. | [optional]
**reason** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


