# VatSummary

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | The location filter. | [optional]
**from** | **String** | First day. | 
**input_vat** | **i64** | Σ input VAT. | 
**months** | [**Vec<models::VatMonth>**](VatMonth.md) | One row per month. | 
**net_due** | **i64** | Output less input. | 
**output_vat** | **i64** | Σ output VAT. | 
**to** | **String** | Last day. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


