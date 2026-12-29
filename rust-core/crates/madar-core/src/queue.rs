//! The device's queue across a teller switch (deferred feature 5).
//!
//! The queue is the work in progress a till holds that is not yet a sale: the
//! cart in hand (per context: the counter and each table) and every held
//! (parked) order in `held:mirror`.
//!
//! # Rules
//!
//! 1. **A teller switch keeps the counter queue.** A switch is the
//!    person-level sign-out ([`MadarCore::logout`], the PIN pad's "Sign out")
//!    followed by another person's PIN sign-in or offline unlock on the same
//!    device. The counter's cart in hand is PARKED as a held order under its
//!    author before the session goes (a cart that cannot be parked is left in
//!    place, still stamped with its author), and every held order stays in the
//!    mirror. The next person starts with an empty counter cart and the whole
//!    queue on the strip. No network: the park is the local mirror. Held orders
//!    also carry over from till to till; a till close warns about them first.
//! 2. **Ownership.** A held order keeps the person who started it
//!    (`created_by`), across re-parks by anyone. A cart resumed from a held
//!    order carries that author (`cart:owner`) until it is sold or parked
//!    again. An order with no recorded author (parked before this existed)
//!    reads as nobody's in particular and resumes like one's own.
//! 3. **Viewing** the queue is open to whoever is signed in: the strip lists
//!    every held order, and marks the ones someone else started with their
//!    name.
//! 4. **Resuming an order is never gated** (owner decision, 2026-09-19).
//!    A held order is shared state on the till, exactly like a table: whoever
//!    is signed in continues or settles it, whether they started it, another
//!    teller did, or a manager did. No capability, no manager PIN, no lock on
//!    the chip. The ONE condition is that somebody is signed in: with nobody
//!    on the till the act is refused outright (`approval.why_signed_out`), so
//!    an unattended device never hands out someone's parked order. This
//!    replaces the earlier `orders.held.resume_others` gate (capability 222,
//!    now retired). `started_by` is still recorded on the sale (rule 5) —
//!    that attribution is how a handover is traced.
//!    4a. **Tables are nobody's** either. A table's order is shared state: the
//!    open ticket, server-authoritative online and relayed over the LAN
//!    offline. Anyone holding the normal floor and order capabilities adds to
//!    it or settles it. A switch leaves nothing person-scoped on a table: an
//!    unsent table cart is emptied exactly as it was before this feature (the
//!    shared ticket holds what was sent). A parked order resumed onto a table
//!    is parked back on it, with whatever was added since the resume.
//! 8. **A till close warns first.** When held orders (or a counter cart) are
//!    still on the device, the close shows them (`close_preflight`: count,
//!    names, totals) before any count; the teller goes back to resolve them or
//!    closes anyway. Closing anyway parks the counter cart, leaves every held
//!    order parked for the next till, and records `held_orders_left_open` (+
//!    total) on the close, which the Z report shows.
//! 5. **Settling** a resumed order records BOTH people: the order is rung by
//!    the person signed in (`teller_id`, as always) and carries `started_by`
//!    (the author) plus the manager's approval, when one was needed, on the
//!    replay envelope. Both are additive: an older backend ignores them and an
//!    older queued payload still parses.
//! 6. **Discarding someone else's held order** follows `orders.void`: its
//!    `own` limit and its `max_age_minutes` (the order's age since it was
//!    started), with a manager's approval where the grant asks for one.
//!    Discarding one's own stays as free as it always was (no money moved).
//! 7. **Kept clean-state behaviour.** Reconfiguring the device (the org or
//!    branch switch, `start_reconfigure`) still wipes everything, the queue
//!    included. The till's open drawer is device state and stays, as before;
//!    the realtime stream, the bearer and the session are still torn down on
//!    every sign-out.
//! 9. **A claim never outlives its cart.** A resumed order IS the cart in
//!    hand, so the strip hides it. Emptying that cart — Clear, clearing every
//!    cart, a switch emptying a table cart, a sign-out resetting an emptied
//!    one — hands the claim back and the order returns to the strip as it was
//!    parked (emptying is never a discard; rule 6 still gates that). Firing
//!    the cart to the kitchen retires it (its lines are on the bill now) and
//!    checking it out completes it. At boot `held::repair_mirror` hands back
//!    any claim already stranded and drops copies of other tills' orders that
//!    builds before the device-local queue pulled in. The close warning lists
//!    a resumed counter order once, as the cart in hand.

use madar_authz::{Cap, Decision, Why};

use crate::approvals::{self, ActDecisionView, ApprovalView};
use crate::cart;
use crate::error::CoreError;
use crate::held;
use crate::MadarCore;

/// One order a till close would leave open.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HeldLeftOpenView {
    /// The held order's id; empty for a counter cart never parked.
    pub id: String,
    /// Its name, table, or "this order".
    pub label: String,
    /// Who started it, when that is someone other than the person closing.
    pub started_by_name: Option<String>,
    pub item_count: i64,
    pub total_minor: i64,
    /// The counter cart in hand (it is parked by the close).
    pub in_hand: bool,
}

/// What a till close warns about before it counts anything (rule 8).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ClosePreflightView {
    pub held_count: i64,
    pub held_total_minor: i64,
    pub held: Vec<HeldLeftOpenView>,
    /// Localized "{count} held orders are still open" and the explanation.
    pub title: String,
    pub body: String,
}

/// The capability discarding someone else's held order asks for.
pub(crate) const DISCARD_CAP: Cap = Cap::OrdersVoid;

/// `true` when a known author is not `me` (an unknown author is nobody's).
///
/// An EMPTY `me` is not an identity — it is "nobody is signed in" (`me()`
/// defaults when the session snapshot is absent: between a sign-out and the
/// next sign-in, or before a cached session is restored at boot). Comparing a
/// real author against it used to make EVERY parked order "someone else's",
/// which put a lock on the teller's own chip and asked a manager to approve
/// them resuming their own work. Nobody-in-particular can't be said to differ
/// from the author, so it never reports "other".
pub(crate) fn started_by_other(created_by: Option<&str>, me: &str) -> bool {
    if me.is_empty() {
        return false;
    }
    matches!(created_by, Some(a) if !a.is_empty() && a != me)
}

/// What a queue act is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum DraftAct {
    Resume,
    Discard,
}

impl DraftAct {
    pub(crate) fn parse(s: &str) -> Result<Self, CoreError> {
        match s {
            "resume" => Ok(Self::Resume),
            "discard" => Ok(Self::Discard),
            _ => Err(CoreError::Validation {
                field: "act".into(),
                detail: "unknown queue act".into(),
            }),
        }
    }

    /// The capability the act asks for, when it asks for one. Resuming asks
    /// for nothing (rule 4): a held order is shared state on the till.
    fn cap(self) -> Option<Cap> {
        match self {
            Self::Resume => None,
            Self::Discard => Some(DISCARD_CAP),
        }
    }

    fn key(self) -> &'static str {
        match self {
            Self::Resume => "resume",
            Self::Discard => "discard",
        }
    }
}

impl MadarCore {
    /// The signed-in person, or `("", "")` when nobody is. Callers that
    /// COMPARE identities must treat the empty id as "unknown", never as a
    /// user id — see [`started_by_other`] and [`MadarCore::signed_in`].
    fn me(&self) -> (String, String) {
        self.current_session()
            .map(|s| (s.user_id, s.display_name))
            .unwrap_or_default()
    }

