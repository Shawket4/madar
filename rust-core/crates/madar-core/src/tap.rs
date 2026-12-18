//! Tap to identify at the till (NFC_TAP_SPEC_2026-12-01).
//!
//! A member taps an NFC stand on the counter; the server tells the till the
//! stand rings (`loyalty.tapped`, on the `loyalty` realtime topic), and the
//! teller must **accept or ignore** before anything more is added or rung up.
//! Accepting attaches that customer to the sale. It never earns: adding points
//! stays the press it always was.
//!
//! What lives here:
//!
//! - the taps waiting for an answer ([`TapStore`]), in memory only: a tap is
//!   worth ninety seconds, and one left over from before a restart is worth
//!   nothing;
//! - the rule that selling stops while one waits ([`MadarCore::tap_gate`],
//!   called by every add-to-cart and ring-up entry point, so a barcode scanner
//!   cannot add an item behind the question). A sale already being PAID is not
//!   interrupted: the gate is on adding and ringing up, not on taking payment,
//!   and the host shows the question once the payment is done;
//! - the teller's answer ([`MadarCore::accept_tap`], [`MadarCore::ignore_tap`]).
//!
//! How long a tap waits is madar-shared's (`madar_loyalty::tap`), the same copy
//! the server refuses a late answer by. Expiry is checked when a tap ARRIVES
//! too: the stream replays what a reconnecting till missed, and a replayed tap
//! may already be over.
//!
//! All of it is inert until a branch switches taps on: the till asks for the
//! `loyalty` topic only then ([`MadarCore::taps_on`],
//! `realtime::topics_for`), so with the switch off no tap ever arrives and the
//! gate is always open.
//!
//! No loyalty lookup is ever made because a tap arrived (the network rule: a
//! lookup is a person's action). The event carries what the question shows;
//! the server is asked only when the teller presses Accept or Ignore.

use madar_time::ext::*;
use std::sync::Mutex;

use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::{changes, MadarCore};

/// What a refused "add" or "ring up" carries while a tap waits; the host maps
/// it to `tap.answer_first` (see `coreDetailKeys`).
pub const ANSWER_FIRST: &str = "answer the customer's tap first";

/// The detail of an Accept with no connection; the host maps it to
/// `tap.accept_offline`.
pub const ACCEPT_OFFLINE: &str = "accepting a tap needs a connection";

/// The server's refusals of an answer, and the words each has.
pub const ANSWER_REFUSAL_CODES: [(&str, &str); 2] = [
    ("LOYALTY_TAP_EXPIRED", "tap.expired"),
    ("LOYALTY_TAP_ANSWERED", "tap.answered"),
];

/// One tap waiting for the teller, as the event carried it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct PendingTap {
    pub tap_id: String,
    pub stand_name: String,
    pub customer_id: String,
    pub name: String,
    pub phone_hint: String,
    pub mode: String,
    pub balance: i64,
    pub next_reward_cost: i64,
    pub rewards_ready: i64,
    /// Epoch milliseconds, the server's clock.
    pub created_at: i64,
}

/// `loyalty.tapped`, as the server sends it.
#[derive(Deserialize)]
struct TappedWire {
    tap_id: String,
    #[serde(default)]
    stand_name: String,
    created_at: String,
    member: MemberWire,
}

#[derive(Deserialize)]
struct MemberWire {
    customer_id: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    phone_hint: String,
    #[serde(default)]
    mode: String,
    #[serde(default)]
    balance: i64,
    #[serde(default)]
    next_reward_cost: i64,
    #[serde(default)]
    rewards_ready: i64,
}

impl PendingTap {
    /// A tap from its event. `None` for anything that does not read as one:
    /// the question is never shown on a guess.
    pub(crate) fn from_event(data: &str) -> Option<PendingTap> {
        let w: TappedWire = serde_json::from_str(data).ok()?;
        let created_at = madar_time::wire::parse_rfc3339(&w.created_at)?.unix_millis();
        (!w.tap_id.is_empty() && !w.member.customer_id.is_empty()).then_some(PendingTap {
            tap_id: w.tap_id,
            stand_name: w.stand_name,
            customer_id: w.member.customer_id,
            name: w.member.name,
            phone_hint: w.member.phone_hint,
            mode: w.member.mode,
            balance: w.member.balance,
            next_reward_cost: w.member.next_reward_cost,
            rewards_ready: w.member.rewards_ready,
            created_at,
        })
    }

