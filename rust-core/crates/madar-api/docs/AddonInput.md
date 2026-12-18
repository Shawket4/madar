# AddonInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**addon_item_id** | **uuid::Uuid** |  | 
**amount** | Option<**f64**> | THE DOSE, for the option of a dose group (`madar_catalog::dose`): the amount that was dialled, in real units and to at most one decimal (`17.5`), zero included. Only an app that shows the dial sends it. A line that names a dose option WITHOUT it (an older till or the online menu, where the dose looks like an ordinary add-on and is merely ticked) says nothing about the dose, and is made at the size's own amount: a tick must never be read as \"one gram\". Ignored for every other option. | [optional]
**amount_asked** | Option<**bool**> | The dose's `amount` was ASKED FOR: an app that knows named stops and optional doses (tills and the storefront from this release) sends `true` with every dose someone dialled. On an OPTIONAL dose, an `amount` of 0 WITHOUT it is a dial left at its start by an older app (every till before named stops sends every dose, untouched ones at their start; so does a cached storefront tab, and a sale queued by one and replayed later): nothing was said, and no line is sold. With it, 0 is an asked-for \"none\" (\"Sugar: Sada\"). Ignored for every other dose and every other amount. | [optional]
**quantity** | Option<**i32**> |  | [optional]
**unit_price** | Option<**i32**> | Charged unit price (piastres) the POS applied for this addon. When present it is RECORDED as the addon's unit_price; absent → the server's expected (catalog) price is used. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


