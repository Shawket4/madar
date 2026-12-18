//! The business rules the dashboard shows, from madar-shared. Binding only:
//! each function hands its arguments to the crate that owns the rule and
//! returns its answer, so the Flutter dashboard computes none of them itself
//! (one copy, the one the POS core and the backend run).
//!
//! Dates cross as `YYYY-MM-DD`, instants as epoch milliseconds, and the
//! Decimal figures madar-dawam takes (working days, a rung's value) as f64,
//! read as the decimal they print as (`26.5` is 26.5). madar-catalog's
//! views cross as their own JSON (the shape the backend serves), and its
//! answers come back as JSON: `{"Ok": …}` or `{"Err": …}`.

use flutter_rust_bridge::frb;
use madar_time::ext::{DateExt, InstantExt};
use madar_time::{wire, Date};
use rust_decimal::prelude::ToPrimitive;
use rust_decimal::Decimal;
use serde::{de::DeserializeOwned, Serialize};

fn ymd(s: &str) -> Option<Date> {
    wire::parse_date_ymd(s)
}

/// An IANA zone name as a zone (madar-time's `parse_zone`): an offset such as
/// `+03:00` is not one, so it reads as unknown.
fn zone(name: &str) -> Option<madar_time::Tz> {
    madar_time::parse_zone(name)
}

/// `x` as the decimal it prints as; `None` for NaN or an infinity.
fn dec(x: f64) -> Option<Decimal> {
    if !x.is_finite() {
        return None;
    }
    x.to_string().parse().ok()
}

/// A snake_case enum from its word (`"dispatched"`), as its serde reads it.
fn from_word<T: DeserializeOwned>(word: &str) -> Option<T> {
    serde_json::from_value(serde_json::Value::String(word.to_string())).ok()
}

/// A snake_case enum's word, as its serde writes it.
fn word<T: Serialize>(value: &T) -> String {
    match serde_json::to_value(value) {
        Ok(serde_json::Value::String(s)) => s,
        _ => String::new(),
    }
}

fn json<T: Serialize>(value: &T) -> String {
    serde_json::to_string(value).unwrap_or_default()
}

fn parse_err(e: serde_json::Error) -> String {
    json(&serde_json::json!({ "Err": { "error": "bad_input", "detail": e.to_string() } }))
}

// ── Time (madar-time) ─────────────────────────────────────────────────

/// The branch-local date of an instant, `YYYY-MM-DD`; `None` for an unknown
/// zone or instant.
#[frb(sync)]
pub fn business_date(tz_name: String, at_ms: i64) -> Option<String> {
    let at = wire::from_unix_millis(at_ms)?;
    Some(madar_time::business_date_of(zone(&tz_name)?, at).ymd())
}

/// A branch-local calendar day as an instant range: start inclusive, end
/// exclusive (the next local midnight), DST days included.
pub struct DayBounds {
    pub start_ms: i64,
    pub end_ms: i64,
}

#[frb(sync)]
pub fn day_bounds(tz_name: String, date: String) -> Option<DayBounds> {
    let (start, end) = madar_time::day_bounds(zone(&tz_name)?, ymd(&date)?);
    Some(DayBounds {
        start_ms: start.unix_millis(),
        end_ms: end.unix_millis(),
    })
}

/// The first day of `date`'s week (weeks start on Saturday), `YYYY-MM-DD`.
#[frb(sync)]
pub fn week_start(date: String) -> Option<String> {
    Some(madar_time::week_start(ymd(&date)?).ymd())
}

/// An instant on a zone's wall clock: its date (`YYYY-MM-DD`), hour (0–23)
/// and minute.
pub struct LocalParts {
    pub date: String,
    pub hour: u32,
    pub minute: u32,
}

/// `None` for an unknown zone or instant.
#[frb(sync)]
pub fn local_parts(tz_name: String, at_ms: i64) -> Option<LocalParts> {
    let at = wire::from_unix_millis(at_ms)?;
    let p = madar_time::local_parts(zone(&tz_name)?, at);
    Some(LocalParts {
        date: p.date.ymd(),
        hour: p.hour,
        minute: p.minute,
    })
}

/// `date` at `hour`:`minute` on the zone's wall clock, in epoch ms (past its
/// range an hour or minute rolls over; a repeated time is the earliest, a
/// skipped one moves forward by the gap); `None` for an unknown zone or date.
#[frb(sync)]
pub fn local_instant(tz_name: String, date: String, hour: u32, minute: u32) -> Option<i64> {
    Some(madar_time::local_instant(zone(&tz_name)?, ymd(&date)?, hour, minute).unix_millis())
}

