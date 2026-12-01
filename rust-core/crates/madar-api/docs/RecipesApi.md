# \RecipesApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**delete_addon_ingredient**](RecipesApi.md#delete_addon_ingredient) | **DELETE** /recipes/addons/{addon_item_id} | 
[**delete_drink_recipe**](RecipesApi.md#delete_drink_recipe) | **DELETE** /recipes/drinks/{menu_item_id}/{size} | 
[**get_recipe_book**](RecipesApi.md#get_recipe_book) | **GET** /recipes/book | 
[**list_addon_ingredients**](RecipesApi.md#list_addon_ingredients) | **GET** /recipes/addons/{addon_item_id} | 
[**list_drink_recipes**](RecipesApi.md#list_drink_recipes) | **GET** /recipes/drinks/{menu_item_id} | 
[**list_recipe_steps**](RecipesApi.md#list_recipe_steps) | **GET** /recipes/steps/{menu_item_id} | 
[**list_step_presets**](RecipesApi.md#list_step_presets) | **GET** /recipes/step-presets | 
[**put_recipe_steps**](RecipesApi.md#put_recipe_steps) | **PUT** /recipes/steps/{menu_item_id} | Replace an item's steps, in one transaction.
[**upsert_addon_ingredient**](RecipesApi.md#upsert_addon_ingredient) | **POST** /recipes/addons/{addon_item_id} | 
[**upsert_drink_recipe**](RecipesApi.md#upsert_drink_recipe) | **POST** /recipes/drinks/{menu_item_id} | 



## delete_addon_ingredient

> delete_addon_ingredient(ingredient_name, addon_item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**ingredient_name** | **String** |  | [required] |
**addon_item_id** | **uuid::Uuid** |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_drink_recipe

> delete_drink_recipe(ingredient_name, menu_item_id, size)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**ingredient_name** | **String** |  | [required] |
**menu_item_id** | **uuid::Uuid** |  | [required] |
**size** | **String** |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_recipe_book

> models::RecipeBook get_recipe_book(org_id, category_id, search, has_recipe)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | **uuid::Uuid** |  | [required] |
**category_id** | Option<**uuid::Uuid**> |  |  |
**search** | Option<**String**> | Case-insensitive filter on the item name (as `/costing/catalog`). |  |
**has_recipe** | Option<**bool**> | `true` → only items with a recipe on some size; `false` → only items with none; absent → all. |  |

### Return type

[**models::RecipeBook**](RecipeBook.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_addon_ingredients

> Vec<models::AddonIngredient> list_addon_ingredients(addon_item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**addon_item_id** | **uuid::Uuid** | Addon item ID | [required] |

### Return type

[**Vec<models::AddonIngredient>**](AddonIngredient.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_drink_recipes

> Vec<models::DrinkRecipe> list_drink_recipes(menu_item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**menu_item_id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**Vec<models::DrinkRecipe>**](DrinkRecipe.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_recipe_steps

> Vec<models::RecipeStep> list_recipe_steps(menu_item_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**menu_item_id** | **uuid::Uuid** | Menu item ID | [required] |

### Return type

[**Vec<models::RecipeStep>**](RecipeStep.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_step_presets

> Vec<models::RecipeStepPreset> list_step_presets()


### Parameters

This endpoint does not need any parameter.

### Return type

[**Vec<models::RecipeStepPreset>**](RecipeStepPreset.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_recipe_steps

> Vec<models::RecipeStep> put_recipe_steps(menu_item_id, put_recipe_steps_request)
Replace an item's steps, in one transaction.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**menu_item_id** | **uuid::Uuid** | Menu item ID | [required] |
**put_recipe_steps_request** | [**PutRecipeStepsRequest**](PutRecipeStepsRequest.md) |  | [required] |

### Return type

[**Vec<models::RecipeStep>**](RecipeStep.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upsert_addon_ingredient

> upsert_addon_ingredient(addon_item_id, upsert_addon_ingredient_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**addon_item_id** | **uuid::Uuid** | Addon item ID | [required] |
**upsert_addon_ingredient_request** | [**UpsertAddonIngredientRequest**](UpsertAddonIngredientRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upsert_drink_recipe

> upsert_drink_recipe(menu_item_id, upsert_drink_recipe_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**menu_item_id** | **uuid::Uuid** | Menu item ID | [required] |
**upsert_drink_recipe_request** | [**UpsertDrinkRecipeRequest**](UpsertDrinkRecipeRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

