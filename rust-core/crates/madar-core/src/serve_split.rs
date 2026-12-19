//! "Who's serving?", split across the items of one sale (owner, 2026-12-04).
//!
//! One tap on a person still credits the whole sale to them
//! ([`crate::teller_pick`], `sold_by`). This module is the other answer: the
//! Charge sheet's "Split by item" view, where the tapped person is the active
//! one and tapping a line gives it to them, a line of several units can be
//! divided between people, and a tip is given out by person.
//!
//! The RULE is madar-shared's `madar_money::serve`, the copy the server runs:
//! what a person's units are worth, the tip pre-fill, the lead person, the
//! check that every unit has a person. What lives here is the till's side:
//!
//! - the lines a split runs over ([`ServeLine`]: the cart's, a bill's, an
//!   online order's), with what each adds to the subtotal;
//! - the teller's answer so far ([`ServeDraft`]) and the edits the sheet makes
//!   to it ([`paint`], [`rest_to`], [`set_units`], [`set_tip`]), each a pure
//!   function, so the screen holds no rule of its own;
//! - what the sheet shows ([`view`]): who has what, what is still without a
//!   person, the tip row, and whether the tender may open (`ready`);
//! - the gate at checkout ([`resolve`]): on the money path the split must be
//!   whole and its tip must add up, or the sale is refused BEFORE anything is
//!   queued. (The server never refuses over a split; the till never sends a
//!   broken one.)
//!
//! A split that gives everything to one person is a sale with one person:
//! `sold_by`, nothing more on the wire.

use madar_money::serve;
use madar_money::Minor;

use crate::error::CoreError;

/// A split with units still without a person.
pub const SPLIT_NOT_WHOLE: &str = "give every item a person before taking payment";
/// A split whose tip amounts do not add up to the tip.
pub const SPLIT_TIPS: &str = "the tip amounts must add up to the tip";
/// A split naming a line the sale does not have.
pub const SPLIT_LINE: &str = "the order changed: split it again";

/// One line of the sale being charged, as the split view lists it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServeLine {
    /// What names the line on its own path: a cart line's key, a bill line's
    /// id (`open_ticket_items.id`), an online order's line position.
    pub key: String,
    pub name: String,
    pub size_label: Option<String>,
    /// Its units (a combo: how many combos).
    pub qty: i64,
    /// What the line adds to the subtotal.
    pub value_minor: i64,
}

/// Units of a line given to one person.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ServeUnits {
    pub user_id: String,
    pub units: i64,
}

/// One line of the teller's answer.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ServeDraftLine {
    pub key: String,
    /// Who has its units so far. A person at 0 units is kept: it is a counter
    /// the teller opened and has not filled yet.
    pub served_by: Vec<ServeUnits>,
}

/// One person's part of the tip.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ServeTip {
    pub user_id: String,
    pub amount_minor: i64,
}

/// The teller's answer so far. It lives with the Charge sheet and travels
/// back into every call; the core keeps none of it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ServeDraft {
    pub lines: Vec<ServeDraftLine>,
    /// The tip by person, once the teller has changed it. Empty: the tip
    /// follows the items (the pre-fill).
    pub tips: Vec<ServeTip>,
}

// ── the edits ─────────────────────────────────────────────────

fn qty_of(lines: &[ServeLine], key: &str) -> Option<i64> {
    lines.iter().find(|l| l.key == key).map(|l| l.qty.max(0))
}

fn line_mut<'a>(draft: &'a mut ServeDraft, key: &str) -> &'a mut ServeDraftLine {
    if let Some(i) = draft.lines.iter().position(|l| l.key == key) {
        return &mut draft.lines[i];
    }
    draft.lines.push(ServeDraftLine {
        key: key.to_string(),
        served_by: Vec::new(),
    });
    let last = draft.lines.len() - 1;
    &mut draft.lines[last]
}

/// The draft over the sale's lines as they are now: a line the sale no longer
/// has is dropped, a share is held to what its line has left, and the same
/// person twice on a line is one share.
fn tidy(lines: &[ServeLine], draft: &ServeDraft) -> ServeDraft {
    let mut out = ServeDraft {
        lines: Vec::new(),
        tips: draft.tips.clone(),
    };
    for l in lines {
        let Some(d) = draft.lines.iter().find(|d| d.key == l.key) else {
            continue;
        };
        let mut left = l.qty.max(0);
        let mut served_by: Vec<ServeUnits> = Vec::new();
        for s in &d.served_by {
            let units = s.units.clamp(0, left);
            left -= units;
            match served_by.iter_mut().find(|x| x.user_id == s.user_id) {
                Some(x) => x.units += units,
                None => served_by.push(ServeUnits {
                    user_id: s.user_id.clone(),
                    units,
                }),
            }
        }
        if !served_by.is_empty() {
            out.lines.push(ServeDraftLine {
                key: l.key.clone(),
                served_by,
            });
        }
    }
    out
}

/// An edit to the items: the tip follows the items again.
fn edited(mut draft: ServeDraft) -> ServeDraft {
    draft.tips.clear();
    draft
}

