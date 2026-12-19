/// Settings > Accounting as plain functions: the role families of the
/// mapping, which accounts a row may pick, the rows a Save sends, the
/// unposted reasons in words, and what the Books card changes. No widgets
/// and no generated models: subtypes and roles travel as wire strings.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A form's state as a hand-written notifier (no `setState`).
class SettingsCell<T> extends Notifier<T> {
  SettingsCell(this._init);

  final T Function() _init;

  @override
  T build() => _init();

  void set(T value) => state = value;

  void update(T Function(T current) change) => state = change(state);
}

/// The words function the logic needs: `t(key, args: ...)` and `exists`.
typedef Words = String Function(String key, {Map<String, Object?>? args});

// ── Mapping ─────────────────────────────────────────────────────────────

/// The role families the mapping is grouped by, in the order shown. A role
/// that is in none of them (a newer server) goes to `other`.
const List<({String key, List<String> roles})> mappingFamilies = [
  (
    key: 'cash',
    roles: [
      'tender',
      'till_cash',
      'safe_cash',
      'pay_method',
      'payout',
      'pay_in',
      'employee_advances',
      'cash_over_short',
    ],
  ),
  (
    key: 'sales',
    roles: [
      'sales',
      'service_charge',
      'delivery_fees',
      'discounts',
      'refunds',
      'vat_output',
      'tips_payable',
    ],
  ),
  (
    key: 'stock',
    roles: [
      'inventory',
      'goods_in_transit',
      'cogs',
      'waste',
      'staff_meals',
      'stock_count_diff',
      'stock_valuation_diff',
      'transfer_differences',
      'ppv',
      'production_variance',
      'production_overhead',
    ],
  ),
  (key: 'purchasing', roles: ['vat_input', 'grni', 'ap', 'expense']),
  (
    key: 'equity',
    roles: ['opening_balance', 'retained_earnings', 'rounding'],
  ),
];

/// The family key of [role] (`other` when none lists it).
String familyOfRole(String role) {
  for (final f in mappingFamilies) {
    if (f.roles.contains(role)) return f.key;
  }
  return 'other';
}

/// [rows] grouped by family in the order above; inside a family the roles
/// keep the order of the list, and the refs of one role keep the server's.
List<({String family, List<T> rows})> groupMappingRows<T>(
  Iterable<T> rows,
  String Function(T) roleOf,
) {
  final by = <String, List<T>>{};
  for (final r in rows) {
    (by[familyOfRole(roleOf(r))] ??= []).add(r);
  }
  int rank(String role) {
    for (final f in mappingFamilies) {
      final i = f.roles.indexOf(role);
      if (i >= 0) return i;
    }
    return 1 << 20;
  }

  final order = [
    ...mappingFamilies.map((f) => f.key).where(by.containsKey),
    if (by.containsKey('other')) 'other',
  ];
  return [
    for (final k in order)
      (
        family: k,
        // A stable sort: List.sort is not, so rank + original position.
        rows: _stableByRole(by[k]!, roleOf, rank),
      ),
  ];
}

