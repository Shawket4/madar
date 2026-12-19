# JournalEntry

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | The location of a day-stream entry. | [optional]
**branch_name** | Option<**String**> | The location's name. | [optional]
**created_at** | **String** | When it was created. | 
**created_by** | Option<**uuid::Uuid**> | Who created it (absent for the poster). | [optional]
**created_by_name** | Option<**String**> | That person's name. | [optional]
**date** | **String** | The accounting date. | 
**event_date** | Option<**String**> | When the event happened, if the entry was moved past the lock date. | [optional]
**id** | **uuid::Uuid** | The entry. | 
**kind** | [**models::EntryKind**](EntryKind.md) | What kind of entry. | 
**lines** | [**Vec<models::JournalLine>**](JournalLine.md) | The lines (empty in lists). | 
**memo** | Option<**String**> | The memo. | [optional]
**number** | Option<**i32**> | The number, minted at posting (absent on a draft). | [optional]
**org_id** | **uuid::Uuid** | The organisation. | 
**posted_at** | Option<**String**> | When it was posted. | [optional]
**posted_by** | Option<**uuid::Uuid**> | Who posted it. | [optional]
**posted_by_name** | Option<**String**> | That person's name. | [optional]
**r#ref** | Option<**String**> | The reference (`JE-12`), absent on a draft. | [optional]
**reversed_by_id** | Option<**uuid::Uuid**> | The entry that reversed this one. | [optional]
**reversed_by_ref** | Option<**String**> | That entry's reference. | [optional]
**reverses_id** | Option<**uuid::Uuid**> | The entry this one reverses. | [optional]
**reverses_ref** | Option<**String**> | That entry's reference. | [optional]
**source_id** | Option<**uuid::Uuid**> | The source document or day stream. | [optional]
**source_ref** | Option<**String**> | The source's display reference (`BL-124`, `Branch A · 2026-12-19`). | [optional]
**source_type** | Option<[**models::SourceType**](SourceType.md)> | The source type of an automatic entry. | [optional]
**source_version** | Option<**i32**> | Which posting of the source this is (1, 2, ...). | [optional]
**status** | [**models::EntryStatus**](EntryStatus.md) | Where it is in its life. | 
**total** | **i64** | The sum of the debits. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


