//! Taking, moving and seating a booking from the till or the waiter's phone.
//!
//! Taking and moving one ASK the cloud and never queue: two tills offline
//! would sell the same table, and the guest on the phone needs an answer now.
//! With no answer the till says so and no booking is taken. Seating is the
//! other way round: the party is at the door, so it is local and queued like
//! every floor op ([`MadarCore::seat_booking`]), and what this device already
//! knows decides whether the table is really free.

use std::collections::HashSet;

use madar_api::apis::bookings_api as api;
use madar_api::models;
use madar_seating::Joins;
use madar_time::ext::*;
use madar_time::Duration;

use crate::bookings::{BookingView, SeatBookingCommand, UnseatBookingCommand};
use crate::error::CoreError;
use crate::held::{self, TableWire};
use crate::ledger_ops::within;
use crate::reservations::parse_uuid;
use crate::stay::NextUp;
use crate::tickets::FireTicketCommand;
use crate::{cart, i18n, net, sync_pull, timefmt, MadarCore};

/// The table picked for a party has somebody (or their plates) at it. The
/// screen answers it with "Seat at another table".
pub const BOOKED_TABLE_BUSY: &str = "BOOKED_TABLE_BUSY";
/// The server's: no free table seats the party then. Whoever holds
/// `bookings.force` may book it anyway.
pub const BOOKING_NO_TABLE: &str = "BOOKING_NO_TABLE";
/// The server's: the table named was booked in the meantime.
pub const BOOKING_TABLE_TAKEN: &str = "BOOKING_TABLE_TAKEN";
/// The server's: the party sat down before the move reached it.
pub const BOOKING_SEATED: &str = "BOOKING_SEATED";

/// What was typed for a new booking.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct NewBookingInput {
    /// A uuid the screen makes once per booking: saved twice, it is one.
    pub client_ref: String,
    pub guest_name: String,
    pub guest_phone: String,
    pub party_size: i32,
    /// A time from [`BookingDayView`].
    pub starts_at: String,
    /// Empty: the server picks the best fit.
    pub table_ids: Vec<String>,
    pub notes: Option<String>,
    /// "Book anyway" when no table fits (`bookings.force`).
    pub force: bool,
}

/// One time of the day.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BookingTimeView {
    pub starts_at: String,
    /// "06:00 PM" in the branch's zone and the till's language.
    pub label: String,
    pub available: bool,
    /// The best fit, as the server would pick it.
    pub table_ids: Vec<String>,
    pub table_label: String,
    /// Two tables nobody has said can be pushed together: look first.
    pub note: Option<String>,
}

/// A day's times for a party, as the server offers them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BookingDayView {
    /// `YYYY-MM-DD`, the branch's day.
    pub date: String,
    pub times: Vec<BookingTimeView>,
}

/// A table (or two pushed together) a party could have.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SeatOptionView {
    pub table_ids: Vec<String>,
    /// "T5", or "T2 + T6".
    pub label: String,
    pub seats: i32,
    /// Fewer seats than the party: allowed, and said.
    pub too_small: bool,
    /// "Booked at 08:00 PM for Omar.", when someone else has it soon, or that
    /// nobody has said these two can be pushed together.
    pub note: Option<String>,
}

/// A table the system calls taken that may be empty: the party left and nobody
/// said so. One tap gives it to the booked party.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SeatTakenView {
    /// Their own tables together, or one table of a full room.
    pub table_ids: Vec<String>,
    pub label: String,
    /// The tap, in words: "They've left, seat here", or "It's cleared, seat
    /// here" when only plates are in the way.
    pub action: String,
    /// An unpaid bill stays open: said before the tap.
    pub note: Option<String>,
}

/// Where a booked party can sit, from what this device holds.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SeatOptionsView {
    pub booking_id: String,
    pub guest_name: String,
    pub party_size: i32,
    /// The tables booked for them; empty when none was.
    pub table_ids: Vec<String>,
    pub table_label: String,
    /// Why their own table cannot be used now; `None` when it is free, or
    /// when none was booked.
    pub busy: Option<String>,
    /// Every other free table, best fit first.
    pub options: Vec<SeatOptionView>,
    /// Tables with a party at them, for "They're already here".
    pub sitting: Vec<SeatOptionView>,
    /// Taken by what the till knows, and given in one tap when nobody is there:
    /// their own table, or every taken one when none is free.
    pub taken: Vec<SeatTakenView>,
}

/// What "Not here yet" finds before it changes anything.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct UnseatView {
    pub booking_id: String,
    pub guest_name: String,
    /// "T6"; empty when they are at no table.
    pub table_label: String,
    /// "T6 has an unpaid bill or an order.", when it has: ask whose it is.
    pub owed: Option<String>,
}

