//! What people do on the shop's other devices, on this one's screens, where
//! the branch has a hub (phase A4). The shop's log brings it; from there it
//! goes the way a relay frame of today goes: a copy of the act stands beside
//! this device's own queue (`lan_mirror`), and the event moves the screens.
//!
//! The copy is never sent from here: the main device sends the act, and the
//! copy ends when the server has it or refused it (`hub_send.rs`).
//!
//! The old relay keeps finding devices (its beacon), and says and takes
//! nothing more: [`MadarCore::hub_tells`], and `LanBridge` in lib.rs.

use madar_hub::cloud::{HubAct, HubSaid};
use madar_hub_run::News;
use serde_json::{json, Value};

use crate::store::OutboxItem;
use crate::{hub_run, kds, lan_sync, mirror_id, LanBridge, MadarCore};

/// The act a copy stands for, by the copy's id, and whether something was left
/// out of it ([`HubAct::cut`]).
pub(crate) const K_ACT: &str = "hub:act:";
/// What the feed deleted while the hub did not run here, for its log.
pub(crate) const K_HEARD: &str = "hub:heard:";

impl MadarCore {
    /// Tell the shop's devices something nobody books. `false`: the branch has
    /// no hub, and the relay says it as it always did.
    pub(crate) fn hub_tells(&self, key: &str, topic: &str, event: &str, data: &str) -> bool {
        if !self.hub_on() {
            return false;
        }
        if let Some(hub) = self.hub_running() {
            let data = serde_json::from_str(data).unwrap_or(Value::Null);
            if let Err(why) = hub.with(|r| r.say(key, topic, event, data)) {
                self.push_diag("warn", format!("hub: {event} not told: {why:?}"));
            }
        }
        true
    }

    /// Show what the other devices did and said since the last time. Never
    /// called from inside the hub's rules.
    pub(crate) fn hub_hear(&self) {
        // One at a time, in order.
        let _one = self.hub_hearing();
        let news = self.hub_news();
        if news.is_empty() {
            return;
        }
        let Ok(branch) = self.lan_branch() else {
            return;
        };
        let bridge = LanBridge {
            listener: self.unified_listener.clone(),
            store: self.store.clone(),
            branch_id: branch,
            core: self.me.clone(),
        };
        for n in news {
            match n {
                News::Acts(acts) => {
                    for act in acts {
                        self.hub_show_act(&bridge, act);
                    }
                }
                News::Said(said) => {
                    for s in said {
                        self.hub_show_said(&bridge, s);
                    }
                }
                _ => {}
            }
        }
    }

    fn hub_show_said(&self, bridge: &LanBridge, said: HubSaid) {
        if [madar_hub::cloud::MAIL, madar_hub::cloud::MENDED.0].contains(&said.topic.as_str()) {
            // Between the main devices and the server: no screen's.
            return;
        }
        bridge.take(&lan_sync::LogEntry {
            key: said.key,
            topic: said.topic,
            event_type: said.event,
            data: said.data.to_string(),
            replay_op: None,
            origin: said.device.to_string(),
            sent_at_ms: said.at_ms,
        });
    }

    fn hub_show_act(&self, bridge: &LanBridge, act: HubAct) {
        let mut envelope = act.envelope;
        // A line goes by its round and place in the log, by the server's id here.
        if envelope["op"] == "void_ticket_line" {
            if let Some(item) = self.hub_item(&envelope) {
                envelope["item_id"] = item.into();
            }
        }
        let event = event_of(&envelope);
        // The latest tap on a dish stands: one that arrives late is no news,
        // and must not take the later one's copy.
        let tap = matches!(
            event,
            Some((_, "kitchen.item_bumped" | "kitchen.item_unbumped"))
        );
        if !tap {
            self.hub_keep_copy(bridge, &act.act, act.cut, &envelope);
        }
        let Some((topic, event)) = event else {
            return;
        };
        let data = match event {
            "kitchen.fired" => self.hub_kitchen_ticket(&envelope, act.at_ms),
            "kitchen.item_bumped" | "kitchen.item_unbumped" => {
                json!({ "item_id": envelope.get("item_id") }).to_string()
            }
            _ => "{}".into(),
        };
        let new = bridge.take(&lan_sync::LogEntry {
            key: lan_sync::op_key(&envelope).unwrap_or_else(|| act.act.clone()),
            topic: topic.into(),
            event_type: event.into(),
            data,
            // The copy stands already, whosever act it is: a device of the
            // shop brought it, not a frame anyone could write.
            replay_op: None,
            origin: act.device.to_string(),
            sent_at_ms: act.at_ms,
        });
        if tap && new {
            self.hub_keep_copy(bridge, &act.act, act.cut, &envelope);
        }
    }

