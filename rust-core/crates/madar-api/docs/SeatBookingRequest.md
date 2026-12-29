# SeatBookingRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**already_here** | Option<**bool**> | \"They're already sitting there\": the party at the named tables, seated as a walk-in or with a bill, is this booking's. Left out, a table with anyone at it is refused. | [optional]
**seated_at** | Option<**String**> | When they sat down, on the till's corrected clock. Now when left out. | [optional]
**table_ids** | Option<**Vec<uuid::Uuid>**> | Seat the party on these tables instead (a walk-in took theirs, or the host prefers another). Omit to keep the claim. | [optional]
**they_left** | Option<**bool**> | \"They've left\": whoever the system has at the tables is gone. A bill there comes off the table and stays open; plates are cleared. Then the booked party sits. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


