//! How long a table is taken, on this till: the shared rule (`madar_stay`)
//! over what the till holds. When the party sat and what staff said come from
//! the floor mirror, their newest order from the bills (queued ones too), and
//! who is next from the booking rows. All local, on the corrected clock.
//!
//! The answer is calculated on every read and never stored, so every device
//! that has the same facts says the same.

use madar_stay::{Outlook, Party, StaffEnd, StayRules, TableNow};
use madar_time::ext::*;
use madar_time::{Duration, OffsetDateTime};

use crate::booking_desk::seat_of;
use crate::error::{CoreError, CoreResult};
use crate::feed_reads::status_now;
use crate::held::{self, TableWire};
use crate::store::Store;
use crate::time_compat::api_instant;
use crate::timefmt::TimeStyle;
use crate::{bookings, i18n, sync_pull, timefmt, MadarCore};

pub(crate) const OP: &str = "set_table_stay";

pub(crate) fn ms(at: OffsetDateTime) -> i64 {
    madar_time::compat::unix_micros(at) / 1000
}

fn ms_of(text: &str) -> Option<i64> {
    api_instant(text).map(ms)
}

pub(crate) fn text(at: i64) -> String {
    madar_time::wire::from_unix_millis(at)
        .map(|t| t.rfc3339())
        .unwrap_or_default()
}

/// How `t` stands. A seated row whose clock never arrived counts from its
/// newest order; with neither there is nothing to calculate from.
pub(crate) fn table_now(t: &TableWire, last_order_at: Option<&str>) -> TableNow {
    let last_order_at = last_order_at.and_then(ms_of);
    match t.status.as_str() {
        "dirty" => TableNow::NeedsClearing,
        "seated" => match t.seated_at.as_deref().and_then(ms_of).or(last_order_at) {
            Some(seated_at) => TableNow::Seated(Party {
                seated_at,
                last_order_at,
                staff_end_at: t.staff_end_at.as_deref().and_then(ms_of),
                staff_end_set_at: t.staff_end_set_at.as_deref().and_then(ms_of),
            }),
            None => TableNow::Free,
        },
        _ => TableNow::Free,
    }
}

/// Keep "Staying longer" for the party at `table_id`, at every table joined
/// for them. The change made last stands, whichever is applied first. Nobody
/// there: nothing to keep.
pub(crate) fn set_local(store: &Store, table_id: &str, said: &StaffEnd) -> CoreResult<()> {
    let mut tables = held::load_tables(store)?;
    let Some(party) = tables
        .iter()
        .find(|t| t.id == table_id && t.status == "seated")
        .map(|t| t.party_id.clone())
    else {
        return Ok(());
    };
    for t in tables.iter_mut().filter(|t| {
        t.id == table_id || (party.is_some() && t.party_id == party && t.status == "seated")
    }) {
        // A word from before this party sat is about whoever was there then.
        let before = t.seated_at.as_deref().and_then(ms_of);
        if before.is_some_and(|sat| said.set_at < sat) {
            continue;
        }
        let kept = t
            .staff_end_set_at
            .as_deref()
            .and_then(ms_of)
            .map(|set_at| StaffEnd {
                end_at: t.staff_end_at.as_deref().and_then(ms_of),
                set_at,
                id: t.staff_end_id.clone().unwrap_or_default(),
            });
        if kept.is_some_and(|k| madar_stay::latest(&k, said) != said) {
            continue;
        }
        t.staff_end_at = said.end_at.map(text);
        t.staff_end_set_at = Some(text(said.set_at));
        t.staff_end_id = Some(said.id.clone());
    }
    store.kv_put(held::K_FLOOR_TABLES, &serde_json::to_string(&tables)?)
}

/// A queued change, read back from its outbox row.
pub(crate) fn queued(request: &serde_json::Value) -> Option<StaffEnd> {
    Some(StaffEnd {
        end_at: request["end_at"].as_str().and_then(ms_of),
        set_at: ms_of(request["set_at"].as_str()?)?,
        id: request["id"].as_str()?.to_string(),
    })
}

