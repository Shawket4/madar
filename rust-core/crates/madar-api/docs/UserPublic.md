# UserPublic

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**email** | Option<**String**> |  | [optional]
**has_password** | Option<**bool**> | Is a password set? | [optional]
**has_pin** | Option<**bool**> | Can they sign in at a till with a PIN: is one set? | [optional]
**id** | **uuid::Uuid** |  | 
**is_active** | **bool** |  | 
**name** | **String** |  | 
**org_id** | Option<**uuid::Uuid**> |  | [optional]
**phone** | Option<**String**> |  | [optional]
**role** | [**models::UserRole**](UserRole.md) |  | 
**roles** | Option<[**Vec<models::UserRoleHeld>**](UserRoleHeld.md)> | The roles they hold now, the shop's own names. Filled as `till_close_report` is, and absent everywhere else. Additive, as the two below. | [optional]
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | This person's own rule for what a till shows after they close it (`show` | `hide`); `null` follows the branch. Filled by the users endpoints the dashboards read (`GET /users`, `GET /users/{id}`, `PATCH /users/{id}`); every other response that carries a `UserPublic` (sign-in, sign-up, create) leaves it `null`. Additive. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


