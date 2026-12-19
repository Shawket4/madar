/// The Purchase orders tab (INV-PUR-008…016, -058, -060, -061): the scoped
/// branch's orders (every branch's with All branches, then with a Branch
/// column), the status filter, and per row Place order / Receive / ⋯ (View
/// order, Cancel order). A row opens the receive dialog.
library;

import 'package:dashboard_api/dashboard_api.dart' show PurchaseOrder;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart';
import 'purchasing_data.dart';
import 'po_actions.dart';
import 'po_detail_sheet.dart';
import 'purchase_order_dialog.dart' show showPurchaseOrderDialog;
import 'purchasing_widgets.dart';
import 'receive_dialog.dart';

/// The status filter's "every status" value.
const String allPoStatuses = 'all';

class PurchaseOrdersTab extends ConsumerStatefulWidget {
  const PurchaseOrdersTab({
    required this.ordersKey,
    required this.allBranches,
    required this.status,
    required this.onStatus,
    super.key,
  });

  final PurchaseOrdersKey ordersKey;
  final bool allBranches;

  /// [allPoStatuses] or one of [poStatuses].
  final String status;
  final ValueChanged<String> onStatus;

  @override
  ConsumerState<PurchaseOrdersTab> createState() => _PurchaseOrdersTabState();
}

class _PurchaseOrdersTabState extends ConsumerState<PurchaseOrdersTab> {
  /// The order whose Place order is in flight.
  String? _submitting;

  Future<void> _place(PurchaseOrder po) async {
    setState(() => _submitting = po.id);
    try {
      await PoActions(context, ref).submit(po.id);
    } finally {
      if (mounted) setState(() => _submitting = null);
    }
  }

  Future<void> _cancel(PurchaseOrder po) => PoActions(
    context,
    ref,
  ).cancel(po.id, poReference(id: po.id, reference: po.reference));

  /// With payables on a row opens the order sheet; else the receive dialog.
  void _open(PurchaseOrder po) => _payables
      ? showPoDetailSheet(context, purchaseOrderId: po.id)
      : showReceiveDialog(context, purchaseOrderId: po.id);

  bool _payables = false;
  bool _canApprove = false;

  Future<void> _edit(PurchaseOrder po) async {
    final full = await ref.read(purchaseOrderProvider(po.id).future);
    if (!mounted) return;
    await showPurchaseOrderDialog(context, edit: full);
  }

  Future<void> _sendOrder(PurchaseOrder po, {required bool whatsapp}) async {
    final full = await ref.read(purchaseOrderProvider(po.id).future);
    if (!mounted) return;
    await PoActions(context, ref).send(full, whatsapp: whatsapp);
  }

  /// Whether this person may change an order (purchase_orders:update:
  /// place, receive, cancel), as of the last build. Without it the orders
  /// are read-only (FDASH-W2-8).
  bool _canEdit = false;

  /// Place order on a draft; Receive on a draft or ordered order, Receive
  /// remaining on a partly received one.
  List<Widget> _buttons(Translator t, PurchaseOrder po) => [
    // An approver's one tap on an order waiting for them.
    if (_payables && _canApprove && po.status == 'to_approve')
      DashButton(
        key: ValueKey('po-approve-${po.id}'),
        label: t('inventory.purchasing.approve'),
        icon: 'check',
        variant: DashButtonVariant.outline,
        size: DashButtonSize.compact,
        onPressed: () => PoActions(context, ref).approve(po.id),
      ),
    if (_canEdit) ...[
      if (po.status == 'draft')
        DashButton(
          key: ValueKey('po-place-${po.id}'),
          label: t('inventory.purchasing.placeOrder'),
          icon: 'send-horizonal',
          variant: DashButtonVariant.outline,
          size: DashButtonSize.compact,
          loading: _submitting == po.id,
          onPressed: () => _place(po),
        ),
      if (po.status == 'draft' ||
          po.status == 'ordered' ||
          po.status == 'partially_received')
        DashButton(
          key: ValueKey('po-receive-${po.id}'),
          label: po.status == 'partially_received'
              ? t('inventory.purchasing.receiveRemaining')
              : t('inventory.purchasing.receive'),
          icon: 'package-check',
          variant: DashButtonVariant.outline,
          size: DashButtonSize.compact,
          onPressed: () => showReceiveDialog(context, purchaseOrderId: po.id),
          onIntent: () => _warmOrder(po),
        ),
    ],
  ];

