/// The pieces of the Today page (web `today-page.tsx`): its data in one place
/// ([TodayData]), the first-run card, the KPI strip, the low-stock table, and
/// the Arriving today / Today's waste lists.
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart'
    show
        BranchStockRow,
        InventoryValuationReport,
        LowStockRow,
        PurchaseOrder,
        StockMovement,
        Stocktake;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../purchasing/purchasing_data.dart' show purchaseOrderProvider;
import '../purchasing/receive_dialog.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart';
import '../shared/on_hand.dart';
import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import '../waste/waste_dialog.dart';
import 'today_providers.dart';

// ── Data ────────────────────────────────────────────────────────────────────

/// Everything Today reads, for the org (and the branch, when one is picked),
/// with the figures the web works out from it (`today-page.tsx:59-81`).
class TodayData {
  TodayData._({
    required this.orgId,
    required this.branchId,
    required this.valuation,
    required this.lowStock,
    required this.orders,
    required this.stock,
    required this.stocktakes,
    required this.waste,
    required this.canReceive,
    required this.seesWaste,
    required this.canRecordWaste,
    required this.bounds,
    required this.now,
    required this.retryLowStock,
    required this.retryOrders,
    required this.retryWaste,
  });

  /// Reads what the web reads: branch-scoped endpoints with a branch picked,
  /// the org's roll-ups with all branches; branch stock, counts and waste
  /// only for a branch.
  factory TodayData.watch(
    WidgetRef ref, {
    required String orgId,
    required String? branchId,
  }) {
    final bounds = ref.watch(todayBoundsProvider);
    final ordersKey = (orgId: orgId, expectedBefore: bounds.endIso);
    final b = branchId;
    // Each block is its own right: without it, it is not on the page and not
    // read (never a failed read, nor a "none today" nobody checked).
    final a = ref.watch(authzProvider);
    final seesOrders = a.can(Cap.purchasingOrdersRead);
    final seesWaste = a.can(Cap.inventoryWasteRead);
    return TodayData._(
      orgId: orgId,
      branchId: b,
      valuation: b != null
          ? ref.watch(todayBranchValuationProvider(b))
          : ref.watch(todayOrgValuationProvider(orgId)),
      lowStock: b != null
          ? ref.watch(todayBranchLowStockProvider(b))
          : ref.watch(todayOrgLowStockProvider(orgId)),
      orders: seesOrders ? ref.watch(todayOrdersProvider(ordersKey)) : null,
      canReceive: a.can(Cap.purchasingOrdersEdit),
      seesWaste: seesWaste,
      canRecordWaste: a.can(Cap.inventoryWasteRecord),
      stock: b == null ? null : ref.watch(branchStockProvider(b)),
      stocktakes: b == null || !a.can(Cap.inventoryCountsRead)
          ? null
          : ref.watch(stocktakesProvider(b)),
      waste: b == null || !seesWaste ? null : ref.watch(todayWasteProvider(b)),
      bounds: bounds,
      now: ref.watch(clockProvider)(),
      retryLowStock: () => b != null
          ? ref.invalidate(todayBranchLowStockProvider(b))
          : ref.invalidate(todayOrgLowStockProvider(orgId)),
      retryOrders: () => ref.invalidate(todayOrdersProvider(ordersKey)),
      retryWaste: () {
        if (b != null) ref.invalidate(todayWasteProvider(b));
      },
    );
  }

  final String orgId;

  /// The picked branch; null = all branches.
  final String? branchId;
  final AsyncValue<InventoryValuationReport> valuation;
  final AsyncValue<List<LowStockRow>> lowStock;

  /// Null: this person does not see orders.
  final AsyncValue<List<PurchaseOrder>>? orders;
  final bool canReceive;
  final bool seesWaste;
  final bool canRecordWaste;
  final AsyncValue<List<BranchStockRow>>? stock;
  final AsyncValue<List<Stocktake>>? stocktakes;
  final AsyncValue<List<StockMovement>>? waste;
  final TodayBounds bounds;
  final DateTime now;
  final VoidCallback retryLowStock;
  final VoidCallback retryOrders;
  final VoidCallback retryWaste;

  bool get allBranches => branchId == null;

  /// The low-stock rows (none while loading or after a failed read).
  List<LowStockRow> get lowRows => lowStock.value ?? const [];

