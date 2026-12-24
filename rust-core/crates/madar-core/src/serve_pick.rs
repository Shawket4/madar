//! "Who's serving?" named at the handover, on the till (owner, 2026-12-09).
//!
//! On a branch whose rule is "at the handover" ([`crate::teller_pick::ServeAsk`])
//! the Charge sheet does not ask for counter sales or bills. The sale is
//! queued with nobody named, marked `serve_at_handover`, and carries its
//! "serve basis": the lines it will be credited over, each with the order-flow
//! unit whose handover names it (madar-money `serve::BasisLine`). The server
//! keeps the same basis (`orders.serve_basis`) and does the crediting
//! (MadarRust `orders::serve_pick`); this module is the till's side:
//!
//! - the basis a queued sale or settle carries ([`basis_of`]);
//! - the lines the handover sheet lists for one unit, or for a bill's close
//!   all ([`MadarCore::serve_lines_flow_unit`], [`MadarCore::serve_lines_flow_bill`]);
//! - the pick a tap carries ([`ServePickInput`] → madar-money `serve::PickWire`),
//!   refused before anything is queued when a split leaves a unit without a
//!   person;
//! - the local credit: the sale's own row re-credited from this device's
//!   queued picks with the same rule the server runs (`serve::at_handover`),
//!   so the till's "By person" is right at once, offline included. A unit this
//!   device has not picked (handed over elsewhere, or not yet) is whoever
//!   charged's until the server's row comes back.

use std::collections::BTreeMap;

use madar_money::serve;
use madar_money::Minor;
use serde_json::{json, Value};

use crate::error::CoreError;
use crate::serve_split::{ServeDraft, ServeLine};
use crate::MadarCore;

/// What the handover sheet answered.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ServePickInput {
    /// "Who charged": the sale is the signed-in person's who took the money.
    pub charger: bool,
    /// One person served everything this handover hands over.
    pub person: Option<String>,
    /// Split by item over the unit's lines ([`MadarCore::serve_lines_flow_unit`]).
    pub split: Option<ServeDraft>,
}

/// A split at the handover with units still without a person.
pub const PICK_NOT_WHOLE: &str = "give every item a person before handing it over";
/// A handover on a branch that asks, with nobody named.
pub const PICK_MISSING: &str = "pick who served this before handing it over";

/// The basis a sale named at the handover carries: one entry per line, in
/// the sale's line order, keyed as a pick names it (`key_of`), with its unit
/// (`unit_of`) and, for the till's own lists, its name.
pub(crate) fn basis_of(
    lines: &[ServeLine],
    key_of: impl Fn(usize, &ServeLine) -> String,
    unit_of: impl Fn(usize, &ServeLine) -> Option<String>,
) -> Value {
    Value::Array(
        lines
            .iter()
            .enumerate()
            .map(|(i, l)| {
                json!({
                    "key": key_of(i, l),
                    "unit": unit_of(i, l),
                    "item": Value::Null,
                    "quantity": l.qty,
                    "value": l.value_minor,
                    "name": l.name,
                    "size_label": l.size_label,
                })
            })
            .collect(),
    )
}

/// The basis lines as the rule reads them, from a row's `serve_basis`.
fn basis_lines(basis: &Value) -> Vec<serve::BasisLine> {
    basis
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|b| {
            Some(serve::BasisLine {
                key: b.get("key")?.as_str()?.to_string(),
                unit: b.get("unit").and_then(Value::as_str).map(str::to_string),
                quantity: b.get("quantity").and_then(Value::as_i64).unwrap_or(0),
                value: Minor::new(b.get("value").and_then(Value::as_i64).unwrap_or(0)),
            })
        })
        .collect()
}

