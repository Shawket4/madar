# ChoiceOption

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**id** | **String** | The option's id. The CLIENT makes the id of a new option (a v4 uuid), so prices and allow-lists in the same document can name it. It equals the old add-on id: tills send it, history keys on it. | 
**is_active** | Option<**bool**> |  | [optional]
**name** | **String** |  | 
**name_ar** | Option<**String**> |  | [optional]
**pours_ingredient_id** | Option<**String**> | What a `replace` option pours (`replaces_ingredient_id`). | [optional]
**price** | Option<**i64**> | Piastres. | [optional]
**recipe** | Option<[**Vec<models::RecipeLine>**](RecipeLine.md)> |  | [optional]
**sale_record** | Option<[**models::SaleRecord**](SaleRecord.md)> | Read only. Absent on a new option (it will be `addon`). | [optional]
**staff_default** | Option<**bool**> | The staff-drink allowance of a required list (`is_default`). | [optional]
**takes_out_ingredient_id** | Option<**String**> | \"Without cashews\": the drink's own lines of it are not deducted (`removes_ingredient_id`). | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


