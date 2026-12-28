//! A booked table that is not free for its guest: what staff are told and
//! offered (`madar_stay::alert`, `madar_stay::choices`), and "They're here".
//!
//! Every device works it out for itself from what it holds. Nothing here moves
//! a party, moves a booking or ends a stay by itself: staff pick.

use std::collections::BTreeMap;

use madar_api::apis::bookings_api as api;
use madar_stay::{Alert, Bookable, Choice, Span, TableNow};
use madar_time::ext::*;

use crate::error::CoreError;
use crate::held::TableWire;
use crate::ledger_ops::within;
use crate::reservations::parse_uuid;
use crate::stay::{ms, text, NextUp, Room};
use crate::{bookings, i18n, sync_pull, MadarCore};

pub(crate) const ARRIVED_OP: &str = "booking_arrived";
/// Booking id to the alert staff said "Wait" to, on this device.
const K_WAITING: &str = "clash_waiting";

/// Staff picked "Wait" below this: a worse one is said again.
fn rank(a: Alert) -> u8 {
    match a {
        Alert::None => 0,
        Alert::Soon => 1,
        Alert::Urgent => 2,
    }
}

/// One way out, ready to press.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct ClashChoiceView {
    /// `move_booking` | `move_party` | `ask_then_move_booking` | `wait`.
    pub kind: String,
    /// "Give them T5", in the till's language.
    pub label: String,
    /// The table it leads to; `None` for `wait`.
    pub table_id: Option<String>,
    pub table_label: Option<String>,
}

/// A booking whose table is not free for it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct ClashAlertView {
    pub booking_id: String,
    pub guest_name: String,
    pub party_size: i32,
    /// The booked table somebody (or their plates) is at.
    pub table_id: String,
    pub table_label: String,
    /// The guest is here. Else their time is near.
    pub urgent: bool,
    /// "T4 will not be free for Nadine at 08:00 PM."
    pub headline: String,
    /// "Free about 08:25 PM.", or that it needs clearing.
    pub detail: String,
    /// "Chose this table", when the guest did.
    pub chosen: Option<String>,
    /// Staff picked "Wait" on this device: say it quietly.
    pub waiting: bool,
    /// Best first; the last is always `wait`.
    pub choices: Vec<ClashChoiceView>,
}

impl Room {
    /// Where booking `b` could have a table instead: the best fit that is not
    /// taken in its time. Free this minute when the guest is here.
    fn for_booking(&self, b: &NextUp) -> Option<&TableWire> {
        let usual = i64::from(self.rules.usual_stay_minutes) * 60_000;
        let starts = if b.arrived { self.now } else { ms(b.starts_at) };
        let ends = b
            .ends_at
            .map_or(ms(b.starts_at) + usual, ms)
            .max(starts + 60_000);
        let section = b
            .table_ids
            .first()
            .and_then(|id| self.table(id))
            .and_then(|t| t.section_id.as_deref());
        self.tables
            .iter()
            .filter(|t| t.is_active && t.seats >= b.party_size && !b.table_ids.contains(&t.id))
            .filter(|t| {
                let now = self.now_at(t);
                let free = matches!(now, TableNow::Free) && t.status == "free";
                (free || !b.arrived)
                    && madar_stay::can_book(
                        &now,
                        &self.rules,
                        self.now,
                        starts,
                        ends,
                        &self.booked(&t.id, &b.id),
                    ) == Bookable::Yes
            })
            // The order of `madar_seating::best_fit`, one table only.
            .min_by_key(|t| {
                (
                    t.status != "free",
                    t.section_id.as_deref() != section,
                    t.seats,
                    t.label.clone(),
                )
            })
    }

    /// The other bookings on a table.
    fn booked(&self, table_id: &str, own: &str) -> Vec<Span> {
        let usual = i64::from(self.rules.usual_stay_minutes) * 60_000;
        self.next
            .iter()
            .filter(|n| n.id != own && n.table_ids.iter().any(|t| t == table_id))
            .map(|n| Span {
                starts_at: ms(n.starts_at),
                ends_at: n.ends_at.map_or(ms(n.starts_at) + usual, ms),
            })
            .collect()
    }

