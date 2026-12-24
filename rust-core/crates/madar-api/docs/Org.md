# Org

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**brand_accent** | Option<**String**> |  | [optional]
**brand_background** | Option<**String**> | The card palette derived from `logo_url` when it was uploaded (`orgs::branding`). Read-only over the API: there is nothing to set, and nothing a client may set — the point of deriving is that a shop cannot choose two colours nobody can read. | [optional]
**brand_card_image** | Option<**String**> | A wide photograph for the loyalty card. Own-org editable, like the logo. | [optional]
**brand_foreground** | Option<**String**> |  | [optional]
**brand_logo_is_mark** | Option<**bool**> | True when the logo is a shape on transparency, so a card may repaint it for contrast (`branding::is_mark`). NULL until it has been looked at. | [optional]
**charge_channel_prices** | Option<**bool**> | DEPRECATED: always `true` (owner, 2026-12-22). Prices set per channel are charged online: branch_channel > branch > channel > catalogue. It was a switch; tills never read it. | [optional]
**currency_code** | **String** |  | 
**custom_branding** | **bool** | The branding tier. Super admin only — see `UpdateOrgRequest`. | 
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**kitchen_chit_print** | Option<[**models::KitchenChitPrint**](KitchenChitPrint.md)> | When the till prints kitchen chits: the business rule, which every branch without its own follows. The owner sets it. Additive. | [optional]
**logo_url** | Option<**String**> |  | [optional]
**max_factories** | Option<**i32**> | How many factories this org may have (Release D, a location of kind `factory`); `null` = unlimited. Default 1. Set by a super admin, like `max_warehouses`. Additive. | [optional]
**max_warehouses** | Option<**i32**> | How many warehouses this org may have; `null` = unlimited. Set by a super admin (WAREHOUSE_DESIGN.md). | [optional]
**modules** | **Vec<String>** | Switched-on modules: `pos`, `dawam`, `factory` (PS-2). Switching one off hides it and keeps every record. | 
**name** | **String** |  | 
**plan** | **String** | `free` | `paid`. What the organization may use (madar-plan): Free is POS only, one branch, one till; Paid is the whole product. Super admin changes it (`PATCH /orgs/{id}`). | 
**receipt_footer** | Option<**String**> |  | [optional]
**require_table_for_orders** | **bool** | Every dine-in sale must belong to a table. No effect where a branch has no floor authored — a shop cannot be made to seat somebody in a room with no seats. | 
**serve_pick** | Option<[**models::ServePick**](ServePick.md)> | When a till asks \"Who's serving?\": the organisation's rule, which every branch without its own (`Branch::serve_pick`) follows. The owner sets it. Additive. | [optional]
**service_charge_rate** | **f64** | Fraction of the bill added as a service charge; `0` disables it. | 
**service_charge_taxable** | **bool** | Whether the service charge is itself taxed. | 
**signup_source** | **String** | `admin` (the super admin made the org) | `self` (the shop signed up). | 
**slug** | Option<**String**> | `None` when the shop has no address of its own. Never an empty string — the column holds NULL for that and a CHECK keeps it so. | [optional]
**social_links** | **serde_json::Value** | Where else to find the shop, keyed by platform. See `orgs::social`. | 
**tax_inclusive** | **bool** | `true` = menu prices already contain the tax, and the receipt breaks it out backwards rather than adding it on at the till. | 
**tax_rate** | **f64** | Tax rate as a decimal (e.g. `0.14` for 14% VAT). Stored as `BigDecimal` internally; transmitted as a JSON number. | 
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | What a till shows when a teller closes it: the business rule, which every branch without its own follows (and every person without theirs follows the branch). The owner sets it. Additive. | [optional]
**timezone** | **String** | IANA timezone name. The org-level default that branches inherit when their own timezone is unset. Defaults to `Africa/Cairo`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