  /// Rows at or under zero (`on_hand <= 0`).
  int get criticalCount => lowRows.where((r) => r.onHand <= 0).length;

  /// Orders on their way by the end of today. The endpoint answers the whole
  /// business: with a branch picked, only what is coming to it.
  List<PurchaseOrder> get arriving => [
    for (final p in arrivingOrders(orders?.value ?? const []))
      if (branchId == null || p.branchId == branchId) p,
  ];

  /// Waste the server received today at the picked branch.
  List<StockMovement> get todaysWaste =>
      wasteSince(waste?.value ?? const [], bounds.start);

  /// Rows never counted or counted more than 14 days ago; null for all
  /// branches. A failed read counts no rows (0, not "—").
  int? get countsDueCount => allBranches
      ? null
      : countsDue([
          for (final r in stock?.value ?? const <BranchStockRow>[])
            r.lastCountedAt?.toIso8601String(),
        ], now);

  /// The branch has never finalized a count: only once its counts are in
  /// (not while loading, not after a failed read).
  bool get firstRun {
    final list = stocktakes?.value;
    if (allBranches || list == null) return false;
    return needsFirstCount([for (final s in list) s.status]);
  }
}

// ── First run ───────────────────────────────────────────────────────────────

/// "Start by counting this branch" (INV-TOD-005): the hint and a way into a
/// first count. Text over the button below 640 wide, beside it above.
class TodayFirstRunCard extends ConsumerWidget {
  const TodayFirstRunCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final narrow = MediaQuery.sizeOf(context).width < DashBreakpoints.sm;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        Text(
          t('inventory.today.firstRunTitle'),
          style: DashType.bodyStrong.copyWith(
            fontSize: DashType.sectionTitle.fontSize,
            color: c.textPrimary,
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: DashMetrics.proseWide),
          child: Text(
            t('inventory.today.firstRunHint'),
            style: DashType.body.copyWith(color: c.textSecondary),
          ),
        ),
      ],
    );
    final button = DashButton(
      key: const ValueKey('today-first-count'),
      label: t('inventory.today.startFirstCount'),
      icon: 'clipboard-list',
      expand: narrow,
      onPressed: () => context.go(context.scopedTo('/inventory/counts')),
      to: '/inventory/counts',
    );
    return DashCard(
      child: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [text, button],
            )
          : Row(
              spacing: Space.md,
              children: [
                Expanded(child: text),
                button,
              ],
            ),
    );
  }
}

// ── KPIs ────────────────────────────────────────────────────────────────────

/// Stock value · Low stock · Deliveries · Counts due (INV-TOD-006…010). A
/// failed read shows "—", never a zero nobody checked.
class TodayKpiStrip extends ConsumerWidget {
  const TodayKpiStrip({required this.data, super.key});

  final TodayData data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final v = data.valuation.value;
    final due = data.countsDueCount;
    // The kit staggers the cards in (the web's listItem): the one animate-in.
    return DashFigures(
      items: [
        DashLedgerItem(
          key: 'value',
          label: t('inventory.today.stockValue'),
          icon: 'wallet',
          value: v?.totalValue ?? 0,
          valueText: data.valuation.failedFirst ? '—' : null,
          format: DashStatFormat.money,
          loading: data.valuation.awaitingFirst,
          hint: v == null
              ? null
              : t('inventory.today.unknownCost', count: v.unknownCostCount),
        ),
        DashLedgerItem(
          key: 'low',
          label: t('inventory.today.lowStock'),
          icon: 'alert-triangle',
          tone: DashTone.warning,
          value: data.lowRows.length,
          valueText: data.lowStock.failedFirst ? '—' : null,
          format: DashStatFormat.number,
          loading: data.lowStock.awaitingFirst,
          hint: t('inventory.today.critical', count: data.criticalCount),
        ),
        if (data.orders case final orders?)
          DashLedgerItem(
            key: 'deliveries',
            label: t('inventory.today.deliveries'),
            icon: 'truck',
            value: data.arriving.length,
            valueText: orders.failedFirst ? '—' : null,
            format: DashStatFormat.number,
            loading: orders.awaitingFirst,
            hint: t('inventory.today.arrivingToday'),
          ),
        DashLedgerItem(
          key: 'counts',
          label: t('inventory.today.countsDue'),
          icon: 'calendar-clock',
          value: due,
          valueText: due == null || (data.stock?.failedFirst ?? false)
              ? '—'
              : null,
          format: DashStatFormat.number,
          loading: !data.allBranches && (data.stock?.awaitingFirst ?? false),
          hint: t('inventory.today.countsOverdue'),
        ),
      ],
    );
  }
}

