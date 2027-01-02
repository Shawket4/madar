/// Move cash in or out of MY open till
/// (`features/tills/cash-movement-dialog.tsx`, SELL-TIL-034–037).
///
/// A pay-out (Cash out) says what it was for (owner, 2026-12-12): one of the
/// five types as chips, REQUIRED, none picked at first (a default would turn
/// every hurried tap into "Expense" and the Pay-outs report would lie), Save
/// off with the hint until one is. A stock purchase may name what was
/// bought from the org's active, unarchived inventory items, when the plan
/// has inventory and the person can read it (hidden otherwise, as on the
/// web); nothing is added to stock. Both are labels: the amount and the
/// drawer are exactly as before. Cash in sends neither. The fields come in
/// the till's order: direction, amount, type, item, note. The words are the
/// web's (`tills.payout*`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show CashMovementRequest, PayoutType;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'open_till_dialog.dart' show parseAmount;
import 'payout_fields.dart';
import 'tills_data.dart';
import '../shared/error_text.dart';
import '../shared/lost_answer.dart';

Future<void> showCashMovementDialog(
  BuildContext context, {
  required String tillId,
}) => DashDialog.show<void>(
  context,
  builder: (_) => CashMovementDialog(tillId: tillId),
);

/// Which way the cash goes.
enum CashDirection { cashIn, cashOut }

class CashMovementDialog extends ConsumerStatefulWidget {
  const CashMovementDialog({required this.tillId, super.key});

  final String tillId;

  @override
  ConsumerState<CashMovementDialog> createState() => _CashMovementDialogState();
}

class _CashMovementDialogState extends ConsumerState<CashMovementDialog> {
  // Opens on Cash in with a blank amount and note.
  CashDirection _direction = CashDirection.cashIn;
  String _amount = '';
  String _note = '';
  bool _pending = false;

  /// What a pay-out was for (a [payoutTypes] word); none until picked.
  String? _payoutType;

  /// The inventory item a stock purchase names; none = not named.
  String? _itemId;

  /// One `client_ref` per movement across retries: the server answers a
  /// key it has seen with that movement, so Save after an answer that never
  /// came is the same pay-out, never a second one (FDASH-W2-11).
  final _keys = AttemptKeys();

  /// What was sent and never answered: until it is, the form stays as it was
  /// and Save sends this again. Another amount under it would be booked beside
  /// the first.
  CashMovementRequest? _sent;

  void _change(VoidCallback to) {
    if (_sent == null && !_pending) setState(to);
  }

  double? get _value {
    final n = parseAmount(_amount);
    return n != null && n.isFinite && n > 0 ? n : null;
  }

  bool get _out => _direction == CashDirection.cashOut;

  /// Cash out needs its type.
  bool get _valid =>
      _value != null &&
      _note.trim().isNotEmpty &&
      (!_out || _payoutType != null);

  /// The type this movement sends: only a pay-out's.
  String? get _sentType => _out ? _payoutType : null;

  /// The item this movement sends: only a stock purchase's.
  String? get _sentItem =>
      _sentType == payoutStockPurchase && (_itemId?.isNotEmpty ?? false)
      ? _itemId
      : null;