    /// Is anyone signed in? A queue act belongs to the person doing it, so
    /// with nobody on the till there is nothing to decide.
    fn signed_in(&self) -> bool {
        !self.me().0.is_empty()
    }

    /// `(own, age_minutes)` for a held order: whether the signed-in person
    /// started it (unknown author counts as own) and how long ago.
    fn draft_facts(&self, id: &str) -> Result<(bool, Option<i64>), CoreError> {
        let draft = held::get(&self.store, id)?.ok_or_else(|| CoreError::Validation {
            field: "draft".into(),
            detail: "held order not found".into(),
        })?;
        let (me, _) = self.me();
        let own = !started_by_other(draft.created_by.as_deref(), &me);
        let age = madar_time::wire::parse_rfc3339(&draft.created_at)
            .map(|t| (self.corrected_now().unix_timestamp() - t.unix_timestamp()).max(0) / 60);
        Ok((own, age))
    }

    /// May the signed-in person `act` (`"resume"` | `"discard"`) on held order
    /// `id`? Allowed, needs a manager, or refused. Offline.
    pub fn decide_draft_act(&self, act: String, id: String) -> ActDecisionView {
        let locale = self.current_locale();
        let Ok(a) = DraftAct::parse(&act) else {
            return approvals::decision_view(&Decision::Deny(Why::UnknownCapability), &locale);
        };
        // Nobody is signed in: there is no "own" to measure against, and a
        // manager's PIN must not be able to open someone's parked order on a
        // till nobody is standing at. Refuse outright rather than prompt.
        if !self.signed_in() {
            return approvals::deny_because("approval.why_signed_out", &locale);
        }
        let (own, age) = match self.draft_facts(&id) {
            Ok(f) => f,
            Err(_) => return approvals::decision_view(&Decision::Deny(Why::NotHeld), &locale),
        };
        match a {
            // Rule 4: a held order is shared state on the till. Whoever is
            // signed in resumes it — their own, another teller's, a manager's,
            // on the counter or on a table. Nothing to decide.
            DraftAct::Resume => approvals::decision_view(&Decision::Allow, &locale),
            // One's own parked cart is discarded as freely as it ever was.
            DraftAct::Discard if own => approvals::decision_view(&Decision::Allow, &locale),
            DraftAct::Discard => {
                self.decide_act(DISCARD_CAP.key().to_string(), None, age, Some(false))
            }
        }
    }

    /// A manager approves a queue act on held order `id` with their PIN.
    pub fn approve_draft_act(
        &self,
        approver_pin: String,
        act: String,
        id: String,
    ) -> Result<ApprovalView, CoreError> {
        let a = DraftAct::parse(&act)?;
        let (own, age) = self.draft_facts(&id)?;
        // Rule 4: resuming needs nobody's approval, so there is no approval to
        // mint for it. Only discarding someone else's order still asks.
        let Some(cap) = a.cap() else {
            return Err(CoreError::Validation {
                field: "act".into(),
                detail: "resuming a held order needs no approval".into(),
            });
        };
        self.approve_act(approver_pin, cap.key().to_string(), None, age, Some(own))
    }

    /// Refuse a queue act the signed-in person may not do now. An approval
    /// passes a `needs_approval` only when it is for this act's capability
    /// and from someone else. `Ok(true)` when the approval was what let it through.
    pub(crate) fn gate_draft_act(
        &self,
        act: DraftAct,
        id: &str,
        approval: Option<&ApprovalView>,
    ) -> Result<bool, CoreError> {
        // A missing order refuses as missing, not as a permission.
        self.draft_facts(id)?;
        let key = act.cap().map(|c| c.key());
        let view = self.decide_draft_act(act.key().to_string(), id.to_string());
        let (me, _) = self.me();
        match (view.outcome.as_str(), approval) {
            ("allow", _) => Ok(false),
            ("needs_approval", Some(a))
                if Some(a.capability.as_str()) == key && a.approver_id != me =>
            {
                Ok(true)
            }
            _ => Err(CoreError::Forbidden {
                resource: "held_order".into(),
                action: view.reason,
            }),
        }
    }

    /// After a resume: the context's cart belongs to the held order's author,
    /// with the approval that let this person take it.
    pub(crate) fn adopt_draft_owner(
        &self,
        ctx: cart::Ctx<'_>,
        draft: &held::HeldWire,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        let owner = draft.created_by.as_ref().map(|u| cart::CartOwner {
            user_id: u.clone(),
            name: draft.created_by_name.clone().unwrap_or_default(),
            approval,
        });
        cart::set_owner(&self.store, ctx, owner.as_ref())
    }

    /// Who a context's cart belongs to: its recorded owner, else the person
    /// signed in now. `(user_id, name)`.
    pub(crate) fn cart_author(&self, ctx: cart::Ctx<'_>) -> (String, String) {
        cart::owner(&self.store, ctx)
            .ok()
            .flatten()
            .map(|o| (o.user_id, o.name))
            .unwrap_or_else(|| self.me())
    }

    /// For a sale: `(started_by, approval)` when the cart in `ctx` was started
    /// by someone other than the person ringing it.
    pub(crate) fn sale_started_by(
        &self,
        ctx: cart::Ctx<'_>,
    ) -> (Option<String>, Option<serde_json::Value>) {
        let (me, _) = self.me();
        match cart::owner(&self.store, ctx).ok().flatten() {
            // `started_by_other`, not `!=`: with nobody signed in there is no
            // "someone else" to name on the sale.
            Some(o) if started_by_other(Some(&o.user_id), &me) => (
                Some(o.user_id),
                o.approval.as_ref().map(approvals::approval_wire),
            ),
            _ => (None, None),
        }
    }

    /// Rule 1: park every context's non-empty cart under its author before the
    /// session goes. Best-effort per context; a cart that cannot be parked
    /// keeps its lines and is stamped with its author instead.
    pub(crate) fn park_queue_for_switch(&self) {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        // Tables first (rule 4a): nothing person-scoped survives on a table.
        let device = self.lan_device_id();
        for t in cart::table_contexts_with_lines(&self.store).unwrap_or_default() {
            // A held order resumed onto the table is parked back on it WITH
            // what was added since: handing the claim back restored the copy
            // parked before, and the lines added after the resume were lost.
            let resumed = cart::draft_in_hand(&self.store, Some(&t))
                .and_then(|d| held::get(&self.store, &d).ok().flatten())
                .filter(|h| {
                    h.status == "resumed" && h.claimed_by_device.as_deref() == Some(device.as_str())
                });
            if let Some(h) = resumed {
                let meta = cart::meta(&self.store, Some(&t)).unwrap_or_default();
                let parked = self.store.kv_atomic(|| {
                    self.hold_cart_on_table_locked(
                        Some(&t),
                        meta.name.clone(),
                        meta.draft_id.clone(),
                        meta.started_at.clone(),
                        h.table_id.clone().filter(|x| !x.is_empty()),
                    )
                });
                if parked.is_ok() {
                    continue;
                }
            }
            // A table cart from no held order is emptied, as it always was.
            self.release_draft_in(Some(&t));
            let _ = cart::clear(&self.store, Some(&t));
        }
        if cart::lines(&self.store, None)
            .map(|l| l.is_empty())
            .unwrap_or(true)
        {
            return;
        }
        let meta = cart::meta(&self.store, None).unwrap_or_default();
        // One commit, as at any park (see `hold_cart_on_table`).
        let parked = self.store.kv_atomic(|| {
            self.hold_cart_on_table_locked(
                None,
                meta.name.clone(),
                meta.draft_id.clone(),
                meta.started_at.clone(),
                None,
            )
        });
        if parked.is_err() && cart::owner(&self.store, None).ok().flatten().is_none() {
            let (user_id, name) = self.me();
            let _ = cart::set_owner(
                &self.store,
                None,
                Some(&cart::CartOwner {
                    user_id,
                    name,
                    approval: None,
                }),
            );
        }
    }

