/// Waste log (`/inventory/waste`, the INV-WST rows; web `waste-page.tsx`):
/// what was thrown away, here and on the tills: the period's figures (the
/// total, then the reasons that cost most), then the log, newest first.
library;

import 'package:dashboard_api/dashboard_api.dart' show StockMovement;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart';
import '../shared/page_parts.dart';
import 'waste_data.dart';
import 'waste_dialog.dart';

/// When a line happened (`occurred_at ?? created_at`).
DateTime _when(StockMovement m) => m.occurredAt ?? m.createdAt;

/// The receive time worth showing (a till that was offline), or null.
String? _late(StockMovement m) => wasteReceivedLate(
  occurredAt: m.occurredAt?.toUtc().toIso8601String(),
  receivedAt: m.receivedAt?.toUtc().toIso8601String(),
  createdAt: m.createdAt.toUtc().toIso8601String(),
);

String _source(StockMovement m) =>
    wasteSource(wasteSource: m.wasteSource, sourceType: m.sourceType);

/// A line wasted as a menu item names it.
bool _fromItem(StockMovement m) =>
    m.wasteSubjectKind == 'menu_item' && (m.wasteSubjectName ?? '').isNotEmpty;

class WastePage extends ConsumerStatefulWidget {
  const WastePage({super.key});

  @override
  ConsumerState<WastePage> createState() => _WastePageState();
}

