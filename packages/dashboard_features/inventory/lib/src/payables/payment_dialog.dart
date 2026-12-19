/// The payment dialog: a supplier, how it is paid, how much, and which open
/// bills it settles. The preview sets the amount against the oldest due bill
/// first (the person may change any line); what is left stays on account.
///
/// Cash from a till posts at once and writes a pay-out on that till (it must
/// be open). Someone without `purchasing.payments.post` (a branch manager)
/// only RECORDS the payment as a draft the owner or an admin posts.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AllocationInput, CreateSupplierPayment, PaymentMethod, Till;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'doc_form.dart'
    show DialogRefusal, branchTagOptions, defaultBranchTag, isOrgWide;
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';

Future<bool?> showPaymentDialog(
  BuildContext context, {
  required String orgId,
  String? supplierId,
}) => showDashDialog<bool>(
  context,
  width: 680,
  builder: (_) => PaymentDialog(orgId: orgId, supplierId: supplierId),
);

const List<PaymentMethod> _methods = [
  PaymentMethod.bankTransfer,
  PaymentMethod.instapay,
  PaymentMethod.cheque,
  PaymentMethod.wallet,
  PaymentMethod.safeCash,
  PaymentMethod.tillCash,
];

class PaymentDialog extends ConsumerStatefulWidget {
  const PaymentDialog({required this.orgId, this.supplierId, super.key});

  final String orgId;
  final String? supplierId;

