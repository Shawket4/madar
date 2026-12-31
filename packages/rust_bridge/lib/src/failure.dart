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
      // Keep the FIELD in the message: bare details read as "is required"
      // with no subject. The natives show the raw Display ("invalid:
      // password: is required"); we prettify instead ("password is
      // required" — underscores spaced).
      MadarError_Validation(:final field, :final detail) => _or(
        field.trim().isEmpty || coreDetailKeys.containsKey(detail)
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
      MadarError_Internal(:final detail) => _or(detail),
    };
  }

  /// A refusal code (`PIN_WRONG_BRANCH`), as opposed to a resource name
  /// (`orders`) whose `action` is a verb, not a sentence.
  static final _coded = RegExp(r'^[A-Z][A-Z0-9_]+$');

  String _or(String detail) {
    if (detail.trim().isEmpty) return tr(key: 'err.generic');
    final key = coreDetailKeys[detail] ?? _sentenceKey(detail);
    return key == null ? detail : tr(key: key);
  }

  /// The key for a server sentence in [coreCodeSentences], whatever kind
  /// prefix (`Conflict: `…) the server put in front of it.
  static String? _sentenceKey(String text) =>
      coreCodeSentences[text.trim().replaceFirst(
        RegExp('^(?:Unauthorized|Forbidden|Not found|Bad request|Conflict): '),
        '',
      )];
}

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