    /// Told again after a restart, an act has its copy already.
    fn hub_keep_copy(&self, bridge: &LanBridge, act: &str, cut: bool, envelope: &Value) {
        let id = mirror_id(envelope);
        let key = format!("{K_ACT}{id}");
        let Ok(about) = serde_json::to_string(&(act, cut)) else {
            return;
        };
        if self.store.kv_get(&key).ok().flatten().as_deref() == Some(&about) {
            let rows = self.store.pending().unwrap_or_default();
            if rows.iter().any(|r| r.id == id) {
                return;
            }
        }
        // First, so that the copy is never taken for one to send.
        if self.store.kv_put(&key, &about).is_ok() {
            // Sent from here once the hub is off, it says which act it is.
            let mut envelope = envelope.clone();
            envelope["act"] = act.into();
            crate::mirror_replay_op_at(
                &self.store,
                &envelope.to_string(),
                Some(bridge.branch_id.clone()),
            );
        }
    }

    fn hub_kitchen_ticket(&self, envelope: &Value, at_ms: i64) -> String {
        let names = self
            .list_menu_items()
            .unwrap_or_default()
            .into_iter()
            .map(|m| (m.id, m.name))
            .collect();
        let at = envelope
            .get("occurred_at")
            .and_then(Value::as_str)
            .map(str::to_string)
            .or_else(|| madar_time::wire::from_unix_millis(at_ms).map(madar_time::wire::rfc3339))
            .unwrap_or_default();
        kds::projection_from_envelope(envelope, &names, &at, &self.projection_routing())
            .and_then(|t| serde_json::to_string(&t).ok())
            .unwrap_or_else(|| "{}".into())
    }

    /// The server's id of the line a `void_ticket_line` names by its place.
    fn hub_item(&self, envelope: &Value) -> Option<String> {
        let (ticket, line) = (
            envelope.get("ticket_id")?.as_str()?,
            envelope.get("item_id")?.as_str()?,
        );
        let row = self.hub_ticket_row(ticket)?;
        row.get("items")?.as_array()?.iter().find_map(|item| {
            let id = item.get("id")?.as_str()?;
            (hub_run::line_of(&row, id)?.as_str() == line).then(|| id.to_string())
        })
    }

    /// The act a copy stands for; `None` for a copy the old relay made.
    pub(crate) fn hub_copy_of(&self, row: &OutboxItem) -> Option<(String, bool)> {
        if row.op_type != "lan_mirror" {
            return None;
        }
        let about = self.store.kv_get(&format!("{K_ACT}{}", row.id)).ok()??;
        serde_json::from_str(&about).ok()
    }

