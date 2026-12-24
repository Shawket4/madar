# OrderDeliveryInfo

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address_line** | Option<**String**> |  | [optional]
**channel** | **String** | \"in_mall\" or \"outside\". | 
**customer_phone** | **String** |  | 
**delivery_notes** | Option<**String**> |  | [optional]
**delivery_ref** | Option<**String**> | Human-readable delivery reference (e.g. \"D-DT-260614-0042\"). | [optional]
**door_at** | Option<**String**> | When the shop's rider gave it to the customer, as they said on their phone. Absent when they did not say; the count's time is not it. | [optional]
**floor** | Option<**String**> |  | [optional]
**handed_in_at** | Option<**String**> | When the rider's money was counted, and by whom, when it came in with a rider's count. | [optional]
**handed_in_to** | Option<**String**> |  | [optional]
**landmark** | Option<**String**> |  | [optional]
**payment_method_hint** | Option<**String**> | Payment method the customer indicated at intake (\"cash\"/\"card\"); the teller confirms the actual method at finalize. | [optional]
**place_name** | Option<**String**> |  | [optional]
**rider_name** | Option<**String**> | The shop's rider who carried it. | [optional]
**road_distance_meters** | Option<**i32**> | Road distance (meters) used to price the delivery, when known. | [optional]
**taken_by_name** | Option<**String**> | Who took the order down, when it came by phone. Additive, like the rest. | [optional]
**unit_number** | Option<**String**> |  | [optional]
**zone_name** | Option<**String**> | Name of the matched delivery zone ring, when an outside order matched one. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