class _WastePageState extends ConsumerState<WastePage>
    with DashRememberedState {
  bool _exporting = false;
  String _q = '';

  @override
  String get memoryKey => 'inventory.waste';

  @override
  Map<String, Object?> get rememberedValues => {'q': _q};

  @override
  void restoreRemembered(DashMemo m) => _q = m.string('q') ?? '';

  /// How far "Load more" went, and the scope it went there in (another
  /// branch starts again from the first window).
  int _limit = wasteWindow;
  String? _limitFor;

  /// The rows on screen while the window widens (`keepWhilePaging`).
  List<StockMovement>? _shown;
  String? _shownFor;

  /// INV-WST-004: the whole log, walked, as `Madar-Waste-<date>.xlsx`.
  Future<void> _export(String branchId) async {
    final t = ref.read(tProvider);
    final transport = ref.read(transportProvider);
    setState(() => _exporting = true);
    try {
      final rows = await fetchWholeWasteLog(
        transport,
        branchId,
        run: ref.read(exportRunProvider.notifier),
      );
      if (!mounted) return;
      await inventoryExportExcel(context, ref, _config(t, rows));
    } on ExportCancelled catch (e) {
      if (mounted) DashToast.info(context, e.message(t));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  ExcelConfig _config(Translator t, List<StockMovement> rows) {
    final f = ref.read(formatProvider);
    StockMovement m(Object? r) => r! as StockMovement;
    ExcelColumn<Object?> col(
      String header,
      Object? Function(StockMovement m) value,
      ExcelColumnType type,
      double width,
    ) => ExcelColumn<Object?>(
      header: header,
      accessor: (r) => value(m(r)),
      type: type,
      width: width,
    );
    return ExcelConfig(
      filename: 'Madar-Waste',
      logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
      sheets: [
        ExcelSheet<Object?>(
          name: t('inventory.waste.title'),
          title: t('inventory.waste.title'),
          rows: rows,
          columns: [
            col(t('common.date'), _when, ExcelColumnType.dateTime, 20),
            col(
              t('inventory.waste.receivedColumn'),
              _late,
              ExcelColumnType.dateTime,
              20,
            ),
            col(
              t('inventory.waste.ingredient'),
              (m) => m.ingredientName,
              ExcelColumnType.text,
              28,
            ),
            col(
              t('inventory.waste.quantity'),
              (m) => m.quantity.abs(),
              ExcelColumnType.number,
              14,
            ),
            col(
              t('inventory.catalog.unit'),
              (m) => f.fmtUnit(m.unit),
              ExcelColumnType.text,
              10,
            ),
            col(
              t('inventory.waste.reason'),
              (m) => m.reason == null ? '—' : wasteReasonLabel(t, m.reason!),
              ExcelColumnType.text,
              18,
            ),
            col(
              t('inventory.waste.by'),
              (m) => m.createdByName ?? '—',
              ExcelColumnType.text,
              18,
            ),
            col(
              t('inventory.waste.approvedByColumn'),
              (m) => m.approvedByName ?? '',
              ExcelColumnType.text,
              18,
            ),
            col(
              t('inventory.waste.item'),
              (m) => m.wasteSubjectKind == 'menu_item'
                  ? m.wasteSubjectName ?? ''
                  : '',
              ExcelColumnType.text,
              22,
            ),
            col(
              t('inventory.waste.source'),
              (m) => wasteSourceLabel(t, _source(m)),
              ExcelColumnType.text,
              14,
            ),
            col(
              t('inventory.waste.deviceColumn'),
              (m) => m.deviceName ?? '',
              ExcelColumnType.text,
              12,
            ),
            col(
              t('inventory.waste.orderColumn'),
              (m) => m.orderDisplayNumber ?? '',
              ExcelColumnType.text,
              12,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final scope = ref.watch(currentScopeProvider);
    final branchId = scope.branchId;
    final canRecord = ref.watch(
      authzProvider.select((a) => a.can(Cap.inventoryWasteRecord)),
    );
    final logKey = scope.scopeBranchId;
    if (_limitFor != logKey) {
      _limitFor = logKey;
      _limit = wasteWindow;
    }
    final windowKey = (branchId: logKey, limit: _limit);
    final log = ref.watch(wasteLogProvider(windowKey));
    if (log.value case final v?) {
      _shown = v;
      _shownFor = logKey;
    }
    final widening = log.value == null && log.isLoading && _shownFor == logKey;
    final rows =
        log.value ?? (widening ? _shown : null) ?? const <StockMovement>[];
    final hasMore =
        log.value != null && rows.length >= _limit && _limit < wasteWindowMax;

    final table = WasteTable(
      rows: [
        for (final m in rows)
          if (matchesText(_q, [
            m.ingredientName,
            m.createdByName,
            m.branchName,
            m.wasteSubjectName,
            if (m.reason != null) wasteReasonLabel(t, m.reason!),
          ]))
            m,
      ],
      filtered: _q.isNotEmpty,
      allBranches: scope.isAllBranches,
      loading: log.awaitingFirst && !widening,
      // Kept while Retry runs (no false "No waste recorded" in between).
      errorText: log.failedFirst ? errorMessage(log.error, t) : null,
      onRetry: () => ref.invalidate(wasteLogProvider(windowKey)),
      retrying: log.isLoading && !widening,
      more: DashRowWindow(
        hasMore: hasMore,
        onMore: () => setState(
          () => _limit = (_limit + wasteWindow).clamp(
            wasteWindow,
            wasteWindowMax,
          ),
        ),
      ),
    );
    // The value of waste is a stock figure: only for who may see stock.
    final canValue = ref.watch(
      authzProvider.select((a) => a.can(Cap.inventoryRead)),
    );

    return DashPageScope(
      branch: true,
      dates: canValue,
      child: DashListPage(
        title: t('inventory.waste.title'),
        description: t('inventory.waste.subtitle'),
        exportButton: DashExportButton(
          key: const ValueKey('waste-export'),
          loading: _exporting,
          enabled: rows.isNotEmpty,
          onExport: (_) => _export(logKey),
        ),
        primary: branchId != null && canRecord
            ? DashButton(
                key: const ValueKey('waste-record'),
                label: t('inventory.waste.record'),
                icon: 'trash-2',
                // The dialog's read: the branch's stock.
                onIntent: () => ref.warm(branchStockProvider(branchId)),
                onPressed: () =>
                    showRecordWasteDialog(context, branchId: branchId),
              )
            : null,
        search: DashSearch(
          value: _q,
          onChange: (v) => setState(() => _q = v),
          placeholder: t('inventory.waste.search'),
        ),
        figures: canValue ? WasteFigures(range: scope.wasteRange) : null,
        child: table,
      ),
    );
  }
}

/// The log (INV-WST-005…013): Date, Branch (All branches only), Ingredient,
/// Quantity, Reason, By, Source; the loaded window with "Load more",
/// searched over the raw values.
/// Below 760 each row is a card led by the ingredient.
class WasteTable extends ConsumerWidget {
  const WasteTable({
    required this.rows,
    required this.allBranches,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    this.retrying = false,
    this.more,
    this.filtered = false,
    super.key,
  });

  /// The "Load more" footer (the log is a window from the newest).
  final DashRowWindow? more;
  final List<StockMovement> rows;

  /// Rows were narrowed by the search: an empty table says nothing matches.
  final bool filtered;
  final bool allBranches;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final muted = DashType.small.copyWith(color: c.textMuted);
    Widget lines(
      String main,
      List<String> under, {
      TextStyle? style,
      bool archived = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: DashMetrics.hair,
      children: [
        // The web's cells never wrap (`whitespace-nowrap`): one line each.
        WithArchivedBadge(
          archived: archived,
          child: MadarClippedText(
            main,
            textDirection: dashTextDirectionOf(main),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        for (final u in under)
          MadarClippedText(
            u,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: muted,
          ),
      ],
    );
    return DashDataTable<StockMovement>(
      key: const ValueKey('waste-table'),
      rows: rows,
      more: more,
      rowKey: (m) => m.id,
      loading: loading,
      errorMessage: errorText,
      onRetry: onRetry,
      retrying: retrying,
      empty: filtered
          ? null
          : DashEmptyState(
              icon: 'trash-2',
              title: t('inventory.waste.noWaste'),
            ),
      columns: [
        DashColumn(
          id: 'occurred_at',
          label: t('common.date'),
          text: (m) => _when(m).toUtc().toIso8601String(),
          cell: (context, m) {
            final late = _late(m);
            return lines(f.fmtDateTime(_when(m)), [
              if (late != null)
                t(
                  'inventory.waste.received',
                  args: {'when': f.fmtDateTime(late)},
                ),
            ]);
          },
          numeric: true,
          align: DashAlign.start,
          // "Received 07 Oct, 10:05 AM" uncut.
          width: Space.xxl * 6 + Space.lg,
        ),
        if (allBranches)
          DashColumn(
            id: 'branch_name',
            label: t('inventory.waste.branch'),
            text: (m) => m.branchName ?? '',
            cell: (context, m) => lines(m.branchName ?? '—', const []),
            minWidth: Space.xxl * 3 + Space.lg,
          ),
        DashColumn(
          id: 'ingredient_name',
          label: t('inventory.waste.ingredient'),
          text: (m) => m.ingredientName,
          cell: (context, m) => lines(
            m.ingredientName,
            [
              if (_fromItem(m))
                t(
                  'inventory.waste.fromItem',
                  args: {
                    'item': m.wasteSizeLabel == null
                        ? m.wasteSubjectName
                        : '${m.wasteSubjectName} (${m.wasteSizeLabel})',
                    'qty': f.fmtNumber(m.wasteQuantity ?? 0),
                  },
                ),
            ],
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            archived: m.ingredientArchivedAt != null,
          ),
          phone: DashPhoneRole.title,
          // "From Latte (Medium) × 2" uncut.
          minWidth: Space.xxl * 6,
        ),
        DashColumn(
          id: 'quantity',
          label: t('inventory.waste.quantity'),
          // Searched by its raw (signed) figure, as the web's accessor.
          text: (m) => jsNumberString(m.quantity),
          cell: (context, m) => Text(
            qtyWithUnit(f, m.quantity.abs(), m.unit),
            maxLines: 1,
            softWrap: false,
          ),
          numeric: true,
          width: Space.xxl * 3 + Space.sm,
        ),
        DashColumn(
          id: 'reason',
          label: t('inventory.waste.reason'),
          text: (m) => m.reason ?? '',
          cell: (context, m) => lines(
            m.reason == null ? '—' : wasteReasonLabel(t, m.reason!),
            const [],
          ),
          // "Overproduction", "Refunded sale" uncut, as the web's nowrap cells.
          minWidth: Space.xxl * 4,
        ),
        DashColumn(
          id: 'created_by_name',
          label: t('inventory.waste.by'),
          text: (m) => m.createdByName ?? '',
          cell: (context, m) => lines(m.createdByName ?? '—', [
            if (m.approvedByName != null)
              t('inventory.waste.approvedBy', args: {'name': m.approvedByName}),
          ]),
          // "Approved by {name}" uncut.
          minWidth: Space.xxl * 6,
        ),
        DashColumn(
          id: 'source',
          label: t('inventory.waste.source'),
          searchable: false,
          cell: (context, m) {
            final source = _source(m);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: DashMetrics.hair,
              children: [
                // The web's `Badge`: `secondary` for a till's, `outline` else.
                DashBadge(
                  wasteSourceLabel(t, source),
                  outline: source != 'pos',
                ),
                if (m.deviceName != null)
                  MadarClippedText(
                    t('inventory.waste.device', args: {'name': m.deviceName}),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                if (source == 'refund' && m.orderDisplayNumber != null)
                  MadarClippedText(
                    t(
                      'inventory.waste.refundOf',
                      args: {'number': m.orderDisplayNumber},
                    ),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
              ],
            );
          },
          // The widest badge ("Voided order", "لوحة التحكم") on one line.
          minWidth: Space.xxl * 4,
        ),
      ],
    );
  }
}

/// The period's waste value: the total, then the three reasons that cost most
/// (INV-WST-024…028). The whole split is in Reports.
class WasteFigures extends ConsumerWidget {
  const WasteFigures({required this.range, super.key});

  final WasteRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(wasteReportProvider(range));
    if (q.failedFirst) {
      return DashErrorState(
        title: t('inventory.waste.reportFailed'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(wasteReportProvider(range)),
      );
    }
    final rows = q.value ?? const [];
    final unknown = {
      for (final r in rows)
        if (r.wasteValue == null) r.orgIngredientId,
    }.length;
    return DashFigures(
      key: const ValueKey('waste-figures'),
      items: [
        DashLedgerItem(
          key: 'total',
          label: t('inventory.waste.totalPeriod'),
          value: wasteTotal(rows),
          valueText: rows.isNotEmpty && rows.every((r) => r.wasteValue == null)
              ? '—'
              : null,
          hint: unknown > 0
              ? t('inventory.reports.noCost', count: unknown)
              : null,
          format: DashStatFormat.money,
          loading: q.awaitingFirst,
        ),
        for (final r in wasteByReason(rows).take(3))
          DashLedgerItem(
            key: r.reason,
            label: wasteReasonLabel(t, r.reason),
            value: r.value,
            valueText: r.hasValue ? null : '—',
            format: DashStatFormat.money,
          ),
      ],
    );
  }
}
