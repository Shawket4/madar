# PutHubKeyRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**proof** | **String** | The key's own signature over the device's id, hex: whoever sends a key holds its private half. | 
**public_key** | **String** | The device's public key: 64 hex characters. | 
**speaks** | Option<**u32**> | The version of the hub this app speaks. Left out: none. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


