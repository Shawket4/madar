# MappingRow

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**account_id** | Option<**uuid::Uuid**> | The mapped account, if any. | [optional]
**allowed** | [**Vec<models::Subtype>**](Subtype.md) | The subtypes an account may have to be mapped here. | 
**default_account_id** | Option<**uuid::Uuid**> | The template's default account for this row. | [optional]
**r#ref** | Option<**String**> | What narrows the role: a payment method name, a branch id, a payout type, a supplier payment method, an expense category; empty is the org default. | [optional]
**ref_label** | **String** | A label for `ref` (method label, branch name, or the words key of a type). | 
**required** | **bool** | True when posting cannot work without this row. | 
**role** | [**models::Role**](Role.md) | The role. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