    /// Close preflight (rule 8): every held order still parked on this device,
    /// plus the counter cart in hand, with names and totals, for the warning a
    /// till close shows first. Local only.
    pub fn close_preflight(&self) -> ClosePreflightView {
        self.heal_queue();
        let locale = self.current_locale();
        let (me, _) = self.me();
        let this_order = crate::i18n::tr(&locale, "drafts.this_order");
        // The counter cart, when it holds lines, is listed below as the order
        // in hand. If it was resumed from a held order, that order is the same
        // order (its parked copy is stale): listing both counted it twice.
        let counter_lines = cart::lines(&self.store, None).unwrap_or_default();
        let in_hand_draft =
            cart::draft_in_hand(&self.store, None).filter(|_| !counter_lines.is_empty());
        let mut held: Vec<HeldLeftOpenView> = held::load_held(&self.store)
            .unwrap_or_default()
            .into_iter()
            .filter(|h| h.is_live())
            .filter(|h| in_hand_draft.as_deref() != Some(h.id.as_str()))
            .map(|h| {
                let (item_count, total_minor) = cart::payload_counts(&h.cart);
                let label = [Some(h.name.clone()), h.table_label.clone()]
                    .into_iter()
                    .flatten()
                    .find(|n| !n.trim().is_empty())
                    .unwrap_or_else(|| this_order.clone());
                HeldLeftOpenView {
                    id: h.id,
                    label,
                    started_by_name: h
                        .created_by_name
                        .filter(|_| started_by_other(h.created_by.as_deref(), &me)),
                    item_count,
                    total_minor,
                    in_hand: false,
                }
            })
            .collect();
        if !counter_lines.is_empty() {
            let lines = counter_lines;
            let meta = cart::meta(&self.store, None).unwrap_or_default();
            let (author, author_name) = self.cart_author(None);
            held.push(HeldLeftOpenView {
                id: meta.draft_id.clone().unwrap_or_default(),
                label: Some(meta.name)
                    .filter(|n| !n.trim().is_empty())
                    .unwrap_or_else(|| this_order.clone()),
                started_by_name: (author != me).then_some(author_name),
                item_count: lines.iter().map(|l| l.qty).sum(),
                total_minor: lines.iter().map(|l| l.line_total_minor).sum(),
                in_hand: true,
            });
        }
        let count = held.len() as i64;
        ClosePreflightView {
            held_count: count,
            held_total_minor: held.iter().map(|h| h.total_minor).sum(),
            title: crate::i18n::tr_count(&locale, "till.held_open_title", count)
                .replace("{count}", &count.to_string()),
            body: crate::i18n::tr(&locale, "till.held_open_body"),
            held,
        }
    }

    /// At a close the teller chose to make with work still parked: the counter
    /// cart is parked like at a switch, and what is left open is counted
    /// `(count, total_minor)` for the close record.
    pub(crate) fn leave_queue_for_next_till(&self) -> (i64, i64) {
        self.park_queue_for_switch();
        let p = self.close_preflight();
        (p.held_count, p.held_total_minor)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{AuthzGrants, PermissionEntry, SessionSnapshot, SessionState};
    use crate::{MadarConfig, MadarCore};
    use madar_authz::Limits;
    use std::sync::Arc;

    const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
    const ALI: &str = "00000000-0000-0000-0000-0000000000a1";
    const BADR: &str = "00000000-0000-0000-0000-0000000000b2";
    const MONA: &str = "00000000-0000-0000-0000-0000000000c3";

    fn hash(pin: &str) -> String {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        Argon2::default()
            .hash_password(pin.as_bytes(), &salt)
            .unwrap()
            .to_string()
    }

    /// A device with three people in its bundle: two tellers and a manager
    /// (PIN 9999) whose grants the feed carries.
    fn device() -> Arc<MadarCore> {
        device_at("")
    }

    /// The same device over a store on disk, so a test can boot it again.
    fn open_at(path: &str) -> Arc<MadarCore> {
        MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: path.into(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap()
    }

    fn device_at(path: &str) -> Arc<MadarCore> {
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: path.into(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        let person = |id: &str, name: &str, pin: &str| {
            serde_json::json!({ "user_id": id, "name": name, "role": "teller",
                "is_active": true, "offline_pin_hash": hash(pin) })
        };
        core.store
            .kv_put(
                crate::session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                    "tellers": [person(ALI, "Ali", "1111"), person(BADR, "Badr", "2222"),
                                person(MONA, "Mona", "9999")]
                })
                .to_string(),
            )
            .unwrap();
        let manager = serde_json::json!({"id": MONA, "user_id": MONA, "name": "Mona",
            "role": "branch_manager", "is_active": true,
            "capabilities": ["orders.create", "orders.void", "pos.sign_in"], "is_owner": false});
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                    rusqlite::params![BRANCH, MONA, manager.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
        core
    }

    /// The person on the till: `own`-limited on each key in `limited`.
    fn sign_in(core: &MadarCore, id: &str, name: &str, limited: &[&str]) {
        let caps = vec!["orders.create".to_string(), "orders.void".to_string()];
        let limits = limited
            .iter()
            .map(|k| {
                (
                    k.to_string(),
                    Limits {
                        own: true,
                        ..Default::default()
                    },
                )
            })
            .collect();
        core.persist_and_set(SessionState {
            snapshot: SessionSnapshot {
                user_id: id.into(),
                display_name: name.into(),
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
                capabilities: caps,
                ask_manager: vec![],
                limits,
                owner: false,
            }),
        });
    }

    fn put_line(core: &MadarCore, ctx: Option<&str>, name: &str) {
        cart::set_cart_payload(
            &core.store,
            ctx,
            &serde_json::json!({ "lines": [{ "item_id": format!("item-{name}"), "name": name,
                "unit_price_minor": 5000, "qty": 1, "addons": [], "optionals": [] }] }),
        )
        .unwrap();
    }

    fn park(core: &MadarCore, name: &str) -> String {
        put_line(core, None, name);
        core.hold_cart(None, name.into(), None, None).unwrap();
        core.list_drafts()
            .unwrap()
            .into_iter()
            .find(|d| d.name == name)
            .unwrap()
            .id
    }

    #[test]
    fn a_teller_switch_keeps_the_cart_in_hand_and_every_held_order() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        park(&core, "Parked");
        put_line(&core, None, "InHand");

        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &[]);

