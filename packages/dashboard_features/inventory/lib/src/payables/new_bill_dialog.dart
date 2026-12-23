/// New bill, the one way to enter one (web `new-bill-dialog.tsx`): pick the
/// supplier, tick their orders (the server fills in what was received at the
/// order's prices, and checks them), add costs that are not items (freight, a
/// service). Items come only from orders: a typed item line adds no stock and
/// is checked against nothing.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        BillFromOrders,
        CreateSupplierDoc,
        DocKind,
        DocStatus,
        PurchaseOrder,
        Supplier,
        SupplierDoc,
        SupplierDocFull,
        UpdateSupplierDoc;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../purchasing/purchasing_data.dart';
import '../purchasing/supplier_form.dart' show FieldPair;
import '../shared/inventory_data.dart';
import 'doc_form.dart';
import 'payables_data.dart';
import 'payables_logic.dart';
import 'term_select.dart';

const Set<String> _billable = {'ordered', 'partially_received', 'received'};

/// An order a bill can start from, and the bills that name it already.
typedef OrderToBill = ({PurchaseOrder po, List<String> billedOn});

/// This supplier's orders a bill can start from: the ones no bill names yet
/// first, then newest first.
List<OrderToBill> ordersToBill(
  List<PurchaseOrder> orders,
  List<SupplierDoc> bills,
  String? supplierId,
) {
  final on = <String, List<String>>{};
  for (final b in bills) {
    if (b.status == DocStatus.cancelled || b.status == DocStatus.reversed) {
      continue;
    }
    for (final p in b.purchaseOrders) {
      (on[p.id] ??= []).add(b.ref);
    }
  }
  return [
    for (final po in orders)
      if (supplierId != null &&
          po.supplierId == supplierId &&
          _billable.contains(po.status))
        (po: po, billedOn: on[po.id] ?? const []),
  ]..sort((a, b) {
    final billed = (a.billedOn.isEmpty ? 0 : 1) - (b.billedOn.isEmpty ? 0 : 1);
    return billed != 0 ? billed : b.po.createdAt.compareTo(a.po.createdAt);
  });
}

/// How the dialog closed.
sealed class NewBillResult {
  const NewBillResult();
}

/// The draft was saved.
class NewBillSaved extends NewBillResult {
  const NewBillSaved(this.doc);
  final SupplierDocFull doc;
}

/// "Record the order and receive it first": the goods have no order yet.
class NewBillNeedsOrder extends NewBillResult {
  const NewBillNeedsOrder(this.supplierId);
  final String supplierId;
}

/// Opens the form; [supplierId]: started from this supplier's page,
/// [orderId]: started from this order (its supplier, and it ticked).
Future<NewBillResult?> showNewBillDialog(
  BuildContext context, {
  required String orgId,
  String? supplierId,
  String? orderId,
}) => DashDialog.show<NewBillResult>(
  context,
  size: DashDialogSize.lg,
  builder: (_) => NewBillDialog(
    orgId: orgId,
    supplierId: supplierId,
    orderId: orderId,
  ),
);

class NewBillDialog extends ConsumerStatefulWidget {
  const NewBillDialog({
    required this.orgId,
    this.supplierId,
    this.orderId,
    super.key,
  });

  final String orgId;
  final String? supplierId;
  final String? orderId;

  @override
  ConsumerState<NewBillDialog> createState() => _NewBillDialogState();
}

class _NewBillDialogState extends ConsumerState<NewBillDialog> {
  /// One `client_ref` per bill across tries: a save whose answer never came
  /// is that bill, never a second one.
  final _keys = AttemptKeys();
  late String? _picked = widget.supplierId;
  late final Set<String> _ticked = {?widget.orderId};
  String _number = '';
  String? _date;
  String _term = termAuto;
  bool _branchPicked = false;
  String? _branchId;
  final List<DocLineDraft> _costs = [];
  bool _busy = false;
  String? _refusal;

  static const PurchaseOrdersKey _ordersKey = (
    branchId: allBranchesId,
    status: null,
  );

  DocsKey _billsKey(String supplierId) => (
    orgId: widget.orgId,
    kind: DocKind.bill,
    status: null,
    supplierId: supplierId,
    branchId: null,
    payState: null,
    onHold: null,
    from: null,
    to: null,
    q: null,
    limit: 500,
    offset: 0,
  );

