# \MenuApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**apply_rules**](MenuApi.md#apply_rules) | **POST** /packaging-rules/apply | 
[**bulk_menu**](MenuApi.md#bulk_menu) | **POST** /menu/bulk | 
[**catalog_sync**](MenuApi.md#catalog_sync) | **GET** /catalog/sync | 
[**clear_category_image**](MenuApi.md#clear_category_image) | **DELETE** /categories/{id}/image | 
[**combo_economics**](MenuApi.md#combo_economics) | **POST** /combos/economics | 
[**create_addon_item**](MenuApi.md#create_addon_item) | **POST** /addon-items | 
[**create_addon_slot**](MenuApi.md#create_addon_slot) | **POST** /menu-items/{id}/addon-slots | 
[**create_base**](MenuApi.md#create_base) | **POST** /recipe-bases | 
[**create_category**](MenuApi.md#create_category) | **POST** /categories | 
[**create_choice**](MenuApi.md#create_choice) | **POST** /choices | 
[**create_combined_category**](MenuApi.md#create_combined_category) | **POST** /combined-categories | 
[**create_combo**](MenuApi.md#create_combo) | **POST** /combos | 
[**create_deal**](MenuApi.md#create_deal) | **POST** /deals | 
[**create_group**](MenuApi.md#create_group) | **POST** /modifier-groups | 
[**create_menu_item**](MenuApi.md#create_menu_item) | **POST** /menu-items | 
[**create_option**](MenuApi.md#create_option) | **POST** /modifier-groups/{gid}/options | 
[**create_optional_field**](MenuApi.md#create_optional_field) | **POST** /menu-items/{id}/optionals | 
[**create_rule**](MenuApi.md#create_rule) | **POST** /packaging-rules | 
[**delete_addon_item**](MenuApi.md#delete_addon_item) | **DELETE** /addon-items/{id} | 
[**delete_addon_override**](MenuApi.md#delete_addon_override) | **DELETE** /menu-items/{id}/overrides/{override_id} | 
[**delete_addon_slot**](MenuApi.md#delete_addon_slot) | **DELETE** /menu-items/{id}/addon-slots/{slot_id} | 
[**delete_base**](MenuApi.md#delete_base) | **DELETE** /recipe-bases/{id} | 
[**delete_branch_addon_override**](MenuApi.md#delete_branch_addon_override) | **DELETE** /branch-addon-overrides | 
[**delete_branch_channels**](MenuApi.md#delete_branch_channels) | **DELETE** /settings/combos/branches/{branch_id} | 
[**delete_branch_dose_stops**](MenuApi.md#delete_branch_dose_stops) | **DELETE** /branch-dose-stops/{bid}/{gid} | The branch goes back to the organisation's named stops for a dose group. Answers the branch's dose groups.
[**delete_branch_menu_override**](MenuApi.md#delete_branch_menu_override) | **DELETE** /branch-menu-overrides | 
[**delete_category**](MenuApi.md#delete_category) | **DELETE** /categories/{id} | 
[**delete_choice**](MenuApi.md#delete_choice) | **DELETE** /choices/{id} | 
[**delete_combined_category**](MenuApi.md#delete_combined_category) | **DELETE** /combined-categories/{id} | 
[**delete_deal**](MenuApi.md#delete_deal) | **DELETE** /deals/{id} | 
[**delete_deal_branch**](MenuApi.md#delete_deal_branch) | **DELETE** /deals/{id}/branches/{branch_id} | 
[**delete_group**](MenuApi.md#delete_group) | **DELETE** /modifier-groups/{gid} | 
[**delete_menu_item**](MenuApi.md#delete_menu_item) | **DELETE** /menu-items/{id} | 
[**delete_menu_item_dose_stops**](MenuApi.md#delete_menu_item_dose_stops) | **DELETE** /menu-items/{id}/doses/{gid}/stops | The drink goes back to the branch's or the organisation's named stops. Answers the item's doses.
[**delete_modifier_group_amount**](MenuApi.md#delete_modifier_group_amount) | **DELETE** /modifier-groups/{gid}/amount | Make a dose group an ordinary choice group again. Its starting amounts per size and its named stops, at every level, go with it.
[**delete_option**](MenuApi.md#delete_option) | **DELETE** /modifier-options/{oid} | 
[**delete_optional_field**](MenuApi.md#delete_optional_field) | **DELETE** /menu-items/{id}/optionals/{field_id} | 
[**delete_price_override**](MenuApi.md#delete_price_override) | **DELETE** /menu-price-overrides | 
[**delete_recipe_link**](MenuApi.md#delete_recipe_link) | **DELETE** /menu-items/{id}/recipe-link | 
[**delete_rule**](MenuApi.md#delete_rule) | **DELETE** /packaging-rules/{id} | 
[**delete_size**](MenuApi.md#delete_size) | **DELETE** /menu-items/{id}/sizes/{sid} | 
[**duplicate_item**](MenuApi.md#duplicate_item) | **POST** /menu-items/{id}/duplicate | 
[**get_base**](MenuApi.md#get_base) | **GET** /recipe-bases/{id} | 
[**get_base_usage**](MenuApi.md#get_base_usage) | **GET** /recipe-bases/{id}/usage | 
[**get_category_image_art**](MenuApi.md#get_category_image_art) | **GET** /category-images/{file} | 
[**get_choice**](MenuApi.md#get_choice) | **GET** /choices/{id} | 
[**get_combo**](MenuApi.md#get_combo) | **GET** /combos/{id} | 
[**get_group_usage**](MenuApi.md#get_group_usage) | **GET** /modifier-groups/{gid}/usage | 
[**get_item_cost**](MenuApi.md#get_item_cost) | **GET** /menu-items/{id}/cost | 
[**get_menu_item**](MenuApi.md#get_menu_item) | **GET** /menu-items/{id} | 
[**get_menu_item_doses**](MenuApi.md#get_menu_item_doses) | **GET** /menu-items/{id}/doses | The item's doses: each dose group attached to it, with its option, its rule and where the dial starts for each size.
[**get_menu_lint**](MenuApi.md#get_menu_lint) | **GET** /menu/lint | 
[**get_recipe_link**](MenuApi.md#get_recipe_link) | **GET** /menu-items/{id}/recipe-link | 
[**get_settings**](MenuApi.md#get_settings) | **GET** /settings/combos | Needs `org.settings.read` or `menu.combos.edit`.
[**get_studio**](MenuApi.md#get_studio) | **GET** /menu-items/{id}/studio | 
[**hide_combined_category**](MenuApi.md#hide_combined_category) | **PUT** /combined-categories/{id}/hidden-branches/{branch_id} | 
[**list_addon_catalog**](MenuApi.md#list_addon_catalog) | **GET** /addon-items/catalog | 
[**list_addon_items**](MenuApi.md#list_addon_items) | **GET** /addon-items | 
[**list_addon_overrides**](MenuApi.md#list_addon_overrides) | **GET** /menu-items/{id}/overrides | 
[**list_addon_slots**](MenuApi.md#list_addon_slots) | **GET** /menu-items/{id}/addon-slots | 
[**list_bases**](MenuApi.md#list_bases) | **GET** /recipe-bases | 
[**list_branch_addon_overrides**](MenuApi.md#list_branch_addon_overrides) | **GET** /branch-addon-overrides | 
[**list_branch_dose_stops**](MenuApi.md#list_branch_dose_stops) | **GET** /branch-dose-stops | Every dose group of the organisation, with the named stops a branch's dials show and where they come from.
[**list_branch_menu_overrides**](MenuApi.md#list_branch_menu_overrides) | **GET** /branch-menu-overrides | 
[**list_categories**](MenuApi.md#list_categories) | **GET** /categories | 
[**list_category_images**](MenuApi.md#list_category_images) | **GET** /category-images | 
[**list_choice_templates**](MenuApi.md#list_choice_templates) | **GET** /choice-templates | 
[**list_choices**](MenuApi.md#list_choices) | **GET** /choices | 
[**list_combined_categories**](MenuApi.md#list_combined_categories) | **GET** /combined-categories | 
[**list_combos**](MenuApi.md#list_combos) | **GET** /combos | 
[**list_deals**](MenuApi.md#list_deals) | **GET** /deals | 
[**list_dose_presets**](MenuApi.md#list_dose_presets) | **GET** /dose-presets | The built-in starting points a shop may fill a dose group from (the standard Egyptian sugar levels: Sada, Ala el-riha, Mazboot, Ziyada). One copy, madar-shared's; nothing is applied until the group is saved.
[**list_groups**](MenuApi.md#list_groups) | **GET** /modifier-groups | 
[**list_menu_catalog**](MenuApi.md#list_menu_catalog) | **GET** /costing/catalog | 
[**list_menu_items**](MenuApi.md#list_menu_items) | **GET** /menu-items | 
[**list_optional_fields**](MenuApi.md#list_optional_fields) | **GET** /menu-items/{id}/optionals | 
[**list_rules**](MenuApi.md#list_rules) | **GET** /packaging-rules | 
[**patch_base**](MenuApi.md#patch_base) | **PATCH** /recipe-bases/{id} | 
[**patch_group**](MenuApi.md#patch_group) | **PATCH** /modifier-groups/{gid} | 
[**patch_option**](MenuApi.md#patch_option) | **PATCH** /modifier-options/{oid} | 
[**patch_rule**](MenuApi.md#patch_rule) | **PATCH** /packaging-rules/{id} | 
[**preview_choice**](MenuApi.md#preview_choice) | **POST** /choices/preview | 
[**preview_menu_item**](MenuApi.md#preview_menu_item) | **POST** /menu-items/{id}/preview | 
[**put_allowed_addons**](MenuApi.md#put_allowed_addons) | **PUT** /menu-items/{id}/allowed-addons | 
[**put_base_lines**](MenuApi.md#put_base_lines) | **PUT** /recipe-bases/{id}/lines | 
[**put_branch_channels**](MenuApi.md#put_branch_channels) | **PUT** /settings/combos/branches/{branch_id} | 
[**put_branch_dose_stops**](MenuApi.md#put_branch_dose_stops) | **PUT** /branch-dose-stops/{bid}/{gid} | A branch's own named stops for a dose group: they replace the organisation's at this branch (a drink's own list still wins). Answers the branch's dose groups.
[**put_choice**](MenuApi.md#put_choice) | **PUT** /choices/{id} | 
[**put_deal_branch**](MenuApi.md#put_deal_branch) | **PUT** /deals/{id}/branches/{branch_id} | 
[**put_item_options**](MenuApi.md#put_item_options) | **PUT** /menu-items/{id}/options | 
[**put_meal**](MenuApi.md#put_meal) | **PUT** /menu-items/{id}/meal | 
[**put_menu_item_dose**](MenuApi.md#put_menu_item_dose) | **PUT** /menu-items/{id}/doses/{gid} | Where the dose starts for each size of this item, and how far each size may be dialled.
[**put_menu_item_dose_stops**](MenuApi.md#put_menu_item_dose_stops) | **PUT** /menu-items/{id}/doses/{gid}/stops | A drink's own named stops for one of its dose groups: they replace the organisation's and any branch's for this drink. Answers the item's doses.
[**put_modifier_group_amount**](MenuApi.md#put_modifier_group_amount) | **PUT** /modifier-groups/{gid}/amount | Make a choice group a dose: its option is sold in an amount the teller dials, inside this range.
[**put_modifier_groups**](MenuApi.md#put_modifier_groups) | **PUT** /menu-items/{id}/modifier-groups | 
[**put_option_recipe**](MenuApi.md#put_option_recipe) | **PUT** /modifier-options/{oid}/recipe | 
[**put_price_override**](MenuApi.md#put_price_override) | **PUT** /menu-price-overrides | 
[**put_settings**](MenuApi.md#put_settings) | **PUT** /settings/combos | 
[**put_size_base**](MenuApi.md#put_size_base) | **PUT** /menu-item-sizes/{size_id}/base | 
[**put_size_recipe**](MenuApi.md#put_size_recipe) | **PUT** /menu-item-sizes/{size_id}/recipe | 
[**put_sizes**](MenuApi.md#put_sizes) | **PUT** /menu-items/{id}/sizes | 
[**reorder_categories**](MenuApi.md#reorder_categories) | **PUT** /categories/order | 
[**reorder_combined_categories**](MenuApi.md#reorder_combined_categories) | **PUT** /combined-categories/order | 
[**set_category_image**](MenuApi.md#set_category_image) | **PUT** /categories/{id}/image | 
[**show_combined_category**](MenuApi.md#show_combined_category) | **DELETE** /combined-categories/{id}/hidden-branches/{branch_id} | 
[**update_addon_item**](MenuApi.md#update_addon_item) | **PATCH** /addon-items/{id} | 
[**update_addon_slot**](MenuApi.md#update_addon_slot) | **PATCH** /menu-items/{id}/addon-slots/{slot_id} | 
[**update_category**](MenuApi.md#update_category) | **PATCH** /categories/{id} | 
[**update_combined_category**](MenuApi.md#update_combined_category) | **PATCH** /combined-categories/{id} | 
[**update_combo**](MenuApi.md#update_combo) | **PUT** /combos/{id} | 
[**update_deal**](MenuApi.md#update_deal) | **PUT** /deals/{id} | 
[**update_menu_item**](MenuApi.md#update_menu_item) | **PATCH** /menu-items/{id} | 
[**update_optional_field**](MenuApi.md#update_optional_field) | **PATCH** /menu-items/{id}/optionals/{field_id} | 
[**upsert_addon_override**](MenuApi.md#upsert_addon_override) | **POST** /menu-items/{id}/overrides | 
[**upsert_branch_addon_override**](MenuApi.md#upsert_branch_addon_override) | **PUT** /branch-addon-overrides | 
[**upsert_branch_menu_override**](MenuApi.md#upsert_branch_menu_override) | **PUT** /branch-menu-overrides | 
[**upsert_size**](MenuApi.md#upsert_size) | **POST** /menu-items/{id}/sizes | 



## apply_rules

> models::ApplyPackagingRulesResult apply_rules(dry_run)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**dry_run** | Option<**bool**> | `true`: change nothing, and answer what saving this AND applying the rules would (an `ApplyPackagingRulesResult`, 200). |  |

### Return type

[**models::ApplyPackagingRulesResult**](ApplyPackagingRulesResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## bulk_menu

> models::BulkMenuResponse bulk_menu(bulk_menu_request, dry_run)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**bulk_menu_request** | [**BulkMenuRequest**](BulkMenuRequest.md) |  | [required] |
**dry_run** | Option<**bool**> | Check and write, then roll back: nothing is kept. |  |

### Return type

[**models::BulkMenuResponse**](BulkMenuResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## catalog_sync

> models::CatalogSyncResponse catalog_sync(branch_id, channel, since)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch whose resolved prices/availability to return | [required] |
**channel** | Option<**String**> | delivery_channel: in_mall | outside | umbrella | pickup — omit for branch-only resolution (in-store POS) |  |
**since** | Option<**i64**> | Device's cached catalog_revision; == current ⇒ changed:false, no payload |  |

### Return type

[**models::CatalogSyncResponse**](CatalogSyncResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## clear_category_image

> models::Category clear_category_image(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Category ID | [required] |

### Return type

[**models::Category**](Category.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## combo_economics

> models::ComboEconomics combo_economics(combo_economics_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**combo_economics_request** | [**ComboEconomicsRequest**](ComboEconomicsRequest.md) |  | [required] |

### Return type

[**models::ComboEconomics**](ComboEconomics.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_addon_item

> create_addon_item(create_addon_item_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_addon_item_request** | [**CreateAddonItemRequest**](CreateAddonItemRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_addon_slot

> create_addon_slot(id, create_addon_slot_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**create_addon_slot_request** | [**CreateAddonSlotRequest**](CreateAddonSlotRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_base

> models::RecipeBaseOut create_base(create_recipe_base_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_recipe_base_request** | [**CreateRecipeBaseRequest**](CreateRecipeBaseRequest.md) |  | [required] |

### Return type

[**models::RecipeBaseOut**](RecipeBaseOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_category

> models::Category create_category(create_category_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_category_request** | [**CreateCategoryRequest**](CreateCategoryRequest.md) |  | [required] |

### Return type

[**models::Category**](Category.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_choice

> models::ChoiceDoc create_choice(create_choice_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_choice_request** | [**CreateChoiceRequest**](CreateChoiceRequest.md) |  | [required] |

### Return type

[**models::ChoiceDoc**](ChoiceDoc.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_combined_category

> models::CombinedCategory create_combined_category(create_combined_category_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_combined_category_request** | [**CreateCombinedCategoryRequest**](CreateCombinedCategoryRequest.md) |  | [required] |

### Return type

[**models::CombinedCategory**](CombinedCategory.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_combo

> models::Combo create_combo(combo_write)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**combo_write** | [**ComboWrite**](ComboWrite.md) |  | [required] |

### Return type

[**models::Combo**](Combo.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_deal

> models::DealRule create_deal(deal_write)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**deal_write** | [**DealWrite**](DealWrite.md) |  | [required] |

### Return type

[**models::DealRule**](DealRule.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_group

> models::GroupOut create_group(create_group_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_group_request** | [**CreateGroupRequest**](CreateGroupRequest.md) |  | [required] |

### Return type

[**models::GroupOut**](GroupOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_menu_item

> models::MenuItemFull create_menu_item(create_menu_item_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_menu_item_request** | [**CreateMenuItemRequest**](CreateMenuItemRequest.md) |  | [required] |

### Return type

[**models::MenuItemFull**](MenuItemFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_option

> models::GroupOptionOut create_option(gid, create_option_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**gid** | **uuid::Uuid** | Modifier group ID | [required] |
**create_option_request** | [**CreateOptionRequest**](CreateOptionRequest.md) |  | [required] |

### Return type

[**models::GroupOptionOut**](GroupOptionOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_optional_field

> create_optional_field(id, create_optional_field_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**create_optional_field_request** | [**CreateOptionalFieldRequest**](CreateOptionalFieldRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_rule

> models::PackagingRuleOut create_rule(create_packaging_rule_request, dry_run)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_packaging_rule_request** | [**CreatePackagingRuleRequest**](CreatePackagingRuleRequest.md) |  | [required] |
**dry_run** | Option<**bool**> | `true`: change nothing, and answer what saving this AND applying the rules would (an `ApplyPackagingRulesResult`, 200). |  |

### Return type

[**models::PackagingRuleOut**](PackagingRuleOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_addon_item

> delete_addon_item(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Addon item ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_addon_override

> delete_addon_override(id, override_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**override_id** | **uuid::Uuid** | Override ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_addon_slot

> delete_addon_slot(id, slot_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**slot_id** | **uuid::Uuid** | Addon slot ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_base

> delete_base(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Recipe base ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_branch_addon_override

> delete_branch_addon_override(branch_id, addon_item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |
**addon_item_id** | **uuid::Uuid** |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_branch_channels

> delete_branch_channels(branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_branch_dose_stops

> Vec<models::BranchDoseStops> delete_branch_dose_stops(bid, gid)
The branch goes back to the organisation's named stops for a dose group. Answers the branch's dose groups.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**bid** | **uuid::Uuid** | Branch id | [required] |
**gid** | **uuid::Uuid** | Dose group id | [required] |

### Return type

[**Vec<models::BranchDoseStops>**](BranchDoseStops.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_branch_menu_override

> delete_branch_menu_override(branch_id, menu_item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |
**menu_item_id** | **uuid::Uuid** |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_category

> delete_category(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Category ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_choice

> delete_choice(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Choice (modifier group) id | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_combined_category

> delete_combined_category(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Combined category ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_deal

> delete_deal(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Deal rule ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_deal_branch

> delete_deal_branch(id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Deal rule ID | [required] |
**branch_id** | **uuid::Uuid** | Branch ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_group

> delete_group(gid)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**gid** | **uuid::Uuid** | Modifier group ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_menu_item

> delete_menu_item(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_menu_item_dose_stops

> Vec<models::ItemDose> delete_menu_item_dose_stops(id, gid)
The drink goes back to the branch's or the organisation's named stops. Answers the item's doses.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item id | [required] |
**gid** | **uuid::Uuid** | Dose group id | [required] |

### Return type

[**Vec<models::ItemDose>**](ItemDose.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_modifier_group_amount

> delete_modifier_group_amount(gid)
Make a dose group an ordinary choice group again. Its starting amounts per size and its named stops, at every level, go with it.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**gid** | **uuid::Uuid** | Modifier group id | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_option

> delete_option(oid)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**oid** | **uuid::Uuid** | Modifier option ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_optional_field

> delete_optional_field(id, field_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**field_id** | **uuid::Uuid** | Field ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_price_override

> delete_price_override(price_override_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**price_override_request** | [**PriceOverrideRequest**](PriceOverrideRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_recipe_link

> models::RecipeLinkInfo delete_recipe_link(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Linked copy menu item ID | [required] |

### Return type

[**models::RecipeLinkInfo**](RecipeLinkInfo.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_rule

> delete_rule(id, dry_run)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Packaging rule ID | [required] |
**dry_run** | Option<**bool**> | `true`: change nothing, and answer what saving this AND applying the rules would (an `ApplyPackagingRulesResult`, 200). |  |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_size

> delete_size(id, sid)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**sid** | **uuid::Uuid** | Size ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## duplicate_item

> models::StudioAggregate duplicate_item(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID to duplicate | [required] |

### Return type

[**models::StudioAggregate**](StudioAggregate.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_base

> models::RecipeBaseOut get_base(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Recipe base ID | [required] |

### Return type

[**models::RecipeBaseOut**](RecipeBaseOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_base_usage

> models::RecipeBaseUsage get_base_usage(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Recipe base ID | [required] |

### Return type

[**models::RecipeBaseUsage**](RecipeBaseUsage.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_category_image_art

> String get_category_image_art(file)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**file** | **String** | `<key>.svg`, a kind of the catalogue | [required] |

### Return type

**String**

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: image/svg+xml, application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_choice

> models::ChoiceDoc get_choice(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Choice (modifier group) id | [required] |

### Return type

[**models::ChoiceDoc**](ChoiceDoc.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_combo

> models::Combo get_combo(id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The combo's menu item id | [required] |
**branch_id** | Option<**uuid::Uuid**> | Price the economics for this branch; omitted = the org's catalogue. |  |

### Return type

[**models::Combo**](Combo.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_group_usage

> Vec<models::GroupUsageItem> get_group_usage(gid)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**gid** | **uuid::Uuid** | Modifier group ID | [required] |

### Return type

[**Vec<models::GroupUsageItem>**](GroupUsageItem.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_item_cost

> Vec<models::SizeCostOut> get_item_cost(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**Vec<models::SizeCostOut>**](SizeCostOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_menu_item

> models::MenuItemFull get_menu_item(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**models::MenuItemFull**](MenuItemFull.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_menu_item_doses

> Vec<models::ItemDose> get_menu_item_doses(id)
The item's doses: each dose group attached to it, with its option, its rule and where the dial starts for each size.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item id | [required] |

### Return type

[**Vec<models::ItemDose>**](ItemDose.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_menu_lint

> Vec<models::LintIssue> get_menu_lint(org_id, group_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization to lint. | [required] |
**group_id** | Option<**uuid::Uuid**> | Only findings about this modifier group (for the group editor). |  |

### Return type

[**Vec<models::LintIssue>**](LintIssue.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_recipe_link

> models::RecipeLinkInfo get_recipe_link(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**models::RecipeLinkInfo**](RecipeLinkInfo.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_settings

> models::ComboSettings get_settings()
Needs `org.settings.read` or `menu.combos.edit`.

### Parameters

This endpoint does not need any parameter.

### Return type

[**models::ComboSettings**](ComboSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_studio

> models::StudioAggregate get_studio(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**models::StudioAggregate**](StudioAggregate.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## hide_combined_category

> models::CombinedCategory hide_combined_category(id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Combined category ID (one of the organization's) | [required] |
**branch_id** | **uuid::Uuid** | The branch whose tills stop showing it | [required] |

### Return type

[**models::CombinedCategory**](CombinedCategory.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_addon_catalog

> models::PaginatedAddonItems list_addon_catalog(org_id, addon_type, search, page, per_page, branch_id, overridden, sort)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |
**addon_type** | Option<**String**> |  |  |
**search** | Option<**String**> | Case-insensitive filter on the addon name. |  |
**page** | Option<**i64**> |  |  |
**per_page** | Option<**i64**> |  |  |
**branch_id** | Option<**uuid::Uuid**> | Enables the per-branch override filter/sort (LEFT JOINs the branch's overrides). |  |
**overridden** | Option<**bool**> | With `branch_id`: true → only addons overridden at the branch; false → only un-overridden; null → all. |  |
**sort** | Option<**String**> | `\"overridden\"` → overridden addons first (needs `branch_id`); otherwise by type/name. |  |

### Return type

[**models::PaginatedAddonItems**](PaginatedAddonItems.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_addon_items

> Vec<models::AddonItem> list_addon_items(org_id, addon_type, branch_id, search, page, per_page)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |
**addon_type** | Option<**String**> |  |  |
**branch_id** | Option<**uuid::Uuid**> | When set, prices are branch-effective (override replaces default_price) and addons disabled at this branch are excluded — the per-branch addon list the POS consumes. Omitted → the plain org list (legacy behaviour). |  |
**search** | Option<**String**> | Case-insensitive filter on the addon name. |  |
**page** | Option<**i64**> | Sending `page` or `per_page` switches the response to the paginated shape (`PaginatedAddonItems`); without either it stays the plain array the POS and old clients read. |  |
**per_page** | Option<**i64**> |  |  |

### Return type

[**Vec<models::AddonItem>**](AddonItem.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_addon_overrides

> list_addon_overrides(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_addon_slots

> Vec<models::AddonSlot> list_addon_slots(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**Vec<models::AddonSlot>**](AddonSlot.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_bases

> Vec<models::RecipeBaseOut> list_bases()


### Parameters

This endpoint does not need any parameter.

### Return type

[**Vec<models::RecipeBaseOut>**](RecipeBaseOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_branch_addon_overrides

> Vec<models::BranchAddonOverride> list_branch_addon_overrides(branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::BranchAddonOverride>**](BranchAddonOverride.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_branch_dose_stops

> Vec<models::BranchDoseStops> list_branch_dose_stops(branch_id)
Every dose group of the organisation, with the named stops a branch's dials show and where they come from.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::BranchDoseStops>**](BranchDoseStops.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_branch_menu_overrides

> Vec<models::BranchMenuOverride> list_branch_menu_overrides(branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::BranchMenuOverride>**](BranchMenuOverride.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_categories

> Vec<models::Category> list_categories(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::Category>**](Category.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_category_images

> models::CategoryImageCatalog list_category_images()


### Parameters

This endpoint does not need any parameter.

### Return type

[**models::CategoryImageCatalog**](CategoryImageCatalog.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_choice_templates

> Vec<models::TemplateOffer> list_choice_templates(item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**item_id** | Option<**uuid::Uuid**> | The drink the editor was opened from (Studio), if any. |  |

### Return type

[**Vec<models::TemplateOffer>**](TemplateOffer.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_choices

> Vec<models::ChoiceSummary> list_choices(org_id, item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | Option<**uuid::Uuid**> | Required of a super admin; an org user's own org is read from the token. |  |
**item_id** | Option<**uuid::Uuid**> | Also list this drink's private choices. |  |

### Return type

[**Vec<models::ChoiceSummary>**](ChoiceSummary.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_combined_categories

> Vec<models::CombinedCategory> list_combined_categories(org_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::CombinedCategory>**](CombinedCategory.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_combos

> models::PaginatedCombos list_combos(q, category_id, is_active, page, per_page)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**q** | Option<**String**> | Name search (EN or AR). |  |
**category_id** | Option<**uuid::Uuid**> |  |  |
**is_active** | Option<**bool**> |  |  |
**page** | Option<**i64**> |  |  |
**per_page** | Option<**i64**> |  |  |

### Return type

[**models::PaginatedCombos**](PaginatedCombos.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_deals

> Vec<models::DealRule> list_deals(is_active)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**is_active** | Option<**bool**> |  |  |

### Return type

[**Vec<models::DealRule>**](DealRule.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_dose_presets

> Vec<models::DosePreset> list_dose_presets()
The built-in starting points a shop may fill a dose group from (the standard Egyptian sugar levels: Sada, Ala el-riha, Mazboot, Ziyada). One copy, madar-shared's; nothing is applied until the group is saved.

### Parameters

This endpoint does not need any parameter.

### Return type

[**Vec<models::DosePreset>**](DosePreset.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_groups

> Vec<models::GroupOut> list_groups(org_id, include_inactive)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** | Organization whose reusable modifier groups to list | [required] |
**include_inactive** | Option<**bool**> | Also list deactivated groups (default false) |  |

### Return type

[**Vec<models::GroupOut>**](GroupOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_menu_catalog

> models::PaginatedMenuItems list_menu_catalog(org_id, category_id, search, page, per_page, branch_id, overridden, sort, has_recipe)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |
**category_id** | Option<**uuid::Uuid**> |  |  |
**search** | Option<**String**> | Case-insensitive filter on the item name. |  |
**page** | Option<**i64**> | 1-based page number (default 1). |  |
**per_page** | Option<**i64**> | Page size (default 50, max 500). |  |
**branch_id** | Option<**uuid::Uuid**> | When set, enables the per-branch override filter/sort (LEFT JOINs the branch's overrides). Prices in the response stay org-level. |  |
**overridden** | Option<**bool**> | With `branch_id`: true → only items overridden at the branch; false → only un-overridden; null → all. |  |
**sort** | Option<**String**> | `\"overridden\"` → overridden items first (needs `branch_id`); otherwise A–Z. |  |
**has_recipe** | Option<**bool**> | `false` → only items with NO recipe on any size: the onboarding worklist, everything that still deducts nothing and costs zero. `true` → only items that have one. Absent → all. |  |

### Return type

[**models::PaginatedMenuItems**](PaginatedMenuItems.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_menu_items

> Vec<models::MenuItem> list_menu_items(org_id, category_id, full, branch_id, shape)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |
**category_id** | Option<**uuid::Uuid**> |  |  |
**full** | Option<**bool**> | When true, embed sizes + addon slots + optionals + recipes per item (the shape the POS/teller consumes). Always returns a plain, unpaginated array — the POS depends on this contract. |  |
**branch_id** | Option<**uuid::Uuid**> | When set, prices are branch-effective (branch override replaces base_price) and items disabled at this branch are excluded — the per-branch menu the POS consumes. Omitted → the plain org catalog (legacy behaviour). |  |
**shape** | Option<**String**> | OPT-IN, with `full=true` only: `compact` answers an OBJECT `{shape: \"compact-1\", items, group_options}` instead of the array — every attached choice group's options once in `group_options` (keyed by group id) rather than copied into each item's `pricing.groups`, and without the fields no client reads (`org_id`, `image`, `created_at`, `updated_at`). See `menu::compact`. Any other value, or none, is the default array, unchanged. |  |

### Return type

[**Vec<models::MenuItem>**](MenuItem.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_optional_fields

> Vec<models::OptionalField> list_optional_fields(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**Vec<models::OptionalField>**](OptionalField.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_rules

> Vec<models::PackagingRuleOut> list_rules()


### Parameters

This endpoint does not need any parameter.

### Return type

[**Vec<models::PackagingRuleOut>**](PackagingRuleOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## patch_base

> models::RecipeBaseSaveResult patch_base(id, patch_recipe_base_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Recipe base ID | [required] |
**patch_recipe_base_request** | [**PatchRecipeBaseRequest**](PatchRecipeBaseRequest.md) |  | [required] |

### Return type

[**models::RecipeBaseSaveResult**](RecipeBaseSaveResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## patch_group

> models::GroupOut patch_group(gid, patch_group_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**gid** | **uuid::Uuid** | Modifier group ID | [required] |
**patch_group_request** | [**PatchGroupRequest**](PatchGroupRequest.md) |  | [required] |

### Return type

[**models::GroupOut**](GroupOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## patch_option

> models::GroupOptionOut patch_option(oid, patch_option_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**oid** | **uuid::Uuid** | Modifier option ID | [required] |
**patch_option_request** | [**PatchOptionRequest**](PatchOptionRequest.md) |  | [required] |

### Return type

[**models::GroupOptionOut**](GroupOptionOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## patch_rule

> models::PackagingRuleOut patch_rule(id, patch_packaging_rule_request, dry_run)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Packaging rule ID | [required] |
**patch_packaging_rule_request** | [**PatchPackagingRuleRequest**](PatchPackagingRuleRequest.md) |  | [required] |
**dry_run** | Option<**bool**> | `true`: change nothing, and answer what saving this AND applying the rules would (an `ApplyPackagingRulesResult`, 200). |  |

### Return type

[**models::PackagingRuleOut**](PackagingRuleOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## preview_choice

> models::ChoicePreview preview_choice(choice_doc, lang)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**choice_doc** | [**ChoiceDoc**](ChoiceDoc.md) |  | [required] |
**lang** | Option<**String**> | `en` (default) or `ar`. |  |

### Return type

[**models::ChoicePreview**](ChoicePreview.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## preview_menu_item

> models::PreviewResponse preview_menu_item(id, preview_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item id | [required] |
**preview_request** | [**PreviewRequest**](PreviewRequest.md) |  | [required] |

### Return type

[**models::PreviewResponse**](PreviewResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_allowed_addons

> put_allowed_addons(id, put_allowed_addons_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**put_allowed_addons_request** | [**PutAllowedAddonsRequest**](PutAllowedAddonsRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_base_lines

> models::RecipeBaseSaveResult put_base_lines(id, put_recipe_base_lines_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Recipe base ID | [required] |
**put_recipe_base_lines_request** | [**PutRecipeBaseLinesRequest**](PutRecipeBaseLinesRequest.md) |  | [required] |

### Return type

[**models::RecipeBaseSaveResult**](RecipeBaseSaveResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_branch_channels

> put_branch_channels(branch_id, channel_override)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch ID | [required] |
**channel_override** | [**ChannelOverride**](ChannelOverride.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_branch_dose_stops

> Vec<models::BranchDoseStops> put_branch_dose_stops(bid, gid, dose_stops_input)
A branch's own named stops for a dose group: they replace the organisation's at this branch (a drink's own list still wins). Answers the branch's dose groups.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**bid** | **uuid::Uuid** | Branch id | [required] |
**gid** | **uuid::Uuid** | Dose group id | [required] |
**dose_stops_input** | [**DoseStopsInput**](DoseStopsInput.md) |  | [required] |

### Return type

[**Vec<models::BranchDoseStops>**](BranchDoseStops.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_choice

> models::ChoiceDoc put_choice(id, choice_doc)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Choice (modifier group) id | [required] |
**choice_doc** | [**ChoiceDoc**](ChoiceDoc.md) |  | [required] |

### Return type

[**models::ChoiceDoc**](ChoiceDoc.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_deal_branch

> put_deal_branch(id, branch_id, deal_branch_write)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Deal rule ID | [required] |
**branch_id** | **uuid::Uuid** | Branch ID | [required] |
**deal_branch_write** | [**DealBranchWrite**](DealBranchWrite.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_item_options

> Vec<models::ItemOptionOut> put_item_options(id, put_item_options_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**put_item_options_request** | [**PutItemOptionsRequest**](PutItemOptionsRequest.md) |  | [required] |

### Return type

[**Vec<models::ItemOptionOut>**](ItemOptionOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_meal

> put_meal(id, meal_link_write)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | A kind=item menu item | [required] |
**meal_link_write** | [**MealLinkWrite**](MealLinkWrite.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_menu_item_dose

> Vec<models::ItemDose> put_menu_item_dose(id, gid, item_dose_input)
Where the dose starts for each size of this item, and how far each size may be dialled.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item id | [required] |
**gid** | **uuid::Uuid** | Dose group id | [required] |
**item_dose_input** | [**ItemDoseInput**](ItemDoseInput.md) |  | [required] |

### Return type

[**Vec<models::ItemDose>**](ItemDose.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_menu_item_dose_stops

> Vec<models::ItemDose> put_menu_item_dose_stops(id, gid, dose_stops_input)
A drink's own named stops for one of its dose groups: they replace the organisation's and any branch's for this drink. Answers the item's doses.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item id | [required] |
**gid** | **uuid::Uuid** | Dose group id | [required] |
**dose_stops_input** | [**DoseStopsInput**](DoseStopsInput.md) |  | [required] |

### Return type

[**Vec<models::ItemDose>**](ItemDose.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_modifier_group_amount

> models::GroupAmount put_modifier_group_amount(gid, group_amount)
Make a choice group a dose: its option is sold in an amount the teller dials, inside this range.

The group becomes additive (a dose deducts its option's recipe times the amount). 409 `DOSE_GROUP_SWAPS` for a swap group.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**gid** | **uuid::Uuid** | Modifier group id | [required] |
**group_amount** | [**GroupAmount**](GroupAmount.md) |  | [required] |

### Return type

[**models::GroupAmount**](GroupAmount.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_modifier_groups

> models::StudioAggregate put_modifier_groups(id, put_modifier_groups_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**put_modifier_groups_request** | [**PutModifierGroupsRequest**](PutModifierGroupsRequest.md) |  | [required] |

### Return type

[**models::StudioAggregate**](StudioAggregate.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_option_recipe

> Vec<models::OptionRecipeLineInput> put_option_recipe(oid, option_recipe_line_input)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**oid** | **uuid::Uuid** | Modifier option ID | [required] |
**option_recipe_line_input** | [**Vec<models::OptionRecipeLineInput>**](OptionRecipeLineInput.md) |  | [required] |

### Return type

[**Vec<models::OptionRecipeLineInput>**](OptionRecipeLineInput.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_price_override

> models::PriceOverrideOut put_price_override(price_override_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**price_override_request** | [**PriceOverrideRequest**](PriceOverrideRequest.md) |  | [required] |

### Return type

[**models::PriceOverrideOut**](PriceOverrideOut.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_settings

> models::ComboSettings put_settings(combo_settings_write)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**combo_settings_write** | [**ComboSettingsWrite**](ComboSettingsWrite.md) |  | [required] |

### Return type

[**models::ComboSettings**](ComboSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_size_base

> models::SizeBaseResult put_size_base(size_id, put_size_base_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**size_id** | **uuid::Uuid** | menu_item_sizes ID | [required] |
**put_size_base_request** | [**PutSizeBaseRequest**](PutSizeBaseRequest.md) |  | [required] |

### Return type

[**models::SizeBaseResult**](SizeBaseResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_size_recipe

> models::RecipeCostResult put_size_recipe(size_id, put_recipe_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**size_id** | **uuid::Uuid** | menu_item_sizes ID | [required] |
**put_recipe_request** | [**PutRecipeRequest**](PutRecipeRequest.md) |  | [required] |

### Return type

[**models::RecipeCostResult**](RecipeCostResult.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_sizes

> models::StudioAggregate put_sizes(id, put_sizes_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**put_sizes_request** | [**PutSizesRequest**](PutSizesRequest.md) |  | [required] |

### Return type

[**models::StudioAggregate**](StudioAggregate.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reorder_categories

> Vec<models::Category> reorder_categories(reorder_categories_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**reorder_categories_request** | [**ReorderCategoriesRequest**](ReorderCategoriesRequest.md) |  | [required] |

### Return type

[**Vec<models::Category>**](Category.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reorder_combined_categories

> Vec<models::CombinedCategory> reorder_combined_categories(reorder_combined_categories_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**reorder_combined_categories_request** | [**ReorderCombinedCategoriesRequest**](ReorderCombinedCategoriesRequest.md) |  | [required] |

### Return type

[**Vec<models::CombinedCategory>**](CombinedCategory.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## set_category_image

> models::Category set_category_image(id, set_category_image_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Category ID | [required] |
**set_category_image_request** | [**SetCategoryImageRequest**](SetCategoryImageRequest.md) |  | [required] |

### Return type

[**models::Category**](Category.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## show_combined_category

> models::CombinedCategory show_combined_category(id, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Combined category ID (one of the organization's) | [required] |
**branch_id** | **uuid::Uuid** | The branch whose tills show it again | [required] |

### Return type

[**models::CombinedCategory**](CombinedCategory.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_addon_item

> update_addon_item(id, update_addon_item_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Addon item ID | [required] |
**update_addon_item_request** | [**UpdateAddonItemRequest**](UpdateAddonItemRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_addon_slot

> update_addon_slot(id, slot_id, update_addon_slot_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**slot_id** | **uuid::Uuid** | Addon slot ID | [required] |
**update_addon_slot_request** | [**UpdateAddonSlotRequest**](UpdateAddonSlotRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_category

> models::Category update_category(id, update_category_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Category ID | [required] |
**update_category_request** | [**UpdateCategoryRequest**](UpdateCategoryRequest.md) |  | [required] |

### Return type

[**models::Category**](Category.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_combined_category

> models::CombinedCategory update_combined_category(id, update_combined_category_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Combined category ID | [required] |
**update_combined_category_request** | [**UpdateCombinedCategoryRequest**](UpdateCombinedCategoryRequest.md) |  | [required] |

### Return type

[**models::CombinedCategory**](CombinedCategory.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_combo

> models::Combo update_combo(id, combo_write)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | The combo's menu item id | [required] |
**combo_write** | [**ComboWrite**](ComboWrite.md) |  | [required] |

### Return type

[**models::Combo**](Combo.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_deal

> models::DealRule update_deal(id, deal_write)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Deal rule ID | [required] |
**deal_write** | [**DealWrite**](DealWrite.md) |  | [required] |

### Return type

[**models::DealRule**](DealRule.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_menu_item

> models::MenuItem update_menu_item(id, update_menu_item_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**update_menu_item_request** | [**UpdateMenuItemRequest**](UpdateMenuItemRequest.md) |  | [required] |

### Return type

[**models::MenuItem**](MenuItem.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_optional_field

> update_optional_field(id, field_id, update_optional_field_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**field_id** | **uuid::Uuid** | Field ID | [required] |
**update_optional_field_request** | [**UpdateOptionalFieldRequest**](UpdateOptionalFieldRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upsert_addon_override

> upsert_addon_override(id, upsert_addon_override_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**upsert_addon_override_request** | [**UpsertAddonOverrideRequest**](UpsertAddonOverrideRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upsert_branch_addon_override

> upsert_branch_addon_override(branch_addon_override_input)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_addon_override_input** | [**BranchAddonOverrideInput**](BranchAddonOverrideInput.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upsert_branch_menu_override

> upsert_branch_menu_override(branch_menu_override_input)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_menu_override_input** | [**BranchMenuOverrideInput**](BranchMenuOverrideInput.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upsert_size

> models::ItemSize upsert_size(id, upsert_size_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Menu item ID | [required] |
**upsert_size_request** | [**UpsertSizeRequest**](UpsertSizeRequest.md) |  | [required] |

### Return type

[**models::ItemSize**](ItemSize.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

