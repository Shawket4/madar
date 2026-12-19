# BranchPlanView

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**categories** | [**Vec<models::PlanCategory>**](PlanCategory.md) |  | 
**devices** | [**Vec<models::PlanRegisteredDevice>**](PlanRegisteredDevice.md) |  | 
**item_overrides** | [**Vec<models::SectionCount>**](SectionCount.md) | Items routed to a section one by one, bypassing their category. | 
**kitchen_chit_print** | Option<[**models::KitchenChitPrint**](KitchenChitPrint.md)> | This branch's own rule for when kitchen chits print (`auto_after_receipt` | `on_tap`); null follows the business. | [optional]
**kitchen_chit_print_effective** | [**models::KitchenChitPrint**](KitchenChitPrint.md) | What this branch's tills use: the override, else the business rule. | 
**open_items** | [**Vec<models::SectionCount>**](SectionCount.md) | Kitchen items not yet bumped, per section. A section with any can't be removed (spec KS-9, CH-4). | 
**org_kitchen_chit_print** | [**models::KitchenChitPrint**](KitchenChitPrint.md) | The business rule, to label \"Follow the business: ...\". | 
**org_till_close_report** | [**models::TillCloseReport**](TillCloseReport.md) | The business rule, to label \"Follow the business: ...\". | 
**plan** | [**models::BranchPlan**](BranchPlan.md) |  | 
**routing_mode** | **String** | The branch's kitchen routing mode as stored now. | 
**saved** | **bool** | False until the plan is first saved. Until then it is assembled from the branch's existing stations, printers and registered devices. | 
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | This branch's own rule for what a till shows after a close (`show` | `hide`); null follows the business. | [optional]
**till_close_report_effective** | [**models::TillCloseReport**](TillCloseReport.md) | What this branch's tills use: the override, else the business rule. | 
**version** | **i32** | Bumped by every save; send it back as `expected_version`. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


