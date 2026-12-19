# FactoryToday

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | 
**date** | **String** |  | 
**dispatch_queue** | **i64** | Transfers `draft` with this location as source. | 
**due** | [**Vec<models::ProductionOrder>**](ProductionOrder.md) | Draft + in-progress due today, overdue or undated; no inputs. | 
**expiring** | [**Vec<models::FinishedGoodRow>**](FinishedGoodRow.md) | `expiring_today` or `expired`. | 
**finished_goods** | [**Vec<models::FinishedGoodRow>**](FinishedGoodRow.md) |  | 
**in_progress** | **i64** |  | 
**made_today** | [**Vec<models::MadeTodayRow>**](MadeTodayRow.md) |  | 
**made_today_total** | **f64** |  | 
**requests_waiting** | **i64** | Transfers `requested` with this location as source. | 
**shortages** | [**Vec<models::ShortageRow>**](ShortageRow.md) | Inputs short for open orders, else for one batch of each low good. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