    /// The first of a booking's tables that staff have to hear about, with how
    /// loudly.
    fn clash(&self, b: &NextUp) -> Option<(&TableWire, Alert)> {
        b.table_ids
            .iter()
            .filter_map(|id| self.table(id))
            .map(|t| {
                let now = self.now_at(t);
                let level =
                    madar_stay::alert(&now, &self.rules, self.now, ms(b.starts_at), b.arrived);
                (t, level)
            })
            .filter(|(_, level)| *level != Alert::None)
            .max_by_key(|(_, level)| rank(*level))
    }
}

impl MadarCore {
    fn waiting(&self) -> BTreeMap<String, u8> {
        self.store
            .kv_get(K_WAITING)
            .ok()
            .flatten()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default()
    }

    /// Bookings this till said "They're here" for and has not sent yet, with
    /// when it was said.
    pub(crate) fn queued_arrivals(&self) -> BTreeMap<String, String> {
        self.store
            .pending()
            .unwrap_or_default()
            .iter()
            .filter(|i| i.op_type == ARRIVED_OP)
            .filter_map(|i| serde_json::from_str::<bookings::SeatBookingCommand>(&i.payload).ok())
            .map(|c| {
                let at = c.request["arrived_at"].as_str().unwrap_or_default();
                (c.booking_id, at.to_string())
            })
            .collect()
    }