// ── Pay period (madar-dawam) ──────────────────────────────────────────

/// The pay period holding a day, both ends inclusive.
pub struct PayPeriod {
    pub from: String,
    pub to: String,
}

#[frb(sync)]
pub fn pay_period(day: String, start_day: i64) -> Option<PayPeriod> {
    let (from, to) = madar_dawam::pay::period_window(ymd(&day)?, start_day);
    Some(PayPeriod {
        from: from.ymd(),
        to: to.ymd(),
    })
}

// ── Salary and the late ladder (madar-dawam) ──────────────────────────

/// A salary as a month, a day and an hour, in piastres.
pub struct SalaryRates {
    pub monthly: i64,
    pub daily: i64,
    pub hourly: i64,
}

/// The three rates from the one typed (`monthly` | `daily` | `hourly`, in
/// piastres), over `working_days` a month of `day_minutes` each; `None` for
/// another word or working days that are not a number.
#[frb(sync)]
pub fn salary_rates(
    typed: String,
    value: i64,
    working_days: f64,
    day_minutes: i64,
) -> Option<SalaryRates> {
    use madar_dawam::salary::Typed;
    let typed = match typed.as_str() {
        "monthly" => Typed::Monthly(value),
        "daily" => Typed::Daily(value),
        "hourly" => Typed::Hourly(value),
        _ => return None,
    };
    let r = madar_dawam::salary::rates(typed, dec(working_days)?, day_minutes);
    Some(SalaryRates {
        monthly: r.monthly,
        daily: r.daily,
        hourly: r.hourly,
    })
}

/// A joiner's first pay: from the hire date to the end of the pay period
/// holding it (both `YYYY-MM-DD`), the days employed in it, the period's days
/// and the pay, in piastres.
pub struct FirstPay {
    pub from: String,
    pub to: String,
    pub days: i64,
    pub period_days: i64,
    pub piastres: i64,
}

#[frb(sync)]
pub fn first_pay(monthly: i64, hire_date: String, start_day: i64) -> Option<FirstPay> {
    let p = madar_dawam::salary::first_pay(monthly, ymd(&hire_date)?, start_day);
    Some(FirstPay {
        from: p.from.ymd(),
        to: p.to.ymd(),
        days: p.days,
        period_days: p.period_days,
        piastres: p.piastres,
    })
}

/// A salary from a day on (`YYYY-MM-DD`), in piastres.
pub struct SalaryFrom {
    pub from: String,
    pub salary: i64,
}

/// Base pay for a window (both ends `YYYY-MM-DD`, inclusive), pro rata by
/// calendar days at each day's salary (the newest `history` row at or before
/// the day, else `fallback_salary`), paid from `paid_from` to `paid_to`;
/// `None` for a date that does not exist.
#[frb(sync)]
pub fn prorated_base(
    history: Vec<SalaryFrom>,
    fallback_salary: i64,
    window_start: String,
    window_end: String,
    paid_from: String,
    paid_to: String,
) -> Option<i64> {
    let history = history
        .iter()
        .map(|h| Some((ymd(&h.from)?, h.salary)))
        .collect::<Option<Vec<_>>>()?;
    Some(madar_dawam::salary::prorated_base(
        &history,
        fallback_salary,
        ymd(&window_start)?,
        ymd(&window_end)?,
        ymd(&paid_from)?,
        ymd(&paid_to)?,
    ))
}

/// `percent` % of a salary, in piastres (a bonus line, the advance cap);
/// `None` for a percent that is not a number.
#[frb(sync)]
pub fn percent_of_salary(salary: i64, percent: f64) -> Option<i64> {
    Some(madar_dawam::pay::percent_of_salary(salary, dec(percent)?))
}

/// One rung of the late ladder: both ends inclusive, `to_minutes` `None` the
/// open top rung.
pub struct LadderRung {
    pub from_minutes: i32,
    pub to_minutes: Option<i32>,
}

/// The index of the FIRST rung `late_minutes` falls on; `None` on time or
/// past a ladder that stops.
#[frb(sync)]
pub fn select_late_tier(rungs: Vec<LadderRung>, late_minutes: i64) -> Option<u32> {
    use madar_dawam::ladder::{select_late_tier, LateDeductionKind, LateTier};
    // The kind and value do not enter the choice.
    let tiers: Vec<LateTier> = rungs
        .iter()
        .map(|r| LateTier {
            from_minutes: r.from_minutes,
            to_minutes: r.to_minutes,
            kind: LateDeductionKind::Piastres,
            value: Decimal::ZERO,
        })
        .collect();
    let hit = select_late_tier(&tiers, late_minutes)?;
    let i = tiers.iter().position(|t| std::ptr::eq(t, hit))?;
    u32::try_from(i).ok()
}