List<T> _stableByRole<T>(
  List<T> rows,
  String Function(T) roleOf,
  int Function(String) rank,
) {
  final indexed = [for (var i = 0; i < rows.length; i++) (i, rows[i])];
  indexed.sort((a, b) {
    final c = rank(roleOf(a.$2)).compareTo(rank(roleOf(b.$2)));
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// The key of one mapping row in the edits map and in jumps.
String mappingKey(String role, String ref) => '$role|$ref';

/// The accounts a row may pick: active ones whose subtype is in [allowed];
/// the account already chosen ([keepId]) stays in the list even when it is
/// archived or no longer allowed, so the screen never lies about it.
List<T> allowedAccounts<T>(
  Iterable<T> accounts, {
  required Iterable<String> allowed,
  required String Function(T) subtypeOf,
  required bool Function(T) activeOf,
  required String Function(T) idOf,
  String? keepId,
}) {
  final ok = allowed.toSet();
  return [
    for (final a in accounts)
      if (idOf(a) == keepId || (activeOf(a) && ok.contains(subtypeOf(a)))) a,
  ];
}

/// A mapping row's value as the select holds it: the account id, or `''`
/// for "use the default".
String mappingValue(String? accountId, String? edited) =>
    edited ?? accountId ?? '';

/// The rows a Save sends: only those whose value differs from the server's,
/// `accountId` null where the person went back to the default.
List<({String role, String ref, String? accountId})> changedMappings<T>(
  Iterable<T> rows, {
  required String Function(T) roleOf,
  required String Function(T) refOf,
  required String? Function(T) accountIdOf,
  required Map<String, String> edits,
}) => [
  for (final r in rows)
    if (edits.containsKey(mappingKey(roleOf(r), refOf(r))) &&
        edits[mappingKey(roleOf(r), refOf(r))] != (accountIdOf(r) ?? ''))
      (
        role: roleOf(r),
        ref: refOf(r),
        accountId: edits[mappingKey(roleOf(r), refOf(r))]!.isEmpty
            ? null
            : edits[mappingKey(roleOf(r), refOf(r))],
      ),
];

/// A row's reference as words: the payout types and supplier payment
/// methods have words of their own; a branch or a payment method comes
/// labelled by the server; the whole-org row (`ref == ''`) has none.
String refDisplay({
  required String role,
  required String ref,
  required String refLabel,
  required bool Function(String key) exists,
  required Words t,
}) {
  if (ref.isEmpty) return '';
  if (role == 'payout' && exists('tills.payoutType.$ref')) {
    return t('tills.payoutType.$ref');
  }
  if (role == 'pay_method' && exists('accounting.payMethods.$ref')) {
    return t('accounting.payMethods.$ref');
  }
  if (refLabel.isNotEmpty && exists(refLabel)) return t(refLabel);
  return refLabel.isNotEmpty ? refLabel : ref;
}

// ── Not posted ───────────────────────────────────────────────────────────

/// A not-posted reason in words, and the mapping row it points at (when it
/// names one).
typedef UnpostedWords = ({String text, String? targetKey});

/// [code] is the server's `reason_code`, [vars] its `reason_vars`.
/// `ACC_MAPPING_MISSING` names the unmapped role and ref and points at that
/// mapping row; [refLabelOf] turns a ref into its words (a branch's name).
UnpostedWords unpostedReason(
  String code,
  Map<String, Object?> vars, {
  required Words t,
  required bool Function(String key) exists,
  String Function(String role, String ref)? refLabelOf,
}) {
  final role = vars['role'] is String ? vars['role']! as String : null;
  final ref = vars['ref'] is String ? vars['ref']! as String : '';
  final target = role == null ? null : mappingKey(role, ref);
  String what() {
    if (role == null) return '';
    final r = refLabelOf?.call(role, ref) ?? ref;
    final roleWord = t('accounting.roles.$role');
    return r.isEmpty ? roleWord : '$roleWord · $r';
  }

  switch (code) {
    case 'ACC_MAPPING_MISSING':
      return (
        text: role == null
            ? t('errors.codes.ACC_MAPPING_MISSING')
            : t('accounting.unposted.mappingMissing', args: {'what': what()}),
        targetKey: target,
      );
    case 'ACC_ACCOUNT_ARCHIVED':
      return (
        text: role == null
            ? t('errors.codes.ACC_ACCOUNT_ARCHIVED')
            : t('accounting.unposted.accountArchived', args: {'what': what()}),
        targetKey: target,
      );
    default:
      return (
        text: exists('errors.codes.$code')
            ? t('errors.codes.$code', args: vars)
            : t('accounting.unposted.unknown'),
        targetKey: null,
      );
  }
}

// ── Books ───────────────────────────────────────────────────────────────

/// What the person changed on the Books card; null = leave as it is.
class BooksEdits {
  const BooksEdits({
    this.start,
    this.lock,
    this.lockCleared = false,
    this.fiscalMonth,
    this.busy = false,
  });

  /// `YYYY-MM-DD`.
  final String? start;
  final String? lock;
  final bool lockCleared;
  final int? fiscalMonth;
  final bool busy;

  BooksEdits copyWith({
    String? start,
    String? lock,
    bool? lockCleared,
    int? fiscalMonth,
    bool? busy,
  }) => BooksEdits(
    start: start ?? this.start,
    lock: lock ?? this.lock,
    lockCleared: lockCleared ?? this.lockCleared,
    fiscalMonth: fiscalMonth ?? this.fiscalMonth,
    busy: busy ?? this.busy,
  );

  /// The lock date picked (so no longer cleared).
  BooksEdits withLock(String ymd) => BooksEdits(
    start: start,
    lock: ymd,
    fiscalMonth: fiscalMonth,
    busy: busy,
  );

  /// The lock date cleared (send `null`).
  BooksEdits withLockCleared() => BooksEdits(
    start: start,
    lockCleared: true,
    fiscalMonth: fiscalMonth,
    busy: busy,
  );
}

/// The three parts of a change, each only when it differs from the server.
typedef BooksChange = ({
  String? start,
  String? lock,
  bool clearLock,
  int? fiscalMonth,
});

BooksChange booksChange(
  BooksEdits e, {
  required String? serverStart,
  required String? serverLock,
  required int serverFiscalMonth,
}) => (
  start: e.start != null && e.start != serverStart ? e.start : null,
  lock: !e.lockCleared && e.lock != null && e.lock != serverLock
      ? e.lock
      : null,
  clearLock: e.lockCleared && serverLock != null,
  fiscalMonth: e.fiscalMonth != null && e.fiscalMonth != serverFiscalMonth
      ? e.fiscalMonth
      : null,
);

bool hasBooksChange(BooksChange c) =>
    c.start != null || c.lock != null || c.clearLock || c.fiscalMonth != null;

/// The start date picked and in the right shape (the first save).
bool validYmd(String? s) => s != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s);
