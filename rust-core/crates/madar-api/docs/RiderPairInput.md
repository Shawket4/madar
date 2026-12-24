# RiderPairInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**app_version** | Option<**String**> |  | [optional]
**install_id** | **uuid::Uuid** | Made once per install of the app. A phone belongs to one rider at a time. | 
**key** | **String** | What follows the `#` in the code's address. It connects a phone within ten minutes of being shown, and once. | 
**lang** | **String** | `ar` or `en`: what its notifications are written in. | 
**model** | Option<**String**> | \"Samsung A15\": for the till to say which phone it is. | [optional]
**platform** | **String** | `android` or `ios`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