/// The sheet's answer as the wire's pick, checked against the lines it was
/// made over. PURE.
pub(crate) fn pick_wire(
    pick: &ServePickInput,
    lines: &[ServeLine],
) -> Result<serve::PickWire, CoreError> {
    let refuse = |detail: &str| CoreError::Validation {
        field: "serve".into(),
        detail: detail.into(),
    };
    if pick.charger {
        return Ok(serve::Pick::Charger.wire());
    }
    if let Some(p) = pick
        .person
        .as_deref()
        .map(str::trim)
        .filter(|p| !p.is_empty())
    {
        return Ok(serve::Pick::Person(p.to_string()).wire());
    }
    let Some(draft) = &pick.split else {
        return Err(refuse(PICK_MISSING));
    };
    let split: Vec<serve::Line> = lines
        .iter()
        .map(|l| serve::Line {
            quantity: l.qty,
            value: Minor::new(l.value_minor),
            served_by: draft
                .lines
                .iter()
                .filter(|d| d.key == l.key)
                .flat_map(|d| d.served_by.iter())
                .filter(|s| s.units > 0)
                .map(|s| serve::Served {
                    person: s.user_id.clone(),
                    units: s.units,
                })
                .collect(),
        })
        .collect();
    if lines.is_empty() || serve::check(&split).is_err() {
        return Err(refuse(PICK_NOT_WHOLE));
    }
    let people = serve::people(&split);
    if let [one] = people.as_slice() {
        return Ok(serve::Pick::Person(one.person.clone()).wire());
    }
    Ok(serve::Pick::Lines(
        lines
            .iter()
            .zip(split)
            .map(|(l, s)| serve::PickLine {
                key: l.key.clone(),
                served_by: s.served_by,
            })
            .collect(),
    )
    .wire())
}

/// One local tap that named (or un-named) a unit.
pub(crate) struct LocalPick {
    pub at: i64,
    pub id: String,
    /// The unit it names, or the bill (close all).
    pub unit_id: Option<String>,
    pub track_token: Option<String>,
    /// `None` on an undo.
    pub pick: Option<serve::Pick>,
}

/// The pick that stands on `unit` (its bill `token`) from this device's
/// taps: the last hand over or close all, unless an undo came after it.
/// `None` when no tap here covers the unit at all.
pub(crate) fn standing(
    taps: &[LocalPick],
    unit: &str,
    token: Option<&str>,
) -> Option<Option<serve::Pick>> {
    let mut covering: Vec<&LocalPick> = taps
        .iter()
        .filter(|t| match (&t.unit_id, &t.track_token) {
            (Some(u), _) => u == unit,
            (None, Some(tok)) => Some(tok.as_str()) == token,
            _ => false,
        })
        .collect();
    covering.sort_by(|a, b| (a.at, a.id.as_str()).cmp(&(b.at, b.id.as_str())));
    // Closing the whole bill leaves a round somebody already handed over with
    // them, as the server does (`madar_flow::flow`).
    covering
        .into_iter()
        .fold(None, |stands: Option<&LocalPick>, t| match stands {
            Some(s) if s.pick.is_some() && t.unit_id.is_none() && t.pick.is_some() => Some(s),
            _ => Some(t),
        })
        .map(|t| t.pick.clone())
}

/// The credit a row's basis gets from `picks` (by unit): `sold_by` and the
/// shares JSON (each with the person's name), or nobody when no unit has a
/// pick. Names come from `name_of`. PURE.
pub(crate) fn credit(
    basis: &Value,
    picks: &BTreeMap<String, serve::Pick>,
    charger: &str,
    figures: &serve::Figures,
    allowed: &dyn Fn(&str) -> bool,
    name_of: &dyn Fn(&str) -> Option<String>,
) -> (Option<String>, Option<Value>) {
    if picks.is_empty() {
        return (None, None);
    }
    let lines = serve::at_handover(&basis_lines(basis), picks, allowed, charger);
    let people = serve::people(&lines);
    match people.as_slice() {
        [] => (None, None),
        [one] => (Some(one.person.clone()), None),
        _ => {
            let shares: Vec<Value> = serve::shares(&people, figures, &[])
                .into_iter()
                .map(|s| {
                    let mut v = serde_json::to_value(&s).unwrap_or(Value::Null);
                    if let Some(m) = v.as_object_mut() {
                        m.insert("name".into(), json!(name_of(&s.person)));
                    }
                    v
                })
                .collect();
            (
                serve::lead(&people).map(|p| p.person.clone()),
                Some(Value::Array(shares)),
            )
        }
    }
}

