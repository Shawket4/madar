//! Manager approval on the till (PERMISSIONS_ARCHITECTURE §4.2, phase 5).
//!
//! `decide_act` answers, for the signed-in person, whether an act is allowed,
//! needs a manager, or is refused — over their grants and limits, offline.
//! When it needs a manager, a manager types THEIR PIN on the same device
//! (the session is not switched): `approve_act` finds them by PIN in the
//! offline bundle, reads their grants from the verified signed snapshot (or the
//! feed's teller row), runs `can_approve`, and mints an approval the host
//! passes to the act. The act's queued op carries it; the server re-checks the
//! approver at replay and keeps the record.
//!
//! Online, the approval is the SERVER's (sweep 2026-12-11, AUTH-8): the till
//! sends the act with the PIN to `POST /auth/approver`, and the server checks
//! the PIN and the approver's grants and answers with a signed token bound to
//! the act (`ApprovalView::token`). That is what a clean replay and every live
//! route need. Offline (or from a server that predates tokens) the till's own
//! list still decides; the server then books the act and flags it for the
//! owner as approved without a server check.

use madar_authz::{can_approve, decide, Cap, CapSet, Decision, EffectiveSet, Request, Why};
use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::session::AuthzGrants;
use crate::MadarCore;

/// What the till may do about an act right now.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct ActDecisionView {
    /// `allow` | `needs_approval` | `deny`
    pub outcome: String,
    /// Localized reason for `needs_approval` / `deny`, empty for `allow`.
    pub reason: String,
}

/// A manager's approval, to pass to the act it was asked for.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ApprovalView {
    pub id: String,
    pub capability: String,
    pub approver_id: String,
    pub approver_name: String,
    pub amount_minor: Option<i64>,
    /// The value the approval covers (`max_value` limits, e.g. a waste).
    #[serde(default)]
    pub value_minor: Option<i64>,
    /// Basis points, for an act capped by a percentage (a discount).
    #[serde(default)]
    pub percent_bps: Option<i64>,
    /// The server's signed approval (online only). Opaque: the till carries it
    /// on the act and never reads it. `None` = checked on this till only.
    #[serde(default)]
    pub token: Option<String>,
}

/// The header a read carries a manager's approval in (the server's
/// `figures_guard::APPROVAL_HEADER`): never the URL, which proxies log.
pub(crate) const APPROVAL_HEADER: &str = crate::net::header::APPROVAL;

/// The wire form a queued op carries (`approval` on the replay envelope).
pub(crate) fn approval_wire(a: &ApprovalView) -> serde_json::Value {
    let mut v = serde_json::json!({
        "id": a.id,
        "capability": a.capability,
        "approver_id": a.approver_id,
        "amount_minor": a.amount_minor,
        "value_minor": a.value_minor,
        "percent_bps": a.percent_bps,
    });
    if let Some(t) = a.token.as_deref().filter(|t| !t.is_empty()) {
        v["token"] = serde_json::Value::String(t.to_string());
    }
    v
}

pub(crate) fn effective_from(g: &AuthzGrants) -> EffectiveSet {
    EffectiveSet {
        caps: CapSet::from_keys(g.capabilities.iter().map(String::as_str)),
        limits: g
            .limits
            .iter()
            .filter_map(|(k, l)| Cap::from_key(k).map(|c| (c.id(), *l)))
            .collect(),
        kinds: Default::default(),
        owner: g.owner,
        ask_manager: CapSet::from_keys(g.ask_manager.iter().map(String::as_str)),
    }
}

/// The kinds of role a teller row says its person holds at its branch.
fn kinds_of_row(row: &serde_json::Value) -> madar_authz::Kinds {
    let mut kinds = madar_authz::Kinds::default();
    for k in row
        .get("role_kinds")
        .and_then(|v| v.as_array())
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str())
        .filter_map(madar_authz::RoleKind::parse)
    {
        kinds.insert(k);
    }
    kinds
}

pub(crate) fn request(
    cap: Cap,
    amount_minor: Option<i64>,
    age_minutes: Option<i64>,
    own: Option<bool>,
) -> Request {
    let mut r = Request::of(cap);
    r.amount = amount_minor;
    r.age_minutes = age_minutes;
    r.own = own;
    r
}

fn why_key(w: &Why) -> &'static str {
    match w {
        Why::NotHeld => "approval.why_not_held",
        Why::NotYours => "approval.why_not_yours",
        Why::OverLimit { .. } => "approval.why_over_limit",
        Why::SamePerson => "approval.why_same_person",
        _ => "approval.why_not_held",
    }
}

/// A refusal with a reason of this module's own, for a state the authz
/// vocabulary has no `Why` for (nobody signed in).
pub(crate) fn deny_because(key: &str, locale: &str) -> ActDecisionView {
    ActDecisionView {
        outcome: "deny".into(),
        reason: crate::i18n::tr(locale, key),
    }
}

pub(crate) fn decision_view(d: &Decision, locale: &str) -> ActDecisionView {
    match d {
        Decision::Allow => ActDecisionView {
            outcome: "allow".into(),
            reason: String::new(),
        },
        Decision::NeedsApproval(w) => ActDecisionView {
            outcome: "needs_approval".into(),
            reason: crate::i18n::tr(locale, why_key(w)),
        },
        Decision::Deny(w) => ActDecisionView {
            outcome: "deny".into(),
            reason: crate::i18n::tr(locale, why_key(w)),
        },
    }
}

impl MadarCore {
    /// Whether the signed-in person may do `cap_key` with these figures:
    /// allowed, needs a manager, or refused. Offline; never the network.
    pub fn decide_act(
        &self,
        cap_key: String,
        amount_minor: Option<i64>,
        age_minutes: Option<i64>,
        own: Option<bool>,
    ) -> ActDecisionView {
        let Some(cap) = Cap::from_key(&cap_key) else {
            return decision_view(
                &Decision::Deny(Why::UnknownCapability),
                &self.current_locale(),
            );
        };
        self.decide_request(&request(cap, amount_minor, age_minutes, own))
    }

    /// [`Self::decide_act`] over a whole request (amount, percent, age, own).
    pub(crate) fn decide_request(&self, req: &Request) -> ActDecisionView {
        let locale = self.current_locale();
        decision_view(&self.decision_for(req), &locale)
    }

    /// The raw decision for the signed-in person. Unknown grants: the legacy
    /// grid (role defaults) decides, as `can` does; signed out is a refusal.
    pub(crate) fn decision_for(&self, req: &Request) -> Decision {
        let Some(cap) = Cap::from_id(req.cap) else {
            return Decision::Deny(Why::UnknownCapability);
        };
        let grants = self
            .session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .and_then(|s| s.authz.clone());
        let Some(grants) = grants else {
            // Grants not known (an older backend): the legacy grid decides, as `can` does.
            return if self.can(cap.key().to_string()) {
                Decision::Allow
            } else {
                Decision::Deny(Why::NotHeld)
            };
        };
        decide(&effective_from(&grants), req)
    }