/// Tap a line with `user_id` active: the whole line, every unit, is theirs.
/// Tapping a line that is already wholly theirs takes it back (no person).
pub fn paint(lines: &[ServeLine], draft: &ServeDraft, key: &str, user_id: &str) -> ServeDraft {
    let mut draft = tidy(lines, draft);
    let Some(qty) = qty_of(lines, key) else {
        return draft;
    };
    let line = line_mut(&mut draft, key);
    let wholly_theirs = line
        .served_by
        .iter()
        .filter(|s| s.units > 0)
        .all(|s| s.user_id == user_id)
        && line.served_by.iter().map(|s| s.units).sum::<i64>() == qty
        && qty > 0;
    line.served_by = if wholly_theirs {
        Vec::new()
    } else {
        vec![ServeUnits {
            user_id: user_id.to_string(),
            units: qty,
        }]
    };
    draft.lines.retain(|l| !l.served_by.is_empty());
    edited(draft)
}

/// "Rest to <person>": every unit still without a person is theirs.
pub fn rest_to(lines: &[ServeLine], draft: &ServeDraft, user_id: &str) -> ServeDraft {
    let mut draft = tidy(lines, draft);
    for l in lines {
        let qty = l.qty.max(0);
        let line = line_mut(&mut draft, &l.key);
        let given: i64 = line.served_by.iter().map(|s| s.units).sum();
        let left = qty - given;
        if left <= 0 {
            continue;
        }
        match line.served_by.iter_mut().find(|s| s.user_id == user_id) {
            Some(s) => s.units += left,
            None => line.served_by.push(ServeUnits {
                user_id: user_id.to_string(),
                units: left,
            }),
        }
    }
    draft.lines.retain(|l| !l.served_by.is_empty());
    edited(draft)
}

/// A Divide counter: `user_id` has `units` of the line, held between 0 and
/// what the others leave. At 0 the person stays on the line as an open
/// counter (this is also how another person is added to a divided line).
pub fn set_units(
    lines: &[ServeLine],
    draft: &ServeDraft,
    key: &str,
    user_id: &str,
    units: i64,
) -> ServeDraft {
    let mut draft = tidy(lines, draft);
    let Some(qty) = qty_of(lines, key) else {
        return draft;
    };
    let line = line_mut(&mut draft, key);
    let others: i64 = line
        .served_by
        .iter()
        .filter(|s| s.user_id != user_id)
        .map(|s| s.units)
        .sum();
    let units = units.clamp(0, (qty - others).max(0));
    match line.served_by.iter_mut().find(|s| s.user_id == user_id) {
        Some(s) => s.units = units,
        None => line.served_by.push(ServeUnits {
            user_id: user_id.to_string(),
            units,
        }),
    }
    edited(draft)
}

/// Take a person off a divided line (their counter goes; their units are
/// without a person again).
pub fn remove_person(
    lines: &[ServeLine],
    draft: &ServeDraft,
    key: &str,
    user_id: &str,
) -> ServeDraft {
    let mut draft = tidy(lines, draft);
    if let Some(line) = draft.lines.iter_mut().find(|l| l.key == key) {
        line.served_by.retain(|s| s.user_id != user_id);
    }
    draft.lines.retain(|l| !l.served_by.is_empty());
    edited(draft)
}

/// The tip row: `user_id` gets `amount_minor`. The first change starts from
/// the pre-fill, so the other people keep what they were shown.
pub fn set_tip(
    lines: &[ServeLine],
    draft: &ServeDraft,
    tip_minor: i64,
    user_id: &str,
    amount_minor: i64,
) -> ServeDraft {
    let mut draft = tidy(lines, draft);
    let people = serve::people(&split_lines(lines, &draft));
    let mut tips: Vec<ServeTip> = if tips_stand(&people, &draft.tips) {
        draft.tips.clone()
    } else {
        serve::tip_prefill(Minor::new(tip_minor), &people)
            .into_iter()
            .map(|t| ServeTip {
                user_id: t.person,
                amount_minor: t.amount.get(),
            })
            .collect()
    };
    if let Some(t) = tips.iter_mut().find(|t| t.user_id == user_id) {
        t.amount_minor = amount_minor.max(0);
    }
    draft.tips = tips;
    draft
}

/// Stated tips are the split's own: one amount for each of its people.
fn tips_stand(people: &[serve::Person], tips: &[ServeTip]) -> bool {
    !tips.is_empty()
        && tips.len() == people.len()
        && people
            .iter()
            .all(|p| tips.iter().any(|t| t.user_id == p.person))
}

// ── the view ──────────────────────────────────────────────────

/// The lines in the shared rule's vocabulary (shares of 0 units left out).
fn split_lines(lines: &[ServeLine], draft: &ServeDraft) -> Vec<serve::Line> {
    lines
        .iter()
        .map(|l| serve::Line {
            quantity: l.qty.max(0),
            value: Minor::new(l.value_minor),
            served_by: draft
                .lines
                .iter()
                .find(|d| d.key == l.key)
                .map(|d| {
                    d.served_by
                        .iter()
                        .filter(|s| s.units > 0)
                        .map(|s| serve::Served {
                            person: s.user_id.clone(),
                            units: s.units,
                        })
                        .collect()
                })
                .unwrap_or_default(),
        })
        .collect()
}

/// A person's units on a line, named.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServeUnitsView {
    pub user_id: String,
    pub name: String,
    pub units: i64,
}

/// One line of the split view.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServeLineView {
    pub key: String,
    pub name: String,
    pub size_label: Option<String>,
    pub qty: i64,
    pub value_minor: i64,
    /// Who has its units, in the order the teller gave them. A person at 0
    /// units is an open counter.
    pub served_by: Vec<ServeUnitsView>,
    /// Units still without a person.
    pub unassigned: i64,
}

/// One person of the split and what they have.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServePersonView {
    pub user_id: String,
    pub name: String,
    pub units: i64,
    /// What their units are worth (their part of the subtotal).
    pub value_minor: i64,
}