// ── Low stock ───────────────────────────────────────────────────────────────

/// "Low stock — reorder soon" (INV-TOD-011…016, 035, 036).
class TodayLowStockSection extends ConsumerWidget {
  const TodayLowStockSection({required this.data, super.key});

  final TodayData data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final low = data.lowStock;
    final hideCount = low.awaitingFirst || low.errorText(t) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          icon: 'alert-triangle',
          title: t('inventory.today.lowStockHeading'),
          count: hideCount ? null : data.lowRows.length,
          trailing: data.orders != null && data.lowRows.isNotEmpty
              ? DashButton(
                  key: const ValueKey('today-reorder'),
                  label: t('inventory.today.openReorder'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  trailingIcon: DashIcon.forward(context),
                  onPressed: () => context.go(
                    context.scopedTo('/inventory/purchasing', {
                      'tab': 'reorder',
                    }),
                  ),
                )
              : null,
        ),
        DashDataTable<LowStockRow>(
          key: const ValueKey('today-low-stock'),
          rows: data.lowRows,
          rowKey: lowStockRowKey,
          loading: low.awaitingFirst,
          errorMessage: low.errorText(t),
          onRetry: data.retryLowStock,
          retrying: low.isLoading,
          onRowTap: (r) =>
              ref.openRecord(context, ingredientPath(r.orgIngredientId)),
          empty: DashEmptyState(
            icon: 'package-check',
            title: data.firstRun
                ? t('inventory.today.noParsYet')
                : t('inventory.today.allGood'),
          ),
          columns: [
            DashColumn<LowStockRow>(
              id: 'name',
              label: t('inventory.catalog.name'),
              phone: DashPhoneRole.title,
              flex: 2,
              minWidth: 200,
              text: (r) => r.ingredientName,
              cell: (context, r) => _NameCell(row: r),
            ),
            DashColumn<LowStockRow>(
              id: 'branch',
              label: t('inventory.reports.branchName'),
              text: (r) => r.branchName,
            ),
            DashColumn<LowStockRow>(
              id: 'onHand',
              label: t('inventory.today.onHand'),
              numeric: true,
              text: (r) => qtyWithUnit(f, r.onHand, r.unit),
              cell: (context, r) =>
                  OnHand(qty: r.onHand, unit: r.unit, style: DashType.mono),
            ),
            DashColumn<LowStockRow>(
              id: 'par',
              label: t('inventory.catalog.parMin'),
              numeric: true,
              text: (r) => qtyWithUnit(f, r.parMin, r.unit),
            ),
            DashColumn<LowStockRow>(
              id: 'onOrder',
              label: t('inventory.today.onOrder'),
              numeric: true,
              // Optional on the wire (`#[serde(default)]`): an older server omits it.
              text: (r) => qtyWithUnit(f, r.onOrder ?? 0, r.unit),
              cell: (context, r) => Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(dashFigure(qtyWithUnit(f, r.onOrder ?? 0, r.unit))),
                  if ((r.inTransit ?? 0) > 0)
                    Text(
                      '${t('inventory.purchasing.inTransit')}: '
                      '${qtyWithUnit(f, r.inTransit!, r.unit)}',
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                ],
              ),
            ),
            DashColumn<LowStockRow>(
              id: 'suggested',
              label: t('inventory.purchasing.suggested'),
              numeric: true,
              text: (r) => qtyWithUnit(f, r.suggestedQty, r.unit),
            ),
            DashColumn<LowStockRow>(
              id: 'supplier',
              label: t('inventory.catalog.supplier'),
              // The web's auto layout never cuts a supplier: give it a name's room.
              flex: 2,
              minWidth: 160,
              text: (r) => r.supplierName ?? '—',
              cell: (context, r) => MadarClippedText(
                r.supplierName ?? '—',
                textDirection: dashTextDirectionOf(r.supplierName ?? ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: r.supplierName == null
                    ? DashType.body.copyWith(color: c.textSecondary)
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A low-stock row's identity: the same ingredient shows once per branch
/// with all branches (INV-TOD-035).
String lowStockRowKey(LowStockRow r) => '${r.branchId}-${r.orgIngredientId}';

/// The low-stock list as a file.
Future<void> exportLowStock(
  BuildContext context,
  WidgetRef ref,
  List<LowStockRow> rows,
) {
  final t = ref.read(tProvider);
  final f = ref.read(formatProvider);
  ExcelColumn<LowStockRow> qty(
    String header,
    num Function(LowStockRow r) get, {
    double width = 12,
  }) => xcol(header, get, type: ExcelColumnType.number, width: width);
  return exportRows<LowStockRow>(
    context,
    ref,
    filename: 'Madar-LowStock',
    title: t('inventory.today.lowStock'),
    rows: rows,
    columns: [
      xcol(t('inventory.catalog.name'), (r) => r.ingredientName, width: 28),
      xcol(t('inventory.reports.branchName'), (r) => r.branchName, width: 20),
      qty(t('inventory.today.onHand'), (r) => r.onHand),
      qty(t('inventory.catalog.parMin'), (r) => r.parMin, width: 14),
      qty(t('inventory.today.onOrder'), (r) => r.onOrder ?? 0),
      qty(t('inventory.purchasing.inTransit'), (r) => r.inTransit ?? 0),
      qty(
        t('inventory.purchasing.suggested'),
        (r) => r.suggestedQty,
        width: 14,
      ),
      xcol(t('inventory.catalog.unit'), (r) => f.fmtUnit(r.unit), width: 10),
      xcol(
        t('inventory.catalog.supplier'),
        (r) => r.supplierName ?? '',
        width: 22,
      ),
    ],
  );
}

class _NameCell extends ConsumerWidget {
  const _NameCell({required this.row});

  final LowStockRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final critical = row.onHand <= 0;
    final base = DefaultTextStyle.of(context).style;
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          row.ingredientName,
          textDirection: dashTextDirectionOf(row.ingredientName),
          style: base.copyWith(fontWeight: FontWeight.w500),
        ),
        critical
            ? DashStatusPill(
                label: t('inventory.today.statusCritical'),
                tone: DashTone.danger,
                icon: 'octagon-x',
                small: true,
              )
            : DashStatusPill(
                label: t('inventory.today.statusLow'),
                tone: DashTone.warning,
                small: true,
              ),
      ],
    );
  }
}

// ── Arriving today ──────────────────────────────────────────────────────────

/// "Arriving today" (INV-TOD-017…021): the first eight orders on their way,
/// each with a way to receive it.
class TodayArrivingSection extends ConsumerWidget {
  const TodayArrivingSection({required this.data, super.key});