    fn waiting(&self, now_ms: i64) -> bool {
        madar_loyalty::tap::is_waiting(self.created_at, false, now_ms)
    }
}

/// The taps waiting at this till, oldest first.
#[derive(Default)]
pub(crate) struct TapStore(Mutex<Vec<PendingTap>>);

impl TapStore {
    fn lock(&self) -> std::sync::MutexGuard<'_, Vec<PendingTap>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Keep a tap that just arrived, unless it is already over or already
    /// held. Returns whether the list changed.
    pub(crate) fn arrive(&self, tap: PendingTap, now_ms: i64) -> bool {
        if !tap.waiting(now_ms) {
            return false;
        }
        let mut taps = self.lock();
        if taps.iter().any(|t| t.tap_id == tap.tap_id) {
            return false;
        }
        taps.push(tap);
        taps.sort_by_key(|t| t.created_at);
        true
    }

    /// Drop one tap (answered here, or by another till). Returns it.
    pub(crate) fn take(&self, tap_id: &str) -> Option<PendingTap> {
        let mut taps = self.lock();
        let i = taps.iter().position(|t| t.tap_id == tap_id)?;
        Some(taps.remove(i))
    }

    /// The taps still waiting at `now_ms`, oldest first. Expired ones are
    /// dropped as a side effect: nothing sweeps them, reading does.
    pub(crate) fn waiting(&self, now_ms: i64) -> Vec<PendingTap> {
        let mut taps = self.lock();
        taps.retain(|t| t.waiting(now_ms));
        taps.clone()
    }

    pub(crate) fn clear(&self) {
        self.lock().clear();
    }
}

/// A tap as the question shows it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TapView {
    pub tap_id: String,
    /// The stand they tapped ("Counter"), for a branch with more than one.
    pub stand_name: String,
    pub customer_id: String,
    pub name: String,
    /// `•••• 4567`. The whole number never reaches the till with a tap.
    pub phone_hint: String,
    /// `points` or `visits`.
    pub mode: String,
    pub balance: i64,
    pub next_reward_cost: i64,
    /// Rewards the balance has already earned.
    pub rewards_ready: i64,
    /// Whole seconds until it stops waiting (at least 1 while it is listed).
    pub seconds_left: i64,
    /// How long ago the tap was MADE, in milliseconds, by this till's
    /// corrected clock (TILL-2). The host compares it with the moment the last
    /// sale was paid: a tap made while Charge was open belongs to that sale,
    /// one made after it is the next customer's.
    pub waited_ms: i64,
}

/// What accepting a tap gives the host: who to put on the sale.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TapAccepted {
    pub customer_id: String,
    /// The customer to put on the sale: the row from this till's own list
    /// when it holds one, else one made from the tap itself (their name, the
    /// phone hint, a member), for someone who joined so recently that the list
    /// has not caught up. Always present, so an accepted tap is always
    /// attached; `Option` only because an older core could send none.
    pub customer: Option<crate::customers::CustomerView>,
}

/// The words for an answer the server refused, from its `{error, code}` body,
/// as `(code, words)`.
fn answer_refusal_words(locale: &str, body: &str) -> Option<(String, String)> {
    let code = crate::net::extract_error_code(body)?;
    let (_, key) = ANSWER_REFUSAL_CODES.iter().find(|(c, _)| *c == code)?;
    Some((code, crate::i18n::tr(locale, key)))
}

impl MadarCore {
    /// Is tap to identify switched on at this till's branch? The feed's
    /// `branch_settings.loyalty_tap`; a server that does not send it, or no
    /// row yet, is off. Local; no network.
    pub fn taps_on(&self) -> bool {
        self.session_branch_id()
            .ok()
            .and_then(|b| crate::sync_pull::branch_setting(&self.store, &b, "loyalty_tap"))
            .and_then(|v| v.as_bool())
            .unwrap_or(false)
    }

    fn tap_now_ms(&self) -> i64 {
        self.corrected_now().unix_millis()
    }

