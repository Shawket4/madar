//! People on a kitchen screen (owner, 2026-12-28).
//!
//! Nobody signs in on a kitchen screen: it signs itself in with its own key.
//! But a screen that stays in the shop may take over as the shop's main
//! device, and what a shop asks a manager for then has to be checked on it. So
//! the server gives such a screen, and no other, the people of its branch with
//! their PIN checks (the offline bundle, bound to this one device), and this
//! is all a caller needs of them.
//!
//! These never make anybody the signed-in person: the act is recorded for the
//! `actor` the caller names, who asked for it on their own device.

use madar_authz::{Cap, Request};

use crate::approvals::ApprovalView;
use crate::error::CoreError;
use crate::session;
use crate::MadarCore;

/// Whose PIN it was.
#[derive(Clone, Debug, PartialEq)]
pub struct PinPerson {
    pub id: String,
    pub name: String,
}

/// kv: what the person setting this device up said, sent with its code.
const K_STAYS_IN_SHOP: &str = "device:stays_in_shop";

impl MadarCore {
    /// Can this device check a PIN by itself? `false` on a kitchen screen the
    /// server keeps no people on (carried around, or nobody has said), and on
    /// a device that has not been told its people yet. A device that says
    /// `false` must not take over for the shop.
    pub fn holds_people(&self) -> bool {
        session::bundle_checks_a_pin(&self.store)
    }

    /// Whose PIN is this? The server decides while it answers; without it,
    /// this device's own list does, with the usual wait after wrong PINs.
    pub fn person_by_pin(&self, pin: &str) -> Result<PinPerson, CoreError> {
        self.whose_pin(pin.trim())
            .map(|(id, name)| PinPerson { id, name })
    }

    /// Somebody with the right types their PIN HERE for something `actor_id`
    /// asked for on another device. `act` names the one thing it is for
    /// (`ticket:<id>`, `line:<id>`, `till:<id>`…). Nobody approves their own.
    pub fn approve_for(
        &self,
        pin: &str,
        capability: &str,
        act: &str,
        actor_id: &str,
    ) -> Result<ApprovalView, CoreError> {
        let cap = Cap::from_key(capability).ok_or_else(|| CoreError::Validation {
            field: "capability".into(),
            detail: "unknown capability".into(),
        })?;
        if actor_id.trim().is_empty() || act.trim().is_empty() {
            return Err(CoreError::Validation {
                field: "approval".into(),
                detail: "who asked, and for what, must be named".into(),
            });
        }
        self.approve_request_on(
            pin.to_string(),
            &Request::of(cap),
            Some(actor_id),
            Some(act.to_string()),
        )
    }

    /// Ask for the branch's people again: a new hire, a changed PIN, or the
    /// dashboard saying this screen now stays, or no longer does (the list
    /// then comes back empty and replaces the old one). Quiet when offline.
    ///
    /// A server that no longer takes this screen's own key (removed from the
    /// branch) gets its people taken off it here and now, and the screen asks
    /// for a new session next, which is what sends it back to setup: its old
    /// one is only refused act by act, which looks like "not allowed".
    pub async fn refresh_people(&self) {
        let Some(snapshot) = self.current_session() else {
            return;
        };
        if self.device_credential().is_none() {
            return;
        }
        if let Some(org) = self.bundle_org(snapshot.org_id.clone()) {
            self.refresh_offline_bundle(&org, &snapshot).await;
            if session::bundle_refused(&self.store) {
                session::forget_everyone(&self.store);
                self.auth_paused
                    .store(true, std::sync::atomic::Ordering::Relaxed);
                return;
            }
            self.refresh_authz_snapshot().await;
        }
    }

    /// "Does this device stay in the shop?", answered while it is set up. Kept
    /// until its code is used, which carries it to the server.
    pub fn set_stays_in_shop(&self, stays: bool) -> Result<(), CoreError> {
        self.store
            .kv_put(K_STAYS_IN_SHOP, if stays { "1" } else { "0" })
    }

