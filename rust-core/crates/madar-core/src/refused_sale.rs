//! The guest wants to pay for a bill the server refused. The money is taken and
//! booked as a sale of its own: the server has no bill to hang it on, and a sale
//! is what it has always accepted from a till.
//!
//! Only when a person said so for this one Charge, and only for a bill the
//! server certainly does not have (`refused_bill.rs`). The sale's key is the
//! key of the bill's first round: it names one kitchen ticket for both, and two
//! tills that sell the same bill send the same key, so the server books one
//! sale and the second till's money is told apart (`one_bill.rs`).
//!
//! A copy of the bill on another device could still open it at the server after
//! the guest has paid. A device that knows the sale drops its copies; one that
//! opened it first anyway shows it as paid and takes no money for it.

use madar_time::ext::*;
use rusqlite::OptionalExtension;
use serde_json::{json, Value};

use crate::error::{CoreError, CoreResult};
use crate::ledger::{self, T_ORDER};
use crate::refused_bill::{drop_rows, sent_bill, Refused};
use crate::store::{self, NewOutboxOp, OutboxItem};
use crate::{changes, checkout, hub_run, i18n, tickets, MadarCore};

/// kv, per bill (its client id): the key of its first round, which is the key
/// of its sale if it was ever sold apart.
const K_SOLD: &str = "bill_sold:";
/// kv, per round charged for though the server refused it: its copies elsewhere
/// are not sent any more.
const K_ROUND_GONE: &str = "round_charged:";
/// Beside a sale's request in the outbox: the bill it was.
pub(crate) const FROM_BILL: &str = "from_bill";
/// On the shop's network: these rounds were charged for.
pub(crate) const ROUNDS_CHARGED: &str = "ticket.rounds_charged";

/// What charging a bill comes to.
pub(crate) enum Anyway {
    /// A bill as any other.
    No,
    /// The server does not have the bill: its payment is a sale of its own.
    AsASale(Box<Refused>),
    /// The server has the bill and refused these rounds: they go with the
    /// payment, each with the owner's record of it.
    WithoutRounds(Vec<(OutboxItem, NewOutboxOp)>),
}

fn text(v: &Value, at: &str) -> Option<String> {
    v.pointer(at).and_then(Value::as_str).map(String::from)
}

fn round_key(fire: &Value) -> Option<String> {
    text(fire, "/request/round_idempotency_key")
}

/// The bill a row opens, by its own key: this device's fire or a peer's copy.
fn fired_bill(row: &OutboxItem) -> Option<String> {
    sent_bill(row).filter(|s| s.1).map(|s| s.0)
}

fn booked(conn: &rusqlite::Connection, sale: &str) -> CoreResult<bool> {
    Ok(conn
        .query_row("SELECT 1 FROM ledger_orders WHERE okey=?1", [sale], |_| {
            Ok(())
        })
        .optional()?
        .is_some())
}

/// A copy of a bill (or of a round) heard after it was paid for: not kept, or it
/// would open the bill at the server with its guests gone.
pub(crate) fn paid_for_already(
    tx: &rusqlite::Connection,
    op: &str,
    env: &Value,
) -> CoreResult<bool> {
    match op {
        "fire_open_ticket" => round_key(env).map_or(Ok(false), |k| booked(tx, &k)),
        "add_ticket_round" => {
            let Some(key) = text(env, "/request/idempotency_key") else {
                return Ok(false);
            };
            let kv = format!("{K_ROUND_GONE}{key}");
            Ok(tx
                .query_row("SELECT 1 FROM kv WHERE k=?1", [kv], |_| Ok(()))
                .optional()?
                .is_some())
        }
        _ => Ok(false),
    }
}

