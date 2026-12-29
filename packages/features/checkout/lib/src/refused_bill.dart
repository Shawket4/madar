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
    ? 'bill.refused_paid'
    : refused.whole
    ? 'bill.refused'
    : 'bill.refused_round';

/// The word on a bill the server refused, or a round of; null on any other.
String? refusedBillWord(MadarBridge bridge, TicketView t) =>
    switch (t.refused) {
      final refused? => chargeTr(bridge, refusedBillKey(refused)),
      _ => null,
    };

/// Send a refused bill again before Charge opens, and while the server still
/// says no, say why and ask what to do. Answers the bill to charge now; null
/// when nothing is to be charged (they turned back, or it was paid before).
Future<TicketView?> settleRefusedBill(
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
      sendAtOnce: !(ticket.refused?.paid ?? false),
      onTake: (t) => unawaited(Navigator.of(sheet).maybePop(t)),
      onChanged: (t) => unawaited(Navigator.of(sheet).maybePop(t)),
    ),
  ),
);

enum _Doing { send, table, noTable, record }

/// Why the server refused the bill, with "Send again" and the other ways on.
class RefusedBillNotice extends ConsumerStatefulWidget {
  const RefusedBillNotice({
    required this.ticket,
    required this.onChanged,
    this.onTake,
    this.pickTable,
    this.sendAtOnce = false,
    this.mayRecord = true,
    super.key,
  });

  final TicketView ticket;

  /// The server has it now, or it is on its way again: the bill as it stands,
  /// or null when its payment was recorded.
  final ValueChanged<TicketView?> onChanged;

  /// Take the guest's payment though it was refused. Null: not offered here.
  final ValueChanged<TicketView>? onTake;

  /// Null: this device has no floor to pick from.
  final PickBillTable? pickTable;

  /// Send it as soon as this shows.
  final bool sendAtOnce;

  /// Whether this person books payments.
  final bool mayRecord;

  @override
  ConsumerState<RefusedBillNotice> createState() => _RefusedBillNoticeState();
}

class _RefusedBillNoticeState extends ConsumerState<RefusedBillNotice> {
  late TicketView _ticket = widget.ticket;
  _Doing? _doing;

  @override
  void initState() {
    super.initState();
    if (!widget.sendAtOnce) return;
    _doing = _Doing.send;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_send(quietly: true));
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

  Future<void> _landed(TicketFiredView sent, {bool quietly = false}) async {
    final bridge = ref.read(bridgeProvider);
    final now = await _read(sent.ticketId);
    if (!mounted) return;
    if (sent.refused) {
      if (now != null) setState(() => _ticket = now);
      if (!quietly) _say(chargeTr(bridge, 'bill.refused_title'), bad: true);
      return;
    }
    if (!quietly) {
      _say(
        chargeTr(
          bridge,
          sent.queuedOffline ? 'bill.sent_waits' : 'bill.sent_again',
        ),
      );
    }
    widget.onChanged(now ?? _ticket);
  }

  Future<void> _send({bool quietly = false}) => _run(
    _Doing.send,
    () async => _landed(
      await ref.read(bridgeProvider).sendBillAgain(ticketId: _ticket.id),
      quietly: quietly,
    ),
  );

  Future<void> _table({required bool none}) async {
    String? to;
    if (!none) {
      to = await widget.pickTable!(context);
      if (to == null || !mounted) return;
    }
    await _run(
      none ? _Doing.noTable : _Doing.table,
      () async => _landed(
        await ref
            .read(bridgeProvider)
            .refusedBillTable(ticketId: _ticket.id, tableId: to),
      ),
    );
  }

  Future<void> _record() => _run(_Doing.record, () async {
    final bridge = ref.read(bridgeProvider);
    await bridge.recordRefusedPayment(ticketId: _ticket.id);
    _say(chargeTr(bridge, 'bill.payment_recorded'));
    if (mounted) widget.onChanged(null);
  });

  void _take(RefusedBillView refused) {
    final bridge = ref.read(bridgeProvider);
    if (refused.sure) {
      try {
        bridge.takeRefusedBillAnyway(ticketId: _ticket.id);
      } on MadarError catch (e) {
        _say(bridge.humanMessage(e), bad: true);
        return;
      }
    }
    widget.onTake!(_ticket);
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final refused = _ticket.refused;
    if (refused == null) return const SizedBox.shrink();
    final colors = context.madarColors;
    String tr(String key) => chargeTr(bridge, key);
    final busy = _doing != null;
    MadarButton button(
      _Doing what,
      String key,
      VoidCallback onTap, {
      MadarButtonVariant variant = MadarButtonVariant.secondary,
    }) => MadarButton(
      key: ValueKey('refused.${what.name}'),
      label: tr(key),
      variant: variant,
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
            refused.whole ? 'bill.refused_because' : 'bill.refused_round_because',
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
        if (refused.paid) ...[
          if (refused.sure && widget.mayRecord) ...[
            button(
              _Doing.record,
              'bill.record_payment',
              () => unawaited(_record()),
              variant: MadarButtonVariant.primary,
            ),
            hint('bill.record_payment_hint'),
          ],
        ] else if (widget.onTake != null) ...[
          MadarButton(
            key: const ValueKey('refused.take'),
            label: tr(refused.sure ? 'bill.take_anyway' : 'bill.take_and_wait'),
            enabled: !busy,
            onTap: () => _take(refused),
          ),
          hint(
            refused.sure
                ? 'bill.take_anyway_hint'
                : 'bill.take_and_wait_hint',
          ),
        ],
      ],
    );
  }
}