/// One person's part of the tip.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServeTipView {
    pub user_id: String,
    pub name: String,
    pub amount_minor: i64,
}

/// What the Charge sheet's split view shows.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServeSplitView {
    pub lines: Vec<ServeLineView>,
    /// The people who have units, largest first (the receipt's order).
    pub people: Vec<ServePersonView>,
    /// Units still without a person, over the whole sale.
    pub unassigned_units: i64,
    /// Every unit of every line has a person.
    pub whole: bool,
    /// More than one person has units.
    pub split: bool,
    /// The person with the largest share (`sold_by` on the wire).
    pub lead: Option<String>,
    pub tip_minor: i64,
    /// The tip row: shown when the sale is split AND has a tip. The pre-fill
    /// until the teller changes an amount.
    pub tips: Vec<ServeTipView>,
    /// The tip less what the row gives out: 0 when it adds up, above 0 with
    /// some still to give, below 0 when over.
    pub tips_left_minor: i64,
    /// The tender may open: whole, and a shown tip row adds up.
    pub ready: bool,
}

/// What the split view shows for `draft` over the sale's `lines`, with a
/// `tip_minor` tip. `name_of` names a person (the device's teller rows).
pub fn view(
    lines: &[ServeLine],
    draft: &ServeDraft,
    tip_minor: i64,
    name_of: &dyn Fn(&str) -> String,
) -> ServeSplitView {
    let draft = tidy(lines, draft);
    let split_lines = split_lines(lines, &draft);
    let people = serve::people(&split_lines);
    let whole = serve::whole(&split_lines);
    let is_split = serve::is_split(&people);
    let tip_minor = tip_minor.max(0);

    let line_views: Vec<ServeLineView> = lines
        .iter()
        .zip(&split_lines)
        .map(|(l, s)| ServeLineView {
            key: l.key.clone(),
            name: l.name.clone(),
            size_label: l.size_label.clone(),
            qty: l.qty.max(0),
            value_minor: l.value_minor,
            served_by: draft
                .lines
                .iter()
                .find(|d| d.key == l.key)
                .map(|d| {
                    d.served_by
                        .iter()
                        .map(|u| ServeUnitsView {
                            name: name_of(&u.user_id),
                            user_id: u.user_id.clone(),
                            units: u.units,
                        })
                        .collect()
                })
                .unwrap_or_default(),
            unassigned: s.unassigned(),
        })
        .collect();

    // The tip row: the teller's amounts when they are the split's own, else
    // the pre-fill; in the people's display order.
    let show_tips = is_split && tip_minor > 0;
    let amounts: Vec<(String, i64)> = if !show_tips {
        Vec::new()
    } else if tips_stand(&people, &draft.tips) {
        draft
            .tips
            .iter()
            .map(|t| (t.user_id.clone(), t.amount_minor))
            .collect()
    } else {
        serve::tip_prefill(Minor::new(tip_minor), &people)
            .into_iter()
            .map(|t| (t.person, t.amount.get()))
            .collect()
    };
    let by_size = serve::by_size(&people);
    let tips: Vec<ServeTipView> = by_size
        .iter()
        .filter_map(|p| {
            let (_, amount) = amounts.iter().find(|(id, _)| *id == p.person)?;
            Some(ServeTipView {
                user_id: p.person.clone(),
                name: name_of(&p.person),
                amount_minor: *amount,
            })
        })
        .collect();
    let tips_left_minor = if show_tips {
        tip_minor - tips.iter().map(|t| t.amount_minor).sum::<i64>()
    } else {
        0
    };

    ServeSplitView {
        people: by_size
            .iter()
            .map(|p| ServePersonView {
                user_id: p.person.clone(),
                name: name_of(&p.person),
                units: p.units,
                value_minor: p.value.get(),
            })
            .collect(),
        unassigned_units: line_views.iter().map(|l| l.unassigned).sum(),
        whole,
        split: is_split,
        lead: serve::lead(&people).map(|p| p.person.clone()),
        tip_minor,
        tips,
        tips_left_minor,
        ready: whole && tips_left_minor == 0,
        lines: line_views,
    }
}

// ── the gate at checkout ──────────────────────────────────────

/// A split the sale will carry.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Split {
    /// By line, in the sale's line order: its key and who served its units
    /// (id order, the shared rule's).
    pub lines: Vec<(String, Vec<serve::Served>)>,
    /// The people, in id order, with their units and what those are worth.
    pub people: Vec<serve::Person>,
    /// The tip amounts the till states (always one per person: the teller's,
    /// or the pre-fill), so the server stores exactly what the sheet showed.
    pub tips: Vec<serve::Tip>,
    /// The person with the largest share.
    pub lead: String,
}

impl Split {
    /// Each person's part of the sale's figures: the shared rule, the same
    /// call the server makes, so the till's own "By person" agrees with the
    /// server's before the sale has even synced.
    pub fn shares(&self, figures: &serve::Figures) -> Vec<serve::Share> {
        serve::shares(&self.people, figures, &self.tips)
    }
    /// The people largest first: the order a receipt names them in.
    pub fn named(&self) -> Vec<&str> {
        serve::by_size(&self.people)
            .into_iter()
            .map(|p| p.person.as_str())
            .collect()
    }
}

/// What a sale's split came to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum Resolved {
    /// Everything is one person's: a sale with one person (`sold_by`).
    One(String),
    Split(Split),
}