  @override
  ConsumerState<PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends ConsumerState<PaymentDialog> {
  final _keys = AttemptKeys();
  late String? _supplierId = widget.supplierId;
  PaymentMethod _method = PaymentMethod.bankTransfer;
  String? _branchId;
  String? _tillId;
  int? _amount;
  String? _date;
  String _reference = '';
  final Map<String, int> _edits = {};
  bool _busy = false;
  String? _refusal;
  bool _branchPicked = false;

  /// The branch in force: the person's pick, else the default for them.
  String? _effBranch() {
    if (_branchPicked) return _branchId;
    return defaultBranchTag(
      orgWide: isOrgWide(ref.read(authzProvider)),
      scopeBranchId: ref.read(currentScopeProvider).branchId,
      branchIds: [
        for (final b in ref.read(activeBranchesProvider) ?? const []) b.id,
      ],
    );
  }

  List<OpenLine> _open(List<dynamic> groups) => [
    for (final g in groups)
      for (final l in g.lines)
        if (l.residual > 0)
          OpenLine(
            installmentId: l.installmentId,
            docId: l.docId,
            ref: l.ref,
            dueDate: l.dueDate,
            residual: l.residual,
          ),
  ];

  Future<void> _save(String date, List<AllocationRow> rows, bool posts) async {
    final sid = _supplierId;
    final amount = _amount;
    if (sid == null || amount == null || amount <= 0) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final payload = allocationsPayload(rows);
    final act = {
      'org': widget.orgId,
      'supplier': sid,
      'method': _method.value,
      'till': _tillId,
      'amount': amount,
      'date': date,
      'ref': _reference.trim(),
      'alloc': [for (final a in payload) '${a.installmentId}:${a.amount}'],
    };
    setState(() => _busy = true);
    try {
      await api.createSupplierPayment(
        orgId: widget.orgId,
        body: CreateSupplierPayment(
          supplierId: sid,
          method: _method,
          amount: amount,
          branchId: _effBranch(),
          tillId: _method == PaymentMethod.tillCash ? _tillId : null,
          paidOn: date,
          reference: _reference.trim().isEmpty ? null : _reference.trim(),
          post: posts,
          // Untouched preview = the intent "oldest due first": the server
          // applies it when the payment posts, over every open bill of the
          // supplier (central ones too, which a branch manager cannot list).
          // Edited = this exact list.
          autoAllocate: _edits.isEmpty,
          allocations: _edits.isEmpty
              ? null
              : [
                  for (final a in payload)
                    AllocationInput(
                      installmentId: a.installmentId,
                      amount: a.amount,
                    ),
                ],
          clientRef: _keys.keyFor(act),
        ),
      );
      _keys.settle(act);
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      DashToast.success(
        context,
        t(posts ? 'payables.toast.posted' : 'payables.toast.saved'),
      );
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _refusal = errorMessage(e, t);
      });
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final today = context.dashFormats.today();
    final date = _date ?? ymd(today);
    final canPost = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingPaymentsPost)),
    );
    final posts = paymentPostsAtOnce(canPost: canPost, method: _method);
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final branches = ref.watch(activeBranchesProvider) ?? const [];
    final sid = _supplierId;
    final due = sid == null
        ? null
        : ref.watch(
            payablesDueProvider((
              orgId: widget.orgId,
              until: addDays(ymd(today), 3650),
              supplierId: sid,
              branchId: null,
            )),
          );
    final lines = _open(due?.value?.groups ?? const []);
    final amount = _amount ?? 0;
    final auto = autoAllocate(lines, amount);
    final prev = withEdits(auto, amount, _edits);
    final tills = _method == PaymentMethod.tillCash && _effBranch() != null
        ? ref.watch(payablesOpenTillsProvider(_effBranch()!))
        : null;
    final ready =
        sid != null &&
        amount > 0 &&
        !prev.over &&
        (_method != PaymentMethod.tillCash || _tillId != null);

    return DashSurface(
      title: t('payables.action.newPayment'),
      description: t('payables.pay.autoHint'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('pay-supplier'),
            label: t('payables.col.supplier'),
            placeholder: t('payables.statement.pickSupplier'),
            searchable: true,
            requiredMark: true,
            enabled: widget.supplierId == null,
            options: [
              for (final s in activeSuppliers(suppliers.value ?? const []))
                DashOption(value: s.id, label: s.name),
            ],
            value: _supplierId,
            onChanged: (v) => setState(() {
              _supplierId = v;
              _edits.clear();
            }),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashSelectField<PaymentMethod>(
                  key: const ValueKey('pay-method'),
                  label: t('payables.field.method'),
                  options: [
                    for (final m in _methods)
                      DashOption(value: m, label: methodLabel(t, m)),
                  ],
                  value: _method,
                  onChanged: (v) => setState(() {
                    _method = v;
                    _tillId = null;
                  }),
                ),
              ),
              Expanded(
                child: DashMoneyField(
                  key: const ValueKey('pay-amount'),
                  label: t('payables.field.amount'),
                  value: _amount,
                  allowEmpty: true,
                  onChanged: (v) => setState(() {
                    _amount = v;
                    _edits.clear();
                  }),
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashSelectField<String?>(
                  key: const ValueKey('pay-branch'),
                  label: t('payables.field.branch'),
                  options: branchTagOptions(
                    t,
                    branches,
                    orgWide: isOrgWide(ref.watch(authzProvider)),
                  ),
                  value: _effBranch(),
                  onChanged: (v) => setState(() {
                    _branchId = v;
                    _branchPicked = true;
                    _tillId = null;
                  }),
                ),
              ),
              if (_method == PaymentMethod.tillCash)
                Expanded(
                  child: DashSelectField<String>(
                    key: const ValueKey('pay-till'),
                    label: t('payables.field.till'),
                    placeholder: tills?.value?.isEmpty == true
                        ? t('payables.pay.noOpenTill')
                        : null,
                    options: [
                      for (final Till tl in tills?.value ?? const <Till>[])
                        DashOption(
                          value: tl.id,
                          label: t(
                            'payables.method.tillOf',
                            args: {'name': tl.tellerName},
                          ),
                        ),
                    ],
                    value: _tillId,
                    onChanged: (v) => setState(() => _tillId = v),
                  ),
                ),
            ],
          ),
          if (_method == PaymentMethod.tillCash)
            Text(
              t('payables.pay.tillPostsNow'),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashDateFormField(
                  key: const ValueKey('pay-date'),
                  label: t('payables.field.paidOn'),
                  value: parseYmd(date),
                  onChanged: (d) => setState(() => _date = ymd(d)),
                ),
              ),
              Expanded(
                child: DashTextField(
                  key: const ValueKey('pay-reference'),
                  label: t('payables.field.reference'),
                  value: _reference,
                  onChanged: (v) => setState(() => _reference = v),
                ),
              ),
            ],
          ),
          if (sid != null)
            OpenBillsTable(
              key: const ValueKey('pay-preview'),
              rows: prev.rows,
              onAccount: prev.onAccount,
              over: prev.over,
              loading: due?.awaitingFirst ?? false,
              f: f,
              t: t,
              onEdit: (id, v) => setState(() {
                if (v == null) {
                  _edits.remove(id);
                } else {
                  _edits[id] = v;
                }
              }),
            ),
          // A branch-scoped person cannot list central bills; posting still
          // sets the money against the oldest due bills of all.
          if (sid != null &&
              _edits.isEmpty &&
              !isOrgWide(ref.watch(authzProvider)))
            Text(
              t('payables.pay.hiddenCentral'),
              key: const ValueKey('pay-hidden-central'),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          DialogRefusal(_refusal),
          if (!posts)
            Text(
              t('payables.pay.recordOnly'),
              key: const ValueKey('pay-record-only'),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
        ],
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('pay-save'),
          label: t(paymentActionKey(canPost: canPost, method: _method)),
          loading: _busy,
          onPressed: ready ? () => _save(date, prev.rows, posts) : null,
        ),
      ],
    );
  }
}

