/// A manual journal entry: date, kind (manual or opening balance), memo and
/// editable lines (account, debit, credit, branch, optional supplier,
/// label), with live totals and "Out of balance by ...". Save draft always
/// (when the lines are complete); Post only when balanced and the caller
/// holds `accounting.entries.post`. Server refusals show in words.
///
/// Opened with [showManualEntryDialog]; null when closed without saving,
/// else the saved (or posted) entry.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Account,
        Branch,
        CreateJournalEntry,
        EntryKind,
        JournalEntry,
        JournalLineInput,
        PostJournalEntry,
        Supplier,
        UpdateJournalEntry;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../accounts/accounts_data.dart';
import '../shared/account_picker.dart';
import '../shared/accounting_data.dart' show accountingSettingsProvider;
import '../shared/accounting_format.dart' show dayBefore;
import 'entry_data.dart';
import 'manual_entry_logic.dart';

/// What the dialog holds.
class ManualEntryState {
  const ManualEntryState({
    required this.lines,
    required this.nextKey,
    this.date,
    this.kind = 'manual',
    this.memo = '',
    this.savedId,
    this.busy = false,
    this.error,
  });

  final String? date;
  final String kind;
  final String memo;
  final List<EntryLine> lines;
  final int nextKey;

  /// The draft this form already created (or was opened on).
  final String? savedId;
  final bool busy;
  final String? error;

  ManualEntryState copyWith({
    String? date,
    String? kind,
    String? memo,
    List<EntryLine>? lines,
    int? nextKey,
    String? savedId,
    bool? busy,
    String? error,
    bool clearError = false,
  }) => ManualEntryState(
    date: date ?? this.date,
    kind: kind ?? this.kind,
    memo: memo ?? this.memo,
    lines: lines ?? this.lines,
    nextKey: nextKey ?? this.nextKey,
    savedId: savedId ?? this.savedId,
    busy: busy ?? this.busy,
    error: clearError ? null : (error ?? this.error),
  );
}

typedef _Key = ({String openId, JournalEntry? entry});

/// The form of one opening.
final manualEntryProvider = NotifierProvider.autoDispose
    .family<ManualEntryCell, ManualEntryState, _Key>(ManualEntryCell.new);

class ManualEntryCell extends Notifier<ManualEntryState> {
  ManualEntryCell(this._key);

  final _Key _key;

  /// This opening's saves: the next entry, though the same, is another.
  final _keys = AttemptKeys();

  @override
  ManualEntryState build() {
    final e = _key.entry;
    if (e == null) {
      return ManualEntryState(
        date: ref.read(formatProvider).businessDate(),
        lines: [const EntryLine(key: 0), const EntryLine(key: 1)],
        nextKey: 2,
      );
    }
    return ManualEntryState(
      date: e.date,
      kind: e.kind.value == 'opening' ? 'opening' : 'manual',
      memo: e.memo ?? '',
      savedId: e.id,
      lines: [
        for (var i = 0; i < e.lines.length; i++)
          EntryLine(
            key: i,
            accountId: e.lines[i].accountId,
            debit: e.lines[i].debit > 0 ? e.lines[i].debit : null,
            credit: e.lines[i].credit > 0 ? e.lines[i].credit : null,
            branchId: e.lines[i].branchId,
            supplierId: e.lines[i].supplierId,
            label: e.lines[i].label ?? '',
          ),
      ],
      nextKey: e.lines.length,
    );
  }

  void setDate(String ymd) => state = state.copyWith(date: ymd);

  /// An opening entry sits the day before the books start ([startDate]).
  void setKind(String kind, {String? startDate}) => state = state.copyWith(
    kind: kind,
    date: kind == 'opening' && startDate != null
        ? dayBefore(startDate)
        : ref.read(formatProvider).businessDate(),
  );

  /// The opening's counterpart on [accountId], for the whole difference.
  void balanceOn(String accountId) => state = state.copyWith(
    lines: fillBalancingLine(state.lines, accountId, state.nextKey),
    nextKey: state.nextKey + 1,
  );

  void setMemo(String memo) => state = state.copyWith(memo: memo);

  void addLine() => state = state.copyWith(
    lines: [
      ...state.lines,
      EntryLine(key: state.nextKey),
    ],
    nextKey: state.nextKey + 1,
  );

  void removeLine(int key) => state = state.copyWith(
    lines: [
      for (final l in state.lines)
        if (l.key != key) l,
    ],
  );

  void changeLine(int key, EntryLine Function(EntryLine) change) =>
      state = state.copyWith(
        lines: [for (final l in state.lines) l.key == key ? change(l) : l],
      );