/// A confirmed booking that has a table next.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct NextUp {
    pub id: String,
    pub guest_name: String,
    pub party_size: i32,
    pub starts_at: OffsetDateTime,
    pub ends_at: Option<OffsetDateTime>,
    pub held_from: Option<OffsetDateTime>,
    pub table_ids: Vec<String>,
    /// When staff said the guest is here.
    pub arrived_at: Option<OffsetDateTime>,
    /// The guest picked the table themselves.
    pub chosen: bool,
}

impl NextUp {
    pub(crate) fn arrived(&self) -> bool {
        self.arrived_at.is_some()
    }

    /// Still somebody to seat: their time is not over, or they are here. As
    /// long as the server waits with them (`madar_stay::no_show_at`).
    fn stands(&self, now: OffsetDateTime) -> bool {
        let here = Duration::minutes(i64::from(madar_stay::HERE_MINUTES));
        self.ends_at.is_none_or(|e| e > now) || self.arrived_at.is_some_and(|at| at + here > now)
    }

    pub(crate) fn rule(&self) -> madar_stay::NextBooking {
        madar_stay::NextBooking {
            starts_at: ms(self.starts_at),
            ends_at: self.ends_at.map(ms),
            held_from: self.held_from.map(ms),
        }
    }
}

/// A time to pick for "Until a set time".
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct StayTimeView {
    /// RFC3339 instant (UTC).
    pub at: String,
    /// On the branch's clock, in the till's language.
    pub label: String,
}

/// Six hours of quarter hours.
const STAY_TIMES: i64 = 24;

/// Everything one look at the floor needs, read once.
pub(crate) struct Room {
    pub now: i64,
    pub rules: StayRules,
    pub tables: Vec<TableWire>,
    /// Confirmed bookings not over yet, soonest first.
    pub next: Vec<NextUp>,
    /// Newest order by table.
    orders: std::collections::HashMap<String, String>,
}

impl Room {
    pub(crate) fn table(&self, id: &str) -> Option<&TableWire> {
        self.tables.iter().find(|t| t.id == id)
    }

    pub(crate) fn now_at(&self, t: &TableWire) -> TableNow {
        // Joined tables: an order on any of the party's bills counts for all.
        let last = self
            .tables
            .iter()
            .filter(|o| o.id == t.id || (t.party_id.is_some() && o.party_id == t.party_id))
            .filter_map(|o| self.orders.get(&o.id))
            .max_by_key(|at| ms_of(at));
        table_now(t, last.map(String::as_str))
    }

    pub(crate) fn outlook(&self, t: &TableWire) -> Option<Outlook> {
        madar_stay::outlook(&self.now_at(t), &self.rules, self.now)
    }

    /// The table's next confirmed booking, leaving out `own`.
    pub(crate) fn next_at(&self, table_id: &str, own: Option<&str>) -> Option<&NextUp> {
        self.next
            .iter()
            .find(|b| Some(b.id.as_str()) != own && b.table_ids.iter().any(|t| t == table_id))
    }

    pub(crate) fn walk_in(
        &self,
        table_id: &str,
        own: Option<&str>,
    ) -> Option<(&NextUp, madar_stay::WalkIn)> {
        let next = self.next_at(table_id, own)?;
        madar_stay::walk_in(&next.rule(), &self.rules, self.now).map(|w| (next, w))
    }

    /// Free now, and nobody is expected there within a usual stay: where a
    /// party of `size` could sit instead, best fit first.
    pub(crate) fn instead(
        &self,
        size: i32,
        not: &[String],
        own: Option<&str>,
    ) -> Option<&TableWire> {
        let section = not
            .first()
            .and_then(|id| self.table(id))
            .and_then(|t| t.section_id.as_deref());
        self.best(
            self.tables
                .iter()
                .filter(|t| t.is_active && t.status == "free" && !not.contains(&t.id))
                .filter(|t| self.walk_in(&t.id, own).is_none()),
            size,
            section,
        )
    }

    /// The shared best fit among `free`, one table only: these answers name one.
    pub(crate) fn best<'a>(
        &'a self,
        free: impl Iterator<Item = &'a TableWire>,
        size: i32,
        section: Option<&str>,
    ) -> Option<&'a TableWire> {
        let free: Vec<_> = free
            .map(|t| madar_seating::Table {
                joins_with: Vec::new(),
                ..seat_of(t)
            })
            .collect();
        let free: Vec<_> = free.iter().collect();
        let section = section.map(str::to_string);
        let fit =
            madar_seating::best_fit(&free, size, section.as_ref(), madar_seating::Joins::Listed)?;
        self.table(fit.tables.first()?)
    }
}

