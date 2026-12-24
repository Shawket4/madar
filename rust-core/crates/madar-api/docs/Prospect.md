# Prospect

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**address** | Option<**String**> |  | [optional]
**area** | [**models::ProspectArea**](ProspectArea.md) |  | 
**batch_approved_at** | Option<**String**> |  | [optional]
**batch_week** | Option<**String**> | The Saturday of the week it was picked. | [optional]
**branch_count** | Option<**i32**> | How many branches the brand has (the size filter). | [optional]
**channel** | Option<[**models::ProspectChannel**](ProspectChannel.md)> | Instagram when a handle is set, else WhatsApp when the phone is an Egyptian mobile, else null; a batch pick may name it. | [optional]
**converted_org_id** | Option<**uuid::Uuid**> |  | [optional]
**created_at** | **String** |  | 
**demo_org_id** | Option<**uuid::Uuid**> |  | [optional]
**demo_org_slug** | Option<**String**> | The demo shop's slug (joined). | [optional]
**demo_status** | [**models::ProspectDemoStatus**](ProspectDemoStatus.md) | The demo shop: `none` | `queued` | `ready` | `failed`. | 
**draft_message** | Option<**String**> |  | [optional]
**fit_reasons** | **Vec<String>** |  | 
**fit_score** | **i32** | 0–100. | 
**followups** | Option<[**Vec<models::ProspectFollowup>**](ProspectFollowup.md)> | Follow-up drafts, at most 5. | [optional]
**google_place_id** | Option<**String**> |  | [optional]
**has_menu** | **bool** | A Talabat menu is stored (`PUT /admin/prospects/{id}/menu`). | 
**id** | **uuid::Uuid** |  | 
**instagram** | Option<**String**> | The handle, without `@`. | [optional]
**instagram_source** | Option<**String**> | `google_website` | `web_search` | `manual`. | [optional]
**last_event_at** | Option<**String**> | The newest event's time. | [optional]
**lat** | Option<**f64**> |  | [optional]
**lng** | Option<**f64**> |  | [optional]
**lost_reason** | Option<**String**> |  | [optional]
**maps_url** | Option<**String**> |  | [optional]
**name** | **String** |  | 
**name_ar** | Option<**String**> |  | [optional]
**next_follow_up** | Option<**String**> |  | [optional]
**notes** | Option<**String**> |  | [optional]
**phone** | Option<**String**> | Canonical, with `+` (`+201001234567`): the house digits (`src/phone.rs`). | [optional]
**price_level** | Option<**String**> |  | [optional]
**rating** | Option<**f64**> |  | [optional]
**research** | Option<[**models::ProspectResearch**](ProspectResearch.md)> | The collector's research for a personalised pitch, as it sent it. | [optional]
**review_count** | Option<**i32**> |  | [optional]
**stage** | [**models::ProspectStage**](ProspectStage.md) |  | 
**talabat_top_items** | **Vec<String>** |  | 
**talabat_url** | Option<**String**> |  | [optional]
**updated_at** | **String** |  | 
**website** | Option<**String**> |  | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


