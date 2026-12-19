# GeneralLedgerLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**balance** | **i64** | The running balance, signed by the account's normal side. | 
**branch_name** | Option<**String**> | The location's name. | [optional]
**credit** | **i64** | The credit amount. | 
**date** | **String** | The date. | 
**debit** | **i64** | The debit amount. | 
**entry_id** | **uuid::Uuid** | The entry. | 
**entry_ref** | Option<**String**> | Its reference (`JE-12`). | [optional]
**kind** | [**models::EntryKind**](EntryKind.md) | The entry's kind. | 
**label** | Option<**String**> | The line note. | [optional]
**memo** | Option<**String**> | The entry's memo. | [optional]
**source_ref** | Option<**String**> | The source's display reference. | [optional]
**source_type** | Option<[**models::SourceType**](SourceType.md)> | The entry's source type. | [optional]
**supplier_name** | Option<**String**> | The supplier's name. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


