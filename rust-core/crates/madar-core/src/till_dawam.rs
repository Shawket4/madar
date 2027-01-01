//! Dawam at the till, in Madar orgs: a forgotten or dead phone clocks in or
//! out with the person's till PIN (CL-13), and a pay-out can be handed to an
//! employee as an expense advance (AV-8). The server decides both; a PIN is
//! never queued, so the punch needs a connection.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::{store, till, CoreError, MadarCore};

const K_BRANCH_PEOPLE: &str = "till_dawam.branch_people";
/// What the till still has to tell the teller about queued pay-outs.
const K_PAY_OUT_NOTICES: &str = "till_dawam.pay_out_notices";
/// The org's switched-on modules as the server last said (minor #40).
pub(crate) const K_ORG_MODULES: &str = "till_dawam.org_modules";

/// Someone at this branch, for the pay-out's "who took it" picker.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct BranchPersonView {
    /// An employee id: what the pay-out's `expense_advance_to` carries.
    /// (`user_id` reads a list cached before employees had their own id.)
    #[serde(alias = "user_id")]
    pub employee_id: String,
    pub name: String,
}

/// What a till punch did, worded by the core.
#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct TillPunchView {
    pub name: String,
    /// `in` · `out`
    pub punched: String,
    /// "Amal clocked in at 09:02" in the till's language.
    pub message: String,
}

impl MadarCore {
    /// Clock whoever owns `pin` in, or out if they are in, at this branch.
    pub async fn till_punch(&self, pin: String) -> Result<TillPunchView, CoreError> {
        let branch = self.session_branch_id()?;
        let pin = pin.trim().to_string();
        if pin.is_empty() {
            return Err(CoreError::Validation {
                field: "pin".into(),
                detail: "enter your PIN".into(),
            });
        }
        // The server takes a PIN punch only from the branch's own registered
        // till (audit 03 P0): the install's `X-Madar-Device` rides every call,
        // and its activation credential proves it when it has one.
        let credential = self
            .store
            .kv_get(crate::K_DEVICE_CREDENTIAL)
            .ok()
            .flatten()
            .filter(|t| !t.is_empty());
        let headers: Vec<(&str, &str)> = credential
            .as_deref()
            .map(|t| vec![(crate::net::header::DEVICE_TOKEN, t)])
            .unwrap_or_default();
        let text = self
            .api
            .post_with_header(
                "/staff/attendance/till-punch",
                &json!({ "branch_id": branch, "pin": pin }),
                &headers,
            )
            .await
            .map_err(|e| self.till_punch_refusal(e))?;
        let v: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
        let name = v["name"].as_str().unwrap_or_default().to_string();
        let punched = v["punched"].as_str().unwrap_or("in").to_string();
        let at_key = if punched == "out" {
            "check_out_at"
        } else {
            "check_in_at"
        };
        let locale = self.current_locale();
        let time = v["record"][at_key]
            .as_str()
            .map(|t| {
                crate::timefmt::format(&self.store, t, crate::timefmt::TimeStyle::Time, &locale)
            })
            .unwrap_or_default();
        let key = if punched == "out" {
            "staff.till_clocked_out"
        } else {
            "staff.till_clocked_in"
        };
        let message = crate::i18n::tr(&locale, key)
            .replace("{name}", &name)
            .replace("{time}", &time);
        Ok(TillPunchView {
            name,
            punched,
            message,
        })
    }

    /// The server's refusal of a PIN punch, in the till's language. A wrong
    /// PIN is never a sign-out (it would read as one: the server says 401).
    /// Any other 401 refuses the till's own session and says nothing about
    /// the PIN, so it stays `Unauthenticated`: the till asks for a sign-in.
    fn till_punch_refusal(&self, e: CoreError) -> CoreError {
        let locale = self.current_locale();
        let worded = |key: &str| CoreError::Validation {
            field: String::new(),
            detail: crate::i18n::tr(&locale, key),
        };
        match e {
            CoreError::Forbidden { resource, .. } if resource == "TILL_ONLY" => {
                worded("staff.err_till_only")
            }
            CoreError::Forbidden { resource, .. } if resource == "NO_TILL_SESSION" => {
                worded("staff.err_no_till_session")
            }
            CoreError::Unauthenticated { detail } if detail.ends_with("Wrong PIN") => {
                worded("err.wrong_pin")
            }
            CoreError::Unauthenticated { .. } if crate::net::account_ended_code(&e).is_none() => {
                CoreError::Unauthenticated {
                    detail: crate::i18n::tr(&locale, "err.session_expired"),
                }
            }
            // The shift is over, the PIN's owner isn't an employee…: the
            // staff app's words, never the server's raw body.
            CoreError::Server { code, detail, .. }
                if crate::dawam::PUNCH_CODES.contains(&code.as_str()) =>
            {
                let tz = crate::timefmt::branch_tz(&self.store);
                CoreError::Validation {
                    field: String::new(),
                    detail: crate::dawam::punch_words(&locale, &code, &detail, tz),
                }
            }
            e => e,
        }
    }

