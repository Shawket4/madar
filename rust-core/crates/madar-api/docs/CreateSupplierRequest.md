# CreateSupplierRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address** | Option<**String**> |  | [optional]
**bank_details** | Option<**String**> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**code** | Option<**String**> | The organisation's own code; unique per org, ignoring case. Blank = none. | [optional]
**contact_name** | Option<**String**> |  | [optional]
**email** | Option<**String**> |  | [optional]
**lead_days** | Option<**i32**> | 0 to 365. | [optional]
**name** | **String** |  | 
**notes** | Option<**String**> |  | [optional]
**payment_term_id** | Option<**uuid::Uuid**> |  | [optional]
**phone** | Option<**String**> |  | [optional]
**tax_id** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


