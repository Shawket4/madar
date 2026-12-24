# UpdateOrgRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**brand_card_image** | Option<**String**> | `null` clears the card photo; absent leaves it unchanged. Clear only, like `logo_url`: a new photo is `PUT /orgs/{id}/card-image`. | [optional]
**charge_channel_prices** | Option<**bool**> | DEPRECATED: accepted and ignored (see [`Org`]). | [optional]
**currency_code** | Option<**String**> |  | [optional]
**custom_branding** | Option<**bool**> | May this organisation wear its own mark and colours on the customer's card and signup page? A paid tier, and this endpoint is already super-admin only — which is the whole reason it lives here rather than with the other branding controls an org manager can reach. | [optional]
**is_active** | Option<**bool**> |  | [optional]
**kitchen_chit_print** | Option<[**models::KitchenChitPrint**](KitchenChitPrint.md)> | When kitchen chits print (see [`Org`]); absent keeps it. Same path and permission as `serve_pick`. | [optional]
**logo_url** | Option<**String**> | `null` clears the logo; absent leaves it unchanged. To set a new logo, use `PUT /orgs/{id}/logo` (multipart) instead — JSON updates only accept the clear-to-null case here. | [optional]
**max_factories** | Option<**i32**> | Factories this org may have. `null` = unlimited; absent = unchanged. Super admin only, like `max_warehouses`. | [optional]
**max_warehouses** | Option<**i32**> | Warehouses this org may have. `null` = unlimited; absent = unchanged. | [optional]
**modules** | Option<**Vec<String>**> | `pos`, `dawam`: at least one (PS-2, SA-5). Super admin only, like the rest of this endpoint. | [optional]
**name** | Option<**String**> |  | [optional]
**plan** | Option<**String**> | `free` | `paid`. Super admin only. Paid -> Free keeps every branch and all data, switches the paid features off (the capability ceiling), and leaves ONE till per branch active (the most recently used); Free -> Paid switches every till back on. A repeat of the current plan changes nothing. | [optional]
**receipt_footer** | Option<**String**> | `null` clears the footer; absent leaves it unchanged. | [optional]
**require_table_for_orders** | Option<**bool**> |  | [optional]
**serve_pick** | Option<[**models::ServePick**](ServePick.md)> | When a till asks \"Who's serving?\" (see [`Org`]). The shop's own owner may set it (`org.settings.edit`). | [optional]
**service_charge_rate** | Option<**f64**> |  | [optional]
**service_charge_taxable** | Option<**bool**> |  | [optional]
**slug** | Option<**String**> |  | [optional]
**social_links** | Option<**serde_json::Value**> | Where else to find the shop. Validated against a closed list of platforms and `https` only — these are printed onto a customer's wallet pass, and a card that renders whatever was typed can be made to say anything. See `orgs::social`. | [optional]
**tax_inclusive** | Option<**bool**> |  | [optional]
**tax_rate** | Option<**f64**> |  | [optional]
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | What a till shows after a close (see [`Org`]); absent keeps it. Same path and permission as `serve_pick`. | [optional]
**timezone** | Option<**String**> | IANA timezone name (e.g. `Africa/Cairo`). Validated against the PostgreSQL timezone database. Branches inherit this when their own timezone is unset. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