  /// The read the receive dialog opens on.
  void _warmOrder(PurchaseOrder po) => ref.warm(purchaseOrderProvider(po.id));

  /// Runs [action] once the menu has closed, so the dialog it opens keeps
  /// the focus (the menu hands focus back as it goes).
  void _afterMenu(VoidCallback action) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) action();
      });

  Widget _menu(Translator t, PurchaseOrder po) => DashMenu(
    key: ValueKey('po-menu-${po.id}'),
    items: [
      DashMenuItem(
        label: t('inventory.purchasing.viewOrder'),
        onSelected: () => _afterMenu(() => _open(po)),
        onIntent: () => _warmOrder(po),
      ),
      if (_payables && _canEdit) ...[
        if (po.status == 'draft' || po.status == 'to_approve')
          DashMenuItem(
            label: t('inventory.purchasing.editOrder'),
            icon: 'pencil',
            onSelected: () => _afterMenu(() => _edit(po)),
          ),
        if (po.status != 'received' && po.status != 'cancelled') ...[
          DashMenuItem(
            label: t('inventory.purchasing.sendPdf'),
            icon: 'file-down',
            onSelected: () => _afterMenu(() => _sendOrder(po, whatsapp: false)),
          ),
          DashMenuItem(
            label: t('inventory.purchasing.sendWhatsapp'),
            icon: 'message-circle',
            onSelected: () => _afterMenu(() => _sendOrder(po, whatsapp: true)),
          ),
        ],
        if (po.status == 'partially_received')
          DashMenuItem(
            label: t('inventory.purchasing.closeShort'),
            icon: 'package-x',
            onSelected: () => _afterMenu(
              () => PoActions(context, ref).closeShort(
                po.id,
                poReference(id: po.id, reference: po.reference),
              ),
            ),
          ),
      ],
      if (_payables && _canApprove && po.status == 'to_approve')
        DashMenuItem(
          label: t('inventory.purchasing.reject'),
          icon: 'undo-2',
          onSelected: () => _afterMenu(
            () => PoActions(
              context,
              ref,
            ).reject(po.id, poReference(id: po.id, reference: po.reference)),
          ),
        ),
      // A partly received order cannot be cancelled (the server refuses):
      // the goods have to be reversed first.
      if (_canEdit &&
          (po.status == 'draft' ||
              po.status == 'ordered' ||
              (_payables && po.status == 'to_approve')))
        DashMenuItem(
          label: t('inventory.purchasing.cancel'),
          icon: 'x-circle',
          destructive: true,
          onSelected: () => _afterMenu(() => _cancel(po)),
        ),
    ],
    builder: (context, c) => DashIconButton(
      icon: 'more-horizontal',
      semanticLabel: t('common.moreActions'),
      onPressed: c.toggle,
    ),
  );

  /// The widest row's actions: its buttons' labels measured, plus the ⋯.
  double _actionsWidth(
    BuildContext context,
    Translator t,
    List<PurchaseOrder> rows,
  ) {
    final style = DashType.meta.copyWith(fontWeight: FontWeight.w500);
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    double button(String label) {
      final p = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: dir,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final w = p.width;
      p.dispose();
      return Space.md * 2 + IconSize.sm + Space.sm + w + Space.xs;
    }

    var widest = 0.0;
    for (final po in _canEdit || _canApprove ? rows : const <PurchaseOrder>[]) {
      var w = 0.0;
      if (_payables && _canApprove && po.status == 'to_approve') {
        w += button(t('inventory.purchasing.approve')) + Space.xs;
      }
      if (po.status == 'draft') {
        w += button(t('inventory.purchasing.placeOrder')) + Space.xs;
        w += button(t('inventory.purchasing.receive')) + Space.xs;
      } else if (po.status == 'ordered') {
        w += button(t('inventory.purchasing.receive')) + Space.xs;
      } else if (po.status == 'partially_received') {
        w += button(t('inventory.purchasing.receiveRemaining')) + Space.xs;
      }
      if (w > widest) widest = w;
    }
    return widest + DashMetrics.target + Space.lg;
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final async = ref.watch(purchaseOrdersProvider(widget.ordersKey));
    final rows = async.value ?? const <PurchaseOrder>[];
    _canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersEdit)),
    );
    _payables = ref.watch(poPayablesProvider);
    _canApprove = ref.watch(poCanApproveProvider);
    final all = widget.allBranches;

    Widget muted(String s) =>
        Text(s, style: DashType.body.copyWith(color: c.textMuted));

    Widget refText(PurchaseOrder po, {TextStyle? style}) => MadarClippedText(
      poReference(id: po.id, reference: po.reference),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textDirection: TextDirection.ltr,
      style: style ?? DashType.bodyMedium.copyWith(color: c.textPrimary),
    );

    Widget pill(PurchaseOrder po) => DashStatusPill(
      label: poStatusLabel(t, po.status),
      tone: poTone(po.status),
    );

    final columns = <DashColumn<PurchaseOrder>>[
      DashColumn(
        id: 'reference',
        label: t('inventory.purchasing.reference'),
        text: (po) => poReference(id: po.id, reference: po.reference),
        cell: (context, po) => refText(po),
        phone: DashPhoneRole.title,
        minWidth: Space.xxl * 3 + Space.lg,
        searchable: false,
      ),
      if (all)
        DashColumn(
          id: 'branch_name',
          label: t('inventory.purchasing.deliversTo'),
          text: (po) => po.branchName ?? '—',
          minWidth: Space.xxl * 3,
          searchable: false,
        ),
      DashColumn(
        id: 'supplier_name',
        label: t('inventory.purchasing.supplier'),
        text: (po) => po.supplierName ?? '',
        cell: (context, po) => po.supplierName == null
            ? muted('—')
            : MadarClippedText(
                po.supplierName!,
                textDirection: dashTextDirectionOf(po.supplierName!),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        minWidth: Space.xxl * 5 + Space.lg,
        searchable: false,
      ),
      DashColumn(
        id: 'status',
        label: t('inventory.purchasing.status'),
        text: (po) => poStatusLabel(t, po.status),
        cell: (context, po) => pill(po),
        // Wide enough for "Partially received" in its pill.
        minWidth: Space.xxl * 5 + Space.sm,
        searchable: false,
      ),
      DashColumn(
        id: 'expected_at',
        label: t('inventory.purchasing.expectedAt'),
        text: (po) => f.fmtDate(po.expectedAt),
        numeric: true,
        minWidth: Space.xxl * 4 + Space.sm,
        searchable: false,
      ),
      DashColumn(
        id: 'created_at',
        label: t('inventory.purchasing.createdAt'),
        text: (po) => f.fmtDate(po.createdAt),
        numeric: true,
        minWidth: Space.xxl * 4 + Space.sm,
        searchable: false,
      ),
      if (_payables) ...[
        DashColumn(
          id: 'total',
          label: t('inventory.purchasing.orderTotal'),
          text: (po) => f.fmtMoney(po.total ?? 0),
          cell: (context, po) => Text(
            dashFigure(f.fmtMoney(po.total ?? 0)),
            textDirection: TextDirection.ltr,
            style: DashType.mono.copyWith(color: c.textPrimary),
          ),
          numeric: true,
          minWidth: Space.xxl * 4,
          searchable: false,
        ),
        DashColumn(
          id: 'late',
          label: t('inventory.purchasing.late'),
          text: (po) =>
              (po.isLate ?? false) ? t('inventory.purchasing.late') : '',
          cell: (context, po) => (po.isLate ?? false)
              ? DashStatusPill(
                  key: ValueKey('po-late-${po.id}'),
                  label: t('inventory.purchasing.late'),
                  tone: DashTone.danger,
                  small: true,
                )
              : const SizedBox.shrink(),
          minWidth: Space.xxl * 3,
          searchable: false,
        ),
      ],
    ];

    final waiting = !_payables || !_canApprove
        ? const <PurchaseOrder>[]
        : [
            for (final po in rows)
              if (po.status == 'to_approve') po,
          ];

    final table = DashDataTable<PurchaseOrder>(
      key: const ValueKey('po-table'),
      columns: columns,
      rows: rows,
      rowKey: (po) => po.id,
      loading: async.awaitingFirst,
      errorMessage: async.errorText(t),
      onRetry: () => ref.invalidate(purchaseOrdersProvider(widget.ordersKey)),
      retrying: async.isLoading,
      empty: DashEmptyState(
        icon: 'truck',
        title: t('inventory.purchasing.noOrders'),
      ),
      onRowTap: _open,
      onRowIntent: _warmOrder,
      rowSemanticLabel: (po) => poReference(id: po.id, reference: po.reference),
      rowActions: (context, po) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [..._buttons(t, po), _menu(t, po)],
      ),
      rowActionsWidth: _actionsWidth(context, t, rows),
      toolbar: DashSelect<String>(
        key: const ValueKey('po-status-filter'),
        options: [
          DashOption(
            value: allPoStatuses,
            label: t('inventory.purchasing.allStatuses'),
          ),
          for (final s in [
            if (_payables) ...[
              'draft',
              'to_approve',
              ...poStatuses.skip(1),
            ] else
              ...poStatuses,
          ])
            DashOption(value: s, label: poStatusLabel(t, s)),
        ],
        value: widget.status,
        onChanged: widget.onStatus,
        onOptionIntent: (s) => ref.warm(
          purchaseOrdersProvider((
            branchId: widget.ordersKey.branchId,
            status: s == allPoStatuses ? null : s,
          )),
        ),
        semanticLabel: t('inventory.purchasing.status'),
        expand: false,
        width: Space.xxl * 5 + Space.lg,
      ),
      rowCardBuilder: (context, po) {
        final buttons = _buttons(t, po);
        return DashCard(
          key: ValueKey('po-card-${po.id}'),
          padding: const EdgeInsets.all(Space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              Row(
                spacing: Space.sm,
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: refText(
                        po,
                        style: DashType.sectionTitle.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  _menu(t, po),
                ],
              ),
              LabelValueGrid(
                entries: [
                  if (all)
                    (
                      t('inventory.purchasing.deliversTo'),
                      Text(po.branchName ?? '—'),
                    ),
                  (
                    t('inventory.purchasing.supplier'),
                    po.supplierName == null
                        ? muted('—')
                        : Text(po.supplierName!),
                  ),
                  (
                    t('inventory.purchasing.status'),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: pill(po),
                    ),
                  ),
                  (
                    t('inventory.purchasing.expectedAt'),
                    Text(
                      dashFigure(f.fmtDate(po.expectedAt)),
                      style: DashType.mono.copyWith(color: c.textPrimary),
                    ),
                  ),
                  (
                    t('inventory.purchasing.createdAt'),
                    Text(
                      dashFigure(f.fmtDate(po.createdAt)),
                      style: DashType.mono.copyWith(color: c.textPrimary),
                    ),
                  ),
                  if (_payables)
                    (
                      t('inventory.purchasing.orderTotal'),
                      Text(
                        dashFigure(f.fmtMoney(po.total ?? 0)),
                        style: DashType.mono.copyWith(color: c.textPrimary),
                      ),
                    ),
                ],
              ),
              if (buttons.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xs),
                  child: Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.sm,
                    children: buttons,
                  ),
                ),
            ],
          ),
        );
      },
    );

    if (waiting.isEmpty) return table;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xl,
      children: [
        _WaitingForYou(
          orders: waiting,
          onOpen: _open,
          onApprove: (po) => PoActions(context, ref).approve(po.id),
          onReject: (po) => PoActions(
            context,
            ref,
          ).reject(po.id, poReference(id: po.id, reference: po.reference)),
        ),
        table,
      ],
    );
  }
}

