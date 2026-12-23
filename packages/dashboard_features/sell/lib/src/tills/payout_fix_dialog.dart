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
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiException,
        CashMovementSummaryRow,
        PayoutEdit,
        PayoutFixRequest,
        PayoutRow,
        PayoutType;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/error_text.dart';
import 'payout_fields.dart';
import 'tills_data.dart';

/// A pay-out as the dialog takes it.
@immutable
class PayoutToFix {
  const PayoutToFix({
    required this.id,
    required this.tillId,
    required this.amount,
    required this.note,
    this.type,
    this.itemId,
    this.itemName,
    this.canFixAmount = false,
    this.canFixLabels = false,
    this.edited = false,
    this.tillOpen = false,
  });

  /// The till report's row: its amount is signed.
  factory PayoutToFix.fromMovement(
    CashMovementSummaryRow m, {
    required String tillId,
    required bool tillOpen,
  }) => PayoutToFix(
    id: m.id,
    tillId: tillId,
    amount: m.amount.abs(),
    note: m.note,
    type: m.payoutType,
    itemId: m.payoutItemId,
    itemName: m.payoutItemName,
    canFixAmount: m.canFixAmount ?? false,
    canFixLabels: m.canFixLabels ?? false,
    edited: m.edited ?? false,
    tillOpen: tillOpen,
  );

  /// The Pay-outs report's row.
  factory PayoutToFix.fromRow(PayoutRow r) => PayoutToFix(
    id: r.id,
    tillId: r.tillId,
    amount: r.amount.abs(),
    note: r.note,
    type: r.payoutType,
    itemId: r.payoutItemId,
    itemName: r.payoutItemName,
    canFixAmount: r.canFixAmount ?? false,
    canFixLabels: r.canFixLabels ?? false,
    edited: r.edited ?? false,
    tillOpen: r.tillOpen ?? false,
  );

  final String id;
  final String tillId;

  /// Positive.
  final int amount;
  final String note;
  final String? type;
  final String? itemId;
  final String? itemName;
  final bool canFixAmount;
  final bool canFixLabels;
  final bool edited;

  /// Why the amount is locked: a closed till, or (on an open one) a supplier
  /// payment behind it.
  final bool tillOpen;

  /// Whether the row offers Fix: the server says so.
  bool get canFix => canFixAmount || canFixLabels;
}

/// Only what changed goes to the server; null = nothing did.
PayoutFixRequest? payoutFixRequest(
  PayoutToFix p, {
  required int? amount,
  required String? type,
  required String? itemId,
  required String note,
  required bool asksItem,
}) {
  final nulls = <String>{};
  int? newAmount;
  PayoutType? newType;
  String? newItem;
  String? newNote;
  if (p.canFixAmount && amount != null && amount != p.amount) {
    newAmount = amount;
  }
  if (p.canFixLabels) {
    if (type != p.type) {
      if (type == null) {
        nulls.add('payout_type');
      } else {
        newType = PayoutType.fromJson(type);
      }
    }
    // Changing the type away from a stock purchase clears the item by itself.
    if (asksItem && itemId != p.itemId) {
      if (itemId == null) {
        nulls.add('payout_item_id');
      } else {
        newItem = itemId;
      }
    }
    if (note.trim() != p.note.trim()) newNote = note.trim();
  }
  if (nulls.isEmpty &&
      newAmount == null &&
      newType == null &&
      newItem == null &&
      newNote == null) {
    return null;
  }
  return PayoutFixRequest(
    amount: newAmount,
    payoutType: newType,
    payoutItemId: newItem,
    note: newNote,
    explicitNulls: nulls,
  );
}

/// What is on screen is old: someone else fixed it, or the till closed.
bool _movedOn(Object e) =>
    isStaleRefusal(e) ||
    e is ApiException &&
        const {'CASH_ALREADY_CORRECTED', 'PAYOUT_TILL_CLOSED'}.contains(e.code);

