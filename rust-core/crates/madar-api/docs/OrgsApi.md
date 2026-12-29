# \OrgsApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**complete_onboarding**](OrgsApi.md#complete_onboarding) | **POST** /orgs/{id}/onboarding/complete | 
[**create_dawam_login**](OrgsApi.md#create_dawam_login) | **POST** /orgs/{id}/dawam-logins | 
[**create_org**](OrgsApi.md#create_org) | **POST** /orgs | 
[**delete_dawam_login**](OrgsApi.md#delete_dawam_login) | **DELETE** /orgs/{id}/dawam-logins/{login_id} | 
[**delete_org**](OrgsApi.md#delete_org) | **DELETE** /orgs/{id} | 
[**end_org_addon**](OrgsApi.md#end_org_addon) | **DELETE** /orgs/{id}/addons/{feature} | End an add-on (super admin). The row is kept, ended; a member's points, passes and history stay, the features just switch off.
[**get_links_page**](OrgsApi.md#get_links_page) | **GET** /orgs/{id}/links-page | The links page, as the editor sees it.
[**get_menu_display**](OrgsApi.md#get_menu_display) | **GET** /orgs/{id}/links-page/menu-display | The menu-without-prices settings.
[**get_onboarding**](OrgsApi.md#get_onboarding) | **GET** /orgs/{id}/onboarding | 
[**get_org**](OrgsApi.md#get_org) | **GET** /orgs/{id} | 
[**get_org_modules**](OrgsApi.md#get_org_modules) | **GET** /orgs/{id}/modules | The org's modules, for anyone who works there: the dashboard routes by the server's answer (PS-3), and a branch manager cannot read the org itself (`orgs:read` is the owner's). Switching them is `PATCH /orgs/{id}`, a super admin's alone (SA-1).
[**get_org_plan**](OrgsApi.md#get_org_plan) | **GET** /orgs/{id}/plan | The org's plan, what it allows, and each branch's tills.
[**get_readiness**](OrgsApi.md#get_readiness) | **GET** /orgs/{id}/readiness | 
[**list_dawam_logins**](OrgsApi.md#list_dawam_logins) | **GET** /orgs/{id}/dawam-logins | 
[**list_orgs**](OrgsApi.md#list_orgs) | **GET** /orgs | 
[**list_templates**](OrgsApi.md#list_templates) | **GET** /orgs/templates | 
[**offline_auth_bundle**](OrgsApi.md#offline_auth_bundle) | **GET** /orgs/{id}/offline-auth-bundle | 
[**provision_org**](OrgsApi.md#provision_org) | **POST** /orgs/provision | 
[**public_menu_display**](OrgsApi.md#public_menu_display) | **GET** /public/menu-display | The shop's menu without prices.
[**public_org_brand**](OrgsApi.md#public_org_brand) | **GET** /public/orgs/brand | The shop behind a guest page.
[**public_org_favicon**](OrgsApi.md#public_org_favicon) | **GET** /public/orgs/favicon | The shop's own logo, as a favicon.
[**public_org_links**](OrgsApi.md#public_org_links) | **GET** /public/orgs/links | The shop's links page, in one request.
[**public_tenant_shell**](OrgsApi.md#public_tenant_shell) | **GET** /public/tenant-shell | A shop page's HTML: the app entry with the shop's head and noscript.
[**put_active_till**](OrgsApi.md#put_active_till) | **PUT** /orgs/{id}/plan/active-till | Choose which till a branch sells on (Free plan). The chosen till is active, every other POS till of the branch is switched off. The org's owner, or a super admin; a paid org has no inactive tills (409 `PLAN_NOT_FREE`).
[**put_links_page**](OrgsApi.md#put_links_page) | **PUT** /orgs/{id}/links-page | Save the links page.
[**put_menu_display**](OrgsApi.md#put_menu_display) | **PUT** /orgs/{id}/links-page/menu-display | Save the menu-without-prices settings. Writes ONLY its own columns: a shop's links page (and a Free shop's lack of one) is left exactly as it was.
[**put_org_addon**](OrgsApi.md#put_org_addon) | **PUT** /orgs/{id}/addons/{feature} | Switch an add-on on for an org (super admin). Loyalty on a Free org is Rewards by Madar: the loyalty programme, its card and the teller page, without the paid plan. On a paid org it changes nothing (paid has every feature) and is refused, so no row claims a sale that was not made. Repeating it keeps the first start date.
[**update_dawam_login**](OrgsApi.md#update_dawam_login) | **PATCH** /orgs/{id}/dawam-logins/{login_id} | 
[**update_org**](OrgsApi.md#update_org) | **PATCH** /orgs/{id} | Super admin only, except a body carrying nothing but `social_links` and/or `logo_url: null`: the org's own people with `org.settings.edit` may save that for their own org.
[**upload_org_card_image**](OrgsApi.md#upload_org_card_image) | **PUT** /orgs/{id}/card-image | The photograph across the loyalty card — Apple's strip, Google's hero image.
[**upload_org_logo**](OrgsApi.md#upload_org_logo) | **PUT** /orgs/{id}/logo | 



## complete_onboarding

> models::OnboardingStatus complete_onboarding(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::OnboardingStatus**](OnboardingStatus.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_dawam_login

> models::DawamLogin create_dawam_login(id, create_dawam_login)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**create_dawam_login** | [**CreateDawamLogin**](CreateDawamLogin.md) |  | [required] |

### Return type

[**models::DawamLogin**](DawamLogin.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_org

> models::Org create_org(name, slug, currency_code, logo, receipt_footer, require_table_for_orders, service_charge_rate, service_charge_taxable, tax_inclusive, tax_rate, template, timezone)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**name** | **String** |  | [required] |
**slug** | **String** |  | [required] |
**currency_code** | Option<**String**> |  |  |
**logo** | Option<**std::path::PathBuf**> | Logo image file. PNG, JPEG, or WebP. Optional — omit the field entirely to create the org without a logo. |  |
**receipt_footer** | Option<**String**> |  |  |
**require_table_for_orders** | Option<**bool**> | Must every sale name a table? Default false. |  |
**service_charge_rate** | Option<**f64**> | A fraction, like the tax rate: 0.12 is 12%. Default 0. |  |
**service_charge_taxable** | Option<**bool**> | Is the service charge itself taxed? Default true. |  |
**tax_inclusive** | Option<**bool**> | Are menu prices tax-inclusive? Default false (tax added on top). |  |
**tax_rate** | Option<**f64**> | A FRACTION: 0.14 is 14%. Same unit as `PATCH /orgs/{id}`. |  |
**template** | Option<**String**> | Role template the org starts from: `restaurant` (default) or `cafe`. |  |
**timezone** | Option<**String**> |  |  |

### Return type

[**models::Org**](Org.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: multipart/form-data
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_dawam_login

> delete_dawam_login(id, login_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**login_id** | **uuid::Uuid** |  | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## delete_org

> delete_org(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## end_org_addon

> models::PlanState end_org_addon(id, feature)
End an add-on (super admin). The row is kept, ended; a member's points, passes and history stay, the features just switch off.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**feature** | **String** | The add-on: `loyalty` | [required] |

### Return type

[**models::PlanState**](PlanState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_links_page

> models::LinksPageSettings get_links_page(id)
The links page, as the editor sees it.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::LinksPageSettings**](LinksPageSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_menu_display

> models::MenuDisplaySettings get_menu_display(id)
The menu-without-prices settings.

Every plan: no `branding` or `online` check, so a Free shop can reach it. The organisation settings capabilities, as the links page.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::MenuDisplaySettings**](MenuDisplaySettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_onboarding

> models::OnboardingStatus get_onboarding(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::OnboardingStatus**](OnboardingStatus.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_org

> models::Org get_org(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::Org**](Org.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_org_modules

> models::OrgModules get_org_modules(id)
The org's modules, for anyone who works there: the dashboard routes by the server's answer (PS-3), and a branch manager cannot read the org itself (`orgs:read` is the owner's). Switching them is `PATCH /orgs/{id}`, a super admin's alone (SA-1).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::OrgModules**](OrgModules.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_org_plan

> models::PlanState get_org_plan(id)
The org's plan, what it allows, and each branch's tills.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::PlanState**](PlanState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_readiness

> models::Readiness get_readiness(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |

### Return type

[**models::Readiness**](Readiness.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_dawam_logins

> Vec<models::DawamLogin> list_dawam_logins(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |

### Return type

[**Vec<models::DawamLogin>**](DawamLogin.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_orgs

> Vec<models::Org> list_orgs(plan, signup_source)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**plan** | Option<**String**> | Only organizations on this plan: `free` | `paid`. |  |
**signup_source** | Option<**String**> | Only organizations created this way: `admin` | `self`. |  |

### Return type

[**Vec<models::Org>**](Org.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_templates

> Vec<models::OrgTemplate> list_templates()


### Parameters

This endpoint does not need any parameter.

### Return type

[**Vec<models::OrgTemplate>**](OrgTemplate.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## offline_auth_bundle

> models::OfflineAuthBundle offline_auth_bundle(id, x_madar_device, x_madar_device_token)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The device credential (activation, or `POST /devices/me/credential`) | [required] |

### Return type

[**models::OfflineAuthBundle**](OfflineAuthBundle.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## provision_org

> models::ProvisionedOrg provision_org(provision_org_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**provision_org_request** | [**ProvisionOrgRequest**](ProvisionOrgRequest.md) |  | [required] |

### Return type

[**models::ProvisionedOrg**](ProvisionedOrg.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## public_menu_display

> models::PublicMenuDisplay public_menu_display(org_id, slug)
The shop's menu without prices.

`org_id` or `slug` names the shop. Every plan, Free included. A shop that has not switched the page on answers 404, exactly like a shop that does not exist. The answer carries no price, cost, surcharge, discount or deal field.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | Option<**uuid::Uuid**> | The shop, when the page already knows which one it is. |  |
**slug** | Option<**String**> | The first label of the hostname, when it does not — `corner` for `corner.madar-pos.cloud`. |  |

### Return type

[**models::PublicMenuDisplay**](PublicMenuDisplay.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## public_org_brand

> models::PublicBrand public_org_brand(org_id, slug)
The shop behind a guest page.

Public and unauthenticated by necessity: it is the first request a customer's browser makes, before there is any notion of a session. Nothing here is private — a name, a logo and three colours are on the shopfront.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | Option<**uuid::Uuid**> | The shop, when the page already knows which one it is. |  |
**slug** | Option<**String**> | The first label of the hostname, when it does not — `corner` for `corner.madar-pos.cloud`. |  |

### Return type

[**models::PublicBrand**](PublicBrand.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## public_org_favicon

> public_org_favicon(org_id, slug, size)
The shop's own logo, as a favicon.

Square, opaque, and on the shop's own ground — the same treatment the wallet badge gets, and for the same reason: a browser tab and an iOS home screen both draw this against a background they choose, so a mark on transparency is a coin flip and a wide wordmark cropped to a square loses the shop's name. [`crate::orgs::branding::on_ground`] fits the artwork whole and centres it, which is why a wordmark reads as a band rather than as two letters.  The inset is wider than the wallet's. Nothing masks a favicon to a circle, so there is no reason to leave the corners empty.  A shop with no logo gets a 404, and the page falls back to whatever icon it shipped with — Madar's. That is the honest answer: this endpoint serves a shop's logo, and there isn't one.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | Option<**uuid::Uuid**> |  |  |
**slug** | Option<**String**> |  |  |
**size** | Option<**u32**> | Rounded up to 32, 180 or 512. Defaults to 180 — big enough for a home screen, and a browser downsamples for the tab perfectly well. |  |

### Return type

 (empty response body)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: image/png, application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## public_org_links

> models::PublicLinksPage public_org_links(org_id, slug)
The shop's links page, in one request.

Public for the same reason `/public/orgs/brand` is — it is the first thing a customer's browser asks — and it answers \"no shop\" identically for a shop that does not exist and one that is switched off, for the same reason.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**org_id** | Option<**uuid::Uuid**> | The shop, when the page already knows which one it is. |  |
**slug** | Option<**String**> | The first label of the hostname, when it does not — `corner` for `corner.madar-pos.cloud`. |  |

### Return type

[**models::PublicLinksPage**](PublicLinksPage.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## public_tenant_shell

> public_tenant_shell(host, path)
A shop page's HTML: the app entry with the shop's head and noscript.

Called by nginx for page requests on a shop's own host. Public by nature: it returns what the shop's public pages and the public JSON endpoints already show.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**host** | Option<**String**> | The shop's host, e.g. `corner.madar-pos.cloud`. nginx sends it as the `X-Shell-Host` header; the query parameter is for tests and probes. |  |
**path** | Option<**String**> | The page's path and query, e.g. `/order/menu?branch=…`. nginx sends it as the `X-Shell-Path` header. |  |

### Return type

 (empty response body)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: text/html

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_active_till

> models::PlanState put_active_till(id, active_till_request)
Choose which till a branch sells on (Free plan). The chosen till is active, every other POS till of the branch is switched off. The org's owner, or a super admin; a paid org has no inactive tills (409 `PLAN_NOT_FREE`).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**active_till_request** | [**ActiveTillRequest**](ActiveTillRequest.md) |  | [required] |

### Return type

[**models::PlanState**](PlanState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_links_page

> models::LinksPageSettings put_links_page(id, links_page_input)
Save the links page.

The organisation settings capability, as every other settings screen — and the same one that lets a manager change the shop's logo. The social links ride along because the page shows them; they are written to the organisation's own column, under the same rules as `PATCH /orgs/{id}`.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**links_page_input** | [**LinksPageInput**](LinksPageInput.md) |  | [required] |

### Return type

[**models::LinksPageSettings**](LinksPageSettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_menu_display

> models::MenuDisplaySettings put_menu_display(id, menu_display_input)
Save the menu-without-prices settings. Writes ONLY its own columns: a shop's links page (and a Free shop's lack of one) is left exactly as it was.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**menu_display_input** | [**MenuDisplayInput**](MenuDisplayInput.md) |  | [required] |

### Return type

[**models::MenuDisplaySettings**](MenuDisplaySettings.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_org_addon

> models::PlanState put_org_addon(id, feature, addon_request)
Switch an add-on on for an org (super admin). Loyalty on a Free org is Rewards by Madar: the loyalty programme, its card and the teller page, without the paid plan. On a paid org it changes nothing (paid has every feature) and is refused, so no row claims a sale that was not made. Repeating it keeps the first start date.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**feature** | **String** | The add-on: `loyalty` | [required] |
**addon_request** | [**AddonRequest**](AddonRequest.md) |  | [required] |

### Return type

[**models::PlanState**](PlanState.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_dawam_login

> models::DawamLogin update_dawam_login(id, login_id, update_dawam_login)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** |  | [required] |
**login_id** | **uuid::Uuid** |  | [required] |
**update_dawam_login** | [**UpdateDawamLogin**](UpdateDawamLogin.md) |  | [required] |

### Return type

[**models::DawamLogin**](DawamLogin.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_org

> models::Org update_org(id, update_org_request)
Super admin only, except a body carrying nothing but `social_links` and/or `logo_url: null`: the org's own people with `org.settings.edit` may save that for their own org.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**update_org_request** | [**UpdateOrgRequest**](UpdateOrgRequest.md) |  | [required] |

### Return type

[**models::Org**](Org.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upload_org_card_image

> models::Org upload_org_card_image(id, image)
The photograph across the loyalty card — Apple's strip, Google's hero image.

Own-org, like the logo: it is the shop's own picture of its own coffee, and waiting on a super admin to change it helps nobody. It is stored whatever the branding tier says; whether it REACHES a card is decided later, by the same gate as the logo and the palette.  No palette is derived from it. A photograph has no dominant colour worth painting a card with — that is what the logo is for — and a card whose scheme changed because someone swapped the picture would be a surprise nobody asked for.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**image** | **std::path::PathBuf** | A wide photograph for the loyalty card. PNG, JPEG or WebP. Required. | [required] |

### Return type

[**models::Org**](Org.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: multipart/form-data
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## upload_org_logo

> models::Org upload_org_logo(id, logo)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Organization ID | [required] |
**logo** | **std::path::PathBuf** | Logo image file. PNG, JPEG, or WebP. Required. | [required] |

### Return type

[**models::Org**](Org.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: multipart/form-data
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