/// How a sale's path names a line on the wire.
pub(crate) enum LineName {
    /// Its position: in `items` (a counter sale), in `cart.lines` (an online
    /// order).
    Index(u32),
    /// `open_ticket_items.id` (a table bill).
    TicketLine(uuid::Uuid),
}

impl Split {
    /// The split as the request carries it (`serve_split`): each line named
    /// the way its path names lines, and the tip by person. A line `name_of`
    /// cannot name (a bill line the server has not numbered yet) is left out;
    /// the server gives its units to `sold_by`, the lead.
    pub fn wire(
        &self,
        name_of: impl Fn(usize, &str) -> Option<LineName>,
    ) -> madar_api::models::ServeSplitInput {
        use madar_api::models::{ServeSplitLineInput, ServeTipInput, ServedByInput};
        let lines: Vec<ServeSplitLineInput> = self
            .lines
            .iter()
            .enumerate()
            .filter_map(|(i, (key, by))| {
                let mut line = ServeSplitLineInput::new();
                match name_of(i, key)? {
                    LineName::Index(at) => line.item_index = Some(Some(at)),
                    LineName::TicketLine(id) => line.ticket_line_id = Some(Some(id)),
                }
                line.served_by = Some(
                    by.iter()
                        .filter_map(|s| {
                            Some(ServedByInput::new(
                                uuid::Uuid::parse_str(&s.person).ok()?,
                                i32::try_from(s.units).ok()?,
                            ))
                        })
                        .collect(),
                );
                Some(line)
            })
            .collect();
        let tips: Vec<ServeTipInput> = self
            .tips
            .iter()
            .filter_map(|t| {
                Some(ServeTipInput::new(
                    // A tip past the 32-bit range is left out, as before.
                    i64::from(t.amount.to_i32().ok()?),
                    uuid::Uuid::parse_str(&t.person).ok()?,
                ))
            })
            .collect();
        let mut wire = madar_api::models::ServeSplitInput::new();
        wire.lines = Some(lines);
        wire.tips = Some(tips);
        wire
    }
}

fn refuse(detail: &str) -> CoreError {
    CoreError::Validation {
        field: "serve_split".into(),
        detail: detail.into(),
    }
}

/// The gate: the teller's split over the sale's lines as they are at the
/// moment of charging. Strict, unlike the server: every unit must have a
/// person, every line of the draft must still be on the sale, and stated tips
/// must add up to `tip_minor`. `allowed` judges a person (on a branch that
/// asks: someone who can ring sales here).
pub(crate) fn resolve(
    lines: &[ServeLine],
    draft: &ServeDraft,
    tip_minor: i64,
    allowed: &dyn Fn(&str) -> bool,
) -> Result<Resolved, CoreError> {
    if draft
        .lines
        .iter()
        .any(|d| d.served_by.iter().any(|s| s.units > 0) && !lines.iter().any(|l| l.key == d.key))
    {
        return Err(refuse(SPLIT_LINE));
    }
    // Held to the lines as they are: a share larger than its line (the cart
    // shrank under the sheet) leaves units over, and the split is not whole.
    for d in &draft.lines {
        let qty = qty_of(lines, &d.key).unwrap_or(0);
        if d.served_by.iter().map(|s| s.units.max(0)).sum::<i64>() > qty {
            return Err(refuse(SPLIT_LINE));
        }
    }
    let split_lines = split_lines(lines, draft);
    if serve::check(&split_lines).is_err() {
        return Err(refuse(SPLIT_NOT_WHOLE));
    }
    let people = serve::people(&split_lines);
    if people.iter().any(|p| !allowed(&p.person)) {
        return Err(CoreError::Validation {
            field: "sold_by".into(),
            detail: crate::teller_pick::SOLD_BY_NOT_ELIGIBLE.into(),
        });
    }
    let Some(lead) = serve::lead(&people).map(|p| p.person.clone()) else {
        return Err(refuse(SPLIT_NOT_WHOLE));
    };
    if !serve::is_split(&people) {
        return Ok(Resolved::One(lead));
    }
    let tip_minor = tip_minor.max(0);
    let stated: Vec<serve::Tip> = draft
        .tips
        .iter()
        .map(|t| serve::Tip {
            person: t.user_id.clone(),
            amount: Minor::new(t.amount_minor),
        })
        .collect();
    let tips = if tips_stand(&people, &draft.tips) {
        if !serve::tips_add_up(Minor::new(tip_minor), &people, &stated) {
            return Err(refuse(SPLIT_TIPS));
        }
        stated
    } else {
        serve::tip_prefill(Minor::new(tip_minor), &people)
    };
    Ok(Resolved::Split(Split {
        lines: lines
            .iter()
            .zip(split_lines)
            .map(|(l, s)| {
                let mut by = s.served_by;
                by.sort_by(|a, b| a.person.cmp(&b.person));
                (l.key.clone(), by)
            })
            .collect(),
        people,
        tips,
        lead,
    }))
}

// ── the sale's lines, and the core's own answers ──────────────

/// A cart line's value while the sheet is open: what it adds to the subtotal
/// (a deal's cut and a staff comp out; a combo: its parts). Rewards are
/// picked in the Charge sheet itself; the sale's own figures, at checkout,
/// take them off ([`crate::checkout::prepare`]).
fn cart_line_value(l: &crate::cart::CartLineView) -> i64 {
    let mut priced = crate::cart::bill_lines_of_view(l);
    if l.kind != crate::menu::KIND_COMBO {
        if let (Some(first), Some(mark)) = (priced.first_mut(), l.staff_drink.as_ref()) {
            first.staff_comp_minor = mark.comp_minor;
        }
    }
    crate::pricing::line_nets(&priced).into_iter().sum()
}

