/// `/inventory/suppliers/:supplierId` (web `supplier-page.tsx`): one supplier.
/// Who they are, what they charge, what was ordered, billed and paid, and the
/// statement, each on its tab (`?tab=`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DocKind, PurchaseOrder, Supplier;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../payables/docs_table.dart';
import '../payables/payables_data.dart';
import '../payables/payment_dialog.dart';
import '../payables/payments_table.dart';
import '../payables/statement_tab.dart';
import '../shared/inventory_data.dart';
import '../shared/page_parts.dart';
import 'order_columns.dart';
import 'price_lists_tab.dart';
import 'purchase_order_dialog.dart';
import 'purchasing_data.dart';
import 'supplier_form.dart';

class SupplierPage extends ConsumerStatefulWidget {
  const SupplierPage({required this.supplierId, super.key});

  final String supplierId;

  @override
  ConsumerState<SupplierPage> createState() => _SupplierPageState();
}

class _SupplierPageState extends ConsumerState<SupplierPage> {
  final _frame = GlobalKey();

  Future<void> _delete(Supplier s) async {
    final t = ref.read(tProvider);
    final sure = await dashConfirm(
      context,
      title: t(
        'inventory.purchasing.deleteSupplierConfirm',
        args: {'name': s.name},
      ),
      text: t('inventory.purchasing.deleteSupplierConsequence'),
      verb: t('common.delete'),
      danger: true,
    );
    if (!sure || !mounted) return;
    final bus = ref.read(realtimeBusProvider);
    try {
      await ref.read(apiProvider).purchasing.deleteSupplier(id: s.id);
      if (mounted) {
        DashToast.success(context, t('common.done'));
        GoRouter.of(
          context,
        ).go(context.scopedTo('/inventory/purchasing', {'tab': 'suppliers'}));
      }
      // The page is on its way out: it must not say "no longer in your list".
      bus.invalidate(inventoryPathFamilies);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider) ?? '';
    final a = ref.watch(authzProvider);
    final payables = ref.watch(poPayablesProvider);
    final async = ref.watch(inventorySuppliersProvider(orgId));
    final supplier = async.value
        ?.where((s) => s.id == widget.supplierId)
        .firstOrNull;

    final can = {
      'details': true,
      'prices': payables && a.can(Cap.purchasingPricesRead),
      'orders': a.can(Cap.purchasingOrdersRead),
      'bills':
          payables &&
          (a.can(Cap.purchasingBillsRead) || a.can(Cap.purchasingPaymentsRead)),
      'statement': payables && a.can(Cap.purchasingStatementsRead),
    };
    final wanted = context.pageParam('tab');
    final tab = can[wanted] ?? false ? wanted! : 'details';

    Widget frame(TabParts p) {
      final buttons = [?p.exportButton, ?p.primary];
      return DashRecordPage(
        key: _frame,
        back: recordBack(
          context,
          ref,
          path: supplierPath(widget.supplierId),
          fallback: '/inventory/purchasing',
          label: t('inventory.purchasing.suppliers'),
        ),
        title: supplier?.name ?? '',
        status: supplier != null && !supplier.isActive
            ? DashStatusPill(label: t('common.inactive'))
            : null,
        subtitle: [
          ?supplier?.contactName,
          // Its "+20" stays in front in Arabic.
          if (supplier?.phone case final phone?) ltr(phone),
        ].join(' · '),
        primary: buttons.isEmpty
            ? null
            : Wrap(spacing: Space.sm, runSpacing: Space.sm, children: buttons),
        more: [
          if (supplier != null && a.can(Cap.purchasingSuppliersDelete))
            DashAct(
              label: t('common.delete'),
              icon: 'trash-2',
              danger: true,
              run: () => _delete(supplier),
            ),
        ],
        tabs: DashTabs<String>(
          value: tab,
          onChange: (v) =>
              context.setPageParams({'tab': v == 'details' ? null : v}),
          items: [
            for (final (k, label) in [
              ('details', 'common.details'),
              ('prices', 'inventory.purchasing.prices'),
              ('orders', 'inventory.purchasing.ordersTab'),
              ('bills', 'payables.title'),
              ('statement', 'payables.tabs.statement'),
            ])
              DashTab(value: k, label: t(label), hidden: !can[k]!),
          ],
        ),
        loading: async.awaitingFirst,
        error: async.failedFirst
            ? async.error
            : async.hasValue && supplier == null
            ? t('inventory.purchasing.supplierNotFound')
            : null,
        onRetry: () => ref.invalidate(inventorySuppliersProvider(orgId)),
        retrying: async.isLoading,
        child: p.child,
      );
    }

    return DashPageScope(
      branch: tab == 'orders' || tab == 'bills' || tab == 'statement',
      dates: tab == 'statement',
      child: supplier == null
          ? frame(const TabParts(child: SizedBox.shrink()))
          : switch (tab) {
              'prices' => PriceListsTab(
                orgId: orgId,
                supplierId: supplier.id,
                frame: frame,
              ),
              'orders' => _Orders(supplierId: supplier.id, frame: frame),
              'bills' => _Bills(
                orgId: orgId,
                supplierId: supplier.id,
                frame: frame,
              ),
              'statement' => StatementTab(
                supplierId: supplier.id,
                frame: frame,
              ),
              _ => frame(
                TabParts(
                  child: _Details(
                    key: ValueKey(supplier.id),
                    orgId: orgId,
                    supplier: supplier,
                  ),
                ),
              ),
            },
    );
  }
}