/// Fill each table's times on the floor view.
pub(crate) fn attach(core: &MadarCore, view: &mut held::FloorLayoutView, room: &Room) {
    let loc = core.current_locale();
    for v in view.tables.iter_mut() {
        let Some(t) = room.table(&v.id) else { continue };
        let Some(o) = room.outlook(t) else { continue };
        v.planned_end_at = o.planned_end.map(text);
        if o.over_by_minutes > 0 {
            v.over_by_minutes = Some(i32::try_from(o.over_by_minutes).unwrap_or(i32::MAX));
            v.over_by = Some(over_by(&loc, o.over_by_minutes));
        }
        v.stay_set_at = t
            .staff_end_set_at
            .clone()
            .filter(|_| t.staff_end_at.is_some());
        v.needed_by = room
            .next_at(&t.id, None)
            .filter(|b| o.free_at > ms(b.starts_at))
            .map(|b| {
                let time = core.wall_time(&b.starts_at.rfc3339());
                i18n::tr(&loc, "tables.needed_by").replace("{time}", &time)
            });
    }
}

fn over_by(loc: &str, minutes: i64) -> String {
    if minutes < 60 {
        return i18n::tr_count(loc, "tables.over_by", minutes)
            .replace("{minutes}", &minutes.to_string());
    }
    i18n::tr(loc, "tables.over_by_hours")
        .replace("{hours}", &(minutes / 60).to_string())
        .replace("{minutes}", &(minutes % 60).to_string())
}

impl MadarCore {
    /// The branch's three numbers, as its settings row says; the defaults for
    /// a row from before them.
    pub(crate) fn stay_rules(&self) -> StayRules {
        let d = StayRules::default();
        let Ok(branch) = self.session_branch_id() else {
            return d;
        };
        let row = sync_pull::branch_settings_row(&self.store, &branch).unwrap_or_default();
        let n = |key: &str, d: i32| {
            row[key]
                .as_i64()
                .and_then(|v| i32::try_from(v).ok())
                .unwrap_or(d)
        };
        StayRules {
            usual_stay_minutes: n("usual_stay_minutes", d.usual_stay_minutes),
            clearing_minutes: n("clearing_minutes", d.clearing_minutes),
            early_warning_minutes: n("early_warning_minutes", d.early_warning_minutes),
        }
    }

    pub(crate) fn wall_time(&self, rfc3339: &str) -> String {
        timefmt::format(
            &self.store,
            rfc3339,
            TimeStyle::Time,
            &self.current_locale(),
        )
    }

    /// Confirmed bookings that are not over (or whose guest is here), soonest first, with this till's
    /// queued answers applied. The rows know every booking of a table; the
    /// floor's own hint only one, which is the seated party's while they sit,
    /// so it only fills in for a row that has not arrived.
    fn next_up(&self, tables: &[TableWire], now: OffsetDateTime) -> Vec<NextUp> {
        #[derive(serde::Deserialize)]
        struct Row {
            id: String,
            status: String,
            #[serde(default)]
            guest_name: String,
            #[serde(default)]
            party_size: i32,
            starts_at: String,
            #[serde(default)]
            ends_at: String,
            #[serde(default)]
            held_from: String,
            #[serde(default)]
            table_ids: Vec<String>,
            #[serde(default)]
            arrived_at: Option<String>,
            #[serde(default)]
            table_chosen: bool,
        }
        let rows: Vec<Row> = self
            .session_branch_id()
            .map(|b| sync_pull::rows_of_type(&self.store, &b, "booking"))
            .unwrap_or_default()
            .into_iter()
            .filter_map(|v| serde_json::from_value(v).ok())
            .collect();
        let hints: Vec<Row> = tables
            .iter()
            .filter_map(|t| Some((t, t.next_booking.clone()?)))
            .filter(|(_, h)| !rows.iter().any(|r| r.id == h.booking_id))
            .map(|(t, h)| Row {
                id: h.booking_id,
                status: h.status,
                guest_name: h.guest_name,
                party_size: h.party_size,
                starts_at: h.starts_at,
                ends_at: h.ends_at,
                held_from: h.held_from,
                table_ids: vec![t.id.clone()],
                arrived_at: None,
                table_chosen: false,
            })
            .collect();
        let here = self.queued_arrivals();
        let back = self.queued_back_to();
        let answered = self.queued_booking_answers();
        let mut next: Vec<NextUp> = rows
            .into_iter()
            .chain(hints)
            .filter(|r| status_now(&r.status, answered.get(&r.id)) == "confirmed")
            .filter_map(|r| {
                let said = match here.get(&r.id) {
                    Some(said) => said.clone(),
                    None => r.arrived_at,
                };
                Some(NextUp {
                    starts_at: api_instant(&r.starts_at)?,
                    ends_at: api_instant(&r.ends_at),
                    held_from: api_instant(&r.held_from),
                    arrived_at: said.as_deref().and_then(api_instant),
                    chosen: r.table_chosen,
                    table_ids: back.get(&r.id).cloned().unwrap_or(r.table_ids),
                    id: r.id,
                    guest_name: r.guest_name,
                    party_size: r.party_size,
                })
            })
            .filter(|b| b.stands(now))
            .collect();
        next.sort_by_key(|b| b.starts_at);
        next
    }