/// "Waiting for you": the orders over the approval line an approver can
/// settle in one tap each.
class _WaitingForYou extends ConsumerWidget {
  const _WaitingForYou({
    required this.orders,
    required this.onOpen,
    required this.onApprove,
    required this.onReject,
  });

  final List<PurchaseOrder> orders;
  final ValueChanged<PurchaseOrder> onOpen;
  final ValueChanged<PurchaseOrder> onApprove;
  final ValueChanged<PurchaseOrder> onReject;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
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
        for (final po in orders)
          DashCard(
            key: ValueKey('po-waiting-${po.id}'),
            padding: const EdgeInsets.all(Space.md),
            child: Row(
              spacing: Space.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MadarClippedText(
                        '${poReference(id: po.id, reference: po.reference)}'
                        '${po.supplierName == null ? '' : ' · ${po.supplierName}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DashType.bodyMedium.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                      Text(
                        dashFigure(f.fmtMoney(po.total ?? 0)),
                        textDirection: TextDirection.ltr,
                        style: DashType.mono.copyWith(color: c.textSecondary),
                      ),
                    ],
                  ),
                ),
                DashButton(
                  key: ValueKey('po-waiting-open-${po.id}'),
                  label: t('inventory.purchasing.viewOrder'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => onOpen(po),
                ),
                DashButton(
                  key: ValueKey('po-waiting-reject-${po.id}'),
                  label: t('inventory.purchasing.reject'),
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => onReject(po),
                ),
                DashButton(
                  key: ValueKey('po-waiting-approve-${po.id}'),
                  label: t('inventory.purchasing.approve'),
                  size: DashButtonSize.compact,
                  onPressed: () => onApprove(po),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
