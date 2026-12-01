# PublicBranch

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**code** | **String** |  | 
**id** | **uuid::Uuid** |  | 
**in_mall_enabled** | **bool** |  | 
**in_mall_open_now** | **bool** | Effective-open right now (enabled + open shift + override + window). | 
**in_mall_require_location** | **bool** | When false, in-mall ordering does not require a device GPS location. | 
**name** | **String** |  | 
**otp_required** | **bool** | When false, the public checkout skips OTP verification for this branch. | 
**outside_enabled** | **bool** |  | 
**outside_open_now** | **bool** |  | 
**pickup_enabled** | **bool** |  | 
**pickup_open_now** | **bool** |  | 
**tax_policy** | [**models::OnlineTaxPolicy**](OnlineTaxPolicy.md) | The tax this branch prices online orders under. The storefront renders a tax line from it (exclusive) or an \"includes VAT\" note (inclusive) — the same policy intake will freeze onto the order. | 
**timezone** | **String** | The branch's effective IANA zone — its own, else its org's, else `Africa/Cairo` (`effective_timezone`). The storefront writes dates and times on this clock, never the device's. | 
**umbrella_enabled** | **bool** |  | 
**umbrella_open_now** | **bool** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