/// What a rung of `kind` (`minutes` | `piastres` | `day_fraction`) and
/// `value` docks at a monthly `salary` over `working_days` of `day_minutes`,
/// in piastres; `None` for another kind or a figure that is not a number.
#[frb(sync)]
pub fn late_deduction_piastres(
    kind: String,
    value: f64,
    salary: i64,
    working_days: f64,
    day_minutes: i64,
) -> Option<i64> {
    use madar_dawam::ladder::{late_deduction_piastres, LateTier};
    use madar_dawam::salary::PayRates;
    let tier = LateTier {
        from_minutes: 0,
        to_minutes: None,
        kind: from_word(&kind)?,
        value: dec(value)?,
    };
    let rates = PayRates::from_base(salary, dec(working_days)?, day_minutes);
    Some(late_deduction_piastres(&tier, &rates))
}

/// What `days_absent` absent days at `deduction_days` docked each cost at a
/// monthly `salary` over `working_days`, in piastres; `None` for a figure
/// that is not a number.
#[frb(sync)]
pub fn absence_deduction_piastres(
    salary: i64,
    working_days: f64,
    days_absent: f64,
    deduction_days: f64,
) -> Option<i64> {
    use madar_dawam::salary::PayRates;
    // A day's pay does not read the day's minutes.
    let rates = PayRates::from_base(salary, dec(working_days)?, 0);
    Some(madar_dawam::ladder::absence_deduction_piastres(
        &rates,
        dec(days_absent)?,
        dec(deduction_days)?,
    ))
}

// ── Units (madar-units) ───────────────────────────────────────────────

/// A unit's base unit and how many of the base one of it is.
pub struct UnitSpec {
    pub base: String,
    pub factor: f64,
}

#[frb(sync)]
pub fn unit_spec(unit: String) -> Option<UnitSpec> {
    madar_units::unit_spec(&unit).map(|(base, factor)| UnitSpec {
        base: base.to_string(),
        factor,
    })
}

/// Every unit measured against `base`.
#[frb(sync)]
pub fn units_of(base: String) -> Vec<String> {
    madar_units::units_of(&base)
}

/// `qty` of `from_unit` in `to_unit`; `None` across families or for an
/// unknown unit.
#[frb(sync)]
pub fn unit_convert(qty: f64, from_unit: String, to_unit: String) -> Option<f64> {
    madar_units::convert(qty, &from_unit, &to_unit).ok()
}

/// What a recipe line stores for `qty` typed in `unit`: in the ingredient's
/// `base_unit` (through its density), grossed up by its yield, 3 dp; `None`
/// when the units don't convert.
#[frb(sync)]
pub fn recipe_base_qty(
    qty: f64,
    unit: String,
    base_unit: String,
    density: Option<f64>,
    yield_pct: Option<f64>,
) -> Option<f64> {
    madar_units::recipe_base_qty(qty, &unit, &base_unit, density, yield_pct).ok()
}

/// The usable amount of a stored recipe quantity (the amount typed, in the
/// base unit), 3 dp.
#[frb(sync)]
pub fn usable_qty(stored: f64, yield_pct: Option<f64>) -> f64 {
    madar_units::usable_qty(stored, yield_pct)
}

/// A recipe quantity copied to another size × `factor`, 3 dp (half away from
/// zero).
#[frb(sync)]
pub fn scale_qty(qty: f64, factor: f64) -> f64 {
    madar_units::scale_qty(qty, factor)
}

// ── Phone (madar-ids) ─────────────────────────────────────────────────

/// The canonical form of a phone number, or `None` when it isn't one.
#[frb(sync)]
pub fn phone_canonical(raw: String) -> Option<String> {
    madar_ids::phone::canonical(&raw)
}

// ── Money (madar-money) ───────────────────────────────────────────────

/// Net sales over orders, rounded half up; 0 with no orders.
#[frb(sync)]
pub fn average_ticket(net_sales: i64, order_count: i64) -> i64 {
    madar_money::metrics::average_ticket(net_sales, order_count)
}

// ── Sale lines (madar-money `line`) ───────────────────────────────────

