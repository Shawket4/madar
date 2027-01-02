/// Fix or cancel one pay-out (the web's `payout-fix-dialog.tsx`; owner,
/// 2026-12-22): a wrong amount is reversed exactly and entered again in one
/// step, a wrong type or note is changed, one that never happened is
/// cancelled with a reason. Nothing is deleted, and who did it stays in the
/// history shown here.
///
/// One dialog for every place that lists pay-outs: the till's report and the
/// Pay-outs report. What the person may do is the server's answer on the row
/// (`can_fix_amount`, `can_fix_labels`); an older server sends neither, so
/// nothing is offered that it would not take.
///
/// A pay-out that was not all cash is changed as one, all its ways together,
/// and only a till can: here it says its parts, and its type and note change.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        CashMovementSummaryRow,
        MethodPayoutRow,
        PayOutActFix,
        PayoutFixRequest,
        PayoutType,
        TillReportResponse;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/error_text.dart';
import '../shared/lost_answer.dart';
import 'payout_fields.dart';
import 'tills_data.dart';

/// The till report's row as the dialog takes it: its amount is signed.
/// Of one that was not all cash, [m] is the cash part and [report] has the rest.
PayoutToFix payoutOf(CashMovementSummaryRow m, TillReportResponse report) {
  final till = report.till;
  final act = m.actId;
  final parts = <PayoutPart>[
    if (act != null) ...[
      (method: 'cash', amount: m.amount.abs()),
      for (final p in report.methodPayouts ?? const [])
        if (p.actId == act &&
            p.kind == 'pay_out' &&
            p.replaced != true &&
            p.cancelled != true)
          (method: p.method, amount: p.amount.abs()),
    ],
  ];
  return PayoutToFix(
    id: m.id,
    tillId: till.id,
    branchId: till.branchId,
    amount: act == null ? m.amount.abs() : payoutWhole(parts),
    actId: act,
    parts: parts,
    note: m.note,
    type: m.payoutType,
    itemId: m.payoutItemId,
    itemName: m.payoutItemName,
    canFixAmount: m.canFixAmount ?? false,
    canFixLabels: m.canFixLabels ?? false,
    edited: m.edited ?? false,
    tillOpen: till.closedAt == null,
  );
}

/// The same for a part that was not cash: the pay-out it is of, whole.
PayoutToFix payoutOfPart(MethodPayoutRow p, TillReportResponse report) {
  final till = report.till;
  final parts = <PayoutPart>[
    for (final m in report.cashMovements)
      if (m.actId == p.actId &&
          m.kind == 'pay_out' &&
          m.replaced != true &&
          m.cancelled != true)
        (method: 'cash', amount: m.amount.abs()),
    for (final o in report.methodPayouts ?? const <MethodPayoutRow>[])
      if (o.actId == p.actId &&
          o.kind == 'pay_out' &&
          o.replaced != true &&
          o.cancelled != true)
        (method: o.method, amount: o.amount.abs()),
  ];
  return PayoutToFix(
    id: p.id,
    tillId: till.id,
    branchId: till.branchId,
    amount: payoutWhole(parts),
    actId: p.actId,
    parts: parts,
    note: p.note,
    type: p.payoutType,
    itemId: p.payoutItemId,
    itemName: p.payoutItemName,
    canFixAmount: p.canFixAmount ?? false,
    canFixLabels: p.canFixLabels ?? false,
    edited: p.edited ?? false,
    tillOpen: till.closedAt == null,
  );
}

/// Whether the row offers Fix: the server says so.
bool canFixPayout(PayoutToFix p) => p.canFixAmount || p.canFixLabels;

/// Only what changed, by its name on the wire; null = nothing did. A null
/// value clears.
Map<String, Object?>? payoutChanges(
  PayoutToFix p, {
  required int? amount,
  required String? type,
  required String? itemId,
  required String note,
  required bool asksItem,
}) {
  final out = <String, Object?>{
    if (p.canFixAmount && amount != null && amount != p.amount)
      'amount': amount,
    if (p.canFixLabels) ...{
      if (type != p.type) 'payout_type': type,
      // Changing the type away from a stock purchase clears the item by
      // itself.
      if (asksItem && itemId != p.itemId) 'payout_item_id': itemId,
      if (note.trim() != p.note.trim()) 'note': note.trim(),
    },
  };
  return out.isEmpty ? null : out;
}

