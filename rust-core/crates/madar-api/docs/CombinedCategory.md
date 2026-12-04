# CombinedCategory

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | Option<**uuid::Uuid**> | Null: the whole organization's, shown at every branch that does not hide it. Set: it exists at that branch only. | [optional]
**category_ids** | **Vec<uuid::Uuid>** | The member categories, in the manager's order. Deleted categories are left out; one that is switched off stays listed and is not shown. | 
**created_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 
**display_order** | **i32** | The manager's order within its scope (lower first); ties break on the name, then the id. The organization's come before a branch's own. | 
**hidden_branch_ids** | **Vec<uuid::Uuid>** | The branches whose tills do not show this (an organization's only). | 
**id** | **uuid::Uuid** |  | 
**image_catalog_key** | Option<**String**> | The manager's pick from the built-in catalogue of category pictures (`GET /category-images`); null when none is picked: the till then draws the kind its name matches, else a member category's picture. | [optional]
**name** | **String** |  | 
**name_translations** | **serde_json::Value** |  | 
**org_id** | **uuid::Uuid** |  | 
**updated_at** | **chrono::DateTime<chrono::FixedOffset>** |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