/// A selected add-on: its charged delta per unit and how many.
pub struct LineAddon {
    pub price_modifier: i64,
    pub quantity: i64,
}

/// The extras on ONE unit of a line: every add-on's delta × its quantity,
/// plus every optional's price.
#[frb(sync)]
pub fn extras_per_unit(addons: Vec<LineAddon>, optionals: Vec<i64>) -> i64 {
    let addons: Vec<madar_money::line::Addon> = addons
        .into_iter()
        .map(|a| madar_money::line::Addon {
            price_modifier: madar_money::Minor::new(a.price_modifier),
            quantity: a.quantity,
        })
        .collect();
    let optionals: Vec<madar_money::Minor> =
        optionals.into_iter().map(madar_money::Minor::new).collect();
    madar_money::line::extras_per_unit(&addons, &optionals).get()
}

/// A line as charged, before any reward: one unit's charged price ×
/// quantity.
#[frb(sync)]
pub fn charged_subtotal(charged_per_unit: i64, quantity: i64) -> i64 {
    madar_money::line::charged_subtotal(madar_money::Minor::new(charged_per_unit), quantity).get()
}

// ── Recipe cost (madar-money `cost`) ──────────────────────────────────

/// A line's cost in whole piastres: `qty × cost_per_unit`, exact, half away
/// from zero.
#[frb(sync)]
pub fn line_cost(qty: f64, cost_per_unit: f64) -> i64 {
    madar_money::cost::line_cost(qty, cost_per_unit)
}

/// One recipe line: its quantity and its cost per unit (`None`: unknown; 0
/// is known, free).
pub struct CostLine {
    pub qty: f64,
    pub cost_per_unit: Option<f64>,
}

/// A recipe's cost: the known lines summed exactly and rounded once;
/// `complete` is false when a line's cost is unknown.
pub struct RecipeCost {
    pub piastres: i64,
    pub complete: bool,
}

#[frb(sync)]
pub fn recipe_cost(lines: Vec<CostLine>) -> RecipeCost {
    let lines: Vec<madar_money::cost::CostLine> = lines
        .into_iter()
        .map(|l| madar_money::cost::CostLine {
            qty: l.qty,
            cost_per_unit: l.cost_per_unit,
        })
        .collect();
    let c = madar_money::cost::recipe_cost(&lines);
    RecipeCost {
        piastres: c.piastres,
        complete: c.complete,
    }
}

/// `(price − cost) / price`; `None` unless the price is above 0.
#[frb(sync)]
pub fn margin(price: i64, cost: i64) -> Option<f64> {
    madar_money::cost::margin(price, cost)
}

/// The food-cost band (`good` | `fair` | `poor`); `None` unless the price is
/// above 0.
#[frb(sync)]
pub fn food_cost_band(cost: i64, price: i64) -> Option<String> {
    madar_money::cost::food_cost_band(cost, price).map(|b| word(&b))
}

// ── Stock transfers (madar-inventory) ─────────────────────────────────

/// Who takes an action on a transfer, the capability it needs and the status
/// it leads to.
pub struct TransferStep {
    /// `source` | `destination`
    pub side: String,
    /// The capability key, e.g. `inventory.transfers.create`.
    pub cap: String,
    pub next: String,
}

/// `None` when the action is not open in this status.
#[frb(sync)]
pub fn transfer_step(status: String, action: String) -> Option<TransferStep> {
    let step = madar_inventory::transfer::step(from_word(&status)?, from_word(&action)?)?;
    Some(TransferStep {
        side: word(&step.side),
        cap: step.cap.key().to_string(),
        next: word(&step.next),
    })
}

/// One received line, judged: an arrival (`exact` | `short` | `over`) with
/// `difference` = received − sent, or a refusal (`negative` |
/// `over_needs_note`).
pub struct ReceiveCheck {
    pub arrival: Option<String>,
    pub difference: f64,
    pub refused: Option<String>,
}

#[frb(sync)]
pub fn check_receive_line(sent: f64, got: f64, note: Option<String>) -> ReceiveCheck {
    match madar_inventory::transfer::check_receive_line(sent, got, note.as_deref()) {
        Ok(c) => ReceiveCheck {
            arrival: Some(word(&c.arrival)),
            difference: c.difference,
            refused: None,
        },
        Err(r) => ReceiveCheck {
            arrival: None,
            difference: 0.0,
            refused: Some(word(&r)),
        },
    }
}

/// How much a warehouse should send a branch.
pub struct Replenish {
    pub need: f64,
    pub available: f64,
    pub suggested: f64,
}

