//! The floor-side boards read from the changefeed's rows (OFFLINE_B_DESIGN
//! Phases 3–4): open bills, the kitchen feed, the delivery queue and today's
//! arrivals.
//!
//! No read here waits on the network: the rows are kept fresh by the scheduler
//! (realtime nudges, the fallback poll), and every overlay of work this device
//! has queued is applied on top. Before the branch's first complete snapshot the
//! boards show what rows exist (this device's own queued work, at least) and
//! the sync status says the branch is still downloading (`freshness`).

use std::collections::BTreeMap;

use madar_time::ext::*;
use serde_json::{json, Value};

use crate::error::CoreError;
use crate::{bookings, delivery, kds, sync_pull, tickets, MadarCore};

/// The kitchen board as [`MadarCore::kds_read`] reads it: the open tickets, the
/// ones finished a moment ago, and the amounts changed lines asked for before.
type KdsRead = (
    Vec<kds::KdsTicketView>,
    Vec<kds::KdsBoardTicket>,
    BTreeMap<String, i32>,
);

/// Open bills from the synced rows, oldest first.
pub(crate) fn open_ticket_rows(
    store: &crate::store::Store,
    branch: &str,
) -> Vec<madar_api::models::OpenTicketView> {
    let mut bills: Vec<madar_api::models::OpenTicketView> =
        sync_pull::rows_of_type(store, branch, "open_ticket")
            .into_iter()
            .filter_map(|v| serde_json::from_value(v).ok())
            .filter(|t: &madar_api::models::OpenTicketView| t.status == "open")
            .collect();
    // By the instant, as the typed field sorted (never by its text).
    bills.sort_by_key(|t| crate::time_compat::api_instant(&t.opened_at));
    bills
}

/// A delivery row as the generated model: the feed leaves out `org_id` and
/// `updated_at` (never read by the queue), which the model requires.
pub(crate) fn delivery_model(v: &Value) -> Option<madar_api::models::DeliveryOrder> {
    let mut v = v.clone();
    if v.get("org_id").map(Value::is_null).unwrap_or(true) {
        v["org_id"] = json!(uuid::Uuid::nil());
    }
    if v.get("updated_at").map(Value::is_null).unwrap_or(true) {
        v["updated_at"] = v.get("created_at").cloned().unwrap_or(Value::Null);
    }
    serde_json::from_value(v).ok()
}

/// The branch's delivery orders as this device holds them.
pub(crate) fn delivery_rows(
    store: &crate::store::Store,
    branch: &str,
) -> Vec<madar_api::models::DeliveryOrder> {
    sync_pull::rows_of_type(store, branch, "delivery")
        .iter()
        .filter_map(delivery_model)
        .collect()
}

/// The queue's side of a read of the bills ([`MadarCore::bills_waiting`]).
pub(crate) struct BillsWaiting {
    refused: Vec<crate::refused_bill::Refused>,
    pending: Vec<crate::store::OutboxItem>,
    line_voids: std::collections::HashSet<String>,
    unanswered: Vec<crate::store::OutboxItem>,
}

#[cfg(test)]
thread_local! {
    /// What a test makes happen between the two reads of [`MadarCore::bills_now`].
    pub(crate) static BETWEEN: std::cell::RefCell<Option<Box<dyn FnOnce()>>> =
        const { std::cell::RefCell::new(None) };
}

#[cfg(test)]
fn between_the_reads() {
    if let Some(happens) = BETWEEN.with(|b| b.borrow_mut().take()) {
        happens();
    }
}

/// A queued "They're here", among [`MadarCore::queued_booking_answers`].
const HERE: &str = "here";

/// How a booking stands: its row, with what this till said last on top. "They're
/// here" brings back a no-show, and changes nothing for a party seated since.
pub(crate) fn status_now<'a>(row: &'a str, said: Option<&&'static str>) -> &'a str {
    match said {
        Some(&HERE) if row == "no_show" => "confirmed",
        Some(&HERE) => row,
        Some(&said) => said,
        None => row,
    }
}

impl MadarCore {
    pub(crate) fn signed_in_branch(&self) -> Result<String, CoreError> {
        self.session_branch_id()
            .map_err(|_| CoreError::Unauthenticated {
                detail: "not signed in".into(),
            })
    }

    /// The open bills a read works from: the synced rows.
    pub(crate) fn bill_source(&self) -> Vec<madar_api::models::OpenTicketView> {
        self.session_branch_id()
            .map(|b| open_ticket_rows(&self.store, &b))
            .unwrap_or_default()
    }

    /// Apply this device's queued ticket work over a list of bills.
    #[cfg(test)]
    pub(crate) fn overlay_bills(
        &self,
        server: &[madar_api::models::OpenTicketView],
    ) -> Result<Vec<tickets::TicketView>, CoreError> {
        self.lay_over(self.bills_waiting()?, server)
    }

    /// The branch's bills as they are here now, and the synced rows under them.
    pub(crate) fn bills_now(
        &self,
    ) -> Result<
        (
            Vec<madar_api::models::OpenTicketView>,
            Vec<tickets::TicketView>,
        ),
        CoreError,
    > {
        // The queue first, the rows after. An op leaves the queue in the write
        // that puts its answer into the rows: read the other way round, a bill
        // whose answer came in between was in neither, and gone from the floor.
        // This way it may be in both, and what is in both is shown once.
        let waiting = self.bills_waiting()?;
        #[cfg(test)]
        between_the_reads();
        let rows = self.bill_source();
        let bills = self.lay_over(waiting, &rows)?;
        Ok((rows, bills))
    }

    /// What this device holds for the branch's bills that the server has not
    /// answered, read before the rows ([`Self::bills_now`]).
    pub(crate) fn bills_waiting(&self) -> Result<BillsWaiting, CoreError> {
        // What the server refused is still the shop's (`refused_bill.rs`): it is
        // laid over the read as what waits is, and marked at the end.
        let refused = self.refused_rows()?;
        let mut pending = self.store.pending()?;
        // Sent again between the two reads, a refused one is in both.
        let again: Vec<_> = refused
            .iter()
            .filter(|r| !pending.iter().any(|p| p.seq == r.row.seq))
            .map(|r| r.row.clone())
            .collect();
        pending.extend(again);
        pending.sort_by_key(|i| i.seq);
        Ok(BillsWaiting {
            refused,
            pending,
            line_voids: tickets::pending_line_voids(&self.store)?,
            unanswered: self.store.dead_unanswered()?,
        })
    }

