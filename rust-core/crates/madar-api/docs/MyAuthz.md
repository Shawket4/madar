# MyAuthz

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**acts** | Option<**Vec<String>**> | The special acts this person may do (`madar-policy`: the owner's own, or Madar's), by key. Never something a role gives. `/authz/me` only; absent elsewhere, and a till never reads it. | [optional]
**ask_manager** | **Vec<String>** | Capabilities not held that show \"ask a manager\" instead of nothing. | 
**branch_id** | Option<**uuid::Uuid**> |  | [optional]
**capabilities** | **Vec<String>** | Capability keys held. | 
**epoch** | **i64** |  | 
**everywhere** | Option<**Vec<String>**> | The capabilities held at EVERY branch of the business — what an org-wide act (a department, a shift block, a public holiday, the rules) needs. `/authz/me` only; absent elsewhere. (E2E B-SETUP-3) | [optional]
**limits** | [**std::collections::HashMap<String, models::LimitsView>**](LimitsView.md) | Limits on held capabilities, by key; absent = unlimited. | 
**owner** | **bool** |  | 
**platform** | **bool** |  | 
**role_kinds** | **Vec<String>** | Role kinds held here (org_admin, branch_manager, teller, waiter, kitchen). | 
**spec_version** | **u32** |  | 
**user_id** | **uuid::Uuid** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