#[frb(sync)]
#[allow(clippy::too_many_arguments)] // one argument per input of the rule
pub fn replenish_suggest(
    on_hand: f64,
    par_min: f64,
    par_max: Option<f64>,
    in_transit: f64,
    open_inbound: f64,
    warehouse_on_hand: f64,
    warehouse_drafted_out: f64,
) -> Replenish {
    let s = madar_inventory::replenish::suggest(&madar_inventory::replenish::Input {
        on_hand,
        par_min,
        par_max,
        in_transit,
        open_inbound,
        warehouse_on_hand,
        warehouse_drafted_out,
    });
    Replenish {
        need: s.need,
        available: s.available,
        suggested: s.suggested,
    }
}

/// A transfer quantity in whole thousandths, as the server compares them
/// (`madar_inventory::milli`; a purchase's column grain is
/// [`quantity_milli`]).
#[frb(sync)]
pub fn milli(q: f64) -> i64 {
    madar_inventory::milli(q)
}

// ── Purchases and counts (madar-inventory) ────────────────────────────

/// The order dialog's estimate of a line, in whole piastres: cost per stock
/// unit × `qty` typed in `purchase_unit`, exact, rounded once; `None` with no
/// cost, a quantity not above 0, or units that don't convert.
#[frb(sync)]
pub fn estimate_line_total(
    cost_per_stock_unit: Option<f64>,
    qty: f64,
    purchase_unit: String,
    stock_unit: String,
) -> Option<i64> {
    madar_inventory::purchase::estimate_line_total(
        cost_per_stock_unit,
        qty,
        &purchase_unit,
        &stock_unit,
    )
}

/// The unit cost a line total implies (piastres per unit, 8 dp); `None` for a
/// negative total or a quantity that is 0 at 3 dp.
#[frb(sync)]
pub fn unit_cost_from_total(line: i64, qty: f64) -> Option<f64> {
    madar_inventory::purchase::unit_cost_from_total(line, qty)
}

/// A purchase line's costs as the server stores them: the line total, the
/// unit cost (whole piastres) and the exact unit cost (8 dp); or `refused`,
/// the server's words for a 400.
pub struct LineCosts {
    pub line_cost: i64,
    pub unit_cost: i64,
    pub unit_cost_exact: f64,
    pub refused: Option<String>,
}

#[frb(sync)]
pub fn line_costs(
    quantity_ordered: f64,
    line_cost: Option<i64>,
    unit_cost: Option<i64>,
) -> LineCosts {
    match madar_inventory::purchase::line_costs(quantity_ordered, line_cost, unit_cost) {
        Ok((line, exact)) => LineCosts {
            line_cost: line,
            unit_cost: madar_money::cost::round_piastres(exact),
            unit_cost_exact: exact.to_f64().unwrap_or(0.0),
            refused: None,
        },
        Err(e) => LineCosts {
            line_cost: 0,
            unit_cost: 0,
            unit_cost_exact: 0.0,
            refused: Some(e.to_string()),
        },
    }
}

/// What one delivery costs, in whole piastres (half away from zero): the
/// invoice total if given, else a unit cost × the quantity, else the ordered
/// total pro rata; `None` when the server would refuse the costs.
#[frb(sync)]
pub fn delivery_cost(
    quantity_received: f64,
    line_cost: Option<i64>,
    unit_cost: Option<i64>,
    ordered_line_cost: i64,
    quantity_ordered: f64,
) -> Option<i64> {
    use madar_inventory::purchase::{delivery_cost, quantity_dec};
    let cost = delivery_cost(
        quantity_received,
        line_cost,
        unit_cost,
        ordered_line_cost,
        quantity_dec(quantity_ordered),
    )
    .ok()?;
    Some(madar_money::cost::round_piastres(cost))
}

/// A purchase quantity in whole thousandths, as the column stores it (half
/// away from zero).
#[frb(sync)]
pub fn quantity_milli(q: f64) -> i64 {
    madar_inventory::purchase::milli(q)
}

/// Whether a counted row needs a variance reason: it differs from the book by
/// at least `pct` percent, or stock appears from zero (exact, in thousandths).
#[frb(sync)]
pub fn is_variance_flagged(book: f64, counted: f64, pct: f64) -> bool {
    madar_inventory::count::is_variance_flagged(book, counted, pct)
}

// ── Till close (madar-till) ───────────────────────────────────────────