    /// [`Self::bills_waiting`] over a read of the rows.
    pub(crate) fn lay_over(
        &self,
        waiting: BillsWaiting,
        server: &[madar_api::models::OpenTicketView],
    ) -> Result<Vec<tickets::TicketView>, CoreError> {
        let BillsWaiting {
            refused,
            pending,
            mut line_voids,
            unanswered,
        } = waiting;
        let refused_fires: Vec<&str> = refused
            .iter()
            .filter(|r| r.whole())
            .map(|r| r.bill.as_str())
            .collect();
        // A peer's queued line voids take the plate off here too.
        for env in pending
            .iter()
            .filter(|i| i.op_type == "lan_mirror")
            .filter_map(|i| serde_json::from_str::<Value>(&i.payload).ok())
            .filter(|e| e.get("op").and_then(Value::as_str) == Some("void_ticket_line"))
        {
            if let Some(item) = env.get("item_id").and_then(Value::as_str) {
                line_voids.insert(item.to_string());
            }
        }
        let sc_taxable = self.service_charge_taxable();
        let mut out: Vec<tickets::TicketView> = server
            .iter()
            .filter(|v| v.status != "settled" && v.status != "voided")
            .map(|v| tickets::to_view_with(v, false, &line_voids, sc_taxable))
            .collect();
        // A LAN peer's ticket work this device mirrors for durability (`lan_mirror`
        // rows carry the peer's replay envelope): a bill a waiter fired on another
        // tablet shows here while the cloud is out of reach, and a peer's settle or
        // void clears it, exactly like this device's own queued work.
        let mirrored: Vec<Value> = pending
            .iter()
            .filter(|i| i.op_type == "lan_mirror")
            .filter_map(|i| serde_json::from_str::<Value>(&i.payload).ok())
            .collect();
        // A payment the server never answered was still taken, here or on the
        // peer it is backed up for: the bill is not asked for again. One it
        // refused brings the bill back, to be looked at and charged.
        let cleared: std::collections::HashSet<String> = pending
            .iter()
            .filter(|i| {
                matches!(
                    i.op_type.as_str(),
                    "settle_open_ticket" | "void_ticket" | "void_open_ticket"
                )
            })
            .filter_map(|i| {
                serde_json::from_str::<Value>(&i.payload)
                    .ok()
                    .and_then(|v| {
                        v.get("ticket_id")
                            .and_then(|t| t.as_str())
                            .map(String::from)
                    })
                    // Paid, and the bill it pays was refused: nobody has the
                    // money's sale yet, so the bill is still to be looked at.
                    .filter(|t| {
                        i.op_type != "settle_open_ticket" || !refused_fires.contains(&t.as_str())
                    })
            })
            .chain(
                mirrored
                    .iter()
                    .filter(|e| {
                        matches!(
                            e.get("op").and_then(Value::as_str),
                            Some("settle_open_ticket" | "void_open_ticket")
                        )
                    })
                    .filter_map(|e| e.get("ticket_id").and_then(Value::as_str).map(String::from)),
            )
            .chain(unanswered.iter().filter_map(|i| {
                let v: Value = serde_json::from_str(&i.payload).ok()?;
                let op = match i.op_type.as_str() {
                    "lan_mirror" => v.get("op")?.as_str()?,
                    own => own,
                };
                (op == "settle_open_ticket")
                    .then(|| v.get("ticket_id")?.as_str().map(String::from))
                    .flatten()
            }))
            // One bill, two ids: the till's own it was paid under, and the
            // server's it comes back with once its fire has landed.
            .flat_map(|id| [self.server_ticket_id(&id), id])
            .collect();
        // Bills settled or voided on this device and still queued are gone here.
        out.retain(|t| !cleared.contains(&t.id));
        // Whoever fired it, not whoever is signed in by now.
        let me = self.current_session();
        let waiter = |id: Option<&str>| {
            match (id, &me) {
                (Some(id), Some(s)) if s.user_id == id => Some(s.display_name.clone()),
                (Some(id), _) => crate::session::bundle_person_name(&self.store, id),
                (None, s) => s.as_ref().map(|s| s.display_name.clone()),
            }
            .filter(|s| !s.is_empty())
        };
        let policy = self.current_session().map(|s| s.tax_policy());
        let (names, option_prices) = self.menu_names_and_option_prices();
        for item in pending.iter().filter(|i| i.op_type == "open_ticket") {
            if let Ok(cmd) = serde_json::from_str::<tickets::FireTicketCommand>(&item.payload) {
                if cleared.contains(&cmd.ticket_id) || out.iter().any(|t| t.id == cmd.ticket_id) {
                    continue;
                }
                // The server's copy is the bill, open or closed by now. While
                // the answer that says so is being written, this one still is.
                let landed = self.server_ticket_id(&cmd.ticket_id);
                if landed != cmd.ticket_id
                    && (item.status != "inflight" || out.iter().any(|t| t.id == landed))
                {
                    continue;
                }
                let mut bill = crate::queued_ticket_view(
                    &cmd,
                    &item.event_at,
                    waiter(item.user_id.as_deref()),
                    &names,
                    &option_prices,
                    policy.as_ref(),
                );
                bill.maybe_there = self.maybe_there(item);
                out.push(bill);
            }
        }
        for (item, env) in pending
            .iter()
            .filter(|i| i.op_type == "lan_mirror")
            .filter_map(|i| {
                serde_json::from_str::<Value>(&i.payload)
                    .ok()
                    .map(|e| (i, e))
            })
            .filter(|(_, e)| e.get("op").and_then(Value::as_str) == Some("fire_open_ticket"))
        {
            let Ok(request) = serde_json::from_value::<madar_api::models::CreateOpenTicketRequest>(
                env["request"].clone(),
            ) else {
                continue;
            };
            let Some(ticket_id) = request.idempotency_key.flatten().map(|u| u.to_string()) else {
                continue;
            };
            if cleared.contains(&ticket_id) || out.iter().any(|t| t.id == ticket_id) {
                continue;
            }
            let cmd = tickets::FireTicketCommand { ticket_id, request };
            out.push(crate::queued_ticket_view(
                &cmd,
                &item.event_at,
                env.get("teller_id")
                    .and_then(Value::as_str)
                    .and_then(|id| waiter(Some(id))),
                &names,
                &option_prices,
                policy.as_ref(),
            ));
        }
        self.overlay_rounds(server, &pending, &mut out);
        self.overlay_late_bills(&pending, &mut out);
        self.overlay_moves(&pending, &mut out);
        self.mark_refused(&refused, &mut out)?;
        self.mark_sold(server, &mut out)?;
        let may_be_paid = self.may_be_paid(server)?;
        for t in out.iter_mut().filter(|t| may_be_paid.contains(&t.id)) {
            t.maybe_there = true;
        }
        Ok(self.with_ticket_customers(out))
    }