/// Heard on the shop's network: another till charged for these refused rounds.
pub(crate) fn hear_rounds_charged(store: &store::Store, data: &str) {
    let said: Value = serde_json::from_str(data).unwrap_or_default();
    let keys: Vec<String> = serde_json::from_value(said["rounds"].clone()).unwrap_or_default();
    let _ = store.with_tx_touch(|tx, touched| {
        for key in &keys {
            crate::sync_pull::put_kv(tx, &format!("{K_ROUND_GONE}{key}"), "1")?;
            drop_rows(tx, [key, &format!("lanmirror:add_ticket_round:{key}")])?;
        }
        touched.extend(changes::tables_for_op("ticket_add_round"));
        Ok(())
    });
}

impl MadarCore {
    // ── What is known ───────────────────────────────────────────────────────

    /// A bill's first round and the bill, kept past the row that says it: at the
    /// ack of a peer's copy the two ids are known here and nowhere else.
    pub(crate) fn remember_round(&self, item: &OutboxItem) {
        if item.op_type != "lan_mirror" || self.hub_on() {
            return;
        }
        let said: Value = serde_json::from_str(&item.payload).unwrap_or_default();
        if let (Some(bill), Some(key)) = (fired_bill(item), round_key(&said)) {
            let _ = self.store.kv_put(&format!("{K_SOLD}{bill}"), &key);
        }
    }

    /// The sale this bill was paid with, when it was booked as one: by either of
    /// its ids, or by what the server says its rounds were sent under.
    pub(crate) fn sold_as(&self, bill: &str) -> CoreResult<Option<String>> {
        if self.hub_on() {
            return Ok(None);
        }
        let landed = self.server_ticket_id(bill);
        let mut keys: Vec<String> = Vec::new();
        for id in [
            Some(bill.to_string()),
            Some(landed.clone()),
            self.store.id_map_client("open_ticket", bill)?,
        ]
        .into_iter()
        .flatten()
        {
            keys.extend(self.store.kv_get(&format!("{K_SOLD}{id}"))?);
        }
        keys.extend(
            self.bill_source()
                .iter()
                .filter(|b| b.id.to_string() == landed)
                .flat_map(|b| b.rounds.clone().flatten().unwrap_or_default())
                .filter_map(|r| r.client_key.flatten())
                .map(|k| k.to_string()),
        );
        self.store.with_conn(|c| {
            for key in keys {
                if booked(c, &key)? {
                    return Ok(Some(key));
                }
            }
            Ok(None)
        })
    }

    /// The bills of a read that were sold apart, though they landed.
    pub(crate) fn mark_sold(
        &self,
        server: &[madar_api::models::OpenTicketView],
        out: &mut [tickets::TicketView],
    ) -> CoreResult<()> {
        if self.hub_on() || out.is_empty() {
            return Ok(());
        }
        let mut sold: Vec<String> = self.store.with_conn(|c| {
            let mut stmt = c.prepare_cached(
                "SELECT substr(k, length(?1)+1) FROM kv JOIN ledger_orders ON okey=v \
                  WHERE k GLOB ?1||'*'",
            )?;
            let mut ids = stmt
                .query_map([K_SOLD], |r| r.get(0))?
                .collect::<Result<Vec<String>, _>>()?;
            for b in server {
                for r in b.rounds.iter().flatten().flatten() {
                    if let Some(key) = r.client_key.flatten() {
                        if booked(c, &key.to_string())? {
                            ids.push(b.id.to_string());
                        }
                    }
                }
            }
            Ok(ids)
        })?;
        let landed: Vec<String> = sold.iter().map(|b| self.server_ticket_id(b)).collect();
        sold.extend(landed);
        for t in out.iter_mut().filter(|t| sold.contains(&t.id)) {
            t.already_paid = true;
        }
        Ok(())
    }

