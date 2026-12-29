// A bill the server refused is still on the floor: why, in the server's words,
// and what the cashier can do about it from where they stand. Which of it is
// possible is the core's to say (`refused_bill.rs`).
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/charge_strings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Pick another table for a bill, by its id; null: they turned back.
typedef PickBillTable = Future<String?> Function(BuildContext context);

/// The word on a refused bill's row and pill, as a key.
String refusedBillKey(RefusedBillView refused) => refused.paid
    ? 'bill.paid_waiting'
    : refused.whole
    ? 'bill.refused'
    : 'bill.refused_round';

/// The word on a bill the server refused, or a round of; null on any other.
String? refusedBillWord(MadarBridge bridge, TicketView t) =>
    switch (t.refused) {
      final refused? => chargeTr(bridge, refusedBillKey(refused)),
      _ => null,
    };

/// The words for a bill this till has the payment of already; null while it is
/// still to be charged. The core knows: once the server has a refused bill,
/// nothing on the bill itself says so any more.
String? billPaidWord(MadarBridge bridge, String ticketId) {
  final key = bridge.billPaidKey(ticketId: ticketId);
  return key.isEmpty ? null : chargeTr(bridge, key);
}

/// Send a refused bill again before Charge opens, and while the server still
/// says no, say why and ask what to do. Answers the bill to charge now: only
/// when this first send went through. Null when nothing is to be charged now;
/// after a press in here the cashier taps Charge again.
Future<TicketView?> resendBeforeCharge(
  BuildContext context,
  TicketView ticket, {
  PickBillTable? pickTable,
}) => showMadarSheet<TicketView>(
  context,
  size: SheetSize.hug,
  maxWidth: Responsive.sheetCompactMaxWidth,
  builder: (sheet) => Padding(
    padding: const EdgeInsetsDirectional.all(Space.lg),
    child: RefusedBillNotice(
      ticket: ticket,
      pickTable: pickTable,
      onChanged: (_) => Navigator.of(sheet).maybePop(),
      sendAtOnce: (t) => Navigator.of(sheet).maybePop(t),
    ),
  ),
);

enum _Doing { send, table, noTable }

/// Why the server refused the bill, with "Send again" and the other ways on.
class RefusedBillNotice extends ConsumerStatefulWidget {
  const RefusedBillNotice({
    required this.ticket,
    required this.onChanged,
    this.pickTable,
    this.sendAtOnce,
    super.key,
  });

  final TicketView ticket;

  /// The server has it now, or it is on its way again: the bill as it stands.
  final ValueChanged<TicketView> onChanged;

  /// Null: this device has no floor to pick from.
  final PickBillTable? pickTable;

  /// Send it as soon as this shows, unless it is paid, and answer here when
  /// that goes through.
  final ValueChanged<TicketView>? sendAtOnce;

  @override
  ConsumerState<RefusedBillNotice> createState() => _RefusedBillNoticeState();
}

class _RefusedBillNoticeState extends ConsumerState<RefusedBillNotice> {
  late TicketView _ticket = widget.ticket;
  _Doing? _doing;

  @override
  void initState() {
    super.initState();
    if (widget.sendAtOnce == null) return;
    if (billPaidWord(ref.read(bridgeProvider), _ticket.id) != null) return;
    _doing = _Doing.send;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_send(atOnce: true));
    });
  }

  @override
  void didUpdateWidget(RefusedBillNotice old) {
    super.didUpdateWidget(old);
    if (old.ticket != widget.ticket) _ticket = widget.ticket;
  }

  void _say(String text, {bool bad = false}) => ref
      .read(appToastProvider.notifier)
      .show(
        text,
        tone: bad ? ChipTone.danger : ChipTone.success,
        icon: bad ? 'xmark.circle' : 'checkmark.circle',
      );

  /// The bill as it stands now, by the id it has now.
  Future<TicketView?> _read(String id) async {
    try {
      return await ref.read(bridgeProvider).getTicket(ticketId: id);
    } on Exception catch (_) {
      return null;
    }
  }

  Future<void> _run(_Doing what, Future<void> Function() act) async {
    setState(() => _doing = what);
    final bridge = ref.read(bridgeProvider);
    try {
      await act();
    } on MadarError catch (e) {
      _say(bridge.humanMessage(e), bad: true);
      final now = await _read(_ticket.id);
      if (mounted && now != null) setState(() => _ticket = now);
    } finally {
      if (mounted) setState(() => _doing = null);
    }
  }

  Future<void> _landed(TicketFiredView sent, {bool atOnce = false}) async {
    final bridge = ref.read(bridgeProvider);
    final now = await _read(sent.ticketId);
    if (!mounted) return;
    if (sent.refused) {
      if (now != null) setState(() => _ticket = now);
      if (!atOnce) _say(chargeTr(bridge, 'bill.refused_title'), bad: true);
      return;
    }
    if (!atOnce) {
      _say(
        chargeTr(
          bridge,
          sent.queuedOffline ? 'bill.sent_waits' : 'bill.sent_again',
        ),
      );
    }
    if (now != null) setState(() => _ticket = now);
    (atOnce ? widget.sendAtOnce! : widget.onChanged)(now ?? _ticket);
  }

  Future<void> _send({bool atOnce = false}) => _run(_Doing.send, () async {
    final bridge = ref.read(bridgeProvider);
    final sent = await bridge.sendBillAgain(ticketId: _ticket.id);
    await _landed(sent, atOnce: atOnce);
  });

  Future<void> _table({required bool none}) async {
    String? to;
    if (!none) {
      to = await widget.pickTable!(context);
      if (to == null || !mounted) return;
    }
    await _run(none ? _Doing.noTable : _Doing.table, () async {
      final bridge = ref.read(bridgeProvider);
      await _landed(
        await bridge.refusedBillTable(ticketId: _ticket.id, tableId: to),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final refused = _ticket.refused;
    if (refused == null) return const SizedBox.shrink();
    final colors = context.madarColors;
    String tr(String key) => chargeTr(bridge, key);
    final busy = _doing != null;
    MadarButton button(_Doing what, String key, VoidCallback onTap) =>
        MadarButton(
          key: ValueKey('refused.${what.name}'),
          label: tr(key),
          variant: MadarButtonVariant.secondary,
          loading: _doing == what,
          enabled: !busy,
          onTap: onTap,
        );
    Widget hint(String key) => Text(
      tr(key),
      style: MadarType.bodySm.copyWith(color: colors.textSecondary),
    );
    return Column(
      key: const ValueKey('refused.bill'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        NoticeBanner(
          text: tr(
            refused.whole
                ? 'bill.refused_because'
                : 'bill.refused_round_because',
          ).replaceAll('{reason}', refused.reason),
          tone: ChipTone.danger,
          icon: 'exclamationmark.circle',
        ),
        button(_Doing.send, 'bill.send_again', () => unawaited(_send())),
        if (refused.whole && _ticket.tableId != null) ...[
          if (widget.pickTable != null)
            button(
              _Doing.table,
              'bill.other_table',
              () => unawaited(_table(none: false)),
            ),
          button(
            _Doing.noTable,
            'bill.without_table',
            () => unawaited(_table(none: true)),
          ),
        ],
        if (billPaidWord(bridge, _ticket.id) case final paid?) ...[
          Text(
            paid,
            style: MadarType.bodySm.copyWith(fontWeight: FontWeight.w600),
          ),
          hint('bill.paid_waiting_way'),
        ] else
          hint(refused.whole ? 'bill.refused_way' : 'bill.refused_round_way'),
      ],
    );
  }
}
