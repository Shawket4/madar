# PhoneOrderInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address_id** | Option<**uuid::Uuid**> | The saved address the caller confirmed, unchanged (`GET /customers/{id}/addresses`): the order takes every part of it and its map point, so the rider can open the way there. Ignored when it is not this phone's. | [optional]
**address_line** | Option<**String**> | As the customer said it. Needed unless `address_id` is given. | [optional]
**branch_id** | **uuid::Uuid** |  | 
**client_ref** | **uuid::Uuid** | Idempotency key: the cart's own, kept until the order is saved. The same order sent again answers with the one it made; a changed one is refused (422 `IDEMPOTENCY_KEY_REUSED`), never answered with the old one. If the cart was already sent to the kitchen under it, that ticket becomes this order's. | 
**customer_name** | **String** |  | 
**customer_phone** | **String** |  | 
**delivery_fee** | Option<**i64**> | The delivery fee, typed. Without it, the zone's. | [optional]
**delivery_notes** | Option<**String**> | For the rider, about the address. Kept with it for the next call. | [optional]
**items** | [**Vec<models::CartLineInput>**](CartLineInput.md) |  | 
**kitchen_notes** | Option<**Vec<String>**> | What the kitchen's screens say of each dish, one entry per item in the order of `items` (blank for none): never on the bag or to the customer. | [optional]
**order_note** | Option<**String**> | About this order alone (\"gift wrap\"). The rider reads it after their own; the saved address never gets it. | [optional]
**payment_method_hint** | **String** | How they said they will pay: one of the shop's payment methods. | 
**prepaid_method** | Option<**String**> | They already paid, by this method (an InstaPay the shop has seen): the rider collects nothing. Never cash. | [optional]
**quoted_total** | Option<**i64**> | The total the teller read out. A different one now is refused (409 `DELIVERY_TOTAL_CHANGED`, with the new `total`) and nothing is saved. | [optional]
**zone_id** | Option<**uuid::Uuid**> | The delivery zone, when the shop has zones and one was picked. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


