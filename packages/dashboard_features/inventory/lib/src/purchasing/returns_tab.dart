/// The Returns tab (web `returns-tab.tsx`): what went back to suppliers,
/// newest first. Ref, Supplier (with the place and the reason under it),
/// Items, Value (Σ |line cost|) and the Outcome: credit, replacement, or
/// "—" for a return filed before outcomes existed. New return opens
/// [showReturnDialog]; Export writes what the table shows.
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch, GoodsReceipt;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import 'purchasing_d2_data.dart';
import 'purchasing_data.dart';
import 'return_dialog.dart';

/// The outcome's words: credit, replacement, or "—" when unknown.
String returnOutcomeLabel(Translator t, bool? forCredit) => switch (forCredit) {
  true => t('inventory.purchasing.outcomeCredit'),
  false => t('inventory.purchasing.outcomeReplacement'),
  null => '—',
};

class ReturnsTab extends ConsumerStatefulWidget {
  const ReturnsTab({
    required this.branchId,
    this.allBranches = false,
    super.key,
  });

  /// A branch, or the all-branches sentinel.
  final String branchId;
  final bool allBranches;

  @override
  ConsumerState<ReturnsTab> createState() => _ReturnsTabState();
}

class _ReturnsTabState extends ConsumerState<ReturnsTab> {
  bool _exporting = false;

  String _items(GoodsReceipt r) => r.lines
      .map(
        (l) =>
            '${l.ingredientName} ${ref.read(formatProvider).fmtNumber(l.quantity.abs())}',
      )
      .join(', ');

  String _place(List<Branch> places, GoodsReceipt r) {
    for (final b in places) {
      if (b.id == r.branchId) return b.name;
    }
    return '';
  }

  String _sub(List<Branch> places, GoodsReceipt r) => [
    if (widget.allBranches) _place(places, r),
    if (r.reason != null && r.reason!.isNotEmpty) r.reason!,
  ].where((s) => s.isNotEmpty).join(' · ');

  Future<void> _export(List<GoodsReceipt> rows, List<Branch> places) async {
    final t = ref.read(tProvider);
    final f = ref.read(formatProvider);
    final logo = exportLogoUrl(ref.read(publicBrandProvider).value);
    final config = ExcelConfig(
      filename: 'Madar-Returns',
      logoUrl: logo,
      sheets: [
        ExcelSheet<Object?>(
          name: t('inventory.purchasing.returns'),
          title: t('inventory.purchasing.returns'),
          rows: rows,
          columns: [
            ExcelColumn<Object?>(
              header: t('inventory.purchasing.reference'),
              accessor: (r) => (r! as GoodsReceipt).reference ?? '—',
              type: ExcelColumnType.text,
              width: 16,
            ),
            ExcelColumn<Object?>(
              header: t('inventory.purchasing.supplier'),
              accessor: (r) => (r! as GoodsReceipt).supplierName ?? '—',
              type: ExcelColumnType.text,
              width: 24,
            ),
            ExcelColumn<Object?>(
              header: t('inventory.purchasing.items'),
              accessor: (r) => _items(r! as GoodsReceipt),
              type: ExcelColumnType.text,
              width: 36,
            ),
            ExcelColumn<Object?>(
              header: t('inventory.purchasing.reason'),
              accessor: (r) => (r! as GoodsReceipt).reason ?? '',
              type: ExcelColumnType.text,
              width: 24,
            ),
            ExcelColumn<Object?>(
              header: t('inventory.purchasing.value'),
              accessor: (r) => f.fmtMoney(returnTotal(r! as GoodsReceipt)),
              type: ExcelColumnType.text,
              width: 16,
            ),
            ExcelColumn<Object?>(
              header: t('inventory.purchasing.outcome'),
              accessor: (r) =>
                  returnOutcomeLabel(t, (r! as GoodsReceipt).forCredit),
              type: ExcelColumnType.text,
              width: 14,
            ),
          ],
        ),
      ],
    );
    setState(() => _exporting = true);
    try {
      await inventoryExportExcel(context, ref, config);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final async = ref.watch(purchaseReturnsProvider(widget.branchId));
    final rows = async.value ?? const <GoodsReceipt>[];
    final places = ref.watch(branchesProvider).value ?? const <Branch>[];
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersEdit)),
    );

    return DashDataTable<GoodsReceipt>(
      key: const ValueKey('returns-table'),
      columns: [
        DashColumn(
          id: 'reference',
          label: t('inventory.purchasing.reference'),
          text: (r) => r.reference ?? '—',
          cell: (context, r) => MadarClippedText(
            r.reference ?? '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textDirection: TextDirection.ltr,
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
          phone: DashPhoneRole.title,
          minWidth: Space.xxl * 3,
          searchable: false,
        ),
        DashColumn(
          id: 'supplier_name',
          label: t('inventory.purchasing.supplier'),
          text: (r) => r.supplierName ?? '',
          cell: (context, r) {
            final sub = _sub(places, r);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                MadarClippedText(
                  r.supplierName ?? '—',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: r.supplierName == null
                      ? null
                      : dashTextDirectionOf(r.supplierName!),
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
                if (sub.isNotEmpty)
                  MadarClippedText(
                    sub,
                    key: ValueKey('return-sub-${r.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
              ],
            );
          },
          minWidth: Space.xxl * 5 + Space.lg,
          searchable: false,
        ),
        DashColumn(
          id: 'items',
          label: t('inventory.purchasing.items'),
          text: _items,
          minWidth: Space.xxl * 5,
        ),
        DashColumn(
          id: 'value',
          label: t('inventory.purchasing.value'),
          text: (r) => f.fmtMoney(returnTotal(r)),
          numeric: true,
          minWidth: Space.xxl * 3 + Space.lg,
          searchable: false,
        ),
        DashColumn(
          id: 'outcome',
          label: t('inventory.purchasing.outcome'),
          text: (r) => returnOutcomeLabel(t, r.forCredit),
          cell: (context, r) => r.forCredit == null
              ? Text('—', style: DashType.body.copyWith(color: c.textMuted))
              : DashStatusPill(
                  label: returnOutcomeLabel(t, r.forCredit),
                  tone: r.forCredit! ? DashTone.success : DashTone.warning,
                ),
          minWidth: Space.xxl * 3 + Space.lg,
          searchable: false,
        ),
      ],
      rows: rows,
      rowKey: (r) => r.id,
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(purchaseReturnsProvider(widget.branchId)),
      retrying: async.isLoading,
      empty: DashEmptyState(
        icon: 'truck',
        title: t('inventory.purchasing.noReturns'),
      ),
      toolbar: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          DashExportButton(
            key: const ValueKey('returns-export'),
            loading: _exporting,
            enabled: rows.isNotEmpty,
            rowCount: rows.length,
            onExport: (_) => _export(rows, places),
          ),
          if (canEdit)
            DashButton(
              key: const ValueKey('returns-new'),
              label: t('inventory.purchasing.newReturn'),
              icon: 'plus-circle',
              onPressed: () => showReturnDialog(
                context,
                branchId: widget.allBranches ? null : widget.branchId,
              ),
            ),
        ],
      ),
    );
  }
}
