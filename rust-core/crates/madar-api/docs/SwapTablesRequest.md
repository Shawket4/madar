# SwapTablesRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**id** | Option<**uuid::Uuid**> | The till's own id for this swap (its outbox op id). A swap already applied under this id answers again without moving anything, so a resend after a lost answer cannot swap the parties back. Additive: absent, every call swaps, as before. | [optional]
**table_a** | **uuid::Uuid** |  | 
**table_b** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


