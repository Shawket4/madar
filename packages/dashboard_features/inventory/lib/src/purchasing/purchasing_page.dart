/// `/inventory/purchasing` (INV-PUR-001…027, -058…062, -072; web
/// `src/features/inventory/purchasing-page.tsx`): purchase orders, suppliers
/// and the Reorder suggestions, with the New purchase order, Receive and
/// supplier dialogs.
///
/// No control here is gated by capability (INV-PUR-062): a person missing
/// one sees the read's 403 in that table's error state, or the write's 403
/// in a toast. The tab and the status filter are kept on screen (never in
/// the URL) and across scope changes.
library;

import 'package:dashboard_api/dashboard_api.dart' show PurchaseOrder, Supplier;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart' show poStatuses;
import '../shared/no_org.dart';
import 'orders_tab.dart';
import 'purchase_order_dialog.dart';
import 'purchasing_data.dart';
import 'price_lists_tab.dart';
import 'purchasing_widgets.dart';
import 'reorder_tab.dart';
import 'returns_tab.dart';
import 'supplier_dialog.dart';
import 'suppliers_tab.dart';

/// The page's tabs.
enum PurchasingView { orders, suppliers, reorder, prices, returns }

class PurchasingPage extends ConsumerStatefulWidget {
  const PurchasingPage({super.key});

  @override
  ConsumerState<PurchasingPage> createState() => _PurchasingPageState();
}

