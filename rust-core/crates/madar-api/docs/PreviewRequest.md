# PreviewRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | Price and cost as at this branch; absent = catalogue / org-level cost. | [optional]
**doses** | Option<[**Vec<models::PreviewDose>**](PreviewDose.md)> | The doses dialled: a dose group's option and the amount, as a teller would dial it (held to the size's range like a sale). A dose not named is made at the size's starting amount, as a sale that says nothing is. | [optional]
**option_ids** | Option<**Vec<uuid::Uuid>**> | Chosen modifier options, including item-private optional-field ids. | [optional]
**quantity** | Option<**i32**> |  | [optional]
**service_mode** | Option<**String**> | `takeaway` (default) | `dine_in`. | [optional]
**size_label** | Option<**String**> | Size to price and deduct; absent = the order path's default (base price, first size's recipe). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


