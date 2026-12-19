# StockTransfer

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**accepted** | Option<[**models::TransferStamp**](TransferStamp.md)> | Who accepted the request or proposal. | [optional]
**approval_needed** | Option<**bool**> | Accepting it needs `inventory.transfers.approve` (value over the limit). | [optional]
**backorder_of** | Option<**uuid::Uuid**> | The transfer this one re-sends a shortfall of. | [optional]
**backorder_of_reference** | Option<**String**> |  | [optional]
**cancelled** | Option<[**models::TransferStamp**](TransferStamp.md)> |  | [optional]
**close_note** | Option<**String**> |  | [optional]
**closed** | Option<[**models::TransferStamp**](TransferStamp.md)> | Who closed it (a part-received transfer ended). | [optional]
**created** | [**models::TransferStamp**](TransferStamp.md) |  | 
**destination_branch_id** | **uuid::Uuid** |  | 
**destination_branch_name** | **String** |  | 
**destination_kind** | [**models::BranchKind**](BranchKind.md) |  | 
**differences** | Option<[**Vec<models::TransferDifference>**](TransferDifference.md)> | The differences it closed with. | [optional]
**dispatched** | Option<[**models::TransferStamp**](TransferStamp.md)> |  | [optional]
**expected_at** | Option<**String**> | When the stock is expected to arrive. | [optional]
**id** | **uuid::Uuid** |  | 
**initiated_by** | Option<[**models::Side**](Side.md)> | Which SIDE started it (not a user): `destination` = a request, `source` = a draft or a proposal. | [optional]
**lines** | [**Vec<models::StockTransferLine>**](StockTransferLine.md) |  | 
**markup_bp** | Option<**i32**> | The markup (basis points) frozen at dispatch for `cost_plus`. | [optional]
**note** | Option<**String**> |  | [optional]
**org_id** | **uuid::Uuid** |  | 
**pricing** | Option<[**models::TransferPricing**](TransferPricing.md)> | How it was priced, frozen at dispatch. | [optional]
**receipts** | Option<[**Vec<models::TransferReceipt>**](TransferReceipt.md)> | Every receipt so far, oldest first. | [optional]
**received** | Option<[**models::TransferStamp**](TransferStamp.md)> |  | [optional]
**reference** | **String** | `TR-1043`, per org. | 
**requested** | Option<[**models::TransferStamp**](TransferStamp.md)> |  | [optional]
**source_branch_id** | **uuid::Uuid** |  | 
**source_branch_name** | **String** |  | 
**source_kind** | [**models::BranchKind**](BranchKind.md) |  | 
**status** | [**models::TransferStatus**](TransferStatus.md) |  | 
**value** | Option<**i64**> | Piastres: Σ qty_sent × (frozen unit cost, else the source's current cost); `None` when no line has a cost. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


