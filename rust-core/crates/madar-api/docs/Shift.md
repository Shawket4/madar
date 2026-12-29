# Shift

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**branch_name** | Option<**String**> | Branch label (populated by reads; may be null on some write responses). | [optional]
**cash_discrepancy** | Option<**i64**> |  | [optional]
**closed_at** | Option<**String**> |  | [optional]
**closed_by** | Option<**uuid::Uuid**> |  | [optional]
**closing_cash_declared** | Option<**i64**> |  | [optional]
**closing_cash_system** | Option<**i64**> | What the system expected at close. `null` while the till is open, and on a closed one where the close report is hidden from the caller (`till_close_report`), as are the difference and `reconciliation_status`. | [optional]
**device_code** | Option<**String**> |  | [optional]
**device_id** | Option<**uuid::Uuid**> |  | [optional]
**device_label** | Option<**String**> |  | [optional]
**disagreement_count** | **i64** | Methods whose count was disputed; the cash line is not among them where the close report is hidden from the caller. | 
**flagged_at** | Option<**String**> |  | [optional]
**force_close_reason** | Option<**String**> |  | [optional]
**force_closed_at** | Option<**String**> |  | [optional]
**force_closed_by** | Option<**uuid::Uuid**> |  | [optional]
**held_orders_left_open** | Option<**i32**> | Held (parked) orders the closing teller was warned about and left open for the next till, and their total in minor units. `null` when the close did not say (older clients, forced closes). Additive. | [optional]
**held_orders_left_open_total** | Option<**i64**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**notes** | Option<**String**> |  | [optional]
**old_bills_at_close** | Option<**i32**> |  | [optional]
**open_bills_at_close** | Option<**i32**> |  | [optional]
**opened_at** | **String** |  | 
**opened_while_another_open** | **bool** |  | 
**opening_cash** | **i64** |  | 
**opening_cash_edit_reason** | Option<**String**> |  | [optional]
**opening_cash_original** | Option<**i64**> |  | [optional]
**opening_cash_was_edited** | **bool** |  | 
**other_till_id** | Option<**uuid::Uuid**> |  | [optional]
**reconciliation_status** | Option<**String**> | `clean` | `disagreed` | `unreviewed` | null (open, or closed before reconciliation existed) | [optional]
**status** | [**models::TillStatus**](TillStatus.md) | `open` | `closed` | `force_closed` | 
**teller_id** | **uuid::Uuid** |  | 
**teller_name** | **String** |  | 
**timezone** | Option<**String**> |  | [optional]
**verification** | [**models::TillVerification**](TillVerification.md) | `server` | `lan` | `unverified` | `legacy` | 
**till_id** | Option<**uuid::Uuid**> |  | [optional]
**till_name** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


