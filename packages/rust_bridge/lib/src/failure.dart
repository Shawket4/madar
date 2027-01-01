import 'package:rust_bridge/src/edition.dart';
import 'package:rust_bridge/src/generated/api/bridge.dart';
import 'package:rust_bridge/src/generated/api/error.dart';

/// Localize a [MadarError] exactly the way the native apps do (their
/// `humanMessage`): host-side conditions get core-localized strings; server
/// and validation details pass through verbatim.
extension MadarErrorMessage on MadarBridge {
  String humanMessage(MadarError e) {
    return switch (e) {
      // A firewall or WAF answering in the server's place reaches the core as
      // Offline with its own detail: say that, not "needs a connection".
      MadarError_Offline(:final detail)
          when coreDetailKeys.containsKey(detail) =>
        _or(detail),
      MadarError_Offline() => tr(key: 'err.needs_connection'),
      MadarError_Unauthenticated(:final detail) => _or(detail),
      // Keep the FIELD in the message: a bare detail can have no subject.
      // The natives show the raw Display ("invalid: pin: must be 6 digits");
      // we prettify instead ("pin must be 6 digits", underscores spaced).
      MadarError_Validation(:final field, :final detail) =>
        _worded(detail) ??
            _raw(
              // A whole sentence (the core's own words, the server's) needs
              // no subject; "is out of range" does.
              field.trim().isEmpty || !_clause.hasMatch(detail)
                  ? detail
                  : '${field.replaceAll('_', ' ')} $detail',
            ),
      // The growing delay after wrong PINs: `detail` is the wait in seconds.
      MadarError_Server(code: 'PIN_THROTTLED', :final detail) => tr(
        key: 'login.pin_wait',
      ).replaceAll('{seconds}', detail),
      // A coded refusal whose code survived the core's mapping.
      MadarError_Server(:final code) when coreCodeKeys.containsKey(code) => tr(
        key: coreCodeKeys[code]!,
      ),
      MadarError_Server(:final detail) => _or(detail),
      MadarError_Transient() => tr(key: 'err.network'),
      // A deal the person may not apply: the core already worded why
      // ("Applying a deal needs permission. Ask a manager.").
      MadarError_Forbidden(resource: 'deal', :final action)
          when !kEdition && action.trim().isNotEmpty =>
        action,
      MadarError_Forbidden(:final resource)
          when coreCodeKeys.containsKey(resource) =>
        tr(key: coreCodeKeys[resource]!),
      // A coded 403 reaches the core as `api` + the server's sentence (the
      // code is dropped): the sentence says which refusal it was.
      MadarError_Forbidden(resource: 'api', :final action)
          when _sentenceKey(action) != null =>
        tr(key: _sentenceKey(action)!),
      // A plan refusal (`plan_feature:kitchen`, `plan_device_limit`…): the
      // plan's own sentence in the app's language, then the hint to ask the
      // owner to upgrade. The inactive-till screen words itself.
      MadarError_Forbidden(:final resource)
          when !kEdition && planRefusalWords(resource: resource) != null =>
        resource == 'plan_till_inactive'
            ? planRefusalWords(resource: resource)!
            : '${planRefusalWords(resource: resource)!} '
                  '${tr(key: 'plan.upgrade_hint')}',
      // A CODED refusal (`ORG_SUSPENDED`, `PIN_WRONG_BRANCH`, `DEVICE_MOVED`,
      // `LOGIN_REFUSED`, …): the core already worded why. Hiding it behind
      // "no permission" sent a shop hunting for a grant nobody had removed.
      MadarError_Forbidden(:final resource, :final action)
          when _coded.hasMatch(resource) && action.trim().isNotEmpty =>
        action,
      MadarError_Forbidden() => tr(key: 'err.not_allowed'),
      // The core's own fault ("db: …"): nothing a cashier can read or act on.
      MadarError_Internal(:final detail) =>
        _worded(detail) ?? tr(key: 'err.generic'),
    };
  }