/// One payment method's figures on the till being closed.
pub struct ReconcileTotal {
    pub method: String,
    pub payment_method_id: Option<String>,
    pub is_cash: bool,
    pub system_total: i64,
    pub order_count: i64,
}

/// What the person said about one method: `checked` or `disagreed`.
pub struct ReconcileInput {
    pub method: String,
    pub status: String,
    pub declared_amount: Option<i32>,
    pub note: Option<String>,
}

/// Why the server would refuse the close: its code
/// (`RECONCILIATION_AMOUNT_REQUIRED` | `RECONCILIATION_NOTE_REQUIRED`; `None`
/// for an unknown status) and the method it names.
pub struct ReconcileRefusal {
    pub code: Option<String>,
    pub method: String,
}

/// `None` when the live close would be accepted.
#[frb(sync)]
pub fn reconcile_refusal(
    totals: Vec<ReconcileTotal>,
    closing_cash_declared: i32,
    closing_cash_system: i32,
    cash_note: Option<String>,
    inputs: Vec<ReconcileInput>,
) -> Option<ReconcileRefusal> {
    use madar_till::reconcile::{plan_lines, Input, MethodTotal, PlanError};
    let totals: Vec<MethodTotal<String>> = totals
        .into_iter()
        .map(|t| MethodTotal {
            method: t.method,
            payment_method_id: t.payment_method_id,
            is_cash: t.is_cash,
            system_total: t.system_total,
            order_count: t.order_count,
        })
        .collect();
    let inputs: Vec<Input<'_>> = inputs
        .iter()
        .map(|i| Input {
            method: &i.method,
            status: &i.status,
            declared_amount: i.declared_amount,
            note: i.note.as_deref(),
        })
        .collect();
    let err = plan_lines(
        &totals,
        closing_cash_declared,
        closing_cash_system,
        cash_note.as_deref(),
        &inputs,
        false,
    )
    .err()?;
    let method = match &err {
        PlanError::AmountRequired { method }
        | PlanError::NoteRequired { method }
        | PlanError::InvalidStatus { method, .. } => method.clone(),
    };
    Some(ReconcileRefusal {
        code: err.code().map(str::to_string),
        method,
    })
}

// ── Loyalty card (madar-loyalty) ──────────────────────────────────────

/// What a member's card shows for a balance against the next reward's cost.
pub struct LoyaltyCard {
    /// Rewards the balance has already earned.
    pub rewards_ready: i32,
    /// Progress towards the next reward, the earned ones set aside.
    pub progress_to_next: i32,
    /// What the next reward still needs: the full cost on an exact multiple.
    pub points_to_next_reward: i32,
    pub can_redeem: bool,
}

#[frb(sync)]
pub fn loyalty_card(balance: i32, next_reward_cost: i32) -> LoyaltyCard {
    let c = madar_loyalty::card::card(balance, next_reward_cost);
    LoyaltyCard {
        rewards_ready: c.rewards_ready,
        progress_to_next: c.progress_to_next,
        points_to_next_reward: c.points_to_next_reward,
        can_redeem: c.can_redeem,
    }
}

// ── Catalogue prices (madar-catalog) ──────────────────────────────────

/// One unit of an item at a size (`None`: the sizeless line); `None` when the
/// item has no active priced size.
#[frb(sync)]
pub fn unit_price(item_json: String, size_label: Option<String>) -> Option<i64> {
    let item: madar_catalog::ItemView = serde_json::from_str(&item_json).ok()?;
    madar_catalog::unit_price(&item, size_label.as_deref()).ok()
}

/// A line's options and optional fields, priced: `{"Ok": PricedOptions}` or
/// `{"Err": PriceError}`.
#[frb(sync)]
pub fn price_options(view_json: String, selection_json: String) -> String {
    let view: madar_catalog::CatalogView = match serde_json::from_str(&view_json) {
        Ok(v) => v,
        Err(e) => return parse_err(e),
    };
    let selection: madar_catalog::Selection = match serde_json::from_str(&selection_json) {
        Ok(s) => s,
        Err(e) => return parse_err(e),
    };
    json(&madar_catalog::price_options(&view, &selection))
}

// ── The menu's order (madar-catalog `order`) ──────────────────────────