  final TodayData data;

  /// How many orders the list shows.
  static const int shown = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final q = data.orders;
    if (q == null) return const SizedBox.shrink();
    final Widget body;
    if (q.failedFirst) {
      body = DashErrorState(
        title: t('inventory.today.deliveriesFailed'),
        onRetry: data.retryOrders,
        retrying: q.isLoading,
      );
    } else if (q.awaitingFirst) {
      body = const TodayListSkeleton();
    } else if (data.arriving.isEmpty) {
      body = TodayQuietEmpty(title: t('inventory.today.noDeliveries'));
    } else {
      body = DashListCard(
        key: const ValueKey('today-arriving'),
        children: [
          for (final p in data.arriving.take(shown))
            DashListRow(
              key: ValueKey('today-arriving-${p.id}'),
              icon: 'truck',
              title: '${orderLabel(p)} · ${p.supplierName ?? '—'}',
              meta: ltr(f.fmtDate(p.expectedAt)),
              onTap: () => ref.openRecord(context, orderPath(p.id)),
              trailing: !data.canReceive
                  ? null
                  : DashButton(
                      key: ValueKey('today-receive-${p.id}'),
                      label: t('inventory.today.receive'),
                      icon: 'package-check',
                      variant: DashButtonVariant.outline,
                      size: DashButtonSize.compact,
                      onPressed: () =>
                          showReceiveDialog(context, purchaseOrderId: p.id),
                      onIntent: () => ref.warm(purchaseOrderProvider(p.id)),
                    ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        // An empty 44 pt trailing slot, as tall as the waste header's Log
        // waste button, so the two titles line up side by side (the web's
        // `min-h-8` matches its `sm` button).
        DashSectionHeader(
          icon: 'truck',
          title: t('inventory.today.arriving'),
          trailing: const SizedBox(height: DashMetrics.target),
        ),
        body,
      ],
    );
  }
}

/// An order's name in a list: its reference, else `#` and the first eight
/// characters of its id (kept left-to-right in Arabic).
String orderLabel(PurchaseOrder p) {
  final ref = p.reference;
  if (ref != null && ref.isNotEmpty) return ref;
  return ltr('#${p.id.substring(0, math.min(8, p.id.length))}');
}

// ── Today's waste ───────────────────────────────────────────────────────────

/// "Today's waste" (INV-TOD-022…027): what the picked branch logged today
/// and a way to log more.
class TodayWasteSection extends ConsumerWidget {
  const TodayWasteSection({required this.data, super.key});

  final TodayData data;

  /// How many lines the list shows.
  static const int shown = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final branchId = data.branchId;
    final q = data.waste;
    final Widget body;
    if (!data.seesWaste) {
      // Recording is its own right: the button, without the list.
      body = const SizedBox.shrink();
    } else if (branchId == null || q == null) {
      body = DashCard(
        child: DashPickBranch(
          compact: true,
          title: t('inventory.today.pickBranchWaste'),
        ),
      );
    } else if (q.failedFirst) {
      body = DashErrorState(
        title: t('inventory.today.wasteFailed'),
        onRetry: data.retryWaste,
        retrying: q.isLoading,
      );
    } else if (q.awaitingFirst) {
      body = const TodayListSkeleton();
    } else if (data.todaysWaste.isEmpty) {
      body = TodayQuietEmpty(title: t('inventory.today.noWasteToday'));
    } else {
      body = DashListCard(
        key: const ValueKey('today-waste'),
        children: [
          for (final m in data.todaysWaste.take(shown))
            DashListRow(
              key: ValueKey('today-waste-${m.id}'),
              variant: DashListRowVariant.ledger,
              signIn: false,
              title: m.ingredientName,
              meta: (m.reason ?? '').isEmpty
                  ? null
                  : wasteReasonLabel(t, m.reason!),
              value: qtyWithUnit(f, m.quantity.abs(), m.unit),
              numericValue: true,
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          icon: 'trash-2',
          title: t('inventory.today.todaysWaste'),
          trailing: branchId == null || !data.canRecordWaste
              ? const SizedBox(height: DashMetrics.target)
              : DashButton(
                  key: const ValueKey('today-log-waste'),
                  label: t('inventory.waste.record'),
                  icon: 'trash-2',
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () =>
                      showRecordWasteDialog(context, branchId: branchId),
                ),
        ),
        body,
      ],
    );
  }
}

// ── States ──────────────────────────────────────────────────────────────────

/// A list's loading rows (the web's `ListSkeleton`): three rows of a glyph
/// tile and two bars.
class TodayListSkeleton extends StatelessWidget {
  const TodayListSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    return DashListCard(
      children: [
        for (var i = 0; i < 3; i++)
          Container(
            constraints: const BoxConstraints(minHeight: DashMetrics.listRow),
            padding: EdgeInsets.symmetric(
              horizontal: wide ? Space.card : Space.lg,
              vertical: Space.sm + DashMetrics.hair,
            ),
            child: const Row(
              spacing: Space.md,
              children: [
                DashSkeleton(
                  width: Space.xxl + Space.xs,
                  height: Space.xxl + Space.xs,
                  radius: Radii.sm,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.xs + DashMetrics.hair,
                    children: [
                      DashSkeleton(width: Space.xxl * 5),
                      DashSkeleton(width: Space.xxl * 3, height: Space.md),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The web's compact `EmptyState` (`py-8`): a framed sentence, no glyph.
class TodayQuietEmpty extends StatelessWidget {
  const TodayQuietEmpty({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: Space.xl,
        vertical: Space.xxl,
      ),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: c.hairline),
      ),
      child: Text(
        title,
        textAlign: TextAlign.center,
        style: DashType.sectionTitle.copyWith(color: c.textPrimary),
      ),
    );
  }
}