Future<void> showPayoutFixDialog(BuildContext context, PayoutToFix payout) =>
    showDashDialog<void>(
      context,
      builder: (_) => PayoutFixDialog(payout: payout),
    );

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

  Future<void> _send(PayoutFixRequest body, String done) async {
    if (_busy) return;
    final t = ref.read(tProvider);
    final refresh = tillsInvalidator(ref);
    final act = {'id': _p.id, ...body.toJson()};
    setState(() => _busy = true);
    try {
      await ref
          .read(apiProvider)
          .tills
          .fixPayout(
            tillId: _p.tillId,
            movementId: _p.id,
            body: PayoutFixRequest(
              amount: body.amount,
              payoutType: body.payoutType,
              payoutItemId: body.payoutItemId,
              note: body.note,
              cancelReason: body.cancelReason,
              clientRef: _keys.keyFor(act),
              explicitNulls: body.explicitNulls,
            ),
          );
      _keys.settle(act);
      refresh();
      if (!mounted) return;
      DashToast.success(context, done);
      Navigator.of(context).pop();
    } on Object catch (e) {
      final old = _movedOn(e);
      if (old) refresh();
      if (!mounted) return;
      DashToast.error(context, sellErrorText(e, t));
      if (old) {
        Navigator.of(context).pop();
      } else {
        setState(() => _busy = false);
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
        cancelLabel: t('common.back'),
        onCancel: () => setState(() => _cancelling = false),
        label: t('tills.fix.cancel'),
        destructive: true,
        busy: _busy,
        onSave: reason.isEmpty
            ? null
            : () => _send(
                PayoutFixRequest(cancelReason: reason),
                t('tills.fix.cancelled'),
              ),
      ),
      children: [
        DashTextAreaField(
          key: const ValueKey('payout-cancel-reason'),
          label: t('tills.fix.reason'),
          value: _reason,
          onChanged: (v) => setState(() => _reason = v),
        ),
      ],
    );
  }

  Widget _fix() {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final asksItem = watchAsksPayoutItem(ref, _type);
    final data = payoutFixRequest(
      _p,
      amount: _amount,
      type: _type,
      itemId: _itemId,
      note: _note,
      asksItem: asksItem,
    );
    final valid = data != null && (_amount ?? 0) > 0 && data.note != '';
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
        start: _p.canFixAmount
            ? DashButton(
                key: const ValueKey('payout-cancel-open'),
                label: t('tills.fix.cancel'),
                variant: DashButtonVariant.outlineDanger,
                onPressed: () => setState(() => _cancelling = true),
              )
            : null,
      ),
      children: [
        DashMoneyField(
          key: const ValueKey('payout-fix-amount'),
          label: t('common.amount'),
          value: _amount,
          allowEmpty: true,
          enabled: _p.canFixAmount,
          onChanged: (v) => setState(() => _amount = v),
        ),
        if (!_p.canFixAmount)
          Text(
            t(
              _p.tillOpen
                  ? 'tills.fix.amountSupplier'
                  : 'tills.fix.amountLocked',
            ),
            key: const ValueKey('payout-amount-locked'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        if (_p.canFixLabels) ...[
          PayoutTypeField(
            key: const ValueKey('payout-type'),
            value: _type,
            onChanged: (v) => setState(() => _type = v),
          ),
          if (asksItem)
            PayoutItemField(
              key: const ValueKey('payout-item'),
              value: _itemId,
              current: itemId != null && itemName != null
                  ? (id: itemId, name: itemName)
                  : null,
              onChanged: (v) => setState(() => _itemId = v),
            ),
          DashTextField(
            key: const ValueKey('payout-fix-note'),
            label: t('common.notes'),
            value: _note,
            onChanged: (v) => setState(() => _note = v),
          ),
        ],
        if (_p.edited) _PayoutHistory(tillId: _p.tillId, id: _p.id),
      ],
    );
  }
}

/// Who changed it, when, and from what to what: oldest first.
class _PayoutHistory extends ConsumerWidget {
  const _PayoutHistory({required this.tillId, required this.id});

  final String tillId;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final key = payoutHistoryProvider((tillId: tillId, movementId: id));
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
                    for (final (label, from, to) in payoutChanges(t, fmt, e))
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

/// What one fix changed: label, before, after.
List<(String, String, String)> payoutChanges(
  Translator t,
  DashFormat fmt,
  PayoutEdit e,
) {
  final none = t('tills.payoutItemNone');
  return [
    (t('common.amount'), fmt.fmtMoney(e.oldAmount), fmt.fmtMoney(e.newAmount)),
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
          const TextSpan(text: ' → '),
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