    /// The bills here whose sale is booked already are not sent any more: this
    /// device's own, and the copies it keeps for its peers. One this till took
    /// money for as well is not dropped: that money becomes the same sale, and
    /// the server's answer says whose it is (`keep_second_payment`).
    pub(crate) fn drop_sold_bills(&self) -> CoreResult<()> {
        if self.hub_on() {
            return Ok(());
        }
        let rows = self.store.with_conn(|c| {
            let mut stmt = c.prepare_cached(&format!(
                "SELECT {} FROM outbox WHERE status IN ('pending','dead') \
                   AND op_type IN ('open_ticket','lan_mirror') \
                   AND json_extract(payload,'$.request.round_idempotency_key') \
                       IN (SELECT okey FROM ledger_orders)",
                store::OUTBOX_COLS
            ))?;
            let rows = stmt.query_map([], store::map_outbox_item)?;
            Ok(rows.collect::<Result<Vec<OutboxItem>, _>>()?)
        })?;
        self.drop_sold(rows)
    }

    /// The server's answer to a bill whose first round is a sale already
    /// (servers after 1.54): not a refused bill to charge, a paid one.
    pub(crate) fn sold_already(&self, item: &OutboxItem, refusal: Option<&(u16, String)>) -> bool {
        let sold = !self.hub_on()
            && fired_bill(item).is_some()
            && refusal.is_some_and(|(_, body)| {
                crate::net::extract_error_code(body).as_deref() == Some("BILL_ALREADY_SOLD")
            });
        if !sold {
            return false;
        }
        let dropped = self.store.list_active().and_then(|mut rows| {
            rows.retain(|r| r.id == item.id);
            self.drop_sold(rows)
        });
        if let Err(e) = &dropped {
            self.push_diag("error", format!("a paid bill could not be dropped: {e}"));
        }
        dropped.is_ok()
    }