/// Who they are and what their bills start from: one form, one Save. It
/// follows a refresh of the supplier until the person types.
class _Details extends ConsumerStatefulWidget {
  const _Details({required this.orgId, required this.supplier, super.key});

  final String orgId;
  final Supplier supplier;

  @override
  ConsumerState<_Details> createState() => _DetailsState();
}

class _DetailsState extends ConsumerState<_Details> {
  SupplierValues? _draft;
  bool _busy = false;
  String? _error;

  Future<void> _save(SupplierValues values) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(apiProvider)
          .purchasing
          .updateSupplier(
            id: widget.supplier.id,
            body: updateSupplierBody(
              values,
              widget.supplier,
              payables: ref.read(poPayablesProvider),
            ),
          );
      bus.invalidate(inventoryPathFamilies);
      if (!mounted) return;
      // What was saved shows until the list comes back with it.
      final fresh = ref.read(inventorySuppliersProvider(widget.orgId).future);
      DashToast.success(context, t('common.savedChanges'));
      await fresh.then<void>((_) {}, onError: (_) {});
      if (mounted) {
        setState(() {
          _busy = false;
          if (_draft == values) _draft = null;
        });
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorMessage(e, t);
      });
      DashToast.error(context, _error!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final payables = ref.watch(poPayablesProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingSuppliersEdit)),
    );
    final start = SupplierValues.of(widget.supplier);
    final values = _draft ?? start;
    void change(SupplierValues v) => setState(() => _draft = v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xl,
      children: [
        DashFormSection(
          title: t('inventory.purchasing.contact'),
          children: [
            SupplierContactFields(
              values: values,
              onChange: change,
              enabled: canEdit,
            ),
            DashSwitchField(
              key: const ValueKey('supplier-active'),
              label: t('inventory.purchasing.supplierActive'),
              description: t('inventory.purchasing.supplierActiveHint'),
              value: values.active,
              enabled: canEdit,
              onChanged: (v) => change(values.copyWith(active: v)),
            ),
          ],
        ),
        if (payables)
          DashFormSection(
            title: t('payables.title'),
            hint: t('inventory.purchasing.billingHint'),
            children: [
              SupplierBillingFields(
                orgId: widget.orgId,
                values: values,
                onChange: change,
                enabled: canEdit,
              ),
            ],
          ),
        if (canEdit)
          DashSaveBar(
            dirty: _draft != null && _draft != start,
            busy: _busy,
            error: _error,
            onSave: values.ready(payables: payables)
                ? () => _save(values)
                : null,
            onDiscard: () => setState(() {
              _draft = null;
              _error = null;
            }),
          ),
      ],
    );
  }
}

class _Orders extends ConsumerWidget {
  const _Orders({required this.supplierId, required this.frame});