  /// A refusal code (`PIN_WRONG_BRANCH`), as opposed to a resource name
  /// (`orders`) whose `action` is a verb, not a sentence.
  static final _coded = RegExp(r'^[A-Z][A-Z0-9_]+$');

  static final _clause = RegExp('^[a-z]');
  static final _arabic = RegExp('[\u0600-\u06FF]');

  String _or(String detail) => _worded(detail) ?? _raw(detail);

  /// [detail] in the app's language, or null when nothing here words it.
  String? _worded(String detail) {
    if (detail.trim().isEmpty || coreInnerDetails.contains(detail)) {
      return tr(key: 'err.generic');
    }
    final key = coreDetailKeys[detail] ?? _sentenceKey(detail);
    if (key != null) return tr(key: key);
    for (final (pattern, holes, key) in _patterns) {
      final found = pattern.firstMatch(detail);
      if (found == null) continue;
      var said = tr(key: key);
      for (final (i, hole) in holes.indexed) {
        said = said.replaceAll('{$hole}', _filled(hole, found.group(i + 1)!));
      }
      return said;
    }
    return null;
  }

  /// Nothing words it: as written. An Arabic till reads an Arabic line first
  /// and the English under it, left to right ([saidUnder]): "something went
  /// wrong" alone told a cashier neither why nor what to read out to whoever
  /// helps them (the core's own rule for a queued refusal, `outbox_words.rs`).
  String _raw(String detail) =>
      locale().startsWith('ar') && !_arabic.hasMatch(detail)
      ? '${tr(key: 'err.generic')}$saidUnder${_kindless(detail)}\u2069'
      : detail;

  /// The core writes money in its detail as minor units.
  String _filled(String hole, String value) {
    if (!_money.contains(hole)) return value;
    final minor = int.tryParse(value);
    if (minor == null) return value;
    return formatMoney(
      minor: minor,
      currency: currentSession()?.currencyCode ?? '',
      signed: false,
    );
  }

  static const _money = {'amount', 'legs', 'total'};

  /// [coreDetailPatterns], as they are matched.
  static final List<(RegExp, List<String>, String)> _patterns = [
    for (final MapEntry(:key, :value) in coreDetailPatterns.entries)
      (
        RegExp(
          '^${key.splitMapJoin(_hole, onMatch: (_) => '(.+?)', onNonMatch: RegExp.escape)}\$',
        ),
        [for (final m in _hole.allMatches(key)) m.group(1)!],
        value,
      ),
  ];
  static final _hole = RegExp(r'\{(\w+)\}');

  /// The key for a server sentence in [coreCodeSentences], whatever kind
  /// prefix (`Conflict: `…) the server put in front of it.
  static String? _sentenceKey(String text) =>
      coreCodeSentences[_kindless(text)];

  static String _kindless(String text) => text.trim().replaceFirst(
    RegExp('^(?:Unauthorized|Forbidden|Not found|Bad request|Conflict): '),
    '',
  );
}

/// What stands between a refusal in the till's language and the server's own
/// English under it: a line of its own that starts a left-to-right isolate.
/// The screens show what follows it as secondary (`MadarSaid`).
const String saidUnder = '\n\u2066';

/// The edition has none of the staff app's words.
const String _needsConnection = kEdition
    ? 'err.needs_connection'
    : 'staff.needs_connection';