/// The positions of `items` in the order a reader in `locale` sees the menu
/// (madar-catalog's `order::item_order`; owner, 2026-12-04): by category in
/// the manager's order, then A to Z by the name they read, then the id; an
/// item with no category, or whose category is not in `categories` or is
/// switched off there, after the rest. Both lists cross as the API's own rows
/// (`/menu-items`, `/categories`; other fields are ignored, deleted
/// categories left out): `order[0]` is the index of the first item shown.
/// Empty for a list that does not parse, so the caller keeps the order it has.
#[frb(sync)]
pub fn item_order(items_json: String, categories_json: String, locale: String) -> Vec<u32> {
    let Ok(items) = serde_json::from_str::<Vec<madar_catalog::order::Item>>(&items_json) else {
        return Vec::new();
    };
    let Ok(categories) =
        serde_json::from_str::<Vec<madar_catalog::order::Category>>(&categories_json)
    else {
        return Vec::new();
    };
    madar_catalog::order::item_order(&items, &categories, &locale)
        .into_iter()
        .map(|i| i as u32)
        .collect()
}

/// The ids of the combo's slots that take the item (madar-catalog's
/// `combo::choice_for`: its own item choice, else its category's), in order;
/// none for a combo that does not parse.
#[frb(sync)]
pub fn combo_slots_for(
    combo_json: String,
    menu_item_id: String,
    category_id: Option<String>,
) -> Vec<String> {
    let Ok(combo) = serde_json::from_str::<madar_catalog::combo::ComboView>(&combo_json) else {
        return Vec::new();
    };
    combo
        .slots
        .into_iter()
        .filter(|s| {
            madar_catalog::combo::choice_for(s, &menu_item_id, category_id.as_deref()).is_some()
        })
        .map(|s| s.id)
        .collect()
}

/// A combo's quote for `n` of it: `{"Ok": ComboQuote}` or `{"Err":
/// ComboRefusal}`.
#[frb(sync)]
pub fn combo_quote(combo_json: String, picks_json: String, n: i64) -> String {
    let combo: madar_catalog::combo::ComboView = match serde_json::from_str(&combo_json) {
        Ok(c) => c,
        Err(e) => return parse_err(e),
    };
    let picks: Vec<madar_catalog::combo::PickIn> = match serde_json::from_str(&picks_json) {
        Ok(p) => p,
        Err(e) => return parse_err(e),
    };
    json(&madar_catalog::combo::quote(&combo, &picks, n))
}

// ── Combined categories (madar-catalog `combined`) ────────────────────
// A POS-only selling shortcut: one entry of the till's category row that
// opens the items of several categories. The dashboard lists them and
// previews what a till shows with the same rule the till runs.

/// The combined categories a manager lists, in order, as JSON
/// `[{"index": n, "hidden": bool}]` (`index` is the position in
/// `combined_json`, the `/combined-categories` array). No `branch`: the
/// organization's own. A branch: the organization's (each flagged when that
/// branch hides it), then the branch's own. `[]` for input that does not parse.
#[frb(sync)]
pub fn combined_listed(combined_json: String, branch: Option<String>, locale: String) -> String {
    let Ok(all) = serde_json::from_str::<Vec<madar_catalog::combined::Combined>>(&combined_json)
    else {
        return "[]".into();
    };
    serde_json::to_string(&madar_catalog::combined::listed(
        &all,
        branch.as_deref(),
        &locale,
    ))
    .unwrap_or_else(|_| "[]".into())
}

/// What the tills of `branch` (none: a branch with no setup of its own) show
/// for these combined categories, in order, as JSON `[CombinedShown]`: each
/// with its name for a reader in `locale`, its member categories as headed
/// sections and its picture; one with nothing to sell is left out. The
/// categories and the items are the API's arrays as they are. `[]` for input
/// that does not parse.
#[frb(sync)]
pub fn combined_shown(
    combined_json: String,
    branch: Option<String>,
    categories_json: String,
    items_json: String,
    locale: String,
) -> String {
    use madar_catalog::combined::{Combined, MenuCategory, MenuItem};
    let (Ok(all), Ok(categories), Ok(items)) = (
        serde_json::from_str::<Vec<Combined>>(&combined_json),
        serde_json::from_str::<Vec<MenuCategory>>(&categories_json),
        serde_json::from_str::<Vec<MenuItem>>(&items_json),
    ) else {
        return "[]".into();
    };
    serde_json::to_string(&madar_catalog::combined::shown(
        &all,
        branch.as_deref(),
        &categories,
        &items,
        &locale,
    ))
    .unwrap_or_else(|_| "[]".into())
}

// ── The menu import (madar-menu) ──────────────────────────────────────