    /// Whose sale `order_id` is and how old, from the local ledger: the
    /// figures an `own` / `max_age_minutes` limit is checked against.
    /// `(None, None)` when the sale is not held here.
    ///
    /// "Own" is the ORDER's teller — the person who rang it, which the feed
    /// row and a locally rung sale both carry — exactly as the server judges
    /// it (`orders.teller_id == actor`). It used to be the till's OPENER: a
    /// teller then voided a manager's sale rung in their till with no
    /// approval, which the server refused on replay, and a manager was asked
    /// for a PIN to void their own sale in a colleague's till. Only a row
    /// that names no teller at all (a pre-ledger migration) falls back to
    /// the opener.
    pub(crate) fn order_facts(&self, order_id: &str) -> (Option<bool>, Option<i64>) {
        let me = self
            .current_session()
            .map(|s| s.user_id)
            .unwrap_or_default();
        let row: Option<(String, Option<String>)> = self
            .store
            .with_conn(|c| {
                use rusqlite::OptionalExtension;
                Ok(c.query_row(
                    "SELECT o.created_at,
                            COALESCE(NULLIF(json_extract(o.raw, '$.teller_id'), ''), t.teller_id)
                       FROM ledger_orders o
                       LEFT JOIN ledger_tills t ON t.id = o.till_id
                      WHERE o.okey = ?1 OR o.server_id = ?1",
                    [order_id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()?)
            })
            .ok()
            .flatten();
        let Some((created, teller)) = row else {
            return (None, None);
        };
        // The facts are madar-shared's `madar_authz::acts::void_facts`, the
        // server's arithmetic: whole minutes, truncated, never negative.
        let age = madar_time::wire::parse_rfc3339(&created).map(|t| {
            madar_authz::acts::age_minutes(
                t.to_offset(madar_time::UtcOffset::UTC),
                self.corrected_now(),
            )
        });
        (Some(teller.is_some_and(|t| t == me)), age)
    }

    /// [`Self::decide_act`] for an act on one sale (void, refund): whose sale
    /// it is and its age come from the ledger, never from the screen.
    pub fn decide_order_act(
        &self,
        cap_key: String,
        order_id: String,
        amount_minor: Option<i64>,
    ) -> ActDecisionView {
        let (own, age) = self.order_facts(&order_id);
        self.decide_act(cap_key, amount_minor, age, own)
    }

    /// [`Self::approve_act`] for an act on one sale (the server's approval is
    /// bound to that sale).
    pub fn approve_order_act(
        &self,
        approver_pin: String,
        cap_key: String,
        order_id: String,
        amount_minor: Option<i64>,
    ) -> Result<ApprovalView, CoreError> {
        let (own, age) = self.order_facts(&order_id);
        let cap = Cap::from_key(&cap_key).ok_or_else(|| CoreError::Validation {
            field: "capability".into(),
            detail: "unknown capability".into(),
        })?;
        // The server's id when it has the sale, else this till's own key for
        // it (its idempotency key, which the server keeps): every act that
        // always has a subject names it (review round 1, B2 / client N5).
        let act = Some(format!(
            "order:{}",
            self.order_server_id(&order_id)
                .unwrap_or_else(|| order_id.clone())
        ));
        self.approve_request_on(
            approver_pin,
            &request(cap, amount_minor, age, own),
            None,
            act,
        )
    }

    /// The server's id of a sale this till holds (by its own key or the
    /// server's), when the server has it.
    pub(crate) fn order_server_id(&self, order_id: &str) -> Option<String> {
        self.store
            .with_conn(|c| {
                use rusqlite::OptionalExtension;
                let order_id = crate::ledger::sale_name(c, order_id)?;
                Ok(c.query_row(
                    "SELECT server_id FROM ledger_orders WHERE (okey = ?1 OR server_id = ?1) AND server_id IS NOT NULL",
                    [order_id],
                    |r| r.get::<_, String>(0),
                )
                .optional()?)
            })
            .ok()
            .flatten()
            .filter(|s| !s.is_empty())
    }

    /// What a limit on voiding this bill, or one line of it, is judged on, as
    /// the server judges it (`madar_authz::acts::TicketVoidAsk`): did the
    /// signed-in person open it, and what comes off. From this device's copy,
    /// never the network; what is not here stays unknown, and an unknown figure
    /// never slips under a limit.
    pub(crate) fn ticket_void_ask(
        &self,
        ticket_id: &str,
        item_id: Option<&str>,
    ) -> madar_authz::acts::TicketVoidAsk {
        let bill = self.cached_ticket(ticket_id).map(|(_, view)| view);
        let me = self.current_session().map(|s| s.user_id);
        madar_authz::acts::TicketVoidAsk {
            own: bill
                .as_ref()
                .and_then(|b| b.waiter_id.as_ref())
                .map(|w| me.as_ref() == Some(w)),
            amount_minor: bill.as_ref().and_then(|b| match item_id {
                Some(item) => b
                    .lines
                    .iter()
                    .find(|l| l.id == item)
                    .map(|l| l.line_total_minor),
                None => Some(b.subtotal_minor),
            }),
        }
    }

    /// A manager approves voiding a bill (`item_id = None`) or one of its lines,
    /// bound to that bill or line (TILL-6).
    pub fn approve_ticket_void(
        &self,
        approver_pin: String,
        ticket_id: String,
        item_id: Option<String>,
    ) -> Result<ApprovalView, CoreError> {
        let item_id = item_id.filter(|i| !i.is_empty());
        let ask = self.ticket_void_ask(&ticket_id, item_id.as_deref());
        let mut req = ask.request();
        if ask.amount_minor.is_none() {
            // Not known here: the server has the figure, and none is made up.
            req.amount = None;
        }
        let act = match item_id {
            Some(item) => format!("line:{item}"),
            None => format!("ticket:{}", self.server_ticket_id(&ticket_id)),
        };
        self.approve_request_on(approver_pin, &req, None, Some(act))
    }

    /// A manager approves `cap_key` for the signed-in person by typing their
    /// own PIN on this device. Offline-capable. The approval is returned for
    /// the host to pass to the act; nothing is queued by approving alone.
    pub fn approve_act(
        &self,
        approver_pin: String,
        cap_key: String,
        amount_minor: Option<i64>,
        age_minutes: Option<i64>,
        own: Option<bool>,
    ) -> Result<ApprovalView, CoreError> {
        let cap = Cap::from_key(&cap_key).ok_or_else(|| CoreError::Validation {
            field: "capability".into(),
            detail: "unknown capability".into(),
        })?;
        self.approve_request(approver_pin, &request(cap, amount_minor, age_minutes, own))
    }

    /// A manager approves a whole request with their PIN (see [`Self::approve_act`]).
    pub(crate) fn approve_request(
        &self,
        approver_pin: String,
        req: &Request,
    ) -> Result<ApprovalView, CoreError> {
        self.approve_request_for(approver_pin, req, None)
    }

    /// [`Self::approve_request`] for an act somebody ELSE did — clearing a
    /// till's backlog, where the person who rang it may be off shift. The
    /// same-person rule is checked against the ACTOR, not against whoever
    /// happens to be signed in; `None` means the signed-in person.
    pub(crate) fn approve_request_for(
        &self,
        approver_pin: String,
        req: &Request,
        actor: Option<&str>,
    ) -> Result<ApprovalView, CoreError> {
        self.approve_request_on(approver_pin, req, actor, None)
    }

    /// [`Self::approve_request_for`] for one act the server can bind the
    /// approval to (`order:<id>`, `ticket:<id>`, `line:<id>`, `till:<id>`,
    /// `flags:<branch>`).
    pub(crate) fn approve_request_on(
        &self,
        approver_pin: String,
        req: &Request,
        actor: Option<&str>,
        act: Option<String>,
    ) -> Result<ApprovalView, CoreError> {
        let given = self.approve_request_here(approver_pin.clone(), req, actor, act)?;
        self.hub_keep_pin(&given.id, &approver_pin);
        Ok(given)
    }

    fn approve_request_here(
        &self,
        approver_pin: String,
        req: &Request,
        actor: Option<&str>,
        act: Option<String>,
    ) -> Result<ApprovalView, CoreError> {
        let cap = Cap::from_id(req.cap).ok_or_else(|| CoreError::Validation {
            field: "capability".into(),
            detail: "unknown capability".into(),
        })?;
        let (signed_in, branch) = {
            let g = self.session.read().unwrap_or_else(|e| e.into_inner());
            let s = g.as_ref().ok_or_else(|| CoreError::Unauthenticated {
                detail: "not signed in".into(),
            })?;
            (
                s.snapshot.user_id.clone(),
                s.snapshot.branch_id.clone().unwrap_or_default(),
            )
        };
        let subject = actor.map(str::to_string).unwrap_or(signed_in);
        // Online first (owner 2026-12-02): the server knows every PIN as it
        // is NOW, so a manager who never used a till approves at once and a
        // changed PIN stops working at once, with no sync. Its "no" is final.
        // Only when it gives no answer (no internet, a timeout, a server
        // error, an older server) does the till's own list decide, which is
        // also all there is offline.
        //
        // The act goes with the PIN (sweep 2026-12-11): the server decides
        // whether this person may approve it here and signs its answer. A
        // signed answer is the approval; the till's own grants check below is
        // for an answer without one (an older server, or offline).
        let asked = if self.online() {
            self.ask_server_whose_pin(
                approver_pin.trim(),
                &branch,
                Some((req, &subject, act.as_deref())),
            )
        } else {
            ServerSays::NoAnswer
        };
        let (approver_id, approver_name) = match asked {
            ServerSays::Approved {
                id,
                name,
                approval_id,
                token,
            } => {
                return Ok(ApprovalView {
                    id: approval_id,
                    capability: cap.key().to_string(),
                    approver_id: id,
                    approver_name: name,
                    amount_minor: req.amount,
                    value_minor: req.value,
                    percent_bps: req.percent,
                    token: Some(token),
                });
            }
            ServerSays::Known(id, name) => (id, name),
            ServerSays::Refused(detail) => return Err(CoreError::Unauthenticated { detail }),
            ServerSays::MayNot(words) => {
                // The server's sentence is English; the sheets show it as it is.
                let action = match self.current_locale().as_str() {
                    "ar" => crate::i18n::tr("ar", "err.code.approver_cannot"),
                    _ => words,
                };
                return Err(CoreError::Forbidden {
                    resource: "approval".into(),
                    action,
                });
            }
            ServerSays::NoAnswer => {
                crate::session::offline_pin_gate(&self.store)?;
                match crate::session::bundle_person_by_pin(&self.store, approver_pin.trim()) {
                    Ok(found) => {
                        crate::session::offline_pin_ok(&self.store);
                        found
                    }
                    Err(e) => {
                        crate::session::offline_pin_failed(&self.store, &e);
                        return Err(match e {
                            CoreError::Unauthenticated { detail }
                                if detail == crate::session::PIN_NOT_RECOGNIZED =>
                            {
                                CoreError::Unauthenticated {
                                    detail: crate::session::PIN_NOT_ON_THIS_TILL.into(),
                                }
                            }
                            e => e,
                        });
                    }
                }
            }
        };
        let grants = self
            .grants_at(&branch, &approver_id)
            .ok_or_else(|| CoreError::Forbidden {
                resource: "approval".into(),
                action: crate::i18n::tr(&self.current_locale(), "approval.why_not_held"),
            })?;
        can_approve(&grants, &approver_id, &subject, req).map_err(|w| CoreError::Forbidden {
            resource: "approval".into(),
            action: crate::i18n::tr(&self.current_locale(), why_key(&w)),
        })?;
        Ok(ApprovalView {
            id: uuid::Uuid::new_v4().to_string(),
            capability: cap.key().to_string(),
            approver_id,
            approver_name,
            amount_minor: req.amount,
            value_minor: req.value,
            percent_bps: req.percent,
            token: None,
        })
    }
}

impl MadarCore {
    /// What `user` may do at `branch`, as this till knows it: the signed list
    /// (a row can be edited on the device, a signature cannot) unless their row
    /// is newer, by the same rule as the signed-in person's own rights
    /// (`adopt_feed_permissions`).
    /// With the kinds of role they hold there, which some acts ask of an
    /// approver (`madar_authz::needs_a_manager`): a row that names none is
    /// nobody's manager.
    pub(crate) fn grants_at(&self, branch: &str, user: &str) -> Option<EffectiveSet> {
        let row = crate::sync_pull::rows_of_type(&self.store, branch, "teller")
            .into_iter()
            .find(|v| v.get("id").and_then(|x| x.as_str()) == Some(user));
        let row_epoch = row
            .as_ref()
            .and_then(|r| r.get("authz_epoch"))
            .and_then(|x| x.as_i64())
            .unwrap_or(i64::MIN);
        let of_row = row.as_ref().and_then(|row| {
            let mut eff = effective_from(&crate::sync_pull::grants_from_teller_row(row)?);
            eff.kinds = kinds_of_row(row);
            Some(eff)
        });
        let Some(list) = self.verified_snapshot(branch) else {
            return of_row;
        };
        let signed = list.user(user).filter(|u| u.active).map(|u| u.eff.clone());
        if list.org_epoch >= row_epoch {
            signed.or(of_row)
        } else {
            of_row.or(signed)
        }
    }

    /// A manager's PIN for `req` with NOBODY signed in (the reconfigure
    /// sheet on the sign-in screen): whose PIN it is from the device's own
    /// list — with the same wrong-PIN wait as an offline sign-in — and their
    /// grants at `branch` from the signed snapshot or the teller feed.
    /// `(user_id, name)`.
    pub(crate) fn approve_signed_out(
        &self,
        approver_pin: &str,
        req: &Request,
        branch: &str,
    ) -> Result<(String, String), CoreError> {
        crate::session::offline_pin_gate(&self.store)?;
        let (approver_id, approver_name) =
            match crate::session::bundle_person_by_pin(&self.store, approver_pin) {
                Ok(found) => {
                    crate::session::offline_pin_ok(&self.store);
                    found
                }
                Err(e) => {
                    crate::session::offline_pin_failed(&self.store, &e);
                    return Err(e);
                }
            };
        let grants = self
            .grants_at(branch, &approver_id)
            .ok_or_else(|| CoreError::Forbidden {
                resource: "approval".into(),
                action: crate::i18n::tr(&self.current_locale(), "approval.why_not_held"),
            })?;
        can_approve(&grants, &approver_id, "", req).map_err(|w| CoreError::Forbidden {
            resource: "approval".into(),
            action: crate::i18n::tr(&self.current_locale(), why_key(&w)),
        })?;
        Ok((approver_id, approver_name))
    }
}

/// How long an approval waits for the server before the till's own list decides.
const ASK_SERVER_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(4);

/// What the server said about an approver's PIN.
enum ServerSays {
    /// The server checked the PIN AND that this person may approve the act,
    /// and signed it.
    Approved {
        id: String,
        name: String,
        approval_id: String,
        token: String,
    },
    /// Whose PIN it is: (user id, name) — an older server that only identifies.
    Known(String, String),
    /// It answered, and the answer is no. The reason, for the sheet.
    Refused(String),
    /// The PIN is right and its owner may not approve THIS act; another one
    /// they may.
    MayNot(String),
    /// Nothing usable came back: the till's own list decides.
    NoAnswer,
}

impl MadarCore {
    /// Whose PIN this is, for naming who cleared something: the server first
    /// when online, the device's list only when it gives no answer (review
    /// round 1, S5). The server's "no" is final and is not a device miss: the
    /// device's wait counts only PINs it checked itself.
    pub(crate) fn whose_pin(&self, pin: &str) -> Result<(String, String), CoreError> {
        let branch = self
            .current_session()
            .and_then(|s| s.branch_id)
            .unwrap_or_default();
        let asked = if self.online() {
            self.ask_server_whose_pin(pin, &branch, None)
        } else {
            ServerSays::NoAnswer
        };
        match asked {
            ServerSays::Approved { id, name, .. } | ServerSays::Known(id, name) => Ok((id, name)),
            ServerSays::Refused(detail) | ServerSays::MayNot(detail) => {
                Err(CoreError::Unauthenticated { detail })
            }
            ServerSays::NoAnswer => {
                crate::session::offline_pin_gate(&self.store)?;
                match crate::session::bundle_person_by_pin(&self.store, pin) {
                    Ok(found) => {
                        crate::session::offline_pin_ok(&self.store);
                        Ok(found)
                    }
                    Err(e) => {
                        crate::session::offline_pin_failed(&self.store, &e);
                        Err(e)
                    }
                }
            }
        }
    }

    /// Ask the server whose PIN this is (`POST /auth/approver`). It only
    /// identifies: whether that person may approve is still decided here, from
    /// their grants on this till.
    ///
    /// The approval functions are synchronous and may be called from inside an
    /// async runtime or outside one, so the call runs on its own thread.
    fn ask_server_whose_pin(
        &self,
        pin: &str,
        branch: &str,
        act: Option<(&Request, &str, Option<&str>)>,
    ) -> ServerSays {
        use madar_api::apis::{auth_api, Error};
        let Ok(branch_id) = uuid::Uuid::parse_str(branch) else {
            return ServerSays::NoAnswer;
        };
        let cfg = self.api.config();
        let mut body = madar_api::models::ApproverRequest::new(branch_id, pin.to_string());
        if let Some((req, subject, act)) = act {
            if let Some(cap) = Cap::from_id(req.cap) {
                body.capability = Some(Some(cap.key().to_string()));
                body.subject_user_id = uuid::Uuid::parse_str(subject).ok().map(Some);
                body.amount_minor = req.amount.map(Some);
                body.value_minor = req.value.map(Some);
                body.percent_bps = req.percent.map(Some);
                body.age_minutes = req.age_minutes.map(Some);
                body.own = req.own.map(Some);
                body.act = act.map(|a| Some(a.to_string()));
            }
        }
        let answer = std::thread::spawn(move || {
            let rt = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .ok()?;
            rt.block_on(async {
                tokio::time::timeout(
                    ASK_SERVER_TIMEOUT,
                    auth_api::auth_approver(
                        &cfg,
                        auth_api::AuthApproverParams {
                            approver_request: body,
                        },
                    ),
                )
                .await
                .ok()
            })
        })
        .join()
        .ok()
        .flatten();
        let found = match answer {
            Some(Ok(found)) => found,
            Some(Err(Error::ResponseError(r)))
                if r.status.as_u16() == 403
                    && crate::net::extract_error_code(&r.content).as_deref()
                        == Some("APPROVER_CANNOT") =>
            {
                return ServerSays::MayNot(
                    crate::net::extract_error_message(&r.content).unwrap_or_default(),
                );
            }
            // The server's own refusals. Anything else (5xx, a 404 from a
            // server that predates the route, a broken body, a router's page,
            // a 401 about the TILL's session and not this PIN) is no answer.
            Some(Err(Error::ResponseError(r))) => {
                let status = r.status.as_u16();
                let e = crate::net::status_to_error(status, &r.content);
                if let Some(secs) = crate::net::pin_throttle_seconds(&e) {
                    return ServerSays::Refused(
                        crate::i18n::tr(&self.current_locale(), "login.pin_wait")
                            .replace("{seconds}", &secs.to_string()),
                    );
                }
                return match (status, crate::net::extract_error_message(&r.content)) {
                    (401, _) if crate::net::says_wrong_pin(&e) => {
                        ServerSays::Refused(crate::session::PIN_NOT_RECOGNIZED.into())
                    }
                    (409, _) => ServerSays::Refused(crate::session::PIN_NOT_UNIQUE_OFFLINE.into()),
                    (403 | 429, Some(words)) => ServerSays::Refused(words),
                    _ => ServerSays::NoAnswer,
                };
            }
            _ => return ServerSays::NoAnswer,
        };

        // The server wrote that person's offline verifier when it answered.
        // Fetch the list again in the background, so they can approve on this
        // till with no connection too. Best-effort.
        let org = self.bundle_org(self.current_session().and_then(|s| s.org_id));
        if let Some(org_id) = org {
            let (cfg, store) = (self.api.config(), self.store.clone());
            let credential = self.device_credential();
            std::thread::spawn(move || {
                let Ok(rt) = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                else {
                    return;
                };
                let got = rt.block_on(async {
                    tokio::time::timeout(
                        std::time::Duration::from_secs(10),
                        crate::session::fetch_bundle(&cfg, &org_id, credential.as_deref()),
                    )
                    .await
                });
                if let Ok(answer) = got {
                    crate::session::note_bundle_answer(&store, &answer);
                    if let Ok(bundle) = answer {
                        if let Ok(json) = serde_json::to_string(&bundle) {
                            let _ = store.kv_put(crate::session::BUNDLE_KEY, &json);
                        }
                    }
                }
            });
        }
        match (found.approval_id.flatten(), found.approval_token.flatten()) {
            (Some(approval_id), Some(token)) => ServerSays::Approved {
                id: found.user_id.to_string(),
                name: found.name,
                approval_id: approval_id.to_string(),
                token,
            },
            _ => ServerSays::Known(found.user_id.to_string(), found.name),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use madar_authz::Limits;

    fn grants(caps: &[&str], limits: &[(&str, Limits)], ask: &[&str]) -> AuthzGrants {
        AuthzGrants {
            capabilities: caps.iter().map(|s| s.to_string()).collect(),
            ask_manager: ask.iter().map(|s| s.to_string()).collect(),
            limits: limits.iter().map(|(k, l)| (k.to_string(), *l)).collect(),
            owner: false,
        }
    }

    #[test]
    fn a_teller_over_their_limit_needs_a_manager_who_holds_it() {
        let teller = effective_from(&grants(
            &["orders.void"],
            &[(
                "orders.void",
                Limits {
                    own: true,
                    max_age_minutes: Some(10),
                    ..Default::default()
                },
            )],
            &[],
        ));
        let mine_recent = request(Cap::OrdersVoid, None, Some(3), Some(true));
        assert_eq!(decide(&teller, &mine_recent), Decision::Allow);
        let not_mine = request(Cap::OrdersVoid, None, Some(3), Some(false));
        assert!(matches!(
            decide(&teller, &not_mine),
            Decision::NeedsApproval(Why::NotYours)
        ));

        let manager = effective_from(&grants(&["orders.void"], &[], &[]));
        assert!(can_approve(&manager, "m", "t", &not_mine).is_ok());
        assert_eq!(
            can_approve(&manager, "t", "t", &not_mine),
            Err(Why::SamePerson)
        );
        let other_teller = teller.clone();
        assert!(can_approve(&other_teller, "t2", "t", &not_mine).is_err());
    }
}

/// A2 (madar-shared discovery): whose sale it is comes from the ORDER's
/// teller, as the server judges it (`authz/acts.rs`: `orders.teller_id ==
/// actor`) — never from whoever opened the till the sale was rung in.
#[cfg(test)]
mod own_sale_tests {
    use crate::session::{AuthzGrants, PermissionEntry, SessionSnapshot, SessionState};
    use crate::{MadarConfig, MadarCore};
    use madar_authz::Limits;
    use madar_time::ext::InstantExt;
    use std::sync::Arc;

    const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
    const TELLER: &str = "00000000-0000-0000-0000-0000000000a1";
    const MANAGER: &str = "00000000-0000-0000-0000-0000000000c3";
    const COLLEAGUE: &str = "00000000-0000-0000-0000-0000000000b2";
    const TILL: &str = "00000000-0000-0000-0000-00000000t111";
    const SALE: &str = "00000000-0000-0000-0000-00000000s111";

    fn core() -> Arc<MadarCore> {
        MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap()
    }

    /// `who` is signed in, and may void only their own sales, within 10 minutes.
    fn sign_in(core: &MadarCore, who: &str) {
        sign_in_with(core, who, &["orders.void"]);
    }

    fn sign_in_with(core: &MadarCore, who: &str, caps: &[&str]) {
        core.persist_and_set(SessionState {
            snapshot: SessionSnapshot {
                user_id: who.into(),
                display_name: "x".into(),
                role: "teller".into(),
                org_id: Some("00000000-0000-0000-0000-0000000000aa".into()),
                branch_id: Some(BRANCH.into()),
                currency_code: "EGP".into(),
                tax_rate: 0.14,
                tax_inclusive: false,
                service_charge_rate: 0.0,
                service_charge_taxable: true,
                require_table_for_orders: false,
                online: false,
                permissions_loaded: true,
            },
            permissions: vec![PermissionEntry {
                resource: "orders".into(),
                action: "create".into(),
                granted: true,
            }],
            token: None,
            authz: Some(AuthzGrants {
                capabilities: caps.iter().map(|c| c.to_string()).collect(),
                ask_manager: vec![],
                limits: [(
                    "orders.void".to_string(),
                    Limits {
                        own: true,
                        max_age_minutes: Some(10),
                        ..Default::default()
                    },
                )]
                .into_iter()
                .collect(),
                owner: false,
            }),
        });
    }

    /// A till `opener` opened, holding one sale `rung_by` rang 5 minutes ago —
    /// both as the changefeed brings them.
    fn till_with_sale(core: &MadarCore, opener: &str, rung_by: &str) {
        use crate::ledger::{write_row, Origin, T_ORDER, T_TILL};
        let at =
            (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::minutes(5)).rfc3339();
        core.store
            .with_tx(|tx| {
                write_row(tx, T_TILL, TILL, &serde_json::json!({"id": TILL, "branch_id": BRANCH,
                    "teller_id": opener, "status": "open", "opening_cash": 0, "opened_at": at}), Origin::Feed(1), None)?;
                write_row(tx, T_ORDER, SALE, &serde_json::json!({"id": SALE, "branch_id": BRANCH, "till_id": TILL,
                    "teller_id": rung_by, "status": "completed", "payment_method": "cash", "total_amount": 5000,
                    "created_at": at, "payment_legs": []}), Origin::Feed(2), None)?;
                Ok(())
            })
            .unwrap();
    }

    fn core_at(base_url: String) -> Arc<MadarCore> {
        MadarCore::new(MadarConfig {
            base_url,
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap()
    }

    /// A server that answers `POST /auth/approver` with `status` + `body`, and
    /// counts how often it was asked. Anything else gets a 404.
    const WANTS_THE_ACT: u16 = 0;
    /// The approver holds `approvals.review` and nothing else.
    const REVIEWS_ONLY: u16 = 1;

    fn fake_server(
        status: u16,
        body: &'static str,
    ) -> (String, Arc<std::sync::atomic::AtomicUsize>) {
        use std::io::{Read, Write};
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", l.local_addr().unwrap());
        let asked = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let n = asked.clone();
        std::thread::spawn(move || {
            for mut c in l.incoming().flatten() {
                let mut buf = vec![0u8; 8192];
                let mut got = Vec::new();
                // Headers, then as much body as Content-Length says.
                while let Ok(k) = c.read(&mut buf) {
                    if k == 0 {
                        break;
                    }
                    got.extend_from_slice(&buf[..k]);
                    let text = String::from_utf8_lossy(&got).to_string();
                    if let Some(h) = text.find("\r\n\r\n") {
                        let len = text[..h]
                            .lines()
                            .find_map(|l| {
                                l.to_ascii_lowercase()
                                    .strip_prefix("content-length:")
                                    .map(|v| v.trim().parse::<usize>().unwrap_or(0))
                            })
                            .unwrap_or(0);
                        if got.len() >= h + 4 + len {
                            break;
                        }
                    }
                }
                let text = String::from_utf8_lossy(&got);
                let (st, b) = if text.starts_with("POST /auth/approver") {
                    n.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    match status {
                        // As the server does: an approval it signs names its act.
                        WANTS_THE_ACT if !text.contains(r#""act":"discard:"#) => {
                            (400, r#"{"error":"Bad request","code":"APPROVAL_ACT_REQUIRED"}"#)
                        }
                        WANTS_THE_ACT => (200, body),
                        REVIEWS_ONLY if !text.contains("approvals.review") => (
                            403,
                            r#"{"error":"They may not approve this.","code":"APPROVER_CANNOT"}"#,
                        ),
                        REVIEWS_ONLY => (200, body),
                        _ => (status, body),
                    }
                } else {
                    (404, "{}")
                };
                let _ = write!(c, "HTTP/1.1 {st} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{b}", b.len());
            }
        });
        (url, asked)
    }

    /// The till's own list knows only the teller; the manager's grants are on
    /// the feed (they have never signed in on a till, so no PIN verifier).
    fn a_manager_the_till_cannot_check(core: &MadarCore) {
        core.store
            .kv_put(
                crate::session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00",
                    "tellers": [{ "user_id": MANAGER, "name": "Mona", "role": "branch_manager",
                                  "is_active": true, "offline_pin_hash": null }]
                })
                .to_string(),
            )
            .unwrap();
        let row = serde_json::json!({"id": MANAGER, "user_id": MANAGER, "name": "Mona", "role": "branch_manager",
            "is_active": true, "capabilities": ["orders.void", "pos.sign_in"], "is_owner": false})
        .to_string();
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                    rusqlite::params![BRANCH, MANAGER, row],
                )?;
                Ok(())
            })
            .unwrap();
    }

    fn go_online(core: &MadarCore, online: bool) {
        let mut g = core.session.write().unwrap();
        g.as_mut().unwrap().snapshot.online = online;
    }

    const MONA_SAYS: &str = r#"{"user_id":"00000000-0000-0000-0000-0000000000c3","name":"Mona"}"#;

    /// The bug: a manager who has a PIN but never signed in on a till was
    /// refused at once, without anyone being asked. Online, the till now asks
    /// the server whose PIN it is, and the approval goes through.
    #[test]
    fn a_pin_the_till_does_not_know_is_asked_of_the_server_when_online() {
        let (url, asked) = fake_server(200, MONA_SAYS);
        let core = core_at(url);
        a_manager_the_till_cannot_check(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        let a = core
            .approve_act(
                "482913".into(),
                "orders.void".into(),
                None,
                None,
                Some(false),
            )
            .expect("the server knows the manager");
        assert_eq!(a.approver_id, MANAGER);
        assert_eq!(a.approver_name, "Mona");
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 1);
    }

    fn offline_hash(pin: &str) -> String {
        use argon2::password_hash::{PasswordHasher, SaltString};
        let salt = SaltString::encode_b64(b"0123456789abcdef").unwrap();
        argon2::Argon2::default()
            .hash_password(pin.as_bytes(), &salt)
            .unwrap()
            .to_string()
    }

    /// The till's list knows the manager under PIN 1111 (as it was at sign-in).
    fn the_list_knows_the_manager_as_1111(core: &MadarCore) {
        a_manager_the_till_cannot_check(core);
        core.store
            .kv_put(
                crate::session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00",
                    "tellers": [{ "user_id": MANAGER, "name": "Mona", "role": "branch_manager",
                                  "is_active": true, "offline_pin_hash": offline_hash("1111") }]
                })
                .to_string(),
            )
            .unwrap();
    }