impl MadarCore {
    /// The lines the handover sheet lists for one unit: a counter sale's (its
    /// basis), or one round's lines on its bill. Empty when this device holds
    /// none. Local rows only.
    pub fn serve_lines_flow_unit(&self, unit_id: String) -> Vec<ServeLine> {
        let Some(u) = self.flow_unit(&unit_id) else {
            return Vec::new();
        };
        match u.kind {
            madar_flow::flow::Kind::Counter => u
                .order_id
                .as_deref()
                .and_then(|id| self.order_raw(id))
                .map(|raw| {
                    basis_serve_lines(
                        raw.get("serve_basis").unwrap_or(&Value::Null),
                        raw.get("items").unwrap_or(&Value::Null),
                    )
                })
                .unwrap_or_default(),
            madar_flow::flow::Kind::Round => self.round_serve_lines(&u),
            madar_flow::flow::Kind::Online => Vec::new(),
        }
    }

    /// The lines a bill's "close all" names people over: every round of the
    /// bill still open. Local rows only.
    pub fn serve_lines_flow_bill(&self, track_token: String) -> Vec<ServeLine> {
        self.flow_units()
            .iter()
            .filter(|u| {
                u.kind == madar_flow::flow::Kind::Round
                    && u.state.step.is_open()
                    && u.track_token.as_deref() == Some(track_token.as_str())
            })
            .flat_map(|u| self.round_serve_lines(u))
            .collect()
    }

    /// One round's live lines on its bill.
    fn round_serve_lines(&self, u: &crate::order_flow::Unit) -> Vec<ServeLine> {
        let Some(ticket) = u.open_ticket_id.as_deref() else {
            return Vec::new();
        };
        let Some(round) = u.round_number else {
            return Vec::new();
        };
        let server = self.store.id_map_get("open_ticket", ticket).ok().flatten();
        let bills = self.overlay_bills(&self.bill_source()).unwrap_or_default();
        let Some(bill) = bills
            .iter()
            .find(|t| t.id == ticket || Some(t.id.as_str()) == server.as_deref())
        else {
            return Vec::new();
        };
        let lines: Vec<crate::tickets::TicketLineView> = bill
            .lines
            .iter()
            .filter(|l| l.round_number == round)
            .cloned()
            .collect();
        crate::serve_split::ticket_serve_lines(&lines)
    }

    /// A sale's local row (by its local key or server id).
    pub(crate) fn order_raw(&self, id: &str) -> Option<Value> {
        self.store
            .with_conn(|c| {
                let Some(key) = crate::ledger::order_key_for(c, id)? else {
                    return Ok(None);
                };
                crate::ledger::local::stored_raw(c, crate::ledger::T_ORDER, &key)
            })
            .ok()
            .flatten()
    }

    /// The bill's round units by round number, for a settle's basis.
    pub(crate) fn round_units_of_ticket(&self, ticket_id: &str) -> BTreeMap<i32, String> {
        let server = self
            .store
            .id_map_get("open_ticket", ticket_id)
            .ok()
            .flatten();
        self.flow_units()
            .into_iter()
            .filter(|u| {
                u.kind == madar_flow::flow::Kind::Round
                    && u.open_ticket_id
                        .as_deref()
                        .is_some_and(|t| t == ticket_id || Some(t) == server.as_deref())
            })
            .filter_map(|u| Some((u.round_number?, u.id)))
            .collect()
    }

    /// Re-credit the local rows of the sales these units belong to (a counter
    /// sale's, a round's settled bill) from this device's queued picks.
    pub(crate) fn reattribute_local(&self, units: &[crate::order_flow::Unit]) {
        let taps = self.local_picks();
        let mut done: Vec<String> = Vec::new();
        for u in units {
            let order = match u.kind {
                madar_flow::flow::Kind::Counter => u.order_id.clone(),
                madar_flow::flow::Kind::Round => u.open_ticket_id.clone(),
                madar_flow::flow::Kind::Online => None,
            };
            let Some(order) = order else { continue };
            if done.contains(&order) {
                continue;
            }
            done.push(order.clone());
            self.reattribute_order(&order, &taps);
        }
    }

