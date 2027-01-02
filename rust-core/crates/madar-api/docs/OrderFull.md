# OrderFull

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**all_voided_at** | Option<**String**> | Everything on it was voided, item by item: `status` stays `refunded`, and it reads as voided. Sent only then. Additive. | [optional]
**amount_tendered** | Option<**i64**> |  | [optional]
**branch_id** | **uuid::Uuid** |  | 
**change_given** | Option<**i64**> |  | [optional]
**created_at** | **String** |  | 
**customer_id** | Option<**uuid::Uuid**> | The customer this sale belongs to (design §2.5) — the same id the sync feed's order row carries. `customer_name` beside it is the snapshot of what was typed or printed; this is who it was. A soft reference: `None` for a walk-in, and it may name a customer since merged (resolve through `GET /customers/{id}`) or erased. | [optional]
**customer_name** | Option<**String**> |  | [optional]
**delivery_channel** | Option<**String**> | Delivery channel (\"in_mall\" | \"outside\") of the linked delivery order, surfaced on the list so clients can flag + segment delivery orders without a per-order detail fetch. `null` for dine-in orders. | [optional]
**delivery_fee** | **i64** | Delivery charge in piastres, shown separately from the item subtotal. Always 0 for dine-in orders; for delivery orders `total_amount == subtotal + tax_amount + delivery_fee` (minus discount). | 
**delivery_lat** | Option<**f64**> | Customer location of the linked delivery order, so clients can link out to a map (e.g. Google Maps) without a per-order detail fetch. `null` for dine-in orders or delivery orders without captured coordinates. | [optional]
**delivery_lng** | Option<**f64**> |  | [optional]
**delivery_order_id** | Option<**uuid::Uuid**> | Links a finalized delivery order back to its `delivery_orders` row (customer, address, channel, zone). `null` for dine-in orders. | [optional]
**device_code** | Option<**String**> | That device's code (`36B`), stored with the order. `null` when server-numbered. | [optional]
**device_id** | Option<**uuid::Uuid**> | The device that numbered this sale (contract R4). `null` for server-numbered orders (old clients, dashboard, delivery). | [optional]
**discount_amount** | **i64** |  | 
**discount_applied_by** | Option<**uuid::Uuid**> | Who applied the discount. Additive. | [optional]
**discount_applied_by_name** | Option<**String**> |  | [optional]
**discount_approval_id** | Option<**uuid::Uuid**> | The manager approval that let the discount past the person's cap. Additive. | [optional]
**discount_approved_by_name** | Option<**String**> | The approving manager's name, when the approval was recorded. Additive. | [optional]
**discount_id** | Option<**uuid::Uuid**> |  | [optional]
**discount_kind** | Option<**String**> | `preset` | `manual_amount` | `manual_percent`; `null` without a discount or on sales from before discounts were attributed. Additive. | [optional]
**discount_percent_bps** | Option<**i32**> | The percentage asked for, in basis points. Additive. | [optional]
**discount_rate** | Option<**f64**> | The stored value — a fraction for a percentage. Same column as [`Order::discount_value`]. | [optional]
**discount_type** | Option<**String**> |  | [optional]
**discount_value** | **i64** | LEGACY SPELLING — an integer, 0-100 for a percentage. See `discounts::wire`: every shipped till was generated against `integer`, and a double here fails to deserialise the whole ORDER, not just this field. Read [`Order::discount_rate`] for the stored number. | 
**display_number** | Option<**String**> | What receipts and lists show: `<device_code>-<order_number>` (`36B-12`) for a device-numbered sale, else `order_number` as text. | [optional]
**id** | **uuid::Uuid** |  | 
**idempotency_key** | Option<**uuid::Uuid**> | The client-minted key the sale was created with (a till's sale, or the ticket id of a settled bill). An offline POS identifies its own row by it when a list read brings the sale back (OFFLINE_B_DESIGN §7). Additive. | [optional]
**loyalty_customer_id** | Option<**uuid::Uuid**> | The loyalty member this sale redeemed for (or was scanned for). | [optional]
**loyalty_member_name** | Option<**String**> | That member's name, for the order detail. `None` once forgotten. | [optional]
**notes** | Option<**String**> |  | [optional]
**open_ticket_id** | Option<**uuid::Uuid**> | The open ticket this sale settled, if any. Additive. | [optional]
**order_number** | **i32** |  | 
**order_ref** | Option<**String**> | Human-readable, org-unique reference (e.g. \"DT-260614-0042\"). Additive alongside the per-shift order_number. Optional only during the rollout window before the historical backfill runs; never null afterwards. | [optional]
**order_type** | **String** | What kind of sale: \"dine_in\" (settled from a waiter's ticket — the only kind that carries a service charge), \"takeaway\" (rung straight through the till) or \"delivery\" (a finalized delivery order). Till sales before 2026-09 say \"dine_in\" because \"takeaway\" could not be expressed. | 
**payment_legs** | [**Vec<models::PaymentLeg>**](PaymentLeg.md) | What was ACTUALLY tendered, one entry per `order_payments` row — the same rows every money report buckets by. A single-tender order has one leg; a split order has one per leg (e.g. card 285.00 + cash 255.00). Every response carries them, the one to order creation included. | 
**payment_method** | **String** | The order's NOMINAL payment label. For a split order this is the literal `'mixed'` — a label that exists in no money report, because reports bucket by what was actually tendered. Use [`Order::payment_legs`] for the real methods; treat this as a display badge only. | 
**price_expected_total** | Option<**i64**> | What the catalogue says this sale should have come to, when it differs. Beside `subtotal` it is the size of the drift, which is the question anyone looking at a flagged sale asks next. | [optional]
**price_flagged** | Option<**bool**> | This sale was rung against a catalogue that has since moved: a line was charged at a price the menu no longer says, or the item was disabled at this branch. Both mean a till that was OFFLINE when something changed — a live sale is priced by the server and cannot deviate.  Recorded, never rejected: the money already changed hands. It is here so the POS and the dashboard can SHOW it, which is the whole point of flagging something. | [optional]
**serve_basis** | Option<[**Vec<models::ServeBasisLine>**](ServeBasisLine.md)> | A sale taken on a branch that asks \"Who's serving?\" at the handover: the lines it is credited over, each with the handover that names it (`orders::serve_pick`). A till lists these to ask who served them. Absent on every other sale. Additive. | [optional]
**serve_shares** | Option<[**Vec<models::ServeShare>**](ServeShare.md)> | A sale split across the people who served it: each person's part of every figure, which add up to the order's own (`orders::serve_split`). `sold_by` is then the person with the largest share. Absent on every sale that is not split. Additive. | [optional]
**service_charge_amount** | Option<**i64**> | The service charge on this bill; `0` where the branch charges none. Its own field, and its own receipt line: a charge the customer did not choose is stated separately from the tax rather than folded into it. | [optional]
**service_charge_rate_applied** | Option<**f64**> | The service charge rate the bill was priced under (a fraction); `0` on a takeaway, a delivery, or a bill whose charge was waived. Additive. | [optional]
**service_charge_taxable_applied** | Option<**bool**> | Whether the service charge sat inside the tax base. Additive. | [optional]
**service_charge_waived_amount** | Option<**i64**> | What the removed service charge came to, in minor units; `0` when nothing was waived. Not part of the total. Additive. | [optional]
**service_charge_waived_at** | Option<**String**> | When the service charge was removed. Additive. | [optional]
**service_charge_waived_by** | Option<**uuid::Uuid**> | Who removed the service charge from this table's bill (a holder of `orders:waive_service`), or `null`. Additive. | [optional]
**service_charge_waived_by_name** | Option<**String**> |  | [optional]
**service_mode** | Option<**String**> | How the customer takes the order: `takeaway` (Pickup) | `dine_in`. The cart's Pickup / Dine in toggle, stored on every order of every plan; a sale made on a till that never sent it is `takeaway`. Sales reports split by it (`GET /reports/sales` → `by_service_mode`). | [optional]
**shift_id** | **uuid::Uuid** | DEPRECATED: same value as `till_id` (required by POS v0.5.1/v0.6.0). | 
**sold_by** | Option<**uuid::Uuid**> | Who was picked as serving at checkout, on a branch that asks (`branches.serve_pick`: at Charge). Attribution only: `teller_id` stays the signed-in person (the drawer, the money permissions). `null` when nobody was picked. Additive. | [optional]
**sold_by_name** | Option<**String**> | That person's name. Additive. | [optional]
**started_by** | Option<**uuid::Uuid**> | Who started this sale's cart when it is not the person who rang it: a held order resumed after a teller switch on the till. `null` otherwise. Additive. | [optional]
**started_by_name** | Option<**String**> |  | [optional]
**status** | **String** |  | 
**subtotal** | **i64** |  | 
**tax_amount** | **i64** |  | 
**tax_inclusive** | Option<**bool**> | Whether this bill's prices included tax, as it was priced. A receipt says \"Prices include VAT\" when true. `null` on a read that does not resolve it. Additive. | [optional]
**tax_rate_applied** | Option<**f64**> | The tax rate the bill was priced under (a fraction). `null` for orders from before rates were recorded. Additive. | [optional]
**teller_id** | **uuid::Uuid** |  | 
**teller_name** | **String** |  | 
**till_id** | **uuid::Uuid** |  | 
**timezone** | Option<**String**> | The branch's effective IANA timezone (see `crate::tz`) — the zone every timestamp on this payload is shown and printed in. Additive: older clients ignore it; `null` only where a write path does not resolve it. | [optional]
**tip_amount** | Option<**i64**> |  | [optional]
**tip_payment_method** | Option<**String**> |  | [optional]
**total_amount** | **i64** |  | 
**verification** | Option<**String**> | `server` | `lan` | `unverified` — the till's verification as the ringing device knew it; `null` when not recorded. | [optional]
**void_note** | Option<**String**> |  | [optional]
**void_reason** | Option<**String**> |  | [optional]
**voided_amount** | Option<**i64**> | What the items voided of it came to; its own figures and lines stay as sold. Sent only when some were. Additive. | [optional]
**voided_at** | Option<**String**> |  | [optional]
**voided_by** | Option<**uuid::Uuid**> |  | [optional]
**waiter_id** | Option<**uuid::Uuid**> | The WAITER who opened this order's ticket (`open_tickets.opened_by`), stamped server-side at settle time. `null` for direct teller sales and delivery orders (they never pass through a waiter's ticket). | [optional]
**waiter_name** | Option<**String**> |  | [optional]
**bill_payments** | Option<[**Vec<models::BillPayment>**](BillPayment.md)> | Each payment of the bill, where the till names them (a branch with a hub). On the single-order detail only; absent when there is none. | [optional]
**deals** | Option<[**Vec<models::OrderDeal>**](OrderDeal.md)> | The deals applied to this sale (combos module). Additive. | [optional]
**delivery** | Option<[**models::OrderDeliveryInfo**](OrderDeliveryInfo.md)> | Delivery context (customer phone, address, channel, zone), populated only on the single-order detail endpoint and only when the order originated from a delivery order. `null`/absent for dine-in orders. | [optional]
**items** | [**Vec<models::OrderItemFull>**](OrderItemFull.md) |  | 
**loyalty_redemption_refused** | Option<**String**> | Set only on the response to a REPLAYED sale whose rewards the points could not pay for: the covered lines stayed covered, no points moved, the order is flagged. The till shows this sentence to the teller. | [optional]
**warnings** | Option<**Vec<String>**> | Non-fatal warnings raised while placing the order — currently used to flag ingredients that were oversold (stock driven below zero). Empty for reads/refunds. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