    /// Moves still on their way: the bills each one carried, on the table it
    /// gave them. Laid over the read and never written into the synced rows, so
    /// a move the server refuses leaves every bill where the server has it.
    /// A party that left without paying ("They've left"), or was never there
    /// ("Not here yet"), keeps its bill, at no table.
    fn overlay_moves(&self, pending: &[crate::store::OutboxItem], out: &mut [tickets::TicketView]) {
        for item in pending {
            let gone = match item.op_type.as_str() {
                "seat_booking" => {
                    serde_json::from_str::<bookings::SeatBookingCommand>(&item.payload)
                        .map(|c| c.gone_bills)
                }
                "unseat_booking" => {
                    serde_json::from_str::<bookings::UnseatBookingCommand>(&item.payload)
                        .map(|c| c.gone_bills)
                }
                _ => Ok(Vec::new()),
            };
            if let Ok(gone) = gone {
                for bill in gone {
                    let landed = self.server_ticket_id(&bill);
                    if let Some(t) = out.iter_mut().find(|t| t.id == bill || t.id == landed) {
                        t.table_id = None;
                    }
                }
            }
            if item.op_type != "swap_tables" {
                continue;
            }
            let Ok(cmd) = serde_json::from_str::<crate::held::SwapCommand>(&item.payload) else {
                continue;
            };
            for (bill, table) in cmd.bills {
                let landed = self.server_ticket_id(&bill);
                if let Some(t) = out.iter_mut().find(|t| t.id == bill || t.id == landed) {
                    t.table_id = Some(table);
                }
            }
        }
    }

    /// The server took the move: its bills are on their new tables from here on,
    /// not only once the feed says so.
    pub(crate) fn note_moved_bills(&self, item: &crate::store::OutboxItem) {
        let Some(branch) = self.sync_branch() else {
            return;
        };
        let Ok(cmd) = serde_json::from_str::<crate::held::SwapCommand>(&item.payload) else {
            return;
        };
        for (bill, table) in cmd.bills {
            let id = self.server_ticket_id(&bill);
            let moved = json!({ "table_id": table });
            let _ = sync_pull::fold_answer(&self.store, &branch, "open_ticket", &id, &moved);
        }
    }

    /// An open bill the server answered and the feed has not brought yet.
    fn keep_answered_bill(&self, branch: &str, bill: &Value) {
        let Some(id) = bill["id"].as_str() else {
            return;
        };
        if bill["status"] == "open"
            && bill["branch_id"].as_str() == Some(branch)
            && !self.bill_source().iter().any(|v| v.id.to_string() == id)
        {
            let _ = sync_pull::put_answer(&self.store, branch, "open_ticket", id, bill);
        }
    }

    /// What a queued line needs of the menu: each item's name, and what each
    /// paid option costs, by id.
    fn menu_names_and_option_prices(
        &self,
    ) -> (
        std::collections::HashMap<String, String>,
        std::collections::HashMap<String, i64>,
    ) {
        let items = self.list_menu_items().unwrap_or_default();
        let options = items
            .iter()
            .flat_map(|m| &m.optional_fields)
            .map(|o| (o.id.clone(), o.price_minor))
            .collect();
        (items.into_iter().map(|m| (m.id, m.name)).collect(), options)
    }

    /// Rounds still on their way — this device's own queued rounds and a peer's
    /// mirrored ones — on the bill they belong to: their lines (named from the
    /// catalogue, as the server will), the bill re-priced through the same engine
    /// as a line void. A round the server already shows is not added twice: its
    /// items are among those of the rounds fired since it was queued, leaving out
    /// a round the order flow names as another one.
    ///
    /// ponytail: where the branch has no order flow, another tablet's round of the
    /// very same items counts as this one; the feed naming each round's key would
    /// settle it.
    fn overlay_rounds(
        &self,
        server: &[madar_api::models::OpenTicketView],
        pending: &[crate::store::OutboxItem],
        out: &mut [tickets::TicketView],
    ) {
        let rounds = pending_rounds(pending);
        if rounds.is_empty() {
            return;
        }
        let (names, option_prices) = self.menu_names_and_option_prices();
        let instant = |t: &str| madar_time::wire::parse_rfc3339(t);
        for (ticket, id, req, at) in rounds {
            // Queued under the till's own id, on a bill whose fire has landed.
            let ticket = self.server_ticket_id(&ticket);
            let Some(bill) = out.iter_mut().find(|t| t.id == ticket) else {
                continue;
            };
            let queued_at = instant(&at);
            let unit = uuid::Uuid::parse_str(&id)
                .ok()
                .map(|key| madar_flow::ids::unit_id(key).to_string());
            let units = self.round_units_of_ticket(&ticket);
            let mut since: Vec<(Option<&str>, i32)> = bill
                .lines
                .iter()
                .filter(|l| !l.id.is_empty()) // a round added here just now
                .filter(|l| {
                    matches!((instant(&l.round_fired_at), queued_at), (Some(f), Some(q)) if f >= q)
                })
                .filter(|l| {
                    units
                        .get(&l.round_number)
                        .is_none_or(|u| Some(u) == unit.as_ref())
                })
                .map(|l| (l.menu_item_id.as_deref(), l.qty))
                .collect();
            let server_has_it = req.items.iter().all(|it| {
                let id = it.menu_item_id.flatten().map(|u| u.to_string());
                let found = since
                    .iter()
                    .position(|l| *l == (id.as_deref(), it.quantity));
                found.map(|i| since.swap_remove(i)).is_some()
            });
            if server_has_it {
                continue;
            }
            let round_number = bill.lines.iter().map(|l| l.round_number).max().unwrap_or(0) + 1;
            let mut added = 0i64;
            for it in &req.items {
                let menu_item_id = it.menu_item_id.flatten().map(|u| u.to_string());
                let line_total = crate::checkout::wire_line_total(it, &option_prices);
                added += line_total;
                bill.lines.push(tickets::TicketLineView {
                    id: String::new(),
                    name: menu_item_id
                        .as_ref()
                        .and_then(|m| names.get(m).cloned())
                        .unwrap_or_else(|| "Item".into()),
                    menu_item_id,
                    qty: it.quantity,
                    size_label: crate::cart::real_size(it.size_label.clone().flatten()),
                    modifiers: Vec::new(),
                    line_total_minor: line_total,
                    voided: false,
                    round_number,
                    round_fired_at: at.clone(),
                    is_combo: it.combo.as_ref().is_some_and(Option::is_some),
                    note: crate::checkout::note_text(it.notes.clone().flatten().as_deref()),
                });
            }
            bill.subtotal_minor += added;
            if let Some(b) = bill.bill.as_ref() {
                let (dt, dv) = server
                    .iter()
                    .find(|v| v.id.to_string() == ticket)
                    .map(tickets::waiter_discount)
                    .unwrap_or((None, None));
                // From the BILL's subtotal, as `to_view_with` does: a QR
                // table's bill is net of its deals, the ticket's sum is not.
                bill.bill = Some(tickets::reprice_with(
                    b,
                    b.subtotal_minor + added,
                    dt.as_deref(),
                    dv,
                    false,
                ));
            }
            bill.queued_offline = true;
        }
    }

