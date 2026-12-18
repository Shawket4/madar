# CreateUserRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_ids** | Option<**Vec<uuid::Uuid>**> | Branches to assign the new user to immediately. Branch managers can only assign to branches they themselves are assigned to. | [optional]
**client_ref** | Option<**uuid::Uuid**> | Client-minted idempotency key (sweep T4): the same save sent again with it is answered with the first answer, never recorded twice. | [optional]
**email** | Option<**String**> | Required for admins and managers; ignored for tellers. | [optional]
**name** | **String** |  | 
**org_id** | **uuid::Uuid** |  | 
**password** | Option<**String**> | Required when `role` is anything other than `teller`. Plain text; hashed server-side with bcrypt before storage. At least 8 characters (`PASSWORD_TOO_SHORT`). | [optional]
**phone** | Option<**String**> |  | [optional]
**pin** | Option<**String**> | Required when `role = teller`. A NEW PIN is exactly 6 ASCII digits (owner decision, 2026-09-16); PINs already in use keep working at their old length. Ask `GET /users/pin-suggestion` for a free one. | [optional]
**role** | [**models::UserRole**](UserRole.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


