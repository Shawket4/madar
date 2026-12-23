/// What a person does to a purchase order (Release D2), one place for the
/// orders table and the order sheet: submit, approve, send back, send (PDF /
/// WhatsApp), close short, cancel with a note. Each call refreshes the
/// inventory lists and toasts, or toasts the server's refusal.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApprovePurchaseOrderRequest,
        CancelPurchaseOrderRequest,
        ClosePurchaseOrderShortRequest,
        PrintBlockTable,
        PrintColumn,
        PrintDoc,
        PrintSheet,
        PurchaseOrderFull,
        RejectPurchaseOrderRequest,
        SendChannel,
        SendPurchaseOrderRequest,
        SubmitPurchaseOrderRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'purchase_order_dialog.dart';
import 'purchasing_data.dart';
import 'receive_dialog.dart';

/// A small dialog asking for one note, then one step ([onConfirm]):
/// [required] keeps the confirm button off until something is typed. It stays
/// open (the note is not lost) when the step is refused; true once done.
Future<bool> showPoNoteDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  required Future<bool> Function(String note) onConfirm,
  String? hint,
  bool required = false,
  bool destructive = false,
}) async =>
    await showDashDialog<bool>(
      context,
      width: DashMetrics.dialog,
      builder: (_) => _NoteDialog(
        title: title,
        label: label,
        confirmLabel: confirmLabel,
        onConfirm: onConfirm,
        hint: hint,
        required: required,
        destructive: destructive,
      ),
    ) ??
    false;

class _NoteDialog extends ConsumerStatefulWidget {
  const _NoteDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    required this.onConfirm,
    required this.required,
    required this.destructive,
    this.hint,
  });

  final String title;
  final String label;
  final String confirmLabel;
  final Future<bool> Function(String note) onConfirm;
  final String? hint;
  final bool required;
  final bool destructive;

  @override
  ConsumerState<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends ConsumerState<_NoteDialog> {
  String _note = '';
  bool _busy = false;

  Future<void> _confirm() async {
    setState(() => _busy = true);
    final done = await widget.onConfirm(_note.trim());
    if (!mounted) return;
    if (done) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final ok = !widget.required || _note.trim().isNotEmpty;
    return DashSurface(
      title: widget.title,
      description: widget.hint,
      body: DashTextAreaField(
        key: const ValueKey('po-note'),
        label: widget.label,
        value: _note,
        onChanged: (v) => setState(() => _note = v),
        minLines: 2,
        maxLines: 5,
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('po-note-confirm'),
          label: widget.confirmLabel,
          variant: widget.destructive
              ? DashButtonVariant.destructive
              : DashButtonVariant.primary,
          loading: _busy,
          onPressed: ok ? _confirm : null,
        ),
      ],
    );
  }
}

/// What a person can do to an order.
enum PoStep {
  edit,
  submit,
  approve,
  reject,
  send,
  receive,
  closeShort,
  cancel,
  returnGoods,
}

/// What an order's [status] allows this person: the rows' and the page's one
/// list (the web's `poActions`; the server decides). Without the payables
/// module only Place, Receive and Cancel exist.
List<PoStep> poSteps(
  String status, {
  required bool payables,
  required bool canEdit,
  required bool canApprove,
}) {
  final s = status;
  final receivable =
      s == 'ordered' || s == 'partially_received' || s == 'draft';
  if (!payables) {
    return [
      if (canEdit) ...[
        if (s == 'draft') PoStep.submit,
        if (receivable) PoStep.receive,
        if (s == 'draft' || s == 'ordered') PoStep.cancel,
      ],
    ];
  }
  final waits = s == 'to_approve';
  return [
    if (waits && canApprove) ...[PoStep.approve, PoStep.reject],
    if (canEdit) ...[
      if (s == 'draft' || waits) PoStep.edit,
      if (s == 'draft') PoStep.submit,
      if (s != 'received' && s != 'cancelled') PoStep.send,
      if (receivable || (waits && canApprove)) PoStep.receive,
      if (s == 'partially_received') PoStep.closeShort,
      if (s == 'received' || s == 'partially_received') PoStep.returnGoods,
      if (s == 'draft' || waits || s == 'ordered') PoStep.cancel,
    ],
  ];
}

/// A draft or an order waiting for approval goes out as a quote request;
/// anything placed, as an order.
bool isRfq(String status) => status == 'draft' || status == 'to_approve';

/// "Receive", or "Receive remaining" on a partly received order.
String receiveWords(Translator t, String status) =>
    status == 'partially_received'
    ? t('inventory.purchasing.receiveRemaining')
    : t('inventory.purchasing.receive');

/// The orders a step is running on: their buttons spin.
class _BusyOrders extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String id) => state = {...state, id};
  void remove(String id) => state = {...state}..remove(id);
}

final busyOrdersProvider = NotifierProvider<_BusyOrders, Set<String>>(
  _BusyOrders.new,
);