    /// Where the branch has a hub: a round that came after its bill was paid or
    /// voided is on a bill of its own (`madar_sync::late`), and the cashier has
    /// to charge it before the party leaves, with no internet too. Drawn from
    /// the shop's log until the server's row is here.
    fn overlay_late_bills(
        &self,
        pending: &[crate::store::OutboxItem],
        out: &mut Vec<tickets::TicketView>,
    ) {
        let late = self.hub_late_bills();
        if late.is_empty() {
            return;
        }
        let here: Vec<_> = out.iter().map(|t| self.hub_bill_key(&t.id)).collect();
        let rounds = pending_rounds(pending);
        let (names, option_prices) = self.menu_names_and_option_prices();
        let policy = self.current_session().map(|s| s.tax_policy());
        let Ok(branch) = self.lan_branch() else {
            return;
        };
        let Ok(branch) = uuid::Uuid::parse_str(&branch) else {
            return;
        };
        for bill in late.into_iter().filter(|b| !here.contains(&b.key)) {
            let mut on_it = rounds.iter().filter(|r| bill.rounds.contains(&r.1));
            let Some((_, _, first, at)) = on_it.next() else {
                continue;
            };
            let mut items = first.items.clone();
            items.extend(on_it.flat_map(|r| r.2.items.clone()));
            let mut request = madar_api::models::CreateOpenTicketRequest::new(branch, items);
            // Another party may have the table by now.
            let free = bill
                .table
                .as_ref()
                .filter(|t| out.iter().all(|o| o.table_id.as_ref() != Some(*t)));
            request.table_id = free.and_then(|t| uuid::Uuid::parse_str(t).ok()).map(Some);
            let cmd = tickets::FireTicketCommand {
                ticket_id: bill.key.to_string(),
                request,
            };
            let mut view =
                crate::queued_ticket_view(&cmd, at, None, &names, &option_prices, policy.as_ref());
            view.added_after_payment = Some(
                crate::held::table_label(&self.store, bill.table.as_deref())
                    .or(bill.came_after)
                    .unwrap_or_default(),
            );
            view.added_after_void = bill.voided.then_some(true);
            out.push(view);
        }
    }

    /// The branch's open bills (newest first) with this device's queued fires,
    /// line voids, settles and voids applied.
    pub async fn list_open_tickets(&self) -> Result<Vec<tickets::TicketView>, CoreError> {
        let branch = self.signed_in_branch()?;
        let waiting = self.bills_waiting()?;
        self.lay_over(waiting, &open_ticket_rows(&self.store, &branch))
    }

    /// One bill (the detail screen), as the floor and Charge show it
    /// ([`Self::cached_ticket`]); the server only for a bill not held here.
    pub async fn get_ticket(&self, ticket_id: String) -> Result<tickets::TicketView, CoreError> {
        let branch = self.signed_in_branch()?;
        if let Some((_, view)) = self.cached_ticket(&ticket_id) {
            return Ok(self.with_ticket_customers(vec![view]).remove(0));
        }
        // A bill fired elsewhere a moment ago that the feed has not brought yet:
        // asked of the server online, under the read timeout.
        if !self.current_session().map(|s| s.online).unwrap_or(false) {
            return Err(CoreError::Offline {
                detail: "this bill is not on this device yet".into(),
            });
        }
        use madar_api::apis::open_tickets_api as ot;
        let config = self.api.config();
        let v = crate::ledger_ops::within(ot::get_open_ticket(
            &config,
            ot::GetOpenTicketParams { id: ticket_id },
        ))
        .await?;
        // Shown, so it can be charged: at this price, not only once the feed comes.
        self.keep_answered_bill(&branch, &serde_json::to_value(&v)?);
        let view = tickets::to_view_with(
            &v,
            false,
            &tickets::pending_line_voids(&self.store)?,
            self.service_charge_taxable(),
        );
        Ok(self.with_ticket_customers(vec![view]).remove(0))
    }

    /// The kitchen board: open kitchen tickets (for a station: those with work
    /// still on it), with LAN-relayed fires and queued bumps overlaid.
    pub async fn kds_list(
        &self,
        station_id: Option<String>,
    ) -> Result<Vec<kds::KdsTicketView>, CoreError> {
        let (mut open, _, was) = self.kds_read(station_id)?;
        let locale = self.current_locale();
        for t in &mut open {
            kds::say_changes(t, &was, &locale);
        }
        Ok(open)
    }

    /// The kitchen screen's board (sweep APPS-W2-1): what [`Self::kds_list`]
    /// shows, plus the tickets the kitchen finished in the last
    /// [`kds::FINISHED_WINDOW_MS`] — the server's closed by their last bump
    /// (the feed keeps them 12 h) and this device's LAN copies gone done — each
    /// with when, so the Expo's Ready lane and Recall can show them. A recall
    /// still queued reopens one here at once.
    pub async fn kds_board(
        &self,
        station_id: Option<String>,
    ) -> Result<Vec<kds::KdsBoardTicket>, CoreError> {
        let (open, finished, was) = self.kds_read(station_id)?;
        let mut out: Vec<kds::KdsBoardTicket> = open
            .into_iter()
            .map(|ticket| kds::KdsBoardTicket {
                ticket,
                finished_at: None,
            })
            .collect();
        out.extend(finished);
        let locale = self.current_locale();
        for t in &mut out {
            kds::say_changes(&mut t.ticket, &was, &locale);
        }
        Ok(out)
    }