    /// A realtime event on the `loyalty` topic. Returns whether it was one
    /// (the listener chain then stops: a tap is not a reason to pull, to
    /// alert, or to relay on the LAN).
    pub(crate) fn on_loyalty_event(&self, event_type: &str, data: &str) -> bool {
        let changed = match event_type {
            "loyalty.tapped" => PendingTap::from_event(data)
                .is_some_and(|tap| self.taps.arrive(tap, self.tap_now_ms())),
            "loyalty.tap_resolved" => serde_json::from_str::<serde_json::Value>(data)
                .ok()
                .and_then(|v| v.get("tap_id").and_then(|t| t.as_str()).map(str::to_string))
                .is_some_and(|id| self.taps.take(&id).is_some()),
            other => return other.starts_with("loyalty."),
        };
        if changed {
            self.store.emit_changes([changes::TAPS]);
        }
        true
    }

    /// The taps waiting for this till's answer, oldest first. The host shows
    /// the first and asks again each second (a tap's time runs out by itself).
    /// Local; no network.
    pub fn pending_taps(&self) -> Vec<TapView> {
        let now = self.tap_now_ms();
        self.taps
            .waiting(now)
            .into_iter()
            .map(|t| {
                let left_ms = madar_loyalty::tap::expires_at(t.created_at) - now;
                TapView {
                    seconds_left: (left_ms + 999).div_euclid(1000).max(1),
                    waited_ms: (now - t.created_at).max(0),
                    tap_id: t.tap_id,
                    stand_name: t.stand_name,
                    customer_id: t.customer_id,
                    name: t.name,
                    phone_hint: t.phone_hint,
                    mode: t.mode,
                    balance: t.balance,
                    next_reward_cost: t.next_reward_cost,
                    rewards_ready: t.rewards_ready,
                }
            })
            .collect()
    }

    /// Is a tap waiting? While one is, nothing is added and nothing is rung
    /// up. Local; no network.
    pub fn tap_blocks_selling(&self) -> bool {
        !self.taps.waiting(self.tap_now_ms()).is_empty()
    }

    /// Refuse to add or ring up while a tap waits for its answer.
    pub(crate) fn tap_gate(&self) -> Result<(), CoreError> {
        if self.tap_blocks_selling() {
            return Err(CoreError::Validation {
                field: "tap".into(),
                detail: ANSWER_FIRST.into(),
            });
        }
        Ok(())
    }

    /// Accept a tap: the server records it, every till shown it clears it, and
    /// the host puts the customer on the sale. Online only; a refusal
    /// (expired, or answered by another till) also clears it here, so the till
    /// is never left waiting on a tap nobody can answer.
    pub async fn accept_tap(&self, tap_id: String) -> Result<TapAccepted, CoreError> {
        use madar_api::apis::loyalty_api;
        if !self.can("loyalty.use".into()) {
            return Err(CoreError::Forbidden {
                resource: "loyalty".into(),
                action: "use".into(),
            });
        }
        let locale = self.current_locale();
        let offline = || CoreError::Validation {
            field: "tap".into(),
            detail: ACCEPT_OFFLINE.into(),
        };
        if !self.current_session().map(|s| s.online).unwrap_or(false) {
            return Err(offline());
        }
        match loyalty_api::accept_loyalty_tap(
            &self.api.config(),
            loyalty_api::AcceptLoyaltyTapParams { id: tap_id.clone() },
        )
        .await
        {
            Ok(answer) => {
                let tap = self.taps.take(&tap_id);
                if tap.is_some() {
                    self.store.emit_changes([changes::TAPS]);
                }
                let customer_id = answer.customer_id.to_string();
                let customer = match self.customer_for_member(customer_id.clone()).ok().flatten() {
                    Some(row) => row,
                    None => {
                        // Joined moments ago: this till's list has not heard of
                        // them yet. The sale still names them (the server
                        // knows the id), with what the tap itself said, and the
                        // list is brought up to date for the receipt and the
                        // history. The sale does not wait for it.
                        self.nudge_sync();
                        crate::customers::CustomerView {
                            id: customer_id.clone(),
                            name: tap.as_ref().map(|t| t.name.clone()).unwrap_or_default(),
                            phone: None,
                            phone_hint: tap
                                .as_ref()
                                .map(|t| t.phone_hint.clone())
                                .filter(|h| !h.is_empty()),
                            loyalty_customer_id: Some(customer_id.clone()),
                            pending: false,
                            is_member: true,
                            balance_label: None,
                            source: None,
                        }
                    }
                };
                Ok(TapAccepted {
                    customer_id,
                    customer: Some(customer),
                })
            }
            Err(e) => {
                if let madar_api::apis::Error::ResponseError(rc) = &e {
                    if let Some((code, words)) = answer_refusal_words(&locale, &rc.content) {
                        self.forget_tap(&tap_id);
                        return Err(CoreError::Server {
                            status: rc.status.as_u16(),
                            code,
                            detail: words,
                        });
                    }
                }
                match crate::net::map_api_error(e) {
                    CoreError::Offline { .. } | CoreError::Transient { .. } => Err(offline()),
                    other => Err(other),
                }
            }
        }
    }

