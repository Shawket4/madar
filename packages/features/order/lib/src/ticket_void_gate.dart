/// Who may take a bill, or one of its lines, off the floor (TILL-6, sweep
/// 2026-12-11): the core decides from the person's `tickets.void` grant.
/// A refusal is said at once; "Ask a manager" (or a limit) opens the manager
/// PIN sheet, and the approval rides on the queued void. Both acts used to be
/// offered to everyone, applied on this till at once, and refused by the
/// server for good when the person did not hold the grant.
///
/// A waiter's grant is limited in every shop, so theirs always asks (owner,
/// 2026-12-28).
library;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_history/feature_history.dart' show askManager;
import 'package:feature_order/src/order_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// May this person void bills? `null` = no (already said, or the PIN sheet
/// was dismissed); otherwise go, with the manager's approval when one was
/// needed. Ask it BEFORE the reason sheet's answer is acted on.
Future<({ApprovalView? approval})?> gateTicketVoid(
  BuildContext context,
  WidgetRef ref, {
  required String ticketId,
  String? itemId,
}) async {
  final bridge = ref.read(bridgeProvider);
  final decision = bridge.decideTicketVoid(ticketId: ticketId, itemId: itemId);
  switch (decision.outcome) {
    case 'allow':
      return (approval: null);
    case 'needs_approval':
      final approval = await askManager(
        context,
        ref,
        reason: decision.reason,
        capKey: Cap.ticketsVoid,
        approve: (b, pin) => b.approveTicketVoid(
          approverPin: pin,
          ticketId: ticketId,
          itemId: itemId,
        ),
      );
      return approval == null ? null : (approval: approval);
    default:
      ref
          .read(orderProvider.notifier)
          .showToast(
            decision.reason,
            tone: ChipTone.danger,
            icon: 'xmark.circle',
          );
      return null;
  }
}