    /// The open board, and what was finished within the window. One read of
    /// the synced rows and the LAN copies for both. And what the lines changed
    /// since asked for before, by their ids.
    fn kds_read(&self, station_id: Option<String>) -> Result<KdsRead, CoreError> {
        let branch = self.signed_in_branch()?;
        let now_ms = self.corrected_now_ms();
        let all = sync_pull::rows_of_type(&self.store, &branch, "kitchen_ticket");
        let mut was: BTreeMap<String, i32> = all
            .iter()
            .filter_map(|v| v.get("items")?.as_array())
            .flatten()
            .filter_map(|l| {
                let was = l.pointer("/line/was_qty")?.as_i64()?;
                Some((l.get("id")?.as_str()?.to_string(), was.try_into().ok()?))
            })
            .collect();
        // A cart sent again over the shop's network after the server's row: the
        // later send is the order, until the row has it too.
        let held = crate::lan_kds_read(&self.store);
        let none = std::collections::HashSet::new();
        let ahead: std::collections::HashMap<String, kds::KdsTicketView> = all
            .iter()
            .filter_map(|v| {
                let id = v.get("id").and_then(Value::as_str)?;
                let copy = held.iter().find(|t| t.id == id)?;
                let row = crate::open_cart_row(v)?;
                (crate::lan_row_behind(&self.store, &row, copy)
                    && crate::lan_copy_live(&self.store, &branch, copy, now_ms, Some(&none)))
                .then(|| (id.to_string(), row))
            })
            .collect();
        for t in held.iter().filter(|t| ahead.contains_key(&t.id)) {
            // Not the row's words on a line the copy changed again.
            for l in &t.items {
                was.remove(&l.id);
            }
        }
        let copies = crate::lan_kds_was(&self.store);
        was.extend(copies.into_iter().filter(|(line, _)| {
            let on = held.iter().find(|t| t.items.iter().any(|l| l.id == *line));
            on.is_some_and(|t| ahead.contains_key(&t.id) || !all.iter().any(|v| v["id"] == t.id))
        }));
        // Every ticket the server knows, in ANY state: a LAN copy gives way to
        // it even when the board won't show it (closed by its last bump, voided,
        // nothing left at this station), or the stale copy came back as a ghost
        // with every line unbumped once its queued bumps had drained.
        //
        // Except a counter sale the server recorded closed `settled` at birth
        // (replayed more than 30 min late): its LAN copy stays until a cook
        // bumps it or it ages out, so a ticket the kitchen may still be making
        // never leaves the board (review S2, the coordinator's rule).
        let synced: std::collections::HashSet<String> = all
            .iter()
            .filter(|v| crate::server_row_supersedes(v))
            .filter_map(|v| v.get("id").and_then(Value::as_str).map(str::to_string))
            .filter(|id| !ahead.contains_key(id))
            .collect();
        // Which station a line counts for: its own while that station is still
        // an active one here, else the default station (sweep APPS-U3: a line on
        // a station deleted since showed on no board).
        // The stations only: the whole menu is not read on every board
        // refresh (review N8).
        let stations = self.routing_stations();
        let at_station = |line_station: Option<&str>| -> Option<String> {
            match line_station {
                Some(s)
                    if stations.is_empty() || stations.iter().any(|k| k.id == s && k.is_active) =>
                {
                    Some(s.to_string())
                }
                _ => stations
                    .iter()
                    .find(|k| k.is_default && k.is_active)
                    .map(|k| k.id.clone()),
            }
        };
        let wanted = station_id
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok())
            .map(|u| u.to_string());
        let works_here = |t: &kds::KdsTicketView, unbumped_only: bool| -> bool {
            wanted.as_deref().is_none_or(|st| {
                t.items
                    .iter()
                    .filter(|l| !unbumped_only || !l.bumped)
                    .any(|l| at_station(l.station_id.as_deref()).as_deref() == Some(st))
            })
        };
        // What a void took off before it reached the server, until the server's
        // row is newer than that. A cart's row never knows of its sale's void.
        let carts: std::collections::HashSet<String> = all
            .iter()
            .filter(|v| v.get("source_type").and_then(Value::as_str) == Some("cart"))
            .filter_map(|v| v.get("id").and_then(Value::as_str).map(str::to_string))
            .collect();
        let row_seqs = self.kitchen_row_seqs(&branch);
        let off = crate::lan_kds_called_off(&self.store);
        let called_off = |id: &str, ticket: &str| {
            off.get(id).is_some_and(|seq| {
                row_seqs.get(ticket).is_none_or(|r| r <= seq)
                    || (id == ticket && carts.contains(ticket))
            })
        };
        let finished_since = now_ms - kds::FINISHED_WINDOW_MS;
        let mut open: Vec<madar_api::models::KitchenTicketView> = Vec::new();
        let mut finished: Vec<kds::KdsBoardTicket> = Vec::new();
        for v in all {
            let closed_at = v
                .get("closed_at")
                .and_then(Value::as_str)
                .map(str::to_string);
            let reason = v
                .get("close_reason")
                .and_then(Value::as_str)
                .map(str::to_string);
            let Ok(t) = serde_json::from_value::<madar_api::models::KitchenTicketView>(v) else {
                continue;
            };
            let id = t.id.to_string();
            if t.status == "voided" || called_off(&id, &id) || ahead.contains_key(&id) {
                continue;
            }
            match closed_at {
                None => open.push(t),
                // Closed by the kitchen's own last bump, a moment ago.
                Some(at)
                    if reason.as_deref() == Some("bumped")
                        && crate::time_compat::api_instant(&at)
                            .is_some_and(|i| i.unix_millis() >= finished_since) =>
                {
                    finished.push(kds::KdsBoardTicket {
                        ticket: kds::ticket_view(&t),
                        finished_at: Some(at),
                    })
                }
                Some(_) => {}
            }
        }
        open.sort_by_key(|t| crate::time_compat::api_instant(&t.created_at));
        let mut out: Vec<kds::KdsTicketView> = open.iter().map(kds::ticket_view).collect();
        out.retain(|t| works_here(t, true));
        let mut lan = held;
        let before = lan.len();
        lan.retain(|t| crate::lan_copy_live(&self.store, &branch, t, now_ms, Some(&synced)));
        let mut changed = lan.len() != before;
        for t in lan.iter_mut() {
            if let Some(row) = ahead.get(&t.id) {
                changed |= crate::lan_kds_follow_row(&self.store, row, t);
            }
        }
        if changed {
            crate::lan_kds_write(&self.store, &lan, now_ms);
        }
        // A copy with every line done is off the board, as a server ticket is
        // when its last bump closes it (from madar #21); the kitchen screen's
        // read keeps it a while.
        let mut done_at = crate::lan_kds_done_at(&self.store);
        if lan
            .iter()
            .any(|t| crate::lan_copy_done(t) && !done_at.contains_key(&t.id))
        {
            // A copy that went done before its time was kept: stamped now.
            crate::lan_kds_write(&self.store, &lan, now_ms);
            done_at = crate::lan_kds_done_at(&self.store);
        }
        // Called off, or the row's own age and number while the row is there.
        lan.retain(|t| !called_off(&t.id, &t.id));
        for t in lan.iter_mut() {
            if let Some(row) = ahead.get(&t.id) {
                t.created_at = row.created_at.clone();
                t.kitchen_ref = t.kitchen_ref.take().or_else(|| row.kitchen_ref.clone());
            }
        }
        let cart_copies: std::collections::HashSet<String> = lan
            .iter()
            .filter(|t| t.source_type == "order")
            .map(|t| t.id.clone())
            .collect();
        let (lan_done, lan_open): (Vec<_>, Vec<_>) =
            lan.into_iter().partition(crate::lan_copy_done);
        let lan_open: Vec<kds::KdsTicketView> = lan_open
            .into_iter()
            .filter(|t| works_here(t, true))
            .collect();
        kds::overlay_lan_tickets(&mut out, lan_open);
        for t in lan_done {
            let at = done_at.get(&t.id).cloned();
            let recent = at
                .as_deref()
                .and_then(madar_time::wire::parse_rfc3339)
                .is_none_or(|d| d.unix_millis() >= finished_since);
            if recent {
                finished.push(kds::KdsBoardTicket {
                    ticket: t,
                    finished_at: at,
                });
            }
        }
        finished.retain(|f| works_here(&f.ticket, false));
        // The latest tap on each dish: this device's own queued ones, except
        // where another screen tapped later; that one, until the server's row of
        // the ticket is newer than when it was heard.
        let heard = self.heard_taps();
        let mut bumps = self.pending_bumps();
        bumps.retain(|(line, _, dish)| {
            heard
                .get(line)
                .is_none_or(|(_, _, other)| !self.one_tapped_dish(dish, other))
        });
        let lay_taps = |t: &mut kds::KdsTicketView| {
            let row = row_seqs.get(&t.id);
            let mut taps: Vec<(String, bool)> = Vec::new();
            // A press may put the next line there (more than the cook made), which
            // has its own taps.
            let mut next = 0;
            while let Some(l) = t.items.get(next).cloned() {
                next += 1;
                // Made as the screen showed it: the row may ask for more by now.
                let mut made: Vec<i32> = Vec::new();
                let same = |dish: &Option<kds::TapDish>| {
                    self.one_tapped_dish(dish, &Some(kds::TapDish::of(&l)))
                };
                let own = bumps.iter().filter(|(id, _, d)| *id == l.id && same(d));
                for (id, bumped, dish) in own {
                    taps.push((id.clone(), *bumped));
                    let showed = dish.as_ref().and_then(|d| d.qty).filter(|_| *bumped);
                    made.extend(showed);
                }
                // A LAN copy took another screen's tap when it was heard.
                if let Some((bumped, seq, dish)) = heard.get(&l.id) {
                    if row.is_some_and(|r| r <= seq) && same(dish) {
                        taps.push((l.id.clone(), *bumped));
                        let showed = dish.as_ref().and_then(|d| d.qty).filter(|_| *bumped);
                        made.extend(showed);
                    }
                }
                for showed in made {
                    kds::press_line(&mut t.items, &l.id, true, Some(showed));
                }
            }
            kds::overlay_pending_bumps(std::slice::from_mut(t), &taps);
        };
        // Not on a cart's LAN copy: it took each tap when it was made, on the dish
        // that stood there then, and another may stand there by now.
        out.iter_mut()
            .filter(|t| !cart_copies.contains(&t.id))
            .for_each(lay_taps);
        // A finished ticket a queued recall reopened is open again here.
        let mut back = Vec::new();
        let mut done = Vec::new();
        for mut f in finished {
            if !cart_copies.contains(&f.ticket.id) {
                lay_taps(&mut f.ticket);
            }
            if f.ticket.items.iter().all(|l| l.bumped) {
                done.push(f);
            } else {
                back.push(f.ticket);
            }
        }
        out.extend(back);
        // A dish taken off its bill is not cooked; one already made stays, as at
        // the server.
        out.retain_mut(|t| {
            let (ticket, dishes) = (t.id.clone(), t.items.len());
            t.items.retain(|l| l.bumped || !called_off(&l.id, &ticket));
            if t.items.len() == dishes {
                return true;
            }
            if t.items.iter().all(|l| l.bumped) {
                t.status = "ready".into();
            }
            !t.items.is_empty() && works_here(t, true)
        });
        kds::sort_feed(&mut out);
        Ok((out, done, was))
    }

    /// The dish on the line a cook taps, as the board shows it, where another
    /// may take its place ([`kds::TapDish`]): never on a bill's round.
    pub(crate) fn tapped_dish(&self, line: &str) -> Option<kds::TapDish> {
        let (open, finished, _) = self.kds_read(None).ok()?;
        open.iter()
            .chain(finished.iter().map(|f| &f.ticket))
            .filter(|t| t.source_type != "open_ticket")
            .flat_map(|t| &t.items)
            .find(|l| l.id == line)
            .map(kds::TapDish::of)
    }

    /// One ticket as the board shows it, open or finished a moment ago.
    pub(crate) fn board_ticket(&self, id: &str) -> Option<kds::KdsTicketView> {
        let (open, finished, _) = self.kds_read(None).ok()?;
        open.into_iter()
            .chain(finished.into_iter().map(|f| f.ticket))
            .find(|t| t.id == id)
    }

    /// How new the server's row of each kitchen ticket is, from the feed or
    /// from a peer.
    fn kitchen_row_seqs(&self, branch: &str) -> std::collections::HashMap<String, i64> {
        self.store
            .with_conn(|c| {
                let mut st = c.prepare_cached(
                    "SELECT id, MAX(seq, COALESCE(peer_seq, 0)) FROM sync_rows WHERE branch_id=?1 AND type='kitchen_ticket'",
                )?;
                let rows = st.query_map([branch], |r| Ok((r.get(0)?, r.get(1)?)))?;
                Ok(rows.collect::<Result<_, _>>()?)
            })
            .unwrap_or_default()
    }

    /// The branch's base prep minutes: the synced branch settings, else the
    /// last settings read.
    pub(crate) fn prep_minutes(&self) -> i64 {
        self.session_branch_id()
            .ok()
            .and_then(|b| {
                sync_pull::rows_of_type(&self.store, &b, "branch_settings")
                    .into_iter()
                    .find(|v| v.get("id").and_then(Value::as_str) == Some(b.as_str()))
            })
            .and_then(|v| v.get("delivery_prep_minutes").and_then(Value::as_i64))
            .unwrap_or_else(|| self.cached_prep_minutes())
    }

    /// The server answered this device's own write on an online order (a step,
    /// the prep time, a cancel, the finalize): its row now says so, so the
    /// queue's next local read shows the answer and not the row as it was
    /// (`sync_pull::fold_answer`). Best effort: the feed brings the same row.
    pub(crate) fn fold_delivery_answer(&self, o: &madar_api::models::DeliveryOrder) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        if let Ok(answer) = serde_json::to_value(o) {
            let _ = sync_pull::fold_answer(
                &self.store,
                &branch,
                "delivery",
                &o.id.to_string(),
                &answer,
            );
        }
    }

    /// The delivery queue (newest first), filtered by a comma-separated status list.
    pub async fn list_delivery_orders(
        &self,
        status: Option<String>,
    ) -> Result<Vec<delivery::DeliveryOrderView>, CoreError> {
        let branch = self.signed_in_branch()?;
        let wanted: Option<Vec<String>> = status.as_deref().map(|s| {
            s.split(',')
                .map(|x| x.trim().to_string())
                .filter(|x| !x.is_empty())
                .collect()
        });
        let loc = self.current_locale();
        let prep = self.prep_minutes();
        let mut rows = delivery_rows(&self.store, &branch);
        rows.retain(|o| {
            wanted
                .as_ref()
                .is_none_or(|w| w.iter().any(|s| s == &o.status))
        });
        rows.sort_by_key(|o| std::cmp::Reverse(crate::time_compat::api_instant(&o.created_at)));
        let new: Vec<delivery::DeliveryOrderView> = rows
            .iter()
            .map(|o| self.localize_delivery(delivery::order_view(o, &loc, prep)))
            .collect();
        Ok(new)
    }

    /// The branch's booked guests' notes and phone, by booking id, from the
    /// synced rows. Empty for a person without `bookings.read` (owner,
    /// 2026-12-28): their words and number are not everyone's to read.
    pub(crate) fn booking_guests(
        &self,
    ) -> std::collections::HashMap<String, crate::held::GuestDetails> {
        #[derive(serde::Deserialize)]
        struct Row {
            id: String,
            #[serde(default)]
            guest_phone: Option<String>,
            #[serde(default)]
            notes: Option<String>,
        }
        if !self.can("bookings.read".into()) {
            return Default::default();
        }
        let Ok(branch) = self.signed_in_branch() else {
            return Default::default();
        };
        sync_pull::rows_of_type(&self.store, &branch, "booking")
            .into_iter()
            .filter_map(|v| serde_json::from_value::<Row>(v).ok())
            .map(|r| (r.id, crate::held::GuestDetails::new(r.notes, r.guest_phone)))
            .collect()
    }

    /// What this till has said of its bookings and the server has not confirmed,
    /// folded in the order it was said: `booking id -> status`, for
    /// [`status_now`].
    pub(crate) fn queued_booking_answers(&self) -> BTreeMap<String, &'static str> {
        let mut said: BTreeMap<String, &'static str> = BTreeMap::new();
        for item in self.store.pending().unwrap_or_default() {
            match item.op_type.as_str() {
                "seat_booking" => {
                    if let Ok(c) =
                        serde_json::from_str::<bookings::SeatBookingCommand>(&item.payload)
                    {
                        said.insert(c.booking_id, "seated");
                    }
                }
                "unseat_booking" => {
                    if let Ok(c) =
                        serde_json::from_str::<bookings::UnseatBookingCommand>(&item.payload)
                    {
                        said.insert(c.booking_id, "confirmed");
                    }
                }
                "no_show_booking" => {
                    if let Ok(c) =
                        serde_json::from_str::<bookings::NoShowBookingCommand>(&item.payload)
                    {
                        said.insert(c.booking_id, "no_show");
                    }
                }
                // Here after all: it takes back a no-show said before it.
                crate::clash::ARRIVED_OP => {
                    if let Ok(c) =
                        serde_json::from_str::<bookings::SeatBookingCommand>(&item.payload)
                    {
                        let now = match said.get(&c.booking_id) {
                            None => HERE,
                            Some(&"no_show") => "confirmed",
                            Some(&before) => before,
                        };
                        said.insert(c.booking_id, now);
                    }
                }
                // A bill fired for the booking seats the party.
                "open_ticket" => {
                    if let Some(b) =
                        serde_json::from_str::<tickets::FireTicketCommand>(&item.payload)
                            .ok()
                            .and_then(|c| c.request.booking_id.flatten())
                    {
                        said.insert(b.to_string(), "seated");
                    }
                }
                _ => {}
            }
        }
        said
    }

    /// Today's active bookings (earliest first), with this device's queued seat /
    /// no-show answers applied. A guest's phone and notes only reach a person
    /// with `bookings.read`.
    pub fn list_arrivals(&self) -> Result<Vec<bookings::BookingView>, CoreError> {
        let branch = self.signed_in_branch()?;
        let tz = crate::timefmt::branch_tz(&self.store);
        // The branch's day on the server-corrected clock, not the device's.
        let today = madar_time::today_in(tz, self.corrected_now());
        let (from, to) = crate::timefmt::local_day_bounds(tz, today);
        // What newer servers add to a booking's row.
        #[derive(serde::Deserialize, Default)]
        struct Guest {
            #[serde(default)]
            table_chosen: bool,
            #[serde(default)]
            arrived_at: Option<String>,
            #[serde(default)]
            on_the_way_at: Option<String>,
            #[serde(default)]
            expected_at: Option<String>,
        }
        let loc = self.current_locale();
        let here = self.queued_arrivals();
        let answered = self.queued_booking_answers();
        let mut list: Vec<bookings::BookingView> =
            sync_pull::rows_of_type(&self.store, &branch, "booking")
                .into_iter()
                .filter_map(|v| {
                    let b = serde_json::from_value(v.clone()).ok()?;
                    Some((b, serde_json::from_value(v).unwrap_or_default()))
                })
                .filter(|(b, _): &(madar_api::models::BookingView, Guest)| {
                    let at = |s: &str| crate::time_compat::api_instant(s);
                    at(&b.starts_at).is_some_and(|s| s < to)
                        && at(&b.ends_at).is_some_and(|e| e > from)
                })
                .map(|(b, guest)| {
                    let mut view = bookings::BookingView::from(b);
                    view.status = status_now(&view.status, answered.get(&view.id)).to_string();
                    view.chosen = guest
                        .table_chosen
                        .then(|| crate::i18n::tr(&loc, "bookings.chose_table"));
                    // Brought back from a no-show: waiting since then.
                    view.arrived_at = match here.get(&view.id) {
                        Some(said) => said.clone(),
                        None => guest.arrived_at,
                    };
                    view.on_the_way = guest.on_the_way_at.map(|_| match &guest.expected_at {
                        Some(due) => crate::i18n::tr(&loc, "bookings.on_the_way_about")
                            .replace("{time}", &self.wall_time(due)),
                        None => crate::i18n::tr(&loc, "bookings.on_the_way"),
                    });
                    view
                })
                .collect();
        // Bookings with a bill, sent or not. Their table freed means they paid.
        let mut billed: std::collections::HashSet<String> = self
            .bill_source()
            .into_iter()
            .filter_map(|t| t.booking_id.flatten())
            .map(|b| b.to_string())
            .collect();
        // Where this device put a party, until the server says.
        let put = |list: &mut Vec<bookings::BookingView>, id: &str, at: Vec<String>| {
            if let Some(b) = list.iter_mut().find(|b| b.id == id) {
                b.needs_table = at.is_empty();
                b.table_labels = at
                    .iter()
                    .filter_map(|t| crate::held::table_label(&self.store, Some(t.as_str())))
                    .collect();
                b.table_ids = at;
            }
        };
        for item in self.store.pending()? {
            match item.op_type.as_str() {
                "unseat_booking" => {
                    if let Ok(c) =
                        serde_json::from_str::<bookings::UnseatBookingCommand>(&item.payload)
                    {
                        put(&mut list, &c.booking_id, c.back_to);
                        // A bill rung under the mistake is not theirs.
                        billed.remove(&c.booking_id);
                    }
                }
                "seat_booking" => {
                    if let Ok(c) =
                        serde_json::from_str::<bookings::SeatBookingCommand>(&item.payload)
                    {
                        let at: Option<Vec<String>> = c
                            .request
                            .get("table_ids")
                            .and_then(|v| serde_json::from_value(v.clone()).ok());
                        if let Some(at) = at {
                            put(&mut list, &c.booking_id, at);
                        }
                    }
                }
                "open_ticket" => {
                    if let Some(b) =
                        serde_json::from_str::<tickets::FireTicketCommand>(&item.payload)
                            .ok()
                            .and_then(|c| c.request.booking_id.flatten())
                    {
                        billed.insert(b.to_string());
                    }
                }
                _ => {}
            }
        }
        // Seated by mistake and the table freed since, with nothing ordered:
        // still here to be given the right one.
        if list.iter().any(|b| b.status == "seated" && !b.needs_table) {
            let taken = self.occupied_tables()?;
            for b in list.iter_mut().filter(|b| b.status == "seated") {
                b.needs_table |= !b.table_ids.is_empty()
                    && !billed.contains(&b.id)
                    && !b.table_ids.iter().any(|t| taken.contains(t));
            }
        }
        // Whoever may still come, a no-show among them; and in every edition the
        // seated, since one seated by mistake is put back to waiting from here
        // ("Not here yet").
        list.retain(|b| matches!(b.status.as_str(), "confirmed" | "seated" | "no_show"));
        if !self.can("bookings.read".into()) {
            for b in list.iter_mut() {
                b.guest_phone.clear();
                b.notes = None;
            }
        }
        // No-shows after everybody still expected.
        list.sort_by(|a, b| {
            let key = |b: &bookings::BookingView| (b.status == "no_show", b.starts_at.clone());
            key(a).cmp(&key(b))
        });
        Ok(list)
    }
}