    /// Ignore a tap. It leaves this till AT ONCE and always: the teller must
    /// never be stuck behind a question, connection or not. The server is told
    /// on a best-effort basis (so the other tills clear it too); untold, the
    /// tap simply runs out.
    pub async fn ignore_tap(&self, tap_id: String) -> Result<(), CoreError> {
        use madar_api::apis::loyalty_api;
        self.forget_tap(&tap_id);
        if self.current_session().map(|s| s.online).unwrap_or(false) {
            let _ = loyalty_api::ignore_loyalty_tap(
                &self.api.config(),
                loyalty_api::IgnoreLoyaltyTapParams { id: tap_id },
            )
            .await;
        }
        Ok(())
    }

    fn forget_tap(&self, tap_id: &str) {
        if self.taps.take(tap_id).is_some() {
            self.store.emit_changes([changes::TAPS]);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const START: i64 = 1_790_000_000_000;

    fn event(id: &str, created_ms: i64) -> String {
        let at = madar_time::wire::from_unix_millis(created_ms)
            .unwrap()
            .rfc3339();
        serde_json::json!({
            "tap_id": id, "stand_id": "s", "stand_name": "Counter",
            "created_at": at, "expires_at": at,
            "member": {
                "customer_id": "c-1", "name": "Mona Adel", "phone_hint": "•••• 4567",
                "mode": "visits", "balance": 3, "next_reward_cost": 5, "rewards_ready": 0
            }
        })
        .to_string()
    }

    fn tap(id: &str, created_ms: i64) -> PendingTap {
        PendingTap::from_event(&event(id, created_ms)).unwrap()
    }

    #[test]
    fn a_tap_reads_from_its_event_and_nothing_else_does() {
        let t = tap("t-1", START);
        assert_eq!(
            (t.tap_id.as_str(), t.customer_id.as_str(), t.name.as_str()),
            ("t-1", "c-1", "Mona Adel")
        );
        assert_eq!(
            (t.phone_hint.as_str(), t.mode.as_str(), t.balance),
            ("•••• 4567", "visits", 3)
        );
        assert_eq!(t.created_at, START);
        for bad in [
            "",
            "{}",
            "null",
            r#"{"tap_id":"x"}"#,
            r#"{"tap_id":"","created_at":"2026-12-01T00:00:00Z","member":{"customer_id":"c"}}"#,
        ] {
            assert!(PendingTap::from_event(bad).is_none(), "{bad}");
        }
        // A newer server's extra fields are ignored.
        let mut v: serde_json::Value = serde_json::from_str(&event("t-2", START)).unwrap();
        v["from_the_future"] = serde_json::json!({"x": 1});
        assert!(PendingTap::from_event(&v.to_string()).is_some());
    }

    #[test]
    fn taps_wait_oldest_first_once_each_and_run_out_by_themselves() {
        let store = TapStore::default();
        assert!(store.arrive(tap("b", START + 5_000), START + 5_000));
        assert!(
            store.arrive(tap("a", START), START + 5_000),
            "an older one that arrives late"
        );
        assert!(
            !store.arrive(tap("a", START), START + 5_000),
            "the same tap twice is one tap"
        );
        let ids = |now| {
            store
                .waiting(now)
                .into_iter()
                .map(|t| t.tap_id)
                .collect::<Vec<_>>()
        };
        assert_eq!(ids(START + 6_000), ["a", "b"]);
        // `a` runs out at ninety seconds; `b` five seconds later.
        assert_eq!(ids(START + 90_000), ["b"]);
        assert!(ids(START + 95_000).is_empty());
        // One that is already over when it arrives (a replayed event) is never held.
        assert!(!store.arrive(tap("old", START), START + 90_000));
        // An answer takes exactly its own.
        assert!(store.arrive(tap("c", START), START));
        assert!(store.take("nope").is_none());
        assert_eq!(store.take("c").map(|t| t.tap_id).as_deref(), Some("c"));
        assert!(store.take("c").is_none());
    }

    // ── With a core ─────────────────────────────────────────────────────────

    use crate::testkit::{self, Stub, StubResponse};
    use std::sync::Arc;

    fn now_ms() -> i64 {
        madar_time::OffsetDateTime::now_utc().unix_millis()
    }

    /// Put `fields` on the branch settings row the till pulled.
    fn feed(core: &MadarCore, fields: serde_json::Value) {
        let mut row = serde_json::json!({ "id": testkit::BRANCH });
        for (k, v) in fields.as_object().unwrap() {
            row[k] = v.clone();
        }
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('branch_settings',?1,?1,1,?2)",
                    rusqlite::params![testkit::BRANCH, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
    }

    fn grant(core: &MadarCore, caps: &[&str]) {
        if let Some(sess) = core.session.write().unwrap().as_mut() {
            sess.authz = Some(crate::session::AuthzGrants {
                capabilities: caps.iter().map(|c| c.to_string()).collect(),
                ..Default::default()
            });
        }
    }

    fn add(core: &MadarCore) -> Result<Vec<crate::cart::CartLineView>, CoreError> {
        core.cart_add(None, "item-1".into(), "Latte".into(), 5000)
    }

    fn refused_for_the_tap(r: Result<Vec<crate::cart::CartLineView>, CoreError>) -> bool {
        matches!(r, Err(CoreError::Validation { ref field, ref detail }) if field == "tap" && detail == ANSWER_FIRST)
    }

    /// The owner's rule: with the switch off, nothing is different. The till
    /// asks for the topics it always did, holds no tap, and never refuses an
    /// add, whatever arrives.
    #[tokio::test]
    async fn with_taps_off_the_till_is_exactly_as_before() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        let kind = core.work_kind();
        assert!(!core.taps_on(), "no row: off");
        assert_eq!(
            core.realtime_topics_now(),
            crate::realtime::topics_for_role(core.current_plan(), &kind)
        );
        assert!(!core.realtime_topics_now().iter().any(|t| t == "loyalty"));
        // A server that sends the field as off, and one that sends nothing.
        feed(
            &core,
            serde_json::json!({ "plan": "paid", "loyalty_tap": false }),
        );
        assert!(!core.taps_on());
        feed(&core, serde_json::json!({ "plan": "paid" }));
        assert!(!core.taps_on());
        assert!(core.pending_taps().is_empty());
        assert!(!core.tap_blocks_selling());
        assert!(add(&core).is_ok());

        // Free without the switch: no stream, as ever.
        feed(
            &core,
            serde_json::json!({ "plan": "free", "addons": ["loyalty"], "loyalty_tap": false }),
        );
        assert!(core.realtime_topics_now().is_empty());
    }

    /// Switched on, the till also asks for `loyalty`; a Free shop with Rewards
    /// asks for that alone, and without Rewards for nothing.
    #[tokio::test]
    async fn switching_taps_on_adds_the_one_topic() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        let kind = core.work_kind();
        feed(
            &core,
            serde_json::json!({ "plan": "paid", "loyalty_tap": true }),
        );
        assert!(core.taps_on());
        let mut want = crate::realtime::topics_for_role(madar_plan::Plan::Paid, &kind);
        want.push("loyalty".into());
        assert_eq!(core.realtime_topics_now(), want);

        feed(
            &core,
            serde_json::json!({ "plan": "free", "addons": ["loyalty"], "loyalty_tap": true }),
        );
        assert_eq!(
            core.realtime_topics_now(),
            ["loyalty"],
            "the one stream a Free shop holds"
        );
        feed(
            &core,
            serde_json::json!({ "plan": "free", "addons": [], "loyalty_tap": true }),
        );
        assert!(core.realtime_topics_now().is_empty(), "taps need loyalty");
    }

    /// A tap stops the till adding and ringing up until the teller answers.
    /// Ignoring always works, with no connection at all.
    #[tokio::test]
    async fn a_tap_blocks_selling_until_it_is_answered() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        assert!(add(&core).is_ok(), "one line before the tap");

        assert!(core.on_loyalty_event("loyalty.tapped", &event("t-1", now_ms())));
        let taps = core.pending_taps();
        assert_eq!(taps.len(), 1);
        assert_eq!(
            (taps[0].name.as_str(), taps[0].phone_hint.as_str()),
            ("Mona Adel", "•••• 4567")
        );
        assert_eq!(
            (
                taps[0].balance,
                taps[0].next_reward_cost,
                taps[0].stand_name.as_str()
            ),
            (3, 5, "Counter")
        );
        assert!(
            (88..=90).contains(&taps[0].seconds_left),
            "{}",
            taps[0].seconds_left
        );
        assert!(core.tap_blocks_selling());

        assert!(
            refused_for_the_tap(add(&core)),
            "no add behind the question"
        );
        assert!(
            refused_for_the_tap(core.cart_set_qty(None, "item-1".into(), 2)),
            "nor one more of a line"
        );
        assert!(
            refused_for_the_tap(core.cart_add_configured(
                None,
                "item-1".into(),
                None,
                vec![],
                vec![],
                1,
                None
            )),
            "nor a configured line (a scanner, the item sheet)"
        );
        // Taking a line off is never refused.
        assert!(core.cart_set_qty(None, "item-1".into(), 0).is_ok());

        // Ignored, offline: it leaves at once.
        core.ignore_tap("t-1".into()).await.unwrap();
        assert!(core.pending_taps().is_empty());
        assert!(add(&core).is_ok());
        // Ignoring one that is not there is not an error.
        core.ignore_tap("t-1".into()).await.unwrap();
    }

