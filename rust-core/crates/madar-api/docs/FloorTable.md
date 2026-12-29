# FloorTable

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**created_at** | **String** |  | 
**height** | **f64** |  | 
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**joins_with** | Option<**Vec<uuid::Uuid>**> | The tables this one can be pushed together with for a big party. Until some table of the branch lists one, any two in one section are. | [optional]
**label** | **String** |  | 
**last_order_at** | Option<**String**> | Their newest round. The tills are not sent it: they have the bills. | [optional]
**next_booking** | Option<[**models::TableBookingHint**](TableBookingHint.md)> | The next active booking claiming this table (today's service, or the one in progress). The floor renders \"held\" from `held_from` by its own clock; nothing here is written to `status`. Only the list endpoint fills it — single-row writes return `null`. | [optional]
**org_id** | **uuid::Uuid** |  | 
**party_id** | Option<**uuid::Uuid**> | The party at this table; the same on every table joined for them, and wherever they move. | [optional]
**party_size** | Option<**i32**> | How many sat down (covers) on the live occupancy, when the host counted them or the bill carries a guest count. `null` when free or unknown. | [optional]
**pos_x** | **f64** |  | 
**pos_y** | **f64** |  | 
**rotation** | **f64** |  | 
**seated_at** | Option<**String**> | When the party at this table sat down — the hold's stamp, else the bill's opening. `null` unless the table is seated. Every device renders its table clock from this, so they all agree. | [optional]
**seats** | **i32** |  | 
**section_id** | Option<**uuid::Uuid**> |  | [optional]
**shape** | **String** |  | 
**staff_end_at** | Option<**String**> | The end staff set (\"Staying longer\"), when they set it and which change it was. With `seated_at` and `last_order_at`, what `madar_stay::outlook` calculates the free time from; that time itself is never stored. | [optional]
**staff_end_id** | Option<**uuid::Uuid**> |  | [optional]
**staff_end_set_at** | Option<**String**> |  | [optional]
**status** | **String** |  | 
**updated_at** | **String** |  | 
**width** | **f64** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


