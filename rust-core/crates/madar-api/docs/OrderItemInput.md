# OrderItemInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**addons** | Option<[**Vec<models::AddonInput>**](AddonInput.md)> |  | [optional]
**combo** | Option<[**models::ComboInput**](ComboInput.md)> | A line naming a combo item (`kind=combo`) carries its picks here; see COMBOS_CONTRACT.md §3.1. On replay `unit_price` is P as the till charged it and each pick's `share`/`surcharge` are per combo unit. Additive. | [optional]
**menu_item_id** | Option<**uuid::Uuid**> |  | [optional]
**notes** | Option<**String**> |  | [optional]
**optional_field_ids** | Option<**Vec<uuid::Uuid>**> |  | [optional]
**optional_prices** | Option<[**Vec<models::ChargedOptional>**](ChargedOptional.md)> | What each optional field on `optional_field_ids` was CHARGED (MONEY-7), read only where the line's prices are the till's — a replay, a table bill's frozen line — as `unit_price` and the add-ons' prices are. A table line freezes them when it is fired, so a price changed (or a field switched off) before the settle no longer moves the bill. Additive: absent, today's catalogue price stands, as before. | [optional]
**quantity** | **i32** |  | 
**service_mode** | Option<**String**> | Where THIS line is going, when it differs from the cart: `\"takeaway\"` or `\"dine_in\"`. Absent (or anything else) ⇒ as the order's `service_mode` says. Same single effect: no packaging comes off stock for a dine-in line. Additive; older tills omit it. | [optional]
**size_label** | Option<**String**> |  | [optional]
**staff_drink** | Option<[**models::StaffDrinkLine**](StaffDrinkLine.md)> | Put this line on the branch's STAFF POOL: a normal sale whose base configuration (cheapest size + the default of each required choice) is comped, extras still charged. Needs `orders.staff_drink.record`. The server prices the comp; see `docs/staff-drink-comp-contract.md`. Additive — a client that omits it rings an ordinary paid line. Not carried by a ticket's line. | [optional]
**unit_price** | Option<**i32**> | What the customer was actually charged, in piastres.  Read ONLY when a queued offline sale is replayed — see [`ClientPrices`]. On the live path the server prices the line and this is ignored, so a till cannot charge a price of its own choosing and no manual override exists to let anyone try. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