    /// Online first (owner 2026-12-02): the server is asked even when the
    /// till's own list knows the PIN, and its "no" is final. A PIN changed on
    /// the dashboard a minute ago stops approving on a till that has not synced.
    #[test]
    fn online_the_server_is_asked_first_and_its_no_is_final() {
        let (url, asked) = fake_server(401, r#"{"error":"Invalid credentials"}"#);
        let core = core_at(url);
        the_list_knows_the_manager_as_1111(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        let e = core
            .approve_act("1111".into(), "orders.void".into(), None, None, Some(false))
            .unwrap_err();
        assert!(format!("{e:?}").contains("PIN not recognized"), "{e:?}");
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 1);
    }

    /// No answer from the server (no internet, a timeout, a server error, an
    /// older server without the route): the till's own list decides, as offline.
    #[test]
    fn online_but_unreachable_falls_back_to_the_tills_own_list() {
        // Nothing listens here: the connection is refused.
        let core = core_at("http://127.0.0.1:1".into());
        the_list_knows_the_manager_as_1111(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        let a = core
            .approve_act("1111".into(), "orders.void".into(), None, None, Some(false))
            .expect("the list knows this PIN");
        assert_eq!(a.approver_id, MANAGER);

        // A server error is no answer either.
        let (url, asked) = fake_server(500, "{}");
        let core = core_at(url);
        the_list_knows_the_manager_as_1111(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        assert!(core
            .approve_act("1111".into(), "orders.void".into(), None, None, Some(false))
            .is_ok());
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 1);
        // And an older server that has no such route.
        let (url, _) = fake_server(404, "{}");
        let core = core_at(url);
        the_list_knows_the_manager_as_1111(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        assert!(core
            .approve_act("1111".into(), "orders.void".into(), None, None, Some(false))
            .is_ok());
    }

    /// A 401 about the till's own session, or a page that is not the server's,
    /// says nothing about the PIN: the till's own list decides. The server's
    /// wait after wrong PINs is a no, in the till's words.
    #[test]
    fn a_refusal_that_is_not_about_the_pin_is_no_answer() {
        let ask = |status, body| {
            let (url, asked) = fake_server(status, body);
            let core = core_at(url);
            the_list_knows_the_manager_as_1111(&core);
            sign_in(&core, TELLER);
            go_online(&core, true);
            let got =
                core.approve_act("1111".into(), "orders.void".into(), None, None, Some(false));
            assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 1);
            got
        };
        for (status, body) in [
            (
                401,
                r#"{"error":"Unauthorized: Missing Authorization header"}"#,
            ),
            (
                401,
                r#"{"error":"Your session has ended.","code":"SESSION_REVOKED"}"#,
            ),
            (401, "<html>Wi-Fi login</html>"),
            (403, "<html>Blocked</html>"),
            (429, "Too Many Requests"),
        ] {
            let got = ask(status, body);
            assert!(got.is_ok(), "{status} {body}: {got:?}");
        }
        let e = ask(
            429,
            r#"{"error":"Too many wrong PINs. Try again in 15 seconds.","code":"PIN_THROTTLED","retry_after_seconds":15}"#,
        )
        .unwrap_err();
        assert!(format!("{e:?}").contains("Try again in 15s"), "{e:?}");
    }

    /// A refused payment; `twice`: one that was taken a second time.
    fn dead_payment(core: &MadarCore, twice: bool) -> String {
        let id = uuid::Uuid::new_v4().to_string();
        let seq = core
            .store
            .enqueue(&crate::store::NewOutboxOp {
                id: id.clone(),
                op_type: "settle_open_ticket".into(),
                idempotency_key: id.clone(),
                payload: r#"{"request":{"total_amount":5000}}"#.into(),
                event_at: "2026-12-29T10:00:00Z".into(),
                ..Default::default()
            })
            .unwrap();
        core.store.mark_dead(seq, "refused").unwrap();
        if twice {
            core.store.kv_put(&format!("paid_twice:{id}"), "{}").unwrap();
        }
        id
    }

    /// Owner, 2026-12-30: a branch manager settles a double payment too. With
    /// their own login or their PIN at a cashier's till, offline; never a
    /// cashier or a waiter; and whoever was given `approvals.review` as before.
    #[test]
    fn who_settles_a_double_payment() {
        const SPOT: &str = "till.cash_spot_check";
        const REVIEW: &str = "approvals.review";
        // (role, rights, settles a double payment, throws a refused one away)
        let people: [(&str, &[&str], bool, bool); 5] = [
            ("org_admin", &[SPOT, REVIEW], true, true),
            ("branch_manager", &["orders.void", SPOT], true, false),
            ("custom", &[REVIEW], true, true),
            ("teller", &["orders.create", "payments.take"], false, false),
            ("waiter", &["orders.create"], false, false),
        ];
        let who = |n: usize| format!("00000000-0000-0000-0000-0000000000f{n}");
        let core = core();
        let bundled: Vec<_> = people
            .iter()
            .enumerate()
            .map(|(n, (role, ..))| {
                serde_json::json!({ "user_id": who(n), "name": role, "role": "teller",
                    "is_active": true, "offline_pin_hash": offline_hash(&format!("400{n}")) })
            })
            .collect();
        let bundle = serde_json::json!({ "org_id": "00000000-0000-0000-0000-0000000000aa",
            "generated_at": "2026-06-19T10:00:00Z", "lan_secret": "00", "tellers": bundled });
        core.store
            .kv_put(crate::session::BUNDLE_KEY, &bundle.to_string())
            .unwrap();
        for (n, (role, caps, ..)) in people.iter().enumerate() {
            let row = serde_json::json!({ "id": who(n), "user_id": who(n), "name": role,
                "role_kinds": [role], "is_active": true, "capabilities": caps, "is_owner": false });
            core.store
                .with_conn(|c| {
                    c.execute(
                        "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                        rusqlite::params![BRANCH, who(n), row.to_string()],
                    )?;
                    Ok(())
                })
                .unwrap();
        }
        for (n, (role, caps, twice, plain)) in people.into_iter().enumerate() {
            for (is_twice, may) in [(true, twice), (false, plain)] {
                let what = format!("{role}, twice {is_twice}");
                // Their PIN at a cashier's till.
                sign_in(&core, TELLER);
                let id = dead_payment(&core, is_twice);
                assert_eq!(core.decide_discard(id.clone()).outcome, "needs_approval");
                let given = core.approve_discard(id.clone(), format!("400{n}"));
                assert_eq!(given.is_ok(), may, "{what}, by PIN: {given:?}");
                assert_eq!(
                    core.discard_outbox_item(id, given.ok()).is_ok(),
                    may,
                    "{what}, by PIN"
                );
                // Their own login.
                sign_in_with(&core, &who(n), caps);
                let id = dead_payment(&core, is_twice);
                let asked = core.decide_discard(id.clone()).outcome;
                assert_eq!(asked == "allow", may, "{what}, own login");
                assert_eq!(core.discard_outbox_item(id, None).is_ok(), may, "{what}");
            }
        }
    }

    /// A payment that a manager said another till's card machine took: only who
    /// may say so takes that back, with no internet, by PIN or own login. Not a
    /// cashier, not who may throw other records away, and not a wrong PIN.
    #[test]
    fn who_takes_a_managers_word_back() {
        const CLOSE: &str = "till.force_close";
        const REVIEW: &str = "approvals.review";
        const SPOT: &str = "till.cash_spot_check";
        let people: [(&[&str], bool); 4] = [
            (&[CLOSE], true),
            (&[REVIEW], false),
            (&[REVIEW, SPOT, "orders.void"], false),
            (&["orders.create", "payments.take"], false),
        ];
        let who = |n: usize| format!("00000000-0000-0000-0000-0000000000f{n}");
        for (n, (caps, may)) in people.into_iter().enumerate() {
            let core = core();
            let bundle = serde_json::json!({ "org_id": "00000000-0000-0000-0000-0000000000aa",
                "generated_at": "2026-06-19T10:00:00Z", "lan_secret": "00",
                "tellers": [{ "user_id": who(n), "name": "Mona", "role": "teller",
                    "is_active": true, "offline_pin_hash": offline_hash("4711") }] });
            core.store
                .kv_put(crate::session::BUNDLE_KEY, &bundle.to_string())
                .unwrap();
            let row = serde_json::json!({ "id": who(n), "user_id": who(n), "name": "Mona",
                "role_kinds": ["custom"], "is_active": true, "capabilities": caps,
                "is_owner": false });
            core.store
                .with_conn(|c| {
                    c.execute(
                        "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                        rusqlite::params![BRANCH, who(n), row.to_string()],
                    )?;
                    Ok(())
                })
                .unwrap();
            sign_in(&core, TELLER);
            let id = "ticket:settle:claim";
            let seq = core
                .store
                .enqueue(&crate::store::NewOutboxOp {
                    id: id.into(),
                    op_type: "settle_open_ticket".into(),
                    idempotency_key: id.into(),
                    payload: r#"{"request":{"total_amount":5000},"card_reference":"0042"}"#.into(),
                    event_at: "2026-12-29T10:00:00Z".into(),
                    ..Default::default()
                })
                .unwrap();
            core.store.mark_dead(seq, "refused").unwrap();
            assert_eq!(core.decide_discard(id.into()).outcome, "needs_approval");
            // The cashier alone, and a PIN nobody has.
            assert!(core.discard_outbox_item(id.into(), None).is_err());
            assert!(core.approve_discard(id.into(), "9999".into()).is_err());
            let given = core.approve_discard(id.into(), "4711".into());
            assert_eq!(given.is_ok(), may, "{caps:?}, by PIN: {given:?}");
            if !may {
                // Their word for another kind of record is none for this one.
                for cap in [REVIEW, SPOT] {
                    let other = crate::trust_tests::approval(cap);
                    assert!(core.discard_outbox_item(id.into(), Some(other)).is_err());
                }
            }
            sign_in_with(&core, &who(n), caps);
            let asked = core.decide_discard(id.into()).outcome;
            assert_eq!(asked == "allow", may, "{caps:?}, own login");
            assert_eq!(core.discard_outbox_item(id.into(), None).is_ok(), may, "{caps:?}");
        }
    }

    /// The same online, for somebody whose one right is the old one.
    #[test]
    fn online_the_right_it_took_before_still_settles_a_double_payment() {
        let (url, asked) = fake_server(
            REVIEWS_ONLY,
            r#"{"user_id":"00000000-0000-0000-0000-0000000000c3","name":"Mona",
                "approval_id":"00000000-0000-0000-0000-0000000000d4","approval_token":"signed"}"#,
        );
        let core = core_at(url);
        a_manager_the_till_cannot_check(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        let id = dead_payment(&core, true);
        let given = core.approve_discard(id.clone(), "482913".into()).unwrap();
        assert_eq!(given.capability, "approvals.review");
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 2);
        assert!(core.discard_outbox_item(id, Some(given)).unwrap());
    }

    /// T8: throwing away a refused record is one act, and the server signs an
    /// approval only for a named one. Unnamed it answered 400, the till went by
    /// its own list, and an owner who never used this till was "not recognized".
    #[test]
    fn a_manager_new_to_this_till_lets_a_record_be_thrown_away() {
        let (url, _) = fake_server(
            WANTS_THE_ACT,
            r#"{"user_id":"00000000-0000-0000-0000-0000000000c3","name":"Mona",
                "approval_id":"00000000-0000-0000-0000-0000000000d4","approval_token":"signed"}"#,
        );
        let core = core_at(url);
        a_manager_the_till_cannot_check(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        let id = "00000000-0000-0000-0000-0000000000e5";
        let seq = core
            .store
            .enqueue(&crate::store::NewOutboxOp {
                id: id.into(),
                op_type: "cash_movement".into(),
                payload: r#"{"request":{"amount":5000}}"#.into(),
                event_at: "2026-12-29T10:00:00Z".into(),
                ..Default::default()
            })
            .unwrap();
        core.store.mark_dead(seq, "refused").unwrap();
        let record = core.discard_act(id).unwrap().expect("names the record");
        let given = core
            .approve_discard(id.into(), "482913".into())
            .expect("the server knows the manager");
        assert_eq!(given.approver_id, MANAGER);
        assert_eq!(given.token.as_deref(), Some("signed"));
        assert!(core.discard_outbox_item(id.into(), Some(given)).unwrap());
        // The owner's record is the one the approval was given for.
        let rows = core.store.list_active().unwrap();
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].op_type, "record_discard");
        assert!(rows[0].payload.contains(record.trim_start_matches("discard:")));
    }

    /// Offline nothing changes: the till's list is all there is, and nobody is
    /// called. It says that, not that the PIN is wrong.
    #[test]
    fn offline_an_unknown_pin_is_refused_without_calling_anyone() {
        let (url, asked) = fake_server(200, MONA_SAYS);
        let core = core_at(url);
        a_manager_the_till_cannot_check(&core);
        sign_in(&core, TELLER);
        let e = core
            .approve_act(
                "482913".into(),
                "orders.void".into(),
                None,
                None,
                Some(false),
            )
            .unwrap_err();
        assert!(
            matches!(&e, crate::error::CoreError::Unauthenticated { detail }
                if detail == crate::session::PIN_NOT_ON_THIS_TILL),
            "{e:?}"
        );
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 0);
    }

    /// A PIN the server does not know either is still "not recognized", and
    /// the server's word is not enough alone: who it names must hold the grant.
    #[test]
    fn the_server_refusing_or_naming_someone_without_the_grant_is_still_a_no() {
        let (url, asked) = fake_server(401, r#"{"error":"Invalid credentials"}"#);
        let core = core_at(url);
        a_manager_the_till_cannot_check(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        let e = core
            .approve_act(
                "000000".into(),
                "orders.void".into(),
                None,
                None,
                Some(false),
            )
            .unwrap_err();
        assert!(format!("{e:?}").contains("PIN not recognized"), "{e:?}");
        assert_eq!(asked.load(std::sync::atomic::Ordering::SeqCst), 1);

        // Named by the server, but this till holds no grants for them.
        let (url, _) = fake_server(
            200,
            r#"{"user_id":"00000000-0000-0000-0000-0000000000b2","name":"Badr"}"#,
        );
        let core = core_at(url);
        a_manager_the_till_cannot_check(&core);
        sign_in(&core, TELLER);
        go_online(&core, true);
        assert!(matches!(
            core.approve_act(
                "482913".into(),
                "orders.void".into(),
                None,
                None,
                Some(false)
            ),
            Err(crate::error::CoreError::Forbidden { .. })
        ));
    }

    #[test]
    fn a_teller_voiding_a_managers_sale_in_their_own_till_needs_a_manager() {
        let core = core();
        till_with_sale(&core, TELLER, MANAGER);
        sign_in(&core, TELLER);
        assert_eq!(core.order_facts(SALE).0, Some(false), "the manager rang it");
        let d = core.decide_order_act("orders.void".into(), SALE.into(), None);
        assert_eq!(d.outcome, "needs_approval", "{d:?}");
    }

    #[test]
    fn a_manager_voiding_their_own_sale_in_a_colleagues_till_is_own() {
        let core = core();
        till_with_sale(&core, COLLEAGUE, MANAGER);
        sign_in(&core, MANAGER);
        assert_eq!(
            core.order_facts(SALE).0,
            Some(true),
            "they rang it themselves"
        );
        let d = core.decide_order_act("orders.void".into(), SALE.into(), None);
        assert_eq!(d.outcome, "allow", "{d:?}");
    }
}
