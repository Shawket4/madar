# AiChatRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | The scope, as the dashboard's scope bar says it: a branch id, or the nil id for every branch the caller may see. A branch the caller cannot see is refused (403). Omit it and the `X-Branch-Id` header decides, as before. | [optional]
**conversation_id** | Option<**uuid::Uuid**> | Continue a stored conversation. When set, history is loaded from the server and `history` below is ignored — this is the path that gives resumable chats and unlimited, compacted context.  Omit it to start a new conversation; the response says which one was created. | [optional]
**history** | Option<[**Vec<models::HistoryTurn>**](HistoryTurn.md)> | Recent prior turns, oldest first. The stateless fallback, kept for clients that manage their own window and for one-off questions. Ignored when `conversation_id` is set. The server caps it regardless. | [optional]
**locale** | Option<**String**> | Answer language — \"en\" or \"ar\" (default \"en\"). Drives translated labels and the reply language. | [optional]
**question** | **String** | The merchant's plain-language question, e.g. \"top 5 products last month\" or \"أعلى ٥ منتجات الشهر الماضي\". | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


