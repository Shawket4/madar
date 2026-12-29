# SwapTablesRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**id** | Option<**uuid::Uuid**> | The till's own id for this swap (its outbox op id). A swap already applied under this id answers again without moving anything, so a resend after a lost answer cannot swap the parties back. Additive: absent, every call swaps, as before. | [optional]
**moved_at** | Option<**String**> | When the move was made, by the till's corrected clock. With it, only the parties named by `on_a` and `on_b` are moved: a move sent late never moves whoever sat down since. Additive: absent, whoever sits there now is moved, as before. | [optional]
**on_a** | Option<[**models::SwapParty**](SwapParty.md)> | Who the till saw at `table_a`; absent when nobody sat there. | [optional]
**on_b** | Option<[**models::SwapParty**](SwapParty.md)> | Who the till saw at `table_b`; absent when nobody sat there. | [optional]
**table_a** | **uuid::Uuid** |  | 
**table_b** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


