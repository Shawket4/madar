# PreviewSheet

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**caption** | **String** | `pick_exactly_one` | `pick_one_at_most` | `pick_any` | `pick_between` | `pick_at_least` | `amount_dial`: the clients word it (`choices.preview.caption.<code>`, with `{min}` / `{max}`). | 
**dial** | Option<[**models::PreviewDial**](PreviewDial.md)> | Amount: the dial's numbers. | [optional]
**max** | Option<**i32**> |  | [optional]
**min** | Option<**i32**> |  | [optional]
**required** | **bool** |  | 
**rows** | Option<[**Vec<models::PreviewRow>**](PreviewRow.md)> | List: the active options, in order. Amount: the levels as chips. | [optional]
**title** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