    /// The answer, or `None` when nobody was asked.
    pub fn stays_in_shop(&self) -> Option<bool> {
        let said = self.store.kv_get(K_STAYS_IN_SHOP).ok().flatten()?;
        Some(said == "1")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{SessionSnapshot, SessionState};
    use crate::MadarConfig;
    use std::sync::Arc;

    const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
    const SCREEN: &str = "00000000-0000-0000-0000-0000000000d1";
    const MANAGER: &str = "00000000-0000-0000-0000-0000000000c3";
    const WAITER: &str = "00000000-0000-0000-0000-0000000000a1";

    fn hash(pin: &str) -> String {
        use argon2::password_hash::{PasswordHasher, SaltString};
        let salt = SaltString::encode_b64(b"0123456789abcdef").unwrap();
        argon2::Argon2::default()
            .hash_password(pin.as_bytes(), &salt)
            .unwrap()
            .to_string()
    }

    /// A kitchen screen signed in by its own key, offline, whose bundle lists
    /// `people` (id, name, role, PIN).
    fn screen(people: &[(&str, &str, &str, Option<&str>)]) -> Arc<MadarCore> {
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: Some("kds/1.0.0".into()),
        })
        .unwrap();
        core.persist_and_set(SessionState {
            snapshot: SessionSnapshot {
                user_id: SCREEN.into(),
                display_name: "Grill screen".into(),
                role: "kitchen".into(),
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
            permissions: vec![],
            token: None,
            authz: None,
        });
        let tellers: Vec<_> = people
            .iter()
            .map(|(id, name, role, pin)| {
                serde_json::json!({ "user_id": id, "name": name, "role": role,
                    "is_active": true, "offline_pin_hash": pin.map(hash) })
            })
            .collect();
        core.store
            .kv_put(
                session::BUNDLE_KEY,
                &serde_json::json!({ "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-12-28T10:00:00Z", "lan_secret": "", "tellers": tellers })
                .to_string(),
            )
            .unwrap();
        for (id, name, role, _) in people {
            let caps: &[&str] = if *role == "branch_manager" {
                &["tickets.void", "pos.sign_in"]
            } else {
                &["pos.sign_in"]
            };
            let row = serde_json::json!({ "id": id, "user_id": id, "name": name, "role": role,
                "role_kinds": [role], "is_active": true, "capabilities": caps, "is_owner": false })
            .to_string();
            core.store
                .with_conn(|c| {
                    c.execute(
                        "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                        rusqlite::params![BRANCH, id, row],
                    )?;
                    Ok(())
                })
                .unwrap();
        }
        core
    }

    fn shop() -> Arc<MadarCore> {
        screen(&[
            (MANAGER, "Mona", "branch_manager", Some("1111")),
            (WAITER, "Ali", "waiter", Some("2222")),
        ])
    }

    #[test]
    fn a_manager_approves_on_the_kitchen_screen_with_no_internet() {
        let core = shop();
        assert!(core.holds_people());
        let who = core.person_by_pin(" 2222 ").unwrap();
        assert_eq!((who.id.as_str(), who.name.as_str()), (WAITER, "Ali"));
        let ok = core
            .approve_for("1111", "tickets.void", "ticket:t1", WAITER)
            .unwrap();
        assert_eq!(ok.approver_id, MANAGER);
        assert_eq!(ok.capability, "tickets.void");
        // The screen is still itself: nobody was signed in by a PIN.
        assert_eq!(core.current_session().unwrap().user_id, SCREEN);
    }

    #[test]
    fn a_wrong_pin_the_wrong_person_and_ones_own_are_refused() {
        let core = shop();
        let ask =
            |pin: &str, cap: &str, act: &str, actor: &str| core.approve_for(pin, cap, act, actor);
        assert!(ask("9999", "tickets.void", "ticket:t1", WAITER).is_err());
        assert!(
            ask("2222", "tickets.void", "ticket:t1", MANAGER).is_err(),
            "a waiter approves nothing"
        );
        assert!(
            ask("1111", "tickets.void", "ticket:t1", MANAGER).is_err(),
            "nobody approves their own"
        );
        assert!(ask("1111", "no.such.right", "ticket:t1", WAITER).is_err());
        assert!(ask("1111", "tickets.void", "", WAITER).is_err());
        assert!(ask("1111", "tickets.void", "ticket:t1", "").is_err());
        // Right afterwards the manager still can: a refusal locks nobody out.
        assert!(ask("1111", "tickets.void", "ticket:t1", WAITER).is_ok());
    }

    #[test]
    fn wrong_pins_again_and_again_make_the_screen_wait() {
        let core = shop();
        let mut last = String::new();
        for _ in 0..12 {
            last = format!("{:?}", core.person_by_pin("0000").unwrap_err());
        }
        assert!(!last.contains(session::PIN_NOT_RECOGNIZED), "{last}");
        assert!(
            core.person_by_pin("1111").is_err(),
            "not even the right one"
        );
    }

    #[test]
    fn a_screen_with_nobody_on_it_says_so() {
        // Carried, or never asked: the server sends the key of the network only.
        assert!(!screen(&[]).holds_people());
        // Listed, and none has a PIN this screen can check yet.
        assert!(!screen(&[(MANAGER, "Mona", "branch_manager", None)]).holds_people());
        // Never told anything.
        let core = shop();
        core.store.kv_delete(session::BUNDLE_KEY).unwrap();
        assert!(!core.holds_people());
        assert!(core.person_by_pin("1111").is_err());
        assert!(core
            .approve_for("1111", "tickets.void", "ticket:t1", WAITER)
            .is_err());
    }

    #[test]
    fn a_person_the_shop_removed_is_nobody_here() {
        let core = shop();
        session::forget_person(&core.store, MANAGER);
        assert!(core.holds_people(), "the others stay");
        assert!(core.person_by_pin("1111").is_err());
    }

    #[test]
    fn the_answer_is_kept_until_the_code_is_typed_and_can_be_changed() {
        let core = screen(&[]);
        assert_eq!(core.stays_in_shop(), None);
        core.set_stays_in_shop(true).unwrap();
        core.set_stays_in_shop(false).unwrap();
        assert_eq!(core.stays_in_shop(), Some(false));
    }
}
