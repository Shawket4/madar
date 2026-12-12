/// What a till pay-out was FOR (owner, 2026-12-12; MadarRust
/// `till_cash_movements.payout_type`, the API's `PayoutType`): a LABEL for
/// the Pay-outs report and a shift's movement list. No figure reads it: the
/// drawer, the Tills report, P&L, COGS and stock read the amount and `kind`
/// only. A pay-out with no type reads "Unspecified": every pay-out recorded
/// before the types, and any till or dashboard that does not send one.
///
/// The words are the web's (`tills.payoutType.<type>`,
/// `tills.payoutType.unspecified`), in the synced core table.
library;

import '../i18n/i18n_providers.dart' show Translator;

/// The five types, in the order every surface lists them.
const List<String> payoutTypes = [
  'expense',
  'stock_purchase',
  'owner_withdrawal',
  'staff_payment',
  'bank_deposit',
];

/// The only type that may name an inventory item (`payout_item_id`).
const String payoutStockPurchase = 'stock_purchase';

/// A pay-out with no type, as a filter value or a map key (never sent).
const String payoutUnspecified = 'unspecified';

/// [type] as a key: the type itself, or [payoutUnspecified] for none.
String payoutTypeKey(String? type) => type ?? payoutUnspecified;

/// The words for [type]: the five types, "Unspecified" for none. A type a
/// newer server adds reads as sent rather than as a wrong word.
String payoutTypeLabel(Translator t, String? type) {
  if (type == null || type == payoutUnspecified) {
    return t('tills.payoutType.unspecified');
  }
  final key = 'tills.payoutType.$type';
  return t.exists(key) ? t(key) : type;
}

/// [types] in the page's order (the web's `PAYOUT_TYPE_KEYS`): the five
/// types, Unspecified (null), then any word a newer server sent
/// (alphabetically).
List<String?> orderPayoutTypes(Iterable<String?> types) {
  final seen = types.toSet();
  final extra = [
    for (final t in seen)
      if (t != null && !payoutTypes.contains(t)) t,
  ]..sort();
  return [
    for (final t in payoutTypes)
      if (seen.contains(t)) t,
    if (seen.contains(null)) null,
    ...extra,
  ];
}