        assert!(
            core.cart_lines(None).unwrap().is_empty(),
            "Badr starts with an empty cart"
        );
        let drafts = core.list_drafts().unwrap();
        assert_eq!(drafts.len(), 2, "nothing discarded: {drafts:?}");
        for d in &drafts {
            assert!(d.by_other, "{} is Ali's", d.name);
            assert_eq!(d.created_by_name.as_deref(), Some("Ali"));
        }
        // Back to Ali: his own again.
        core.logout(false).unwrap();
        sign_in(&core, ALI, "Ali", &[]);
        assert!(core.list_drafts().unwrap().iter().all(|d| !d.by_other));
    }

    #[test]
    fn a_switch_leaves_nothing_person_scoped_on_a_table() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        put_line(&core, Some("t-1"), "Soup");
        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &[]);
        assert!(
            core.list_drafts().unwrap().is_empty(),
            "no parked copy of the table"
        );
        assert!(core.cart_lines(Some("t-1".into())).unwrap().is_empty());
        assert!(cart::owner(&core.store, Some("t-1")).unwrap().is_none());
        assert!(cart::table_contexts_with_lines(&core.store)
            .unwrap()
            .is_empty());
    }

    #[test]
    fn resuming_an_order_parked_on_a_table_is_never_gated_per_person() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        put_line(&core, None, "Soup");
        core.hold_cart(None, "Table".into(), None, None).unwrap();
        let id = core.list_drafts().unwrap()[0].id.clone();
        let mut list = held::load_held(&core.store).unwrap();
        list[0].table_id = Some("t-4".into());
        core.store
            .kv_put(held::K_HELD_MIRROR, &serde_json::to_string(&list).unwrap())
            .unwrap();
        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &[]);
        assert_eq!(
            core.decide_draft_act("resume".into(), id.clone()).outcome,
            "allow"
        );
        core.switch_to_draft(None, id, None, None)
            .expect("a table resumes without a manager");
    }

    #[test]
    fn a_teller_finishes_their_own_held_order_after_a_manager_used_the_till() {
        // The owner's report: a teller parks an order, a manager signs in on
        // the same till, the teller comes back — and must NOT be asked to
        // approve resuming their own work.
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Mine");

        core.logout(false).unwrap();
        sign_in(&core, MONA, "Mona", &[]);
        // The manager takes it, works on it, and parks it back: rule 2 keeps
        // Ali as the author through the round trip.
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        core.hold_cart(None, "Mine".into(), None, None).unwrap();
        let id = core.list_drafts().unwrap()[0].id.clone();

        core.logout(false).unwrap();
        sign_in(&core, ALI, "Ali", &[]);
        let drafts = core.list_drafts().unwrap();
        assert!(!drafts[0].by_other, "still Ali's own chip, no lock");
        let d = core.decide_draft_act("resume".into(), id.clone());
        assert_eq!(d.outcome, "allow", "no prompt on his own order: {d:?}");
        core.switch_to_draft(None, id, None, None)
            .expect("resumes with no approval");
        assert_eq!(
            core.sale_started_by(None),
            (None, None),
            "his own sale, nothing extra"
        );
    }

    #[test]
    fn a_manager_leaving_lines_behind_does_not_make_the_next_tellers_order_theirs() {
        // The manager's own lines park under the MANAGER when they sign out;
        // what the teller starts afterwards is the teller's.
        let core = device();
        sign_in(&core, MONA, "Mona", &[]);
        put_line(&core, None, "ManagerLines");
        core.logout(false).unwrap();
        sign_in(&core, ALI, "Ali", &[]);
        assert!(
            cart::owner(&core.store, None).unwrap().is_none(),
            "no stale owner left on the counter cart"
        );
        let id = park(&core, "AliOwn");
        let drafts = core.list_drafts().unwrap();
        let mine = drafts.iter().find(|d| d.name == "AliOwn").unwrap();
        assert!(!mine.by_other);
        assert_eq!(mine.created_by_name.as_deref(), Some("Ali"));
        assert_eq!(core.decide_draft_act("resume".into(), id).outcome, "allow");
        // The manager's leftovers are still the manager's.
        let theirs = drafts.iter().find(|d| d.name != "AliOwn").unwrap();
        assert!(theirs.by_other);
        assert_eq!(theirs.created_by_name.as_deref(), Some("Mona"));
    }

    #[test]
    fn with_nobody_signed_in_a_parked_order_is_refused_not_offered_to_a_manager() {
        // `me()` is ("", "") between sign-ins and before a cached session is
        // restored. An empty id is NOT an identity: it used to read as
        // "someone else", so every chip wore a lock and the teller's own
        // order asked for a manager's PIN. It must read as unknown, and the
        // act must be refused outright — a manager's PIN cannot open
        // someone's order on a till nobody is standing at.
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Mine");
        core.logout(false).unwrap();

        assert!(
            !core.list_drafts().unwrap()[0].by_other,
            "not 'someone else's'"
        );
        let d = core.decide_draft_act("resume".into(), id.clone());
        assert_eq!(d.outcome, "deny", "refused, never needs_approval: {d:?}");
        assert!(!d.reason.is_empty());
        // And no manager PIN gets past it: there is no approval to mint for a
        // resume any more, and switching is refused with or without one.
        let approval = core.approve_draft_act("9999".into(), "resume".into(), id.clone());
        assert!(
            approval.is_err(),
            "a resume mints no approval: {approval:?}"
        );
        let refused = core.switch_to_draft_approved(None, id, None, None, None);
        assert!(
            matches!(refused, Err(CoreError::Forbidden { .. })),
            "{refused:?}"
        );
    }

    #[test]
    fn an_unknown_viewer_never_claims_an_author_is_somebody_else() {
        assert!(
            !started_by_other(Some(ALI), ""),
            "nobody signed in: unknown, not other"
        );
        assert!(
            !started_by_other(None, ALI),
            "no author: nobody's in particular"
        );
        assert!(
            !started_by_other(Some(""), ALI),
            "an empty author is no author"
        );
        assert!(!started_by_other(Some(ALI), ALI), "his own");
        assert!(started_by_other(Some(ALI), BADR), "Badr looking at Ali's");
    }

    #[test]
    fn resuming_your_own_order_is_allowed() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Mine");
        assert_eq!(
            core.decide_draft_act("resume".into(), id.clone()).outcome,
            "allow"
        );
        let view = core.switch_to_draft(None, id, None, None).unwrap();
        assert_eq!(view.lines.len(), 1);
        assert_eq!(
            core.sale_started_by(None),
            (None, None),
            "one person: nothing extra on the sale"
        );
    }

    #[test]
    fn a_teller_resumes_another_tellers_order_with_no_prompt_and_names_the_author() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Ali's");
        core.logout(false).unwrap();
        // Badr holds nothing beyond selling: rule 4, no gate.
        sign_in(&core, BADR, "Badr", &[]);
        let d = core.decide_draft_act("resume".into(), id.clone());
        assert_eq!(d.outcome, "allow", "a held order is shared state: {d:?}");
        core.switch_to_draft(None, id, None, None)
            .expect("resumes with no approval");
        // The attribution survives: the sale still names who started it, and
        // carries no approval because none was needed.
        assert_eq!(core.sale_started_by(None), (Some(ALI.to_string()), None));
    }

    #[test]
    fn a_teller_resumes_a_managers_held_order_with_no_manager_pin() {
        // The owner's decision: "even if it's a manager's held order it
        // shouldn't require the manager's PIN to continue."
        let core = device();
        sign_in(&core, MONA, "Mona", &[]);
        let id = park(&core, "Mona's");
        core.logout(false).unwrap();
        sign_in(&core, ALI, "Ali", &[]);

        let drafts = core.list_drafts().unwrap();
        assert!(drafts[0].by_other, "still named as Mona's on the strip");
        assert_eq!(drafts[0].created_by_name.as_deref(), Some("Mona"));
        assert_eq!(
            core.decide_draft_act("resume".into(), id.clone()).outcome,
            "allow"
        );
        core.switch_to_draft(None, id.clone(), None, None)
            .expect("no PIN sheet");
        assert_eq!(core.sale_started_by(None), (Some(MONA.to_string()), None));
        // Minting an approval for it is refused: there is nothing to approve.
        assert!(core
            .approve_draft_act("9999".into(), "resume".into(), id)
            .is_err());
    }

    #[test]
    fn a_manager_resumes_a_tellers_order_with_no_prompt() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Ali's");
        core.logout(false).unwrap();
        sign_in(&core, MONA, "Mona", &[]);
        assert_eq!(
            core.decide_draft_act("resume".into(), id.clone()).outcome,
            "allow"
        );
        core.switch_to_draft(None, id, None, None).unwrap();
        assert_eq!(core.sale_started_by(None), (Some(ALI.to_string()), None));
    }

    #[test]
    fn a_stale_approval_passed_with_a_resume_is_dropped_not_carried() {
        // An older tablet (or an in-flight sheet) may still hand one over.
        // It must not end up on the sale envelope.
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Ali's");
        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &[]);
        let stale = core
            .approve_act("9999".into(), "orders.void".into(), None, None, Some(false))
            .expect("a real approval for another capability");
        core.switch_to_draft_approved(None, id, None, None, Some(stale))
            .unwrap();
        let (by, wire) = core.sale_started_by(None);
        assert_eq!(by.as_deref(), Some(ALI), "the author is still recorded");
        assert!(wire.is_none(), "no approval rides a resume any more");
    }

    #[test]
    fn the_sale_envelope_carries_both_people_and_old_payloads_still_parse() {
        let mut cmd = crate::checkout::CheckoutCommand {
            request: madar_api::models::CreateOrderRequest::new(
                uuid::Uuid::new_v4(),
                vec![],
                "Cash".into(),
                uuid::Uuid::new_v4(),
            ),
            device: None,
            started_by: Some(ALI.into()),
            approval: Some(
                serde_json::json!({"id": "a", "capability": "orders.create", "approver_id": MONA}),
            ),
        };
        let env = crate::checkout::order_envelope(&cmd, BADR, "dev");
        assert_eq!(env["teller_id"], BADR);
        assert_eq!(env["request"]["started_by"], ALI);
        assert_eq!(env["approval"]["approver_id"], MONA);

        cmd.started_by = None;
        cmd.approval = None;
        let old = serde_json::to_string(&cmd).unwrap();
        assert!(!old.contains("started_by") && !old.contains("approval"));
        let back: crate::checkout::CheckoutCommand = serde_json::from_str(&old).unwrap();
        assert!(back.started_by.is_none());
        let env = crate::checkout::order_envelope(&back, BADR, "dev");
        assert!(env["request"].get("started_by").is_none());
        assert!(env.get("approval").is_none());
    }

    #[test]
    fn discarding_someone_elses_order_follows_the_void_rules() {
        let core = device();
        sign_in(&core, ALI, "Ali", &["orders.void"]);
        let mine = park(&core, "Mine");
        assert_eq!(
            core.decide_draft_act("discard".into(), mine.clone())
                .outcome,
            "allow"
        );
        let theirs = park(&core, "Also mine");
        core.discard_draft(mine).unwrap();

        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &["orders.void"]);
        assert_eq!(
            core.decide_draft_act("discard".into(), theirs.clone())
                .outcome,
            "needs_approval"
        );
        assert!(matches!(
            core.discard_draft(theirs.clone()),
            Err(CoreError::Forbidden { .. })
        ));
        let approval = core
            .approve_draft_act("9999".into(), "discard".into(), theirs.clone())
            .unwrap();
        core.discard_draft_approved(theirs, Some(approval)).unwrap();
        assert!(core.list_drafts().unwrap().is_empty());
    }

    #[test]
    fn an_old_held_order_with_no_author_is_nobodys() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Old");
        let mut list = held::load_held(&core.store).unwrap();
        list[0].created_by = None;
        list[0].created_by_name = None;
        core.store
            .kv_put(held::K_HELD_MIRROR, &serde_json::to_string(&list).unwrap())
            .unwrap();
        // An entry written before the fields existed still parses.
        let raw = core.store.kv_get(held::K_HELD_MIRROR).unwrap().unwrap();
        assert!(!raw.contains("created_by"));
        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &["orders.void"]);
        assert!(!core.list_drafts().unwrap()[0].by_other);
        assert_eq!(core.decide_draft_act("discard".into(), id).outcome, "allow");
    }

    // ── a held order is never stranded by its own cart ──────────────────────

    fn status_of(core: &MadarCore, id: &str) -> String {
        held::get(&core.store, id).unwrap().unwrap().status
    }

    fn strip(core: &MadarCore) -> Vec<String> {
        core.list_drafts()
            .unwrap()
            .into_iter()
            .map(|d| d.name)
            .collect()
    }

    #[test]
    fn clearing_a_resumed_cart_puts_the_order_back_on_the_strip() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Window");
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        assert!(strip(&core).is_empty(), "in hand, so not on the strip");
        put_line(&core, None, "Extra");

        core.cart_clear(None).unwrap();

        assert_eq!(
            strip(&core),
            vec!["Window".to_string()],
            "back on the strip, not gone"
        );
        assert_eq!(status_of(&core, &id), "held");
        let d = &core.list_drafts().unwrap()[0];
        assert!(!d.locked_by_other);
        assert_eq!(
            d.item_count, 1,
            "as it was parked: the cleared lines were never parked"
        );
        // The strip and the close warning agree.
        assert_eq!(core.close_preflight().held_count, 1);
        core.switch_to_draft(None, id, None, None)
            .expect("and it resumes again");
    }

    #[test]
    fn clearing_every_cart_puts_each_resumed_order_back() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Counter");
        core.switch_to_draft(None, id.clone(), None, None).unwrap();

        core.cart_clear_all().unwrap();

        assert_eq!(status_of(&core, &id), "held");
        assert_eq!(strip(&core), vec!["Counter".to_string()]);
    }

    #[test]
    fn clearing_a_cart_that_came_from_no_held_order_touches_no_held_order() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Parked");
        put_line(&core, None, "Fresh");
        core.cart_clear(None).unwrap();
        assert_eq!(status_of(&core, &id), "held");
        assert_eq!(strip(&core), vec!["Parked".to_string()]);
    }

    #[test]
    fn a_switch_puts_an_order_resumed_onto_a_table_back_on_the_strip() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Table four");
        let mut list = held::load_held(&core.store).unwrap();
        list[0].table_id = Some("t-4".into());
        core.store
            .kv_put(held::K_HELD_MIRROR, &serde_json::to_string(&list).unwrap())
            .unwrap();
        let landed = core.switch_to_draft(None, id.clone(), None, None).unwrap();
        assert_eq!(
            landed.table_id.as_deref(),
            Some("t-4"),
            "into its own table's cart"
        );

        // Rule 4a empties the table cart at a switch; the order must survive it.
        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &[]);

        assert_eq!(status_of(&core, &id), "held");
        assert_eq!(strip(&core), vec!["Table four".to_string()]);
    }

    #[test]
    fn a_switch_after_emptying_a_resumed_cart_line_by_line_keeps_the_order() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Emptied");
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        cart::set_cart_payload(&core.store, None, &serde_json::json!({ "lines": [] })).unwrap();

        core.logout(false).unwrap();
        sign_in(&core, BADR, "Badr", &[]);

        assert_eq!(status_of(&core, &id), "held");
        assert_eq!(strip(&core), vec!["Emptied".to_string()]);
    }

    #[test]
    fn boot_repairs_a_mirror_left_by_older_builds() {
        let dir = std::env::temp_dir().join(format!("madar-held-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("core.db").to_string_lossy().to_string();
        let (me, orphan);
        {
            let core = device_at(&path);
            sign_in(&core, ALI, "Ali", &[]);
            me = core.lan_device_id();
            let own = park(&core, "Own");
            orphan = park(&core, "Orphan");
            let in_hand = park(&core, "In hand");
            core.switch_to_draft(None, in_hand, None, None).unwrap();
            let mut list = held::load_held(&core.store).unwrap();
            for h in list.iter_mut() {
                if h.id == orphan {
                    // Resumed here, then its cart emptied by a build that did
                    // not hand the claim back.
                    h.status = "resumed".into();
                    h.claimed_by_device = Some(me.clone());
                }
            }
            let template = list.iter().find(|h| h.id == own).unwrap().clone();
            let entry =
                |id: &str, name: &str, status: &str, device: Option<&str>, claim: Option<&str>| {
                    let mut e = template.clone();
                    e.id = id.into();
                    e.name = name.into();
                    e.status = status.into();
                    e.device_id = device.map(str::to_string);
                    e.claimed_by_device = claim.map(str::to_string);
                    e
                };
            list.push(entry(
                "x1",
                "Other till parked",
                "held",
                Some("dev-other"),
                None,
            ));
            list.push(entry(
                "x2",
                "Other till open",
                "resumed",
                Some("dev-other"),
                Some("dev-other"),
            ));
            list.push(entry(
                "x3",
                "Mine, taken by another",
                "resumed",
                Some(&me),
                Some("dev-other"),
            ));
            list.push(entry("x4", "Pre-sync draft", "held", None, None));
            core.store
                .kv_put(held::K_HELD_MIRROR, &serde_json::to_string(&list).unwrap())
                .unwrap();
        }

        let core = open_at(&path);
        assert_eq!(core.lan_device_id(), me, "the same device");
        sign_in(&core, ALI, "Ali", &[]);
        let mut names = strip(&core);
        names.sort();
        assert_eq!(
            names,
            vec!["Own".to_string(), "Pre-sync draft".to_string()],
            "other tills' copies gone; the orphan (close-only) cleared; the one in hand still in hand"
        );
        assert!(
            core.list_drafts()
                .unwrap()
                .iter()
                .all(|d| !d.locked_by_other),
            "no chip locked for ever"
        );
        assert_eq!(
            core.close_preflight().held_count,
            3,
            "the strip's two plus the one in hand"
        );
        assert_eq!(core.cart_lines(None).unwrap()[0].name, "In hand");
        assert_eq!(status_of(&core, &orphan), "discarded");
        // A second boot changes nothing.
        let before = core.store.kv_get(held::K_HELD_MIRROR).unwrap();
        drop(core);
        let core = open_at(&path);
        assert_eq!(core.store.kv_get(held::K_HELD_MIRROR).unwrap(), before);
        drop(core);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn firing_an_order_resumed_onto_a_table_retires_it_and_keeps_the_table() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let table = "00000000-0000-0000-0000-0000000000d4";
        let id = park(&core, "Booth");
        let mut list = held::load_held(&core.store).unwrap();
        list[0].table_id = Some(table.into());
        core.store
            .kv_put(held::K_HELD_MIRROR, &serde_json::to_string(&list).unwrap())
            .unwrap();
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        let releases = |core: &MadarCore| {
            core.store
                .pending()
                .unwrap()
                .into_iter()
                .filter(|o| o.op_type == "release_table")
                .count()
        };
        let before = releases(&core);

        core.fire_ticket(Some(table.into()), None, None, None, None, None)
            .await
            .unwrap();

        assert_eq!(
            status_of(&core, &id),
            "completed",
            "its lines are on the bill"
        );
        assert!(strip(&core).is_empty());
        assert_eq!(
            core.close_preflight().held_count,
            0,
            "no ghost at the close"
        );
        assert_eq!(
            releases(&core),
            before,
            "the ticket holds the table: nothing gives it back"
        );
    }

    #[test]
    fn the_close_warning_lists_a_resumed_counter_order_once_with_its_current_lines() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Resumed");
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        core.cart_add(None, "item-more".into(), "More".into(), 3000)
            .unwrap();
        let in_cart: i64 = core
            .cart_lines(None)
            .unwrap()
            .iter()
            .map(|l| l.line_total_minor)
            .sum();

        let p = core.close_preflight();

        assert_eq!(
            p.held_count, 1,
            "one order, not its parked copy and its cart: {:?}",
            p.held
        );
        assert!(p.held[0].in_hand);
        assert_eq!(p.held[0].id, id);
        assert_eq!(p.held_total_minor, in_cart, "what is in the cart now");
    }

    #[tokio::test]
    async fn checking_out_a_resumed_order_completes_it_with_the_sale() {
        let core = crate::testkit::offline_core("http://127.0.0.1:1", "").await;
        core.store
            .kv_put(
                crate::menu::K_PAYMENT_METHODS,
                r#"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}]"#,
            )
            .unwrap();
        core.cart_add(None, "c".into(), "Cookie".into(), 300)
            .unwrap();
        core.hold_cart(None, "Regular".into(), None, None).unwrap();
        let id = core.list_drafts().unwrap()[0].id.clone();
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        core.open_till(0, None).await.unwrap();

        core.checkout(
            None,
            crate::checkout::CheckoutInput {
                sold_by: None,
                serve_split: None,
                payment_method_id: "00000000-0000-0000-0000-0000000000e1".into(),
                amount_tendered_minor: 10_000,
                tip_minor: 0,
                tip_payment_method_id: None,
                customer_name: None,
                notes: None,
                splits: vec![],
                loyalty_customer_id: None,
                dine_in: false,
                customer_id: None,
                loyalty_redemptions: vec![],
            },
        )
        .await
        .unwrap();

        // Completed by the sale itself, so no crash before the host's
        // `complete_draft` can strand it — and the boot repair, which hands
        // stranded claims back, can never offer a sold order again.
        assert_eq!(status_of(&core, &id), "completed");
        let in_hand = cart::drafts_in_hand(&core.store).unwrap();
        let r = held::repair_mirror(&core.store, &core.lan_device_id(), &in_hand, "t9").unwrap();
        assert_eq!(r, held::MirrorRepair::default());
        assert!(strip(&core).is_empty());
        // The host's own call afterwards is a harmless no-op.
        core.complete_draft(id.clone(), None).unwrap();
        assert_eq!(status_of(&core, &id), "completed");
    }

    #[tokio::test]
    async fn a_stale_host_meta_cannot_unhook_a_resumed_order_from_its_sale() {
        let core = crate::testkit::offline_core("http://127.0.0.1:1", "").await;
        core.store
            .kv_put(
                crate::menu::K_PAYMENT_METHODS,
                r#"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}]"#,
            )
            .unwrap();
        core.cart_add(None, "c".into(), "Cookie".into(), 300)
            .unwrap();
        core.hold_cart(None, "Regular".into(), None, None).unwrap();
        let id = core.list_drafts().unwrap()[0].id.clone();
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        // The host's copy of the meta predates the resume (its reload was
        // skipped by a concurrent write) and it writes it back whole.
        let stale = cart::CartMeta {
            draft_id: None,
            ..core.cart_meta(None).unwrap()
        };
        core.cart_set_meta(None, stale).unwrap();
        assert_eq!(
            core.cart_meta(None).unwrap().draft_id.as_deref(),
            Some(id.as_str()),
            "the link is the core's"
        );
        core.open_till(0, None).await.unwrap();

        core.checkout(
            None,
            crate::checkout::CheckoutInput {
                sold_by: None,
                serve_split: None,
                payment_method_id: "00000000-0000-0000-0000-0000000000e1".into(),
                amount_tendered_minor: 10_000,
                tip_minor: 0,
                tip_payment_method_id: None,
                customer_name: None,
                notes: None,
                splits: vec![],
                loyalty_customer_id: None,
                dine_in: false,
                customer_id: None,
                loyalty_redemptions: vec![],
            },
        )
        .await
        .unwrap();

        // Completed by the sale itself, so no crash before the host's
        // `complete_draft` can strand it — and the boot repair, which hands
        // stranded claims back, can never offer a sold order again.
        assert_eq!(status_of(&core, &id), "completed");
        let in_hand = cart::drafts_in_hand(&core.store).unwrap();
        let r = held::repair_mirror(&core.store, &core.lan_device_id(), &in_hand, "t9").unwrap();
        assert_eq!(r, held::MirrorRepair::default());
        assert!(strip(&core).is_empty());
        // The host's own call afterwards is a harmless no-op.
        core.complete_draft(id.clone(), None).unwrap();
        assert_eq!(status_of(&core, &id), "completed");
    }

    /// What the till host does once the last line is gone (`cart_provider.dart`
    /// `_apply`): it forgets the order's identity, `draftId` included.
    fn host_forgets_the_emptied_cart(core: &MadarCore) {
        let meta = cart::CartMeta {
            name: String::new(),
            draft_id: None,
            started_at: None,
            ..core.cart_meta(None).unwrap()
        };
        core.cart_set_meta(None, meta).unwrap();
    }

    #[test]
    fn swiping_away_a_resumed_orders_last_line_puts_it_back_on_the_strip() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Window");
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        for l in core.cart_lines(None).unwrap() {
            core.cart_remove(None, l.key).unwrap();
        }
        host_forgets_the_emptied_cart(&core);

        assert_eq!(
            status_of(&core, &id),
            "held",
            "emptying is never a discard: the claim goes back"
        );
        assert_eq!(
            strip(&core),
            vec!["Window".to_string()],
            "the order is visible again"
        );
        assert_eq!(
            core.close_preflight().held_count,
            1,
            "and the close counts what the strip shows"
        );
        // The parked order holds the lines; an Undo would ring them a second time.
        assert!(
            core.cart_restore_removed(None).unwrap().is_empty(),
            "nothing to undo into a second copy"
        );
    }

    #[test]
    fn zeroing_a_resumed_orders_last_line_puts_it_back_on_the_strip() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let id = park(&core, "Bar");
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        for l in core.cart_lines(None).unwrap() {
            core.cart_set_qty(None, l.key, 0).unwrap();
        }

        assert_eq!(status_of(&core, &id), "held");
        assert_eq!(strip(&core), vec!["Bar".to_string()]);
        assert!(
            core.cart_meta(None).unwrap().draft_id.is_none(),
            "the empty cart no longer names it"
        );
    }

    #[test]
    fn orders_only_the_close_could_see_are_cleared_without_a_restart() {
        // A device already in the field: orders resumed here whose carts were
        // emptied by a build without the fix, the meta forgotten or not.
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let a = park(&core, "Forgotten");
        core.switch_to_draft(None, a.clone(), None, None).unwrap();
        cart::clear(&core.store, None).unwrap(); // lines and meta gone, claim kept
        let b = park(&core, "Still named");
        core.switch_to_draft(None, b.clone(), None, None).unwrap();
        cart::set_cart_payload(&core.store, None, &serde_json::json!([])).unwrap(); // lines gone, meta kept
        assert!(strip(&core).is_empty(), "both cleared");
        assert!(
            core.cart_meta(None).unwrap().draft_id.is_none(),
            "the empty cart names neither"
        );
        let kept = park(&core, "Parked");

        assert_eq!(strip(&core), vec!["Parked".to_string()]);
        assert_eq!(
            core.close_preflight().held_count,
            1,
            "the close shows what the strip shows"
        );
        assert_eq!(status_of(&core, &a), "discarded");
        assert_eq!(status_of(&core, &b), "discarded");
        assert_eq!(status_of(&core, &kept), "held");
    }

    // ── Orders a build with the bugs stranded, cleared by the next build ──

    const LATTE: &str = "00000000-0000-0000-0000-00000000f001";
    const CAKE: &str = "00000000-0000-0000-0000-00000000f002";
    const CASH: &str = "00000000-0000-0000-0000-0000000000e1";

    async fn till_core(path: &str) -> Arc<MadarCore> {
        let core = crate::testkit::offline_core("http://127.0.0.1:1", path).await;
        core.store
            .kv_put(
                crate::menu::K_PAYMENT_METHODS,
                &format!(
                    r#"[{{"id":"{CASH}","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}}]"#
                ),
            )
            .unwrap();
        core.open_till(0, None).await.unwrap();
        core
    }

    fn park_items(core: &MadarCore, name: &str, items: &[(&str, &str, i64)]) -> String {
        for (id, label, price) in items {
            core.cart_add(None, (*id).into(), (*label).into(), *price)
                .unwrap();
        }
        core.hold_cart(None, name.into(), None, None).unwrap();
        held::load_held(&core.store)
            .unwrap()
            .into_iter()
            .find(|h| h.name == name)
            .unwrap()
            .id
    }

    fn cash(tendered: i64) -> crate::checkout::CheckoutInput {
        crate::checkout::CheckoutInput {
            sold_by: None,
            serve_split: None,
            payment_method_id: CASH.into(),
            amount_tendered_minor: tendered,
            tip_minor: 0,
            tip_payment_method_id: None,
            customer_name: None,
            notes: None,
            splits: vec![],
            loyalty_customer_id: None,
            dine_in: false,
            customer_id: None,
            loyalty_redemptions: vec![],
        }
    }

    /// What the old host did to a resumed cart: wrote its stale meta, with no
    /// draft id, straight over the core's (`cart_set_meta` guards this now).
    fn old_host_unhooks(core: &MadarCore) {
        let meta = cart::CartMeta {
            draft_id: None,
            ..core.cart_meta(None).unwrap()
        };
        cart::set_meta(&core.store, None, &meta).unwrap();
    }

    fn releases(core: &MadarCore) -> Vec<String> {
        core.store
            .pending()
            .unwrap()
            .into_iter()
            .filter(|o| o.op_type == "release_table")
            .map(|o| o.payload)
            .collect()
    }

    /// The field report, end to end: a device running an older build holds
    /// orders only the till close can see (claimed here, in no cart) — one
    /// SOLD after the host unhooked it, one emptied away off its table — next
    /// to a parked order and one in hand. Installing the new build (its first
    /// boot) clears the two the close alone showed and touches nothing else.
    #[tokio::test]
    async fn a_new_build_clears_the_orders_only_the_close_could_see() {
        let dir = std::env::temp_dir().join(format!("madar-stranded-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("core.db").to_string_lossy().to_string();
        let table = "00000000-0000-0000-0000-0000000000d7";
        let (waiting, dropped, sold, in_hand);
        {
            let core = till_core(&path).await;
            waiting = park_items(&core, "Waiting", &[(LATTE, "Latte", 6500)]);
            // Emptied away: resumed onto its table, then that cart went
            // without the claim.
            dropped = park_items(&core, "Dropped", &[(CAKE, "Cake", 9000)]);
            let mut list = held::load_held(&core.store).unwrap();
            list.iter_mut().find(|h| h.id == dropped).unwrap().table_id = Some(table.into());
            core.store
                .kv_put(held::K_HELD_MIRROR, &serde_json::to_string(&list).unwrap())
                .unwrap();
            core.switch_to_draft(None, dropped.clone(), None, None)
                .unwrap();
            cart::clear(&core.store, Some(table)).unwrap();
            // Sold: resumed, unhooked by the host, a cake added, charged.
            sold = park_items(
                &core,
                "Sold",
                &[(LATTE, "Latte", 6500), (LATTE, "Latte", 6500)],
            );
            core.switch_to_draft(None, sold.clone(), None, None)
                .unwrap();
            old_host_unhooks(&core);
            core.cart_add(None, CAKE.into(), "Cake".into(), 9000)
                .unwrap();
            core.checkout(None, cash(50_000)).await.unwrap();
            assert_eq!(
                status_of(&core, &sold),
                "resumed",
                "the old build's ghost: sold, still claimed"
            );
            // In hand, legitimately.
            in_hand = park_items(&core, "In hand", &[(CAKE, "Cake", 9000)]);
            core.switch_to_draft(None, in_hand.clone(), None, None)
                .unwrap();
        }

        let core = open_at(&path); // the new build's first boot
        assert_eq!(status_of(&core, &sold), "discarded", "close-only: cleared");
        assert_eq!(
            status_of(&core, &dropped),
            "discarded",
            "close-only: cleared"
        );
        assert_eq!(
            status_of(&core, &waiting),
            "held",
            "a parked order is untouched"
        );
        assert_eq!(
            status_of(&core, &in_hand),
            "resumed",
            "the cart in hand is untouched"
        );
        assert_eq!(
            core.cart_lines(None).unwrap().len(),
            1,
            "and so are its lines"
        );
        assert_eq!(strip(&core), vec!["Waiting".to_string()]);
        let p = core.close_preflight();
        assert_eq!(
            p.held_count, 2,
            "Waiting and the cart in hand, nothing else: {:?}",
            p.held
        );
        assert!(p.held.iter().all(|h| h.id != sold && h.id != dropped));
        assert_eq!(
            releases(&core).len(),
            1,
            "the dropped order's table goes back"
        );
        assert!(releases(&core)[0].contains(table) && releases(&core)[0].contains("\"bus\":false"));
        let log: Vec<serde_json::Value> = serde_json::from_str(&core.held_cleanup_log()).unwrap();
        let mut cleared: Vec<&str> = log.iter().filter_map(|e| e["held_id"].as_str()).collect();
        cleared.sort();
        let mut want = vec![sold.as_str(), dropped.as_str()];
        want.sort();
        assert_eq!(cleared, want);
        assert!(log
            .iter()
            .all(|e| e["total_minor"].as_i64().unwrap_or(0) > 0));

        // A second boot changes nothing.
        let before = core.store.kv_get(held::K_HELD_MIRROR).unwrap();
        drop(core);
        let core = open_at(&path);
        assert_eq!(core.store.kv_get(held::K_HELD_MIRROR).unwrap(), before);
        assert_eq!(
            serde_json::from_str::<Vec<serde_json::Value>>(&core.held_cleanup_log())
                .unwrap()
                .len(),
            2
        );
        drop(core);
        let _ = std::fs::remove_dir_all(&dir);
    }

    // ── The host's copy of a cart never decides which held order it is ──

    fn lines_of(core: &MadarCore, id: &str) -> Vec<String> {
        let h = held::get(&core.store, id).unwrap().unwrap();
        h.cart["lines"]
            .as_array()
            .unwrap()
            .iter()
            .map(|l| l["name"].as_str().unwrap().to_string())
            .collect()
    }

    /// A stale host copy naming an order still parked on the strip used to
    /// write the cart over it: that order's lines were gone for good.
    #[test]
    fn parking_with_a_stale_draft_id_never_overwrites_a_parked_order() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let parked = park(&core, "Parked");
        put_line(&core, None, "New");

        core.hold_cart(None, "New".into(), Some(parked.clone()), None)
            .unwrap();

        assert_eq!(
            lines_of(&core, &parked),
            vec!["Parked".to_string()],
            "untouched"
        );
        let mut names = strip(&core);
        names.sort();
        assert_eq!(
            names,
            vec!["New".to_string(), "Parked".to_string()],
            "the new cart is its own order"
        );
    }

    /// Tapping a chip while the host still thinks the cart in hand is another
    /// order: the cart in hand is parked as what it really is.
    #[test]
    fn switching_with_a_stale_park_input_parks_the_cart_as_what_it_is() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let w = park(&core, "W");
        let x = park(&core, "X");
        let y = park(&core, "Y");
        core.switch_to_draft(None, w.clone(), None, None).unwrap();

        let stale = cart::HeldParkInput {
            name: "Y".into(),
            draft_id: Some(y.clone()),
            started_at: None,
        };
        core.switch_to_draft(None, x.clone(), Some(stale), None)
            .unwrap();

        assert_eq!(status_of(&core, &w), "held", "W parked back as W");
        assert_eq!(lines_of(&core, &w), vec!["W".to_string()]);
        assert_eq!(lines_of(&core, &y), vec!["Y".to_string()], "Y untouched");
        assert_eq!(status_of(&core, &x), "resumed");
        assert_eq!(core.cart_lines(None).unwrap()[0].name, "X");
    }

    /// The host's `complete_draft` after a charge names the order from its own
    /// copy. Given an order still parked, it used to close it unpaid.
    #[test]
    fn completing_an_order_that_is_not_open_here_does_nothing() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let parked = park(&core, "Unpaid");

        core.complete_draft(parked.clone(), None).unwrap();

        assert_eq!(
            status_of(&core, &parked),
            "held",
            "still parked, still on the strip"
        );
        assert_eq!(strip(&core), vec!["Unpaid".to_string()]);
        assert_eq!(core.close_preflight().held_count, 1);
    }

    /// The host passes the booking, the party's name and the covers from its
    /// copy of the meta, which can be stale or not loaded yet. Left out, they
    /// come from the meta the core keeps with the cart: a fire without the
    /// booking never linked or seated it (the table kept showing reserved).
    #[tokio::test]
    async fn a_fire_takes_what_the_host_left_out_from_the_carts_own_meta() {
        let core = device();
        sign_in(&core, ALI, "Ali", &[]);
        let table = "00000000-0000-0000-0000-0000000000d9";
        let booking = "00000000-0000-0000-0000-0000000000b9";
        put_line(&core, Some(table), "Mezze");
        let meta = cart::CartMeta {
            booking_id: Some(booking.into()),
            guest_name: Some("Nour".into()),
            covers: Some(4),
            ..core.cart_meta(Some(table.into())).unwrap()
        };
        core.cart_set_meta(Some(table.into()), meta).unwrap();

        core.fire_ticket(Some(table.into()), None, None, None, None, None)
            .await
            .unwrap();

        let fire = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == "open_ticket")
            .expect("the fire is queued");
        let v: serde_json::Value = serde_json::from_str(&fire.payload).unwrap();
        let text = v.to_string();
        assert!(text.contains(booking), "the booking rides the fire: {text}");
        assert!(text.contains("\"guest_count\":4"), "the covers: {text}");
        assert!(
            text.contains("\"customer_name\":\"Nour\""),
            "the party's name: {text}"
        );
    }
}
