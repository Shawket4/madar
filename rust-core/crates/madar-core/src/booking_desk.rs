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

use crate::bookings::{BookingView, SeatBookingCommand};
use crate::error::CoreError;
use crate::held::{self, TableWire};
use crate::ledger_ops::within;
use crate::reservations::parse_uuid;
use crate::{i18n, net, sync_pull, timefmt, MadarCore};

/// The table picked for a party has somebody (or their plates) at it. The
/// screen answers it with "Seat at another table".
pub const BOOKED_TABLE_BUSY: &str = "BOOKED_TABLE_BUSY";
/// The server's: no free table seats the party then. Whoever holds
/// `bookings.force` may book it anyway.
pub const BOOKING_NO_TABLE: &str = "BOOKING_NO_TABLE";
/// The server's: the table named was booked in the meantime.
pub const BOOKING_TABLE_TAKEN: &str = "BOOKING_TABLE_TAKEN";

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
        .map_err(|e| self.booking_refusal(e, "bookings.not_moved", party))?;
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
        let note = |t: &TableWire| -> Option<String> {
            let clash = held::walk_in_clash(
                t.next_booking
                    .as_ref()
                    .filter(|n| n.booking_id != booking_id),
                self.corrected_now(),
                Duration::minutes(held::WALK_IN_WINDOW_MINUTES),
            )?;
            Some(self.booked_words(&clash))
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
        Ok(SeatOptionsView {
            table_label: label_of(&tables, &b.table_ids),
            table_ids: b.table_ids,
            booking_id: b.id,
            guest_name: b.guest_name,
            party_size: b.party_size,
            busy,
            options,
            sitting,
        })
    }

    /// The party arrived: seat them at `table_ids` (empty: the tables booked
    /// for them). Optimistic-local and queued. A table with somebody else at
    /// it, or not cleared yet, is refused in words with nothing changed: two
    /// parties never share a table. `already_here` says the people sitting
    /// there ARE this party, so the two are joined.
    pub async fn seat_booking_at(
        &self,
        booking_id: String,
        table_ids: Vec<String>,
        already_here: bool,
    ) -> Result<(), CoreError> {
        let row = self.booking_row(&booking_id);
        let seated = row.as_ref().and_then(|b| self.seated_where(b));
        let same = |at: &Vec<String>| table_ids.iter().all(|t| at.contains(t));
        // Seated already, at another table: the server moves nobody for a
        // second seating, so say so before the floor here shows one.
        if seated.as_ref().is_some_and(|at| !same(at)) {
            return Err(self.said("sync.err_booking_seated_elsewhere"));
        }
        let at = if table_ids.is_empty() {
            row.as_ref()
                .map(|b| b.table_ids.clone())
                .unwrap_or_default()
        } else {
            table_ids.clone()
        };
        if seated.is_none() && !already_here {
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
        // The booked party is AT the table now: the canvas reads it seated,
        // with the booking's count as its covers, before the server confirms.
        let now = self.corrected_now().rfc3339();
        for t in table_ids.iter().filter(|_| !already_here) {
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
        }
        let cmd = SeatBookingCommand {
            booking_id: booking_id.clone(),
            request: request.into(),
        };
        self.enqueue_held_op(
            "seat_booking",
            format!("booking-seat:{booking_id}"),
            &serde_json::to_string(&cmd)?,
        )?;
        self.send_in_background(Vec::new());
        Ok(())
    }

    // ── helpers ──────────────────────────────────────────────────────────────

    /// The synced row of a booking, whatever its day or state.
    fn booking_row(&self, id: &str) -> Option<BookingRow> {
        let branch = self.signed_in_branch().ok()?;
        sync_pull::rows_of_type(&self.store, &branch, "booking")
            .into_iter()
            .find(|v| v["id"].as_str() == Some(id))
            .and_then(|v| serde_json::from_value(v).ok())
    }

    /// The tables this party was seated at, by the server or by this device's
    /// own queued seating; `None` while they are still expected.
    fn seated_where(&self, b: &BookingRow) -> Option<Vec<String>> {
        let queued = self
            .store
            .pending()
            .ok()?
            .into_iter()
            .filter(|i| i.op_type == "seat_booking")
            .filter_map(|i| serde_json::from_str::<SeatBookingCommand>(&i.payload).ok())
            .find(|c| c.booking_id == b.id);
        if let Some(c) = queued {
            let named: Option<Vec<String>> = c
                .request
                .get("table_ids")
                .and_then(|v| serde_json::from_value(v.clone()).ok());
            return Some(named.unwrap_or_else(|| b.table_ids.clone()));
        }
        (b.status == "seated").then(|| b.table_ids.clone())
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
    pub(crate) fn booked_words(&self, clash: &held::WalkInClash) -> String {
        let loc = self.current_locale();
        let time = timefmt::format(
            &self.store,
            &clash.starts_at.rfc3339(),
            timefmt::TimeStyle::Time,
            &loc,
        );
        i18n::tr(&loc, "tables.booked_for")
            .replace("{time}", &time)
            .replace("{name}", &clash.guest_name)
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
            e => e,
        }
    }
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
}

fn seat_of(t: &TableWire) -> madar_seating::Table<String> {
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