    pub(crate) fn room(&self) -> CoreResult<Room> {
        let now = self.corrected_now();
        let mut tables = held::load_tables(&self.store)?;
        let mut orders: std::collections::HashMap<String, String> = Default::default();
        for bill in self.overlay_bills(&self.bill_source()).unwrap_or_default() {
            let Some(at) = bill.table_id.clone() else {
                continue;
            };
            let newest = bill
                .lines
                .iter()
                .map(|l| l.round_fired_at.as_str())
                .chain([bill.opened_at.as_str()])
                .filter(|t| api_instant(t).is_some())
                .max_by_key(|t| ms_of(t));
            // A bill on a table is a party at it, whatever the mirror says.
            if let Some(t) = tables.iter_mut().find(|t| t.id == at) {
                if t.status != "seated" {
                    t.status = "seated".into();
                    t.seated_at = Some(bill.opened_at.clone());
                } else if t.seated_at.is_none() {
                    t.seated_at = Some(bill.opened_at.clone());
                }
            }
            if let Some(newest) = newest {
                let known = orders.get(&at).and_then(|k| ms_of(k));
                if known.is_none_or(|k| ms_of(newest).is_some_and(|n| n > k)) {
                    orders.insert(at, newest.to_string());
                }
            }
        }
        let next = self.next_up(&tables, now);
        Ok(Room {
            now: ms(now),
            rules: self.stay_rules(),
            tables,
            next,
            orders,
        })
    }

    /// Keep and queue one "Staying longer".
    fn say_stay(
        &self,
        room: &Room,
        table_id: String,
        end_at: Option<i64>,
    ) -> Result<(), CoreError> {
        self.session_branch_id()?;
        let Some(TableNow::Seated(party)) = room.table(&table_id).map(|t| room.now_at(t)) else {
            return Err(self.nobody_there());
        };
        let said = StaffEnd {
            end_at,
            set_at: self.corrected_now_ms(),
            id: uuid::Uuid::new_v4().to_string(),
        };
        let cmd = held::TableStateCommand {
            table_id: table_id.clone(),
            request: serde_json::json!({
                "id": said.id, "set_at": text(said.set_at), "end_at": said.end_at.map(text)
            }),
        };
        let payload = serde_json::to_string(&cmd)?;
        self.store.kv_atomic(|| {
            // Known from their bill alone: the mirror says so too from here.
            let sat = text(party.seated_at);
            held::set_table_state_local(
                &self.store,
                &table_id,
                Some("seated"),
                None,
                false,
                Some(&sat),
            )?;
            set_local(&self.store, &table_id, &said)?;
            self.enqueue_held_op(OP, format!("table-stay:{}", said.id), &payload)
        })?;
        self.send_in_background(Vec::new());
        Ok(())
    }