  /// Saves the entry as a draft, or posts it. The entry on success, null
  /// after a refusal (its words are in [ManualEntryState.error]).
  Future<JournalEntry?> submit({required bool post}) async {
    final s = state;
    final orgId = ref.read(orgIdProvider);
    final t = ref.read(tProvider);
    if (orgId == null || s.date == null) return null;
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    state = s.copyWith(busy: true, clearError: true);
    try {
      final inputs = [
        for (final l in sendable(s.lines))
          JournalLineInput(
            accountId: l.accountId!,
            debit: l.debitAmount > 0 ? l.debitAmount : null,
            credit: l.creditAmount > 0 ? l.creditAmount : null,
            branchId: l.branchId,
            supplierId: l.supplierId,
            label: l.label.trim().isEmpty ? null : l.label.trim(),
          ),
      ];
      final memo = s.memo.trim().isEmpty ? null : s.memo.trim();
      final JournalEntry out;
      final id = s.savedId;
      if (id == null) {
        final act = {
          'org': orgId,
          'date': s.date,
          'kind': s.kind,
          'memo': memo,
          'post': post,
          'lines': [
            for (final l in inputs)
              '${l.accountId}|${l.debit}|${l.credit}|${l.branchId}|'
                  '${l.supplierId}|${l.label}',
          ],
        };
        out = await api.createJournalEntry(
          orgId: orgId,
          body: CreateJournalEntry(
            date: s.date!,
            memo: memo,
            kind: EntryKind.fromJson(s.kind),
            lines: inputs,
            post: post,
            clientRef: _keys.keyFor(act),
          ),
        );
        _keys.settle(act);
      } else {
        final saved = await api.updateJournalEntry(
          id: id,
          // An emptied memo is sent as "" (stored as none): a memo left out
          // is kept as it was.
          body: UpdateJournalEntry(
            date: s.date,
            memo: s.memo.trim(),
            lines: inputs,
          ),
        );
        out = post
            ? await api.postJournalEntry(id: id, body: const PostJournalEntry())
            : saved;
      }
      bus.invalidate(accountingPathFamilies);
      state = state.copyWith(busy: false, savedId: out.id);
      return out;
    } on Object catch (e) {
      // A draft that was created before a later step failed stays ours, so
      // the next try updates it instead of making a second one.
      state = state.copyWith(busy: false, error: errorMessage(e, t));
      // Saved but not posted, or moved on by a colleague: show it as it is.
      if (state.savedId != null) bus.invalidate(accountingPathFamilies);
      return null;
    }
  }
}

/// Opens the dialog on a new entry, or on [entry] (a draft) to change it.
Future<JournalEntry?> showManualEntryDialog(
  BuildContext context, {
  JournalEntry? entry,
}) {
  final openId = newAttemptKey();
  return DashDialog.show<JournalEntry>(
    context,
    width: 920,
    builder: (_) => ManualEntryDialog(openId: openId, entry: entry),
  );
}

class ManualEntryDialog extends ConsumerWidget {
  const ManualEntryDialog({required this.openId, this.entry, super.key});

  final String openId;
  final JournalEntry? entry;