impl MadarCore {
    // ── asked of the cloud ───────────────────────────────────────────────────

    /// The times `date` (the branch's today when `None`) offers a party, with
    /// the table each would get: the dashboard's own free times. `moving`
    /// leaves that booking's own table out of the way. Online only.
    pub async fn booking_times(
        &self,
        date: Option<String>,
        party_size: i32,
        moving: Option<String>,
    ) -> Result<BookingDayView, CoreError> {
        let branch_id = self.signed_in_branch()?;
        let date = date.unwrap_or_else(|| {
            madar_time::today_in(timefmt::branch_tz(&self.store), self.corrected_now()).to_string()
        });
        let config = self.api.config();
        let day = within(api::booking_availability(
            &config,
            api::BookingAvailabilityParams {
                branch_id,
                date,
                party_size,
                section_id: None,
                exclude_booking_id: moving,
            },
        ))
        .await
        .map_err(|e| self.booking_refusal(e, "bookings.no_times", party_size))?;
        let tables = held::load_tables(&self.store)?;
        let loc = self.current_locale();
        let joins = joins_of(&tables);
        Ok(BookingDayView {
            date: day.date,
            times: day
                .slots
                .into_iter()
                .map(|s| {
                    let ids: Vec<String> = s.table_ids.iter().map(ToString::to_string).collect();
                    BookingTimeView {
                        label: timefmt::format(
                            &self.store,
                            &s.starts_at,
                            timefmt::TimeStyle::Time,
                            &loc,
                        ),
                        starts_at: s.starts_at,
                        available: s.available,
                        table_label: label_of(&tables, &ids),
                        note: (ids.len() > 1 && joins == Joins::SameSection)
                            .then(|| self.tr("tables.check_pair".into())),
                        table_ids: ids,
                    }
                })
                .collect(),
        })
    }

    /// Take a booking. Online only: with no answer none is taken, and the
    /// words say to save again (`client_ref` makes the second save the first).
    pub async fn create_booking(&self, input: NewBookingInput) -> Result<BookingView, CoreError> {
        let name = input.guest_name.trim().to_string();
        let missing = if name.is_empty() {
            Some("bookings.need_name")
        } else if madar_ids::phone::canonical(&input.guest_phone).is_none() {
            Some("bookings.bad_phone")
        } else if input.party_size < 1 {
            Some("bookings.need_party")
        } else {
            None
        };
        if let Some(key) = missing {
            return Err(self.said(key));
        }
        let mut body = models::CreateBookingRequest::new(
            parse_uuid("branch_id", &self.signed_in_branch()?)?,
            name,
            input.guest_phone,
            input.party_size,
            input.starts_at,
        );
        body.client_ref = Some(Some(parse_uuid("client_ref", &input.client_ref)?));
        body.force = Some(Some(input.force));
        body.notes = input.notes.filter(|n| !n.trim().is_empty()).map(Some);
        if !input.table_ids.is_empty() {
            body.table_ids = Some(Some(uuids(&input.table_ids)?));
        }
        let config = self.api.config();
        let made = within(api::create_booking(
            &config,
            api::CreateBookingParams {
                create_booking_request: body,
            },
        ))
        .await
        .map_err(|e| self.booking_refusal(e, "bookings.not_taken", input.party_size))?;
        // The row itself comes with the feed.
        self.nudge_sync();
        Ok(made.into())
    }

    /// Move a booking to another time, table or party size. An empty
    /// `table_ids` keeps the table when it still fits, else takes the best fit.
    /// Online only: with no answer the booking stays as this till knows it.
    pub async fn move_booking(
        &self,
        booking_id: String,
        starts_at: Option<String>,
        party_size: Option<i32>,
        table_ids: Vec<String>,
        force: bool,
    ) -> Result<BookingView, CoreError> {
        // Here already, by this till's own queue too: not coming later.
        if starts_at.is_some()
            && self
                .booking_row(&booking_id)
                .is_some_and(|b| b.status == "seated" || self.seated_where(&b).is_some())
        {
            return Err(self.said("bookings.already_seated"));
        }
        let mut body = models::UpdateBookingRequest::new();
        body.starts_at = starts_at.map(Some);
        body.party_size = party_size.map(Some);
        if !table_ids.is_empty() {
            body.table_ids = Some(Some(uuids(&table_ids)?));
        }
        // Sent always: left out, the server keeps the booking without a table
        // (what older dashboards expect).
        body.force = Some(Some(force));
        let party = party_size
            .or_else(|| self.booking_row(&booking_id).map(|b| b.party_size))
            .unwrap_or(0);
        let config = self.api.config();
        let moved = within(api::update_booking(
            &config,
            api::UpdateBookingParams {
                id: booking_id.clone(),
                update_booking_request: body,
            },
        ))
        .await
        .map_err(|e| {
            // This till has them waiting again and the server has not heard.
            let unheard = matches!(&e, CoreError::Server { code, .. } if code == BOOKING_SEATED)
                && matches!(self.last_word(&booking_id), Some(Word::Waiting(_)));
            if unheard {
                self.said("bookings.not_moved")
            } else {
                self.booking_refusal(e, "bookings.not_moved", party)
            }
        })?;
        // On this till's screens now, not when the feed brings it.
        if let Ok(answer) = serde_json::to_value(&moved) {
            let branch = self.signed_in_branch()?;
            let _ = sync_pull::fold_answer(&self.store, &branch, "booking", &booking_id, &answer);
        }
        let moved = BookingView::from(moved);
        held::forget_moved_booking(&self.store, &booking_id, &moved)?;
        self.nudge_sync();
        Ok(moved)
    }

