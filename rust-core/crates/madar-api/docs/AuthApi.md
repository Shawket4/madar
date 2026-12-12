# \AuthApi

All URIs are relative to *http://localhost:8080*

Method | HTTP request | Description
------------- | ------------- | -------------
[**activate**](AuthApi.md#activate) | **POST** /auth/activate-device | 
[**adopt**](AuthApi.md#adopt) | **GET** /auth/session | The browser's shared session, for an app that has none of its own.
[**auth_approver**](AuthApi.md#auth_approver) | **POST** /auth/approver | Whose PIN is this? For a manager's approval on a till.
[**device_session**](AuthApi.md#device_session) | **POST** /auth/device-session | A kitchen screen's sign-in: no person, no account (owner, 2026-10-11). The screen was activated once with a code from the dashboard's branch plan and keeps the credential activation handed it; with it, this mints the screen's session whenever the last one runs out, so the kitchen never signs in again.
[**end**](AuthApi.md#end) | **DELETE** /auth/session | Sign this browser out of every first-party app: the session behind the cookie, and behind the bearer token when one is sent, end on the server.
[**get_my_permissions**](AuthApi.md#get_my_permissions) | **GET** /auth/permissions | 
[**login**](AuthApi.md#login) | **POST** /auth/login | 
[**me**](AuthApi.md#me) | **GET** /auth/me | 
[**resolve_branch**](AuthApi.md#resolve_branch) | **POST** /auth/resolve-branch | 
[**share**](AuthApi.md#share) | **POST** /auth/session | Share the caller's session with the other first-party apps.



## activate

> models::ActivateDeviceResponse activate(activate_device_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**activate_device_request** | [**ActivateDeviceRequest**](ActivateDeviceRequest.md) |  | [required] |

### Return type

[**models::ActivateDeviceResponse**](ActivateDeviceResponse.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## adopt

> models::SessionTokenResponse adopt()
The browser's shared session, for an app that has none of its own.

401 `SESSION_NONE` when there is nothing live to share (the app shows its sign-in); a dead cookie is forgotten on the way.

### Parameters

This endpoint does not need any parameter.

### Return type

[**models::SessionTokenResponse**](SessionTokenResponse.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## auth_approver

> models::ApproverResponse auth_approver(approver_request)
Whose PIN is this? For a manager's approval on a till.

A till checks an approver's PIN against the list it caches for working offline. When that list does not know the PIN (the manager has never signed in on a till, or changed their PIN since the list was fetched) the till, if it is online, asks here instead of refusing.  Without `capability` it IDENTIFIES and nothing more (an old till): no session is made, and whether that person may approve is the till's decision, and the server's again when the act arrives (flagged as an approval the server did not check). With `capability` it is the approval (sweep 2026-12-11, AUTH-8): the server decides whether this person may approve this act at this branch and answers with a signed token bound to it (`authz::approval`), which is what a live route and a clean replay now require. Only a signed-in till of the branch may ask, and a wrong PIN counts against the same delay as a wrong PIN sign-in, so this is no easier to grind than the sign-in screen. A correct PIN also writes the person's offline verifier, so the till's own list knows them from its next refresh.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**approver_request** | [**ApproverRequest**](ApproverRequest.md) |  | [required] |

### Return type

[**models::ApproverResponse**](ApproverResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## device_session

> models::LoginResponse device_session(x_madar_device, x_madar_device_token)
A kitchen screen's sign-in: no person, no account (owner, 2026-10-11). The screen was activated once with a code from the dashboard's branch plan and keeps the credential activation handed it; with it, this mints the screen's session whenever the last one runs out, so the kitchen never signs in again.

The gate is the device credential (`X-Madar-Device` + `X-Madar-Device-Token`, as for activation), on a live `kds` device bound to a branch. The session's subject is the screen's own principal (migration `20261011100000_kitchen_screen_principal.sql`), made here the first time: role `kitchen`, assigned to the screen's branch, so it holds exactly the kitchen role's capabilities there (`kitchen.display.read`, `kitchen.bump`) and nothing else. Same response as `/auth/login`, so a client reuses its whole sign-in path.

### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**x_madar_device** | **String** | The install id the device was activated as | [required] |
**x_madar_device_token** | **String** | The credential issued at activation | [required] |

### Return type

[**models::LoginResponse**](LoginResponse.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## end

> end()
Sign this browser out of every first-party app: the session behind the cookie, and behind the bearer token when one is sent, end on the server.

### Parameters

This endpoint does not need any parameter.

### Return type

 (empty response body)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## get_my_permissions

> models::AuthPermissionsResponse get_my_permissions()


### Parameters

This endpoint does not need any parameter.

### Return type

[**models::AuthPermissionsResponse**](AuthPermissionsResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## login

> models::LoginResponse login(login_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**login_request** | [**LoginRequest**](LoginRequest.md) |  | [required] |

### Return type

[**models::LoginResponse**](LoginResponse.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## me

> models::MeResponse me()


### Parameters

This endpoint does not need any parameter.

### Return type

[**models::MeResponse**](MeResponse.md)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## resolve_branch

> models::ResolveBranchResponse resolve_branch(resolve_branch_request)


### Parameters


Name | Type | Description  | Required | Notes
------------- | ------------- | ------------- | ------------- | -------------
**resolve_branch_request** | [**ResolveBranchRequest**](ResolveBranchRequest.md) |  | [required] |

### Return type

[**models::ResolveBranchResponse**](ResolveBranchResponse.md)

### Authorization

No authorization required

### HTTP request headers

- **Content-Type**: application/json
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)


## share

> share()
Share the caller's session with the other first-party apps.

### Parameters

This endpoint does not need any parameter.

### Return type

 (empty response body)

### Authorization

[bearer_jwt](../README.md#bearer_jwt)

### HTTP request headers

- **Content-Type**: Not defined
- **Accept**: application/json

[[Back to top]](#) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to Model list]](../README.md#documentation-for-models) [[Back to README]](../README.md)

