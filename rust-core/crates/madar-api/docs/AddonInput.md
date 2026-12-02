# AddonInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**addon_item_id** | **uuid::Uuid** |  | 
**amount** | Option<**f64**> | THE DOSE, for the option of a dose group (`madar_catalog::dose`): the amount that was dialled, in real units and to at most one decimal (`17.5`), zero included. Only an app that shows the dial sends it. A line that names a dose option WITHOUT it (an older till or the online menu, where the dose looks like an ordinary add-on and is merely ticked) says nothing about the dose, and is made at the size's own amount: a tick must never be read as \"one gram\". Ignored for every other option. | [optional]
**quantity** | Option<**i32**> |  | [optional]
**unit_price** | Option<**i32**> | Charged unit price (piastres) the POS applied for this addon. When present it is RECORDED as the addon's unit_price; absent → the server's expected (catalog) price is used. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


