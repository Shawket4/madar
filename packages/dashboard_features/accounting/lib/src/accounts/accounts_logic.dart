/// The chart of accounts, as plain functions (no widgets, no generated
/// models): grouping by type in code order, the delete rules and the form
/// checks. Types and subtypes travel as their wire strings.
library;

/// The five account types in the order the chart reads.
const List<String> accountTypeOrder = [
  'asset',
  'liability',
  'equity',
  'income',
  'expense',
];

/// Subtypes by type (the contract's CHECK lists, section D).
const Map<String, List<String>> subtypesByType = {
  'asset': [
    'cash',
    'bank',
    'clearing',
    'receivable',
    'inventory',
    'vat_input',
    'current_asset',
    'fixed_asset',
  ],
  'liability': [
    'payable',
    'grni',
    'vat_output',
    'current_liability',
    'long_term_liability',
  ],
  'equity': ['equity', 'retained_earnings', 'opening_balance'],
  'income': ['sales', 'contra_sales', 'other_income'],
  'expense': ['cost_of_sales', 'operating_expense', 'other_expense'],
};

/// The type a subtype belongs to; null for a word this build does not know.
String? typeOfSubtype(String subtype) {
  for (final e in subtypesByType.entries) {
    if (e.value.contains(subtype)) return e.key;
  }
  return null;
}

/// [items] grouped by type in [accountTypeOrder] (a type with none is left
/// out; an unknown type goes last), each group sorted by code. Codes sort
/// as text (`1110` < `1120` < `2110`), the way a chart prints.
List<({String type, List<T> items})> groupByType<T>(
  Iterable<T> items, {
  required String Function(T) typeOf,
  required String Function(T) codeOf,
}) {
  final by = <String, List<T>>{};
  for (final i in items) {
    (by[typeOf(i)] ??= []).add(i);
  }
  final order = [
    ...accountTypeOrder.where(by.containsKey),
    ...by.keys.where((k) => !accountTypeOrder.contains(k)),
  ];
  return [
    for (final type in order)
      (
        type: type,
        items: by[type]!..sort((a, b) => codeOf(a).compareTo(codeOf(b))),
      ),
  ];
}

/// Why an account cannot be deleted, as the server's code: used first, then
/// mapped; null when it can go.
String? deleteBlocker({required bool used, required List<String> mappedRoles}) {
  if (used) return 'ACC_ACCOUNT_USED';
  if (mappedRoles.isNotEmpty) return 'ACC_ACCOUNT_MAPPED';
  return null;
}

/// Why an account cannot be archived: a mapped account first (the server
/// refuses `ACC_ACCOUNT_MAPPED`); null when it can be.
String? archiveBlocker({required List<String> mappedRoles}) =>
    mappedRoles.isNotEmpty ? 'ACC_ACCOUNT_MAPPED' : null;

/// The account form's inputs.
class AccountForm {
  const AccountForm({
    this.code = '',
    this.nameEn = '',
    this.nameAr = '',
    this.subtype,
    this.busy = false,
  });

  final String code;
  final String nameEn;
  final String nameAr;

  /// The subtype's wire string.
  final String? subtype;
  final bool busy;

  AccountForm copyWith({
    String? code,
    String? nameEn,
    String? nameAr,
    String? subtype,
    bool? busy,
  }) => AccountForm(
    code: code ?? this.code,
    nameEn: nameEn ?? this.nameEn,
    nameAr: nameAr ?? this.nameAr,
    subtype: subtype ?? this.subtype,
    busy: busy ?? this.busy,
  );

  /// Code, both names and a subtype that is one of ours.
  bool get valid =>
      code.trim().isNotEmpty &&
      nameEn.trim().isNotEmpty &&
      nameAr.trim().isNotEmpty &&
      subtype != null &&
      typeOfSubtype(subtype!) != null;
}

/// The signed balance as the page shows it: the server already signs it by
/// the account's normal side, so this only says whether it is "against" it.
bool balanceIsAbnormal(int balance) => balance < 0;