  Future<void> _save({
    required String supplierId,
    required List<String> orderIds,
    required String date,
    required String? branchId,
  }) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final costs = [
      for (final l in _costs)
        if (l.started) l,
    ];
    final costLines = [for (final l in costs) l.toInput(t)];
    final number = _number.trim().isEmpty ? null : _number.trim();
    final term = termBody(_term);
    setState(() {
      _busy = true;
      _refusal = null;
    });
    try {
      SupplierDocFull doc;
      if (orderIds.isNotEmpty) {
        final ids = [...orderIds]..sort();
        final act = {'orders': ids, 'number': number, 'date': date};
        doc = await api.billFromOrders(
          orgId: widget.orgId,
          body: BillFromOrders(
            purchaseOrderIds: ids,
            supplierNumber: number,
            docDate: date,
            clientRef: _keys.keyFor(act),
          ),
        );
        if (costLines.isNotEmpty || _term != termAuto) {
          // Only the orders' lines go back with the costs: a retry of this
          // second step must not add the costs twice.
          doc = await api.updateSupplierDoc(
            id: doc.id,
            body: UpdateSupplierDoc(
              supplierId: supplierId,
              branchId: doc.branchId,
              supplierNumber: number,
              docDate: date,
              paymentTermId: term.termId,
              singlePayment: term.single,
              lines: [
                for (final l in doc.lines)
                  if (l.purchaseOrderLineId != null)
                    DocLineDraft.from(l).toInput(t),
                ...costLines,
              ],
              explicitNulls: {
                if (doc.branchId == null) 'branch_id',
                if (number == null) 'supplier_number',
                ...term.nulls,
              },
            ),
          );
        }
        _keys.settle(act);
      } else {
        final act = {
          'supplier': supplierId,
          'branch': branchId,
          'number': number,
          'date': date,
          'term': _term,
          'lines': [for (final l in costs) l.act],
        };
        doc = await api.createSupplierDoc(
          orgId: widget.orgId,
          body: CreateSupplierDoc(
            kind: DocKind.bill,
            supplierId: supplierId,
            branchId: branchId,
            supplierNumber: number,
            docDate: date,
            paymentTermId: term.termId,
            singlePayment: term.single,
            lines: costLines,
            clientRef: _keys.keyFor(act),
          ),
        );
        _keys.settle(act);
      }
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      if (termTaken(_term, doc)) {
        DashToast.success(context, t('payables.toast.saved'));
      } else {
        DashToast.warning(context, t('payables.toast.termKept'));
      }
      Navigator.of(context).pop(NewBillSaved(doc));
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
    final suppliers =
        ref.watch(inventorySuppliersProvider(widget.orgId)).value ??
        const <Supplier>[];
    final orders = ref.watch(purchaseOrdersProvider(_ordersKey));
    // Started from an order: its supplier, as soon as the orders are here.
    final supplierId =
        _picked ??
        orders.value
            ?.where((p) => p.id == widget.orderId)
            .firstOrNull
            ?.supplierId;
    final bills = supplierId == null
        ? null
        : ref.watch(supplierDocsProvider(_billsKey(supplierId)));
    final rows = ordersToBill(
      orders.value ?? const [],
      bills?.value?.items ?? const [],
      supplierId,
    );
    final chosen = [
      for (final r in rows)
        if (_ticked.contains(r.po.id)) r.po,
    ];
    final started = [
      for (final l in _costs)
        if (l.started) l,
    ];
    final ready =
        supplierId != null &&
        (chosen.isNotEmpty || started.isNotEmpty) &&
        started.every((l) => l.ready);
    final date = _date ?? ymd(context.dashFormats.today());
    final branches = ref.watch(activeBranchesProvider) ?? const [];
    final orgWide = isOrgWide(ref.watch(authzProvider));
    final branchId = _branchPicked
        ? _branchId
        : defaultBranchTag(
            orgWide: orgWide,
            scopeBranchId: ref.watch(
              currentScopeProvider.select((s) => s.branchId),
            ),
            branchIds: [for (final b in branches) b.id],
          );
    final orderTerm = chosen
        .where((p) => p.paymentTermId != null)
        .firstOrNull
        ?.paymentTermId;
    final supplierTerm = suppliers
        .where((s) => s.id == supplierId)
        .firstOrNull
        ?.paymentTermId;
    final canOrder = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersCreate)),
    );
    final small = DashType.small.copyWith(color: c.textSecondary);

    return DashDialog(
      title: t('payables.action.newBill'),
      description: t('payables.newBill.hint'),
      actions: DashDialogActions(
        label: t('payables.action.saveDraft'),
        busy: _busy,
        onSave: ready
            ? () => _save(
                supplierId: supplierId,
                orderIds: [for (final p in chosen) p.id],
                date: date,
                branchId: branchId,
              )
            : null,
      ),
      children: [
        DashSelectField<String>(
          key: const ValueKey('new-bill-supplier'),
          label: t('payables.col.supplier'),
          placeholder: t('payables.statement.pickSupplier'),
          searchable: true,
          enabled: widget.supplierId == null,
          options: [
            for (final s in suppliers)
              if (s.isActive || s.id == supplierId)
                DashOption(value: s.id, label: s.name),
          ],
          value: supplierId,
          onChanged: (v) => setState(() {
            _picked = v;
            _ticked.clear();
            _term = termAuto;
          }),
        ),
        if (supplierId != null)
          _Section(
            title: t('payables.field.orders'),
            children: [
              if (orders.failedFirst || (bills?.failedFirst ?? false))
                DashErrorState(
                  message: errorMessage(orders.error ?? bills?.error, t),
                  onRetry: () => ref
                    ..invalidate(purchaseOrdersProvider(_ordersKey))
                    ..invalidate(supplierDocsProvider(_billsKey(supplierId))),
                  retrying: orders.isLoading || (bills?.isLoading ?? false),
                )
              else if (orders.awaitingFirst || (bills?.awaitingFirst ?? false))
                const DashSkeleton(height: Space.xxl * 2 + Space.lg)
              else if (rows.isEmpty)
                Text(
                  t('payables.newBill.noOrders'),
                  key: const ValueKey('new-bill-no-orders'),
                  style: DashType.body.copyWith(color: c.textSecondary),
                )
              else
                DashListCard(
                  children: [
                    for (final r in rows)
                      _OrderRow(
                        row: r,
                        ticked: _ticked.contains(r.po.id),
                        onToggle: () => setState(() {
                          if (!_ticked.remove(r.po.id)) _ticked.add(r.po.id);
                        }),
                      ),
                  ],
                ),
              if (canOrder)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${t('payables.newBill.noOrderHint')} ', style: small),
                    DashPressable(
                      key: const ValueKey('new-bill-needs-order'),
                      onTap: () => Navigator.of(
                        context,
                      ).pop(NewBillNeedsOrder(supplierId)),
                      semanticLabel: t('payables.newBill.noOrderLink'),
                      builder: (context, _) => Text(
                        t('payables.newBill.noOrderLink'),
                        style: small.copyWith(
                          color: c.textPrimary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                    Text(t('payables.newBill.noOrderWhy'), style: small),
                  ],
                ),
            ],
          ),
        _Section(
          title: t('payables.newBill.costs'),
          children: [
            DocLinesEditor(
              lines: _costs,
              t: t,
              onChanged: () => setState(() {}),
            ),
            if (started.isNotEmpty)
              DashSummaryLine(
                label: t('payables.newBill.costsTotal'),
                value: f.fmtMoney(draftTotals(started).total),
              ),
          ],
        ),
        FieldPair(
          DashTextField(
            key: const ValueKey('new-bill-number'),
            label: t('payables.field.supplierNumber'),
            value: _number,
            textDirection: TextDirection.ltr,
            onChanged: (v) => setState(() => _number = v),
          ),
          DashDateFormField(
            key: const ValueKey('new-bill-date'),
            label: t('payables.field.billDate'),
            value: parseYmd(date),
            onChanged: (d) => setState(() => _date = ymd(d)),
          ),
        ),
        FieldPair(
          TermSelect(
            orgId: widget.orgId,
            value: _term,
            onChanged: (v) => setState(() => _term = v),
            inherited: orderTerm != null
                ? (id: orderTerm, fromOrder: true)
                : supplierTerm != null
                ? (id: supplierTerm, fromOrder: false)
                : null,
          ),
          // A bill for orders belongs to where they were delivered.
          chosen.isNotEmpty
              ? const SizedBox.shrink()
              : BranchTagField(
                  branches: branches,
                  orgWide: orgWide,
                  value: branchId,
                  onChanged: (v) => setState(() {
                    _branchId = v;
                    _branchPicked = true;
                  }),
                ),
        ),
        if (_refusal != null) DialogRefusal(_refusal),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: Space.sm,
    children: [
      Text(
        title,
        style: DashType.bodyMedium.copyWith(
          color: context.madarColors.textPrimary,
        ),
      ),
      ...children,
    ],
  );
}

class _OrderRow extends ConsumerWidget {
  const _OrderRow({
    required this.row,
    required this.ticked,
    required this.onToggle,
  });

  final OrderToBill row;
  final bool ticked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final po = row.po;
    final reference = poReference(id: po.id, reference: po.reference);
    final small = DashType.small.copyWith(color: c.textSecondary);
    return Padding(
      key: ValueKey('new-bill-order-${po.id}'),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.md,
        vertical: Space.xs,
      ),
      child: Row(
        spacing: Space.sm,
        children: [
          DashCheckbox(
            value: ticked,
            semanticLabel: reference,
            alignStart: true,
            onChanged: (_) => onToggle(),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: onToggle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    reference,
                    textDirection: TextDirection.ltr,
                    style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                  ),
                  Text(
                    [
                      ?po.branchName,
                      f.fmtDate(po.receivedAt ?? po.createdAt),
                    ].join(' · '),
                    style: small,
                  ),
                  if (row.billedOn.isNotEmpty)
                    Text(
                      t(
                        'payables.newBill.alreadyOn',
                        args: {'refs': row.billedOn.join(', ')},
                      ),
                      style: small,
                    ),
                ],
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs,
            children: [
              Text(
                dashFigure(f.fmtMoney(po.total ?? 0)),
                style: DashType.mono.copyWith(color: c.textPrimary),
              ),
              if (po.status == 'ordered')
                DashStatusPill(
                  label: t('payables.newBill.notReceived'),
                  tone: DashTone.warning,
                  small: true,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
