/// Supplier payments as a table, with what can be done to each: on Bills &
/// payments and on a supplier's own page.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        PaymentStatus,
        PostPaymentRequest,
        PutAllocations,
        ReverseRequest,
        SupplierPayment;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/reason_dialog.dart';
import 'allocations_dialog.dart';
import 'docs_table.dart' show DocsPaging;
import 'payables_data.dart';
import 'payables_format.dart';

/// "Set against BL-3, BL-5", or "On account".
String paymentAgainst(Translator t, SupplierPayment p) {
  final refs = {
    for (final a in p.allocations)
      if (a.releasedOn == null) a.toRef,
  };
  return refs.isEmpty
      ? t('payables.pay.onAccountOnly')
      : t('payables.pay.setAgainstRef', args: {'refs': refs.join(', ')});
}

/// The day it was paid, or is to be, else when it was written.
Object paymentDay(SupplierPayment p) =>
    p.paidOn ?? p.scheduledFor ?? p.createdAt;

class PaymentsTable extends ConsumerWidget {
  const PaymentsTable({
    required this.orgId,
    required this.paymentsKey,
    required this.empty,
    this.withSupplier = true,
    this.paging,
    super.key,
  });

  final String orgId;
  final PaymentsKey paymentsKey;
  final Widget? empty;
  final bool withSupplier;
  final DocsPaging? paging;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final async = ref.watch(supplierPaymentsProvider(paymentsKey));
    final authz = ref.watch(authzProvider);
    final canPost = authz.can(Cap.purchasingPaymentsPost);
    final canCreate = authz.can(Cap.purchasingPaymentsCreate);
    return DashDataTable<SupplierPayment>(
      key: const ValueKey('payments-table'),
      columns: [
        DashColumn(
          id: 'ref',
          label: t('payables.col.ref'),
          text: (p) => p.ref,
          cell: (context, p) => RefCell(p.ref),
          phone: DashPhoneRole.title,
          minWidth: 96,
        ),
        DashColumn(
          id: 'supplier',
          label: withSupplier
              ? t('payables.col.supplier')
              : t('payables.col.setAgainst'),
          text: (p) => withSupplier ? p.supplierName : paymentAgainst(t, p),
          cell: withSupplier
              ? (context, p) =>
                    TwoLineCell(p.supplierName, paymentAgainst(t, p))
              : null,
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
          text: (p) => f.fmtDate(paymentDay(p)),
          numeric: true,
          minWidth: 120,
        ),
        DashColumn(
          id: 'amount',
          label: t('payables.col.amount'),
          text: (p) => f.fmtMoney(p.amount),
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
          minWidth: 130,
        ),
      ],
      rows: async.value?.items ?? const [],
      rowKey: (p) => p.id,
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(supplierPaymentsProvider(paymentsKey)),
      retrying: async.isLoading,
      pageIndex: paging?.page,
      total: paging?.total,
      onPageChanged: paging?.onPage,
      onPageIntent: paging?.onIntent,
      empty: empty,
      rowActions: !canPost && !canCreate
          ? null
          : (context, p) => _PaymentActions(
              orgId: orgId,
              payment: p,
              canPost: canPost,
              canCreate: canCreate,
            ),
      rowActionsWidth: canPost
          ? DashMetrics.target * 4 + 16
          : DashMetrics.target + 16,
    );
  }
}

class _PaymentActions extends ConsumerStatefulWidget {
  const _PaymentActions({
    required this.orgId,
    required this.payment,
    required this.canPost,
    required this.canCreate,
  });

  final String orgId;
  final SupplierPayment payment;
  final bool canPost;
  final bool canCreate;

  @override
  ConsumerState<_PaymentActions> createState() => _PaymentActionsState();
}

class _PaymentActionsState extends ConsumerState<_PaymentActions> {
  bool _busy = false;

  Future<bool> _step(Future<Object?> Function() call, String doneKey) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await call();
      bus.invalidate(payablesPathFamilies);
      if (mounted) DashToast.success(context, t(doneKey));
      return true;
    } on Object catch (e) {
      if (isStaleRefusal(e)) bus.invalidate(payablesPathFamilies);
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final api = ref.read(apiProvider).payables;
    final p = widget.payment;
    final draft = p.status == PaymentStatus.draft;
    final posted = p.status == PaymentStatus.posted;
    final name = '${p.supplierName} · ${f.fmtMoney(p.amount)}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (draft && widget.canPost)
          DashButton(
            key: ValueKey('payment-post-${p.id}'),
            label: t('payables.action.postPayment'),
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            loading: _busy,
            onPressed: () => _step(
              () =>
                  api.postSupplierPayment(id: p.id, body: PostPaymentRequest()),
              'payables.toast.posted',
            ),
          ),
        DashRowMenu(
          key: ValueKey('payment-menu-${p.id}'),
          name: name,
          acts: [
            if ((draft && widget.canCreate) || (posted && widget.canPost))
              DashAct(
                label: t('payables.action.editAllocations'),
                icon: 'pencil',
                run: () => showAllocationsDialog(
                  context,
                  orgId: widget.orgId,
                  supplierId: p.supplierId,
                  title: p.ref,
                  capacity: p.amount,
                  current: p.allocations,
                  countsAlready: !draft,
                  save: (set) => api.putPaymentAllocations(
                    id: p.id,
                    body: PutAllocations(allocations: set),
                  ),
                ),
              ),
            if (draft && widget.canCreate)
              DashAct(
                label: t('payables.action.cancelDraft'),
                icon: 'ban',
                danger: true,
                run: () async {
                  final sure = await dashConfirm(
                    context,
                    title: t(
                      'payables.confirm.cancelDraft',
                      args: {'name': name},
                    ),
                    text: t('payables.confirm.cancelDraftBody'),
                    verb: t('payables.action.cancelDraft'),
                    danger: true,
                  );
                  if (sure && mounted) {
                    await _step(
                      () => api.cancelSupplierPayment(id: p.id),
                      'payables.toast.saved',
                    );
                  }
                },
              ),
            if (posted && widget.canPost)
              DashAct(
                label: t('payables.action.reverse'),
                icon: 'undo-2',
                danger: true,
                run: () => showReasonDialog(
                  context,
                  title: t(
                    'payables.confirm.reverseTitle',
                    args: {'ref': p.ref},
                  ),
                  description: t('payables.confirm.reversePayment'),
                  label: t('payables.field.reason'),
                  confirmLabel: t('payables.action.reverse'),
                  required: true,
                  destructive: true,
                  onConfirm: (reason) => _step(
                    () => api.reverseSupplierPayment(
                      id: p.id,
                      body: ReverseRequest(reason: reason),
                    ),
                    'payables.toast.reversed',
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
