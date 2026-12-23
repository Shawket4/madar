/// Settings › Accounting › Account mapping as plain functions (web
/// `features/accounting/settings/mapping-lib.ts`): which role sits in which
/// group, how a row's reference reads, which accounts a row accepts, and the
/// rows a Save sends. No widgets and no generated models: subtypes and roles
/// travel as wire strings.
library;

/// The words function the logic needs: `t(key, args: ...)` and `exists`.
typedef Words = String Function(String key, {Map<String, Object?>? args});

// ── Mapping ─────────────────────────────────────────────────────────────

/// The role families the mapping is grouped by, in the order shown. A role
/// that is in none of them (a newer server) goes to `other`.
const List<({String key, List<String> roles})> mappingFamilies = [
  (
    key: 'salesTax',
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
  (key: 'payments', roles: ['tender']),
  (key: 'cash', roles: ['till_cash', 'safe_cash', 'cash_over_short']),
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
      'production_variance',
      'production_overhead',
    ],
  ),
  (
    key: 'suppliers',
    roles: ['ap', 'grni', 'ppv', 'vat_input', 'pay_method', 'expense'],
  ),
  (key: 'payouts', roles: ['payout', 'pay_in', 'employee_advances']),
  (key: 'other', roles: ['opening_balance', 'retained_earnings', 'rounding']),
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

  final order = [...mappingFamilies.map((f) => f.key).where(by.containsKey)];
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

/// The accounts a row may pick: active ones whose subtype is in [allowed]
/// (none listed = any);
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
      if (idOf(a) == keepId ||
          (activeOf(a) && (ok.isEmpty || ok.contains(subtypeOf(a)))))
        a,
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
/// labelled by the server; the whole-org row (`ref == ''`) says what it
/// covers.
String refDisplay({
  required String role,
  required String ref,
  required String refLabel,
  required bool Function(String key) exists,
  required Words t,
}) {
  if (ref.isEmpty) {
    return t(switch (role) {
      'till_cash' ||
      'safe_cash' ||
      'inventory' => 'accounting.common.allBranches',
      'expense' => 'accounting.mapping.noCategory',
      _ => 'accounting.mapping.refDefault',
    });
  }
  if (role == 'payout' && exists('tills.payoutType.$ref')) {
    return t('tills.payoutType.$ref');
  }
  if (role == 'pay_method' && exists('accounting.payMethods.$ref')) {
    return t('accounting.payMethods.$ref');
  }
  if (refLabel.isNotEmpty && exists(refLabel)) return t(refLabel);
  return refLabel.isNotEmpty ? refLabel : ref;
}
