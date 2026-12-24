/// The manual entry form as plain functions: one side per line, live totals,
/// the balance check and when Save and Post are on. Amounts are integer
/// piastres; nothing here touches a float.
library;

/// One line of the entry being typed.
class EntryLine {
  const EntryLine({
    required this.key,
    this.accountId,
    this.debit,
    this.credit,
    this.branchId,
    this.supplierId,
    this.label = '',
  });

  /// Stable across rebuilds (the widgets' keys), never sent.
  final int key;
  final String? accountId;
  final int? debit;
  final int? credit;
  final String? branchId;
  final String? supplierId;
  final String label;

  EntryLine copyWith({
    String? accountId,
    bool clearAccount = false,
    int? debit,
    bool clearDebit = false,
    int? credit,
    bool clearCredit = false,
    String? branchId,
    bool clearBranch = false,
    String? supplierId,
    bool clearSupplier = false,
    String? label,
  }) => EntryLine(
    key: key,
    accountId: clearAccount ? null : (accountId ?? this.accountId),
    debit: clearDebit ? null : (debit ?? this.debit),
    credit: clearCredit ? null : (credit ?? this.credit),
    branchId: clearBranch ? null : (branchId ?? this.branchId),
    supplierId: clearSupplier ? null : (supplierId ?? this.supplierId),
    label: label ?? this.label,
  );

  int get debitAmount => debit ?? 0;
  int get creditAmount => credit ?? 0;

  /// Nothing typed at all: such a line is dropped when saving.
  bool get isBlank =>
      accountId == null &&
      debitAmount == 0 &&
      creditAmount == 0 &&
      label.trim().isEmpty;

  /// An account and an amount on exactly one side.
  bool get isComplete =>
      accountId != null &&
      ((debitAmount > 0) != (creditAmount > 0)) &&
      debitAmount >= 0 &&
      creditAmount >= 0;
}

/// Typing a debit clears the credit (a line is one side or the other). An
/// emptied field leaves the other side as it was.
EntryLine setDebit(EntryLine line, int? value) {
  final v = value == null || value <= 0 ? null : value;
  return v == null
      ? line.copyWith(clearDebit: true)
      : line.copyWith(debit: v, clearCredit: true);
}

/// Typing a credit clears the debit.
EntryLine setCredit(EntryLine line, int? value) {
  final v = value == null || value <= 0 ? null : value;
  return v == null
      ? line.copyWith(clearCredit: true)
      : line.copyWith(credit: v, clearDebit: true);
}

int totalDebit(Iterable<EntryLine> lines) =>
    lines.fold(0, (s, l) => s + l.debitAmount);

int totalCredit(Iterable<EntryLine> lines) =>
    lines.fold(0, (s, l) => s + l.creditAmount);

/// Debit minus credit: positive when the debits are ahead.
int imbalance(Iterable<EntryLine> lines) =>
    totalDebit(lines) - totalCredit(lines);

/// The lines that will be sent: the blank ones dropped.
List<EntryLine> sendable(Iterable<EntryLine> lines) => [
  for (final l in lines)
    if (!l.isBlank) l,
];

/// Every typed line is complete and there are at least [min] of them.
bool linesReady(Iterable<EntryLine> lines, {int min = 2}) {
  final s = sendable(lines);
  return s.length >= min && s.every((l) => l.isComplete);
}

/// Balanced and worth posting: two or more complete lines, Σ debit = Σ
/// credit, more than zero.
bool isBalanced(Iterable<EntryLine> lines) =>
    linesReady(lines) &&
    imbalance(sendable(lines)) == 0 &&
    totalDebit(sendable(lines)) > 0;

/// Post is on only when the entry balances, the date is picked and the
/// caller holds `accounting.entries.post`.
bool canPost({
  required Iterable<EntryLine> lines,
  required bool hasDate,
  required bool hasPostCap,
  bool busy = false,
}) => hasPostCap && hasDate && !busy && isBalanced(lines);

/// Save draft is on when the date is picked and every typed line is
/// complete (a draft need not balance).
bool canSaveDraft({
  required Iterable<EntryLine> lines,
  required bool hasDate,
  bool busy = false,
}) => hasDate && !busy && linesReady(lines, min: 1);

/// Puts the entry's difference on [accountId] (the opening-balance equity
/// account): an existing line on that account takes it, else the first blank
/// line, else a new one keyed [nextKey]. When the other lines balance without
/// it, the account's own lines are emptied. Only one line on the account is
/// ever left.
List<EntryLine> fillBalancingLine(
  List<EntryLine> lines,
  String accountId,
  int nextKey,
) {
  final gap = imbalance(lines.where((l) => l.accountId != accountId));
  EntryLine fill(EntryLine l) {
    final on = l.copyWith(accountId: accountId);
    return gap < 0 ? setDebit(on, -gap) : setCredit(on, gap);
  }

  var at = lines.indexWhere((l) => l.accountId == accountId);
  if (at < 0 && gap == 0) return lines;
  if (at < 0) at = lines.indexWhere((l) => l.isBlank);
  if (at < 0) return [...lines, fill(EntryLine(key: nextKey))];
  return [
    for (final (i, l) in lines.indexed)
      if (i == at && gap != 0)
        fill(l)
      else if (l.accountId == accountId)
        EntryLine(key: l.key)
      else
        l,
  ];
}

/// The server's `kind` word for the two kinds this dialog writes.
const List<String> manualKinds = ['manual', 'opening'];
