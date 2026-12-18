# NewAdjustment

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**amount_piastres** | Option<**i64**> |  | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**effective_date** | Option<**String**> | The month it lands in (AD-1): any day of that month; the first month of a recurring line (AD-3). Defaults to today, or, when today's month is already approved, the first day of the next open month (M27). Given explicitly, it must be in an open month (409 PERIOD_CLOSED). | [optional]
**employee_id** | **uuid::Uuid** |  | 
**kind** | **String** | `bonus` · `deduction` | 
**percent_of_base** | Option<**f64**> | A bonus may be a % of salary. | [optional]
**reason** | **String** |  | 
**recurring** | Option<**bool**> | Every month until stopped (AD-3). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


