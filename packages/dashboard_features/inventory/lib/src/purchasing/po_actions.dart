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
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'purchasing_data.dart';

/// A small dialog asking for one note: [required] keeps the confirm button
/// off until something is typed. Null when cancelled.
Future<String?> showPoNoteDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  String? hint,
  bool required = false,
  bool destructive = false,
}) => showDashDialog<String>(
  context,
  width: DashMetrics.dialog,
  builder: (_) => _NoteDialog(
    title: title,
    label: label,
    confirmLabel: confirmLabel,
    hint: hint,
    required: required,
    destructive: destructive,
  ),
);

class _NoteDialog extends ConsumerStatefulWidget {
  const _NoteDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    required this.required,
    required this.destructive,
    this.hint,
  });

  final String title;
  final String label;
  final String confirmLabel;
  final String? hint;
  final bool required;
  final bool destructive;

  @override
  ConsumerState<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends ConsumerState<_NoteDialog> {
  String _note = '';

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
          onPressed: ok ? () => Navigator.of(context).pop(_note.trim()) : null,
        ),
      ],
    );
  }
}

/// The actions, bound to a widget's [ref] and [context].
class PoActions {
  PoActions(this.context, this.ref);

  final BuildContext context;
  final WidgetRef ref;

  Translator get _t => ref.read(tProvider);

  /// Runs [call], then refreshes the lists and toasts [done] (a function of
  /// the answer, so Submit can say "Sent for approval"); the refusal toasts
  /// in the server's words. True when it worked.
  Future<bool> _run<T>(
    Future<T> Function() call,
    String Function(T result) done,
  ) async {
    final t = _t;
    final bus = ref.read(realtimeBusProvider);
    try {
      final r = await call();
      bus.invalidate(inventoryPathFamilies);
      if (context.mounted) DashToast.success(context, done(r));
      return true;
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
      return false;
    }
  }

  /// Place the order (today's "Place order"). With payables on, an order over
  /// the approval line goes to `to_approve` for someone who cannot approve.
  /// [cancelAlternativesNote] is the note the other quotes are cancelled with.
  Future<bool> submit(String id, {String? cancelAlternativesNote}) => _run(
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
  Future<bool> reject(String id, String orderRef) async {
    final note = await showPoNoteDialog(
      context,
      title: _t('inventory.purchasing.rejectTitle', args: {'ref': orderRef}),
      label: _t('inventory.purchasing.rejectNote'),
      confirmLabel: _t('inventory.purchasing.reject'),
      required: true,
    );
    if (note == null) return false;
    return _run(
      () => ref
          .read(apiProvider)
          .purchasing
          .rejectPurchaseOrder(
            id: id,
            body: RejectPurchaseOrderRequest(note: note),
          ),
      (_) => _t('inventory.purchasing.sentBack'),
    );
  }

  /// "Close short": the reason is required.
  Future<bool> closeShort(String id, String orderRef) async {
    final reason = await showPoNoteDialog(
      context,
      title: _t(
        'inventory.purchasing.closeShortTitle',
        args: {'ref': orderRef},
      ),
      hint: _t('inventory.purchasing.closeShortHint'),
      label: _t('inventory.purchasing.reason'),
      confirmLabel: _t('inventory.purchasing.closeShort'),
      required: true,
    );
    if (reason == null) return false;
    return _run(
      () => ref
          .read(apiProvider)
          .purchasing
          .closePurchaseOrderShort(
            id: id,
            body: ClosePurchaseOrderShortRequest(reason: reason),
          ),
      (_) => _t('common.done'),
    );
  }

  /// Cancel: with payables on it may carry a note; without, today's confirm.
  Future<bool> cancel(String id, String orderRef) async {
    final t = _t;
    if (!ref.read(poPayablesProvider)) {
      final ok = await showDashConfirm(
        context,
        title: t('inventory.purchasing.cancelTitle', args: {'ref': orderRef}),
        description: t('inventory.purchasing.cancelConsequence'),
        confirmLabel: t('inventory.purchasing.cancel'),
        destructive: true,
      );
      if (!ok) return false;
      return _run(
        () => ref
            .read(apiProvider)
            .purchasing
            .cancelPurchaseOrder(
              id: id,
              body: const CancelPurchaseOrderRequest(),
            ),
        (_) => t('common.done'),
      );
    }
    final note = await showPoNoteDialog(
      context,
      title: t('inventory.purchasing.cancelTitle', args: {'ref': orderRef}),
      hint: t('inventory.purchasing.cancelConsequence'),
      label: t('inventory.purchasing.cancelNote'),
      confirmLabel: t('inventory.purchasing.cancel'),
      destructive: true,
    );
    if (note == null) return false;
    return _run(
      () => ref
          .read(apiProvider)
          .purchasing
          .cancelPurchaseOrder(
            id: id,
            body: CancelPurchaseOrderRequest(
              note: note.isEmpty ? null : note,
              explicitNulls: {if (note.isEmpty) 'note'},
            ),
          ),
      (_) => t('common.done'),
    );
  }

  /// Send the order to the supplier: its PDF is saved, or shared (the share
  /// sheet carries it to WhatsApp), and the server records the send.
  Future<bool> send(PurchaseOrderFull po, {required bool whatsapp}) async {
    final t = _t;
    final f = ref.read(formatProvider);
    final files = ref.read(fileGatewayProvider);
    final org = ref.read(currentOrgProvider).value?.name ?? '';
    final isOrder = po.status != 'draft' && po.status != 'to_approve';
    final reference = poReference(id: po.id, reference: po.reference);
    final title = t(
      isOrder
          ? 'inventory.purchasing.poTitle'
          : 'inventory.purchasing.rfqTitle',
    );
    final message = t(
      isOrder
          ? 'inventory.purchasing.orderMessage'
          : 'inventory.purchasing.rfqMessage',
      args: {'ref': reference, 'org': org},
    );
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
