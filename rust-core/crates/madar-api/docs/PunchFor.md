# PunchFor

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**direction** | Option<**String**> | What the manager meant: `in` or `out`, from what their screen showed when they tapped (APPS-U5). Queued and drained after the person's own phone changed things, a punch that would now do the opposite is refused (409 `PUNCH_DIRECTION_CHANGED`) instead. Omitted (older apps): the server decides from whether a shift is open, as before. | [optional]
**employee_id** | **uuid::Uuid** |  | 
**offline** | Option<[**models::OfflineStamp**](OfflineStamp.md)> | Set when the manager's phone queued the punch offline: it is dated at its own time, not when the phone got a signal back (audit 03 bug 6). | [optional]
**reason** | Option<**String**> | Required (CL-13): a dead phone, a forgotten one. Missing reads as blank, so the answer is \"A reason is required.\" (Mac E2E BC-4). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


