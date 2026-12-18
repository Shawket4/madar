# Problem

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**blocking** | **bool** | Blocking problems refuse a save; the others are warnings. | 
**code** | **String** | A stable code the clients word (`choices.problem.<code>` in both dashboards' strings). See the list in the M3 brief. | 
**field** | **String** | Where, as a path into the document: `name`, `options[2].name`, `amount.step`, `used_on[0].sizes[1].max`, `prices[3].price`. | 
**step** | [**models::Step**](Step.md) |  | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