    fn nobody_there(&self) -> CoreError {
        CoreError::Validation {
            field: String::new(),
            detail: i18n::tr(&self.current_locale(), "tables.nobody_there"),
        }
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// The party at this table stays `minutes` more than expected (more than
    /// now, when they are over already). Nothing is moved or cancelled by it.
    pub async fn stay_longer(&self, table_id: String, minutes: i32) -> Result<(), CoreError> {
        let room = self.room()?;
        let planned = room
            .table(&table_id)
            .and_then(|t| room.outlook(t))
            .and_then(|o| o.planned_end);
        if planned.is_none() || !(1..=600).contains(&minutes) {
            return Err(self.nobody_there());
        }
        let end = madar_stay::longer(planned, room.now, minutes);
        self.say_stay(&room, table_id, Some(end))
    }

    /// The times to pick from for "Until a set time": the next quarter hours,
    /// as the branch's clock reads them. Empty with nobody at the table.
    pub fn stay_times(&self, table_id: String) -> Vec<StayTimeView> {
        const QUARTER: i64 = 15 * 60_000;
        let Ok(room) = self.room() else {
            return Vec::new();
        };
        let seated = room
            .table(&table_id)
            .is_some_and(|t| matches!(room.now_at(t), TableNow::Seated(_)));
        if !seated {
            return Vec::new();
        }
        let first = (room.now.div_euclid(QUARTER) + 1) * QUARTER;
        (0..STAY_TIMES)
            .map(|n| {
                let at = text(first + n * QUARTER);
                StayTimeView {
                    label: self.wall_time(&at),
                    at,
                }
            })
            .collect()
    }

    /// The party stays until `at` (RFC3339, one of [`Self::stay_times`]).
    pub async fn stay_until(&self, table_id: String, at: String) -> Result<(), CoreError> {
        let room = self.room()?;
        // A time that has gone by, or not a time: the sheet stood open.
        let end = ms_of(&at)
            .filter(|end| *end > room.now && *end - room.now <= 24 * 60 * 60_000)
            .ok_or_else(|| CoreError::Validation {
                field: "time".into(),
                detail: i18n::tr(&self.current_locale(), "tables.stay_bad_time"),
            })?;
        self.say_stay(&room, table_id, Some(end))
    }

    /// Back to the usual estimate.
    pub async fn stay_usual(&self, table_id: String) -> Result<(), CoreError> {
        self.say_stay(&self.room()?, table_id, None)
    }

    /// Before anyone is seated at `table_id`: its next booking, when that
    /// starts within the branch's usual stay (or the table already reads
    /// Reserved for it), and a table that would do instead. `booking_id`: the
    /// booked party being seated, whose own booking is not in their way.
    /// `None` for most tables. Local, on the corrected clock.
    pub fn seating_check(
        &self,
        table_id: String,
        covers: Option<i32>,
        booking_id: Option<String>,
    ) -> Option<bookings::WalkInWarningView> {
        let room = self.room().ok()?;
        room.table(&table_id)?;
        let own = booking_id.as_deref();
        let (next, w) = room.walk_in(&table_id, own)?;
        let loc = self.current_locale();
        let starts_at = next.starts_at.rfc3339();
        let headline = self.booked_words(next);
        let detail = if w.free_minutes == 0 {
            i18n::tr(&loc, "tables.due_now")
        } else {
            i18n::tr_count(&loc, "tables.free_for", w.free_minutes)
                .replace("{minutes}", &w.free_minutes.to_string())
        };
        let instead = room.instead(covers.unwrap_or(1), std::slice::from_ref(&table_id), own);
        let guest = self.booking_guests().remove(&next.id).unwrap_or_default();
        Some(bookings::WalkInWarningView {
            booking_id: next.id.clone(),
            guest_name: next.guest_name.clone(),
            starts_at,
            free_minutes: i32::try_from(w.free_minutes).unwrap_or(i32::MAX),
            reserved: w.reserved,
            headline,
            detail,
            notes: guest.notes,
            guest_phone: guest.phone,
            suggested_table_id: instead.map(|t| t.id.clone()),
            suggested_table_label: instead.map(|t| t.label.clone()),
            table_id,
        })
    }

    /// [`Self::seating_check`] for a walk-in nobody counted.
    pub fn walk_in_check(&self, table_id: String) -> Option<bookings::WalkInWarningView> {
        self.seating_check(table_id, None, None)
    }
}