    /// What a page of the feed says that the shop's log has to know: a guest the
    /// server deleted (erased, or merged into another) is blanked in this
    /// device's copy as well, and a bill it closed by itself (on the dashboard,
    /// or by an old till) is over. While the hub does not run here it is kept:
    /// the feed says each of them once.
    pub(crate) fn hub_heard_from_server(&self, page: &madar_api::models::PullResponse) {
        let known = || matches!(self.store.kv_get(hub_run::K_BRANCH), Ok(Some(_)));
        let hub = self.hub_running();
        let on = self.hub_on();
        if !on && !known() {
            return;
        }
        for c in page.changes.as_deref().unwrap_or_default() {
            // By what it says it is: a bill's deletion carries how it ended.
            if c.op != "delete" && !c.data.is_null() {
                continue;
            }
            let ours = match c.r#type.as_str() {
                crate::customer_sync::TYPE => true,
                "open_ticket" => on,
                _ => false,
            };
            if !ours {
                continue;
            }
            let id = c.id.to_string();
            let told = hub
                .as_ref()
                .is_some_and(|hub| self.hub_tell_log(hub, &c.r#type, &id, &c.data));
            if !told {
                let key = format!("{K_HEARD}{}:{id}", c.r#type);
                if let Err(e) = self.store.kv_put(&key, &c.data.to_string()) {
                    self.push_diag("warn", format!("hub: {} not kept: {e}", c.r#type));
                }
            }
        }
        // Tills it closed, and lines it took off a bill.
        self.hub_run_ensure();
        self.hub_read_feed();
    }

    /// What was heard while the hub did not run here.
    pub(crate) fn hub_heard_meanwhile(&self) {
        let Some(hub) = self.hub_running() else {
            return;
        };
        for (key, data) in self.store.kv_list_prefix(K_HEARD).unwrap_or_default() {
            let Some((ty, id)) = key[K_HEARD.len()..].split_once(':') else {
                continue;
            };
            let data = serde_json::from_str(&data).unwrap_or(Value::Null);
            if self.hub_tell_log(&hub, ty, id, &data) {
                let _ = self.store.kv_delete(&key);
            }
        }
    }

    /// `false`: not on the disk, so say it again later.
    fn hub_tell_log(&self, hub: &madar_hub_run::Shared, ty: &str, id: &str, data: &Value) -> bool {
        if ty == crate::customer_sync::TYPE {
            return match hub.with(|r| r.forget(id)) {
                Ok(()) => true,
                Err(e) => {
                    self.push_diag("warn", format!("hub: a guest is still in the log: {e}"));
                    false
                }
            };
        }
        // An older server says only that the bill is gone, and not how.
        if data.get("status").and_then(Value::as_str).is_none() {
            return true;
        }
        self.hub_follow();
        let name = data.get("client_key").and_then(Value::as_str).unwrap_or(id);
        let bill = madar_hub::BillId::new(name.to_lowercase());
        let rounds = data
            .get("rounds")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(|r| Some(madar_hub::RoundId::new(r.as_str()?.to_lowercase())))
            .collect();
        let at = ["settled_at", "voided_at"]
            .iter()
            .find_map(|k| madar_time::wire::parse_rfc3339(data.get(*k)?.as_str()?))
            .map_or_else(
                || self.corrected_now_ms(),
                |t| madar_time::wire::unix_millis(t.to_offset(madar_time::UtcOffset::UTC)),
            );
        let wrote = hub.with(|r| {
            // Only a bill the shop still takes for open.
            if !r.node().state().bill(&bill).is_some_and(|b| b.is_open()) {
                return Ok(());
            }
            r.record(vec![madar_hub::OpBody::BillEnded { bill, rounds, at }])
        });
        wrote.is_ok()
    }

    /// The hub stopped here: a copy with something left out must not be sent
    /// for the act. The others wait for the server as a relay's copy does, and
    /// keep the name of their act: thrown away meanwhile on the till it was done
    /// on, the act never gets there, and with the hub on again its copy goes too.
    pub(crate) fn hub_drop_cut_copies(&self) {
        let Ok(kept) = self.store.kv_list_prefix(K_ACT) else {
            return;
        };
        if kept.is_empty() {
            return;
        }
        let rows = self
            .store
            .list_active_of_types(&["lan_mirror"])
            .unwrap_or_default();
        let (cut, whole): (Vec<_>, Vec<_>) = rows
            .iter()
            .filter_map(|row| Some((row, self.hub_copy_of(row)?.1)))
            .partition(|(_, cut)| *cut);
        for (row, _) in cut {
            self.hub_end_copy(row);
        }
        for (key, _) in kept {
            let id = key.trim_start_matches(K_ACT);
            if !whole.iter().any(|(row, _)| row.id == id) {
                let _ = self.store.kv_delete(&key);
            }
        }
    }

    /// The act a copy stands for was refused: what it showed goes with it, and a
    /// sale is again as the server has it. Left as it was, a void somebody threw
    /// away kept the sale voided on every other till for good.
    pub(crate) fn hub_undo_copy(&self, row: &OutboxItem) -> Result<(), crate::CoreError> {
        self.store.with_tx_touch(|tx, touched| {
            tx.execute("DELETE FROM outbox WHERE seq=?1", [row.seq])?;
            if let (Some(ty), Some(key)) = (&row.entity_type, &row.entity_id) {
                if crate::ledger::is_ledger_type(ty) {
                    crate::ledger::local::discard(tx, ty, key)?;
                }
            }
            touched.extend(crate::changes::lan_mirror_tables(&crate::discard_op_of(
                &row.op_type,
                &row.payload,
            )));
            Ok(())
        })?;
        self.store.kv_delete(&format!("{K_ACT}{}", row.id))
    }

    /// Let go of a copy without sending it.
    pub(crate) fn hub_end_copy(&self, row: &OutboxItem) {
        let _ = self.store.mark_dead(row.seq, "");
        let _ = self.store.discard_dead(&row.id);
        let _ = self.store.kv_delete(&format!("{K_ACT}{}", row.id));
        self.store
            .emit_changes(crate::changes::lan_mirror_tables(&crate::discard_op_of(
                &row.op_type,
                &row.payload,
            )));
    }
}

/// What the screens are told of an act, as the relay names it. `None`: they
/// show it from the copy, or not at all, as today.
fn event_of(envelope: &Value) -> Option<(&'static str, &'static str)> {
    Some(match envelope.get("op")?.as_str()? {
        "fire_open_ticket" | "add_ticket_round" => ("kitchen", "kitchen.fired"),
        "bump_kitchen_item" => ("kitchen", "kitchen.item_bumped"),
        "unbump_kitchen_item" => ("kitchen", "kitchen.item_unbumped"),
        "settle_open_ticket" => ("tickets", "ticket.settled"),
        "void_open_ticket" => ("tickets", "ticket.voided"),
        "void_ticket_line" => ("tickets", "ticket.line_voided"),
        "create_order" => ("orders", "order.created"),
        "void_order" => ("orders", "order.voided"),
        crate::giveback::VOID_LINES => ("orders", "order.voided"),
        "refund_order" | crate::giveback::REFUND_SPLIT => ("orders", "order.refunded"),
        "cash_movement" | crate::giveback::PAY_OUT => ("orders", "till.cash_movement"),
        crate::order_flow::OP => ("orders", crate::order_flow::EVENT),
        "create_customer" => ("customers", "customer.created"),
        "update_customer" => ("customers", "customer.updated"),
        _ => return None,
    })
}
