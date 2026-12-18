# TillPersonLine

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**name** | Option<**String**> | Their name (`users.name`); `null` when there is no such person. | [optional]
**order_count** | **i64** | The sales this person served. A sale split across people counts once for each of them, so these may add up to more than the till's sales. | 
**person_id** | Option<**uuid::Uuid**> | The person picked at checkout, else whoever was signed in; `null` for sales with nobody on them. | [optional]
**tips** | **i64** | Their tips; of a split sale, their part of the tip. The lines add up to `total_tips`. | 
**total** | **i64** | The sales' tenders (the payment summary's figure), minor units; of a split sale, this person's own part. The lines add up to `total_payments`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


