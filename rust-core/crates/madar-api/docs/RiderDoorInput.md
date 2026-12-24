# RiderDoorInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**ago_ms** | Option<**i64**> | How long ago they tapped, by the phone's own running clock. | [optional]
**n** | **i64** | Which word about this trip it is: one more than the shop has ([`AppOrder::door_n`]), and than any said on the phone since. A request that was stuck on the way arrives after the word that corrected it, and changes nothing. | 
**out_at** | **String** | Which trip it is about: the order's [`AppOrder::out_at`], as received. A word about an earlier trip is refused for good. | 
**word** | Option<[**models::RiderDoorWord**](RiderDoorWord.md)> | `null` takes it back. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


