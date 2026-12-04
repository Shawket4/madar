# FlowLive

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**enabled** | **bool** | The branch's switch. Off: `units` is empty. | 
**late_after_minutes** | **i32** | Minutes before a waiting unit shows as late (the branch's setting, or the default). | 
**now** | **chrono::DateTime<chrono::FixedOffset>** | The server's clock for this answer: waits are measured against it. | 
**receipt_qr** | **bool** | Print the tracking QR on the receipt (read only while `enabled`). | 
**units** | [**Vec<models::FlowUnit>**](FlowUnit.md) | Not yet handed over, oldest first: counter sales, dine-in rounds and online orders. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


