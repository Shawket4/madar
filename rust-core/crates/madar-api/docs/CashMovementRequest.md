# CashMovementRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount** | **i32** |  | 
**client_ref** | Option<**uuid::Uuid**> |  | [optional]
**corrects_id** | Option<**uuid::Uuid**> |  | [optional]
**created_at** | Option<**String**> |  | [optional]
**device_id** | Option<**uuid::Uuid**> |  | [optional]
**expense_advance_to** | Option<**uuid::Uuid**> | A pay-out handed to an employee for shop purchases: logged in Dawam as their expense advance, never deducted (AV-8). | [optional]
**kind** | Option<[**models::CashMovementKind**](CashMovementKind.md)> |  | [optional]
**note** | **String** |  | 
**payout_item_id** | Option<**uuid::Uuid**> | For a stock purchase only: the org inventory item it bought. A label: no stock movement, no cost, no PO. Live, another org's item is a 404; on replay it is dropped. | [optional]
**payout_type** | Option<[**models::PayoutType**](PayoutType.md)> | What a pay-out was for: a LABEL for the pay-outs analytics, never a cost (owner, 2026-12-12). Only with `kind` pay_out. Absent = Unspecified (every client before it). Read as a word, not a strict enum, so an unknown one never fails a queued envelope: live it is refused (400), on replay the label is dropped and the money booked. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


