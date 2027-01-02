//! A queued op as the Sync list shows it: what it was about, so nobody throws
//! money away blind, and why it was refused, in the till's language now.

use serde_json::Value;

use crate::{
    display::{group_amount, has_rtl, ltr_isolate, typed, FSI, LRI, PDI},
    i18n::{is_arabic, tr},
    ledger::s,
};

/// Items named on a row before the rest are left out.
const NAMED: usize = 3;

/// What `payload` was about: its sale's number (or its bill's, unpaid yet), its items, how it was paid, its
/// note.
pub(crate) fn about(
    locale: &str,
    payload: &Value,
    number: Option<&str>,
    name_of: impl Fn(&str) -> Option<String>,
    way_of: impl Fn(&str) -> String,
) -> Option<String> {
    let request = &payload["request"];
    let rtl = is_arabic(locale);
    let mut said: Vec<String> = Vec::new();
    if let Some(n) = number.filter(|n| !n.is_empty()) {
        said.push(ltr_isolate(n));
    }
    let lines = ["items", "lines"]
        .iter()
        .find_map(|k| request[*k].as_array().filter(|l| !l.is_empty()));
    let names: Vec<String> = lines
        .into_iter()
        .flatten()
        .filter_map(|l| {
            let name = match s(l, "item_name").or_else(|| s(l, "name")) {
                Some(n) => n.to_string(),
                None => name_of(s(l, "menu_item_id")?)?,
            };
            let name = typed(&name, rtl);
            Some(match l["quantity"].as_i64().unwrap_or(1) {
                1 => name,
                n => format!("{}× {name}", ltr_isolate(&n.to_string())),
            })
        })
        .collect();
    let comma = if rtl { "، " } else { ", " };
    if !names.is_empty() {
        let more = if names.len() > NAMED { "…" } else { "" };
        said.push(format!("{}{more}", names[..names.len().min(NAMED)].join(comma)));
    }
    if let Some(name) = s(request, "payout_item_name") {
        said.push(typed(name, rtl));
    }
    let parts = ["legs", "payment_splits"]
        .iter()
        .find_map(|k| request[*k].as_array().filter(|l| !l.is_empty()));
    let ways: Vec<String> = match parts.map(Vec::as_slice) {
        Some([only]) => s(only, "method")
            .map(|m| typed(&way_of(m), rtl))
            .into_iter()
            .collect(),
        // Each part with its own money.
        Some(parts) => parts
            .iter()
            .filter_map(|l| {
                let of = ltr_isolate(&group_amount(l["amount"].as_i64()?));
                Some(format!("{} {of}", typed(&way_of(s(l, "method")?), rtl)))
            })
            .collect(),
        None => s(request, "payment_method")
            .or_else(|| s(request, "method"))
            .map(|m| typed(&way_of(m), rtl))
            .into_iter()
            .collect(),
    };
    if !ways.is_empty() {
        said.push(ways.join(comma));
    }
    if let Some(note) = s(request, "note").map(str::trim).filter(|n| !n.is_empty()) {
        said.push(typed(note, rtl));
    }
    (!said.is_empty()).then(|| said.join(" · "))
}

/// `said` as this till reads now: it was worded when the server refused it, in
/// the language of that moment. What none of the core's words made is the
/// server's English, which an Arabic till shows under its own plain line.
///
/// On a payment a manager said was taken ([`crate::hub_kept`]) a second sentence
/// follows, worded again by itself and kept in the line the person reads.
pub(crate) fn refusal_now(locale: &str, said: &str) -> String {
    const ONLY_HERE: &str = "sync.word_only_here";
    for written in ["en", "ar"] {
        let Some(why) = said.strip_suffix(tr(written, ONLY_HERE).as_str()) else {
            continue;
        };
        let (why, only) = (reworded(locale, why.trim_end()), tr(locale, ONLY_HERE));
        return match why.split_once('\n') {
            Some((line, below)) => format!("{line} {only}\n{below}"),
            None => format!("{why} {only}"),
        };
    }
    reworded(locale, said)
}

fn reworded(locale: &str, said: &str) -> String {
    let (line, below) = match said.split_once('\n') {
        Some((line, below)) => (line, Some(below)),
        None => (said, None),
    };
    let arabic = is_arabic(locale);
    // Arabic letters on an Arabic till: its own words, or a name in an English
    // refusal. Only the second is worded again.
    let own = has_rtl(line) == arabic;
    if line.is_empty() || (own && !arabic) {
        return said.to_string();
    }
    if let (false, Some(below)) = (arabic, below) {
        return below.replace([LRI, FSI, PDI], "");
    }
    let other = if arabic { "en" } else { "ar" };
    let worded = WORDS.iter().find_map(|key| {
        let held = held(&tr(other, key), line)?;
        let mut words = tr(locale, key);
        for (hole, value) in held {
            let value = if arabic { ltr_isolate(&value) } else { value };
            words = words.replace(&hole, &value);
        }
        Some(words)
    });
    match worded {
        Some(words) => words,
        None if own => said.to_string(),
        None if arabic => format!("{}\n{}", tr(locale, "sync.refused"), ltr_isolate(line)),
        None => said.to_string(),
    }
}