  Future<void> _submit(
    BuildContext context,
    WidgetRef ref,
    ManualEntryCell cell, {
    required bool post,
  }) async {
    final t = ref.read(tProvider);
    final out = await cell.submit(post: post);
    if (out == null || !context.mounted) return;
    DashToast.success(
      context,
      t(post ? 'accounting.entry.posted' : 'accounting.entry.draftSaved'),
    );
    Navigator.of(context).pop(out);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final key = (openId: openId, entry: entry);
    final s = ref.watch(manualEntryProvider(key));
    final cell = ref.read(manualEntryProvider(key).notifier);
    final orgId = ref.watch(orgIdProvider);
    final hasPostCap = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.accountingEntriesPost)),
    );
    final accounts = orgId == null
        ? null
        : ref
              .watch(accountsListProvider((orgId: orgId, archived: false)))
              .value;
    final branches = ref.watch(branchesProvider).value ?? const <Branch>[];
    final suppliers = orgId == null
        ? const <Supplier>[]
        : ref.watch(entrySuppliersProvider(orgId)).value ?? const <Supplier>[];

    final books = orgId == null
        ? null
        : ref.watch(accountingSettingsProvider(orgId)).value;
    final start = books?.startDate;
    final lock = books?.lockDate;
    final date = s.date;
    final opening = accounts
        ?.where((a) => a.isActive && a.subtype.value == 'opening_balance')
        .firstOrNull;

    final used = sendable(s.lines);
    final dr = totalDebit(used);
    final cr = totalCredit(used);
    final diff = dr - cr;
    final hasDate = s.date != null;
    final postOn = canPost(
      lines: s.lines,
      hasDate: hasDate,
      hasPostCap: hasPostCap,
      busy: s.busy,
    );
    final draftOn = canSaveDraft(
      lines: s.lines,
      hasDate: hasDate,
      busy: s.busy,
    );

    return DashDialog(
      title: t(
        s.savedId == null
            ? 'accounting.entry.newTitle'
            : 'accounting.entry.editTitle',
      ),
      description: t('accounting.entry.desc'),
      actions: DashDialogActions(
        label: t('accounting.entry.post'),
        busy: s.busy,
        onSave: postOn ? () => _submit(context, ref, cell, post: true) : null,
        second: DashButton(
          key: const ValueKey('entry-save-draft'),
          label: t('accounting.entry.saveDraft'),
          variant: DashButtonVariant.secondary,
          onPressed: draftOn
              ? () => _submit(context, ref, cell, post: false)
              : null,
        ),
      ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            Expanded(
              child: DashDateFormField(
                key: const ValueKey('entry-date'),
                label: t('accounting.common.date'),
                value: dashParseYmd(s.date),
                today: dashParseYmd(f.businessDate()),
                onChanged: (d) => cell.setDate(dashYmd(d)),
              ),
            ),
            Expanded(
              child: DashFormField<String>(
                label: t('accounting.entry.kind'),
                value: s.kind,
                builder: (context, invalid) => DashSegmentedControl<String>(
                  key: const ValueKey('entry-kind'),
                  semanticLabel: t('accounting.entry.kind'),
                  value: s.kind,
                  options: [
                    for (final k in manualKinds)
                      DashOption<String>(
                        value: k,
                        label: k == 'opening'
                            ? t('accounting.entry.openingBalance')
                            : t('accounting.entryKinds.$k'),
                      ),
                  ],
                  // What an entry is doesn't change once it is saved.
                  onChanged: s.savedId == null
                      ? (k) => cell.setKind(k, startDate: start)
                      : (_) {},
                ),
              ),
            ),
          ],
        ),
        if (date != null && lock != null && date.compareTo(lock) <= 0)
          Text(
            key: const ValueKey('entry-date-locked'),
            t(
              'errors.codes.ACC_DATE_LOCKED',
              args: {'lock_date': f.fmtDate(lock)},
            ),
            style: DashType.small.copyWith(color: c.danger),
          ),
        if (date != null &&
            start != null &&
            date.compareTo(start) < 0 &&
            !(s.kind == 'opening' && date == dayBefore(start)))
          Text(
            key: const ValueKey('entry-before-start'),
            t('errors.codes.ACC_BEFORE_START'),
            style: DashType.small.copyWith(color: c.danger),
          ),
        if (s.kind == 'opening') ...[
          Text(
            t('accounting.entry.openingExplain'),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashButton(
              key: const ValueKey('entry-fill-balancing'),
              label: t('accounting.entry.fillBalancing'),
              variant: DashButtonVariant.outline,
              onPressed: opening == null || imbalance(s.lines) == 0
                  ? null
                  : () => cell.balanceOn(opening.id),
            ),
          ),
        ],
        DashTextField(
          key: const ValueKey('entry-memo'),
          label: t('accounting.common.memo'),
          value: s.memo,
          onChanged: cell.setMemo,
        ),
        for (var i = 0; i < s.lines.length; i++)
          _LineEditor(
            key: ValueKey('entry-line-${s.lines[i].key}'),
            line: s.lines[i],
            accounts: accounts,
            branches: branches,
            suppliers: suppliers,
            canRemove: s.lines.length > 2,
            cell: cell,
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            key: const ValueKey('entry-add-line'),
            label: t('accounting.entry.addLine'),
            icon: 'plus',
            variant: DashButtonVariant.outline,
            onPressed: cell.addLine,
          ),
        ),
        _Totals(debit: dr, credit: cr, diff: diff),
        if (s.error != null)
          Text(
            s.error!,
            key: const ValueKey('entry-error'),
            style: DashType.body.copyWith(color: c.danger),
          ),
      ],
    );
  }
}

class _Totals extends ConsumerWidget {
  const _Totals({
    required this.debit,
    required this.credit,
    required this.diff,
  });

