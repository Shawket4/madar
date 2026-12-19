# SavePlanRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**expected_version** | **i32** | The `version` the plan was loaded at. A save over a newer version is refused (`PLAN_CHANGED`), so two people editing one branch never silently overwrite each other. | 
**kitchen_chit_print** | Option<[**models::KitchenChitPrint**](KitchenChitPrint.md)> | When kitchen chits print here. Absent keeps the branch's rule; an explicit `null` returns it to the business rule; a value overrides it. Top level on purpose: a plan re-saved by an older dashboard never carries it, so it never clears the override. | [optional]
**plan** | [**models::BranchPlan**](BranchPlan.md) |  | 
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | What a till shows after a close here. Absent keeps the branch's rule; an explicit `null` returns it to the business rule. Top level for the same reason as `kitchen_chit_print`. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


