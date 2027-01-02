# VoidLinesRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The act: made once per press, sent again unchanged. | 
**legs** | Option<[**Vec<models::MoneyLeg>**](MoneyLeg.md)> | How the money goes back; together what the items are worth and the tip. | [optional]
**lines** | Option<[**Vec<models::VoidLineInput>**](VoidLineInput.md)> | Left out: everything still on the sale. | [optional]
**live_approval** | Option<[**models::ReplayApproval**](ReplayApproval.md)> |  | [optional]
**note** | Option<**String**> |  | [optional]
**reason** | **String** |  | 
**till_id** | Option<**uuid::Uuid**> | The drawer the money leaves. Left out: the sale's own while it is open, else the caller's, else the sale's own as it was counted. | [optional]
**tip_amount** | Option<**i64**> | The tip's part of `legs`, as the sheet showed it. | [optional]
**voided_at** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