  final int debit;
  final int credit;
  final int diff;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    Widget figure(String key, String label, int amount) => Text(
      '$label: ${f.fmtMoney(amount)}',
      key: ValueKey(key),
      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
    );
    return Wrap(
      spacing: Space.xl,
      runSpacing: Space.xs,
      children: [
        figure('entry-total-debit', t('accounting.common.debit'), debit),
        figure('entry-total-credit', t('accounting.common.credit'), credit),
        if (diff != 0)
          Text(
            t(
              'accounting.entry.outOfBalance',
              args: {'amount': f.fmtMoney(diff.abs())},
            ),
            key: const ValueKey('entry-out-of-balance'),
            style: DashType.body.copyWith(color: c.danger),
          )
        else if (debit > 0)
          Text(
            t('accounting.entry.balanced'),
            key: const ValueKey('entry-balanced'),
            style: DashType.body.copyWith(color: c.success),
          ),
      ],
    );
  }
}

class _LineEditor extends ConsumerWidget {
  const _LineEditor({
    required this.line,
    required this.accounts,
    required this.branches,
    required this.suppliers,
    required this.canRemove,
    required this.cell,
    super.key,
  });

  final EntryLine line;
  final List<Account>? accounts;
  final List<Branch> branches;
  final List<Supplier> suppliers;
  final bool canRemove;
  final ManualEntryCell cell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final k = line.key;
    final account = accounts == null
        ? const DashSkeleton(height: Space.xxl)
        : AccountPicker(
            key: ValueKey('line-account-$k'),
            accounts: accounts!,
            value: line.accountId,
            onChanged: (a) => cell.changeLine(
              k,
              (l) => a == null
                  ? l.copyWith(clearAccount: true)
                  : l.copyWith(accountId: a.id),
            ),
          );
    final debit = DashMoneyField(
      key: ValueKey('line-debit-$k'),
      value: line.debit,
      allowEmpty: true,
      label: t('accounting.common.debit'),
      onChanged: (v) => cell.changeLine(k, (l) => setDebit(l, v)),
    );
    final credit = DashMoneyField(
      key: ValueKey('line-credit-$k'),
      value: line.credit,
      allowEmpty: true,
      label: t('accounting.common.credit'),
      onChanged: (v) => cell.changeLine(k, (l) => setCredit(l, v)),
    );
    final branch = DashSelectField<String>(
      key: ValueKey('line-branch-$k'),
      placeholder: t('accounting.common.branch'),
      value: line.branchId ?? '',
      options: [
        DashOption<String>(value: '', label: t('accounting.entry.noBranch')),
        for (final b in branches)
          DashOption<String>(value: b.id, label: b.name),
      ],
      onChanged: (v) => cell.changeLine(
        k,
        (l) =>
            v.isEmpty ? l.copyWith(clearBranch: true) : l.copyWith(branchId: v),
      ),
    );
    final supplier = DashSelectField<String>(
      key: ValueKey('line-supplier-$k'),
      placeholder: t('accounting.common.supplier'),
      searchable: true,
      searchPlaceholder: t('common.search'),
      value: line.supplierId ?? '',
      options: [
        DashOption<String>(value: '', label: t('accounting.entry.noSupplier')),
        for (final s in suppliers)
          DashOption<String>(value: s.id, label: s.name),
      ],
      onChanged: (v) => cell.changeLine(
        k,
        (l) => v.isEmpty
            ? l.copyWith(clearSupplier: true)
            : l.copyWith(supplierId: v),
      ),
    );
    final words = DashTextField(
      key: ValueKey('line-label-$k'),
      placeholder: t('accounting.entry.label'),
      value: line.label,
      onChanged: (v) => cell.changeLine(k, (l) => l.copyWith(label: v)),
    );
    final remove = DashIconButton(
      key: ValueKey('line-remove-$k'),
      icon: 'x',
      semanticLabel: t('accounting.entry.removeLine'),
      onPressed: canRemove ? () => cell.removeLine(k) : null,
    );
    Widget row(List<(int, Widget)> cells, [Widget? end]) => Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: Space.md,
      children: [
        for (final (flex, w) in cells) Expanded(flex: flex, child: w),
        ?end,
      ],
    );
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: box.maxWidth < Space.xxl * 18
              ? [
                  row([(1, account)], remove),
                  row([(1, debit), (1, credit)]),
                  row([(1, branch), (1, supplier)]),
                  words,
                ]
              : [
                  row([(2, account), (1, debit), (1, credit)], remove),
                  row([(1, branch), (1, supplier), (1, words)]),
                ],
        ),
      ),
    );
  }
}
