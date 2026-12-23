/// The Reorder tab (INV-PUR-022…027): what a place should buy, one group per
/// (place, default supplier), each with "Order these". Read only while
/// the tab is open. Works under All branches too (the group names its place). Counts open orders and transfers on the way: a line they
/// already cover says "Nothing to order" (Release D, §4.9).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ReorderLine, ReorderSuggestion;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_export.dart';
import '../shared/inventory_labels.dart';
import '../shared/on_hand.dart';
import '../shared/page_parts.dart';
import 'purchase_order_dialog.dart';
import 'purchasing_data.dart';

class ReorderTab extends ConsumerWidget {
  const ReorderTab({required this.frame, super.key});

  final TabFrame frame;

  List<DashColumn<ReorderLine>> _columns(
    Translator t,
    DashFormat f,
    BuildContext context,
  ) {
    final c = context.madarColors;
    Widget figure(String text, {bool strong = false, Color? color}) => Text(
      dashFigure(text),
      textDirection: TextDirection.ltr,
      style: (strong ? DashType.monoStrong : DashType.mono).copyWith(
        color: color ?? c.textPrimary,
      ),
    );
    return [
      DashColumn(
        id: 'ingredient_name',
        label: t('inventory.catalog.name'),
        text: (l) => l.ingredientName,
        cell: (context, l) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            MadarClippedText(
              l.ingredientName,
              textDirection: dashTextDirectionOf(l.ingredientName),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            for (final o in l.openOrders)
              MadarClippedText(
                t(
                  'inventory.purchasing.openOrderRef',
                  args: {
                    'ref': poReference(id: o.id, reference: o.reference),
                    'supplier': o.supplierName ?? '—',
                  },
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
          ],
        ),
        phone: DashPhoneRole.title,
        minWidth: Space.xxl * 5,
      ),
      DashColumn(
        id: 'on_hand',
        label: t('inventory.catalog.onHand'),
        text: (l) => qtyWithUnit(f, l.onHand, l.unit),
        cell: (context, l) => figure(
          qtyWithUnit(f, l.onHand, l.unit),
          color: OnHand.negativeColor(context),
        ),
        numeric: true,
        minWidth: Space.xxl * 4,
      ),
      DashColumn(
        id: 'par_min',
        label: t('inventory.catalog.parMin'),
        text: (l) => qtyWithUnit(f, l.parMin, l.unit),
        cell: (context, l) => figure(qtyWithUnit(f, l.parMin, l.unit)),
        numeric: true,
        minWidth: Space.xxl * 4,
      ),
      DashColumn(
        id: 'on_order',
        label: t('inventory.purchasing.onOrder'),
        text: (l) => qtyWithUnit(f, l.onOrder, l.unit),
        cell: (context, l) => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            figure(qtyWithUnit(f, l.onOrder, l.unit)),
            if (l.onOrderDraft > 0)
              Text(
                t(
                  'inventory.purchasing.onOrderDrafts',
                  args: {'qty': qtyWithUnit(f, l.onOrderDraft, l.unit)},
                ),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
          ],
        ),
        numeric: true,
        minWidth: Space.xxl * 4,
      ),
      DashColumn(
        id: 'in_transit',
        label: t('inventory.purchasing.inTransit'),
        text: (l) => qtyWithUnit(f, l.inTransit, l.unit),
        cell: (context, l) => figure(qtyWithUnit(f, l.inTransit, l.unit)),
        numeric: true,
        minWidth: Space.xxl * 4,
      ),
      DashColumn(
        id: 'suggested',
        label: t('inventory.purchasing.suggested'),
        text: (l) => _suggestedText(t, f, l),
        cell: (context, l) => l.covered
            ? Text(
                  t('inventory.purchasing.nothingToOrder'),
                  style: DashType.small.copyWith(color: c.textSecondary),
                )
            : figure(_suggestedText(t, f, l), strong: true),
        numeric: true,
        minWidth: Space.xxl * 4,
      ),
    ];
  }

  /// "Nothing to order", "500 kg · 10 sacks" (a pack), or the plain figure.
  static String _suggestedText(Translator t, DashFormat f, ReorderLine l) {
    if (l.covered) return t('inventory.purchasing.nothingToOrder');
    final qty = qtyWithUnit(f, l.suggestedQty, l.unit);
    final packs = l.suggestedPacks;
    final packUnit = l.packUnit;
    if (packs == null || packUnit == null) return qty;
    return t(
      'inventory.purchasing.qtyInPacks',
      args: {'qty': qty, 'packs': f.fmtNumber(packs), 'packUnit': packUnit},
    );
  }