    /// Sentences for the teller about pay-outs sent since the last ask (an
    /// expense-advance tag the server refused), in the till's language; each
    /// is said once. Local; no network.
    pub fn take_pay_out_notices(&self) -> Vec<String> {
        let kept: Vec<String> = self
            .store
            .kv_get(K_PAY_OUT_NOTICES)
            .ok()
            .flatten()
            .and_then(|j| serde_json::from_str(&j).ok())
            .unwrap_or_default();
        if !kept.is_empty() {
            let _ = self.store.kv_put(K_PAY_OUT_NOTICES, "[]");
        }
        kept
    }

    /// Owner decision #10: a queued pay-out tagged as an expense advance
    /// whose TAG the server refuses (403 MODULE_OFF, 403 EMPLOYEE_INACTIVE,
    /// 404 employee not found) is still a pay-out: the cash left the drawer.
    /// The tag comes off the queued op (its place in the queue kept), the
    /// teller is told once to log the advance from the dashboard, and the
    /// caller re-sends it. `None` for anything else, which is handled as
    /// before. A peer's LAN backup of the same pay-out drops the tag quietly:
    /// the till that made it tells its own teller.
    pub(crate) fn drop_refused_advance_tag(
        &self,
        item: &store::OutboxItem,
        e: &CoreError,
    ) -> Option<store::OutboxItem> {
        let mirror = item.op_type == "lan_mirror";
        if item.op_type != "cash_movement" && !mirror {
            return None;
        }
        let mut payload: Value = serde_json::from_str(&item.payload).ok()?;
        if mirror && payload["op"] != "cash_movement" {
            return None;
        }
        let who = payload["request"]["expense_advance_to"]
            .as_str()?
            .to_string();
        let reason = match e {
            CoreError::Forbidden { resource, .. } if resource == "EMPLOYEE_INACTIVE" => {
                "till.advance_tag_inactive"
            }
            CoreError::Server {
                status: 403, code, ..
            } if code == "EMPLOYEE_INACTIVE" => "till.advance_tag_inactive",
            CoreError::Server {
                status: 403, code, ..
            } if code == "MODULE_OFF" => "till.advance_tag_dawam_off",
            // Only the tag's own 404: a pay-out on a till the server lacks is
            // not this, and keeps its tag.
            CoreError::Server {
                status: 404,
                detail,
                ..
            } if detail.to_lowercase().contains("employee") => "till.advance_tag_unknown",
            _ => return None,
        };
        payload["request"]
            .as_object_mut()?
            .remove("expense_advance_to");
        let text = payload.to_string();
        self.store.set_payload(item.seq, &text).ok()?;
        if !mirror {
            let locale = self.current_locale();
            let name = self
                .store
                .kv_get(K_BRANCH_PEOPLE)
                .ok()
                .flatten()
                .and_then(|j| serde_json::from_str::<Vec<BranchPersonView>>(&j).ok())
                .and_then(|people| {
                    people
                        .into_iter()
                        .find(|p| p.employee_id == who)
                        .map(|p| p.name)
                })
                .unwrap_or_else(|| crate::i18n::tr(&locale, "till.advance_tag_someone"));
            let why = crate::i18n::tr(&locale, reason).replace("{name}", &name);
            let said =
                crate::i18n::tr(&locale, "till.advance_tag_refused").replace("{reason}", &why);
            let mut kept: Vec<String> = self
                .store
                .kv_get(K_PAY_OUT_NOTICES)
                .ok()
                .flatten()
                .and_then(|j| serde_json::from_str(&j).ok())
                .unwrap_or_default();
            kept.push(said);
            let _ = self.store.kv_put(
                K_PAY_OUT_NOTICES,
                &serde_json::to_string(&kept).unwrap_or_default(),
            );
        }
        self.push_diag(
            "warn",
            format!("pay-out kept without its expense-advance tag: {reason}"),
        );
        self.store
            .emit_changes(crate::changes::tables_for_op("cash_movement"));
        Some(store::OutboxItem {
            payload: text,
            ..item.clone()
        })
    }

