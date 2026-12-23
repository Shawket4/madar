/// The parts a tab made of one table is built from (the web's `StockTable`,
/// `ReportNote`, `BarByNameCard`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'charts.dart';
import 'support.dart';
import '../shared/report_rules.dart';
import 'columns.dart';
import 'report_kit.dart';
import 'report_page.dart';

/// A read's rows, its states and how to ask again.
class ReportRows<R> {
  const ReportRows({
    required this.rows,
    this.onRetry,
    this.loading = false,
    this.error,
    this.retrying = false,
  });

  /// [read]'s rows; [onRetry] asks the read again.
  static ReportRows<R> of<T, R>(
    AsyncValue<T> read,
    List<R> Function(T data) rows, {
    required VoidCallback onRetry,
  }) => ReportRows<R>(
    rows: read.value == null ? const [] : rows(read.value as T),
    loading: read.awaitingFirst,
    error: read.failed ? read.error : null,
    retrying: read.isLoading,
    onRetry: onRetry,
  );

  final List<R> rows;
  final bool loading;

  /// The failure, or (a String) the words to show for it.
  final Object? error;
  final bool retrying;

  /// Null when asking again cannot help (a refused range).
  final VoidCallback? onRetry;

  bool get failed => error != null;

  String? errorText(Translator t) => switch (error) {
    null => null,
    final String words => words,
    final e => errorMessage(e, t),
  };
}

/// A figure of the strip while its read [loading]s or [failed] ("—", never a
/// zero).
List<DashLedgerItem> figuresOf(
  List<DashLedgerItem> items, {
  required bool loading,
  required bool failed,
}) => [
  for (final i in items)
    if (failed)
      opsKpi(i, failed: true)
    else
      DashLedgerItem(
        key: i.key,
        label: i.label,
        value: i.value,
        valueText: i.valueText,
        valueWidget: i.valueWidget,
        format: i.format,
        icon: i.icon,
        tone: i.tone,
        hint: i.hint,
        note: i.note,
        loading: loading,
        action: i.action,
      ),
];

DashLedgerItem moneyFigure(String key, String label, num value, {String? hint}) =>
    DashLedgerItem(
      key: key,
      label: label,
      value: value,
      format: DashStatFormat.money,
      hint: hint,
    );

DashLedgerItem countFigure(String key, String label, num value, {String? hint}) =>
    DashLedgerItem(
      key: key,
      label: label,
      value: value,
      format: DashStatFormat.number,
      hint: hint,
    );

/// One quiet line under the figures: what they count, or leave out.
class ReportNote extends StatelessWidget {
  const ReportNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 640),
    child: Text(
      text,
      style: DashType.body.copyWith(color: context.madarColors.textSecondary),
    ),
  );
}

/// The table itself, with the frame's columns.
class ReportTable<R> extends ConsumerWidget {
  const ReportTable({
    required this.read,
    required this.cols,
    required this.rowKey,
    required this.emptyTitle,
    this.emptyHint,
    this.emptyIcon,
    this.framed = true,
    this.searchPlaceholder,
    this.onRowTap,
    this.onRowIntent,
    this.selectedRowKey,
    this.initialSort,
    this.toolbar,
    super.key,
  });

  final ReportRows<R> read;
  final List<ReportColumn<R>> cols;
  final Object Function(R row) rowKey;
  final String emptyTitle;
  final String? emptyHint;
  final String? emptyIcon;

  /// Off inside a [TableCard].
  final bool framed;
  final String? searchPlaceholder;
  final ValueChanged<R>? onRowTap;
  final ValueChanged<R>? onRowIntent;
  final Object? selectedRowKey;
  final DashSort? initialSort;
  final Widget? toolbar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final title = cols.where((c) => c.title).firstOrNull;
    return DashDataTable<R>(
      rows: read.rows,
      rowKey: rowKey,
      columns: tableColumns(f, cols),
      loading: read.loading,
      retrying: read.retrying,
      errorMessage: read.errorText(t),
      onRetry: read.onRetry,
      framed: framed,
      toolbarPadding: framed ? null : tableToolbarPadding(context),
      hideViewOptions: true,
      searchPlaceholder: searchPlaceholder,
      toolbar: toolbar,
      onRowTap: onRowTap,
      onRowIntent: onRowIntent,
      selectedRowKey: selectedRowKey,
      rowSemanticLabel: onRowTap == null || title == null
          ? null
          : (r) => title.read(f, r),
      initialSort: initialSort,
      empty: DashEmptyState(
        icon: emptyIcon,
        title: emptyTitle,
        description: emptyHint,
        framed: framed,
      ),
    );
  }
}