/// The core's own refusals (raised in English, so a log reads them) → the key
/// that says the same thing to a teller in the app's language. A detail not
/// listed here is shown as written — a server's sentence, a field message.
/// Pinned against the core's sources by `tests/i18n_call_sites.rs`, which
/// checks every key below exists in both languages.
const Map<String, String> coreDetailKeys = {
  // A bill that adds up to less than nothing (owner, 2026-09-18): refused as
  // the line is put down, and again before anything reaches the outbox.
  'This item works out to less than nothing. Check its price and its extras.':
      'checkout.negative_line',
  "This order works out to less than nothing, so it can't be rung up. Check the prices and the extras.":
      'checkout.negative_order',
  // Quantity caps (`cart::LINE_QTY_OVER_CAP`, `cart::ADDON_QTY_OVER_CAP`).
  'At most 10,000 on one line.': 'cart.line_qty_max',
  'At most 99 of one add-on per item.': 'cart.addon_qty_max',
  'not signed in': 'err.not_signed_in',
  // A manager removed or turned off the account of the person signed in
  // (P1): the server's 401 code, kept by the core as the detail.
  'ACCOUNT_REMOVED': 'login.account_removed_short',
  'ACCOUNT_INACTIVE': 'login.account_inactive_short',
  // A manager force-closing a till this device still holds unsent work for.
  'This till still has sales waiting to send. Try again once they have gone.':
      'till.force_close_wait_sync',
  'token expired': 'err.session_expired',
  'wrong pin': 'err.wrong_pin',
  'activation code not valid': 'err.activation_code_invalid',
  'this PIN belongs to more than one person': 'err.pin_not_unique',
  'This PIN belongs to more than one person. Ask a manager for a new PIN.':
      'err.pin_not_unique',
  'PIN not recognized.': 'err.wrong_pin',
  'PIN not recognized on this till.': 'err.pin_not_on_this_till',
  // `net::BLOCKED_UPSTREAM`: a 403 that did not come from the Madar server.
  'blocked before reaching the Madar server (403 without a Madar answer)':
      'err.blocked_upstream',
  'no offline bundle cached — sign in online once first':
      'err.no_offline_bundle',
  'cart is empty': 'err.cart_empty',
  'no open shift': 'err.no_shift',
  // "Who's serving?" (`teller_pick::SOLD_BY_MISSING` / `SOLD_BY_NOT_ELIGIBLE`):
  // a branch that asks refuses a sale without someone who can ring sales.
  "pick who's serving before taking payment": 'err.sold_by_missing',
  "the person picked can't ring sales here": 'err.sold_by_not_eligible',
  'give every item a person before taking payment': 'err.serve_split_not_whole',
  'the tip amounts must add up to the tip': 'err.serve_split_tips',
  'the order changed: split it again': 'err.serve_split_changed',
  'no shift': 'err.no_shift',
  'held order is being edited on another till': 'err.held_elsewhere',
  'held order not found': 'err.parked_gone',
  'no such parked order': 'err.parked_gone',
  'that line is no longer in the cart': 'err.line_gone',
  'unknown payment method': 'err.unknown_payment',
  'payment method not available here': 'err.payment_method_unavailable',
  'scan a card or type a phone number': 'err.scan_or_phone',
  if (!kEdition) ...{
    'a reward can only be redeemed online': 'loyalty.reward_offline',
    'the birthday gift can only be used online': 'loyalty.gift_offline',
    // A line is a staff drink OR a reward, never both (the server refuses it).
    'a staff drink cannot also be taken as a reward': 'staff_pool.not_a_reward',
    // A combo is priced as a whole, and a deal already took its cut: neither
    // takes a reward or a staff drink on top (C7, C15).
    "Rewards can't be used inside a combo.": 'combo.reward',
    "This item is in a deal, so it can't also be a reward.": 'deal.reward',
    "A staff drink can't be part of a combo.": 'combo.staff_drink',
    'This item is in a deal. Remove the deal before making it a staff drink.':
        'deal.staff_drink',
    'no order to add points to': 'err.no_order_points',
    // Tap to identify (`tap::ANSWER_FIRST` / `ACCEPT_OFFLINE`): nothing is added
    // or rung up while a tap waits, and accepting one needs the server.
    "answer the customer's tap first": 'tap.answer_first',
    'accepting a tap needs a connection': 'tap.accept_offline',
  },
  // A past till or sale this device never held, asked for without a link.
  'this sale is not on this device yet — open it once online': _needsConnection,
  "this till's sales are not on this device yet": _needsConnection,
  'this till is not on this device yet': _needsConnection,
  // `payout_fix::NEEDS_CONNECTION`: a fix, a cancel or the history.
  'fixing a pay-out needs a connection': 'cash.fix.offline',
  'table is taken': 'err.table_taken',
  'both tables are empty': 'err.move_both_empty',
  'table needs clearing first': 'err.move_dirty',
  'table is held for a booking': 'err.move_booked',
  'pick two different tables': 'err.move_same',
  'this party already has a waiting transfer': 'err.transfer_waiting',
  'no printer configured for this device': 'printing.no_printer',
  'a note is required for cash movements': 'err.cash_note',
  'amount cannot be zero': 'err.amount_zero',
  'must be greater than zero': 'err.amount_zero',
  'amount is out of range': 'err.amount_range',
  'a refund is cash leaving a drawer; open a shift first':
      'history.refund_needs_shift',
  'a refund names a SYNCED sale; a queued one has no server id yet':
      'err.refund_queued',
  'required — an override with no reason is indistinguishable from a mistake':
      'till.opening_reason_required',
  "the drawer's last close is not known on this device yet":
      'till.opening_reason_required',
  'is required': 'err.required',
  'enter your PIN': 'err.enter_pin',
  'sign in first': 'err.not_signed_in',
  'no till': 'err.no_shift',
  'no open till': 'err.no_shift',
  'the open shift has no server id': 'err.no_shift',
  'cart line not found': 'err.line_gone',
  'unknown item': 'err.item_gone',
  'unknown discount': 'err.discount_gone',
  'this bill carries no discount': 'err.no_discount',
  'say why: a note is required when the reason is other': 'err.note_for_other',
  'say why the till was closed for someone else': 'err.force_close_reason',
  'pick who took the cash': 'err.who_took',
  'held orders are still open': 'err.held_open',
  'the floor changed — nothing was moved': 'err.floor_changed',
  'table is not in this branch': 'err.table_not_here',
  'transfer not found': 'err.transfer_gone',
  'the party asked for a different table': 'err.transfer_other_table',
  'table is not in the section the party asked for':
      'err.transfer_other_section',
  'that item is not on this sale': 'err.not_on_sale',
  "the sale's line has no server id": 'err.refund_queued',
  'removing the service charge needs the waive service charge permission':
      'err.waive_service',
  'no longer refused': 'err.review_gone',
  'no further status': 'err.last_status',
  'activate this screen with a code first': 'err.screen_not_set_up',
  'this screen was removed from the branch; set it up again':
      'err.screen_not_set_up',
};

