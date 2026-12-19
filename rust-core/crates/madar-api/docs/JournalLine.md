# JournalLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**account_code** | **String** | The account's code. | 
**account_id** | **uuid::Uuid** | The account. | 
**account_name** | **String** | The account's name in the caller's language. | 
**branch_id** | Option<**uuid::Uuid**> | The location the line belongs to. | [optional]
**branch_name** | Option<**String**> | The location's name. | [optional]
**credit** | **i64** | The credit amount (0 on a debit line). | 
**debit** | **i64** | The debit amount (0 on a credit line). | 
**id** | **uuid::Uuid** | The line. | 
**label** | Option<**String**> | A line note. | [optional]
**position** | **i32** | Its order in the entry. | 
**role** | Option<[**models::Role**](Role.md)> | The mapping role that produced the line (absent on manual lines). | [optional]
**supplier_id** | Option<**uuid::Uuid**> | The supplier the line belongs to. | [optional]
**supplier_name** | Option<**String**> | The supplier's name. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


