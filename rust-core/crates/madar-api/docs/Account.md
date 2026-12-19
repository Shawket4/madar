# Account

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**balance** | **i64** | The all-time balance, signed by the account's normal side. | 
**code** | **String** | The account code (`1110`), unique per org. | 
**id** | **uuid::Uuid** | The account. | 
**is_active** | **bool** | False once archived. | 
**mapped_roles** | **Vec<String>** | The mapping roles that point at this account. | 
**name** | **String** | The name in the caller's language (`Accept-Language: ar` gives `name_ar`). | 
**name_ar** | **String** | Arabic name. | 
**name_en** | **String** | English name. | 
**org_id** | **uuid::Uuid** | The organisation. | 
**parent_id** | Option<**uuid::Uuid**> | The parent account (display grouping only). | [optional]
**subtype** | [**models::Subtype**](Subtype.md) | The subtype. | 
**template_key** | Option<**String**> | The template key of a seeded account. | [optional]
**r#type** | [**models::AccountType**](AccountType.md) | The type, which follows the subtype. | 
**used** | **bool** | True when any journal line uses the account. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