class _PurchasingPageState extends ConsumerState<PurchasingPage>
    with DashRememberedState {
  PurchasingView _view = PurchasingView.orders;
  String _status = allPoStatuses;
  bool _exporting = false;

  // ── memory: the tab and the status filter come back with the page,
  // `DashRememberedState`. ──

  @override
  String get memoryKey => 'inventory.purchasing';

  @override
  Map<String, Object?> get rememberedValues => {
    'view': _view.name,
    'status': _status,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _view = m.enumOr('view', PurchasingView.values, PurchasingView.orders);
    final status = m.string('status');
    _status =
        status != null &&
            (poStatuses.contains(status) || status == 'to_approve')
        ? status
        : allPoStatuses;
  }

  Future<void> _export({
    required PurchasingView view,
    required List<PurchaseOrder> orders,
    required List<Supplier> suppliers,
  }) async {
    final t = ref.read(tProvider);
    final logo = exportLogoUrl(ref.read(publicBrandProvider).value);
    // Both lists are whole (unpaged), and the orders already carry the
    // status filter: what the tab shows is what the file holds. The Reorder
    // tab exports the suppliers, as the web does.
    final ExcelConfig config;
    if (view == PurchasingView.orders) {
      config = ExcelConfig(
        filename: 'Madar-PurchaseOrders',
        logoUrl: logo,
        sheets: [
          ExcelSheet<Object?>(
            name: t('inventory.purchasing.orders'),
            title: t('inventory.purchasing.orders'),
            rows: orders,
            columns: [
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.reference'),
                accessor: (r) {
                  final po = r! as PurchaseOrder;
                  return poReference(id: po.id, reference: po.reference);
                },
                type: ExcelColumnType.text,
                width: 20,
              ),
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.supplier'),
                accessor: (r) => (r! as PurchaseOrder).supplierName ?? '—',
                type: ExcelColumnType.text,
                width: 22,
              ),
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.status'),
                accessor: (r) => poStatusLabel(t, (r! as PurchaseOrder).status),
                type: ExcelColumnType.text,
                width: 16,
              ),
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.expectedAt'),
                accessor: (r) {
                  final at = (r! as PurchaseOrder).expectedAt;
                  return at == null ? '' : isoString(at);
                },
                type: ExcelColumnType.date,
                width: 16,
              ),
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.createdAt'),
                accessor: (r) => isoString((r! as PurchaseOrder).createdAt),
                type: ExcelColumnType.date,
                width: 16,
              ),
            ],
          ),
        ],
      );
    } else {
      config = ExcelConfig(
        filename: 'Madar-Suppliers',
        logoUrl: logo,
        sheets: [
          ExcelSheet<Object?>(
            name: t('inventory.purchasing.suppliers'),
            title: t('inventory.purchasing.suppliers'),
            rows: suppliers,
            columns: [
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.supplier'),
                accessor: (r) => (r! as Supplier).name,
                type: ExcelColumnType.text,
                width: 26,
              ),
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.contactName'),
                accessor: (r) => (r! as Supplier).contactName ?? '—',
                type: ExcelColumnType.text,
                width: 22,
              ),
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.email'),
                accessor: (r) => (r! as Supplier).email ?? '—',
                type: ExcelColumnType.text,
                width: 26,
              ),
              ExcelColumn<Object?>(
                header: t('inventory.purchasing.phone'),
                accessor: (r) => (r! as Supplier).phone ?? '—',
                type: ExcelColumnType.text,
                width: 18,
              ),
              ExcelColumn<Object?>(
                header: t('common.status'),
                accessor: (r) => (r! as Supplier).isActive
                    ? t('common.active')
                    : t('common.inactive'),
                type: ExcelColumnType.text,
                width: 12,
              ),
            ],
          ),
        ],
      );
    }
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
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) {
      return InventoryNoOrgPage(title: t('inventory.purchasing.title'));
    }
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final allBranches = branchId == null;
    final scopeBranchId = branchId ?? allBranchesId;

    final suppliers = ref.watch(inventorySuppliersProvider(orgId));
    // The PO dialog's ingredient picker reads the same cache.
    ref.watch(inventoryCatalogProvider(orgId));
    final ordersKey = (
      branchId: scopeBranchId,
      status: _status == allPoStatuses ? null : _status,
    );
    final orders = ref.watch(purchaseOrdersProvider(ordersKey));

    // Reorder works under All branches too (the nil UUID, a Place column).
    // Price lists and Returns exist only with payables on.
    final payables = ref.watch(poPayablesProvider);
    final view =
        !payables &&
            (_view == PurchasingView.prices || _view == PurchasingView.returns)
        ? PurchasingView.orders
        : _view;

    final exportable = view == PurchasingView.orders
        ? orders.value ?? const <PurchaseOrder>[]
        : suppliers.value ?? const <Supplier>[];

    // Only what the server would take (purchase_orders:create,
    // suppliers:create): a read-only role sees no write (FDASH-W2-8).
    final canCreatePo = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersCreate)),
    );
    final canCreateSupplier = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingSuppliersCreate)),
    );

    return DashPageScaffold(
      title: t('inventory.purchasing.title'),
      actions: [
        DashExportButton(
          key: const ValueKey('purchasing-export'),
          loading: _exporting,
          enabled: exportable.isNotEmpty,
          rowCount: exportable.length,
          onExport: (_) => _export(
            view: view,
            orders: orders.value ?? const [],
            suppliers: suppliers.value ?? const [],
          ),
        ),
        if (view == PurchasingView.orders && canCreatePo)
          DashButton(
            key: const ValueKey('purchasing-new-order'),
            label: t('inventory.purchasing.newOrder'),
            icon: 'plus-circle',
            // Under All branches the dialog asks where it is delivered.
            onPressed: () =>
                showPurchaseOrderDialog(context, branchId: branchId),
          )
        else if (view == PurchasingView.suppliers && canCreateSupplier)
          DashButton(
            key: const ValueKey('purchasing-new-supplier'),
            label: t('inventory.purchasing.newSupplier'),
            icon: 'plus-circle',
            onPressed: () => showSupplierDialog(context, orgId: orgId),
          ),
      ],
      tabs: PurchasingTabStrip<PurchasingView>(
        key: const ValueKey('purchasing-tabs'),
        tabs: [
          PurchasingTab(
            value: PurchasingView.orders,
            label: t('inventory.purchasing.orders'),
            icon: 'truck',
          ),
          PurchasingTab(
            value: PurchasingView.suppliers,
            label: t('inventory.purchasing.suppliers'),
            icon: 'users',
          ),
          PurchasingTab(
            value: PurchasingView.reorder,
            label: t('inventory.purchasing.reorder'),
            icon: 'trending-down',
          ),
          if (payables) ...[
            PurchasingTab(
              value: PurchasingView.prices,
              label: t('inventory.purchasing.priceLists'),
              icon: 'tag',
            ),
            PurchasingTab(
              value: PurchasingView.returns,
              label: t('inventory.purchasing.returns'),
              icon: 'undo-2',
            ),
          ],
        ],
        value: view,
        onChanged: (v) => setState(() => _view = v),
        // Orders and Suppliers are read already; Reorder only once opened.
        onIntent: (v) {
          if (v == PurchasingView.reorder) {
            ref.warm(reorderSuggestionsProvider(scopeBranchId));
          }
        },
      ),
      body: switch (view) {
        PurchasingView.orders => PurchaseOrdersTab(
          ordersKey: ordersKey,
          allBranches: allBranches,
          status: _status,
          onStatus: (s) => setState(() => _status = s),
        ),
        PurchasingView.suppliers => SuppliersTab(orgId: orgId),
        PurchasingView.reorder => ReorderTab(
          branchId: scopeBranchId,
          allBranches: allBranches,
        ),
        PurchasingView.prices => PriceListsTab(orgId: orgId),
        PurchasingView.returns => ReturnsTab(
          branchId: scopeBranchId,
          allBranches: allBranches,
        ),
      },
    );
  }
}
