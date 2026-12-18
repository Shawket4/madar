# UsedOn

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**category_id** | Option<**String**> |  | [optional]
**item_id** | **String** |  | 
**item_name** | Option<**String**> | Read only, for the editor's table: the drink's name, its Arabic name, its category and its size labels. | [optional]
**item_name_ar** | Option<**String**> |  | [optional]
**offered_option_ids** | Option<**Vec<String>**> |  | [optional]
**offers_all** | Option<**bool**> | Every live option, future ones included. False: only [`Self::offered_option_ids`]. | [optional]
**pick** | Option<[**models::PickRule**](PickRule.md)> | The drink's own pick rule; absent = the choice's. | [optional]
**size_labels** | Option<**Vec<String>**> |  | [optional]
**sizes** | Option<[**Vec<models::SizeSetting>**](SizeSetting.md)> | Amount choices: a size's own start and ceiling. | [optional]
**sort** | Option<**i32**> | Where the choice sits among the drink's choices. | [optional]
**stops** | Option<[**Vec<models::Level>**](Level.md)> | Amount choices: the drink's own levels; absent = the branch's, else the choice's. `Some([])` names none. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


