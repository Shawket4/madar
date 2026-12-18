# BroadcastInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**audience** | Option<[**models::Audience**](Audience.md)> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never sent twice. | [optional]
**idempotency_key** | Option<**String**> | One per message the composer sends (8 to 64 letters, digits or dashes), kept across its retries: a key already used in this shop answers the broadcast it created and sends nothing again. | [optional]
**message** | [**models::Message**](Message.md) |  | 
**scheduled_for** | Option<**String**> | Absent = now. Otherwise 5 minutes to 30 days ahead. | [optional]
**whatsapp_fallback** | Option<**bool**> | Also WhatsApp members with no card in a wallet (costs the shop). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


