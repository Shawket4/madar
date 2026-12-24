# UpdateUserRequest

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**email** | Option<**String**> | Emptied only for someone who signs in with a PIN: admins, managers and production staff need one. | [optional]
**end_till_sessions** | Option<**bool**> | With `password`: also end the person's till sessions (PIN sign-ins and kitchen screens), so every till asks them to sign in again. The person changing the password chooses. Ignored without `password`. | [optional]
**is_active** | Option<**bool**> |  | [optional]
**name** | Option<**String**> |  | [optional]
**null_clears** | Option<**bool**> | `true`: an explicit `null` for `email` or `phone` empties it. Without it a `null` changes nothing, as older dashboards mean by it. | [optional]
**password** | Option<**String**> | Plain-text new password, at least 8 characters (`PASSWORD_TOO_SHORT`). Server-side bcrypt-hashed. A new password ends the person's dashboard sessions; when they changed their own, the session they did it from is kept. Their till (PIN) sessions are kept unless `end_till_sessions`. | [optional]
**phone** | Option<**String**> |  | [optional]
**pin** | Option<**String**> | A NEW PIN is exactly 6 digits; an existing shorter one keeps working until it is changed. | [optional]
**role** | Option<[**models::UserRole**](UserRole.md)> | Only org-admins and above can change roles. Promoting to `super_admin` requires the caller to be a super-admin. | [optional]
**till_close_report** | Option<[**models::TillCloseReport**](TillCloseReport.md)> | What a till shows after this person closes it. Absent keeps their rule; an explicit `null` returns them to the branch's rule; a value overrides it. Same permission as the rest of this request. | [optional]

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