    /// Rounds on a copy of a bill that its sale did not hold: nobody paid for
    /// that food, so the owner is told what it was.
    fn rounds_left_out(
        &self,
        fire: &Value,
        sale: &str,
        rounds: &[OutboxItem],
    ) -> CoreResult<Vec<NewOutboxOp>> {
        let lines = |v: &Value| v.as_array().map(Vec::len);
        let rounds: Vec<&OutboxItem> = rounds.iter().filter(|r| sent_bill(r).is_some()).collect();
        let here: usize = rounds
            .iter()
            .map(|r| serde_json::from_str::<Value>(&r.payload).unwrap_or_default())
            .chain([fire.clone()])
            .filter_map(|v| lines(&v["request"]["items"]))
            .sum();
        let sold = self
            .store
            .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, sale))?
            .and_then(|o| lines(&o["items"]).or_else(|| lines(&o[ledger::local::LOCAL_ITEMS])));
        if sold.is_some_and(|n| n >= here) {
            return Ok(Vec::new());
        }
        rounds
            .into_iter()
            .map(|r| {
                let mut r = r.clone();
                r.last_error = Some(i18n::tr(&self.current_locale(), "bill.round_not_paid"));
                self.discard_record(&r, None)
            })
            .collect()
    }

    fn drop_sold(&self, rows: Vec<OutboxItem>) -> CoreResult<()> {
        if rows.is_empty() {
            return Ok(());
        }
        let active = self.store.list_active()?;
        for row in rows {
            let said: Value = serde_json::from_str(&row.payload).unwrap_or_default();
            let (Some(bill), Some(key)) = (fired_bill(&row), round_key(&said)) else {
                continue;
            };
            self.store.kv_put(&format!("{K_SOLD}{bill}"), &key)?;
            let settle = format!("{bill}:settle");
            if let Some(paid) = active.iter().find(|i| i.id == settle) {
                if paid.status != "inflight" {
                    let whole = true;
                    let bill = Refused { row, bill, whole };
                    self.payment_as_a_sale(&bill, paid)?;
                }
                continue;
            }
            let with_it = self.edits_of(&bill)?;
            let told = self.rounds_left_out(&said, &key, &with_it)?;
            self.store.with_tx_touch(|tx, touched| {
                drop_rows(tx, std::iter::once(&row.id).chain(with_it.iter().map(|i| &i.id)))?;
                for t in &told {
                    store::enqueue_on(tx, t)?;
                }
                touched.extend(changes::tables_for_op("open_ticket"));
                Ok(())
            })?;
            // The bill's first ticket is the sale's own by now, and a round the
            // sale did not hold is still to be made: neither leaves the kitchen.
            for i in std::iter::once(&row).chain(&with_it) {
                self.goes_out(i); // nothing is known of a send that is no more
            }
            if told.is_empty() {
                for i in &with_it {
                    self.retract_kitchen_projection(i);
                }
            }
        }
        Ok(())
    }

    /// A bill that was sold apart AND paid as a bill, on whatever tills: both
    /// sales are in the books, and the owner is told, once.
    pub(crate) fn tell_of_double_sales(&self) -> CoreResult<()> {
        if self.hub_on() {
            return Ok(());
        }
        // Only those whose sale is in the books; the rest is forgotten in time.
        let old = self.corrected_now() - madar_time::Duration::days(14);
        let sold: Vec<(String, String)> = self.store.with_conn(|c| {
            c.execute(
                "DELETE FROM kv WHERE (k GLOB 'bill_sold*:*' OR k GLOB 'bill_asked_of:*' OR k GLOB 'bill_was_refused:*' OR k GLOB 'round_charged:*') AND updated_at<?1",
                [old.rfc3339()],
            )?;
            let mut stmt = c.prepare_cached(
                "SELECT k, v FROM kv JOIN ledger_orders ON okey=v WHERE k GLOB 'bill_sold:*' \
                   AND COALESCE(json_extract(raw,'$.status'),'')<>'voided'",
            )?;
            let rows = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            Ok(rows.collect::<Result<_, _>>()?)
        })?;
        for (k, key) in sold {
            let bill = k.trim_start_matches(K_SOLD);
            let said = format!("bill_sold_too:{bill}");
            if self.store.kv_get(&said)?.is_some() {
                continue;
            }
            let landed = self.server_ticket_id(bill);
            let other: Option<(String, i64, Option<String>)> = self.store.with_conn(|c| {
                Ok(c.query_row(
                    "SELECT okey, COALESCE(json_extract(raw,'$.total_amount'),0), \
                            json_extract(raw,'$.till_id') \
                       FROM ledger_orders WHERE okey<>?1 AND (okey IN (?2,?3) \
                         OR json_extract(raw,'$.open_ticket_id') IN (?2,?3)) \
                       AND COALESCE(json_extract(raw,'$.status'),'')<>'voided' LIMIT 1",
                    [&key, bill, &landed],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()?)
            })?;
            let Some((_, amount, till_id)) = other else {
                continue;
            };
            let note = OutboxItem {
                // The same note from every till that sees it.
                id: uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, said.as_bytes()).to_string(),
                op_type: "settle_open_ticket".into(),
                payload: json!({ "ticket_id": landed,
                    "request": { "total_amount": amount, "till_id": till_id } })
                .to_string(),
                last_error: Some(i18n::tr(&self.current_locale(), "bill.booked_twice")),
                till_id,
                entity_type: Some(T_ORDER.into()),
                entity_id: Some(key.clone()),
                ..Default::default()
            };
            let mut told = self.discard_record(&note, None)?;
            let mut cmd: Value = serde_json::from_str(&told.payload)?;
            cmd["request"]["id"] = json!(note.id);
            told.payload = cmd.to_string();
            (told.id, told.idempotency_key) = (note.id.clone(), note.id);
            self.store.kv_atomic(|| {
                self.store.enqueue(&told)?;
                self.store.kv_put(&said, "1")
            })?;
            self.push_diag("error", format!("bill {bill} is in the books twice"));
        }
        Ok(())
    }

    // ── Taking the money ────────────────────────────────────────────────────

    /// The owner's record of a refused send that is not sent any more: what it
    /// was, why, who let it go, and the sale its money became.
    pub(crate) fn told_the_owner(
        &self,
        row: &OutboxItem,
        sale: Option<&str>,
        amount: Option<i64>,
    ) -> CoreResult<NewOutboxOp> {
        let mut told = self.discard_record(row, None)?;
        let mut cmd: Value = serde_json::from_str(&told.payload)?;
        cmd["request"]["last_error"] =
            json!(i18n::tr(&self.current_locale(), "bill.charged_anyway")
                .replace("{reason}", &self.reason_of(row)));
        if let Some(sale) = sale {
            cmd["request"]["subject_id"] = json!(sale);
        }
        if amount.is_some() {
            cmd["request"]["amount_minor"] = json!(amount);
        }
        told.payload = cmd.to_string();
        Ok(told)
    }

    /// The rounds go out with the payment, in its transaction.
    pub(crate) fn charge_without_rounds(
        tx: &rusqlite::Connection,
        rounds: &[(OutboxItem, NewOutboxOp)],
    ) -> CoreResult<()> {
        drop_rows(tx, rounds.iter().map(|(r, _)| &r.id))?;
        for (r, told) in rounds {
            crate::sync_pull::put_kv(tx, &format!("{K_ROUND_GONE}{}", r.id), "1")?;
            store::enqueue_on(tx, told)?;
        }
        Ok(())
    }

    /// The devices that keep a copy of those rounds are told: sent later, one
    /// would open a bill of its own for food that is paid.
    pub(crate) fn say_rounds_charged(&self, rounds: &[(OutboxItem, NewOutboxOp)]) {
        let Some((first, _)) = rounds.first() else {
            return;
        };
        let keys: Vec<&String> = rounds.iter().map(|(r, _)| &r.id).collect();
        self.tell_kitchens(
            format!("rounds_charged:{}", first.id),
            ROUNDS_CHARGED,
            json!({ "rounds": keys }),
        );
    }

    /// Book the payment of a refused bill as a sale of its own: the sale and its
    /// row come in, and the bill, its rounds and a payment that waits for it go
    /// out, in one transaction. Answers the sale's key.
    pub(crate) fn take_as_a_sale(
        &self,
        bill: &Refused,
        paid: &tickets::SettleTicketCommand,
        mut row: Value,
    ) -> CoreResult<String> {
        let said: Value = serde_json::from_str(&bill.row.payload)?;
        let fire: madar_api::models::CreateOpenTicketRequest =
            serde_json::from_value(said["request"].clone())?;
        let changed = || CoreError::Validation {
            field: "bill_changed".into(),
            detail: i18n::tr(&self.current_locale(), "checkout.bill_changed"),
        };
        // Every fire carries its round's key.
        let key = fire.round_idempotency_key.flatten().ok_or_else(changed)?;
        let okey = key.to_string();
        let with_it = self.edits_of(&bill.bill)?;

        let mut items = fire.items.clone();
        let mut for_kitchen = fire.kitchen_notes.clone().unwrap_or_default();
        for_kitchen.resize(items.len(), String::new());
        let mut notes: Vec<String> = fire.notes.clone().flatten().into_iter().collect();
        for (_, _, round, _) in crate::feed_reads::pending_rounds(&with_it) {
            items.extend(round.items);
            for_kitchen.extend(round.kitchen_notes.unwrap_or_default());
            for_kitchen.resize(items.len(), String::new());
            notes.extend(round.notes.flatten());
        }

        let s = &paid.request;
        let at = s
            .settled_at
            .clone()
            .flatten()
            .unwrap_or_else(|| crate::time_compat::serde_text(self.corrected_now()));
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let till_id = s.till_id.to_string();
        let mut sale = madar_api::models::CreateOrderRequest::new(
            fire.branch_id,
            items,
            s.payment_method.clone(),
            s.till_id,
        );
        sale.idempotency_key = Some(Some(key));
        sale.service_mode = Some(Some("dine_in".into()));
        sale.kitchen_notes = for_kitchen
            .iter()
            .any(|n| !n.trim().is_empty())
            .then_some(for_kitchen);
        sale.notes = (!notes.is_empty()).then(|| Some(notes.join(" · ")));
        sale.created_at = Some(Some(at.clone()));
        sale.amount_tendered = s.amount_tendered;
        sale.change_given = s.change_given;
        sale.tip_amount = s.tip_amount;
        sale.tip_payment_method = s.tip_payment_method.clone();
        sale.payment_splits = s.payment_splits.clone();
        sale.sold_by = s.sold_by;
        sale.serve_at_handover = s.serve_at_handover;
        // What the drawer took, and no tax line: a counter sale has no service
        // charge, so the server books the till's total and flags the gap where
        // the bill had one, and refuses nothing (`till_policy::booked_at`).
        sale.total_amount = s
            .total_amount
            .flatten()
            .or_else(|| row["total_amount"].as_i64())
            .map(Some);
        sale.discount_id = s.discount_id.or(fire.discount_id);
        sale.discount_type = s.discount_type.clone().or(fire.discount_type.clone());
        sale.discount_value = s.discount_value.or(fire.discount_value);
        if sale.discount_type.clone().flatten().as_deref() == Some("none") {
            (sale.discount_id, sale.discount_type, sale.discount_value) = (None, None, None);
        } else {
            sale.discount_amount = s
                .discount_amount
                .or_else(|| row["discount_amount"].as_i64().filter(|d| *d > 0).map(Some));
            sale.discount_applied_by = s.discount_applied_by;
            sale.discount_approval_id = s.discount_approval_id;
            sale.discount_kind = s.discount_kind.clone();
            sale.discount_percent_bps = s.discount_percent_bps;
        }
        // Whoever the bill is for by now, this till's own choice included.
        let view = self.cached_ticket(&bill.bill).map(|(_, v)| v);
        sale.customer_id = s.customer_id.or_else(|| {
            let c = view.as_ref()?.customer_id.as_deref()?;
            uuid::Uuid::parse_str(c).ok().map(Some)
        });
        sale.loyalty_customer_id = s.loyalty_customer_id;
        sale.customer_name = view
            .and_then(|v| v.customer_name)
            .or(fire.customer_name.clone().flatten())
            .map(Some);

        let mint = checkout::mint_order_ref(&self.store, &till_id, &self.corrected_now().rfc3339());
        let code = checkout::device_code_or_default(&self.store);
        let device = mint.map(|(number, order_ref)| {
            sale.order_ref = Some(Some(order_ref));
            sale.order_number = i32::try_from(number).ok().map(Some);
            checkout::OrderDeviceStamp {
                device_id: self.lan_device_id(),
                device_code: code.clone(),
                order_number: number,
                verification: "unverified".into(),
            }
        });

        // The row the drawer and History read: the settle's, as a sale.
        row["id"] = json!(okey);
        row["idempotency_key"] = json!(okey);
        row["order_ref"] = json!(sale.order_ref);
        row["customer_id"] = json!(sale.customer_id);
        row[ledger::local::LOCAL_ITEMS] = serde_json::to_value(&sale.items)?;
        if let Some(d) = &device {
            row["order_number"] = json!(d.order_number);
            row["device_code"] = json!(d.device_code);
            row["display_number"] = json!(checkout::display_number(&d.device_code, d.order_number));
        }
        if let Some(o) = row.as_object_mut() {
            o.remove("open_ticket_id");
            // Named by the bill's lines, which the sale does not have.
            o.remove("serve_basis");
        }
        let total = sale.total_amount.flatten();
        let cmd = checkout::CheckoutCommand {
            request: sale,
            device,
            started_by: None,
            approval: paid.approval.clone(),
        };
        let op = NewOutboxOp {
            id: okey.clone(),
            op_type: "create_order".into(),
            idempotency_key: okey.clone(),
            payload: hub_run::beside(
                serde_json::to_string(&cmd)?,
                FROM_BILL,
                Some(json!(bill.bill)),
            ),
            event_at: at,
            depends_on_seq: self.store.live_seq_of(&till_id)?,
            user_id,
            clock_offset_ms,
            till_id: Some(till_id),
            entity_type: Some(T_ORDER.into()),
            entity_id: Some(okey.clone()),
            ..Default::default()
        };
        let told = self.told_the_owner(&bill.row, Some(&okey), total)?;
        let was = bill.row.status.clone();
        self.store.with_tx_touch(|tx, touched| {
            let still: Option<String> = tx
                .query_row(
                    "DELETE FROM outbox WHERE id=?1 AND status=?2 RETURNING id",
                    [&bill.row.id, &was],
                    |r| r.get(0),
                )
                .optional()?;
            // Sent again from somewhere else meanwhile: read it again.
            if still.is_none() {
                return Err(changed());
            }
            drop_rows(tx, with_it.iter().map(|i| &i.id))?;
            drop_rows(tx, [&format!("{}:settle", bill.bill)])?;
            ledger::local::discard(tx, T_ORDER, &bill.bill)?;
            ledger::local::commit_order(tx, &op, &row)?;
            store::enqueue_on(tx, &told)?;
            crate::sync_pull::put_kv(tx, &format!("{K_SOLD}{}", bill.bill), &okey)?;
            touched.extend(changes::tables_for_op("create_order"));
            touched.extend(changes::tables_for_op("open_ticket"));
            Ok(())
        })
        .map_err(|e| self.act_in_words(e))?;
        for r in with_it.iter().filter(|r| sent_bill(r).is_some()) {
            // In the sale's own kitchen ticket now.
            self.retract_kitchen_projection(r);
        }
        self.goes_out(&bill.row); // nothing is known of a send that is no more
        Ok(okey)
    }

    /// The payment that waits for this bill, booked as the bill's sale.
    fn payment_as_a_sale(&self, bill: &Refused, paid: &OutboxItem) -> CoreResult<String> {
        let cmd: tickets::SettleTicketCommand = serde_json::from_str(&paid.payload)?;
        let row = self
            .store
            .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, &bill.bill))?
            .unwrap_or_else(|| json!({}));
        self.take_as_a_sale(bill, &cmd, row)
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// The guest pays though the server refused the bill (or a round of it):
    /// said by the person at this Charge, for this Charge only
    /// ([`Self::charge_over`] ends it). Nothing to say of a bill that is not
    /// refused any more: it is charged as any other.
    pub fn take_refused_anyway(&self, ticket_id: String) -> Result<(), CoreError> {
        if self.refused_of(&ticket_id)?.is_empty() {
            return Ok(());
        }
        let by = self.outbox_meta().0.unwrap_or_default();
        self.push_diag(
            "warn",
            format!("refused bill {ticket_id} is charged anyway, by {by}"),
        );
        self.refused_word(&ticket_id, true);
        Ok(())
    }

    /// The guest has paid and the server refused the bill: record that payment
    /// as a sale. The bill is sent once more first; taken this time, its payment
    /// follows it. Answers the order once the server has it, and `None` while it
    /// waits to be sent.
    pub async fn record_refused_payment(
        &self,
        ticket_id: String,
    ) -> Result<Option<String>, CoreError> {
        self.refuse_sale_while_signed_out()?;
        self.send_refused(&ticket_id).await?;
        let settle = format!("{ticket_id}:settle");
        let paid = self
            .store
            .list_active_of_types(&["settle_open_ticket"])?
            .into_iter()
            .find(|i| i.id == settle);
        let mut refused = self.refused_of(&ticket_id)?;
        let whole = refused.iter().position(Refused::whole);
        let (Some(at), Some(paid)) = (whole, paid) else {
            return match self.sold_as(&ticket_id)? {
                Some(sale) => self.store.id_map_get("order", &sale),
                None => self.settled_order_id(settle),
            };
        };
        let sale = self.payment_as_a_sale(&refused.swap_remove(at), &paid)?;
        self.send_soon(vec![sale.clone()]).await;
        self.store.id_map_get("order", &sale)
    }
}
