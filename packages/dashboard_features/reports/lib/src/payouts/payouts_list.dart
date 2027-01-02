/// The Pay-outs tab's list (`payouts/rows`): every pay-out from the tills
/// opened in the period, newest first, filtered by type, by who recorded it,
/// by item and by words in the note.
///
/// - A pay-out a correction reversed is struck through with "Corrected": it
///   is in no total above.
/// - A pay-out handed to an employee as a Dawam expense advance says so.
/// - A pay-out with no type reads "Unspecified"; a stock purchase that names
///   no item "Not named".
/// - The filters live in the address: the export applies them to every row it
///   walks, so the file is every pay-out matching them, even when the list
///   itself was refused for the range.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import '../shared/report_labels.dart';
import 'payouts_lib.dart';

/// The list's filters (null = every one).
@immutable
class PayoutFilters {
  const PayoutFilters({this.type, this.teller, this.item, this.query = ''});

  /// The address's (`type`, `teller`, `item`, `q`).
  PayoutFilters.of(ReportQuery q)
    : this(
        type: q['type'],
        teller: q['teller'],
        item: q['item'],
        query: q['q'] ?? '',
      );

  Map<String, String?> get asQuery => {
    'type': type,
    'teller': teller,
    'item': item,
    'q': query,
  };

  /// A type, or [payoutUnspecified].
  final String? type;

  /// Who recorded it.
  final String? teller;

  /// An item id, or [payoutNoItem].
  final String? item;

  /// Words in the note.
  final String query;

  bool get any =>
      type != null || teller != null || item != null || query.isNotEmpty;

  PayoutFilters copyWith({
    String? Function()? type,
    String? Function()? teller,
    String? Function()? item,
    String? query,
  }) => PayoutFilters(
    type: type == null ? this.type : type(),
    teller: teller == null ? this.teller : teller(),
    item: item == null ? this.item : item(),
    query: query ?? this.query,
  );

