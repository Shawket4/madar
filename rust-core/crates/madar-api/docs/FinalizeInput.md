# FinalizeInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**payment_method** | **String** | The actual method the customer paid (overrides the hint). Must be an org method. | 
**serve_split** | Option<[**models::ServeSplitInput**](ServeSplitInput.md)> | Who served what, when the order is split across people: the same object as `serve_split` on an order, each line named by its index in this delivery order's `cart.lines` (a combo: its header line). Attribution only, never a reason to refuse the finalize. Additive. | [optional]
**sold_by** | Option<**uuid::Uuid**> | Who was picked as serving at checkout, on a branch that asks (`branches.serve_pick`: at Charge). Same rule as `sold_by` on an order: attribution only; someone who cannot ring sales at the branch is recorded as nobody, never refused. A phone order nobody was picked for is the sale of whoever took the call. Additive. | [optional]
**till_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