    // ── at the door ──────────────────────────────────────────────────────────

    /// Where a booked party can sit now: their own table (and why it cannot be
    /// used), every other free one best fit first, and the tables with people
    /// at them. A local read: it answers offline too.
    pub fn seat_options(&self, booking_id: String) -> Result<SeatOptionsView, CoreError> {
        let b = self
            .booking_row(&booking_id)
            .ok_or_else(|| self.said("bookings.unknown"))?;
        let tables: Vec<TableWire> = held::load_tables(&self.store)?
            .into_iter()
            .filter(|t| t.is_active)
            .collect();
        let own: HashSet<&str> = b.table_ids.iter().map(String::as_str).collect();
        // Another party's table: said, and offered after the rest.
        let room = self.room()?;
        let note = |t: &TableWire| -> Option<String> {
            let (next, _) = room.walk_in(&t.id, Some(&booking_id))?;
            Some(self.booked_words(next))
        };
        let (mut clean, mut noted) = (Vec::new(), Vec::new());
        let mut sitting = Vec::new();
        for t in &tables {
            if self.table_occupied(&t.id) {
                sitting.push(SeatOptionView {
                    table_ids: vec![t.id.clone()],
                    label: t.label.clone(),
                    seats: t.seats,
                    too_small: t.seats < b.party_size,
                    note: note(t),
                });
            } else if !own.contains(t.id.as_str()) && self.table_busy(t).is_none() {
                let seat = seat_of(t);
                if note(t).is_some() {
                    noted.push(seat);
                } else {
                    clean.push(seat);
                }
            }
        }
        let section = b.section_id.as_ref();
        let joins = joins_of(&tables);
        let list = |free: &[madar_seating::Table<String>]| -> Vec<SeatOptionView> {
            let free: Vec<&madar_seating::Table<String>> = free.iter().collect();
            madar_seating::options(&free, b.party_size, section, joins)
                .into_iter()
                .map(|f| SeatOptionView {
                    label: label_of(&tables, &f.tables),
                    seats: f.seats,
                    too_small: f.seats < b.party_size,
                    note: tables
                        .iter()
                        .filter(|t| f.tables.contains(&t.id))
                        .find_map(note)
                        .or_else(|| f.unconfirmed.then(|| self.tr("tables.check_pair".into()))),
                    table_ids: f.tables,
                })
                .collect()
        };
        let mut options = list(&clean);
        options.extend(list(&noted));
        options.sort_by_key(|o| (o.too_small, o.note.is_some()));
        sitting.sort_by(|a, b| a.label.cmp(&b.label));
        let seated_here = self.seated_where(&b);
        let busy = tables
            .iter()
            .filter(|t| own.contains(t.id.as_str()))
            .filter(|t| !seated_here.as_ref().is_some_and(|s| s.contains(&t.id)))
            .find_map(|t| self.table_busy(t));
        let taken = self.taken_tables(&tables, &b.table_ids, busy.is_some(), options.is_empty())?;
        Ok(SeatOptionsView {
            table_label: label_of(&tables, &b.table_ids),
            table_ids: b.table_ids,
            booking_id: b.id,
            guest_name: b.guest_name,
            party_size: b.party_size,
            busy,
            options,
            sitting,
            taken,
        })
    }