/// Opens the dialog; the lists it changes refresh by themselves. Also
/// Reports' ([payoutFixOpener]).
Future<void> showPayoutFixDialog(BuildContext context, PayoutToFix payout) =>
    DashDialog.show<void>(
      context,
      builder: (_) => PayoutFixDialog(payout: payout),
    );

/// The dialog as another area opens it (Reports › Tills › Pay-outs).
const PayoutFixOpener payoutFixOpener = showPayoutFixDialog;

class PayoutFixDialog extends ConsumerStatefulWidget {
  const PayoutFixDialog({required this.payout, super.key});

  final PayoutToFix payout;

  @override
  ConsumerState<PayoutFixDialog> createState() => _PayoutFixDialogState();
}

class _PayoutFixDialogState extends ConsumerState<PayoutFixDialog> {
  PayoutToFix get _p => widget.payout;

  late int? _amount = _p.amount;
  late String? _type = _p.type;
  late String? _itemId = _p.itemId;
  late String _note = _p.note;
  String _reason = '';
  bool _cancelling = false;
  bool _busy = false;

  /// One `client_ref` per act across retries: Save again after an answer that
  /// never came is the same fix.
  final _keys = AttemptKeys();

  /// What was sent and never answered: until it is, the form stays as it was
  /// and the button sends this again. Changed and changed back, it would be
  /// answered as the first try while the books hold the second.
  Map<String, Object?>? _sent;

  void _change(VoidCallback to) {
    if (_sent == null && !_busy) setState(to);
  }

