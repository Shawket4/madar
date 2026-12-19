# CreateJournalEntry

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | A client reference that makes a retried create harmless. | [optional]
**date** | **String** | The accounting date. | 
**kind** | Option<[**models::EntryKind**](EntryKind.md)> | `manual` (default) or `opening`. | [optional]
**lines** | [**Vec<models::JournalLineInput>**](JournalLineInput.md) | The lines. | 
**memo** | Option<**String**> | The memo. | [optional]
**post** | Option<**bool**> | Post it now (needs `accounting.entries.post`); otherwise it stays a draft. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


