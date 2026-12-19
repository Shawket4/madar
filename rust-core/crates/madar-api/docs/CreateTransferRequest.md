# CreateTransferRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**destination_branch_id** | **uuid::Uuid** |  | 
**expected_at** | Option<**String**> | When the goods are expected to arrive (optional). | [optional]
**lines** | [**Vec<models::TransferLineInput>**](TransferLineInput.md) | At least one; each ingredient once. | 
**note** | Option<**String**> |  | [optional]
**propose** | Option<**bool**> | The SOURCE offers stock the destination has not asked for (status `requested`, accepted by the destination). Not together with `request`. | [optional]
**request** | Option<**bool**> |  | [optional]
**source_branch_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