  final String supplierId;
  final TabFrame frame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final key = (branchId: branchId ?? allBranchesId, status: null);
    final async = ref.watch(purchaseOrdersProvider(key));
    final rows = [
      for (final po in async.value ?? const <PurchaseOrder>[])
        if (po.supplierId == supplierId) po,
    ];
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersCreate)),
    );
    return frame(
      TabParts(
        primary: canCreate
            ? DashButton(
                key: const ValueKey('supplier-new-order'),
                label: t('inventory.purchasing.newOrder'),
                icon: 'plus',
                onPressed: () => showPurchaseOrderDialog(
                  context,
                  branchId: branchId,
                  prefill: PurchaseOrderPrefill(supplierId: supplierId),
                ),
              )
            : null,
        child: DashDataTable<PurchaseOrder>(
          key: const ValueKey('po-table'),
          columns: orderColumns(
            context,
            ref,
            supplier: false,
            place: branchId == null,
          ),
          rows: rows,
          rowKey: (po) => po.id,
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(purchaseOrdersProvider(key)),
          retrying: async.isLoading,
          onRowTap: (po) => ref.openRecord(context, orderPath(po.id)),
          onRowIntent: (po) => ref.warm(purchaseOrderProvider(po.id)),
          rowActions: (context, po) => OrderRowActions(po: po),
          rowActionsWidth: orderActionsWidth(context, ref, rows),
          empty: DashEmptyState(
            icon: 'truck',
            title: t('inventory.purchasing.noOrders'),
          ),
        ),
      ),
    );
  }
}

/// The money side of what was ordered: bills, debit notes and payments.
class _Bills extends ConsumerWidget {
  const _Bills({
    required this.orgId,
    required this.supplierId,
    required this.frame,
  });

  final String orgId;
  final String supplierId;
  final TabFrame frame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final a = ref.watch(authzProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final docsKey = (
      orgId: orgId,
      kind: null as DocKind?,
      status: null,
      supplierId: supplierId,
      branchId: branchId,
      payState: null,
      onHold: null,
      from: null,
      to: null,
      q: null,
      limit: payablesAll,
      offset: 0,
    );
    final paymentsKey = (
      orgId: orgId,
      status: null,
      supplierId: supplierId,
      branchId: branchId,
      method: null,
      from: null,
      to: null,
      limit: payablesAll,
      offset: 0,
    );
    Widget section(Widget header, Widget table) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [header, table],
    );
    return frame(
      TabParts(
        primary: a.can(Cap.purchasingBillsCreate)
            ? DashButton(
                key: const ValueKey('supplier-new-bill'),
                label: t('payables.action.newBill'),
                icon: 'plus',
                onPressed: () => startNewBill(
                  context,
                  ref,
                  orgId: orgId,
                  supplierId: supplierId,
                ),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xl,
          children: [
            if (a.can(Cap.purchasingBillsRead))
              section(
                DashSectionHeader(
                  title: t('payables.tabs.billsAndNotes'),
                  count: ref.watch(
                    supplierDocsProvider(docsKey).select((x) => x.value?.total),
                  ),
                ),
                DocsTable(
                  orgId: orgId,
                  docsKey: docsKey,
                  withSupplier: false,
                  empty: DashEmptyState(
                    icon: 'file-text',
                    title: t('payables.empty.bills'),
                  ),
                ),
              ),
            if (a.can(Cap.purchasingPaymentsRead))
              section(
                DashSectionHeader(
                  title: t('payables.tabs.payments'),
                  count: ref.watch(
                    supplierPaymentsProvider(
                      paymentsKey,
                    ).select((x) => x.value?.total),
                  ),
                  trailing: a.can(Cap.purchasingPaymentsCreate)
                      ? DashButton(
                          key: const ValueKey('supplier-new-payment'),
                          label: t('payables.action.newPayment'),
                          icon: 'plus',
                          variant: DashButtonVariant.outline,
                          size: DashButtonSize.compact,
                          onPressed: () => showPaymentDialog(
                            context,
                            orgId: orgId,
                            supplierId: supplierId,
                          ),
                        )
                      : null,
                ),
                PaymentsTable(
                  orgId: orgId,
                  paymentsKey: paymentsKey,
                  withSupplier: false,
                  empty: DashEmptyState(
                    icon: 'banknote',
                    title: t('payables.empty.payments'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