/// A Foodics console export read into a bulk menu: each file's text, in any
/// order. `{"Ok": FoodicsParsed}` or `{"Err": FoodicsError}`. Not sync: a
/// big export is read off the UI isolate.
pub fn foodics_parse(files: Vec<String>) -> String {
    let refs: Vec<&str> = files.iter().map(String::as_str).collect();
    json(&madar_menu::foodics::parse(&refs))
}

/// The server's checks on a bulk menu (its JSON), for the preview:
/// `{"Ok": BulkSummary}` or `{"Err": BulkRefusal}`.
#[frb(sync)]
pub fn bulk_validate(menu_json: String) -> String {
    let menu: madar_menu::BulkMenu = match serde_json::from_str(&menu_json) {
        Ok(m) => m,
        Err(e) => return parse_err(e),
    };
    json(&madar_menu::validate(&menu))
}

/// The sentence an owner types to replace the whole menu, in `lang`.
#[frb(sync)]
pub fn replace_sentence(org_name: String, lang: String) -> String {
    madar_menu::replace_sentence(&org_name, &lang)
}

/// Whether `typed` is that sentence, in either language.
#[frb(sync)]
pub fn confirms_replace(org_name: String, typed: String) -> bool {
    madar_menu::confirms_replace(&org_name, &typed)
}

// ── Paged lists (madar-paging) ────────────────────────────────────────

/// The rows-per-page choices, the same on every list.
#[frb(sync)]
pub fn paging_sizes() -> Vec<u32> {
    madar_paging::SIZES.to_vec()
}

/// Rows per page where nobody chose: 25.
#[frb(sync)]
pub fn paging_default_size() -> u32 {
    madar_paging::DEFAULT_SIZE
}

/// A stored or requested size as an allowed one (anything else is the
/// default).
#[frb(sync)]
pub fn paging_normalize_size(requested: i64) -> u32 {
    madar_paging::normalize_size(requested)
}

/// The page (1-based) that keeps the first visible row on screen when the
/// size changes.
#[frb(sync)]
pub fn paging_resize(page: i64, old_size: i64, new_size: i64) -> u32 {
    madar_paging::page_after_resize(page, old_size, new_size)
}

/// What was typed into "Go to page", clamped into `1..=last_page`; `None`
/// when it is not a whole number (rejected: the list stays where it is).
#[frb(sync)]
pub fn paging_go_to(typed: String, last_page: u32) -> Option<u32> {
    madar_paging::go_to(&typed, last_page)
}

/// Everything a pager draws (madar-paging `View`). Pages are 1-based;
/// `window` holds page numbers, and `0` for a gap.
pub struct PagingView {
    pub page: u32,
    pub size: u32,
    /// `None` when the total is unknown.
    pub page_count: Option<u32>,
    /// The last page "Go to page" may reach.
    pub last_page: u32,
    /// The first and last row shown, counted from 1; both 0 on an empty page.
    pub from: u64,
    pub to: u64,
    /// `None` when unknown.
    pub total: Option<u64>,
    pub has_prev: bool,
    pub has_next: bool,
    pub window: Vec<u32>,
}

/// The pager for a list. `total` is the row count of the whole filtered
/// list, or `None` when the list cannot know it (then `shown`, the rows on
/// this page, and `has_more`, rows exist past it, stand in); with `has_more`
/// a `total` is only the rows loaded so far. `slots` is how many cells the
/// numbered window may use.
#[frb(sync)]
pub fn paging_view(
    page: i64,
    size: i64,
    total: Option<i64>,
    shown: u32,
    has_more: bool,
    slots: u32,
) -> PagingView {
    let v = madar_paging::view(&madar_paging::Query {
        page,
        size,
        total: total.map(|t| u64::try_from(t).unwrap_or(0)),
        shown,
        has_more,
        slots,
    });
    PagingView {
        page: v.page,
        size: v.size,
        page_count: v.page_count,
        last_page: v.last_page,
        from: v.from,
        to: v.to,
        total: v.total,
        has_prev: v.has_prev,
        has_next: v.has_next,
        window: v.window.into_iter().map(u32::from).collect(),
    }
}

/// The row count from which an export is large (the dashboards ask before
/// starting it).
#[frb(sync)]
pub fn large_export_rows() -> u32 {
    u32::try_from(madar_paging::LARGE_EXPORT_ROWS).unwrap_or(u32::MAX)
}

/// Whether an export of `rows` rows is large: confirmed first, never
/// refused.
#[frb(sync)]
pub fn is_large_export(rows: i64) -> bool {
    madar_paging::is_large_export(u64::try_from(rows).unwrap_or(0))
}