  Future<void> _send(Map<String, Object?> asked, String done) async {
    if (_busy) return;
    final changes = _sent ?? asked;
    final t = ref.read(tProvider);
    final refresh = tillsInvalidator(ref);
    final act = {'id': _p.id, ...changes};
    final type = changes['payout_type'] as String?;
    final tills = ref.read(apiProvider).tills;
    final cleared = {
      for (final e in changes.entries)
        if (e.value == null) e.key,
    };
    setState(() => _busy = true);
    try {
      final ({
        int amount,
        String note,
        String? type,
        String? item,
        bool cancelled,
      })
      now;
      // Part of it, or all of it, went another way since: this answer is only
      // about its cash.
      var moved = false;
      if (_p.actId case final whole?) {
        final out = await tills.fixPayOutAct(
          tillId: _p.tillId,
          actId: whole,
          body: PayOutActFix(
            payoutType: type == null ? null : PayoutType.fromJson(type),
            payoutItemId: changes['payout_item_id'] as String?,
            note: changes['note'] as String?,
            clientRef: _keys.keyFor(act),
            explicitNulls: cleared,
          ),
        );
        now = (
          amount: out.amount,
          note: out.note,
          type: out.payoutType,
          item: out.payoutItemId,
          cancelled: out.cancelled,
        );
      } else {
        final out = await tills.fixPayout(
          tillId: _p.tillId,
          movementId: _p.id,
          body: PayoutFixRequest(
            amount: changes['amount'] as int?,
            payoutType: type == null ? null : PayoutType.fromJson(type),
            payoutItemId: changes['payout_item_id'] as String?,
            note: changes['note'] as String?,
            cancelReason: changes['cancel_reason'] as String?,
            clientRef: _keys.keyFor(act),
            explicitNulls: cleared,
          ),
        );
        now = (
          amount: out.movement.amount.abs(),
          note: out.movement.note,
          type: out.movement.payoutType,
          item: out.movement.payoutItemId,
          cancelled: out.edit.action == 'cancel',
        );
        moved =
            !now.cancelled &&
            (out.movement.actId != null || (out.movement.cancelled ?? false));
      }
      _keys.settle(act);
      refresh();
      if (!mounted) return;
      final cancels = changes.containsKey('cancel_reason');
      final typeAsked = changes.containsKey('payout_type') ? type : _p.type;
      // Another type than a stock purchase clears the item by itself.
      final itemAsked = typeAsked != payoutStockPurchase
          ? null
          : changes.containsKey('payout_item_id')
          ? changes['payout_item_id']
          : _p.itemId;
      final asAsked = cancels
          ? now.cancelled
          : !moved &&
                !now.cancelled &&
                now.amount == (changes['amount'] ?? _p.amount) &&
                now.note.trim() == '${changes['note'] ?? _p.note}'.trim() &&
                now.item == itemAsked &&
                now.type ==
                    (changes.containsKey('payout_type') ? type : _p.type);
      if (asAsked) {
        DashToast.success(context, done);
      } else {
        DashToast.error(
          context,
          moved
              ? t('tills.changedMeanwhile')
              : now.cancelled
              ? t('tills.cancelledMeanwhile')
              : t(
                  'tills.answerOther',
                  args: {
                    'amount': ref.read(formatProvider).fmtMoney(now.amount),
                  },
                ),
        );
      }
      Navigator.of(context).pop();
    } on Object catch (e) {
      // Someone else fixed it, or the till closed: what is on screen is old.
      final old = isStaleRefusal(e);
      final lost = answerLost(e, before: _sent != null);
      if (old || lost) refresh();
      if (!mounted) return;
      DashToast.error(context, lostAnswerText(e, t) ?? sellErrorText(e, t));
      if (old) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          _busy = false;
          _sent = lost ? changes : null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => _cancelling ? _cancel() : _fix();

  Widget _cancel() {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final reason = _reason.trim();
    return DashDialog(
      key: const ValueKey('payout-cancel'),
      title: t(
        'tills.fix.cancelTitle',
        args: {'amount': fmt.fmtMoney(_p.amount)},
      ),
      description: t('tills.fix.cancelHint'),
      actions: DashDialogActions(
        cancelLabel: t(_sent == null ? 'common.back' : 'common.close'),
        onCancel: _sent == null
            ? () => setState(() => _cancelling = false)
            : null,
        label: t('tills.fix.cancel'),
        destructive: true,
        busy: _busy,
        onSave: reason.isEmpty
            ? null
            : () => _send({'cancel_reason': reason}, t('tills.fix.cancelled')),
      ),
      children: [
        DashAsSent(
          sending: _busy,
          lost: _sent != null,
          words: 'tills.answerLostCancel',
          children: [
            DashTextAreaField(
              key: const ValueKey('payout-cancel-reason'),
              label: t('tills.fix.reason'),
              value: _reason,
              onChanged: (v) => _change(() => _reason = v),
            ),
          ],
        ),
      ],
    );
  }

  Widget _fix() {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final asksItem = watchAsksPayoutItem(ref, _type);
    final data = payoutChanges(
      _p,
      amount: _amount,
      type: _type,
      itemId: _itemId,
      note: _note,
      asksItem: asksItem,
    );
    final valid = data != null && (_amount ?? 0) > 0 && data['note'] != '';
    final itemId = _p.itemId;
    final itemName = _p.itemName;
    return DashDialog(
      key: const ValueKey('payout-fix'),
      title: t('tills.fix.title'),
      description: t('tills.fix.hint'),
      actions: DashDialogActions(
        cancelLabel: t('common.close'),
        busy: _busy,
        onSave: valid ? () => _send(data, t('tills.fix.saved')) : null,
        start: _p.canFixAmount && _sent == null
            ? DashButton(
                key: const ValueKey('payout-cancel-open'),
                label: t('tills.fix.cancel'),
                variant: DashButtonVariant.outlineDanger,
                onPressed: () => setState(() => _cancelling = true),
              )
            : null,
      ),
      children: [
        DashAsSent(
          sending: _busy,
          lost: _sent != null,
          children: [
            DashMoneyField(
              key: const ValueKey('payout-fix-amount'),
              label: t('common.amount'),
              value: _amount,
              allowEmpty: true,
              enabled: _p.canFixAmount,
              onChanged: (v) => _change(() => _amount = v),
            ),
            if (_p.actId != null)
              Text(
                t(
                  'tills.fix.parts',
                  args: {'parts': payoutPartsText(t, fmt, _p.parts)},
                ),
                key: const ValueKey('payout-parts'),
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            if (!_p.canFixAmount)
              Text(
                t(switch (_p) {
                  PayoutToFix(tillOpen: false) => 'tills.fix.amountLocked',
                  PayoutToFix(actId: _?) => 'tills.fix.amountParts',
                  _ => 'tills.fix.amountSupplier',
                }),
                key: const ValueKey('payout-amount-locked'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
            if (_p.canFixLabels) ...[
              PayoutTypeField(
                key: const ValueKey('payout-type'),
                value: _type,
                onChanged: (v) => _change(() => _type = v),
              ),
              if (asksItem)
                PayoutItemField(
                  key: const ValueKey('payout-item'),
                  value: _itemId,
                  current: itemId != null && itemName != null
                      ? (id: itemId, name: itemName)
                      : null,
                  onChanged: (v) => _change(() => _itemId = v),
                ),
              DashTextField(
                key: const ValueKey('payout-fix-note'),
                label: t('common.notes'),
                value: _note,
                onChanged: (v) => _change(() => _note = v),
              ),
            ],
          ],
        ),
        if (_p.edited) _PayoutHistory(payout: _p),
      ],
    );
  }
}

/// Who changed it, when, and from what to what: oldest first.
class _PayoutHistory extends ConsumerWidget {
  const _PayoutHistory({required this.payout});

  final PayoutToFix payout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final key = payoutHistoryProvider((
      tillId: payout.tillId,
      movementId: payout.id,
      actId: payout.actId,
    ));
    final q = ref.watch(key);
    final edits = q.value;
    final Widget body;
    if (q.failedFirst) {
      body = DashErrorState(
        message: sellErrorText(q.error, t),
        onRetry: () => ref.invalidate(key),
        retrying: q.isLoading,
      );
    } else if (edits == null) {
      body = const DashSkeleton(
        height: DashMetrics.listRow,
        radius: Radii.control,
      );
    } else {
      body = DashListCard(
        children: [
          for (final e in edits)
            Padding(
              key: ValueKey('payout-edit:${e.id}'),
              padding: const EdgeInsets.all(Space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xs,
                children: [
                  Text(
                    '${e.editedByName} · '
                    '${MadarFormat.isolate(fmt.fmtDateTime(e.editedAt))}',
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                  if (e.action == 'cancel')
                    Text(
                      t(
                        'tills.fix.wasCancelled',
                        args: {'reason': e.reason ?? ''},
                      ),
                      style: DashType.body.copyWith(color: c.textPrimary),
                    )
                  else
                    for (final (label, from, to) in editLines(t, fmt, e))
                      _Change(label: label, from: from, to: to),
                ],
              ),
            ),
        ],
      );
    }
    return Column(
      key: const ValueKey('payout-history'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Semantics(
          header: true,
          child: Text(
            t('tills.fix.history'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
        ),
        body,
      ],
    );
  }
}

/// "Cash EGP 30.00 + Card EGP 20.00"; the amount alone when it has no way.
String payoutPartsText(Translator t, DashFormat fmt, List<PayoutPart> parts) =>
    [
      for (final p in parts)
        p.method.isEmpty
            ? fmt.fmtMoney(p.amount)
            : '${paymentMethodLabel(t, p.method)} '
                  '${MadarFormat.isolate(fmt.fmtMoney(p.amount))}',
    ].join(' + ');

/// What one fix changed: label, before, after.
List<(String, String, String)> editLines(
  Translator t,
  DashFormat fmt,
  PayoutChange e,
) {
  final none = t('tills.payoutItemNone');
  return [
    (
      t('common.amount'),
      payoutPartsText(t, fmt, e.oldParts),
      payoutPartsText(t, fmt, e.newParts),
    ),
    (
      t('tills.fix.type'),
      payoutTypeLabel(t, e.oldPayoutType),
      payoutTypeLabel(t, e.newPayoutType),
    ),
    (
      t('tills.payoutItem'),
      e.oldPayoutItemName ?? none,
      e.newPayoutItemName ?? none,
    ),
    (t('common.notes'), e.oldNote, e.newNote),
  ].where((r) => r.$2 != r.$3).toList();
}

class _Change extends ConsumerWidget {
  const _Change({required this.label, required this.from, required this.to});

  final String label;
  final String from;
  final String to;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final muted = DashType.body.copyWith(color: c.textSecondary);
    return Text.rich(
      TextSpan(
        style: muted,
        children: [
          TextSpan(text: '$label: '),
          TextSpan(
            text: MadarFormat.isolate(from),
            style: const TextStyle(decoration: TextDecoration.lineThrough),
          ),
          TextSpan(text: ' ${ref.watch(formatProvider).arrow} '),
          TextSpan(
            text: MadarFormat.isolate(to),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          ),
        ],
      ),
      semanticsLabel: '$label: $from ${t('tills.fix.to')} $to',
    );
  }
}
