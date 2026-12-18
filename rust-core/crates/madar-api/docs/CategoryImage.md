# CategoryImage

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**catalog_key** | Option<**String**> | The catalogue kind (`override_catalog`, `matched`): draw its art. | [optional]
**image_hash** | Option<**String**> | `override_upload` and `item`: the content hash of the picture's file as a till's asset bundle carries it (the `tile`, or the `full` of a picture smaller than a tile). Absent for a picture that was never through the asset pipeline (a bare URL). | [optional]
**item_id** | Option<**uuid::Uuid**> | `item` only: the menu item whose picture this is. | [optional]
**matched_by** | Option<**String**> | `matched` only: `name` (the category's own name matched) or `items` (a clear majority of its items did). | [optional]
**source** | **String** | Why this picture: `override_catalog` (the shop picked a catalogue kind), `override_upload` (the shop's own picture), `matched` (picked automatically), `item` (the picture of one of its items) or `none`. A client that meets a value it does not know shows no picture. | 
**url** | Option<**String**> | Where the picture is: the catalogue art, or the signed address of the uploaded or item picture (its `tile` size, or the whole picture when it is smaller than a tile). Absent on the till's feed rows, which carry `image_hash` instead. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