/// The open bills with what the payment sets against each: Bill, Due, Open,
/// Set against, Open after, and the sentence about what stays on account.
class OpenBillsTable extends StatelessWidget {
  const OpenBillsTable({
    required this.rows,
    required this.onAccount,
    required this.over,
    required this.loading,
    required this.f,
    required this.t,
    required this.onEdit,
    super.key,
  });

  final List<AllocationRow> rows;
  final int onAccount;
  final bool over;
  final bool loading;
  final DashFormat f;
  final Translator t;
  final void Function(String installmentId, int? piastres) onEdit;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    TextStyle head() => DashType.small.copyWith(color: c.textSecondary);
    Widget txt(String s, {bool end = false}) => Text(
      s,
      textAlign: end ? TextAlign.end : TextAlign.start,
      style: DashType.mono.copyWith(color: c.textPrimary),
    );
    if (loading) return const DashSkeleton(height: Space.xxl * 2);
    if (rows.isEmpty) {
      return Text(
        t('payables.pay.noOpenBills'),
        style: DashType.body.copyWith(color: c.textSecondary),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          columnWidths: const {
            0: FlexColumnWidth(0.9),
            1: FlexColumnWidth(1.2),
            2: FlexColumnWidth(1.2),
            3: FlexColumnWidth(1.6),
            4: FlexColumnWidth(1.2),
          },
          children: [
            TableRow(
              children: [
                Text(t('payables.col.bill'), style: head()),
                Text(t('payables.col.due'), style: head()),
                Text(
                  t('payables.col.open'),
                  textAlign: TextAlign.end,
                  style: head(),
                ),
                Text(
                  t('payables.col.setAgainst'),
                  textAlign: TextAlign.end,
                  style: head(),
                ),
                Text(
                  t('payables.col.openAfter'),
                  textAlign: TextAlign.end,
                  style: head(),
                ),
              ],
            ),
            for (final r in rows)
              TableRow(
                key: ValueKey('pay-row-${r.line.installmentId}'),
                children: [
                  txt(r.line.ref),
                  txt(f.fmtDate(r.line.dueDate)),
                  txt(f.fmtMoney(r.line.residual), end: true),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.xs),
                    child: DashMoneyField(
                      key: ValueKey('pay-set-${r.line.installmentId}'),
                      value: r.amount,
                      max: r.line.residual,
                      allowEmpty: true,
                      onChanged: (v) => onEdit(r.line.installmentId, v ?? 0),
                    ),
                  ),
                  txt(f.fmtMoney(r.after), end: true),
                ],
              ),
          ],
        ),
        Text(
          over
              ? t('payables.pay.overAmount')
              : onAccount > 0
              ? t(
                  'payables.pay.leftOnAccount',
                  args: {'amount': f.fmtMoney(onAccount)},
                )
              : t('payables.pay.nothingOnAccount'),
          key: const ValueKey('pay-on-account'),
          style: DashType.small.copyWith(
            color: over ? c.danger : c.textSecondary,
          ),
        ),
        Text(
          t('payables.pay.derivedStatus'),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}