/// What fills each `{hole}` of `words` in `said`; `None` when `said` is not
/// these words.
fn held(words: &str, said: &str) -> Option<Vec<(String, String)>> {
    let mut out = Vec::new();
    let (mut words, mut said) = (words, said);
    while let Some(at) = words.find('{') {
        let end = at + words[at..].find('}')? + 1;
        said = said.strip_prefix(&words[..at])?;
        let hole = &words[at..end];
        words = &words[end..];
        let next = &words[..words.find('{').unwrap_or(words.len())];
        let len = if next.is_empty() {
            said.len()
        } else {
            said.find(next)?
        };
        out.push((hole.to_string(), said[..len].replace([LRI, FSI, PDI], "")));
        said = &said[len..];
    }
    (words == said).then_some(out)
}

/// Every sentence a refused op can have been given ([`crate::outbox_words`]).
const WORDS: &[&str] = &[
    "err.act_other_business",
    "err.act_person_not_here",
    "err.activation_code_for_kitchen",
    "err.activation_code_for_till",
    "err.activation_code_invalid",
    "err.advance_not_a_payout",
    "err.advance_note_too_long",
    "err.advance_person_not_found",
    "err.amount_range",
    "err.amount_too_large",
    "err.amount_zero",
    "err.blocked_upstream",
    "err.cart_empty",
    "err.cash_already_corrected",
    "err.cash_amount_invalid",
    "err.cash_correction_amount",
    "err.cash_correction_invalid",
    "err.cash_movement_not_found",
    "err.cash_not_your_till",
    "err.cash_note",
    "err.cash_note_required",
    "err.code.approval_act_required",
    "err.code.approval_not_verified",
    "err.code.approver_cannot",
    "err.code.approver_over_limit",
    "err.code.approver_own_act",
    "err.code.credential_not_on_device",
    "err.code.device_credential_required",
    "err.code.device_has_credential",
    "err.code.device_other_branch",
    "err.code.loyalty_no_member",
    "err.code.loyalty_sale_refunded",
    "err.code.replay_author_unverified",
    "err.code.replay_wrong_branch",
    "err.code.waste_value_unknown",
    "err.combo_whole_only",
    "err.count_too_large",
    "err.delivery_item_off",
    "err.delivery_past_preparing",
    "err.delivery_total_changed",
    "err.delivery_zone_not_found",
    "err.device_clock_ahead",
    "err.discount_gone",
    "err.enter_pin",
    "err.floor_changed",
    "err.force_close_reason",
    "err.generic",
    "err.giveback_amount_changed",
    "err.giveback_amount_invalid",
    "err.giveback_legs_invalid",
    "err.giveback_legs_invalid.none",
    "err.giveback_legs_invalid.sum",
    "err.giveback_legs_invalid.twice",
    "err.giveback_legs_invalid.zero",
    "err.giveback_method_unknown",
    "err.giveback_not_your_till",
    "err.hand_in_changed",
    "err.held_elsewhere",
    "err.held_open",
    "err.item_gone",
    "err.last_status",
    "err.line_gone",
    "err.money_unsure",
    "err.move_booked",
    "err.move_both_empty",
    "err.move_dirty",
    "err.move_same",
    "err.name_not_yet",
    "err.needs_connection",
    "err.network",
    "err.no_discount",
    "err.no_offline_bundle",
    "err.no_order_points",
    "err.no_shift",
    "err.no_such_name",
    "err.not_allowed",
    "err.not_on_sale",
    "err.not_signed_in",
    "err.note_for_other",
    "err.offline_no_setup",
    "err.order_already_voided",
    "err.parked_done",
    "err.parked_gone",
    "err.payment_method_unavailable",
    "err.payout_cancel_or_fix",
    "err.payout_from_supplier_payment",
    "err.payout_has_methods",
    "err.payout_item_not_found",
    "err.payout_item_not_stock",
    "err.payout_not_found",
    "err.payout_not_yours",
    "err.payout_nothing_to_change",
    "err.payout_only",
    "err.payout_till_closed",
    "err.payout_type_unknown",
    "err.phone_orders_off",
    "err.pin_not_on_this_till",
    "err.pin_not_unique",
    "err.points_late",
    "err.push_token_moved",
    "err.reason_required",
    "err.refund_combo_over_sold",
    "err.refund_line_invalid",
    "err.refund_lines_over_amount",
    "err.refund_method_missing",
    "err.refund_no_open_till",
    "err.refund_note_required",
    "err.refund_over_left",
    "err.refund_queued",
    "err.refund_sale_voided",
    "err.refund_till_closed",
    "err.refund_till_missing",
    "err.refund_till_other_branch",
    "err.required",
    "err.review_gone",
    "err.rider_exists",
    "err.rider_not_here",
    "err.rider_order_moved",
    "err.rider_page_off",
    "err.sale_being_changed",
    "err.sale_not_found",
    "err.scan_or_phone",
    "err.screen_not_set_up",
    "err.serve_split_changed",
    "err.serve_split_not_whole",
    "err.serve_split_tips",
    "err.session_expired",
    "err.shift_for_stranded",
    "err.sold_by_missing",
    "err.sold_by_not_eligible",
    "err.split_negative",
    "err.split_sum",
    "err.table_not_here",
    "err.table_taken",
    "err.table_taken_by",
    "err.till_closed",
    "err.till_not_found",
    "err.transfer_gone",
    "err.transfer_other_section",
    "err.transfer_other_table",
    "err.transfer_waiting",
    "err.unknown_payment",
    "err.void_line_gone",
    "err.void_line_not_on_sale",
    "err.void_note_required",
    "err.void_nothing_picked",
    "err.void_till_closed",
    "err.waive_service",
    "err.who_took",
    "err.wrong_pin",
    "giveback.old_server",
    "sync.err_act_person_mismatch",
    "sync.err_advance_dawam_off",
    "sync.err_advance_inactive",
    "sync.err_amount_out_of_range",
    "sync.err_bill_not_open",
    "sync.err_booking_not_active",
    "sync.err_booking_other_branch",
    "sync.err_booking_seated",
    "sync.err_booking_seated_elsewhere",
    "sync.err_branch_hub_not_ready",
    "sync.err_branch_hub_off",
    "sync.err_cash_already_corrected",
    "sync.err_fire_booking_not_active",
    "sync.err_hub_ask_busy",
    "sync.err_hub_generation_too_high",
    "sync.err_hub_key_taken",
    "sync.err_hub_mail_too_large",
    "sync.err_hub_not_as_listed",
    "sync.err_hub_push_too_large",
    "sync.err_kept_for_review",
    "sync.err_kept_money",
    "sync.err_line_bill_settled",
    "sync.err_loyalty_card_not_member",
    "sync.err_loyalty_gift_line",
    "sync.err_loyalty_gift_none",
    "sync.err_loyalty_gift_not_a_reward",
    "sync.err_loyalty_program_off",
    "sync.err_loyalty_sale_not_on_server",
    "sync.err_loyalty_sale_other_shop",
    "sync.err_loyalty_sale_voided",
    "sync.err_loyalty_track_balance_short",
    "sync.err_loyalty_track_not_on_offer",
    "sync.err_loyalty_track_unknown",
    "sync.err_loyalty_window_closed",
    "sync.err_missing",
    "sync.err_never_the_hub",
    "sync.err_not_a_hub_push",
    "sync.err_not_a_question",
    "sync.err_not_by_mail",
    "sync.err_not_the_hub",
    "sync.err_order_fully_refunded",
    "sync.err_order_refunded",
    "sync.err_replay_author_unverified",
    "sync.err_replay_wrong_branch",
    "sync.err_round_dead",
    "sync.err_round_missing",
    "sync.err_sale_missing",
    "sync.err_seat_table_busy",
    "sync.err_table_dirty",
    "sync.err_table_held",
    "sync.err_table_occupied",
    "sync.err_ticket_not_live",
    "sync.err_ticket_settled",
    "sync.err_thrown_away",
    "sync.err_till_not_open",
    "sync.err_too_late_to_restore",
    "sync.err_transfer_cancelled",
    "sync.err_transfer_exists",
    "sync.err_transfer_fulfilled",
    "sync.refused",
];

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;
    use crate::outbox_words::refusal;

    #[test]
    fn a_refusal_follows_the_till_from_one_language_to_the_other() {
        let coded = r#"{"error":"x","code":"TILL_NOT_OPEN"}"#;
        let figures = r#"{"error":"x","code":"REFUND_OVER_LEFT","vars":{"amount":30000,"left":120429,"total":120429}}"#;
        for (op, body) in [("cash_movement", coded), ("refund_order", figures)] {
            let [en, ar] = ["en", "ar"].map(|l| refusal(l, op, 400, body));
            assert_ne!(en, ar);
            assert_eq!(refusal_now("ar", &en), ar);
            assert_eq!(refusal_now("en", &ar), en);
            assert_eq!(refusal_now("en", &en), en);
            assert_eq!(refusal_now("ar", &ar), ar);
        }
    }

    /// A manager's word refused: both sentences, whoever worded the first.
    #[test]
    fn a_managers_word_refused_follows_the_till_too() {
        let kept = r#"{"error":"x","code":"KEPT_FOR_REVIEW"}"#;
        let only = |l: &str| tr(l, "sync.word_only_here");
        let row = |l: &str, body: &str| {
            format!("{} {}", refusal(l, "settle_open_ticket", 409, body), only(l))
        };
        for (at, now) in [("en", "ar"), ("ar", "en"), ("en", "en"), ("ar", "ar")] {
            assert_eq!(refusal_now(now, &row(at, kept)), row(now, kept), "{at} {now}");
        }
        // The server's own English stays below, on its own line.
        let odd = r#"{"error":"Conflict: no such machine"}"#;
        for at in ["en", "ar"] {
            let ar = refusal_now("ar", &row(at, odd));
            let (line, below) = ar.split_once('\n').unwrap();
            assert_eq!(line, format!("{} {}", tr("ar", "sync.refused"), only("ar")));
            assert_eq!(below, ltr_isolate("no such machine"));
            let en = refusal_now("en", &row(at, odd));
            assert_eq!(en, format!("no such machine {}", only("en")));
        }
    }

    /// An Arabic name in an English refusal does not make it Arabic.
    #[test]
    fn a_refusal_that_names_somebody_follows_the_till_too() {
        let named = |l: &str| {
            let words = WORDS.iter().map(|k| (tr("en", k), tr(l, k)));
            let (_, words) = { words }
                .find(|(en, _)| en.contains("{name}") && en.matches('{').count() == 1)
                .expect("a refusal that names somebody");
            words
        };
        let en = named("en").replace("{name}", "سارة");
        let ar = named("ar").replace("{name}", &ltr_isolate("سارة"));
        assert_eq!(refusal_now("ar", &en), ar);
        assert_eq!(refusal_now("ar", &ar), ar);
        assert_eq!(refusal_now("en", &ar), en);
    }

    #[test]
    fn what_only_the_server_worded_stays_readable_in_both() {
        let body = r#"{"error":"Conflict: Table has not been cleared"}"#;
        let [en, ar] = ["en", "ar"].map(|l| refusal(l, "open_ticket", 409, body));
        assert_eq!(refusal_now("ar", &en), ar);
        assert_eq!(refusal_now("en", &ar), en);
    }

    #[test]
    fn every_refusal_the_core_words_is_known_here() {
        let src = include_str!("i18n.rs");
        for line in src.lines().map(str::trim_start) {
            let Some((key, _)) = line.strip_prefix('"').and_then(|l| l.split_once("\" =>")) else {
                continue;
            };
            if key.starts_with("sync.err_") || key.starts_with("err.") {
                assert!(WORDS.contains(&key), "{key}");
            }
        }
    }

    #[test]
    fn a_row_names_its_sale_its_items_and_its_note() {
        let latte = |id: &str| (id == "m1").then(|| "Latte".to_string());
        let way = |m: &str| if m == "cash" { "Cash" } else { "Card" }.to_string();
        let sale = json!({ "request": { "items": [
            { "menu_item_id": "m1", "quantity": 2 }, { "menu_item_id": "gone", "quantity": 1 } ] } });
        let said = about("en", &sale, Some("#36B-12"), latte, way).unwrap();
        assert_eq!(said.replace([LRI, PDI], ""), "#36B-12 · 2× Latte");
        // How it was paid: the name, or each part with its money.
        let one = json!({ "request": { "method": "cash" } });
        assert_eq!(about("en", &one, None, latte, way).unwrap(), "Cash");
        let split = json!({ "request": { "note": "ice",
            "legs": [{ "method": "cash", "amount": 3_000 }, { "method": "card", "amount": 1_050 }] } });
        let bare = |l: &str| about(l, &split, None, latte, way).unwrap().replace([LRI, FSI, PDI], "");
        assert_eq!(bare("en"), "Cash 30.00, Card 10.50 · ice");
        assert_eq!(bare("ar"), "Cash 30.00، Card 10.50 · ice");
        let void = json!({ "request": { "note": " wrong cup ",
            "lines": [{ "item_name": "Cake", "quantity": 1 }] } });
        assert_eq!(about("en", &void, None, latte, way).unwrap(), "Cake · wrong cup");
        assert_eq!(about("en", &json!({ "request": {} }), None, latte, way), None);
    }
}
