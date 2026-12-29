# \DevicesApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**ask**](DevicesApi.md#ask) | **POST** /devices/me/hub-ask | Ask the branch's hub whether a bill may be charged. Held until it answers or the question's 12 seconds are over. The same `request` again is the same question. Types: `madar_hub::cloud`.
[**collect**](DevicesApi.md#collect) | **POST** /devices/me/hub-mail/collect | The hub says what it dealt with, and is given what waits, oldest first. A message comes again until it is named in `taken` or `refused`.
[**create_code**](DevicesApi.md#create_code) | **POST** /devices/activation-codes | 
[**device_snapshot**](DevicesApi.md#device_snapshot) | **GET** /devices/me/authz-snapshot | 
[**get_hub**](DevicesApi.md#get_hub) | **GET** /branch-hub/{branch_id} | 
[**get_mail**](DevicesApi.md#get_mail) | **GET** /devices/me/hub-mail | Where the caller's messages are.
[**hub_list**](DevicesApi.md#hub_list) | **GET** /devices/me/hub-list | The branch's list on its own, for a device that asks while it works and with nobody signed in on it: a device taken off the branch is refused by the others within a minute, not at their next sign-in.
[**hub_session**](DevicesApi.md#hub_session) | **POST** /devices/me/hub-session | The session a device sends with while it is the hub and nobody is signed in on it. Not a person: each op keeps the name of whoever did it. Given to any device that can be the hub, since the line decides which one is.
[**list_client_versions**](DevicesApi.md#list_client_versions) | **GET** /devices/client-versions | 
[**list_codes**](DevicesApi.md#list_codes) | **GET** /devices/activation-codes | 
[**list_devices**](DevicesApi.md#list_devices) | **GET** /devices | 
[**mint_credential**](DevicesApi.md#mint_credential) | **POST** /devices/me/credential | A credential for a tablet bound the old way (`/devices/register`, which never issued one), minted by a MANAGER signed in on it (sweep 2026-12-11, AUTH-3: the offline bundle and a till's word on who signed in on it now need the device's credential, never a bare id or a teller's token).
[**post_mail**](DevicesApi.md#post_mail) | **POST** /devices/me/hub-mail | Leave rounds for the branch's hub. The same one twice is one message. Types: `madar_hub::cloud`.
[**put_hub**](DevicesApi.md#put_hub) | **PUT** /branch-hub/{branch_id} | Madar's switch. On is refused until every device of the branch is ready; off is never refused.
[**put_key**](DevicesApi.md#put_key) | **POST** /devices/me/hub-key | A device hands in its public key, once the branch is being prepared. The same key again changes nothing; a new one replaces it (the app lost its own), and the list says so from then on.
[**questions**](DevicesApi.md#questions) | **POST** /devices/me/hub-questions | The hub's answers, and the questions that wait for one. With neither, held for `hold_ms` (15 s at most). An answer in time is named in `taken` and the phone hears it; a late one in `late`, and nobody ever does; one to a question the server does not know in neither.
[**register_device**](DevicesApi.md#register_device) | **POST** /devices/register | 
[**reset_credential_seen**](DevicesApi.md#reset_credential_seen) | **POST** /devices/{id}/credential-seen/reset | The owner forgets that this till has shown its own key (T1b, R4-S2): a till rolled back to an app that sends no key, or one that lost its key, vouches for who signed in on it again (\"rule 3c\"). The till keeps its key; the next time it shows it, the mark is set again. Owner only (403 `OWNER_ONLY`): the mark guards the owner's own trust rule. Who reset it and when are kept on the device (`credential_seen_reset_by/_at`).
[**revoke_code**](DevicesApi.md#revoke_code) | **POST** /devices/activation-codes/{id}/revoke | 
[**update_device**](DevicesApi.md#update_device) | **PATCH** /devices/{id} | 
[**withdraw**](DevicesApi.md#withdraw) | **POST** /devices/me/hub-ask/withdraw | The sheet was closed: the question is over, whatever the hub says now.



## ask

> serde_json::Value ask(x_madar_device, x_madar_device_token, body)
Ask the branch's hub whether a bill may be charged. Held until it answers or the question's 12 seconds are over. The same `request` again is the same question. Types: `madar_hub::cloud`.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |
**body** | **serde_json::Value** | `HubQuestion` { v, request, until_ms, session, person, act, ops } | [required] |

### Return type

[**serde_json::Value**](serde_json::Value.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## collect

> serde_json::Value collect(x_madar_device, x_madar_device_token, body)
The hub says what it dealt with, and is given what waits, oldest first. A message comes again until it is named in `taken` or `refused`.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |
**body** | **serde_json::Value** | `CollectRequest` { v, taken, refused } | [required] |

### Return type

[**serde_json::Value**](serde_json::Value.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## create_code

> models::ActivationCode create_code(create_activation_code_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**create_activation_code_request** | [**CreateActivationCodeRequest**](CreateActivationCodeRequest.md) |  | [required] |

### Return type

[**models::ActivationCode**](ActivationCode.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## device_snapshot

> serde_json::Value device_snapshot(x_madar_device, x_madar_device_token)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |

### Return type

[**serde_json::Value**](serde_json::Value.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_hub

> models::BranchHub get_hub(branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch id | [required] |

### Return type

[**models::BranchHub**](BranchHub.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_mail

> serde_json::Value get_mail(x_madar_device, x_madar_device_token)
Where the caller's messages are.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |

### Return type

[**serde_json::Value**](serde_json::Value.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## hub_list

> models::HubList hub_list(x_madar_device, x_madar_device_token)
The branch's list on its own, for a device that asks while it works and with nobody signed in on it: a device taken off the branch is refused by the others within a minute, not at their next sign-in.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |

### Return type

[**models::HubList**](HubList.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## hub_session

> models::HubSession hub_session(x_madar_device, x_madar_device_token)
The session a device sends with while it is the hub and nobody is signed in on it. Not a person: each op keeps the name of whoever did it. Given to any device that can be the hub, since the line decides which one is.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |

### Return type

[**models::HubSession**](HubSession.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_client_versions

> Vec<models::ClientSeen> list_client_versions(legacy_only, days, branch_id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**legacy_only** | Option<**bool**> | Only clients that took a legacy path within the window (default `true`). |  |
**days** | Option<**i32**> | Look-back window in days, 1..=365 (default 14 — the G-old gate). |  |
**branch_id** | Option<**uuid::Uuid**> | Narrow to one branch. |  |

### Return type

[**Vec<models::ClientSeen>**](ClientSeen.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_codes

> Vec<models::ActivationCode> list_codes(branch_id, include_rewards)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |
**include_rewards** | Option<**bool**> | `true`: Rewards counters too (`kind` = `rewards`). Left out, they are not listed: an older app cannot read the word. |  |

### Return type

[**Vec<models::ActivationCode>**](ActivationCode.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## list_devices

> Vec<models::Device> list_devices(branch_id, include_rewards)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** |  | [required] |
**include_rewards** | Option<**bool**> | `true`: Rewards counters too (`kind` = `rewards`). Left out, they are not listed: an older app cannot read the word. |  |

### Return type

[**Vec<models::Device>**](Device.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## mint_credential

> models::DeviceCredential mint_credential(x_madar_device)
A credential for a tablet bound the old way (`/devices/register`, which never issued one), minted by a MANAGER signed in on it (sweep 2026-12-11, AUTH-3: the offline bundle and a till's word on who signed in on it now need the device's credential, never a bare id or a teller's token).

The caller must hold `branches.edit` at the device's branch and work there; the device must be live there and have no credential yet (409 `DEVICE_HAS_CREDENTIAL`: replacing one is re-activation, from the dashboard). Tellers can never mint one.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The tablet's install id | [required] |

### Return type

[**models::DeviceCredential**](DeviceCredential.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## post_mail

> serde_json::Value post_mail(x_madar_device, x_madar_device_token, body)
Leave rounds for the branch's hub. The same one twice is one message. Types: `madar_hub::cloud`.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |
**body** | **serde_json::Value** | `HubMailRequest` { v, ops } | [required] |

### Return type

[**serde_json::Value**](serde_json::Value.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_hub

> models::BranchHub put_hub(branch_id, put_branch_hub_request)
Madar's switch. On is refused until every device of the branch is ready; off is never refused.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**branch_id** | **uuid::Uuid** | Branch id | [required] |
**put_branch_hub_request** | [**PutBranchHubRequest**](PutBranchHubRequest.md) |  | [required] |

### Return type

[**models::BranchHub**](BranchHub.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## put_key

> put_key(x_madar_device, x_madar_device_token, put_hub_key_request)
A device hands in its public key, once the branch is being prepared. The same key again changes nothing; a new one replaces it (the app lost its own), and the list says so from then on.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |
**put_hub_key_request** | [**PutHubKeyRequest**](PutHubKeyRequest.md) |  | [required] |

### Return type

 (empty response body)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## questions

> serde_json::Value questions(x_madar_device, x_madar_device_token, body)
The hub's answers, and the questions that wait for one. With neither, held for `hold_ms` (15 s at most). An answer in time is named in `taken` and the phone hears it; a late one in `late`, and nobody ever does; one to a question the server does not know in neither.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |
**body** | **serde_json::Value** | `QuestionsRequest` { v, answers: [{ request, answer }], hold_ms } | [required] |

### Return type

[**serde_json::Value**](serde_json::Value.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## register_device

> models::Device register_device(register_device_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**register_device_request** | [**RegisterDeviceRequest**](RegisterDeviceRequest.md) |  | [required] |

### Return type

[**models::Device**](Device.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## reset_credential_seen

> models::Device reset_credential_seen(id)
The owner forgets that this till has shown its own key (T1b, R4-S2): a till rolled back to an app that sends no key, or one that lost its key, vouches for who signed in on it again (\"rule 3c\"). The till keeps its key; the next time it shows it, the mark is set again. Owner only (403 `OWNER_ONLY`): the mark guards the owner's own trust rule. Who reset it and when are kept on the device (`credential_seen_reset_by/_at`).

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Device id | [required] |

### Return type

[**models::Device**](Device.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## revoke_code

> models::ActivationCode revoke_code(id)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Activation code id | [required] |

### Return type

[**models::ActivationCode**](ActivationCode.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## update_device

> models::Device update_device(id, update_device_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**id** | **uuid::Uuid** | Device id | [required] |
**update_device_request** | [**UpdateDeviceRequest**](UpdateDeviceRequest.md) |  | [required] |

### Return type

[**models::Device**](Device.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## withdraw

> withdraw(x_madar_device, x_madar_device_token, body)
The sheet was closed: the question is over, whatever the hub says now.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The device id | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |
**body** | **serde_json::Value** | `WithdrawQuestion` { v, request } | [required] |

### Return type

 (empty response body)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