/// Everything a person can do to a purchase order, in one place, bound to a
/// widget's [ref] and [context]: the Orders list, the order's own page and a
/// supplier's orders all ask it.
class PoActions {
  PoActions(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  Translator get _t => ref.read(tProvider);

  List<PoStep> stepsOf(String status) => poSteps(
    status,
    payables: ref.read(poPayablesProvider),
    canEdit: ref.read(authzProvider).can(Cap.purchasingOrdersEdit),
    canApprove: ref.read(poCanApproveProvider),
  );

  /// Runs [call], then refreshes the lists and toasts [done] (a function of
  /// the answer, so Submit can say "Sent for approval"); the refusal toasts
  /// in the server's words. True when it worked.
  Future<bool> _run<T>(
    String id,
    Future<T> Function() call,
    String Function(T result) done,
  ) async {
    final t = _t;
    final bus = ref.read(realtimeBusProvider);
    final busy = ref.read(busyOrdersProvider.notifier)..add(id);
    try {
      final r = await call();
      bus.invalidate(inventoryPathFamilies);
      if (context.mounted) DashToast.success(context, done(r));
      return true;
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
      return false;
    } finally {
      busy.remove(id);
    }
  }

  /// The order with its lines, for a step that needs them; null (and a
  /// toast) when it cannot be read.
  Future<PurchaseOrderFull?> full(String id) async {
    final t = _t;
    final busy = ref.read(busyOrdersProvider.notifier)..add(id);
    try {
      return await ref.read(purchaseOrderProvider(id).future);
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
      return null;
    } finally {
      busy.remove(id);
    }
  }

  /// The change dialog on the order.
  Future<void> edit(String id) async {
    final po = await full(id);
    if (po != null && context.mounted) {
      await showPurchaseOrderDialog(context, edit: po);
    }
  }

  /// A competing quote for the same need, starting from the order's lines.
  Future<void> alternative(String id) async {
    final po = await full(id);
    if (po == null || !context.mounted) return;
    await showPurchaseOrderDialog(
      context,
      branchId: po.branchId,
      prefill: PurchaseOrderPrefill(
        branchId: po.branchId,
        alternativeOfId: po.id,
        alternativeOfRef: poReference(id: po.id, reference: po.reference),
        lines: [
          for (final l in po.lines)
            PurchaseOrderPrefillLine(
              orgIngredientId: l.orgIngredientId,
              quantity: l.quantityOrdered,
              purchaseUnit: l.purchaseUnit,
            ),
        ],
      ),
    );
  }

  Future<void> receive(String id) =>
      showReceiveDialog(context, purchaseOrderId: id);

  /// Place the order. With payables on, an order over the approval line goes
  /// to `to_approve` for someone who cannot approve.
  /// [cancelAlternativesNote] is the note the other quotes are cancelled with.
  Future<bool> submit(String id, {String? cancelAlternativesNote}) => _run(
    id,
    () => ref
        .read(apiProvider)
        .purchasing
        .submitPurchaseOrder(
          id: id,
          body: SubmitPurchaseOrderRequest(
            cancelAlternativesNote: cancelAlternativesNote,
            explicitNulls: {
              if (cancelAlternativesNote == null) 'cancel_alternatives_note',
            },
          ),
        ),
    (po) => po.status == 'to_approve'
        ? _t('inventory.purchasing.sentForApproval')
        : _t('inventory.purchasing.orderPlaced'),
  );

  Future<bool> approve(String id) => _run(
    id,
    () => ref
        .read(apiProvider)
        .purchasing
        .approvePurchaseOrder(
          id: id,
          body: const ApprovePurchaseOrderRequest(),
        ),
    (_) => _t('inventory.purchasing.approvedOrdered'),
  );

  /// "Send back with a note": the note is required.
  Future<bool> reject(String id, String orderRef) => showPoNoteDialog(
    context,
    title: _t('inventory.purchasing.rejectTitle', args: {'ref': orderRef}),
    label: _t('inventory.purchasing.rejectNote'),
    confirmLabel: _t('inventory.purchasing.reject'),
    required: true,
    onConfirm: (note) => _run(
      id,
      () => ref
          .read(apiProvider)
          .purchasing
          .rejectPurchaseOrder(
            id: id,
            body: RejectPurchaseOrderRequest(note: note),
          ),
      (_) => _t('inventory.purchasing.sentBack'),
    ),
  );

  /// "Close short": the reason is required.
  Future<bool> closeShort(String id, String orderRef) => showPoNoteDialog(
    context,
    title: _t('inventory.purchasing.closeShortTitle', args: {'ref': orderRef}),
    hint: _t('inventory.purchasing.closeShortHint'),
    label: _t('inventory.purchasing.reason'),
    confirmLabel: _t('inventory.purchasing.closeShort'),
    required: true,
    onConfirm: (reason) => _run(
      id,
      () => ref
          .read(apiProvider)
          .purchasing
          .closePurchaseOrderShort(
            id: id,
            body: ClosePurchaseOrderShortRequest(reason: reason),
          ),
      (_) => _t('common.done'),
    ),
  );

  /// Cancel: with payables on it may carry a note; without, a plain question.
  Future<bool> cancel(String id, String orderRef) async {
    final t = _t;
    final title = t(
      'inventory.purchasing.cancelTitle',
      args: {'ref': orderRef},
    );
    final what = t('inventory.purchasing.cancelConsequence');
    final verb = t('inventory.purchasing.cancel');
    Future<bool> send(CancelPurchaseOrderRequest body) => _run(
      id,
      () => ref
          .read(apiProvider)
          .purchasing
          .cancelPurchaseOrder(id: id, body: body),
      (_) => t('common.done'),
    );
    if (!ref.read(poPayablesProvider)) {
      final sure = await showDashConfirm(
        context,
        title: title,
        description: what,
        confirmLabel: verb,
        destructive: true,
      );
      return sure && await send(const CancelPurchaseOrderRequest());
    }
    return showPoNoteDialog(
      context,
      title: title,
      hint: what,
      label: t('inventory.purchasing.cancelNote'),
      confirmLabel: verb,
      destructive: true,
      onConfirm: (note) => send(
        CancelPurchaseOrderRequest(
          note: note.isEmpty ? null : note,
          explicitNulls: {if (note.isEmpty) 'note'},
        ),
      ),
    );
  }

  /// [send] from a row, which holds no lines yet.
  Future<void> sendById(String id, {required bool whatsapp}) async {
    final po = await full(id);
    if (po != null && context.mounted) await send(po, whatsapp: whatsapp);
  }

  /// Send the order to the supplier: its PDF is saved, or shared (the share
  /// sheet carries it to WhatsApp), and the server records the send.
  Future<bool> send(PurchaseOrderFull po, {required bool whatsapp}) async {
    final t = _t;
    final f = ref.read(formatProvider);
    final files = ref.read(fileGatewayProvider);
    final org = ref.read(currentOrgProvider).value?.name ?? '';
    final isOrder = !isRfq(po.status);
    final reference = poReference(id: po.id, reference: po.reference);
    final title = t(
      isOrder
          ? 'inventory.purchasing.poTitle'
          : 'inventory.purchasing.rfqTitle',
    );
    // The title line, where it goes, a line per item (the web's `poMessage`).
    final message = [
      t(
        isOrder
            ? 'inventory.purchasing.orderMessage'
            : 'inventory.purchasing.rfqMessage',
        args: {'ref': reference, 'org': org},
      ),
      if (po.branchName != null)
        t(
          'inventory.purchasing.deliverToLine',
          args: {'place': po.branchName!},
        ),
      for (final l in po.lines)
        '- ${l.ingredientName}: ${f.fmtNumber(l.quantityOrdered)} '
            '${l.purchaseUnit}',
    ].join('\n');
    final doc = PrintDoc(
      filename: 'Madar-PO-$reference',
      rtl: f.isArabic,
      sheets: [
        PrintSheet(
          title: '$title $reference',
          subtitle: [
            if (po.supplierName != null) po.supplierName!,
            if (po.branchName != null)
              t(
                'inventory.purchasing.deliverToLine',
                args: {'place': po.branchName!},
              ),
          ].join(' · '),
          blocks: [
            PrintBlockTable(
              columns: [
                PrintColumn(header: t('inventory.catalog.name'), width: 30),
                PrintColumn(
                  header: t('inventory.purchasing.qtyOrdered'),
                  width: 14,
                ),
                if (isOrder)
                  PrintColumn(
                    header: t('inventory.purchasing.lineTotal'),
                    width: 14,
                  ),
              ],
              rows: [
                for (final l in po.lines)
                  [
                    l.ingredientName,
                    '${f.fmtNumber(l.quantityOrdered)} ${l.purchaseUnit}',
                    if (isOrder) f.fmtMoney(l.lineCost),
                  ],
              ],
            ),
          ],
        ),
      ],
    );
    try {
      final bytes = await ref.read(pdfGatewayProvider).renderPdf(doc);
      if (whatsapp) {
        await files.share(
          bytes,
          filename: '${doc.filename}.pdf',
          mimeType: MimeTypes.pdf,
          text: message,
        );
      } else {
        final where = await files.saveBytes(
          bytes,
          filename: '${doc.filename}.pdf',
          mimeType: MimeTypes.pdf,
        );
        if (where == null) return false;
      }
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
      return false;
    }
    return _run(
      po.id,
      () => ref
          .read(apiProvider)
          .purchasing
          .sendPurchaseOrder(
            id: po.id,
            body: SendPurchaseOrderRequest(
              channel: whatsapp ? SendChannel.whatsapp : SendChannel.pdf,
            ),
          ),
      (_) => t(
        'inventory.purchasing.sentAt',
        args: {'when': f.fmtDate(DateTime.now())},
      ),
    );
  }
}
