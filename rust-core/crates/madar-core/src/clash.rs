//! A booked table that is not free for its guest: what staff are told and
//! offered (`madar_stay::alert`, `madar_stay::choices`), and "They're here".
//!
//! Every device works it out for itself from what it holds. Nothing here moves
//! a party, moves a booking or ends a stay by itself: staff pick.

use std::collections::BTreeMap;

use madar_stay::{Alert, Bookable, Choice, Span, TableNow};
use madar_time::ext::*;

use crate::error::CoreError;
use crate::feed_reads::status_now;
use crate::held::TableWire;
use crate::stay::{ms, text, NextUp, Room};
use crate::time_compat::api_instant;
use crate::{bookings, i18n, sync_pull, MadarCore};

pub(crate) const ARRIVED_OP: &str = "booking_arrived";
/// The alerts staff said "Wait" to, on this device: `booking:table` to how
/// loud it was. Another table for them is another alert.
const K_WAITING: &str = "clash_waiting";

fn wait_key(booking: &str, table: &str) -> String {
    format!("{booking}:{table}")
}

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
    /// The booked table somebody (or their plates) is at. Empty when the guest
    /// is here and has no table.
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
    /// They came late: a whole stay from now if a table has it, else what is
    /// left of their booking.
    fn for_booking(&self, b: &NextUp) -> Option<&TableWire> {
        let usual = i64::from(self.rules.usual_stay_minutes) * 60_000;
        let starts = if b.arrived() {
            self.now
        } else {
            ms(b.starts_at)
        };
        let ends = b
            .ends_at
            .map_or(ms(b.starts_at) + usual, ms)
            .max(starts + 60_000);
        let whole = b.arrived().then(|| ends.max(self.now + usual));
        whole
            .and_then(|ends| self.fits(b, starts, ends))
            .or_else(|| self.fits(b, starts, ends))
    }

    fn fits(&self, b: &NextUp, starts: i64, ends: i64) -> Option<&TableWire> {
        let section = b
            .table_ids
            .first()
            .and_then(|id| self.table(id))
            .and_then(|t| t.section_id.as_deref());
        let could = self
            .tables
            .iter()
            .filter(|t| t.is_active && !b.table_ids.contains(&t.id))
            .filter(|t| {
                let now = self.now_at(t);
                let free = matches!(now, TableNow::Free) && t.status == "free";
                (free || !b.arrived())
                    && madar_stay::can_book(
                        &now,
                        &self.rules,
                        self.now,
                        starts,
                        ends,
                        &self.booked(&t.id, &b.id),
                    ) == Bookable::Yes
            });
        // One free this minute before one that will be.
        let (free, later): (Vec<_>, Vec<_>) = could.partition(|t| t.status == "free");
        self.best(free.into_iter(), b.party_size, section)
            .or_else(|| self.best(later.into_iter(), b.party_size, section))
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
                    madar_stay::alert(&now, &self.rules, self.now, ms(b.starts_at), b.arrived());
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
    /// when it was said. `None`: "Not here yet" was said since, so an earlier
    /// "here" does not count, the row's neither.
    pub(crate) fn queued_arrivals(&self) -> BTreeMap<String, Option<String>> {
        let mut here = BTreeMap::new();
        for i in self.store.pending().unwrap_or_default() {
            if i.op_type == ARRIVED_OP {
                if let Ok(c) = serde_json::from_str::<bookings::SeatBookingCommand>(&i.payload) {
                    let at = c.request["arrived_at"].as_str().map(str::to_string);
                    here.insert(c.booking_id, at);
                }
            } else if i.op_type == "unseat_booking" {
                if let Ok(c) = serde_json::from_str::<bookings::UnseatBookingCommand>(&i.payload) {
                    here.insert(c.booking_id, None);
                }
            }
        }
        here
    }

    /// The tables a party this till put back waits for, until the server says.
    pub(crate) fn queued_back_to(&self) -> BTreeMap<String, Vec<String>> {
        self.store
            .pending()
            .unwrap_or_default()
            .iter()
            .filter(|i| i.op_type == "unseat_booking")
            .filter_map(|i| serde_json::from_str::<bookings::UnseatBookingCommand>(&i.payload).ok())
            .map(|c| (c.booking_id, c.back_to))
            .collect()
    }

    /// The bookings whose table is not free for them, the guests who are here
    /// first, then by time. A local read on the corrected clock; the floor view
    /// carries it.
    pub(crate) fn clashes(&self, room: &Room) -> Vec<ClashAlertView> {
        let loc = self.current_locale();
        let waiting = self.waiting();
        let mut out: Vec<ClashAlertView> = Vec::new();
        for b in &room.next {
            let Some((t, level)) = room.clash(b) else {
                // Here, and no table is theirs: it went to somebody else.
                if b.arrived() && !b.table_ids.iter().any(|t| room.table(t).is_some()) {
                    out.push(self.no_table(room, b, &loc, &waiting));
                }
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
                waiting: waiting
                    .get(&wait_key(&b.id, &t.id))
                    .is_some_and(|r| *r >= rank(level)),
                choices,
            });
        }
        out.sort_by_key(|a| !a.urgent);
        out
    }

    fn no_table(
        &self,
        room: &Room,
        b: &NextUp,
        loc: &str,
        waiting: &BTreeMap<String, u8>,
    ) -> ClashAlertView {
        let give = room.for_booking(b);
        let mut choices: Vec<ClashChoiceView> = give
            .map(|t| ClashChoiceView {
                kind: "move_booking".into(),
                label: i18n::tr(loc, "tables.clash_give").replace("{table}", &t.label),
                table_id: Some(t.id.clone()),
                table_label: Some(t.label.clone()),
            })
            .into_iter()
            .collect();
        choices.push(ClashChoiceView {
            kind: "wait".into(),
            label: i18n::tr(loc, "tables.clash_wait"),
            table_id: None,
            table_label: None,
        });
        ClashAlertView {
            booking_id: b.id.clone(),
            guest_name: b.guest_name.clone(),
            party_size: b.party_size,
            table_id: String::new(),
            table_label: String::new(),
            urgent: true,
            headline: i18n::tr(loc, "tables.clash_no_table").replace("{name}", &b.guest_name),
            detail: match give {
                Some(t) => i18n::tr(loc, "tables.clash_other_free").replace("{table}", &t.label),
                None => i18n::tr(loc, "tables.clash_none_free"),
            },
            chosen: None,
            waiting: waiting.contains_key(&wait_key(&b.id, "")),
            choices,
        }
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
    /// "Wait": staff know, the guest waits for the table. Kept on this device;
    /// it is said again when the guest is here.
    pub fn clash_wait(&self, booking_id: String) -> Result<(), CoreError> {
        let room = self.room()?;
        let mut waiting = self.waiting();
        // Only what still stands is kept.
        waiting.retain(|key, _| room.next.iter().any(|b| key.starts_with(&b.id)));
        if let Some(b) = room.next.iter().find(|b| b.id == booking_id) {
            match room.clash(b) {
                Some((t, level)) => waiting.insert(wait_key(&b.id, &t.id), rank(level)),
                None if b.arrived() => waiting.insert(wait_key(&b.id, ""), rank(Alert::Urgent)),
                None => None,
            };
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
        let arrived = {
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
            if b.table_ids.contains(&t.id) || (b.arrived() && t.status != "free") {
                return Err(self.clash_said("tables.taken_now", &t.label));
            }
            b.arrived()
        };
        if arrived {
            return self
                .seat_booking_at(booking_id, vec![table_id], false, false)
                .await;
        }
        self.move_booking(booking_id.clone(), None, None, vec![table_id], false)
            .await?;
        // Not the table they chose any more.
        let branch = self.signed_in_branch()?;
        let moved = serde_json::json!({ "table_chosen": false });
        sync_pull::fold_answer(&self.store, &branch, "booking", &booking_id, &moved)?;
        Ok(())
    }

    /// "They're here": the guest of a booking is at the door and not seated
    /// yet, however late, a no-show too: they are back with everything they
    /// told us. Shown at once and queued; said again, or for a party seated
    /// since, it changes nothing.
    pub async fn booking_arrived(&self, booking_id: String) -> Result<(), CoreError> {
        let branch = self.signed_in_branch()?;
        let room = self.room()?;
        let row = sync_pull::rows_of_type(&self.store, &branch, "booking")
            .into_iter()
            .find(|r| r["id"] == booking_id.as_str());
        let up = room.next.iter().find(|b| b.id == booking_id);
        let answered = self.queued_booking_answers();
        let status = row
            .as_ref()
            .and_then(|r| r["status"].as_str())
            // Known from the floor's own hint alone.
            .or(up.map(|_| "confirmed"))
            .ok_or_else(|| self.clash_said("bookings.not_waiting", ""))?;
        let back = match status_now(status, answered.get(&booking_id)) {
            "confirmed" if up.is_some_and(NextUp::arrived) => return Ok(()),
            "confirmed" => false,
            "no_show" => true,
            // Seated or finished by now: nobody waits.
            _ => return Ok(()),
        };
        let now = self.corrected_now();
        let at = now.rfc3339();
        let cmd = bookings::SeatBookingCommand {
            booking_id: booking_id.clone(),
            request: serde_json::json!({ "arrived_at": at }),
            gone_bills: Vec::new(),
        };
        self.enqueue_held_op(
            ARRIVED_OP,
            // Its own id each time: a guest can be brought back twice.
            format!("booking-arrived:{booking_id}:{}", ms(now)),
            &serde_json::to_string(&cmd)?,
        )?;
        let mut answer = serde_json::json!({ "arrived_at": at });
        if let (true, Some(row)) = (back, &row) {
            answer["status"] = "confirmed".into();
            answer["no_show_at"] = serde_json::Value::Null;
            // A table booked again meanwhile is the other guest's, as the
            // server will say.
            let theirs: Vec<&str> = row["table_ids"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|t| t.as_str())
                .collect();
            let span = |k: &str| row[k].as_str().and_then(api_instant).map(ms);
            let taken = |t: &str| {
                span("starts_at")
                    .zip(span("ends_at"))
                    .is_some_and(|(from, to)| {
                        room.booked(t, &booking_id)
                            .iter()
                            .any(|s| s.starts_at < to && s.ends_at > from)
                    })
            };
            let labels = row["table_labels"].as_array().cloned().unwrap_or_default();
            let kept: Vec<usize> = (0..theirs.len()).filter(|i| !taken(theirs[*i])).collect();
            if kept.len() < theirs.len() {
                answer["table_ids"] = kept.iter().map(|i| theirs[*i]).collect();
                answer["table_labels"] = kept
                    .iter()
                    .filter_map(|i| labels.get(*i))
                    .cloned()
                    .collect();
            }
        }
        sync_pull::fold_answer(&self.store, &branch, "booking", &booking_id, &answer)?;
        self.send_in_background(Vec::new());
        Ok(())
    }
}