    fn clash_said(&self, key: &str, table: &str) -> CoreError {
        CoreError::Validation {
            field: String::new(),
            detail: i18n::tr(&self.current_locale(), key).replace("{table}", table),
        }
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// The bookings whose table is not free for them, the guests who are here
    /// first, then by time. A local read on the corrected clock; offline too.
    pub fn clash_alerts(&self) -> Vec<ClashAlertView> {
        let Ok(room) = self.room() else {
            return Vec::new();
        };
        let loc = self.current_locale();
        let waiting = self.waiting();
        let mut out: Vec<ClashAlertView> = Vec::new();
        for b in &room.next {
            let Some((t, level)) = room.clash(b) else {
                continue;
            };
            let urgent = level == Alert::Urgent;
            let party = matches!(room.now_at(t), TableNow::Seated(_));
            let headline = i18n::tr(
                &loc,
                if urgent {
                    "tables.clash_here"
                } else {
                    "tables.clash_soon"
                },
            )
            .replace("{name}", &b.guest_name)
            .replace("{table}", &t.label)
            .replace("{time}", &self.wall_time(&b.starts_at.rfc3339()));
            let detail = match room.outlook(t) {
                Some(o) if party => i18n::tr(&loc, "tables.free_about")
                    .replace("{time}", &self.wall_time(&text(o.free_at))),
                _ => i18n::tr(&loc, "tables.clash_clear"),
            };
            let give = room.for_booking(b);
            // One of two joined tables is not moved alone.
            let joined = t.party_id.is_some()
                && room
                    .tables
                    .iter()
                    .any(|o| o.id != t.id && o.status == "seated" && o.party_id == t.party_id);
            let to = (party && !joined)
                .then(|| room.instead(t.party_size.unwrap_or(1), &b.table_ids, None))
                .flatten();
            let choices = madar_stay::choices(b.chosen, give.is_some(), to.is_some())
                .into_iter()
                .map(|c| {
                    let (kind, key, at) = match c {
                        Choice::MoveBooking => ("move_booking", "tables.clash_give", give),
                        Choice::MoveParty => ("move_party", "tables.clash_move_party", to),
                        Choice::AskThenMoveBooking => {
                            ("ask_then_move_booking", "tables.clash_ask", give)
                        }
                        Choice::Wait => ("wait", "tables.clash_wait", None),
                    };
                    let label = at.map_or("", |t| t.label.as_str());
                    ClashChoiceView {
                        kind: kind.into(),
                        label: i18n::tr(&loc, key).replace("{table}", label),
                        table_id: at.map(|t| t.id.clone()),
                        table_label: at.map(|t| t.label.clone()),
                    }
                })
                .collect();
            out.push(ClashAlertView {
                booking_id: b.id.clone(),
                guest_name: b.guest_name.clone(),
                party_size: b.party_size,
                table_id: t.id.clone(),
                table_label: t.label.clone(),
                urgent,
                headline,
                detail,
                chosen: b.chosen.then(|| i18n::tr(&loc, "bookings.chose_table")),
                waiting: waiting.get(&b.id).is_some_and(|r| *r >= rank(level)),
                choices,
            });
        }
        out.sort_by_key(|a| !a.urgent);
        out
    }

    /// "Wait": staff know, the guest waits for the table. Kept on this device;
    /// it is said again when the guest is here.
    pub fn clash_wait(&self, booking_id: String) -> Result<(), CoreError> {
        let room = self.room()?;
        let mut waiting = self.waiting();
        // Only what still stands is kept.
        waiting.retain(|id, _| room.next.iter().any(|b| b.id == *id));
        let level = room
            .next
            .iter()
            .find(|b| b.id == booking_id)
            .and_then(|b| room.clash(b))
            .map(|(_, level)| rank(level));
        if let Some(level) = level {
            waiting.insert(booking_id, level);
        }
        self.store
            .kv_put(K_WAITING, &serde_json::to_string(&waiting)?)?;
        Ok(())
    }

    /// Give a booking this table instead of its own. A guest who is here is
    /// seated at it, offline too. One still to come is moved by the server,
    /// which has to answer: with no answer the booking stays where it is.
    pub async fn give_booking_table(
        &self,
        booking_id: String,
        table_id: String,
    ) -> Result<(), CoreError> {
        let (arrived, label) = {
            let room = self.room()?;
            let b = room
                .next
                .iter()
                .find(|b| b.id == booking_id)
                .ok_or_else(|| self.clash_said("bookings.not_waiting", ""))?;
            let t = room
                .table(&table_id)
                .ok_or_else(|| self.clash_said("tables.taken_now", ""))?;
            // As it stands now, not when the sheet was opened.
            if b.table_ids.contains(&t.id) || (b.arrived && t.status != "free") {
                return Err(self.clash_said("tables.taken_now", &t.label));
            }
            (b.arrived, t.label.clone())
        };
        if arrived {
            return self.seat_booking(booking_id, Some(table_id)).await;
        }
        let mut body = madar_api::models::UpdateBookingRequest::new();
        body.table_ids = Some(Some(vec![parse_uuid("table_id", &table_id)?]));
        let config = self.api.config();
        let moved = within(api::update_booking(
            &config,
            api::UpdateBookingParams {
                id: booking_id.clone(),
                update_booking_request: body,
            },
        ))
        .await
        .map_err(|e| match e {
            CoreError::Offline { .. } => self.clash_said("bookings.move_needs_net", &label),
            other => other,
        })?;
        // On this till's screens now, not when the feed brings it.
        let mut answer = serde_json::to_value(&moved)?;
        answer["table_chosen"] = false.into();
        let branch = self.signed_in_branch()?;
        sync_pull::fold_answer(&self.store, &branch, "booking", &booking_id, &answer)?;
        self.nudge_sync();
        Ok(())
    }

    /// "They're here": the guest of a booking is at the door and not seated
    /// yet. Shown at once and queued; said again, or late, it changes nothing.
    pub async fn booking_arrived(&self, booking_id: String) -> Result<(), CoreError> {
        let branch = self.signed_in_branch()?;
        let room = self.room()?;
        match room.next.iter().find(|b| b.id == booking_id) {
            Some(b) if b.arrived => return Ok(()),
            Some(_) => {}
            None => {
                // Seated, finished or cancelled by now: nobody waits. One this
                // till does not know, or one that is over, is said.
                let answered = self.queued_booking_answers();
                let done = answered.iter().any(|(id, _)| *id == booking_id)
                    || sync_pull::rows_of_type(&self.store, &branch, "booking")
                        .iter()
                        .any(|r| r["id"] == booking_id.as_str() && r["status"] != "confirmed");
                return if done {
                    Ok(())
                } else {
                    Err(self.clash_said("bookings.not_waiting", ""))
                };
            }
        }
        let at = self.corrected_now().rfc3339();
        let cmd = bookings::SeatBookingCommand {
            booking_id: booking_id.clone(),
            request: serde_json::json!({ "arrived_at": at }),
        };
        self.enqueue_held_op(
            ARRIVED_OP,
            format!("booking-arrived:{booking_id}"),
            &serde_json::to_string(&cmd)?,
        )?;
        sync_pull::fold_answer(
            &self.store,
            &branch,
            "booking",
            &booking_id,
            &serde_json::json!({ "arrived_at": at }),
        )?;
        self.send_in_background(Vec::new());
        Ok(())
    }
}