    /// Reads the org's switched-on modules and keeps them (sign-in's call;
    /// best-effort: a failed read keeps the last answer).
    pub(crate) async fn remember_org_modules(&self, org_id: &str) {
        if crate::EDITION {
            return;
        }
        let Ok(text) = self
            .api
            .send_json(
                reqwest::Method::GET,
                &format!("/orgs/{org_id}/modules"),
                None,
            )
            .await
        else {
            return;
        };
        let modules: Option<Vec<String>> =
            serde_json::from_str::<Value>(&text).ok().and_then(|v| {
                v["modules"].as_array().map(|m| {
                    m.iter()
                        .filter_map(Value::as_str)
                        .map(str::to_string)
                        .collect()
                })
            });
        if let Some(m) = modules {
            let _ = self.store.kv_put(K_ORG_MODULES, &json!(m).to_string());
        }
    }

    /// Dawam is on for this org, so the till offers "Clock in/out" and the
    /// pay-out's "Expense advance to" (minor #40). OFF until the server has
    /// said it is on (the org's `modules` read at sign-in, kept), and off on a
    /// plan without Dawam (Free): the till must not offer what a Free shop can
    /// never have. The server still refuses either when it is off. A paid
    /// shop whose answer was never kept (a till signed in before this was
    /// read) asks again at its next explicit sync (`refresh_tax_policy`).
    /// Local; no network.
    pub fn till_dawam_on(&self) -> bool {
        !crate::EDITION
            && madar_plan::has_feature(self.current_plan(), madar_plan::Feature::Dawam)
            && self
                .store
                .kv_get(K_ORG_MODULES)
                .ok()
                .flatten()
                .and_then(|j| serde_json::from_str::<Vec<String>>(&j).ok())
                .is_some_and(|m| m.iter().any(|x| x == "dawam"))
    }

    /// Has the server's answer about the org's modules been kept?
    pub(crate) fn org_modules_known(&self) -> bool {
        self.store.kv_get(K_ORG_MODULES).ok().flatten().is_some()
    }

    /// This branch's staff; the last list when offline.
    pub async fn branch_people(&self) -> Result<Vec<BranchPersonView>, CoreError> {
        let branch = self.session_branch_id()?;
        match self
            .api
            .send_json(
                reqwest::Method::GET,
                &format!("/staff/branches/{branch}/people"),
                None,
            )
            .await
        {
            Ok(text) => {
                let _ = self.store.kv_put(K_BRANCH_PEOPLE, &text);
                Ok(serde_json::from_str(&text).unwrap_or_default())
            }
            Err(e @ (CoreError::Offline { .. } | CoreError::Transient { .. })) => {
                match self.store.kv_get(K_BRANCH_PEOPLE).ok().flatten() {
                    Some(text) => Ok(serde_json::from_str(&text).unwrap_or_default()),
                    None => Err(e),
                }
            }
            Err(e) => Err(e),
        }
    }

    /// A pay-out handed to `person` for shop purchases: logged in Dawam as
    /// their expense advance, never deducted from pay (AV-8).
    pub async fn record_expense_advance(
        &self,
        amount_minor: i64,
        note: String,
        person: String,
    ) -> Result<till::CashMovementView, CoreError> {
        self.record_cash_movement_tagged(
            -amount_minor.abs(),
            note,
            Some("pay_out".into()),
            None,
            Some(person),
            till::PayOutLabel::default(),
        )
        .await
    }
}

#[cfg(test)]
mod tests {
    use crate::testkit::{self, Stub, StubResponse, BRANCH};
    use serde_json::json;