/// Rounds still on their way, this device's own and the others' copies: the
/// bill, the round's key, the request and when.
pub(crate) fn pending_rounds(
    pending: &[crate::store::OutboxItem],
) -> Vec<(String, String, madar_api::models::AddRoundRequest, String)> {
    let mut rounds: Vec<(String, String, madar_api::models::AddRoundRequest, String)> = Vec::new();
    for item in pending {
        let round = match item.op_type.as_str() {
            "ticket_add_round" => serde_json::from_str::<tickets::AddRoundCommand>(&item.payload)
                .ok()
                .map(|c| (c.ticket_id, c.round_id, c.request)),
            "lan_mirror" => serde_json::from_str::<Value>(&item.payload)
                .ok()
                .filter(|e| e.get("op").and_then(Value::as_str) == Some("add_ticket_round"))
                .and_then(|e| {
                    let ticket = e.get("ticket_id")?.as_str()?.to_string();
                    let req: madar_api::models::AddRoundRequest =
                        serde_json::from_value(e.get("request")?.clone()).ok()?;
                    let id = req.idempotency_key.flatten()?.to_string();
                    Some((ticket, id, req))
                }),
            _ => None,
        };
        if let Some((ticket, id, req)) = round {
            if !rounds.iter().any(|r| r.1 == id) {
                rounds.push((ticket, id, req, item.event_at.clone()));
            }
        }
    }
    rounds
}
