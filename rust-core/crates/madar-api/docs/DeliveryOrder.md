# DeliveryOrder

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**accepted_at** | Option<**String**> | When the order first left `received` (set once). The order flow measures the wait from here. Additive. | [optional]
**address_id** | Option<**uuid::Uuid**> | The saved address it was sent to, when it was saved. | [optional]
**address_line** | Option<**String**> |  | [optional]
**branch_id** | **uuid::Uuid** |  | 
**cancel_reason** | Option<**String**> |  | [optional]
**cancel_restocked** | Option<**bool**> |  | [optional]
**cancelled_at** | Option<**String**> |  | [optional]
**cart** | **serde_json::Value** | The frozen priced line snapshot the POS renders before finalize. | 
**channel** | **String** |  | 
**confirmed_at** | Option<**String**> |  | [optional]
**contact_override** | Option<**bool**> | \"Ordered by X for Y\": the snapshot phone is not the customer's own. | [optional]
**created_at** | **String** |  | 
**customer_id** | Option<**uuid::Uuid**> | The customer this order belongs to (design §2.5). `customer_name` and `customer_phone` beside it are the SNAPSHOT — what was typed, what the driver calls — and stay as they were whatever happens to the customer. `None` for an order from before customers existed whose phone is not a valid number. | [optional]
**customer_lat** | Option<**f64**> |  | [optional]
**customer_lng** | Option<**f64**> |  | [optional]
**customer_name** | **String** |  | 
**customer_phone** | **String** |  | 
**delivered_at** | Option<**String**> |  | [optional]
**delivery_fee** | **i64** |  | 
**delivery_notes** | Option<**String**> |  | [optional]
**delivery_ref** | Option<**String**> |  | [optional]
**delivery_zone_id** | Option<**uuid::Uuid**> |  | [optional]
**discount_amount** | Option<**i64**> |  | [optional]
**discount_id** | Option<**uuid::Uuid**> | Frozen channel discount on the item subtotal. `discount_amount` is 0 when none. | [optional]
**discount_rate** | Option<**f64**> | The stored value — a fraction for a percentage. Same column as [`DeliveryOrder::discount_value`]. | [optional]
**discount_type** | Option<**String**> |  | [optional]
**discount_value** | Option<**i64**> | LEGACY SPELLING on the wire — an integer, 0-100 for a percentage. See `discounts::wire`: a double here fails to deserialise the whole DELIVERY ORDER on every shipped till, not just this field. | [optional]
**distance_source** | Option<**String**> | How `road_distance_meters` was measured: `osrm` (routed) or `haversine` (straight line — the routing fallback, and always the in-mall walking distance). `None` exactly when no distance was recorded. | [optional]
**door_at** | Option<**String**> |  | [optional]
**door_cash** | Option<**i64**> | The part they took in cash beside a method that is not cash. | [optional]
**door_method** | Option<**String**> | How they say it was paid, by a payment method's name. | [optional]
**door_outcome** | Option<**String**> | What the rider said at the door, from their phone: `delivered` or `not_delivered`. A word and not a sale: `status` stays `out_for_delivery` until the money is counted. It is about the trip the order is on now (`madar_delivery::door::of_this_trip` says so). | [optional]
**door_reason** | Option<**String**> | Why not: `no_answer`, `refused`, `wrong_address` or `other`. | [optional]
**door_rider_id** | Option<**uuid::Uuid**> | Whose word it is. | [optional]
**extra_prep_minutes** | **i32** | Extra prep minutes the teller added on top of the branch base (multiples of 5). | 
**floor** | Option<**String**> |  | [optional]
**hand_in_id** | Option<**uuid::Uuid**> | The rider's count this sale came in with. | [optional]
**id** | **uuid::Uuid** |  | 
**landmark** | Option<**String**> |  | [optional]
**order_id** | Option<**uuid::Uuid**> |  | [optional]
**org_id** | **uuid::Uuid** |  | 
**otp_verified** | **bool** |  | 
**out_for_delivery_at** | Option<**String**> |  | [optional]
**payment_method** | Option<**String**> | What was actually taken at the door. Set at finalize and only then; `Some` exactly when the order is `delivered`. | [optional]
**payment_method_hint** | Option<**String**> | What the customer SAID they would pay with, at checkout. Display only. | [optional]
**place_name** | Option<**String**> |  | [optional]
**prepaid_method** | Option<**String**> | Paid before it left, by this method: nothing to collect. | [optional]
**preparing_at** | Option<**String**> |  | [optional]
**ready_at** | Option<**String**> |  | [optional]
**receipt_printed_at** | Option<**String**> |  | [optional]
**rejected_at** | Option<**String**> |  | [optional]
**rider_id** | Option<**uuid::Uuid**> | The rider who had it LAST, and their name. They have it now only while `status` is `out_for_delivery`. | [optional]
**rider_name** | Option<**String**> |  | [optional]
**road_distance_meters** | Option<**i32**> |  | [optional]
**service_charge_amount** | Option<**i64**> | Always 0: the service charge is dine-in only. Present so the till can render the same breakdown for every kind of sale. | [optional]
**service_charge_rate_applied** | Option<**f64**> |  | [optional]
**status** | **String** |  | 
**subtotal** | **i64** |  | 
**taken_by** | Option<**uuid::Uuid**> | Set on an order taken by phone: who took it down. `null`: the customer placed it. Additive, like every field below: a till that knows none of them reads the order as it always did. | [optional]
**tax_amount** | Option<**i64**> | The tax as priced at intake, under the policy frozen beside it. Inside `total` when `tax_inclusive`, added to it otherwise. Finalize does not re-price: a rate the shop changes between the quote and the door does not move a bill the customer already agreed. | [optional]
**tax_inclusive** | Option<**bool**> | Copy of the ONE inclusivity flag (org, branch override) as it stood at intake — not a setting of its own. | [optional]
**tax_rate_applied** | Option<**f64**> | Fraction, not a percentage: `0.14` is 14%. | [optional]
**total** | **i64** | The quote: `subtotal - discount_amount + delivery_fee`, plus `tax_amount` when the tax is exclusive. Replayed verbatim at finalize. | 
**unit_number** | Option<**String**> |  | [optional]
**updated_at** | **String** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


