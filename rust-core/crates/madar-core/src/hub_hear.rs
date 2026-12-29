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

    /// A guest the server deleted (erased, or merged into another) is blanked in
    /// this device's copy of the shop's log as well.
    pub(crate) fn hub_forget(&self, page: &madar_api::models::PullResponse) {
        let Some(hub) = self.hub_running() else {
            return;
        };
        for c in page.changes.as_deref().unwrap_or_default() {
            let gone = c.op == "delete" || c.data.is_null();
            if gone && c.r#type == crate::customer_sync::TYPE {
                if let Err(e) = hub.with(|r| r.forget(&c.id.to_string())) {
                    self.push_diag("warn", format!("hub: a guest is still in the log: {e}"));
                }
            }
        }
    }

    /// The hub stopped here: a copy with something left out must not be sent
    /// for the act. The others wait for the server as a relay's copy does.
    pub(crate) fn hub_drop_cut_copies(&self) {
        let Ok(kept) = self.store.kv_list_prefix(K_ACT) else {
            return;
        };
        if kept.is_empty() {
            return;
        }
        for row in self.store.pending().unwrap_or_default() {
            if self.hub_copy_of(&row).is_some_and(|(_, cut)| cut) {
                self.hub_end_copy(&row);
            }
        }
        for (key, _) in kept {
            let _ = self.store.kv_delete(&key);
        }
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
        "refund_order" => ("orders", "order.refunded"),
        "cash_movement" => ("orders", "till.cash_movement"),
        crate::order_flow::OP => ("orders", crate::order_flow::EVENT),
        "create_customer" => ("customers", "customer.created"),
        "update_customer" => ("customers", "customer.updated"),
        _ => return None,
    })
}
