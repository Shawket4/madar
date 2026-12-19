# UserPublic

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**email** | Option<**String**> |  | [optional]
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**name** | **String** |  | 
**org_id** | Option<**uuid::Uuid**> |  | [optional]
**phone** | Option<**String**> |  | [optional]
**role** | [**models::UserRole**](UserRole.md) |  | 
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | This person's own rule for what a till shows after they close it (`show` | `hide`); `null` follows the branch. Filled by the users endpoints the dashboards read (`GET /users`, `GET /users/{id}`, `PATCH /users/{id}`); every other response that carries a `UserPublic` (sign-in, sign-up, create) leaves it `null`. Additive. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