/// The core's refusals with a value in them, as they are raised → the key that
/// says it. `{amount}`, `{legs}` and `{total}` are money: minor units there,
/// said with the shop's currency here.
const Map<String, String> coreDetailPatterns = {
  'a count of {count} is too large to record': 'err.count_too_large',
  '{amount} is too large to record': 'err.amount_too_large',
  'split payments ({legs}) must sum to the total ({total})': 'err.split_sum',
  'a payment of {amount} is less than nothing — check the split':
      'err.split_negative',
  'held order is already {status}': 'err.parked_done',
  'transfer is already {status}': 'err.transfer_gone',
  'table is taken by {name}': 'err.table_taken_by',
  'only {left} of {item} can still be refunded': 'giveback.line_gone',
  if (!kEdition)
    'points can only be added within {hours} hours of a sale':
        'err.points_late',
  '{refused} “{name}” on this device. Check the name, or sign in online once to refresh.':
      'err.no_such_name',
  '“{name}” hasn’t signed in online on this device yet — connect once to enable offline unlock.':
      'err.name_not_yet',
  "invalid id '{id}'": 'err.generic',
  'unknown status {status}': 'err.generic',
};

/// Refusals of a call made wrongly, or before the device was set up: nothing
/// a person did, and nothing they can put right by reading it.
const Set<String> coreInnerDetails = {
  'a correction names the movement it reverses',
  'a transfer needs a target section or table',
  'an act is named by a uuid',
  'bad branch id',
  'bad shift id',
  'empty push token',
  'mode must be kds, till, both, or off',
  'must be follow, always or never',
  'no LAN secret',
  'no LAN secret — sign in online once to fetch the bundle',
  'no bill to attach to',
  'no branch bound',
  'no order to attach to',
  'no organization selected',
  'no such spot view',
  'not a uuid',
  'resuming a held order needs no approval',
  'session branch is not a uuid',
  'session has no branch',
  'session has no org',
  'sign in before starting realtime',
  'sign in before starting the LAN relay',
  'the device was wiped meanwhile',
  'unexpected shape',
  'unknown capability',
  'unknown discount kind',
  'unknown queue act',
  'unknown table status',
  'who asked, and for what, must be named',
};

