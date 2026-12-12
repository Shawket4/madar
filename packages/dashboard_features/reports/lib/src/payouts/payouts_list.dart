/// The Pay-outs page's list (`payouts/rows`): every pay-out from the tills
/// opened in the period, newest first, filtered by type, by who recorded it,
/// by item and by words in the note.
///
/// - A pay-out a correction reversed is struck through with "Corrected": it
///   is in no total above.
/// - A pay-out handed to an employee as a Dawam expense advance says so.
/// - A pay-out with no type reads "Unspecified"; a stock purchase that names
///   no item "Not named".
/// - The filters live on the page: the export applies them to every row it
///   walks, so the file is every pay-out matching them, even when the list
///   itself was refused for the range.
/// - Columns as the web's: When, Branch (All branches only), Recorded by,
///   Type, Item, Note, Amount.
library;

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'payouts_lib.dart';

/// The key of one cell (`payout:<id>:<column id>`), for tests.
ValueKey<String> payoutCellKey(String id, String column) =>
    ValueKey('payout:$id:$column');

/// The list's filters (null = every one).
@immutable
class PayoutFilters {
  const PayoutFilters({this.type, this.teller, this.item, this.query = ''});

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

class PayoutList extends ConsumerWidget {
  const PayoutList({
    required this.rows,
    required this.filters,
    required this.onFilters,
    this.showBranch = true,
    this.loading = false,
    this.error,
    this.onRetry,
    this.retrying = false,
    super.key,
  });

  /// Every row of the period (the filters' options come from them).
  final List<PayoutRow> rows;

  /// The Branch column: on All branches only.
  final bool showBranch;
  final PayoutFilters filters;
  final ValueChanged<PayoutFilters> onFilters;
  final bool loading;

  /// The failure in words.
  final String? error;

  /// Null when retrying cannot help (a refused range).
  final VoidCallback? onRetry;
  final bool retrying;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final shown = filters.apply(rows);
    final tellers = payoutTellers(rows);
    final items = payoutItems(rows);
    final types = orderPayoutTypes([
      ...payoutTypes,
      null,
      for (final r in rows) r.payoutType,
    ]);

    Widget plain(PayoutRow r, String id, String text, {bool muted = false}) =>
        KeyedSubtree(
          key: payoutCellKey(r.id, id),
          child: MadarClippedText(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: muted ? TextStyle(color: c.textSecondary) : null,
          ),
        );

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
        if (items.items.isNotEmpty || filters.item != null)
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
      toolbarPadding: const EdgeInsets.only(bottom: Space.md),
      toolbar: toolbar,
      columns: [
        DashColumn<PayoutRow>(
          id: 'when',
          label: t('reports.payouts.col.when'),
          minWidth: 152,
          phone: DashPhoneRole.title,
          text: (r) => f.fmtDateTime(r.createdAt),
          sortValue: (r) => isoString(r.createdAt),
          cell: (context, r) => plain(r, 'when', f.fmtDateTime(r.createdAt)),
        ),
        if (showBranch)
          DashColumn<PayoutRow>(
            id: 'branch',
            label: t('reports.payouts.col.branch'),
            minWidth: 112,
            text: (r) => r.branchName,
            cell: (context, r) => plain(r, 'branch', r.branchName),
          ),
        DashColumn<PayoutRow>(
          id: 'teller',
          label: t('reports.payouts.col.recordedBy'),
          minWidth: 128,
          text: (r) => r.tellerName,
          cell: (context, r) => plain(r, 'teller', r.tellerName),
        ),
        DashColumn<PayoutRow>(
          id: 'type',
          label: t('reports.payouts.col.type'),
          minWidth: 152,
          text: (r) => payoutTypeLabel(t, r.payoutType),
          cell: (context, r) => KeyedSubtree(
            key: payoutCellKey(r.id, 'type'),
            child: Wrap(
              spacing: Space.sm,
              runSpacing: Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  payoutTypeLabel(t, r.payoutType),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    color: r.payoutType == null
                        ? c.textSecondary
                        : c.textPrimary,
                  ),
                ),
                if (r.expenseAdvance)
                  DashBadge(t('reports.payouts.expenseAdvance'), outline: true),
              ],
            ),
          ),
        ),
        DashColumn<PayoutRow>(
          id: 'item',
          label: t('reports.payouts.col.item'),
          minWidth: 128,
          text: (r) => payoutItemText(t, r),
          cell: (context, r) => plain(
            r,
            'item',
            payoutItemText(t, r),
            muted: r.payoutItemName == null,
          ),
        ),
        DashColumn<PayoutRow>(
          id: 'note',
          label: t('reports.payouts.col.note'),
          minWidth: 160,
          flex: 2,
          text: (r) => r.note,
          cell: (context, r) => plain(r, 'note', r.note.isEmpty ? '—' : r.note),
        ),
        DashColumn<PayoutRow>(
          id: 'amount',
          label: t('reports.payouts.col.amount'),
          numeric: true,
          minWidth: 152,
          text: (r) => f.fmtMoney(r.amount),
          sortValue: (r) => r.amount,
          cell: (context, r) => KeyedSubtree(
            key: payoutCellKey(r.id, 'amount'),
            child: _Amount(row: r),
          ),
        ),
      ],
      rows: shown,
      rowKey: (r) => r.id,
      loading: loading,
      errorMessage: error,
      onRetry: onRetry,
      retrying: retrying,
      empty: DashEmptyState(
        framed: false,
        title: filters.any && rows.isNotEmpty
            ? t('reports.payouts.noMatch')
            : t('reports.payouts.empty'),
      ),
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
    return Semantics(
      label: t('reports.payouts.correctedLabel', args: {'amount': money}),
      excludeSemantics: true,
      child: Wrap(
        spacing: Space.sm,
        runSpacing: Space.xs,
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DashBadge(t('reports.payouts.corrected'), outline: true),
          figure,
        ],
      ),
    );
  }
}