/// The cart's lines as a split lists them, each with the value given.
pub(crate) fn cart_serve_lines(
    lines: &[crate::cart::CartLineView],
    value_of: impl Fn(usize, &crate::cart::CartLineView) -> i64,
) -> Vec<ServeLine> {
    lines
        .iter()
        .enumerate()
        .map(|(i, l)| ServeLine {
            key: l.key.clone(),
            name: l.name.clone(),
            size_label: l.size_label.clone(),
            qty: l.qty,
            value_minor: value_of(i, l),
        })
        .collect()
}

/// A bill's live lines as a split lists them. A line the server has not
/// numbered yet has no id to be named by: it is keyed by its place, and at
/// the settle its units go to the lead person.
pub(crate) fn ticket_serve_lines(lines: &[crate::tickets::TicketLineView]) -> Vec<ServeLine> {
    lines
        .iter()
        .enumerate()
        .filter(|(_, l)| !l.voided)
        .map(|(i, l)| ServeLine {
            key: if l.id.is_empty() {
                format!("{UNSENT_LINE}{i}")
            } else {
                l.id.clone()
            },
            name: l.name.clone(),
            size_label: l.size_label.clone(),
            qty: i64::from(l.qty),
            value_minor: l.line_total_minor,
        })
        .collect()
}

/// The key of a bill line the server has not numbered yet.
pub(crate) const UNSENT_LINE: &str = "unsent:";