  /// These filters without a teller or item [rows] (the scope's list, once
  /// answered) do not name: a new branch or period keeps only what it has
  /// (the web's `useDropUnknown`). The type and the note stay.
  PayoutFilters withoutStale(List<PayoutRow> rows) {
    final items = payoutItems(rows);
    final staleTeller = dashStale(teller, [
      for (final p in payoutTellers(rows)) p.id,
    ]);
    final staleItem = dashStale(item, [
      for (final i in items.items) i.id,
      if (items.unnamed) payoutNoItem,
    ]);
    if (!staleTeller && !staleItem) return this;
    return copyWith(
      teller: staleTeller ? () => null : null,
      item: staleItem ? () => null : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PayoutFilters &&
      other.type == type &&
      other.teller == teller &&
      other.item == item &&
      other.query == query;

  @override
  int get hashCode => Object.hash(type, teller, item, query);

  List<PayoutRow> apply(List<PayoutRow> rows) => filterPayoutRows(
    rows,
    type: type,
    teller: teller,
    item: item,
    query: query,
  );
}

/// A row's Item cell: the item's name; "Not named" for a stock purchase that
/// names none; "—" for any other type (it has no item).
String payoutItemText(Translator t, PayoutRow r) =>
    r.payoutItemName ??
    (r.payoutType == payoutStockPurchase ? t('tills.payoutItemNone') : '—');

/// Whether the rows say how each was paid: as on the web, once one of them was
/// not cash.
bool showsPaidBy(List<PayoutRow> rows) =>
    rows.any((r) => r.isCash == false && (r.method ?? '').isNotEmpty);

/// The pay-outs' columns, for the table and the file. [t] has the shop's own
/// words for its ways of paying ([paymentTProvider]).
List<ReportColumn<PayoutRow>> payoutColumns(
  Translator t,
  DashFormat f, {
  required bool showBranch,
  required bool showPaidBy,
}) {
  String yesNo(bool v) => v ? t('common.yes') : t('common.no');
  return [
    ReportColumn(
      'day',
      t('reports.payouts.col.businessDate'),
      (r) => r.businessDate,
      type: ExcelColumnType.date,
      fileOnly: true,
    ),
    ReportColumn(
      'when',
      t('reports.payouts.col.when'),
      (r) => r.createdAt,
      type: ExcelColumnType.dateTime,
      title: true,
      minWidth: 152,
    ),
    // The file always says the branch; the table only over all of them.
    ReportColumn(
      'branch',
      t.nBranch,
      (r) => r.branchName,
      fileOnly: !showBranch,
      minWidth: 112,
    ),
    ReportColumn(
      'teller',
      t('reports.payouts.col.recordedBy'),
      (r) => r.tellerName,
      minWidth: 128,
    ),
    ReportColumn(
      'type',
      t('reports.payouts.col.type'),
      (r) => payoutTypeLabel(t, r.payoutType),
      minWidth: 152,
      cell: (_, r) => _TypeCell(row: r),
    ),
    // The name; "Not named" for a stock purchase naming none; blank for a
    // type that has no item.
    ReportColumn(
      'item',
      t('reports.payouts.col.item'),
      (r) => switch (payoutItemText(t, r)) {
        '—' => null,
        final name => name,
      },
      minWidth: 128,
    ),
    ReportColumn(
      'note',
      t('reports.payouts.col.note'),
      (r) => r.note,
      minWidth: 160,
      flex: 2,
    ),
    if (showPaidBy)
      ReportColumn(
        'method',
        t('reports.payouts.col.method'),
        (r) =>
            paymentMethodLabel(t, r.isCash == true ? 'cash' : r.method ?? ''),
        minWidth: 112,
      ),
    ReportColumn(
      'amount',
      t('reports.payouts.col.amount'),
      (r) => r.amount,
      type: ExcelColumnType.money,
      minWidth: 152,
      cell: (_, r) => _Amount(row: r),
    ),
    ReportColumn(
      'corrected',
      t('reports.payouts.corrected'),
      (r) => yesNo(r.corrected),
      fileOnly: true,
    ),
    ReportColumn(
      'advance',
      t('reports.payouts.expenseAdvance'),
      (r) => yesNo(r.expenseAdvance),
      fileOnly: true,
    ),
  ];
}

/// Whether this row offers Fix: the server says so.
bool canFixPayout(PayoutRow r) =>
    r.canFixAmount == true || r.canFixLabels == true;

/// Paid several ways, it is a row for each: [rows] holds the others.
PayoutToFix payoutToFix(PayoutRow r, List<PayoutRow> rows) {
  final act = r.actId;
  final parts = <PayoutPart>[
    if (act != null)
      for (final p in rows)
        if (p.actId == act && !p.corrected)
          (
            method: p.isCash == true ? 'cash' : p.method ?? 'cash',
            amount: p.amount,
          ),
  ];
  return PayoutToFix(
    id: r.id,
    tillId: r.tillId,
    branchId: r.branchId,
    amount: act == null ? r.amount.abs() : payoutWhole(parts),
    actId: act,
    parts: parts,
    type: r.payoutType,
    itemId: r.payoutItemId,
    itemName: r.payoutItemName,
    note: r.note,
    canFixAmount: r.canFixAmount == true,
    canFixLabels: r.canFixLabels == true,
    edited: r.edited == true,
    tillOpen: r.tillOpen == true,
  );
}

/// Every pay-out in the period, newest first, filtered by type, by who
/// recorded it, by the item a stock purchase names, and by words in the note.
/// A pay-out that was fixed or cancelled stays listed, struck through and
/// marked, and is out of every total above. Fix shows on the rows this person
/// may fix.
class PayoutList extends ConsumerWidget {
  const PayoutList({
    required this.read,
    required this.filters,
    required this.onFilters,
    this.showBranch = true,
    super.key,
  });

  /// Every row of the period (the filters' options come from them).
  final ReportRows<PayoutRow> read;

  /// The Branch column: on All branches only.
  final bool showBranch;
  final PayoutFilters filters;
  final ValueChanged<PayoutFilters> onFilters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final fix = ref.watch(areaOpenersProvider.select((o) => o.payoutFix));
    final rows = read.rows;
    final shown = filters.apply(rows);
    final tellers = payoutTellers(rows);
    final items = payoutItems(rows);
    final types = orderPayoutTypes([
      ...payoutTypes,
      null,
      for (final r in rows) r.payoutType,
    ]);

    final toolbar = Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DashSearchInput(
          key: const ValueKey('payouts-search'),
          value: filters.query,
          placeholder: t('reports.payouts.searchNote'),
          width: 240,
          onChanged: (q) => onFilters(filters.copyWith(query: q)),
        ),
        DashFilterSelect<String>(
          key: const ValueKey('payouts-filter-type'),
          label: t('reports.payouts.col.type'),
          allLabel: t('reports.payouts.allTypes'),
          value: filters.type,
          options: [
            for (final ty in types)
              DashOption(
                value: payoutTypeKey(ty),
                label: payoutTypeLabel(t, ty),
              ),
          ],
          onChanged: (v) => onFilters(filters.copyWith(type: () => v)),
        ),
        if (tellers.length > 1 || filters.teller != null)
          DashFilterSelect<String>(
            key: const ValueKey('payouts-filter-teller'),
            label: t('reports.payouts.col.recordedBy'),
            allLabel: t('reports.payouts.allTellers'),
            searchable: tellers.length > 8,
            value: filters.teller,
            options: [
              for (final p in tellers) DashOption(value: p.id, label: p.name),
            ],
            onChanged: (v) => onFilters(filters.copyWith(teller: () => v)),
          ),
        if (items.items.isNotEmpty || items.unnamed || filters.item != null)
          DashFilterSelect<String>(
            key: const ValueKey('payouts-filter-item'),
            label: t('reports.payouts.col.item'),
            allLabel: t('reports.payouts.allItems'),
            searchable: items.items.length > 8,
            value: filters.item,
            options: [
              for (final i in items.items)
                DashOption(value: i.id, label: i.name),
              if (items.unnamed)
                DashOption(
                  value: payoutNoItem,
                  label: t('tills.payoutItemNone'),
                ),
            ],
            onChanged: (v) => onFilters(filters.copyWith(item: () => v)),
          ),
        if (filters.any)
          DashButton(
            key: const ValueKey('payouts-filter-clear'),
            label: t('common.clearAll'),
            variant: DashButtonVariant.ghost,
            size: DashButtonSize.compact,
            onPressed: () => onFilters(const PayoutFilters()),
          ),
      ],
    );