    /// The party arrived: seat them at `table_ids` (empty: the tables booked
    /// for them). Optimistic-local and queued. A table with somebody else at
    /// it, or not cleared yet, is refused in words with nothing changed: two
    /// parties never share a table. `already_here` says the people sitting
    /// there ARE this party, so the two are joined. `they_left` says nobody is
    /// there any more: what the last party owes comes off the table and stays
    /// open ([`Self::set_aside`]), and the booked party sits down.
    pub async fn seat_booking_at(
        &self,
        booking_id: String,
        table_ids: Vec<String>,
        already_here: bool,
        they_left: bool,
    ) -> Result<(), CoreError> {
        let row = self.booking_row(&booking_id);
        let seated = row.as_ref().and_then(|b| self.seated_where(b));
        let same = |at: &Vec<String>| table_ids.iter().all(|t| at.contains(t));
        // Seated already, at another table: the server moves nobody for a
        // second seating, so say so before the floor here shows one.
        match &seated {
            Some(at) if same(at) => return Ok(()),
            Some(_) => return Err(self.said("sync.err_booking_seated_elsewhere")),
            None => {}
        }
        let at = if table_ids.is_empty() {
            row.as_ref()
                .map(|b| b.table_ids.clone())
                .unwrap_or_default()
        } else {
            table_ids.clone()
        };
        let gone_bills = if they_left {
            self.set_aside(&at)?
        } else {
            Vec::new()
        };
        if !already_here && !they_left {
            let busy = held::load_tables(&self.store)?
                .iter()
                .filter(|t| at.contains(&t.id))
                .find_map(|t| self.table_busy(t));
            if let Some(why) = busy {
                return Err(CoreError::Server {
                    status: 409,
                    code: BOOKED_TABLE_BUSY.into(),
                    detail: why,
                });
            }
        }
        held::set_booking_status_local(&self.store, &booking_id, "seated")?;
        if let Some(b) = row.as_ref().filter(|_| !at.is_empty()) {
            held::set_booking_tables_local(&self.store, &b.hint("seated"), &at)?;
        }
        // The booked party is AT the table now: the canvas reads it seated,
        // with the booking's count as its covers, before the server confirms.
        let now = self.corrected_now().rfc3339();
        for t in at.iter().filter(|_| !already_here) {
            held::set_table_state_local(&self.store, t, Some("seated"), None, false, Some(&now))?;
            if let Some(b) = &row {
                held::set_table_covers_local(&self.store, t, b.party_size)?;
            }
        }
        let mut request = serde_json::Map::new();
        if !table_ids.is_empty() {
            request.insert("table_ids".into(), serde_json::json!(table_ids));
        }
        if already_here {
            request.insert("already_here".into(), true.into());
        } else {
            // Its own time goes along: how long the table is taken counts from
            // it. A party already there keeps the clock it sat down with.
            request.insert("seated_at".into(), now.clone().into());
        }
        if they_left {
            request.insert("they_left".into(), true.into());
        }
        let cmd = SeatBookingCommand {
            booking_id: booking_id.clone(),
            request: request.into(),
            gone_bills,
        };
        // A second tap never comes this far. A party seated again (its table was
        // freed, or it was not here yet) is a new word, whoever said the first.
        let op_id = format!("booking-seat:{booking_id}:{}", uuid::Uuid::new_v4());
        self.enqueue_held_op("seat_booking", op_id, &serde_json::to_string(&cmd)?)?;
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// What "Not here yet" finds at the party's table: said before anything
    /// changes, so whoever taps it says whose it is.
    pub fn unseat_check(&self, booking_id: String) -> Result<UnseatView, CoreError> {
        let b = self
            .booking_row(&booking_id)
            .ok_or_else(|| self.said("bookings.unknown"))?;
        let at = self.their_tables(&b);
        let tables = held::load_tables(&self.store)?;
        let label = label_of(&tables, &at);
        let owed = self.owed_at(&at)?.then(|| {
            i18n::tr(&self.current_locale(), "tables.not_here_owed").replace("{table}", &label)
        });
        Ok(UnseatView {
            booking_id: b.id,
            guest_name: b.guest_name,
            table_label: label,
            owed,
        })
    }

    /// "Not here yet": the party was seated by mistake, so the booking waits
    /// again as it was, at the tables booked for it, or at none when they were
    /// taken meanwhile (the answer: `false`). Its table is freed: a bill there
    /// stays open at no table, an order never sent is parked. `keep_table`:
    /// somebody else sits there, and keeps the table and the bill.
    /// Optimistic-local and queued; a second tap changes nothing.
    pub async fn unseat_booking(
        &self,
        booking_id: String,
        keep_table: bool,
    ) -> Result<bool, CoreError> {
        let b = self
            .booking_row(&booking_id)
            .ok_or_else(|| self.said("bookings.unknown"))?;
        if b.status != "seated" && self.seated_where(&b).is_none() {
            return Ok(!b.table_ids.is_empty());
        }
        let at = self.their_tables(&b);
        // Whoever orders from these carts next is not this party.
        for ctx in cart::contexts(&self.store)? {
            let mut meta = cart::meta(&self.store, ctx.as_deref())?;
            if meta.booking_id.as_deref() == Some(booking_id.as_str()) {
                meta.booking_id = None;
                cart::set_meta(&self.store, ctx.as_deref(), &meta)?;
            }
        }
        let (freed, gone_bills) = if keep_table {
            (Vec::new(), Vec::new())
        } else {
            let gone = self.set_aside(&at)?;
            (at, gone)
        };
        let back_to = self.free_to_wait(&b, &freed)?;
        let mut request = serde_json::Map::new();
        if keep_table {
            request.insert("keep_table".into(), true.into());
        }
        let cmd = UnseatBookingCommand {
            booking_id: booking_id.clone(),
            request: request.into(),
            freed,
            back_to,
            gone_bills,
        };
        self.show_waiting(&cmd);
        self.enqueue_held_op(
            "unseat_booking",
            format!("booking-unseat:{booking_id}:{}", uuid::Uuid::new_v4()),
            &serde_json::to_string(&cmd)?,
        )?;
        self.send_in_background(Vec::new());
        Ok(!cmd.back_to.is_empty())
    }

    /// The tables this party really sits at. One freed on the floor since and
    /// given to somebody else is not theirs, whatever the booking still says:
    /// that table's clock is later than their seating.
    fn their_tables(&self, b: &BookingRow) -> Vec<String> {
        let instant = |s: &str| crate::time_compat::api_instant(s);
        let sat = match self.last_word(&b.id) {
            Some(Word::Seated { at, .. }) => instant(&at),
            _ => b.seated_at.as_deref().and_then(instant),
        };
        let tables = held::load_tables(&self.store).unwrap_or_default();
        let later = |id: &str| {
            let since = tables
                .iter()
                .find(|t| t.id == id)
                .and_then(|t| instant(t.seated_at.as_deref()?));
            matches!((since, sat), (Some(t), Some(b)) if t > b + Duration::seconds(2))
        };
        self.seated_where(b)
            .unwrap_or_default()
            .into_iter()
            .filter(|t| self.table_occupied(t) && !later(t))
            .collect()
    }

    /// Is it this booking's party that is at the table now: by when they sat
    /// ([`Self::their_tables`]), or because the bill there is theirs.
    pub(crate) fn sits_there(&self, booking_id: &str, table_id: &str) -> bool {
        let id = |v: &Option<Option<uuid::Uuid>>| v.flatten().map(|u| u.to_string());
        self.booking_row(booking_id)
            .is_none_or(|b| self.their_tables(&b).iter().any(|t| t == table_id))
            || self.bill_source().iter().any(|v| {
                v.status == "open"
                    && id(&v.table_id).as_deref() == Some(table_id)
                    && id(&v.booking_id).as_deref() == Some(booking_id)
            })
    }

    /// The tables booked for a party that waits again: all of them, or none
    /// when one is gone, another booking's by now, or sat at while they are due.
    /// `freed`: tables nobody is at from now on, whatever bill still names one.
    fn free_to_wait(&self, b: &BookingRow, freed: &[String]) -> Result<Vec<String>, CoreError> {
        let booked = match &b.booked_table_ids {
            Some(t) if b.status == "seated" => t.clone(),
            _ => b.table_ids.clone(),
        };
        let tables = held::load_tables(&self.store)?;
        let instant = |s: &str| crate::time_compat::api_instant(s);
        let due = instant(&b.held_from).is_none_or(|h| h <= self.corrected_now());
        let branch = self.signed_in_branch()?;
        let others: Vec<BookingRow> = sync_pull::rows_of_type(&self.store, &branch, "booking")
            .into_iter()
            .filter_map(|v| serde_json::from_value::<BookingRow>(v).ok())
            .filter(|o| o.id != b.id && matches!(o.status.as_str(), "confirmed" | "seated"))
            .filter(|o| {
                instant(&o.starts_at) < instant(&b.ends_at)
                    && instant(&b.starts_at) < instant(&o.ends_at)
            })
            .collect();
        let ok = booked.iter().all(|t| {
            tables.iter().any(|x| &x.id == t && x.is_active)
                && !others.iter().any(|o| o.table_ids.contains(t))
                && !(due && !freed.contains(t) && self.table_occupied(t))
        });
        Ok(if ok { booked } else { Vec::new() })
    }

    /// A queued seating on this device's floor.
    pub(crate) fn show_seated(&self, cmd: &SeatBookingCommand, at: &str) {
        let Some(b) = self.synced_row(&cmd.booking_id) else {
            return;
        };
        let tables: Vec<String> = cmd
            .request
            .get("table_ids")
            .and_then(|v| serde_json::from_value(v.clone()).ok())
            .unwrap_or_else(|| b.table_ids.clone());
        if tables.is_empty() {
            return;
        }
        let _ = held::set_booking_tables_local(&self.store, &b.hint("seated"), &tables);
        for t in &tables {
            let _ =
                held::set_table_state_local(&self.store, t, Some("seated"), None, false, Some(at));
        }
    }

    /// A queued "Not here yet" on this device's floor.
    pub(crate) fn show_waiting(&self, cmd: &UnseatBookingCommand) {
        for t in &cmd.freed {
            let _ = held::set_table_state_local(&self.store, t, Some("free"), None, false, None);
        }
        if let Some(b) = self.synced_row(&cmd.booking_id) {
            let _ = held::set_booking_tables_local(&self.store, &b.hint("confirmed"), &cmd.back_to);
        }
    }

    /// The server took a "Not here yet": the booking as it answered. One it kept
    /// seated (somebody seated them again since) left the bills where they were.
    pub(crate) fn note_unseated_booking(
        &self,
        item: &crate::store::OutboxItem,
        answer: &serde_json::Value,
    ) {
        let Some(branch) = self.sync_branch() else {
            return;
        };
        let Ok(cmd) = serde_json::from_str::<UnseatBookingCommand>(&item.payload) else {
            return;
        };
        if answer["id"].as_str() != Some(cmd.booking_id.as_str()) {
            return;
        }
        let _ = sync_pull::fold_answer(&self.store, &branch, "booking", &cmd.booking_id, answer);
        if answer["status"] != "confirmed" {
            return;
        }
        for bill in cmd.gone_bills {
            let id = self.server_ticket_id(&bill);
            let off = serde_json::json!({ "table_id": null, "booking_id": null });
            let _ = sync_pull::fold_answer(&self.store, &branch, "open_ticket", &id, &off);
        }
    }

    /// Is anything owed or half ordered at these tables: a bill, a parked
    /// order, a cart not sent.
    fn owed_at(&self, tables: &[String]) -> Result<bool, CoreError> {
        let mut owed = self
            .overlay_bills(&self.bill_source())?
            .iter()
            .any(|b| b.table_id.as_ref().is_some_and(|t| tables.contains(t)));
        for t in tables {
            owed |= held::held_on_table(&self.store, t, None)?.is_some()
                || !cart::lines(&self.store, Some(t.as_str()))?.is_empty();
        }
        Ok(owed)
    }

    /// The tables [`SeatOptionsView::taken`] offers.
    fn taken_tables(
        &self,
        tables: &[TableWire],
        own: &[String],
        own_busy: bool,
        nothing_free: bool,
    ) -> Result<Vec<SeatTakenView>, CoreError> {
        let mut groups: Vec<Vec<String>> = Vec::new();
        if own_busy {
            groups.push(own.to_vec());
        }
        if nothing_free {
            groups.extend(
                tables
                    .iter()
                    .filter(|t| !(own_busy && own.contains(&t.id)))
                    .filter(|t| self.table_busy(t).is_some())
                    .map(|t| vec![t.id.clone()]),
            );
        }
        let mut out = Vec::new();
        for ids in groups {
            let owed = self.owed_at(&ids)?;
            let plates_only = !owed
                && tables
                    .iter()
                    .filter(|t| ids.contains(&t.id))
                    .all(|t| matches!(t.status.as_str(), "dirty" | "free"));
            out.push(SeatTakenView {
                label: label_of(tables, &ids),
                action: self.tr(if plates_only {
                    "tables.cleared_seat".into()
                } else {
                    "tables.they_left".into()
                }),
                note: owed.then(|| self.tr("tables.they_left_owed".into())),
                table_ids: ids,
            });
        }
        Ok(out)
    }

    /// Whoever was at these tables has gone. What they leave behind comes off
    /// the table and is kept: a bill stays open (its id is returned, for the
    /// read until the server has done the same), a parked order stays parked,
    /// and what was rung up and never sent is parked under the table's name.
    fn set_aside(&self, tables: &[String]) -> Result<Vec<String>, CoreError> {
        let bills: Vec<String> = self
            .overlay_bills(&self.bill_source())?
            .into_iter()
            .filter(|b| b.table_id.as_ref().is_some_and(|t| tables.contains(t)))
            .map(|b| b.id)
            .collect();
        let named = held::load_tables(&self.store)?;
        for t in tables {
            if !cart::lines(&self.store, Some(t.as_str()))?.is_empty() {
                let label = label_of(&named, std::slice::from_ref(t));
                self.hold_cart(Some(t.clone()), label, None, None)?;
            }
            while let Some(draft) = held::held_on_table(&self.store, t, None)? {
                self.assign_draft_table(draft.id, None)?;
            }
            // The last party's name and covers are not the next one's.
            self.cart_clear(Some(t.clone()))?;
            held::set_table_state_local(&self.store, t, Some("free"), None, false, None)?;
        }
        Ok(bills)
    }

    /// The server took a queued seating: the booking as it answered, and the
    /// bills of a party that left off their table, from here on and not only
    /// once the feed says so. A booking it seated without the table asked for
    /// left that table as it was, so its bills stay on it.
    pub(crate) fn note_seated_booking(
        &self,
        item: &crate::store::OutboxItem,
        answer: &serde_json::Value,
    ) {
        let Some(branch) = self.sync_branch() else {
            return;
        };
        let Ok(cmd) = serde_json::from_str::<SeatBookingCommand>(&item.payload) else {
            return;
        };
        if answer["id"].as_str() != Some(cmd.booking_id.as_str()) {
            return;
        }
        let _ = sync_pull::fold_answer(&self.store, &branch, "booking", &cmd.booking_id, answer);
        if answer["needs_table"] == true {
            return;
        }
        for bill in cmd.gone_bills {
            let id = self.server_ticket_id(&bill);
            let off = serde_json::json!({ "table_id": null });
            let _ = sync_pull::fold_answer(&self.store, &branch, "open_ticket", &id, &off);
        }
    }

    // ── helpers ──────────────────────────────────────────────────────────────

    /// A booking as it stands on this device: its synced row, waiting again when
    /// this device's own "Not here yet" is still on its way.
    fn booking_row(&self, id: &str) -> Option<BookingRow> {
        let mut b = self.synced_row(id)?;
        if let Some(Word::Waiting(back_to)) = self.last_word(id) {
            b.status = "confirmed".into();
            b.needs_table = back_to.is_empty();
            b.table_ids = back_to;
        }
        Some(b)
    }

    /// The synced row of a booking, whatever its day or state.
    fn synced_row(&self, id: &str) -> Option<BookingRow> {
        let branch = self.signed_in_branch().ok()?;
        sync_pull::rows_of_type(&self.store, &branch, "booking")
            .into_iter()
            .find(|v| v["id"].as_str() == Some(id))
            .and_then(|v| serde_json::from_value(v).ok())
    }

    /// The tables this party was seated at, by the server or by this device's
    /// own queued seating; `None` while they are still expected, or when the
    /// server seated them and has them at no table (somebody else was at the
    /// one a queued seating named), or when their table was freed on the floor
    /// since (seated at the wrong one, then "Unseat").
    fn seated_where(&self, b: &BookingRow) -> Option<Vec<String>> {
        let at = match self.last_word(&b.id) {
            Some(Word::Seated { tables, .. }) => tables.unwrap_or_else(|| b.table_ids.clone()),
            Some(Word::Waiting(_)) => return None,
            None if b.status == "seated" && !b.needs_table => b.table_ids.clone(),
            None => return None,
        };
        (at.is_empty() || at.iter().any(|t| self.table_occupied(t))).then_some(at)
    }

    /// The last thing this device said of a booking that is still on its way.
    /// A bill fired under one that waits seats the party there.
    fn last_word(&self, booking_id: &str) -> Option<Word> {
        let mut word = None;
        let waits = |word: &Option<Word>| match word {
            Some(w) => matches!(w, Word::Waiting(_)),
            None => self
                .synced_row(booking_id)
                .is_some_and(|b| matches!(b.status.as_str(), "confirmed" | "no_show")),
        };
        for i in self.store.pending().ok()? {
            match i.op_type.as_str() {
                "seat_booking" => {
                    let Ok(c) = serde_json::from_str::<SeatBookingCommand>(&i.payload) else {
                        continue;
                    };
                    if c.booking_id == booking_id {
                        let tables = c.request.get("table_ids");
                        word = Some(Word::Seated {
                            tables: tables.and_then(|v| serde_json::from_value(v.clone()).ok()),
                            at: i.event_at,
                        });
                    }
                }
                "unseat_booking" => {
                    let Ok(c) = serde_json::from_str::<UnseatBookingCommand>(&i.payload) else {
                        continue;
                    };
                    if c.booking_id == booking_id {
                        word = Some(Word::Waiting(c.back_to));
                    }
                }
                "open_ticket" => {
                    let Ok(c) = serde_json::from_str::<FireTicketCommand>(&i.payload) else {
                        continue;
                    };
                    let under = c.request.booking_id.flatten().map(|b| b.to_string());
                    if under.as_deref() == Some(booking_id) && waits(&word) {
                        let table = c.request.table_id.flatten().map(|t| t.to_string());
                        word = Some(Word::Seated {
                            tables: Some(table.into_iter().collect()),
                            at: i.event_at,
                        });
                    }
                }
                _ => {}
            }
        }
        word
    }

    /// Every table with a party at it, as [`Self::table_occupied`] reads one.
    pub(crate) fn occupied_tables(&self) -> Result<HashSet<String>, CoreError> {
        let mut at: HashSet<String> = held::load_tables(&self.store)?
            .into_iter()
            .filter(|t| t.status == "seated")
            .map(|t| t.id)
            .collect();
        at.extend(
            self.overlay_bills(&self.bill_source())?
                .into_iter()
                .filter_map(|b| b.table_id),
        );
        Ok(at)
    }

    /// Why nobody can be seated at this table now, in words; `None` when it is
    /// free. By everything this till knows ([`Self::table_occupied`]).
    fn table_busy(&self, t: &TableWire) -> Option<String> {
        let key = if self.table_occupied(&t.id) {
            "tables.busy_seated"
        } else {
            match t.status.as_str() {
                "dirty" => "tables.busy_dirty",
                "held" => "tables.busy_held",
                _ => return None,
            }
        };
        Some(i18n::tr(&self.current_locale(), key).replace("{table}", &t.label))
    }

    /// "Booked at 08:00 PM for Omar."
    pub(crate) fn booked_words(&self, next: &NextUp) -> String {
        let loc = self.current_locale();
        i18n::tr(&loc, "tables.booked_for")
            .replace("{time}", &self.wall_time(&next.starts_at.rfc3339()))
            .replace("{name}", &next.guest_name)
    }

    fn said(&self, key: &str) -> CoreError {
        CoreError::Validation {
            field: String::new(),
            detail: i18n::tr(&self.current_locale(), key),
        }
    }

    /// A refused ask, in the till's language. No answer at all reads as
    /// `offline`, which says what did not happen.
    fn booking_refusal(&self, e: CoreError, offline: &str, party: i32) -> CoreError {
        if net::is_connectivity_failure(&e) {
            return self.said(offline);
        }
        match e {
            CoreError::Server { status, code, .. }
                if code == BOOKING_NO_TABLE || code == BOOKING_TABLE_TAKEN =>
            {
                let key = if code == BOOKING_NO_TABLE {
                    "bookings.no_table"
                } else {
                    "bookings.table_taken"
                };
                let detail =
                    i18n::tr(&self.current_locale(), key).replace("{party}", &party.to_string());
                CoreError::Server {
                    status,
                    code,
                    detail,
                }
            }
            CoreError::Server { code, .. } if code == BOOKING_SEATED => {
                self.said("bookings.already_seated")
            }
            e => e,
        }
    }
}

/// What this device last said of a booking ([`MadarCore::last_word`]).
enum Word {
    /// Seated, at the tables named (`None`: the ones booked), said `at`.
    Seated {
        tables: Option<Vec<String>>,
        at: String,
    },
    /// "Not here yet": waiting again, for these tables.
    Waiting(Vec<String>),
}

/// What seating needs of a booking row.
#[derive(serde::Deserialize)]
struct BookingRow {
    id: String,
    status: String,
    party_size: i32,
    guest_name: String,
    #[serde(default)]
    section_id: Option<String>,
    #[serde(default)]
    table_ids: Vec<String>,
    #[serde(default)]
    needs_table: bool,
    /// While seated: the tables booked before. Absent from an older server.
    #[serde(default)]
    booked_table_ids: Option<Vec<String>>,
    #[serde(default)]
    seated_at: Option<String>,
    #[serde(default)]
    starts_at: String,
    #[serde(default)]
    ends_at: String,
    #[serde(default)]
    held_from: String,
}

impl BookingRow {
    /// As a table shows it.
    fn hint(&self, status: &str) -> held::BookingHintWire {
        held::BookingHintWire {
            booking_id: self.id.clone(),
            status: status.into(),
            guest_name: self.guest_name.clone(),
            party_size: self.party_size,
            starts_at: self.starts_at.clone(),
            ends_at: self.ends_at.clone(),
            held_from: self.held_from.clone(),
        }
    }
}

pub(crate) fn seat_of(t: &TableWire) -> madar_seating::Table<String> {
    madar_seating::Table {
        id: t.id.clone(),
        label: t.label.clone(),
        seats: t.seats,
        section_id: t.section_id.clone(),
        joins_with: t.joins_with.clone(),
    }
}

/// The branch's own pairs, or any two in one section until it lists some.
fn joins_of(tables: &[TableWire]) -> Joins {
    let active: Vec<_> = tables.iter().filter(|t| t.is_active).map(seat_of).collect();
    Joins::of(&active)
}

fn label_of(tables: &[TableWire], ids: &[String]) -> String {
    ids.iter()
        .filter_map(|id| tables.iter().find(|t| &t.id == id))
        .map(|t| t.label.as_str())
        .collect::<Vec<_>>()
        .join(" + ")
}

fn uuids(ids: &[String]) -> Result<Vec<uuid::Uuid>, CoreError> {
    ids.iter().map(|id| parse_uuid("table_ids", id)).collect()
}