/// A titled card holding a [ReportTable].
class ReportTableCard<R> extends StatelessWidget {
  const ReportTableCard({
    required this.title,
    required this.read,
    required this.cols,
    required this.rowKey,
    required this.emptyTitle,
    this.description,
    this.footnote,
    super.key,
  });

  final String title;
  final String? description;
  final ReportRows<R> read;
  final List<ReportColumn<R>> cols;
  final Object Function(R row) rowKey;
  final String emptyTitle;
  final String? footnote;

  @override
  Widget build(BuildContext context) => TableCard(
    title: title,
    description: description,
    failed: read.failed,
    loading: read.loading,
    retrying: read.retrying,
    onRetry: read.onRetry,
    footnote: footnote == null ? null : Text(footnote!),
    child: ReportTable<R>(
      read: read,
      cols: cols,
      rowKey: rowKey,
      emptyTitle: emptyTitle,
      framed: false,
    ),
  );
}

/// A tab that is one table: its figures, its rows, its file.
class ReportTableTab<R> extends StatelessWidget {
  const ReportTableTab({
    required this.title,
    required this.read,
    required this.cols,
    required this.rowKey,
    required this.emptyTitle,
    this.figures,
    this.note,
    this.emptyHint,
    this.emptyIcon = 'bar-chart-3',
    this.onRowTap,
    this.onRowIntent,
    super.key,
  });

  final String title;
  final ReportRows<R> read;
  final List<ReportColumn<R>> cols;
  final Object Function(R row) rowKey;

  /// From the loaded rows; a failed load reads "—", never a zero.
  final List<DashLedgerItem> Function(List<R> rows)? figures;
  final String? note;
  final String emptyTitle;
  final String? emptyHint;
  final String emptyIcon;
  final ValueChanged<R>? onRowTap;
  final ValueChanged<R>? onRowIntent;

  @override
  Widget build(BuildContext context) => ReportStack(
    children: [
      ReportExport(
        title: title,
        sheets: (_) => [sheetOf(title, cols, read.rows)],
        rowCount: read.rows.length,
        enabled: read.rows.isNotEmpty && !read.failed,
      ),
      if (figures case final of?)
        DashLedgerStrip(
          items: figuresOf(
            of(read.rows),
            loading: read.loading,
            failed: read.failed,
          ),
        ),
      if (note case final words?) ReportNote(words),
      ReportTable<R>(
        read: read,
        cols: cols,
        rowKey: rowKey,
        emptyTitle: emptyTitle,
        emptyHint: emptyHint,
        emptyIcon: emptyIcon,
        onRowTap: onRowTap,
        onRowIntent: onRowIntent,
      ),
    ],
  );
}

/// Money ranked by name (a person, a branch), top ten, as horizontal bars.
class BarByNameCard extends ConsumerWidget {
  const BarByNameCard({
    required this.title,
    required this.rows,
    required this.read,
    super.key,
  });

  final String title;
  final List<(String name, int amount)> rows;
  final ReportRows<Object?> read;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final top = ([...rows]..sort((a, b) => b.$2.compareTo(a.$2)))
        .take(10)
        .toList();
    return DashChartCard(
      title: title,
      child: ChartBody(
        loading: read.loading,
        failed: read.failed,
        retrying: read.retrying,
        empty: top.isEmpty,
        emptyTitle: t('analytics.noData'),
        onRetry: read.onRetry,
        chart: (context) => OpsHBarChart(
          labels: [for (final (n, _) in top) n],
          values: [for (final (_, v) in top) v.toDouble()],
          color: opsChartColor(context.madarColors, 0),
          formatAxis: f.fmtMoneyCompact,
          tooltip: (i) => f.fmtMoney(top[i].$2),
        ),
      ),
    );
  }
}
