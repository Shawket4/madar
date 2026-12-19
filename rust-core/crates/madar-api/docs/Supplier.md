# Supplier

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address** | Option<**String**> |  | [optional]
**bank_details** | Option<**String**> |  | [optional]
**code** | Option<**String**> | The organisation's own code for the supplier; unique per org, ignoring case. | [optional]
**contact_name** | Option<**String**> |  | [optional]
**created_at** | **String** |  | 
**email** | Option<**String**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**lead_days** | Option<**i32**> | Days from order to delivery, 0 to 365; the default due date of an order. | [optional]
**name** | **String** |  | 
**notes** | Option<**String**> |  | [optional]
**org_id** | **uuid::Uuid** |  | 
**payment_term_id** | Option<**uuid::Uuid**> | The supplier's default payment term (Suppliers and payables). | [optional]
**phone** | Option<**String**> |  | [optional]
**tax_id** | Option<**String**> |  | [optional]
**updated_at** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


