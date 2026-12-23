/// `/inventory/purchasing` (web `purchasing-page.tsx`): Orders (and what went
/// back), Reorder, Suppliers (and everyone's prices). An order and a supplier
/// each open as a page.
///
/// The open tab and view are in the address (`?tab=`, `?view=`); `?newFor=`
/// opens New purchase order for that supplier, once.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/no_org.dart';
import '../shared/page_parts.dart';
import 'orders_tab.dart';
import 'price_lists_tab.dart';
import 'purchase_order_dialog.dart';
import 'purchasing_data.dart';
import 'reorder_tab.dart';
import 'returns_tab.dart';
import 'suppliers_tab.dart';

class PurchasingPage extends ConsumerStatefulWidget {
  const PurchasingPage({super.key});

  @override
  ConsumerState<PurchasingPage> createState() => _PurchasingPageState();
}

class _PurchasingPageState extends ConsumerState<PurchasingPage> {
  /// One frame whichever tab is open: the tab row keeps its place.
  final _frame = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final supplier = context.pageParam('newFor');
    if (supplier != null) _orderFor(supplier);
  }

  /// "Goods bought without an order?" on a new bill comes here to record
  /// that order: opens the form once, and forgets the ask.
  void _orderFor(String supplierId) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || context.pageParam('newFor') != supplierId) return;
        context.setPageParams({'newFor': null});
        if (!ref.read(authzProvider).can(Cap.purchasingOrdersCreate)) return;
        showPurchaseOrderDialog(
          context,
          branchId: ref.read(currentScopeProvider).branchId,
          prefill: PurchaseOrderPrefill(supplierId: supplierId),
        );
      });

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) {
      return InventoryNoOrgPage(title: t('inventory.purchasing.title'));
    }
    final a = ref.watch(authzProvider);
    final canOrders = a.can(Cap.purchasingOrdersRead);
    final canSuppliers = a.can(Cap.purchasingSuppliersRead);
    final payables = ref.watch(poPayablesProvider);
    final canPrices = payables && a.can(Cap.purchasingPricesRead);

    // The page opens for someone who sees only orders or only suppliers:
    // their first tab, never a refused list.
    final wanted = context.pageParam('tab');
    final tab = wanted == 'suppliers' && canSuppliers || !canOrders
        ? 'suppliers'
        : wanted == 'reorder'
        ? 'reorder'
        : 'orders';
    final view = context.pageParam('view');
    final returns = tab == 'orders' && view == 'returns' && payables;
    final prices = tab == 'suppliers' && view == 'prices' && canPrices;

    List<Widget> pills(String other, String main, String second, bool on) => [
      DashSegmentedControl<bool>(
        key: const ValueKey('purchasing-view'),
        semanticLabel: t('inventory.purchasing.show'),
        options: [
          DashOption(value: false, label: t(main)),
          DashOption(value: true, label: t(second)),
        ],
        value: on,
        onChanged: (v) => context.setPageParams({'view': v ? other : null}),
      ),
    ];
    final orderPills = !payables
        ? const <Widget>[]
        : pills(
            'returns',
            'inventory.purchasing.ordersTab',
            'inventory.purchasing.returns',
            returns,
          );
    final supplierPills = !canPrices
        ? const <Widget>[]
        : pills(
            'prices',
            'inventory.purchasing.suppliers',
            'inventory.purchasing.allPrices',
            prices,
          );

    Widget frame(TabParts p) => DashListPage(
      key: _frame,
      title: t('inventory.purchasing.title'),
      description: t('inventory.purchasing.subtitle'),
      exportButton: p.exportButton,
      primary: p.primary,
      more: p.more,
      tabs: DashTabs<String>(
        value: tab,
        onChange: (v) => context.setPageParams({'tab': v, 'view': null}),
        onIntent: (v) {
          if (v == 'reorder') {
            ref.warm(
              reorderSuggestionsProvider(
                ref.read(currentScopeProvider).scopeBranchId,
              ),
            );
          }
        },
        items: [
          DashTab(
            value: 'orders',
            label: t('inventory.purchasing.ordersTab'),
            hidden: !canOrders,
          ),
          DashTab(
            value: 'reorder',
            label: t('inventory.purchasing.reorder'),
            hidden: !canOrders,
          ),
          DashTab(
            value: 'suppliers',
            label: t('inventory.purchasing.suppliers'),
            hidden: !canSuppliers,
          ),
        ],
      ),
      search: p.search,
      filters: p.filters,
      figures: p.figures,
      child: p.child,
    );

    return DashPageScope(
      branch: tab != 'suppliers',
      dates: false,
      child: switch (tab) {
        'suppliers' when prices => PriceListsTab(
          orgId: orgId,
          frame: frame,
          pills: supplierPills,
        ),
        'suppliers' => SuppliersTab(
          orgId: orgId,
          frame: frame,
          pills: supplierPills,
        ),
        'reorder' => ReorderTab(frame: frame),
        _ when returns => ReturnsTab(
          orgId: orgId,
          frame: frame,
          pills: orderPills,
        ),
        _ => OrdersTab(frame: frame, pills: orderPills),
      },
    );
  }
}
