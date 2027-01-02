//! A queued op the server refused, worded for the person at the till in the
//! till's language (E2E posnotif B-POS-6).
//!
//! The Sync list of an Arabic till read "the server does not have what this
//! needs yet — Not found: Employee not found", and a coded refusal (a tagged
//! pay-out with Dawam switched off) showed the server's raw JSON. The stuck
//! row now says why in the till's language: the core's words for the server's
//! code when it has them. Otherwise the server writes English: an English
//! device reads the server's own sentence ("Table has not been cleared since
//! the last party"), an Arabic one a plain sentence for the kind of refusal
//! with the server's under it.
//! The same rule words a refused queued Dawam punch (`dawam_refusal`).

use crate::i18n;

/// The reason shown for a queued `op_type` the server refused with `status`
/// and `body` (its `{error, code, vars}` envelope), in `locale`.
pub(crate) fn refusal(locale: &str, op_type: &str, status: u16, body: &str) -> String {
    if let Some(code) = crate::net::extract_error_code(body) {
        let fault = serde_json::from_str::<serde_json::Value>(body)
            .ok()
            .and_then(|b| b["vars"]["fault"].as_str().map(str::to_owned));
        // Kept because it was thrown away: nothing of it will be booked.
        if (code.as_str(), fault.as_deref()) == ("KEPT_FOR_REVIEW", Some("thrown_away")) {
            return i18n::tr(locale, "sync.err_thrown_away");
        }
        if let Some(key) = op_key(op_type, &code) {
            return i18n::tr(locale, key);
        }
        // The core's words for the code itself, with the figures the server
        // sent: `sync.err_<code>`, then the till's `err.<code>`.
        // A code that stands for several faults says which (`fault`).
        let lower = code.to_lowercase();
        let fault = fault.map(|f| format!("err.{lower}.{f}"));
        let of_code = [format!("sync.err_{lower}"), format!("err.{lower}")];
        for key in fault.into_iter().chain(of_code) {
            let words = i18n::tr(locale, &key);
            if words == key {
                continue;
            }
            if let Some(words) = with_figures(locale, words, body) {
                return words;
            }
        }
    }
    if crate::giveback::from_before(op_type, body) {
        return i18n::tr(locale, "giveback.old_server");
    }
    if let Some(said) =
        crate::net::extract_error_message(body).and_then(|m| server_sentence(locale, status, &m))
    {
        return said;
    }
    let plain = i18n::tr(
        locale,
        match (status, op_type) {
            (404, "void_order") => "sync.err_sale_missing",
            (404, _) => "sync.err_missing",
            (401 | 403, _) => "err.not_allowed",
            _ => "sync.refused",
        },
    );
    // Nothing here knows this refusal. "The server refused it" alone is a dead
    // end, so the server's English goes under the Arabic line: on a line of
    // its own, left to right, which the screens show as secondary.
    match crate::net::extract_error_message(body).and_then(|m| server_sentence("en", status, &m)) {
        Some(said) => format!("{plain}\n{}", crate::display::ltr_isolate(&said)),
        None => plain,
    }
}

/// The figures of a refusal that are money, in piastres (`vars`).
const MONEY: [&str; 5] = ["amount", "left", "total", "lines", "expected"];

/// `words` with the money they name filled in from the server's `vars`; `None`
/// when something they name was not sent, or is no money.
fn with_figures(locale: &str, mut words: String, body: &str) -> Option<String> {
    if !words.contains('{') {
        return Some(words);
    }
    let body: serde_json::Value = serde_json::from_str(body).ok()?;
    for name in MONEY {
        let hole = format!("{{{name}}}");
        if words.contains(&hole) {
            let minor = body["vars"][name].as_i64()?;
            let mut said = crate::display::group_amount(minor);
            if i18n::is_arabic(locale) {
                said = crate::display::ltr_isolate(&said);
            }
            words = words.replace(&hole, &said);
        }
    }
    (!words.contains('{')).then_some(words)
}