/// Coded refusals a till can receive → the key that words them in the app's
/// language. Used when the code survives (`Forbidden.resource`,
/// `Server.code`); [coreCodeSentences] covers the shapes where the core kept
/// only the server's English sentence. Pinned by `tests/i18n_call_sites.rs`.
const Map<String, String> coreCodeKeys = {
  'APPROVAL_ACT_REQUIRED': 'err.code.approval_act_required',
  'APPROVAL_NOT_VERIFIED': 'err.code.approval_not_verified',
  'APPROVER_CANNOT': 'err.code.approver_cannot',
  'CREDENTIAL_NOT_ON_DEVICE': 'err.code.credential_not_on_device',
  'DEVICE_CREDENTIAL_REQUIRED': 'err.code.device_credential_required',
  'DEVICE_HAS_CREDENTIAL': 'err.code.device_has_credential',
  'DEVICE_OTHER_BRANCH': 'err.code.device_other_branch',
  if (!kEdition) 'LOYALTY_SALE_REFUNDED': 'err.code.loyalty_sale_refunded',
  'REPLAY_AUTHOR_UNVERIFIED': 'err.code.replay_author_unverified',
  'REPLAY_WRONG_BRANCH': 'err.code.replay_wrong_branch',
  if (!kEdition) 'WASTE_VALUE_UNKNOWN': 'err.code.waste_value_unknown',
};

/// The same refusals by the English sentence the server sends (MadarRust),
/// for a 400 / 403 / 409 where the core drops the code (`net::status_to_error`
/// makes a coded 403 `api` + sentence, a 400 a `Validation`, a 409 a `Server`
/// whose code is the status text). A sentence not listed shows as written.
const Map<String, String> coreCodeSentences = {
  'Say which sale, bill, line or till this approval is for.':
      'err.code.approval_act_required',
  "A manager's approval has to be checked by the server. Ask for it again while online.":
      'err.code.approval_not_verified',
  'You cannot approve your own act. Ask another manager.':
      'err.code.approver_own_act',
  'This is over what this manager may approve.': 'err.code.approver_over_limit',
  'This person may not approve this here.': 'err.code.approver_cannot',
  'Sign in on the tablet itself, at its branch, to set up its key.':
      'err.code.credential_not_on_device',
  'Offline sign-in needs this till to be set up by a manager: a manager signs in on it once, or it is activated with a code.':
      'err.code.device_credential_required',
  'This tablet already has its key. To replace it, activate it again from the dashboard.':
      'err.code.device_has_credential',
  'This device belongs to another branch. Ask a manager to move it.':
      'err.code.device_other_branch',
  if (!kEdition)
    'That sale was refunded in full — it earns no points':
        'err.code.loyalty_sale_refunded',
  if (!kEdition) 'No member for that card': 'err.code.loyalty_no_member',
  'This was done under the name of someone who was not signed in on this till, so it was not applied.':
      'err.code.replay_author_unverified',
  'This was done at a branch this sign-in does not work at, so it was not applied.':
      'err.code.replay_wrong_branch',
  if (!kEdition)
    "The server cannot work out this waste's value. A manager has to approve it, online, for the value the till shows.":
        'err.code.waste_value_unknown',
};
