/// The Payments tab: every payment (PY-n), newest first, by status, method
/// and supplier. A draft one can be posted (owner or admin) or cancelled; a
/// posted one reversed.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        PaymentMethod,
        PaymentStatus,
        PostPaymentRequest,
        PutAllocations,
        ReverseRequest,
        SupplierPayment;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'allocations_dialog.dart';
import 'payables_data.dart';
import 'payables_format.dart';

class PaymentsTab extends ConsumerStatefulWidget {
  const PaymentsTab({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends ConsumerState<PaymentsTab> {
  PaymentStatus? _status;
  PaymentMethod? _method;
  String? _supplierId;
  int _page = 0;

  PaymentsKey _key(String? branchId, int size, [int? page]) => (
    orgId: widget.orgId,
    status: _status,
    supplierId: _supplierId,
    branchId: branchId,
    method: _method,
    from: null,
    to: null,
    limit: size,
    offset: (page ?? _page) * size,
  );

  void _reset(VoidCallback change) => setState(() {
    change();
    _page = 0;
  });

  Future<void> _step(Future<Object?> Function() call, String doneKey) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    try {
      await call();
      bus.invalidate(payablesPathFamilies);
      if (mounted) DashToast.success(context, t(doneKey));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _reverse(SupplierPayment p) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final ok = await showDashConfirm(
      context,
      title: t('payables.confirm.reverseTitle', args: {'ref': p.ref}),
      description: t('payables.confirm.reversePayment'),
      confirmLabel: t('payables.action.reverse'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _step(
      () => api.reverseSupplierPayment(
        id: p.id,
        body: ReverseRequest(reason: t('payables.action.reverse')),
      ),
      'payables.toast.reversed',
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final size = DashPageSizeScope.sizeOf(context);
    final key = _key(branchId, size);
    final async = ref.watch(supplierPaymentsProvider(key));
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final authz = ref.watch(authzProvider);
    final canPost = authz.can(Cap.purchasingPaymentsPost);
    final canCreate = authz.can(Cap.purchasingPaymentsCreate);
    final api = ref.read(apiProvider).payables;

    return DashDataTable<SupplierPayment>(
      key: const ValueKey('payments-table'),
      toolbar: Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        children: [
          DashFilterSelect<PaymentStatus>(
            label: t('payables.col.status'),
            allLabel: t('payables.filter.allStatuses'),
            options: [
              for (final s in [
                PaymentStatus.draft,
                PaymentStatus.posted,
                PaymentStatus.reversed,
                PaymentStatus.cancelled,
              ])
                DashOption(value: s, label: paymentStatusLabel(t, s)),
            ],
            value: _status,
            onChanged: (v) => _reset(() => _status = v),
          ),
          DashFilterSelect<PaymentMethod>(
            label: t('payables.col.method'),
            allLabel: t('payables.filter.allMethods'),
            options: [
              for (final m in PaymentMethod.values)
                DashOption(value: m, label: methodLabel(t, m)),
            ],
            value: _method,
            onChanged: (v) => _reset(() => _method = v),
          ),
          DashFilterSelect<String>(
            label: t('payables.col.supplier'),
            allLabel: t('payables.filter.allSuppliers'),
            searchable: true,
            options: [
              for (final s in suppliers.value ?? const [])
                DashOption(value: s.id, label: s.name),
            ],
            value: _supplierId,
            onChanged: (v) => _reset(() => _supplierId = v),
          ),
        ],
      ),
      columns: [
        DashColumn(
          id: 'ref',
          label: t('payables.col.ref'),
          text: (p) => p.ref,
          cell: (context, p) => RefCell(p.ref),
          minWidth: 96,
        ),
        DashColumn(
          id: 'supplier',
          label: t('payables.col.supplier'),
          text: (p) => p.supplierName,
          cell: (context, p) => TwoLineCell(
            p.supplierName,
            p.allocations.isEmpty
                ? t('payables.pay.onAccountOnly')
                : t(
                    'payables.pay.setAgainstRef',
                    args: {
                      'refs': {
                        for (final a in p.allocations) a.toRef,
                      }.join(', '),
                    },
                  ),
          ),
          phone: DashPhoneRole.title,
          minWidth: 200,
        ),
        DashColumn(
          id: 'method',
          label: t('payables.col.method'),
          text: (p) => methodLabel(t, p.method),
          minWidth: 150,
        ),
        DashColumn(
          id: 'date',
          label: t('payables.col.date'),
          text: (p) => p.paidOn ?? p.scheduledFor ?? '',
          cell: (context, p) => Text(
            (p.paidOn ?? p.scheduledFor) == null
                ? '—'
                : f.fmtDate(p.paidOn ?? p.scheduledFor),
            style: DashType.body.copyWith(color: c.textPrimary),
          ),
          minWidth: 120,
        ),
        DashColumn(
          id: 'amount',
          label: t('payables.col.amount'),
          text: (p) => '${p.amount}',
          cell: (context, p) => MoneyCell(p.amount, f),
          numeric: true,
          minWidth: 130,
        ),
        DashColumn(
          id: 'status',
          label: t('payables.col.status'),
          text: (p) => paymentStatusLabel(t, p.status),
          cell: (context, p) => DashStatusPill(
            label: paymentStatusLabel(t, p.status),
            tone: paymentStatusTone(p.status),
          ),
          searchable: false,
          minWidth: 130,
        ),
      ],
      rows: async.value?.items ?? const [],
      rowKey: (p) => p.id,
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(supplierPaymentsProvider(key)),
      retrying: async.isLoading,
      pageIndex: _page,
      total: async.value?.total,
      onPageChanged: (i) => setState(() => _page = i),
      onPageIntent: (i) =>
          ref.warm(supplierPaymentsProvider(_key(branchId, size, i))),
      empty: DashEmptyState(
        icon: 'banknote',
        title: t('payables.empty.payments'),
      ),
      rowActions: !canPost && !canCreate
          ? null
          : (context, p) {
              final items = [
                if (p.status == PaymentStatus.draft && canPost)
                  DashMenuItem(
                    label: t('payables.action.postPayment'),
                    onSelected: () => _step(
                      () => api.postSupplierPayment(
                        id: p.id,
                        body: PostPaymentRequest(),
                      ),
                      'payables.toast.posted',
                    ),
                  ),
                if (p.status == PaymentStatus.draft && canCreate)
                  DashMenuItem(
                    label: t('payables.action.cancelDraft'),
                    destructive: true,
                    onSelected: () => _step(
                      () => api.cancelSupplierPayment(id: p.id),
                      'payables.toast.saved',
                    ),
                  ),
                if ((p.status == PaymentStatus.draft && canCreate) ||
                    (p.status == PaymentStatus.posted && canPost))
                  DashMenuItem(
                    label: t('payables.action.editAllocations'),
                    onSelected: () => showAllocationsDialog(
                      context,
                      orgId: widget.orgId,
                      supplierId: p.supplierId,
                      title: p.ref,
                      capacity: p.amount,
                      current: p.allocations,
                      countsAlready: p.status == PaymentStatus.posted,
                      save: (set) => api.putPaymentAllocations(
                        id: p.id,
                        body: PutAllocations(allocations: set),
                      ),
                    ),
                  ),
                if (p.status == PaymentStatus.posted && canPost)
                  DashMenuItem(
                    label: t('payables.action.reverse'),
                    destructive: true,
                    onSelected: () => _reverse(p),
                  ),
              ];
              if (items.isEmpty) return const SizedBox.shrink();
              return DashMenu(
                key: ValueKey('payment-menu-${p.id}'),
                items: items,
                builder: (context, ctl) => DashIconButton(
                  icon: 'more-horizontal',
                  semanticLabel: t('common.moreActions'),
                  onPressed: ctl.toggle,
                ),
              );
            },
    );
  }
}