/// The server's own sentence for a refusal the core has no words for, when
/// the device reads English (the server writes English), without the HTTP
/// kind it leads with ("Conflict: …"). `None` on an Arabic device, which reads
/// the core's sentence for the kind of refusal (B-POS-6); for a 404, whose text
/// names what is missing ("Not found: Employee not found") and reads better as
/// the core's "missing" sentence; and for a bare HTTP reason (a proxy's page).
pub(crate) fn server_sentence(locale: &str, status: u16, said: &str) -> Option<String> {
    if i18n::is_arabic(locale) || status == 404 {
        return None;
    }
    let said = crate::dawam::plain_sentence(said.trim());
    (!said.is_empty() && !crate::net::is_reason_phrase(&said)).then_some(said)
}

/// A code whose words depend on what was queued: the till's pay-out tagged
/// as someone's expense advance is refused for Dawam being off or for the
/// person not being an active employee; a paid bill refuses a line void
/// differently from a void of the whole bill; a bill fired under a booking
/// that is no longer active is the bill that did not land.
fn op_key(op_type: &str, code: &str) -> Option<&'static str> {
    match (op_type, code) {
        ("cash_movement", "MODULE_OFF") => Some("sync.err_advance_dawam_off"),
        ("void_order" | "void_lines", "SALE_NOT_FOUND") => Some("sync.err_sale_missing"),
        ("cash_movement", "EMPLOYEE_INACTIVE") => Some("sync.err_advance_inactive"),
        ("void_ticket_line", "TICKET_SETTLED") => Some("sync.err_line_bill_settled"),
        // A LAN backup of a fire carries it as `fire_open_ticket`.
        ("open_ticket" | "fire_open_ticket", "BOOKING_NOT_ACTIVE") => {
            Some("sync.err_fire_booking_not_active")
        }
        // Money the server keeps for the owner may still be booked.
        (
            "settle_open_ticket" | "create_order" | "void_order" | "void_lines" | "refund_order"
            | "refund_split" | "pay_out" | "cash_movement",
            "KEPT_FOR_REVIEW",
        ) => Some("sync.err_kept_money"),
        // A booked party seated at a table somebody else has.
        ("seat_booking", "TABLE_HELD" | "TABLE_OCCUPIED" | "TABLE_DIRTY") => {
            Some("sync.err_seat_table_busy")
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::refusal;
    use crate::i18n::tr;

    #[test]
    fn what_was_thrown_away_may_be_done_again() {
        let kept = r#"{"error":"x","code":"KEPT_FOR_REVIEW"}"#;
        let gone = r#"{"error":"x","code":"KEPT_FOR_REVIEW","vars":{"fault":"thrown_away"}}"#;
        for locale in ["en", "ar"] {
            for op in ["refund_order", "void_order", "settle_open_ticket"] {
                let said = refusal(locale, op, 409, gone);
                assert_eq!(said, tr(locale, "sync.err_thrown_away"));
                assert_eq!(
                    refusal(locale, op, 409, kept),
                    tr(locale, "sync.err_kept_money")
                );
            }
        }
        let said = tr("en", "sync.err_thrown_away");
        assert!(
            said.contains("press Discard here and do it again"),
            "{said}"
        );
    }

    #[test]
    fn a_code_the_core_has_words_for_is_said_in_them() {
        let body = r#"{"error":"Cash movements can only be added to an open till","code":"TILL_NOT_OPEN"}"#;
        for locale in ["en", "ar"] {
            assert_eq!(
                refusal(locale, "cash_movement", 400, body),
                tr(locale, "sync.err_till_not_open")
            );
        }
        let body = r#"{"error":"Pick another method","code":"PAYMENT_METHOD_UNAVAILABLE"}"#;
        assert_eq!(
            refusal("ar", "create_order", 422, body),
            tr("ar", "err.payment_method_unavailable")
        );
    }

    #[test]
    fn what_a_main_device_is_refused_has_words_in_both_languages() {
        for code in [
            "ACT_PERSON_MISMATCH",
            "BILL_NOT_OPEN",
            "BRANCH_HUB_NOT_READY",
            "BRANCH_HUB_OFF",
            "HUB_ASK_BUSY",
            "HUB_GENERATION_TOO_HIGH",
            "HUB_KEY_TAKEN",
            "HUB_MAIL_TOO_LARGE",
            "HUB_NOT_AS_LISTED",
            "HUB_PUSH_TOO_LARGE",
            "KEPT_FOR_REVIEW",
            "NEVER_THE_HUB",
            "NOT_A_HUB_PUSH",
            "NOT_A_QUESTION",
            "NOT_BY_MAIL",
            "NOT_THE_HUB",
            "TOO_LATE_TO_RESTORE",
        ] {
            let key = format!("sync.err_{}", code.to_lowercase());
            let body = format!(r#"{{"error":"The server's English","code":"{code}"}}"#);
            let said = ["en", "ar"].map(|locale| {
                assert_ne!(tr(locale, &key), key, "{code} in {locale}");
                let said = refusal(locale, "move_ticket_round", 409, &body);
                assert_eq!(said, tr(locale, &key), "{code} in {locale}");
                said
            });
            assert_ne!(said[0], said[1], "{code} has no Arabic");
        }
    }

    /// The Arabic line and the server's own under it. This used to forbid the
    /// English on an Arabic till (B-POS-6), which left "the server refused it"
    /// and no reason at all: a cashier could neither fix it nor read it out to
    /// whoever helps them. The Arabic still comes first; the English is a line
    /// of its own, kept left to right, that the screen shows as secondary.
    fn with_the_servers(line: &str, said: &str) -> String {
        format!("{}\n\u{2066}{said}\u{2069}", tr("ar", line))
    }

    #[test]
    fn a_refusal_without_words_is_a_plain_sentence_in_the_tills_language() {
        let conflict = r#"{"error":"Conflict: something English","code":"SOMETHING_NEW"}"#;
        assert_eq!(
            refusal("ar", "create_order", 409, conflict),
            with_the_servers("sync.refused", "something English")
        );
        assert_eq!(
            refusal("ar", "void_order", 404, r#"{"error":"Not found: Order"}"#),
            tr("ar", "sync.err_sale_missing")
        );
        assert_eq!(
            refusal("ar", "record_waste", 403, r#"{"error":"Forbidden"}"#),
            tr("ar", "err.not_allowed")
        );
        // A proxy's HTML page is not our server's words either.
        assert_eq!(
            refusal("en", "cash_movement", 404, "<html>nope</html>"),
            tr("en", "sync.err_missing")
        );
    }

    /// The server's 422 for a figure no cell can hold: the till's own words in
    /// both languages, not the server's long English sentence.
    #[test]
    fn a_figure_too_large_to_record_is_worded_in_both_languages() {
        let body = r#"{"error":"That amount is over the limit.","code":"AMOUNT_OUT_OF_RANGE","vars":{"field":"total_amount","value":3000000000,"max":2147483647}}"#;
        assert_eq!(
            refusal("en", "create_order", 422, body),
            "A figure in this sale is too large to record (over 21,474,836.47 EGP). Ask a manager to discard it."
        );
        assert_eq!(
            refusal("ar", "create_order", 422, body),
            "رقم في هذا البيع أكبر من أن يُسجَّل (أكثر من 21,474,836.47 جنيه). اطلب من المدير حذفه."
        );
    }

    /// Every loyalty award code is worded for a stuck row, in both languages,
    /// from the same keys the teller who pressed the button was shown.
    #[test]
    #[cfg_attr(feature = "edition", ignore = "the edition: it has no loyalty")]
    fn a_stuck_award_says_why_in_both_languages() {
        for (code, key) in crate::loyalty::AWARD_REFUSAL_CODES {
            let body = format!(r#"{{"error":"Conflict: x","code":"{code}"}}"#);
            for (status, locale) in [(409, "en"), (404, "en"), (409, "ar"), (404, "ar")] {
                let said = refusal(locale, "award_loyalty_points", status, &body);
                assert_eq!(said, tr(locale, key), "{code} {locale}");
                assert!(!said.starts_with("sync."), "{code} {locale}: {said}");
            }
        }
        // An older server sends no code: today's wording.
        let old = r#"{"error":"Conflict: That sale was voided — it earns no points"}"#;
        assert_eq!(
            refusal("en", "award_loyalty_points", 409, old),
            "That sale was voided — it earns no points"
        );
        assert_eq!(
            refusal("ar", "award_loyalty_points", 409, old),
            with_the_servers("sync.refused", "That sale was voided — it earns no points")
        );
    }

    /// The birthday-gift and stamp-track refusals a sale can meet are worded
    /// in both languages (the server's 409 codes).
    #[test]
    #[cfg_attr(feature = "edition", ignore = "the edition: it has no loyalty")]
    fn a_gift_or_track_refusal_says_why_in_both_languages() {
        for code in [
            "LOYALTY_GIFT_NONE",
            "LOYALTY_GIFT_NOT_A_REWARD",
            "LOYALTY_GIFT_LINE",
            "LOYALTY_TRACK_UNKNOWN",
            "LOYALTY_TRACK_BALANCE_SHORT",
            "LOYALTY_TRACK_NOT_ON_OFFER",
        ] {
            let body = format!(r#"{{"error":"Conflict: x","code":"{code}"}}"#);
            let key = format!("sync.err_{}", code.to_lowercase());
            for locale in ["en", "ar"] {
                let said = refusal(locale, "create_order", 409, &body);
                assert_eq!(said, tr(locale, &key), "{code} {locale}");
                assert!(!said.starts_with("sync."), "{code} {locale}: {said}");
            }
        }
    }

    /// Every coded refusal a queued op can meet through `/sync/replay` is
    /// worded in both languages, and an older server's uncoded 409 keeps
    /// today's wording: its own sentence in English, the plain one in Arabic.
    #[test]
    fn a_coded_replay_refusal_says_why_in_both_languages() {
        let cases = [
            (
                "refund_order",
                "ORDER_FULLY_REFUNDED",
                "sync.err_order_fully_refunded",
            ),
            ("void_order", "ORDER_REFUNDED", "sync.err_order_refunded"),
            (
                "cash_movement",
                "CASH_ALREADY_CORRECTED",
                "sync.err_cash_already_corrected",
            ),
            ("void_ticket", "TICKET_SETTLED", "sync.err_ticket_settled"),
            (
                "void_ticket_line",
                "TICKET_SETTLED",
                "sync.err_line_bill_settled",
            ),
            (
                "open_ticket",
                "BOOKING_NOT_ACTIVE",
                "sync.err_fire_booking_not_active",
            ),
            (
                "fire_open_ticket",
                "BOOKING_NOT_ACTIVE",
                "sync.err_fire_booking_not_active",
            ),
            (
                "open_ticket",
                "BOOKING_OTHER_BRANCH",
                "sync.err_booking_other_branch",
            ),
            (
                "seat_booking",
                "BOOKING_NOT_ACTIVE",
                "sync.err_booking_not_active",
            ),
            (
                "seat_booking",
                "BOOKING_SEATED_ELSEWHERE",
                "sync.err_booking_seated_elsewhere",
            ),
            ("seat_booking", "TABLE_HELD", "sync.err_seat_table_busy"),
            ("seat_booking", "TABLE_OCCUPIED", "sync.err_seat_table_busy"),
            ("seat_booking", "TABLE_DIRTY", "sync.err_seat_table_busy"),
            (
                "booking_arrived",
                "BOOKING_NOT_ACTIVE",
                "sync.err_booking_not_active",
            ),
            (
                "no_show_booking",
                "BOOKING_SEATED",
                "sync.err_booking_seated",
            ),
            ("hold_table", "TABLE_HELD", "sync.err_table_held"),
            ("hold_table", "TABLE_DIRTY", "sync.err_table_dirty"),
            ("clear_table", "TABLE_OCCUPIED", "sync.err_table_occupied"),
            (
                "fulfill_table_transfer",
                "TICKET_NOT_LIVE",
                "sync.err_ticket_not_live",
            ),
            (
                "create_table_transfer",
                "TRANSFER_EXISTS",
                "sync.err_transfer_exists",
            ),
            (
                "fulfill_table_transfer",
                "TRANSFER_CANCELLED",
                "sync.err_transfer_cancelled",
            ),
            (
                "cancel_table_transfer",
                "TRANSFER_FULFILLED",
                "sync.err_transfer_fulfilled",
            ),
        ];
        for (op, code, key) in cases {
            let body = format!(r#"{{"error":"Conflict: x","code":"{code}"}}"#);
            for locale in ["en", "ar"] {
                let said = refusal(locale, op, 409, &body);
                assert_eq!(said, tr(locale, key), "{op} {code} {locale}");
                assert!(!said.starts_with("sync."), "{op} {code} {locale}: {said}");
            }
        }
        let old = r#"{"error":"Conflict: This order has already been refunded in full"}"#;
        assert_eq!(
            refusal("en", "refund_order", 409, old),
            "This order has already been refunded in full"
        );
        assert_eq!(
            refusal("ar", "refund_order", 409, old),
            with_the_servers(
                "sync.refused",
                "This order has already been refunded in full"
            )
        );
    }

    /// A till's LAN backup of another till's act is worded by the act it
    /// carries: a refused line void is not a refused void of the whole bill.
    #[test]
    fn a_refused_lan_backup_is_worded_by_the_op_it_carries() {
        let body = r#"{"error":"Conflict: x","code":"TICKET_SETTLED"}"#;
        let line = r#"{"op":"void_ticket_line","request":{}}"#;
        let bill = r#"{"op":"void_open_ticket","request":{}}"#;
        for locale in ["en", "ar"] {
            let op = crate::discard_op_of("lan_mirror", line);
            assert_eq!(
                refusal(locale, &op, 409, body),
                tr(locale, "sync.err_line_bill_settled")
            );
            let op = crate::discard_op_of("lan_mirror", bill);
            assert_eq!(
                refusal(locale, &op, 409, body),
                tr(locale, "sync.err_ticket_settled")
            );
        }
    }

    /// The lifecycle's refused move (409 with a code the core had no words
    /// for, as TABLE_DIRTY once was) reached an English till as "The server
    /// refused it": the server writes English, so an English device reads its
    /// own sentence, and only an Arabic one the sentence for the kind of
    /// refusal.
    #[test]
    fn with_no_words_of_its_own_an_english_device_reads_the_servers_sentence() {
        let dirty = r#"{"error":"Table has not been cleared since the last party","code":"TABLE_SOMETHING_NEW"}"#;
        assert_eq!(
            refusal("en", "move_party", 409, dirty),
            "Table has not been cleared since the last party"
        );
        assert_eq!(
            refusal("ar", "move_party", 409, dirty),
            with_the_servers(
                "sync.refused",
                "Table has not been cleared since the last party"
            )
        );
        // Uncoded: the server's kind in front is not part of the sentence.
        let closed = r#"{"error":"Conflict: The till is already closed"}"#;
        assert_eq!(
            refusal("en", "cash_movement", 409, closed),
            "The till is already closed"
        );
        assert_eq!(
            refusal("ar", "cash_movement", 409, closed),
            with_the_servers("sync.refused", "The till is already closed")
        );
        // A 404 names what is missing: the core's sentence, in English too.
        let gone = r#"{"error":"Not found: Employee not found"}"#;
        assert_eq!(
            refusal("en", "cash_movement", 404, gone),
            tr("en", "sync.err_missing")
        );
        // Not our envelope, or nothing but an HTTP reason: no sentence of the server's.
        assert_eq!(
            refusal("en", "cash_movement", 400, "<html>nope</html>"),
            tr("en", "sync.refused")
        );
        assert_eq!(
            refusal("en", "cash_movement", 409, r#"{"error":"Conflict"}"#),
            tr("en", "sync.refused")
        );
    }

    /// Every refusal of a refund, a void, a pay-out or its correction says why
    /// and what to do, in the till's language, in the queue and where the act
    /// is made, whatever the server's sentence is (MadarRust, 1 Jan 2027).
    #[test]
    fn a_refusal_of_money_given_back_is_said_in_both_languages() {
        let codes = "REFUND_OVER_LEFT REFUND_LINES_OVER_AMOUNT REFUND_COMBO_OVER_SOLD REFUND_METHOD_MISSING \
            REFUND_NOTE_REQUIRED REFUND_LINE_INVALID REFUND_SALE_VOIDED REFUND_TILL_CLOSED REFUND_NO_OPEN_TILL \
            REFUND_TILL_MISSING REFUND_TILL_OTHER_BRANCH GIVEBACK_NOT_YOUR_TILL GIVEBACK_AMOUNT_INVALID \
            GIVEBACK_LEGS_INVALID GIVEBACK_METHOD_UNKNOWN SALE_NOT_FOUND TILL_NOT_FOUND SALE_BEING_CHANGED \
            DEVICE_CLOCK_AHEAD VOID_TILL_CLOSED VOID_NOTE_REQUIRED VOID_NOTHING_PICKED VOID_LINE_NOT_ON_SALE \
            ACT_PERSON_NOT_HERE ACT_OTHER_BUSINESS CASH_NOT_YOUR_TILL CASH_AMOUNT_INVALID CASH_NOTE_REQUIRED \
            CASH_CORRECTION_INVALID CASH_CORRECTION_AMOUNT CASH_MOVEMENT_NOT_FOUND ADVANCE_NOT_A_PAYOUT \
            ADVANCE_PERSON_NOT_FOUND PAYOUT_NOT_FOUND PAYOUT_ONLY PAYOUT_TYPE_UNKNOWN PAYOUT_ITEM_NOT_STOCK \
            PAYOUT_ITEM_NOT_FOUND PAYOUT_CANCEL_OR_FIX PAYOUT_NOTHING_TO_CHANGE VOID_LINE_GONE \
            ORDER_ALREADY_VOIDED ORDER_FULLY_REFUNDED ORDER_REFUNDED GIVEBACK_AMOUNT_CHANGED COMBO_WHOLE_ONLY \
            TILL_CLOSED PAYOUT_HAS_METHODS REASON_REQUIRED ADVANCE_NOTE_TOO_LONG ACT_PERSON_MISMATCH";
        let mut missing = Vec::new();
        for code in codes.split_whitespace() {
            // The edition has no combos and no staff advances, so no words for them.
            if crate::EDITION && (code.contains("COMBO") || code.starts_with("ADVANCE_")) {
                continue;
            }
            let body = serde_json::json!({
                "error": "Bad request: The server's English", "code": code,
                "vars": { "amount": 30_000, "left": 20_429, "total": 20_430, "lines": 31_000,
                          "expected": 20_431, "sold": 2, "max": 200 },
            })
            .to_string();
            let said = ["en", "ar"].map(|l| refusal(l, "refund_split", 400, &body));
            let plain = said.iter().all(|s| {
                !s.contains(['{', '\n']) && !s.contains("server's English") && !s.contains("err.")
            });
            let generic = said[0] == tr("en", "sync.refused");
            if !plain || generic || said[0] == said[1] {
                missing.push((code, said));
            }
        }
        assert!(missing.is_empty(), "{missing:#?}");
    }

    /// Money in a refusal is in pounds, from the figures the server sent.
    #[test]
    fn a_refund_over_what_is_left_says_how_much_is_left() {
        let body = r#"{"error":"Bad request: Refund of 30000 exceeds","code":"REFUND_OVER_LEFT","vars":{"amount":30000,"left":120429,"total":120429}}"#;
        for (locale, currency) in [("en", "EGP"), ("ar", "جنيه")] {
            let said = refusal(locale, "refund_order", 400, body);
            assert!(
                said.contains("1,204.29") && said.contains(currency),
                "{said}"
            );
            assert!(
                said.contains("300.00") && !said.contains("120429"),
                "{said}"
            );
        }
        // Without the figures there is nothing to fill in: the fallback.
        let bare = r#"{"error":"Bad request: Too much","code":"REFUND_OVER_LEFT"}"#;
        assert_eq!(refusal("en", "refund_order", 400, bare), "Too much");
    }

    /// The server names a pay-out's amount with its sign on one road and
    /// without it on another.
    #[test]
    fn an_amount_in_a_refusal_has_no_minus_sign() {
        let body = r#"{"error":"Bad request: x","code":"CASH_CORRECTION_AMOUNT","vars":{"amount":4000,"expected":-5000}}"#;
        for locale in ["en", "ar"] {
            let said = refusal(locale, "cash_movement", 400, body);
            assert!(said.contains("50.00") && !said.contains('-'), "{said}");
            let body = r#"{"error":"Bad request: x","code":"CASH_AMOUNT_INVALID","vars":{"amount":-5000}}"#;
            assert!(!refusal(locale, "cash_movement", 400, body).contains('-'));
        }
    }

    #[test]
    fn what_is_wrong_with_the_ways_of_paying_is_said() {
        let said = |locale, fault: &str| {
            let body = format!(
                r#"{{"error":"x","code":"GIVEBACK_LEGS_INVALID","vars":{{"fault":"{fault}"}}}}"#
            );
            refusal(locale, "refund_split", 400, &body)
        };
        for locale in ["en", "ar"] {
            let mut all =
                ["none", "zero", "twice", "sum", "one not known yet"].map(|f| said(locale, f));
            assert_eq!(all[4], tr(locale, "err.giveback_legs_invalid"));
            all.sort();
            assert!(all.windows(2).all(|w| w[0] != w[1]), "{all:#?}");
            assert!(all.iter().all(|s| !s.contains("err.")), "{all:#?}");
        }
    }

    #[test]
    fn a_void_of_a_sale_the_server_has_not_got_says_so_and_what_to_do() {
        let body = r#"{"error":"Not found: Order not found","code":"SALE_NOT_FOUND"}"#;
        for op in ["void_order", "void_lines"] {
            let en = refusal("en", op, 404, body);
            assert!(
                en.starts_with("This sale never reached the server, so it can't be voided there."),
                "{en}"
            );
            assert!(en.contains("send it first"), "{en}");
            assert_eq!(
                refusal("ar", op, 404, body),
                tr("ar", "sync.err_sale_missing")
            );
        }
    }

    #[test]
    fn what_is_gone_already_says_what_to_do_next() {
        for code in ["VOID_LINE_GONE", "ORDER_FULLY_REFUNDED"] {
            let body = format!(r#"{{"error":"Conflict: x","code":"{code}"}}"#);
            let said = refusal("en", "void_lines", 409, &body);
            assert!(said.contains("Open the sale"), "{said}");
            let said = refusal("ar", "void_lines", 409, &body);
            assert!(said.contains("افتح البيعة"), "{said}");
        }
    }
}