  Future<void> _submit() async {
    final v = _value;
    if (v == null || !_valid || _pending) return;
    final t = ref.read(tProvider);
    final refresh = tillsInvalidator(ref);
    final sign = _direction == CashDirection.cashOut ? -1 : 1;
    final amount = egpToPiastres(v) * sign;
    final note = _note.trim();
    final type = _sentType;
    final item = _sentItem;
    final act = {
      'till': widget.tillId,
      'amount': amount,
      'note': note,
      'type': ?type,
      'item': ?item,
    };
    final body =
        _sent ??
        CashMovementRequest(
          amount: amount,
          note: note,
          clientRef: _keys.keyFor(act),
          payoutType: type == null ? null : PayoutType.fromJson(type),
          payoutItemId: item,
        );
    setState(() => _pending = true);
    try {
      final saved = await ref
          .read(apiProvider)
          .tills
          .addCashMovement(tillId: widget.tillId, body: body);
      _keys.settle(act);
      refresh();
      if (!mounted) return;
      if (saved.amount == body.amount &&
          saved.note.trim() == body.note &&
          saved.payoutType == body.payoutType?.value &&
          saved.payoutItemId == body.payoutItemId) {
        DashToast.success(context, t('tills.cashRecorded'));
      } else {
        DashToast.error(
          context,
          t(
            'tills.answerOther',
            args: {
              'amount': ref.read(formatProvider).fmtMoney(saved.amount.abs()),
            },
          ),
        );
      }
      Navigator.of(context).pop();
    } on Object catch (e) {
      final lost = answerLost(e, before: _sent != null);
      // It may be in the list already.
      if (lost) refresh();
      if (!mounted) return;
      DashToast.error(context, lostAnswerText(e, t) ?? sellErrorText(e, t));
      setState(() {
        _pending = false;
        _sent = lost ? body : null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    return DashDialog(
      title: t('tills.cashMovement'),
      description: t('tills.cashMovementDesc'),
      actions: DashDialogActions(
        busy: _pending,
        onSave: _valid ? _submit : null,
      ),
      children: [
        DashAsSent(
          sending: _pending,
          lost: _sent != null,
          children: [
            Semantics(
              container: true,
              label: t('tills.cashDialog.direction'),
              child: Row(
                spacing: Space.sm,
                children: [
                  Expanded(
                    child: DirectionButton(
                      label: t('tills.cashIn'),
                      icon: 'arrow-down-left',
                      tone: DashTone.success,
                      pressed: _direction == CashDirection.cashIn,
                      onTap: () =>
                          _change(() => _direction = CashDirection.cashIn),
                    ),
                  ),
                  Expanded(
                    child: DirectionButton(
                      label: t('tills.cashOut'),
                      icon: 'arrow-up-right',
                      tone: DashTone.danger,
                      pressed: _direction == CashDirection.cashOut,
                      onTap: () =>
                          _change(() => _direction = CashDirection.cashOut),
                    ),
                  ),
                ],
              ),
            ),
            DashTextField(
              key: const ValueKey('cash-amount'),
              label: t('common.amount'),
              value: _amount,
              onChanged: (v) => _change(() => _amount = v),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textDirection: TextDirection.ltr,
              mono: true,
            ),
            if (_out) ...[
              PayoutTypeField(
                key: const ValueKey('payout-type'),
                value: _payoutType,
                onChanged: (v) => _change(() => _payoutType = v),
              ),
              if (watchAsksPayoutItem(ref, _payoutType))
                PayoutItemField(
                  key: const ValueKey('payout-item'),
                  value: _itemId,
                  onChanged: (v) => _change(() => _itemId = v),
                ),
            ],
            DashTextField(
              key: const ValueKey('cash-note'),
              label: t('common.notes'),
              placeholder: t('tills.cashNotePlaceholder'),
              value: _note,
              onChanged: (v) => _change(() => _note = v),
            ),
          ],
        ),
      ],
    );
  }
}

/// One half of a pressed/unpressed pair (`aria-pressed`): the chosen one is
/// filled with its [tone] (success for cash in, destructive for cash out),
/// the other is an outline.
class DirectionButton extends StatelessWidget {
  const DirectionButton({
    required this.label,
    required this.icon,
    required this.tone,
    required this.pressed,
    required this.onTap,
    super.key,
  });

  final String label;
  final String icon;
  final DashTone tone;
  final bool pressed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final onFill = Theme.of(context).brightness == Brightness.dark
        ? c.chrome
        : c.surface;
    return Semantics(
      toggled: pressed,
      child: DashPressable(
        onTap: onTap,
        selected: pressed,
        semanticLabel: label,
        excludeChildSemantics: true,
        builder: (context, s) {
          final fill = pressed
              ? tone.solid(c)
              : (s.highlighted ? c.hover : c.card);
          final fg = pressed ? onFill : c.textPrimary;
          return AnimatedContainer(
            duration: DashMotion.of(context, DashMotion.fast),
            height: DashMetrics.target,
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            foregroundDecoration: dashFocusRing(
              context,
              s,
              BorderRadius.circular(Radii.sm),
            ),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(Radii.sm),
              border: pressed ? null : Border.all(color: c.input),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: Space.sm,
              children: [
                DashIcon(icon, size: IconSize.sm, color: fg),
                Flexible(
                  child: MadarClippedText(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashType.bodyMedium.copyWith(color: fg),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