  /// The group's draft: covered lines are left out; a line whose item has a
  /// pack is ordered in packs.
  static PurchaseOrderPrefill prefillOf(ReorderSuggestion g) =>
      PurchaseOrderPrefill(
        supplierId: g.supplierId,
        branchId: g.branchId,
        lines: [
          for (final l in g.lines)
            if (!l.covered && l.suggestedQty > 0)
              if (l.packUnit != null && l.suggestedPacks != null)
                PurchaseOrderPrefillLine(
                  orgIngredientId: l.orgIngredientId,
                  quantity: l.suggestedPacks!,
                  purchaseUnit: l.packUnit,
                )
              else
                PurchaseOrderPrefillLine(
                  orgIngredientId: l.orgIngredientId,
                  quantity: l.suggestedQty,
                ),
        ],
      );

  static Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    List<ReorderLine> lines,
  ) {
    final t = ref.read(tProvider);
    ExcelColumn<ReorderLine> qty(
      String header,
      num Function(ReorderLine l) get, {
      double width = 12,
    }) => xcol(header, get, type: ExcelColumnType.number, width: width);
    return exportRows<ReorderLine>(
      context,
      ref,
      filename: 'Madar-Reorder',
      title: t('inventory.purchasing.reorder'),
      rows: lines,
      columns: [
        xcol(t('inventory.catalog.name'), (l) => l.ingredientName, width: 26),
        xcol(
          t('inventory.purchasing.place'),
          (l) => l.branchName,
          width: 20,
        ),
        qty(t('inventory.catalog.onHand'), (l) => l.onHand),
        qty(t('inventory.catalog.parMin'), (l) => l.parMin, width: 14),
        qty(t('inventory.purchasing.onOrder'), (l) => l.onOrder),
        qty(t('inventory.purchasing.inTransit'), (l) => l.inTransit),
        qty(
          t('inventory.purchasing.suggested'),
          (l) => l.covered ? 0 : l.suggestedQty,
          width: 14,
        ),
        xcol(t('inventory.catalog.unit'), (l) => fmtUnit(l.unit), width: 10),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final scoped = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final branchId = scoped ?? allBranchesId;
    final async = ref.watch(reorderSuggestionsProvider(branchId));
    final lines = [
      for (final g in async.value ?? const <ReorderSuggestion>[]) ...g.lines,
    ];
    return frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('reorder-export'),
          enabled: lines.isNotEmpty,
          rowCount: lines.length,
          onExport: (_) => _export(context, ref, lines),
        ),
        child: _body(context, ref, t, async, branchId, scoped == null),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    Translator t,
    AsyncValue<List<ReorderSuggestion>> async,
    String branchId,
    bool allBranches,
  ) {
    final f = ref.watch(formatProvider);
    final columns = _columns(t, f, context);
    final canCreatePo = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersCreate)),
    );

    if (async.failedFirst) {
      // A section's error: its own title and Retry, no server line.
      return DashErrorState(
        title: t('inventory.purchasing.reorderFailed'),
        onRetry: () => ref.invalidate(reorderSuggestionsProvider(branchId)),
        retrying: async.isLoading,
      );
    }
    if (async.awaitingFirst) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashSkeleton(width: Space.xxl * 6, height: Space.xxl),
          ),
          DashDataTable<ReorderLine>(
            columns: columns,
            rows: const [],
            rowKey: (l) => l.orgIngredientId,
            loading: true,
            hideViewOptions: true,
          ),
        ],
      );
    }
    final groups = async.value ?? const <ReorderSuggestion>[];
    if (groups.isEmpty) {
      return DashEmptyState(
        icon: 'trending-down',
        title: t('inventory.purchasing.noReorder'),
        description: t('inventory.purchasing.noReorderHint'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xxl,
      children: [
        if (groups.any((g) => g.lines.any((l) => l.covered)))
          Text(
            t('inventory.purchasing.coveredHint'),
            key: const ValueKey('reorder-covered-hint'),
            style: DashType.body.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
        for (final (i, g) in groups.indexed)
          Column(
            key: ValueKey(
              'reorder-group-${g.branchId}-${g.supplierId ?? 'none'}',
            ),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.md,
            children: [
              DashSectionHeader(
                title: allBranches
                    ? '${g.branchName} · ${g.supplierName ?? t('inventory.purchasing.noSupplier')}'
                    : g.supplierName ?? t('inventory.purchasing.noSupplier'),
                count: g.lines.length,
                trailing: !canCreatePo || prefillOf(g).lines.isEmpty
                    ? null
                    : DashButton(
                        key: ValueKey('reorder-create-$i'),
                        label: t('inventory.purchasing.orderThese'),
                        icon: 'plus',
                        size: DashButtonSize.compact,
                        onPressed: () => showPurchaseOrderDialog(
                          context,
                          branchId: g.branchId,
                          prefill: prefillOf(g),
                        ),
                      ),
              ),
              DashDataTable<ReorderLine>(
                columns: columns,
                rows: g.lines,
                rowKey: (l) => l.orgIngredientId,
                hideViewOptions: true,
              ),
            ],
          ),
      ],
    );
  }
}
