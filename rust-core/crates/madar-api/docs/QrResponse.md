# QrResponse

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**centre_logo** | Option<**bool**> | Whether anything sits in the middle of the code: always on the card (the shop's logo, or Madar's mark), never on the receipt QR, and on the unbranded code only when `centre_logo` was asked for AND the shop has a printable logo on the branding tier. `false` with `unbranded=true` and `centre_logo=true` is how a client learns there was no logo to put there. | [optional]
**kind** | **String** |  | 
**long_url** | **String** |  | 
**qr_data_url** | **String** | `data:image/png;base64,…` (or `data:image/svg+xml;base64,…` when `svg=true`).  Paste into a browser `<img src=\"…\">` to verify. | 
**short_code** | **String** |  | 
**short_url** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