    /// Re-credit one sale's local row (by local key, server id or, for a
    /// bill, its ticket id) from `taps`. Nothing when the row has no basis or
    /// no unit of it was picked here.
    pub(crate) fn reattribute_order(&self, id: &str, taps: &[LocalPick]) {
        let units = self.flow_units();
        let eligible = crate::teller_pick::eligible(&self.teller_rows());
        let _ = self.store.with_tx(|tx| {
            let key = match crate::ledger::order_key_for(tx, id)? {
                Some(k) => k,
                None => return Ok(()),
            };
            let Some(raw) = crate::ledger::local::stored_raw(tx, crate::ledger::T_ORDER, &key)?
            else {
                return Ok(());
            };
            let Some(basis) = raw.get("serve_basis").filter(|b| b.is_array()).cloned() else {
                return Ok(());
            };
            let mut picks: BTreeMap<String, serve::Pick> = BTreeMap::new();
            let mut any = false;
            for unit in basis_lines(&basis).iter().filter_map(|b| b.unit.clone()) {
                let token = units
                    .iter()
                    .find(|u| u.id == unit)
                    .and_then(|u| u.track_token.clone());
                if let Some(stand) = standing(taps, &unit, token.as_deref()) {
                    any = true;
                    if let Some(p) = stand {
                        picks.insert(unit, p);
                    }
                }
            }
            if !any {
                return Ok(());
            }
            let n = |k: &str| Minor::new(raw.get(k).and_then(Value::as_i64).unwrap_or(0));
            let figures = serve::Figures {
                subtotal: n("subtotal"),
                discount: n("discount_amount"),
                tax: n("tax_amount"),
                service_charge: n("service_charge_amount"),
                delivery_fee: n("delivery_fee"),
                total: n("total_amount"),
                tip: n("tip_amount"),
            };
            let charger = raw
                .get("teller_id")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_string();
            let allowed = |p: &str| eligible.iter().any(|e| e.user_id == p);
            let name_of = |p: &str| crate::teller_pick::name_from_rows(tx, p);
            let (sold_by, shares) = credit(&basis, &picks, &charger, &figures, &allowed, &name_of);
            let sold_by_name = sold_by.as_deref().and_then(name_of);
            crate::ledger::local::modify(tx, crate::ledger::T_ORDER, &key, |v| {
                if let Value::Object(m) = v {
                    match &sold_by {
                        Some(p) => {
                            m.insert("sold_by".into(), json!(p));
                            m.insert("sold_by_name".into(), json!(sold_by_name));
                        }
                        None => {
                            m.remove("sold_by");
                            m.remove("sold_by_name");
                        }
                    }
                    match &shares {
                        Some(s) => {
                            m.insert("serve_shares".into(), s.clone());
                        }
                        None => {
                            m.remove("serve_shares");
                        }
                    }
                }
            })?;
            Ok(())
        });
    }
}

