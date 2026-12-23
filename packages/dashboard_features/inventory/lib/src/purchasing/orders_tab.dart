/// Purchasing ▸ Orders: the branch's orders (every branch's with All
/// branches, then with a "Delivers to" column), the status filter, the ones
/// waiting for this person on top, and per row the next step and its ⋮ menu.
/// A row opens the order's page.
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch, PurchaseOrder;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart' show poStatuses;
import '../shared/page_parts.dart';
import 'order_columns.dart';
import 'po_actions.dart';
import 'purchase_order_dialog.dart' show showPurchaseOrderDialog;
import 'purchasing_data.dart';

/// The status filter's "every status" value.
const String allPoStatuses = 'all';

class OrdersTab extends ConsumerStatefulWidget {
  const OrdersTab({required this.frame, required this.pills, super.key});

  final TabFrame frame;

  /// Orders | Returns, before the tab's own filters.
  final List<Widget> pills;

  @override
  ConsumerState<OrdersTab> createState() => _OrdersTabState();
}

class _OrdersTabState extends ConsumerState<OrdersTab>
    with DashRememberedState {
  String _status = allPoStatuses;
  String _q = '';

  @override
  String get memoryKey => 'inventory.purchasing.orders';

  @override
  Map<String, Object?> get rememberedValues => {'status': _status, 'q': _q};

  @override
  void restoreRemembered(DashMemo m) {
    final status = m.string('status');
    _status =
        status != null &&
            (poStatuses.contains(status) || status == 'to_approve')
        ? status
        : allPoStatuses;
    _q = m.string('q') ?? '';
  }

  Future<void> _export(List<PurchaseOrder> rows, {required bool all}) {
    final t = ref.read(tProvider);
    return exportRows<PurchaseOrder>(
      context,
      ref,
      filename: 'Madar-PurchaseOrders',
      title: t('inventory.purchasing.orders'),
      rows: rows,
      columns: [
        xcol(
          t('inventory.purchasing.reference'),
          (po) => poReference(id: po.id, reference: po.reference),
          width: 20,
        ),
        if (all)
          xcol(
            t('inventory.purchasing.deliversTo'),
            (po) => po.branchName ?? '',
            width: 20,
          ),
        xcol(
          t('inventory.purchasing.supplier'),
          (po) => po.supplierName ?? '—',
          width: 22,
        ),
        xcol(
          t('inventory.purchasing.status'),
          (po) => poStatusLabel(t, po.status),
        ),
        if (ref.read(poPayablesProvider))
          xcol(
            t('inventory.purchasing.grandTotal'),
            (po) => po.total ?? 0,
            type: ExcelColumnType.money,
          ),
        xcol(
          t('inventory.purchasing.expectedAt'),
          (po) => po.expectedAt == null ? '' : isoString(po.expectedAt!),
          type: ExcelColumnType.date,
        ),
        xcol(
          t('inventory.purchasing.createdAt'),
          (po) => isoString(po.createdAt),
          type: ExcelColumnType.date,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final all = branchId == null;
    PurchaseOrdersKey keyOf(String status) => (
      branchId: branchId ?? allBranchesId,
      status: status == allPoStatuses ? null : status,
    );
    final key = keyOf(_status);
    final async = ref.watch(purchaseOrdersProvider(key));
    final orders = async.value ?? const <PurchaseOrder>[];
    final payables = ref.watch(poPayablesProvider);
    final canApprove = ref.watch(poCanApproveProvider);
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersCreate)),
    );
    final places = all
        ? ref.watch(branchesProvider).value ?? const <Branch>[]
        : const <Branch>[];
    final rows = [
      for (final po in orders)
        if (matchesText(_q, [
          poReference(id: po.id, reference: po.reference),
          po.supplierName,
          po.branchName,
        ]))
          po,
    ];
    final waiting = [
      if (payables && canApprove)
        for (final po in orders)
          if (po.status == 'to_approve') po,
    ];
    void open(PurchaseOrder po) => ref.openRecord(context, orderPath(po.id));

    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('purchasing-export'),
          enabled: orders.isNotEmpty,
          rowCount: orders.length,
          onExport: (_) => _export(orders, all: all),
        ),
        primary: canCreate
            ? DashButton(
                key: const ValueKey('purchasing-new-order'),
                label: t('inventory.purchasing.newOrder'),
                icon: 'plus',
                // Under All branches the dialog asks where it is delivered.
                onPressed: () =>
                    showPurchaseOrderDialog(context, branchId: branchId),
              )
            : null,
        search: DashSearch(
          value: _q,
          onChange: (v) => setState(() => _q = v),
          placeholder: t('inventory.purchasing.searchOrders'),
        ),
        filters: [
          ...widget.pills,
          DashSelect<String>(
            key: const ValueKey('po-status-filter'),
            options: [
              DashOption(
                value: allPoStatuses,
                label: t('inventory.purchasing.allStatuses'),
              ),
              for (final s in [
                if (payables) ...[
                  'draft',
                  'to_approve',
                  ...poStatuses.skip(1),
                ] else
                  ...poStatuses,
              ])
                DashOption(value: s, label: poStatusLabel(t, s)),
            ],
            value: _status,
            onChanged: (s) => setState(() => _status = s),
            onOptionIntent: (s) => ref.warm(purchaseOrdersProvider(keyOf(s))),
            semanticLabel: t('inventory.purchasing.status'),
            expand: false,
            width: Space.xxl * 5 + Space.lg,
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xl,
          children: [
            if (waiting.isNotEmpty)
              _WaitingForYou(orders: waiting, onOpen: open),
            DashDataTable<PurchaseOrder>(
              key: const ValueKey('po-table'),
              columns: orderColumns(context, ref, place: all, places: places),
              rows: rows,
              rowKey: (po) => po.id,
              loading: async.awaitingFirst,
              errorMessage: async.errorText(t),
              onRetry: () => ref.invalidate(purchaseOrdersProvider(key)),
              retrying: async.isLoading,
              empty: orders.isEmpty
                  ? DashEmptyState(
                      icon: 'truck',
                      title: t('inventory.purchasing.noOrders'),
                    )
                  : null,
              onRowTap: open,
              onRowIntent: (po) => ref.warm(purchaseOrderProvider(po.id)),
              rowSemanticLabel: (po) =>
                  poReference(id: po.id, reference: po.reference),
              rowActions: (context, po) => OrderRowActions(po: po),
              rowActionsWidth: orderActionsWidth(context, ref, rows),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Waiting for you": the orders over the approval line this person can
/// settle in one tap each.
class _WaitingForYou extends ConsumerWidget {
  const _WaitingForYou({required this.orders, required this.onOpen});

  final List<PurchaseOrder> orders;
  final ValueChanged<PurchaseOrder> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final act = PoActions(context, ref);
    final busy = ref.watch(busyOrdersProvider);
    return Column(
      key: const ValueKey('po-waiting'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        DashSectionHeader(
          title: t('inventory.purchasing.waitingForYou'),
          count: orders.length,
        ),
        DashListCard(
          children: [
            for (final po in orders)
              Padding(
                key: ValueKey('po-waiting-${po.id}'),
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.lg,
                  vertical: Space.sm,
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: Space.md,
                  runSpacing: Space.sm,
                  children: [
                    DashPressable(
                      key: ValueKey('po-waiting-open-${po.id}'),
                      onTap: () => onOpen(po),
                      semanticLabel: poReference(
                        id: po.id,
                        reference: po.reference,
                      ),
                      builder: (context, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            [
                              poReference(id: po.id, reference: po.reference),
                              po.supplierName ?? '—',
                              dashFigure(f.fmtMoney(po.total ?? 0)),
                            ].join(' · '),
                            style: DashType.bodyMedium.copyWith(
                              color: c.textPrimary,
                            ),
                          ),
                          if (po.submittedAt != null)
                            Text(
                              stamped(
                                t,
                                'inventory.purchasing.submittedBy',
                                name: po.submittedByName,
                                when: f.fmtDateTime(po.submittedAt),
                              ),
                              style: DashType.small.copyWith(
                                color: c.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Wrap(
                      spacing: Space.xs,
                      runSpacing: Space.xs,
                      children: [
                        DashButton(
                          key: ValueKey('po-waiting-reject-${po.id}'),
                          label: t('inventory.purchasing.reject'),
                          variant: DashButtonVariant.outline,
                          size: DashButtonSize.compact,
                          onPressed: () => act.reject(
                            po.id,
                            poReference(id: po.id, reference: po.reference),
                          ),
                        ),
                        DashButton(
                          key: ValueKey('po-waiting-approve-${po.id}'),
                          label: t('inventory.purchasing.approve'),
                          icon: 'check',
                          size: DashButtonSize.compact,
                          loading: busy.contains(po.id),
                          onPressed: () => act.approve(po.id),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