    return DashDataTable<PayoutRow>(
      key: const ValueKey('payouts-table'),
      framed: false,
      toolbarPadding: tableToolbarPadding(context),
      toolbar: toolbar,
      columns: tableColumns(
        f,
        payoutColumns(
          ref.watch(paymentTProvider),
          f,
          showBranch: showBranch,
          showPaidBy: showsPaidBy(rows),
        ),
        rowKey: (r) => r.id,
      ),
      rows: shown,
      rowKey: (r) => r.id,
      rowActionsWidth: DashMetrics.target * 2,
      rowActions: fix == null || !rows.any(canFixPayout)
          ? null
          : (context, r) => canFixPayout(r)
                ? DashButton(
                    key: ValueKey('payout-fix-${r.id}'),
                    label: t('tills.fix.open'),
                    variant: DashButtonVariant.outline,
                    size: DashButtonSize.compact,
                    onPressed: () =>
                        unawaited(fix(context, payoutToFix(r, rows))),
                  )
                : const SizedBox.shrink(),
      loading: read.loading,
      errorMessage: read.errorText(t),
      onRetry: read.onRetry,
      retrying: read.retrying,
      empty: DashEmptyState(
        framed: false,
        title: filters.any && rows.isNotEmpty
            ? t('reports.payouts.noMatch')
            : t('reports.payouts.empty'),
      ),
    );
  }
}

class _TypeCell extends ConsumerWidget {
  const _TypeCell({required this.row});

  final PayoutRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          payoutTypeLabel(t, row.payoutType),
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: row.payoutType == null ? c.textSecondary : c.textPrimary,
          ),
        ),
        if (row.expenseAdvance)
          DashBadge(t('reports.payouts.expenseAdvance'), outline: true),
      ],
    );
  }
}

/// A pay-out's amount; a corrected one struck through with "Corrected",
/// and said so to a screen reader (it is in no total).
class _Amount extends ConsumerWidget {
  const _Amount({required this.row});

  final PayoutRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final money = f.fmtMoney(row.amount);
    final figure = Text(
      dashFigure(money),
      maxLines: 1,
      softWrap: false,
      style: row.corrected
          ? TextStyle(
              color: c.textSecondary,
              decoration: TextDecoration.lineThrough,
              decorationColor: c.textSecondary,
            )
          : null,
    );
    if (!row.corrected) return figure;
    final cancelled = row.cancelled == true;
    final word = cancelled
        ? t('reports.payouts.cancelled')
        : t('reports.payouts.corrected');
    return Semantics(
      label: '$word $money',
      excludeSemantics: true,
      child: Wrap(
        spacing: Space.sm,
        runSpacing: Space.xs,
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DashStatusPill(
            small: true,
            label: word,
            tone: cancelled ? DashTone.danger : DashTone.neutral,
          ),
          figure,
        ],
      ),
    );
  }
}