    /// A tap is worth ninety seconds. One that arrives already over (a
    /// replayed event) is never shown; one left unanswered frees the till by
    /// itself; another till's answer clears it here.
    #[tokio::test]
    async fn taps_run_out_and_another_tills_answer_clears_them() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        core.on_loyalty_event("loyalty.tapped", &event("old", now_ms() - 91_000));
        assert!(
            core.pending_taps().is_empty(),
            "already over when it arrived"
        );
        assert!(add(&core).is_ok());

        core.on_loyalty_event("loyalty.tapped", &event("late", now_ms() - 89_500));
        let taps = core.pending_taps();
        assert_eq!(taps.len(), 1);
        assert_eq!(
            taps[0].seconds_left, 1,
            "never shown as zero while it is listed"
        );
        // How long ago it was MADE rides along (TILL-2): the host tells a tap
        // made while a sale was being paid from the next customer's.
        assert!(
            (89_400..=90_000).contains(&taps[0].waited_ms),
            "{}",
            taps[0].waited_ms
        );
        tokio::time::sleep(std::time::Duration::from_millis(700)).await;
        assert!(core.pending_taps().is_empty(), "it ran out by itself");
        assert!(!core.tap_blocks_selling());

        // Two waiting, oldest first; the other till answers the first.
        core.on_loyalty_event("loyalty.tapped", &event("b", now_ms()));
        core.on_loyalty_event("loyalty.tapped", &event("a", now_ms() - 5_000));
        assert_eq!(
            core.pending_taps()
                .iter()
                .map(|t| t.tap_id.as_str())
                .collect::<Vec<_>>(),
            ["a", "b"]
        );
        assert!(core.on_loyalty_event(
            "loyalty.tap_resolved",
            r#"{"tap_id":"a","status":"accepted"}"#
        ));
        assert_eq!(
            core.pending_taps()
                .iter()
                .map(|t| t.tap_id.as_str())
                .collect::<Vec<_>>(),
            ["b"]
        );
        // Anything else on the topic is the core's to swallow; other topics are not.
        assert!(core.on_loyalty_event("loyalty.from_the_future", "{}"));
        assert!(!core.on_loyalty_event("ticket.fired", "{}"));
    }

    fn accept_stub(
        status: u16,
        body: &'static str,
    ) -> impl Fn(&testkit::SeenRequest) -> Option<StubResponse> + Send + Sync + 'static {
        move |r| {
            (r.method == "POST" && r.path.ends_with("/accept"))
                .then(|| StubResponse::text(status, body))
        }
    }

    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";

    /// Accepting asks the server once and hands back who to put on the sale,
    /// from this till's own list when it holds them. It never asks for a
    /// balance and never adds points.
    #[tokio::test]
    async fn accepting_hands_back_the_customer_and_frees_the_till() {
        let body: &'static str = Box::leak(
            format!(r#"{{"tap_id":"00000000-0000-0000-0000-0000000000f1","status":"accepted","customer_id":"{MONA}"}}"#)
                .into_boxed_str(),
        );
        let stub = Stub::start(accept_stub(200, body)).await;
        let core = testkit::online_core(&stub.base, "").await;
        core.set_online(true);
        grant(
            &core,
            &[
                "orders.create",
                "loyalty.use",
                "customers.attach",
                "customers.view",
            ],
        );
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('customer',?1,?2,5,?3)",
                    rusqlite::params![
                        MONA,
                        testkit::BRANCH,
                        serde_json::json!({"id": MONA, "name": "Mona Adel", "is_member": true, "loyalty_customer_id": MONA}).to_string()
                    ],
                )?;
                Ok(())
            })
            .unwrap();
        const TAP: &str = "00000000-0000-0000-0000-0000000000f1";
        core.on_loyalty_event("loyalty.tapped", &event(TAP, now_ms()));
        assert!(core.tap_blocks_selling());

        let got = core.accept_tap(TAP.into()).await.unwrap();
        assert_eq!(got.customer_id, MONA);
        assert_eq!(got.customer.map(|c| c.name).as_deref(), Some("Mona Adel"));
        assert!(!core.tap_blocks_selling());
        assert_eq!(
            stub.requests("/loyalty/taps/").len(),
            1,
            "one call: the answer"
        );
        assert!(
            stub.requests("/loyalty/lookup").is_empty(),
            "no lookup was made for a tap"
        );
        assert!(
            stub.requests("/loyalty/award").is_empty(),
            "accepting never adds points"
        );
        assert!(
            core.store.pending().unwrap().is_empty(),
            "and nothing is queued"
        );

        // A member who joined moments ago is not in this till's list yet: the
        // accepted tap still hands back someone to attach, made from the tap.
        core.store
            .with_conn(|c| Ok(c.execute("DELETE FROM sync_rows WHERE type='customer'", [])?))
            .unwrap();
        core.on_loyalty_event("loyalty.tapped", &event(TAP, now_ms()));
        let fresh = core
            .accept_tap(TAP.into())
            .await
            .unwrap()
            .customer
            .expect("always someone to attach");
        assert_eq!(
            (fresh.id.as_str(), fresh.name.as_str()),
            (MONA, "Mona Adel")
        );
        assert_eq!(fresh.phone_hint.as_deref(), Some("•••• 4567"));
        assert_eq!(fresh.loyalty_customer_id.as_deref(), Some(MONA));
        assert!(fresh.is_member && fresh.phone.is_none());

        // A teller who may not use loyalty cannot accept (but can always ignore).
        grant(&core, &["orders.create"]);
        core.on_loyalty_event("loyalty.tapped", &event("t-2", now_ms()));
        assert!(matches!(
            core.accept_tap("t-2".into()).await,
            Err(CoreError::Forbidden { .. })
        ));
        core.ignore_tap("t-2".into()).await.unwrap();
        assert!(!core.tap_blocks_selling());
    }

    /// A refusal from the server (the tap ran out there, or another till
    /// answered) is worded for the teller and clears the tap here. With no
    /// connection the tap stays, and Ignore is the way out.
    #[tokio::test]
    async fn a_refused_or_offline_accept_never_leaves_the_till_stuck() {
        for (code, key) in ANSWER_REFUSAL_CODES {
            let body: &'static str = Box::leak(
                format!(r#"{{"error":"Conflict: no","code":"{code}"}}"#).into_boxed_str(),
            );
            let stub = Stub::start(accept_stub(409, body)).await;
            let core = testkit::online_core(&stub.base, "").await;
            core.set_online(true);
            grant(&core, &["loyalty.use"]);
            core.on_loyalty_event("loyalty.tapped", &event("t-1", now_ms()));
            let err = core.accept_tap("t-1".into()).await.unwrap_err();
            assert!(
                matches!(&err, CoreError::Server { status: 409, code: c, detail } if c == code && *detail == crate::i18n::tr("en", key)),
                "{err:?}"
            );
            assert!(!core.tap_blocks_selling(), "{code}: the till is free");
            for locale in ["en", "ar"] {
                assert_ne!(crate::i18n::tr(locale, key), key, "{locale} {key}");
            }
        }

        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        grant(&core, &["loyalty.use"]);
        core.on_loyalty_event("loyalty.tapped", &event("t-1", now_ms()));
        let err = core.accept_tap("t-1".into()).await.unwrap_err();
        assert!(
            matches!(&err, CoreError::Validation { detail, .. } if detail == ACCEPT_OFFLINE),
            "{err:?}"
        );
        assert!(
            core.tap_blocks_selling(),
            "still asked: nothing was decided"
        );
        core.ignore_tap("t-1".into()).await.unwrap();
        assert!(!core.tap_blocks_selling());
        for key in [
            "tap.title",
            "tap.accept",
            "tap.ignore",
            "tap.answer_first",
            "tap.accept_offline",
            "tap.attached",
            "tap.rewards_ready",
            "tap.more_waiting",
        ] {
            for locale in ["en", "ar"] {
                assert_ne!(crate::i18n::tr(locale, key), key, "{locale} {key}");
            }
        }
    }

    /// A tap goes to this till's question and nowhere else: not the host's
    /// board, not a pull, not the LAN.
    #[tokio::test]
    async fn a_tap_never_reaches_the_board_a_pull_or_the_lan() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let stub = Stub::start(|_| None::<StubResponse>).await;
        let core = testkit::online_core(&stub.base, "").await;
        struct Host(Arc<AtomicUsize>);
        impl crate::realtime::EventListener for Host {
            fn on_event(&self, _: crate::realtime::RealtimeEvent) {
                self.0.fetch_add(1, Ordering::SeqCst);
            }
            fn on_connection_changed(&self, _: bool) {}
        }
        struct Silent;
        impl crate::realtime::RealtimePlayer for Silent {
            fn play_ping(&self) {}
            fn post_notification(&self, _: String, _: String, _: String) {}
            fn haptic(&self) {}
        }
        let seen = Arc::new(AtomicUsize::new(0));
        core.sim_install_listener(Arc::new(Host(seen.clone())), Arc::new(Silent));

        let tapped = crate::realtime::RealtimeEvent {
            event_type: "loyalty.tapped".into(),
            data: event("t-1", now_ms()),
        };
        core.sim_sse_frame("7", tapped).await;
        assert_eq!(core.pending_taps().len(), 1, "it reached the question");
        assert_eq!(seen.load(Ordering::SeqCst), 0, "and not the board");
        tokio::time::sleep(
            crate::scheduler::NUDGE_DEBOUNCE + std::time::Duration::from_millis(300),
        )
        .await;
        assert!(
            stub.requests("/sync/pull").is_empty(),
            "nor did it start a pull"
        );
        assert!(
            !crate::realtime::is_cloud_only("loyalty.tapped"),
            "never relayed on the LAN"
        );
        assert!(!crate::realtime::is_cloud_only("loyalty.tap_resolved"));

        // Every other event still goes through.
        core.sim_sse_frame(
            "8",
            crate::realtime::RealtimeEvent {
                event_type: "ticket.fired".into(),
                data: "{}".into(),
            },
        )
        .await;
        assert_eq!(seen.load(Ordering::SeqCst), 1);
    }

    /// Switching taps off at the branch drops any tap still waiting: the till
    /// can no longer hear its answer, so it must not go on asking.
    #[tokio::test]
    async fn switching_taps_off_frees_the_till() {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        feed(
            &core,
            serde_json::json!({ "plan": "paid", "loyalty_tap": true }),
        );
        core.note_realtime_plan(core.current_plan());
        core.on_loyalty_event("loyalty.tapped", &event("t-1", now_ms()));
        assert!(core.tap_blocks_selling());
        // Nothing moved: nothing is reconciled.
        core.reconcile_realtime();
        assert!(core.tap_blocks_selling());

        feed(
            &core,
            serde_json::json!({ "plan": "paid", "loyalty_tap": false }),
        );
        core.reconcile_realtime();
        assert!(!core.tap_blocks_selling());
        assert!(!core.realtime_topics_now().iter().any(|t| t == "loyalty"));
    }
}