/// An online order's lines as a split lists them, from its frozen
/// `cart.lines`: every line that is not a combo's part, keyed by its place in
/// that list (what the finalize names it by). A combo's header carries its
/// parts' money.
pub(crate) fn delivery_serve_lines(cart: &serde_json::Value) -> Vec<ServeLine> {
    let int =
        |l: &serde_json::Value, k: &str| l.get(k).and_then(serde_json::Value::as_i64).unwrap_or(0);
    let text = |l: &serde_json::Value, k: &str| {
        l.get(k)
            .and_then(serde_json::Value::as_str)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
    };
    let mut out: Vec<ServeLine> = Vec::new();
    let lines = cart
        .get("lines")
        .and_then(serde_json::Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    for (i, l) in lines.iter().enumerate() {
        let quantity = l
            .get("quantity")
            .and_then(serde_json::Value::as_i64)
            .unwrap_or(1);
        if text(l, "line_kind").as_deref() == Some("combo_part") {
            // What a part adds: its `line_total` plus its own add-ons and
            // optional fields (the server's `SnapshotLine::charged`).
            let extras: i64 = l
                .get("addons")
                .and_then(serde_json::Value::as_array)
                .map(|a| {
                    a.iter()
                        .map(|x| int(x, "unit_price") * int(x, "quantity"))
                        .sum::<i64>()
                })
                .unwrap_or(0)
                + l.get("optionals")
                    .and_then(serde_json::Value::as_array)
                    .map(|o| o.iter().map(|x| int(x, "price")).sum::<i64>())
                    .unwrap_or(0);
            if let Some(header) = out.last_mut() {
                header.value_minor += int(l, "line_total") + extras * quantity;
            }
            continue;
        }
        out.push(ServeLine {
            key: i.to_string(),
            name: text(l, "item_name").unwrap_or_default(),
            size_label: crate::cart::real_size(text(l, "size_label")),
            qty: quantity,
            value_minor: int(l, "line_total"),
        });
    }
    out
}

/// The people's names in a locale's own list form ("Ahmed, Sara").
pub(crate) fn name_list(locale: &str, names: &[String]) -> String {
    let sep = if locale.starts_with("ar") {
        "، "
    } else {
        ", "
    };
    names
        .iter()
        .filter(|n| !n.trim().is_empty())
        .cloned()
        .collect::<Vec<_>>()
        .join(sep)
}

/// The same list where no locale is at hand (a row's summary): the Arabic
/// comma when the names are written in Arabic.
pub(crate) fn name_list_auto(names: &[String]) -> String {
    let arabic = names
        .iter()
        .flat_map(|n| n.chars())
        .any(|c| ('\u{0600}'..='\u{06FF}').contains(&c));
    name_list(if arabic { "ar" } else { "en" }, names)
}

/// The names of the people a split sale's row is shared between
/// (`serve_shares`, largest first as the row lists them); `None` on every
/// other row, which names its one person as before.
pub(crate) fn names_of_row(row: &serde_json::Value) -> Option<Vec<String>> {
    let shares = row.get("serve_shares")?.as_array()?;
    if shares.len() < 2 {
        return None;
    }
    let names: Vec<String> = shares
        .iter()
        .filter_map(|s| s.get("name").and_then(serde_json::Value::as_str))
        .filter(|n| !n.trim().is_empty())
        .map(str::to_string)
        .collect();
    Some(names).filter(|n| n.len() > 1)
}

impl crate::MadarCore {
    /// A person's name from the device's teller rows; empty when it holds no
    /// row for them.
    pub(crate) fn serve_person_name(&self, user_id: &str) -> String {
        self.teller_rows()
            .iter()
            .find(|r| {
                r.get("user_id")
                    .or_else(|| r.get("id"))
                    .and_then(serde_json::Value::as_str)
                    .is_some_and(|id| id.eq_ignore_ascii_case(user_id))
            })
            .and_then(|r| r.get("name").and_then(serde_json::Value::as_str))
            .unwrap_or_default()
            .to_string()
    }

    /// The lines a counter sale's split runs over: the cart's (`table_id`: a
    /// table's own cart). Local rows only.
    pub fn serve_lines_cart(&self, table_id: Option<String>) -> Result<Vec<ServeLine>, CoreError> {
        let lines = crate::cart::lines(&self.store, table_id.as_deref())?;
        Ok(cart_serve_lines(&lines, |_, l| cart_line_value(l)))
    }

    /// The lines a table bill's split runs over: its live lines. Empty when
    /// this device holds no such bill.
    pub fn serve_lines_ticket(&self, ticket_id: String) -> Vec<ServeLine> {
        self.cached_ticket(&ticket_id)
            .map(|(_, view)| ticket_serve_lines(&view.lines))
            .unwrap_or_default()
    }

    /// The lines an online order's split runs over, from its synced row.
    /// Empty when this device holds no such order.
    pub fn serve_lines_delivery(&self, id: String) -> Vec<ServeLine> {
        let Ok(branch) = self.session_branch_id() else {
            return Vec::new();
        };
        crate::sync_pull::rows_of_type(&self.store, &branch, "delivery")
            .iter()
            .find(|r| r.get("id").and_then(serde_json::Value::as_str) == Some(id.as_str()))
            .and_then(|r| r.get("cart"))
            .map(delivery_serve_lines)
            .unwrap_or_default()
    }

    /// What the Charge sheet's split view shows for the teller's answer so
    /// far, over the sale's lines, with a `tip_minor` tip. Pure over its
    /// inputs but for the people's names (local teller rows).
    pub fn serve_split_view(
        &self,
        lines: Vec<ServeLine>,
        draft: ServeDraft,
        tip_minor: i64,
    ) -> ServeSplitView {
        view(&lines, &draft, tip_minor, &|id| self.serve_person_name(id))
    }

    /// The gate a money path runs on the teller's split, beside
    /// [`Self::resolve_sold_by`]: `None` when the sale carries no split (no
    /// draft, or one with no units given). A person must be someone who can
    /// ring sales here on a branch that asks; elsewhere any user id passes
    /// (the server judges it).
    pub(crate) fn resolve_serve_split(
        &self,
        lines: &[ServeLine],
        draft: Option<&ServeDraft>,
        tip_minor: i64,
    ) -> Result<Option<Resolved>, CoreError> {
        let Some(draft) = draft.filter(|d| {
            d.lines
                .iter()
                .any(|l| l.served_by.iter().any(|s| s.units > 0))
        }) else {
            return Ok(None);
        };
        let required = self.pick_teller_required();
        let eligible = crate::teller_pick::eligible(&self.teller_rows());
        let allowed = |person: &str| {
            let Ok(id) = uuid::Uuid::parse_str(person) else {
                return false;
            };
            !required
                || eligible
                    .iter()
                    .any(|p| uuid::Uuid::parse_str(&p.user_id).is_ok_and(|u| u == id))
        };
        resolve(lines, draft, tip_minor, &allowed).map(Some)
    }

    /// Who a sale names as `sold_by` once its split is resolved: a split's
    /// lead, the one person a split gave everything to, else the person
    /// picked for the whole order.
    pub(crate) fn picked_for_split(
        &self,
        picked: Option<crate::teller_pick::Picked>,
        serve: Option<&Resolved>,
    ) -> Option<crate::teller_pick::Picked> {
        let who = match serve {
            Some(Resolved::One(who)) => who,
            Some(Resolved::Split(split)) => &split.lead,
            None => return picked,
        };
        match uuid::Uuid::parse_str(who) {
            Ok(id) => Some(crate::teller_pick::Picked {
                id,
                name: Some(self.serve_person_name(who)).filter(|n| !n.trim().is_empty()),
            }),
            Err(_) => picked,
        }
    }

    /// "Ahmed, Sara": a split's people, largest first, as the receipt names
    /// them. A person this device holds no row for is left out.
    pub(crate) fn serve_split_names(&self, split: &Split) -> Option<String> {
        let names: Vec<String> = split
            .named()
            .into_iter()
            .map(|id| self.serve_person_name(id))
            .collect();
        Some(name_list(&self.current_locale(), &names)).filter(|s| !s.is_empty())
    }

    /// `serve_shares` for the sale's own row, in the feed's shape (each
    /// person's part of every figure, named), so the history, the receipt
    /// reprint and the till's "By person" read a queued sale and a synced one
    /// with the same code.
    pub(crate) fn serve_shares_json(
        &self,
        split: &Split,
        figures: &serve::Figures,
    ) -> serde_json::Value {
        // Largest first, the order the feed's row lists them in.
        let shares = split.shares(figures);
        serde_json::Value::Array(
            split
                .named()
                .into_iter()
                .filter_map(|who| shares.iter().find(|s| s.person == who))
                .map(|s| {
                    let name = Some(self.serve_person_name(&s.person)).filter(|n| !n.is_empty());
                    serde_json::json!({
                        "person": s.person, "name": name, "units": s.units,
                        "subtotal": s.subtotal, "discount": s.discount, "tax": s.tax,
                        "service_charge": s.service_charge, "delivery_fee": s.delivery_fee,
                        "total": s.total, "tip": s.tip, "refunded": s.refunded,
                    })
                })
                .collect(),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(key: &str, qty: i64, value: i64) -> ServeLine {
        ServeLine {
            key: key.into(),
            name: key.to_uppercase(),
            size_label: None,
            qty,
            value_minor: value,
        }
    }

    /// Three lattes (135.00) and a cake (33.50).
    fn basket() -> Vec<ServeLine> {
        vec![line("latte", 3, 13500), line("cake", 1, 3350)]
    }

    fn name(id: &str) -> String {
        id.to_uppercase()
    }

    fn units(v: &ServeSplitView, key: &str) -> Vec<(String, i64)> {
        v.lines
            .iter()
            .find(|l| l.key == key)
            .unwrap()
            .served_by
            .iter()
            .map(|u| (u.user_id.clone(), u.units))
            .collect()
    }

    fn ok(_: &str) -> bool {
        true
    }

    /// The detail a refused split names.
    fn refused(r: Result<Resolved, CoreError>) -> String {
        match r {
            Err(CoreError::Validation { field, detail }) if field == "serve_split" => detail,
            other => panic!("expected a refused split, got {other:?}"),
        }
    }

    #[test]
    fn nothing_assigned_is_not_whole_and_keeps_the_tender_shut() {
        let v = view(&basket(), &ServeDraft::default(), 0, &name);
        assert!(!v.whole && !v.ready && !v.split);
        assert_eq!(v.unassigned_units, 4);
        assert_eq!(v.lead, None);
        assert!(v.people.is_empty());
        assert_eq!(
            refused(resolve(&basket(), &ServeDraft::default(), 0, &ok)),
            SPLIT_NOT_WHOLE
        );
    }

    #[test]
    fn tapping_a_line_gives_every_unit_to_the_active_person() {
        let lines = basket();
        let d = paint(&lines, &ServeDraft::default(), "latte", "ahmed");
        let v = view(&lines, &d, 0, &name);
        assert_eq!(units(&v, "latte"), vec![("ahmed".to_string(), 3)]);
        assert_eq!(v.unassigned_units, 1, "the cake is still nobody's");
        assert!(!v.ready);

        // Another person taps the same line: it is theirs now, all of it.
        let d = paint(&lines, &d, "latte", "sara");
        assert_eq!(
            units(&view(&lines, &d, 0, &name), "latte"),
            vec![("sara".to_string(), 3)]
        );
        // The same person taps it again: taken back.
        let d = paint(&lines, &d, "latte", "sara");
        assert!(units(&view(&lines, &d, 0, &name), "latte").is_empty());
    }

    #[test]
    fn rest_to_gives_every_unit_still_without_a_person() {
        let lines = basket();
        let d = set_units(&lines, &ServeDraft::default(), "latte", "ahmed", 1);
        let d = rest_to(&lines, &d, "sara");
        let v = view(&lines, &d, 0, &name);
        assert_eq!(
            units(&v, "latte"),
            vec![("ahmed".to_string(), 1), ("sara".to_string(), 2)]
        );
        assert_eq!(units(&v, "cake"), vec![("sara".to_string(), 1)]);
        assert!(v.whole && v.ready && v.split);
        // Sara: two lattes and the cake.
        assert_eq!(v.lead.as_deref(), Some("sara"));
        assert_eq!(
            v.people
                .iter()
                .map(|p| (p.user_id.as_str(), p.units, p.value_minor))
                .collect::<Vec<_>>(),
            vec![("sara", 3, 12350), ("ahmed", 1, 4500)],
            "largest first"
        );
    }

    #[test]
    fn dividing_a_three_unit_line_is_held_to_its_quantity() {
        let lines = basket();
        let d = set_units(&lines, &ServeDraft::default(), "latte", "ahmed", 2);
        // An open counter for Sara (0), then one unit.
        let d = set_units(&lines, &d, "latte", "sara", 0);
        assert_eq!(
            units(&view(&lines, &d, 0, &name), "latte"),
            vec![("ahmed".to_string(), 2), ("sara".to_string(), 0)],
            "a person at 0 stays as an open counter"
        );
        let d = set_units(&lines, &d, "latte", "sara", 1);
        // A third unit is not there to give.
        let d = set_units(&lines, &d, "latte", "sara", 5);
        let v = view(&lines, &d, 0, &name);
        assert_eq!(
            units(&v, "latte"),
            vec![("ahmed".to_string(), 2), ("sara".to_string(), 1)]
        );
        assert_eq!(v.lines[0].unassigned, 0);
        // Minus on Ahmed frees a unit; the line is not whole until it is given.
        let d = set_units(&lines, &d, "latte", "ahmed", 1);
        let v = view(&lines, &d, 0, &name);
        assert_eq!(v.lines[0].unassigned, 1);
        assert!(!v.whole);
        // Below zero is zero.
        let d = set_units(&lines, &d, "latte", "ahmed", -3);
        assert_eq!(units(&view(&lines, &d, 0, &name), "latte")[0].1, 0);
        // Taking Ahmed off the line removes his counter.
        let d = remove_person(&lines, &d, "latte", "ahmed");
        assert_eq!(
            units(&view(&lines, &d, 0, &name), "latte"),
            vec![("sara".to_string(), 1)]
        );
    }

    #[test]
    fn the_tip_row_is_prefilled_by_the_items_and_must_add_up() {
        let lines = basket();
        let d = paint(&lines, &ServeDraft::default(), "latte", "ahmed");
        let d = paint(&lines, &d, "cake", "sara");
        // 10.00 over 135.00 / 33.50: 801 / 199.
        let v = view(&lines, &d, 1000, &name);
        assert_eq!(
            v.tips
                .iter()
                .map(|t| (t.user_id.as_str(), t.amount_minor))
                .collect::<Vec<_>>(),
            vec![("ahmed", 801), ("sara", 199)]
        );
        assert_eq!(v.tips_left_minor, 0);
        assert!(v.ready);

        // The teller changes Sara's: Ahmed keeps what he was shown, and the
        // row no longer adds up until it is corrected.
        let d = set_tip(&lines, &d, 1000, "sara", 500);
        let v = view(&lines, &d, 1000, &name);
        assert_eq!(v.tips_left_minor, -301);
        assert!(!v.ready, "the tender stays locked");
        assert_eq!(refused(resolve(&lines, &d, 1000, &ok)), SPLIT_TIPS);
        let d = set_tip(&lines, &d, 1000, "ahmed", 500);
        let v = view(&lines, &d, 1000, &name);
        assert_eq!(v.tips_left_minor, 0);
        assert!(v.ready);
        let Ok(Resolved::Split(s)) = resolve(&lines, &d, 1000, &ok) else {
            panic!("a split")
        };
        assert_eq!(
            s.tips,
            vec![
                serve::Tip {
                    person: "ahmed".into(),
                    amount: Minor::new(500)
                },
                serve::Tip {
                    person: "sara".into(),
                    amount: Minor::new(500)
                },
            ]
        );

        // Changing the items after that: the tip follows the items again.
        let d = paint(&lines, &d, "cake", "ahmed");
        assert!(d.tips.is_empty());
    }

    #[test]
    fn no_tip_row_without_a_tip_or_with_one_person() {
        let lines = basket();
        let both = paint(
            &lines,
            &paint(&lines, &ServeDraft::default(), "latte", "ahmed"),
            "cake",
            "sara",
        );
        assert!(view(&lines, &both, 0, &name).tips.is_empty());
        let one = rest_to(&lines, &ServeDraft::default(), "ahmed");
        let v = view(&lines, &one, 1000, &name);
        assert!(v.tips.is_empty() && v.ready && !v.split);
    }

    #[test]
    fn everything_to_one_person_is_a_sale_with_one_person() {
        let lines = basket();
        let d = rest_to(&lines, &ServeDraft::default(), "sara");
        assert_eq!(
            resolve(&lines, &d, 300, &ok).unwrap(),
            Resolved::One("sara".into())
        );
    }

    #[test]
    fn a_whole_split_resolves_with_the_prefilled_tip_and_the_lead() {
        let lines = basket();
        let d = set_units(&lines, &ServeDraft::default(), "latte", "sara", 2);
        let d = rest_to(&lines, &d, "ahmed");
        let Ok(Resolved::Split(s)) = resolve(&lines, &d, 1000, &ok) else {
            panic!("a split")
        };
        // Sara two lattes (90.00); Ahmed a latte and the cake (78.50).
        assert_eq!(s.lead, "sara");
        assert_eq!(s.named(), vec!["sara", "ahmed"]);
        assert_eq!(
            s.lines,
            vec![
                (
                    "latte".to_string(),
                    vec![
                        serve::Served {
                            person: "ahmed".into(),
                            units: 1
                        },
                        serve::Served {
                            person: "sara".into(),
                            units: 2
                        },
                    ]
                ),
                (
                    "cake".to_string(),
                    vec![serve::Served {
                        person: "ahmed".into(),
                        units: 1
                    }]
                ),
            ]
        );
        // The tip the sheet showed is the tip the sale states: 466 / 534.
        assert_eq!(
            s.tips.iter().map(|t| t.amount.get()).collect::<Vec<_>>(),
            vec![466, 534]
        );
        let shares = s.shares(&serve::Figures {
            subtotal: Minor::new(16850),
            tax: Minor::new(2359),
            total: Minor::new(19209),
            tip: Minor::new(1000),
            ..Default::default()
        });
        assert_eq!(shares.iter().map(|x| x.total.get()).sum::<i64>(), 19209);
        assert_eq!(
            shares.iter().map(|x| x.tip.get()).collect::<Vec<_>>(),
            vec![466, 534]
        );
    }

    #[test]
    fn a_split_over_a_cart_that_changed_is_refused_not_guessed() {
        let lines = basket();
        let d = rest_to(&lines, &ServeDraft::default(), "sara");
        let d = set_units(&lines, &d, "latte", "ahmed", 0);
        // A line was removed from the cart under the sheet.
        let fewer = vec![line("latte", 3, 13500)];
        assert_eq!(refused(resolve(&fewer, &d, 0, &ok)), SPLIT_LINE);
        // A line shrank: the split names more units than it has.
        let shrunk = vec![line("latte", 2, 9000), line("cake", 1, 3350)];
        assert_eq!(refused(resolve(&shrunk, &d, 0, &ok)), SPLIT_LINE);
        // A line grew: a unit is without a person.
        let grown = vec![line("latte", 4, 18000), line("cake", 1, 3350)];
        assert_eq!(refused(resolve(&grown, &d, 0, &ok)), SPLIT_NOT_WHOLE);
        // The view over the changed cart shows it honestly.
        let v = view(&grown, &d, 0, &name);
        assert_eq!(v.unassigned_units, 1);
        assert!(!v.ready);
    }

    #[test]
    fn a_person_who_cannot_ring_sales_here_is_refused() {
        let lines = basket();
        let d = paint(&lines, &ServeDraft::default(), "latte", "ahmed");
        let d = paint(&lines, &d, "cake", "waiter");
        let err = resolve(&lines, &d, 0, &|p| p != "waiter").unwrap_err();
        assert!(matches!(err, CoreError::Validation { ref field, .. } if field == "sold_by"));
    }
}