    #[tokio::test]
    async fn a_pin_punch_goes_to_the_server_and_comes_back_worded() {
        let stub = Stub::start(|r| {
            (r.path == "/staff/attendance/till-punch").then(|| {
                StubResponse::json(
                    200,
                    json!({ "employee_id": "e", "name": "Amal", "punched": "in",
                    "record": { "check_in_at": "2026-09-22T07:02:00Z" } }),
                )
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        let v = core.till_punch(" 4321 ".into()).await.unwrap();
        assert_eq!((v.name.as_str(), v.punched.as_str()), ("Amal", "in"));
        assert!(
            v.message.starts_with("Amal clocked in at "),
            "{}",
            v.message
        );
        let sent = &stub.requests("/staff/attendance/till-punch")[0];
        assert_eq!(sent.json(), json!({ "branch_id": BRANCH, "pin": "4321" }));
        assert!(
            sent.header("x-madar-device").is_some(),
            "the till says which device it is"
        );
        assert_eq!(
            sent.header("x-madar-device-token"),
            None,
            "a till bound the old way has no credential"
        );
    }

    /// Audit 03 P0: the server takes a PIN punch only from the branch's own
    /// till, proven by its activation credential; the core sends it, and
    /// words each refusal for the teller (never as a sign-out).
    #[tokio::test]
    async fn a_pin_punch_proves_the_till_and_words_its_refusals() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::sync::Arc;
        let n = Arc::new(AtomicUsize::new(0));
        let m = n.clone();
        let stub = Stub::start(move |r| {
            (r.path == "/staff/attendance/till-punch").then(|| match m.fetch_add(1, Ordering::SeqCst) {
                0 => StubResponse::json(403, json!({ "error": "Till punches are made on the branch till.", "code": "TILL_ONLY" })),
                1 => StubResponse::json(409, json!({ "error": "Open the till first.", "code": "NO_TILL_SESSION" })),
                _ => StubResponse::json(401, json!({ "error": "Unauthorized: Wrong PIN" })),
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        core.store
            .kv_put(crate::K_DEVICE_CREDENTIAL, "cred-1")
            .unwrap();
        let said = |e: crate::CoreError| match e {
            crate::CoreError::Validation { detail, .. } => detail,
            e => panic!("{e:?}"),
        };
        assert_eq!(
            said(core.till_punch("1111".into()).await.unwrap_err()),
            crate::i18n::tr("en", "staff.err_till_only")
        );
        core.set_locale("ar".into());
        assert_eq!(
            said(core.till_punch("1111".into()).await.unwrap_err()),
            crate::i18n::tr("ar", "staff.err_no_till_session")
        );
        assert_eq!(
            said(core.till_punch("1111".into()).await.unwrap_err()),
            crate::i18n::tr("ar", "err.wrong_pin")
        );
        assert!(
            core.current_session().is_some(),
            "a wrong PIN signs nobody out"
        );
        for r in stub.requests("/staff/attendance/till-punch") {
            assert_eq!(r.header("x-madar-device-token").as_deref(), Some("cred-1"));
        }
    }

    /// The till's own sign-in ended (its token ran out, or it was unlocked
    /// offline and holds none): the server says 401 before it looks at the
    /// PIN, so nobody is told their PIN is wrong.
    #[tokio::test]
    async fn a_pin_punch_on_an_ended_sign_in_never_blames_the_pin() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::sync::Arc;
        let n = Arc::new(AtomicUsize::new(0));
        let m = n.clone();
        let stub = Stub::start(move |r| {
            (r.path == "/staff/attendance/till-punch").then(|| {
                match m.fetch_add(1, Ordering::SeqCst) {
                    0 => StubResponse::json(
                        401,
                        json!({ "error": "Unauthorized: Invalid or expired token" }),
                    ),
                    1 => StubResponse::json(
                        401,
                        json!({ "error": "Unauthorized: Missing Authorization header" }),
                    ),
                    _ => StubResponse::json(
                        401,
                        json!({ "error": "This account was removed.", "code": "ACCOUNT_REMOVED" }),
                    ),
                }
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        let said = |e: crate::CoreError| match e {
            crate::CoreError::Unauthenticated { detail } => detail,
            e => panic!("{e:?}"),
        };
        for locale in ["en", "ar"] {
            core.set_locale(locale.into());
            assert_eq!(
                said(core.till_punch("1111".into()).await.unwrap_err()),
                crate::i18n::tr(locale, "err.session_expired")
            );
        }
        assert_eq!(
            said(core.till_punch("1111".into()).await.unwrap_err()),
            crate::net::ACCOUNT_REMOVED,
            "the code the till has its own words for"
        );
    }

    /// E2E posnotif: a punch refusal the till did not word (the shift is
    /// over, the PIN's owner isn't an employee) showed the server's raw JSON
    /// body in the red banner. It reads like the staff app's, in the till's
    /// language.
    #[tokio::test]
    async fn a_punch_refusal_is_worded_not_raw_json() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::sync::Arc;
        let n = Arc::new(AtomicUsize::new(0));
        let m = n.clone();
        let stub = Stub::start(move |r| {
            (r.path == "/staff/attendance/till-punch").then(|| {
                match m.fetch_add(1, Ordering::SeqCst) {
                    0 | 1 => StubResponse::json(
                        400,
                        json!({ "error": "Morning has already ended", "code": "SHIFT_ENDED",
                    "vars": { "shift": "Morning" } }),
                    ),
                    _ => StubResponse::json(
                        403,
                        json!({ "error": "Karl isn't set up as an employee in Dawam.",
                    "code": "NOT_AN_EMPLOYEE" }),
                    ),
                }
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        let said = |e: crate::CoreError| match e {
            crate::CoreError::Validation { detail, .. } => detail,
            e => panic!("{e:?}"),
        };
        assert_eq!(
            said(core.till_punch("1111".into()).await.unwrap_err()),
            "Morning has already ended."
        );
        core.set_locale("ar".into());
        assert_eq!(
            said(core.till_punch("1111".into()).await.unwrap_err()),
            "وردية Morning خلصت خلاص."
        );
        let not_employee = said(core.till_punch("1111".into()).await.unwrap_err());
        assert_eq!(
            not_employee,
            crate::i18n::tr("ar", "staff.err_not_an_employee")
        );
        assert!(!not_employee.contains('{'), "{not_employee}");
    }

    /// E2E posnotif P-010: with Dawam (or POS) switched off the server
    /// refuses the punch with `MODULE_OFF`; an Arabic till showed a generic
    /// "you don't have permission". It says what is off, in the till's
    /// language.
    #[tokio::test]
    async fn a_punch_with_dawam_off_says_so() {
        let stub = Stub::start(|r| {
            (r.path == "/staff/attendance/till-punch").then(|| {
                StubResponse::json(
                    403,
                    json!({ "error": "Till punches need both POS and Dawam switched on.",
                    "code": "MODULE_OFF" }),
                )
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        let said = |e: crate::CoreError| match e {
            crate::CoreError::Validation { detail, .. } => detail,
            e => panic!("{e:?}"),
        };
        assert_eq!(
            said(core.till_punch("1111".into()).await.unwrap_err()),
            "Till punches need both POS and Dawam switched on."
        );
        core.set_locale("ar".into());
        let ar = said(core.till_punch("1111".into()).await.unwrap_err());
        assert_eq!(ar, crate::i18n::tr("ar", "staff.err_module_off"));
        assert_ne!(ar, "staff.err_module_off", "the Arabic table has the words");
    }

    /// Owner decision #1 (D1): a PIN punch on a shift a colleague is
    /// covering is refused (409 SHIFT_COVERED) and the till says who is
    /// covering it, in the till's language.
    #[tokio::test]
    async fn a_pin_punch_on_a_covered_shift_names_the_coverer() {
        let stub = Stub::start(|r| {
            (r.path == "/staff/attendance/till-punch").then(|| {
                StubResponse::json(409, json!({ "error": "Bassem is covering this shift. A manager ends or rejects the cover first.",
                    "code": "SHIFT_COVERED", "vars": { "coverer_name": "Bassem" } }))
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        let said = |e: crate::CoreError| match e {
            crate::CoreError::Validation { detail, .. } => detail,
            e => panic!("{e:?}"),
        };
        let en = said(core.till_punch("1111".into()).await.unwrap_err());
        assert_eq!(
            en,
            crate::i18n::tr("en", "staff.err_shift_covered").replace("{coverer_name}", "Bassem")
        );
        core.set_locale("ar".into());
        let ar = said(core.till_punch("1111".into()).await.unwrap_err());
        assert_eq!(
            ar,
            crate::i18n::tr("ar", "staff.err_shift_covered").replace("{coverer_name}", "Bassem")
        );
        assert!(
            core.current_session().is_some(),
            "a refusal signs nobody out"
        );
    }

    /// No attendance rules saved yet, or a shift worked already today: said in
    /// the till's language, never the server's English.
    #[tokio::test]
    async fn a_pin_punch_without_rules_or_on_a_worked_shift_says_so() {
        for code in ["RULES_NOT_SET", "SHIFT_ALREADY_WORKED"] {
            let stub = Stub::start(move |r| {
                (r.path == "/staff/attendance/till-punch").then(|| {
                    StubResponse::json(
                        409,
                        json!({ "error": "The server's English.", "code": code }),
                    )
                })
            })
            .await;
            let core = testkit::online_core(&stub.base, "").await;
            for locale in ["en", "ar"] {
                core.set_locale(locale.into());
                let key = format!("staff.err_{}", code.to_lowercase());
                match core.till_punch("1111".into()).await.unwrap_err() {
                    crate::CoreError::Validation { detail, .. } => {
                        assert_eq!(detail, crate::i18n::tr(locale, &key))
                    }
                    e => panic!("{e:?}"),
                }
            }
        }
    }

    /// Owner decision #10 (D10): the cash of a pay-out tagged as an expense
    /// advance has left the drawer, so when the server refuses the TAG
    /// (Dawam off, the person inactive or unknown) the pay-out is still
    /// recorded: the core re-sends it without the tag, the queue never
    /// holds it stuck, and the till is told once, in its language, to log
    /// the advance from the dashboard.
    #[tokio::test(flavor = "multi_thread")]
    async fn a_refused_advance_tag_keeps_the_pay_out_and_drops_the_tag() {
        const AMAL: &str = "00000000-0000-0000-0000-00000000a3a1";
        let cases = [
            (
                403,
                json!({ "error": "That person isn't an active employee.", "code": "EMPLOYEE_INACTIVE", "vars": { "status": "suspended" } }),
                "till.advance_tag_inactive",
            ),
            (
                403,
                json!({ "error": "Expense advances need Dawam switched on.", "code": "MODULE_OFF", "vars": { "module": "dawam" } }),
                "till.advance_tag_dawam_off",
            ),
            (
                404,
                json!({ "error": "Not found: Employee not found" }),
                "till.advance_tag_unknown",
            ),
        ];
        for (status, refusal, reason) in cases {
            for lang in ["en", "ar"] {
                let answer = refusal.clone();
                let stub = Stub::start(move |r| {
                    if r.path != "/sync/replay" {
                        return Some(StubResponse::hangup());
                    }
                    let env = r.json();
                    let tagged = env["request"].get("expense_advance_to").is_some_and(|x| !x.is_null());
                    Some(match env["op"].as_str() {
                        Some("cash_movement") if tagged => StubResponse::json(status, answer.clone()),
                        Some("cash_movement") => StubResponse::json(201, json!({
                            "id": "00000000-0000-0000-0000-00000000c001", "client_ref": env["request"]["client_ref"],
                            "till_id": env["till_id"], "amount": env["request"]["amount"], "kind": "pay_out",
                            "note": env["request"]["note"], "created_at": env["request"]["created_at"],
                        })),
                        _ => StubResponse::json(200, json!({})),
                    })
                })
                .await;
                let core = testkit::online_core(&stub.base, "").await;
                core.set_locale(lang.into());
                core.store
                    .kv_put(
                        super::K_BRANCH_PEOPLE,
                        &json!([{ "employee_id": AMAL, "name": "Amal" }]).to_string(),
                    )
                    .unwrap();
                core.open_till(10_000, None).await.unwrap();
                let mv = core
                    .record_expense_advance(5_000, "Milk".into(), AMAL.into())
                    .await
                    .unwrap();
                core.drain_outbox().await.unwrap();
                core.drain_outbox().await.unwrap();

                let sent: Vec<serde_json::Value> = stub
                    .requests("/sync/replay")
                    .iter()
                    .map(|r| r.json())
                    .filter(|e| e["op"] == "cash_movement")
                    .collect();
                assert_eq!(
                    sent.len(),
                    2,
                    "{reason}/{lang}: tagged, then once without the tag"
                );
                assert_eq!(sent[0]["request"]["expense_advance_to"], json!(AMAL));
                assert!(
                    sent[1]["request"]
                        .get("expense_advance_to")
                        .is_none_or(|x| x.is_null()),
                    "{reason}: the tag is dropped"
                );
                assert_eq!(
                    sent[1]["request"]["client_ref"], sent[0]["request"]["client_ref"],
                    "the same pay-out, not a second one"
                );
                assert_eq!(sent[1]["request"]["amount"], json!(-5_000));
                assert!(
                    core.store.pending().unwrap().is_empty(),
                    "{reason}: nothing left queued"
                );
                let dead: i64 = core
                    .store
                    .with_conn(|c| {
                        Ok(c.query_row(
                            "SELECT COUNT(*) FROM outbox WHERE status = 'dead'",
                            [],
                            |r| r.get(0),
                        )?)
                    })
                    .unwrap();
                assert_eq!(dead, 0, "{reason}: never stuck");
                assert!(
                    core.list_cash_movements()
                        .await
                        .unwrap()
                        .iter()
                        .any(|m| m.id == mv.id),
                    "the pay-out stays on the till"
                );

                let who = crate::i18n::tr(lang, reason).replace("{name}", "Amal");
                let said =
                    crate::i18n::tr(lang, "till.advance_tag_refused").replace("{reason}", &who);
                assert_eq!(
                    core.take_pay_out_notices(),
                    vec![said.clone()],
                    "{reason}/{lang}"
                );
                assert!(core.take_pay_out_notices().is_empty(), "told once");
                assert!(!said.contains('{'), "{said}");
            }
        }
    }

    /// D10 only ever drops a TAG the server refused: a pay-out with no tag,
    /// or a 404 that is not about the employee (a till the server lacks),
    /// is handled as before.
    #[tokio::test]
    async fn only_a_refused_tag_is_dropped() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        let item = |payload: serde_json::Value| crate::store::OutboxItem {
            seq: 1,
            id: "m".into(),
            op_type: "cash_movement".into(),
            idempotency_key: "m".into(),
            payload: payload.to_string(),
            event_at: String::new(),
            status: "inflight".into(),
            attempts: 0,
            last_error: None,
            server_id: None,
            depends_on_seq: None,
            next_attempt_at: 0,
            user_id: None,
            clock_offset_ms: None,
            till_id: None,
            device_id: None,
            entity_type: None,
            entity_id: None,
            enq_wall_ms: None,
            enq_boot_ms: None,
        };
        let tagged = item(
            json!({ "till_id": "t", "request": { "amount": -500, "note": "x", "expense_advance_to": "e1" } }),
        );
        let plain = item(json!({ "till_id": "t", "request": { "amount": -500, "note": "x" } }));
        let off = crate::CoreError::Server {
            status: 403,
            code: "MODULE_OFF".into(),
            detail: String::new(),
        };
        let no_till = crate::CoreError::Server {
            status: 404,
            code: "Not Found".into(),
            detail: "Not found: Till not found".into(),
        };
        assert!(
            core.drop_refused_advance_tag(&plain, &off).is_none(),
            "no tag: nothing to drop"
        );
        assert!(
            core.drop_refused_advance_tag(&tagged, &no_till).is_none(),
            "not the tag's refusal"
        );
        let other = crate::CoreError::Validation {
            field: String::new(),
            detail: "bad".into(),
        };
        assert!(core.drop_refused_advance_tag(&tagged, &other).is_none());
        assert!(core.take_pay_out_notices().is_empty());
    }

    #[tokio::test]
    async fn branch_people_are_kept_for_offline() {
        let stub = Stub::start(|r| {
            r.path
                .starts_with("/staff/branches/")
                .then(|| StubResponse::json(200, json!([{ "employee_id": "e1", "name": "Amal" }])))
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        let people = core.branch_people().await.unwrap();
        assert_eq!(
            (people[0].employee_id.as_str(), people[0].name.as_str()),
            ("e1", "Amal")
        );
        let offline = Stub::start(|_| Some(StubResponse::hangup())).await;
        let core2 = testkit::online_core(&offline.base, "").await;
        core2
            .store
            .kv_put(
                super::K_BRANCH_PEOPLE,
                r#"[{"user_id":"u1","name":"Amal"}]"#,
            )
            .unwrap();
        assert_eq!(
            core2.branch_people().await.unwrap().len(),
            1,
            "the last list, offline"
        );
    }

    /// E2E posnotif B-POS-6: a queued pay-out the server refused showed its
    /// English, technical reason in the Sync list of an Arabic till ("the
    /// server does not have what this needs yet — Not found: Employee not
    /// found"), and a coded refusal would have shown the server's raw JSON.
    /// It says why in the till's language: the core's words for the server's
    /// code when it has them, a plain sentence for the kind of refusal
    /// otherwise.
    #[tokio::test]
    #[cfg_attr(feature = "edition", ignore = "the edition: it has no staff app")]
    async fn a_refused_queued_pay_out_says_why_in_the_tills_language() {
        let stub = Stub::start(|r| {
            if !r.path.starts_with("/sync/replay") {
                return None;
            }
            let body = r.json();
            Some(match body["op"].as_str().unwrap_or("") {
                "open_till" => StubResponse::json(201, json!({
                    "id": body["request"]["id"], "branch_id": BRANCH, "teller_id": testkit::TELLER,
                    "teller_name": "Sara", "status": "open", "opening_cash": body["request"]["opening_cash"],
                    "opened_at": body["request"]["opened_at"], "opening_cash_was_edited": false,
                    "verification": "unverified", "opened_while_another_open": false, "disagreement_count": 0})),
                "cash_movement" => match body["request"]["note"].as_str().unwrap_or("") {
                    "unknown" => StubResponse::json(404, json!({ "error": "Not found: Employee not found" })),
                    "off" => StubResponse::json(403, json!({ "error": "Expense advances need Dawam switched on.",
                        "code": "MODULE_OFF", "vars": { "module": "dawam" } })),
                    _ => StubResponse::json(403, json!({ "error": "That person isn't an active employee.",
                        "code": "EMPLOYEE_INACTIVE", "vars": { "status": "suspended" } })),
                },
                _ => StubResponse::json(200, json!({ "id": uuid::Uuid::new_v4() })),
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        core.set_online(true);
        core.open_till(10_000, None).await.unwrap();
        let omar = "00000000-0000-0000-0000-0000000000e9".to_string();
        let reasons = |core: &crate::MadarCore| -> Vec<String> {
            core.list_outbox()
                .unwrap()
                .into_iter()
                .filter(|i| i.op_type == "cash_movement" && i.status == "dead")
                .map(|i| i.last_error.unwrap_or_default())
                .collect()
        };
        let keys = [
            "sync.err_missing",
            "sync.err_advance_dawam_off",
            "sync.err_advance_inactive",
        ];
        for (n, locale) in ["en", "ar"].into_iter().enumerate() {
            core.set_locale(locale.into());
            for note in ["unknown", "off", "inactive"] {
                core.record_expense_advance(1_500, note.into(), omar.clone())
                    .await
                    .unwrap();
                let _ = core.drain_outbox().await;
            }
            let said = reasons(&core);
            assert_eq!(
                said.len(),
                3 * (n + 1),
                "every refused pay-out stays in the list: {said:?}"
            );
            for (reason, key) in said[3 * n..].iter().zip(keys) {
                assert_eq!(reason, &crate::i18n::tr(locale, key), "{locale}");
                assert_ne!(reason, key, "the {locale} table has the words");
                assert!(
                    !reason.contains('{') && !reason.contains("Not found"),
                    "{reason}"
                );
            }
        }
        // Refused in English, then in Arabic: all read in the till's language now.
        for locale in ["ar", "en"] {
            core.set_locale(locale.into());
            let now = keys.map(|k| crate::i18n::tr(locale, k));
            assert_eq!(reasons(&core), [now.clone(), now].concat(), "{locale}");
        }
    }

    /// Minor #40: with Dawam switched off the till still offered "Clock
    /// in/out" and "Expense advance to", and the server refused both. The
    /// org's modules are read at sign-in and kept; the till asks locally.
    #[tokio::test]
    async fn the_till_knows_when_dawam_is_off() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::sync::Arc;
        let n = Arc::new(AtomicUsize::new(0));
        let m = n.clone();
        let stub = Stub::start(move |r| {
            (r.path == "/orgs/o1/modules").then(|| match m.fetch_add(1, Ordering::SeqCst) {
                0 => StubResponse::json(200, json!({ "org_id": "o1", "modules": ["pos"] })),
                1 => StubResponse::json(500, json!({ "error": "boom" })),
                _ => {
                    StubResponse::json(200, json!({ "org_id": "o1", "modules": ["pos", "dawam"] }))
                }
            })
        })
        .await;
        let core = testkit::online_core(&stub.base, "").await;
        assert!(
            !core.till_dawam_on(),
            "nothing known yet: off until the server says"
        );
        core.remember_org_modules("o1").await;
        assert!(!core.till_dawam_on(), "Dawam off: no punch, no advance tag");
        core.remember_org_modules("o1").await;
        assert!(!core.till_dawam_on(), "a failed read keeps the last answer");
        core.remember_org_modules("o1").await;
        assert!(
            core.till_dawam_on(),
            "the server said so: a paid shop gets Dawam"
        );
        // The plan has the last word: a Free plan never offers Dawam, whatever
        // modules were kept; Paid again, and it is back.
        core.remember_plan(Some("free"));
        assert!(!core.till_dawam_on());
        core.remember_plan(Some("paid"));
        assert!(core.till_dawam_on());
    }
}