/// A basis as the handover sheet lists it. The till's own basis carries each
/// line's name; a server row's names its line's `item`, so the name and size
/// come from the row's `items` then. PURE.
fn basis_serve_lines(basis: &Value, items: &Value) -> Vec<ServeLine> {
    let item = |id: Option<&str>| {
        id.and_then(|id| {
            items
                .as_array()
                .into_iter()
                .flatten()
                .find(|i| i.get("id").and_then(Value::as_str) == Some(id))
        })
    };
    let text = |v: Option<&Value>, k: &str| {
        v.and_then(|v| v.get(k))
            .and_then(Value::as_str)
            .filter(|s| !s.trim().is_empty())
            .map(str::to_string)
    };
    basis
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|b| {
            let row = item(b.get("item").and_then(Value::as_str));
            Some(ServeLine {
                key: b.get("key")?.as_str()?.to_string(),
                name: text(Some(b), "name")
                    .or_else(|| text(row, "item_name"))
                    .unwrap_or_default(),
                size_label: text(Some(b), "size_label").or_else(|| text(row, "size_label")),
                qty: b.get("quantity").and_then(Value::as_i64).unwrap_or(0),
                value_minor: b.get("value").and_then(Value::as_i64).unwrap_or(0),
            })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::serve_split::{ServeDraftLine, ServeUnits};

    fn line(key: &str, qty: i64, value: i64) -> ServeLine {
        ServeLine {
            key: key.into(),
            name: key.into(),
            size_label: None,
            qty,
            value_minor: value,
        }
    }

    fn units(user: &str, n: i64) -> ServeUnits {
        ServeUnits {
            user_id: user.into(),
            units: n,
        }
    }

    #[test]
    fn the_sheet_answer_becomes_the_wire_pick() {
        let lines = [line("0", 2, 1000), line("1", 1, 300)];
        let charger = ServePickInput {
            charger: true,
            ..Default::default()
        };
        assert_eq!(pick_wire(&charger, &lines).unwrap().charger, Some(true));
        let one = ServePickInput {
            person: Some(" p ".into()),
            ..Default::default()
        };
        assert_eq!(
            pick_wire(&one, &lines).unwrap().person.as_deref(),
            Some("p")
        );
        // Nobody named: refused.
        assert!(pick_wire(&ServePickInput::default(), &lines).is_err());
        // A split that leaves a unit without a person: refused.
        let half = ServePickInput {
            split: Some(ServeDraft {
                lines: vec![ServeDraftLine {
                    key: "0".into(),
                    served_by: vec![units("p", 2)],
                }],
                tips: Vec::new(),
            }),
            ..Default::default()
        };
        assert!(pick_wire(&half, &lines).is_err());
        // A whole split of two people: the lines.
        let whole = ServePickInput {
            split: Some(ServeDraft {
                lines: vec![
                    ServeDraftLine {
                        key: "0".into(),
                        served_by: vec![units("p", 1), units("q", 1)],
                    },
                    ServeDraftLine {
                        key: "1".into(),
                        served_by: vec![units("q", 1)],
                    },
                ],
                tips: Vec::new(),
            }),
            ..Default::default()
        };
        let w = pick_wire(&whole, &lines).unwrap();
        assert_eq!(w.lines.as_ref().map(Vec::len), Some(2));
        // A whole split that is all one person is that person.
        let all_p = ServePickInput {
            split: Some(ServeDraft {
                lines: vec![
                    ServeDraftLine {
                        key: "0".into(),
                        served_by: vec![units("p", 2)],
                    },
                    ServeDraftLine {
                        key: "1".into(),
                        served_by: vec![units("p", 1)],
                    },
                ],
                tips: Vec::new(),
            }),
            ..Default::default()
        };
        assert_eq!(
            pick_wire(&all_p, &lines).unwrap().person.as_deref(),
            Some("p")
        );
    }

    fn tap(
        at: i64,
        id: &str,
        unit: Option<&str>,
        token: Option<&str>,
        pick: Option<serve::Pick>,
    ) -> LocalPick {
        LocalPick {
            at,
            id: id.into(),
            unit_id: unit.map(Into::into),
            track_token: token.map(Into::into),
            pick,
        }
    }

    #[test]
    fn the_last_tap_here_stands_and_an_undo_names_nobody() {
        let p = || Some(serve::Pick::Person("p".into()));
        let q = || Some(serve::Pick::Person("q".into()));
        assert_eq!(standing(&[], "u", None), None, "no tap here");
        let taps = [
            tap(2, "b", Some("u"), None, q()),
            tap(1, "a", Some("u"), None, p()),
        ];
        assert_eq!(standing(&taps, "u", None), Some(q()));
        let taps = [
            tap(1, "a", Some("u"), None, p()),
            tap(2, "b", Some("u"), None, None),
        ];
        assert_eq!(standing(&taps, "u", None), Some(None), "undone");
        let taps = [tap(1, "c", None, Some("t"), p())];
        assert_eq!(
            standing(&taps, "u", Some("t")),
            Some(p()),
            "the bill's close all"
        );
        assert_eq!(standing(&taps, "u", Some("x")), None, "another bill's");
    }

    #[test]
    fn a_server_rows_basis_is_named_by_its_items() {
        let basis = json!([
            {"key": "0", "unit": "u", "item": "i1", "quantity": 2, "value": 1000},
            {"key": "1", "unit": "u", "item": "i2", "quantity": 1, "value": 300, "name": "Own"}
        ]);
        let items = json!([
            {"id": "i1", "item_name": "Latte", "size_label": "Large"},
            {"id": "i2", "item_name": "Tea"}
        ]);
        let lines = basis_serve_lines(&basis, &items);
        assert_eq!(
            lines
                .iter()
                .map(|l| (l.key.as_str(), l.name.as_str(), l.size_label.as_deref()))
                .collect::<Vec<_>>(),
            vec![("0", "Latte", Some("Large")), ("1", "Own", None)]
        );
    }

    #[test]
    fn the_local_credit_is_the_servers_rule() {
        let basis = json!([
            {"key": "a", "unit": "r1", "quantity": 1, "value": 500},
            {"key": "b", "unit": "r2", "quantity": 2, "value": 600}
        ]);
        let figures = serve::Figures {
            subtotal: Minor::new(1100),
            total: Minor::new(1100),
            ..Default::default()
        };
        let any = |_: &str| true;
        let name = |p: &str| Some(format!("N{p}"));
        let (who, shares) = credit(&basis, &BTreeMap::new(), "c", &figures, &any, &name);
        assert_eq!((who, shares), (None, None), "nobody named yet");
        let picks = BTreeMap::from([("r1".to_string(), serve::Pick::Person("p".into()))]);
        let (who, shares) = credit(&basis, &picks, "c", &figures, &any, &name);
        assert_eq!(who.as_deref(), Some("c"), "the charger's 600 lead p's 500");
        let shares = shares.unwrap();
        assert_eq!(shares.as_array().unwrap().len(), 2);
        assert_eq!(shares[0]["name"], json!("Nc"));
        let picks = BTreeMap::from([
            ("r1".to_string(), serve::Pick::Person("p".into())),
            ("r2".to_string(), serve::Pick::Person("p".into())),
        ]);
        assert_eq!(
            credit(&basis, &picks, "c", &figures, &any, &name),
            (Some("p".into()), None)
        );
    }
}

#[cfg(test)]
mod core_tests {
    use super::*;
    use crate::checkout::{CheckoutCommand, CheckoutInput};
    use crate::teller_pick::{serve_ask_of, ServeAsk};
    use crate::testkit::{self, BRANCH, TELLER};

    const MONA: &str = "00000000-0000-0000-0000-00000000a001";
    const CASH: &str = "00000000-0000-0000-0000-0000000000e1";

    fn seed_row(core: &MadarCore, ty: &str, id: &str, data: Value) {
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, ?2, ?3, 1, ?4)",
                    rusqlite::params![BRANCH, ty, id, data.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
    }

    /// Sara is signed in; Mona hands orders over. The branch's rule and its
    /// order-flow switch as given.
    async fn shop(serve_pick: &str, order_flow: bool) -> std::sync::Arc<MadarCore> {
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        core.store
            .kv_put(
                crate::menu::K_PAYMENT_METHODS,
                &format!(r#"[{{"id":"{CASH}","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}}]"#),
            )
            .unwrap();
        let sell = ["orders.create", "payments.take", "till.open"];
        for (id, name) in [(MONA, "Mona"), (TELLER, "Sara")] {
            seed_row(
                &core,
                "teller",
                id,
                json!({"id": id, "user_id": id, "name": name, "role": "teller", "is_active": true,
                       "permissions": [], "capabilities": sell, "is_owner": false}),
            );
        }
        seed_row(
            &core,
            "branch_settings",
            BRANCH,
            json!({"id": BRANCH, "serve_pick": serve_pick, "pick_teller_at_checkout": serve_pick != "off",
                   "order_flow": order_flow}),
        );
        core.open_till(0, None).await.unwrap();
        core
    }

    fn input(sold_by: Option<&str>) -> CheckoutInput {
        CheckoutInput {
            payment_method_id: CASH.into(),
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
            sold_by: sold_by.map(str::to_string),
            serve_split: None,
        }
    }

    async fn ring(
        core: &MadarCore,
        sold_by: Option<&str>,
    ) -> Result<crate::checkout::ReceiptView, CoreError> {
        core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
            .unwrap();
        core.checkout(None, input(sold_by)).await
    }

    fn row(core: &MadarCore, okey: &str) -> Value {
        let raw: String = core
            .store
            .with_conn(|c| {
                Ok(
                    c.query_row("SELECT raw FROM ledger_orders WHERE okey=?1", [okey], |r| {
                        r.get(0)
                    })?,
                )
            })
            .unwrap();
        serde_json::from_str(&raw).unwrap()
    }

    fn taps(core: &MadarCore) -> Vec<Value> {
        core.store
            .pending()
            .unwrap()
            .into_iter()
            .filter(|o| o.op_type == crate::order_flow::OP)
            .map(|o| serde_json::from_str(&o.payload).unwrap())
            .collect()
    }

    fn person(p: &str) -> ServePickInput {
        ServePickInput {
            person: Some(p.into()),
            ..Default::default()
        }
    }

    #[test]
    fn the_rule_is_the_new_key_else_the_old_switch() {
        assert_eq!(
            serve_ask_of(Some("at_handover"), Some(true), true),
            ServeAsk::AtHandover
        );
        assert_eq!(
            serve_ask_of(Some("at_handover"), Some(true), false),
            ServeAsk::AtCharge,
            "no handover to ask at"
        );
        assert_eq!(
            serve_ask_of(Some("at_charge"), Some(true), true),
            ServeAsk::AtCharge
        );
        assert_eq!(
            serve_ask_of(Some("off"), Some(true), true),
            ServeAsk::Off,
            "the rule wins"
        );
        assert_eq!(
            serve_ask_of(None, Some(true), true),
            ServeAsk::AtCharge,
            "an older server"
        );
        assert_eq!(serve_ask_of(None, None, true), ServeAsk::Off);
        assert_eq!(serve_ask_of(Some("sometimes"), None, true), ServeAsk::Off);
    }

    #[tokio::test]
    async fn at_the_handover_a_counter_sale_names_nobody_and_carries_its_basis() {
        let core = shop("at_handover", true).await;
        let pick = core.teller_pick();
        assert!(
            !pick.required,
            "the Charge sheet does not ask for a counter sale"
        );
        assert!(pick.required_online && pick.at_handover);
        assert!(
            !pick.primary.is_empty(),
            "the people are still listed for the handover"
        );

        let r = ring(&core, None).await.expect("no person needed at Charge");
        let okey = r.local_order_id.clone();
        let op = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|o| o.id == okey)
            .unwrap();
        let cmd: CheckoutCommand = serde_json::from_str(&op.payload).unwrap();
        assert_eq!(cmd.request.serve_at_handover, Some(Some(true)));
        assert_eq!(cmd.request.sold_by, None);
        let unit = madar_flow::ids::unit_id(uuid::Uuid::parse_str(&okey).unwrap()).to_string();
        let v = row(&core, &okey);
        assert_eq!(v["serve_basis"][0]["key"], json!("0"));
        assert_eq!(v["serve_basis"][0]["unit"], json!(unit));
        assert!(v.get("sold_by").is_none());

        let units = core.order_flow_units(false);
        let u = units
            .iter()
            .find(|u| u.id == unit)
            .expect("the sale's unit");
        assert!(u.needs_serve_pick);
        assert_eq!(u.charger_name.as_deref(), Some("Sara"));
        let lines = core.serve_lines_flow_unit(unit.clone());
        assert_eq!(
            (lines.len(), lines[0].name.as_str(), lines[0].qty),
            (1, "Latte", 1)
        );
    }

    #[tokio::test]
    async fn the_handover_pick_rides_the_tap_and_credits_the_row() {
        let core = shop("at_handover", true).await;
        let okey = ring(&core, None).await.unwrap().local_order_id;
        let unit = madar_flow::ids::unit_id(uuid::Uuid::parse_str(&okey).unwrap()).to_string();

        // Nobody named: refused, nothing queued.
        let err = core
            .order_flow_hand_over_pick(unit.clone(), ServePickInput::default())
            .await
            .unwrap_err();
        assert!(
            matches!(err, CoreError::Validation { ref field, .. } if field == "serve"),
            "{err:?}"
        );
        assert!(taps(&core).is_empty());

        core.order_flow_hand_over_pick(unit.clone(), person(MONA))
            .await
            .unwrap();
        let t = taps(&core);
        assert_eq!(t.len(), 1);
        assert_eq!(t[0]["serve"]["person"], json!(MONA));
        let envelope = crate::order_flow::replay_envelope(
            &serde_json::from_value(t[0].clone()).unwrap(),
            TELLER,
            0,
        );
        assert_eq!(
            envelope["request"]["serve"]["person"],
            json!(MONA),
            "the replay carries it"
        );
        let v = row(&core, &okey);
        assert_eq!(
            (v["sold_by"].as_str(), v["sold_by_name"].as_str()),
            (Some(MONA), Some("Mona"))
        );
        assert!(
            !core.order_flow_units(false).iter().any(|u| u.id == unit),
            "handed over"
        );

        // Undone: nobody again. "Who charged": the signed-in person.
        core.order_flow_reopen(unit.clone()).await.unwrap();
        assert!(row(&core, &okey).get("sold_by").is_none());
        core.order_flow_hand_over_pick(
            unit.clone(),
            ServePickInput {
                charger: true,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(row(&core, &okey)["sold_by"].as_str(), Some(TELLER));
    }

    #[tokio::test]
    async fn with_the_order_flow_off_the_handover_rule_asks_at_charge() {
        let core = shop("at_handover", false).await;
        let pick = core.teller_pick();
        assert!(pick.required && !pick.at_handover);
        assert!(ring(&core, None).await.is_err(), "asked at Charge");
        let r = ring(&core, Some(MONA)).await.unwrap();
        let v = row(&core, &r.local_order_id);
        assert!(v.get("serve_basis").is_none());
        assert_eq!(v["sold_by"].as_str(), Some(MONA));
    }

    #[tokio::test]
    async fn an_online_order_is_still_asked_at_charge() {
        let core = shop("at_handover", true).await;
        assert!(
            core.resolve_sold_by(None, true).is_err(),
            "online: asked at Charge"
        );
        assert!(
            core.resolve_sold_by(None, false).unwrap().is_none(),
            "a counter sale: not"
        );
        let core = shop("off", true).await;
        assert!(core.resolve_sold_by(None, true).unwrap().is_none());
    }

    #[tokio::test]
    async fn a_bill_is_credited_by_the_rounds_handed_over_here() {
        let core = shop("at_handover", true).await;
        let till = crate::till::current(&core.store).unwrap().unwrap().id;
        core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
            .unwrap();
        let fired = core
            .fire_ticket(None, None, None, None, None, None)
            .await
            .unwrap();
        let round = core
            .order_flow_open_of_ticket(&fired.ticket_id)
            .into_iter()
            .next()
            .expect("the round is waiting");
        assert!(round.needs_serve_pick && round.charger_name.is_none());
        let lines = core.serve_lines_flow_unit(round.id.clone());
        assert_eq!(lines.len(), 1, "the round's line");
        core.order_flow_hand_over_pick(round.id.clone(), person(MONA))
            .await
            .unwrap();

        core.settle_ticket(
            fired.ticket_id.clone(),
            till,
            CASH.into(),
            Some(1_000),
            None,
            None,
            None,
            None,
            None,
            None,
            vec![],
            vec![],
            false,
            None,
            None,
            None,
        )
        .await
        .expect("no person needed at Charge");
        let op = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == "settle_open_ticket")
            .unwrap();
        let cmd: Value = serde_json::from_str(&op.payload).unwrap();
        assert_eq!(cmd["request"]["serve_at_handover"], json!(true));
        let v = row(&core, &fired.ticket_id);
        assert_eq!(v["serve_basis"][0]["unit"], json!(round.id));
        assert_eq!(
            v["sold_by"].as_str(),
            Some(MONA),
            "the round handed over here before the settle"
        );
    }
}
