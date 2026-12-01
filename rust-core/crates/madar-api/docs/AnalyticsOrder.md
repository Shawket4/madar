# AnalyticsOrder

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**business_date** | **chrono::NaiveDate** | Calendar day the order belongs to, in the branch's timezone. Derived from `created_at` — the SAME derivation the receipt's `order_ref` uses, so the date here always matches the date embedded in that reference. | 
**created_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**delivery_fee** | **i32** | Delivery fee charged on this order, `0` for anything but delivery. Not part of `total_amount` or any total; here so `payments` can be reconciled. | 
**discount_amount** | **i32** |  | 
**order_id** | **uuid::Uuid** |  | 
**order_number** | **i32** | Per-shift sequence number shown on the POS. | 
**order_ref** | Option<**String**> | The human-readable reference printed on the receipt (`<BRANCHCODE>-<YYMMDD>-<NNNN>`). Null for orders predating it. | [optional]
**payment_method** | **String** | The order's NOMINAL payment label: the single method it was paid with, or the literal `\"mixed\"` when it was split across several. Use `payments` for the real methods and amounts. | 
**payments** | [**Vec<models::AnalyticsPayment>**](AnalyticsPayment.md) | What was actually paid, one entry per payment: a single-method order has one, a split order one per part. The amounts add up to what the customer was charged, which is `total_amount + delivery_fee`. | 
**service_charge** | **i32** | The service charge added to this order, `0` where the branch charges none. This was a hard-coded `0` for every order — the field was published as if it meant something while a service charge did not exist. It does now, and this is it. | 
**status** | **String** |  | 
**subtotal** | **i32** | Piastres. Sum of the line items before discount. On a branch whose prices include tax this already contains the tax. | 
**tax_amount** | **i32** |  | 
**total_amount** | **i32** | The order's own value: `subtotal - discount_amount + service_charge`, plus `tax_amount` where tax is added on top of the prices (where prices include tax it is already inside `subtotal`). This is what the customer was charged less any delivery fee. Tips are not part of it.  It used to be computed as `subtotal - discount + service_charge + tax` on every order, which counted the tax twice on a tax-inclusive branch. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


