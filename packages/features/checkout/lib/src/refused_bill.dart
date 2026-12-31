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

/// The word on a bill that needs a look: the server refused it, or a round of
/// it, its guest has paid, or it may be on the list a second time. Null on any
/// other.
String? refusedBillWord(MadarBridge bridge, TicketView t) =>
    switch (billWordKey(t)) {
      final key? => chargeTr(bridge, key),
      _ => null,
    };

/// [refusedBillWord], as a key.
String? billWordKey(TicketView t) => switch (t.refused) {
  final refused? => refusedBillKey(refused),
  _ when t.alreadyPaid => 'bill.already_paid',
  _ when t.maybeThere => 'bill.maybe_there',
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
/// says no, say why and ask what to do. Answers the bill to charge now: when
/// this first send went through, or the guest pays all the same. Null when
/// nothing is to be charged now; after any other press in here the cashier taps
/// Charge again.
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
      onTake: (t) => Navigator.of(sheet).maybePop(t),
    ),
  ),
);

/// Before Charge opens for a bill that may be on the list already: it asks the
/// server, says so while it waits, and leaves what nobody can say to the
/// cashier. Answers the bill to charge; null when it is not charged now.
Future<TicketView?> sureBeforeCharge(BuildContext context, TicketView ticket) =>
    showMadarSheet<TicketView>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (sheet) => Padding(
        padding: const EdgeInsetsDirectional.all(Space.lg),
        child: UnsureBillNotice(
          ticket: ticket,
          onDone: (t) => Navigator.of(sheet).maybePop(t),
        ),
      ),
    );

/// The wait for the server's word on a bill, and the question after it.
class UnsureBillNotice extends ConsumerStatefulWidget {
  const UnsureBillNotice({
    required this.ticket,
    required this.onDone,
    super.key,
  });

  final TicketView ticket;

  /// The bill to charge now, or null: back.
  final ValueChanged<TicketView?> onDone;

  @override
  ConsumerState<UnsureBillNotice> createState() => _UnsureBillNoticeState();
}

class _UnsureBillNoticeState extends ConsumerState<UnsureBillNotice> {
  /// Null while the server is asked; then the words that stop the payment.
  String? _key;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  Future<void> _ask() async {
    final bridge = ref.read(bridgeProvider);
    String key;
    try {
      key = await bridge.beforeChargeKey(ticketId: widget.ticket.id);
    } on MadarError catch (_) {
      key = 'bill.unsure';
    }
    if (!mounted) return;
    if (key.isNotEmpty) return setState(() => _key = key);
    // The bill by the id it has now: the server's, once it has answered.
    TicketView? now;
    try {
      now = await bridge.getTicket(ticketId: widget.ticket.id);
    } on MadarError catch (_) {}
    if (mounted) widget.onDone(now ?? widget.ticket);
  }

  void _anyway() {
    ref.read(bridgeProvider).chargeAnyway(ticketId: widget.ticket.id);
    widget.onDone(widget.ticket);
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final key = _key;
    return Column(
      key: const ValueKey('unsure.bill'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        if (key == null)
          Row(
            spacing: Space.md,
            children: [
              const MadarSpinner(),
              Expanded(
                child: Text(
                  chargeTr(bridge, 'bill.asking'),
                  style: MadarType.body,
                ),
              ),
            ],
          )
        else
          NoticeBanner(
            text: chargeTr(bridge, key),
            icon: 'exclamationmark.circle',
          ),
        if (key == 'bill.unsure' || key == 'bill.unsure_paid')
          MadarButton(
            key: const ValueKey('unsure.anyway'),
            label: chargeTr(bridge, 'bill.charge_anyway'),
            variant: MadarButtonVariant.secondary,
            onTap: _anyway,
          ),
        MadarButton(
          key: const ValueKey('unsure.back'),
          label: chargeTr(bridge, 'common.back'),
          variant: MadarButtonVariant.ghost,
          onTap: () => widget.onDone(null),
        ),
      ],
    );
  }
}

/// Said when this Charge found the bill paid: whoever has just taken money for
/// it has the guest's money twice, so it stays until it is read.
Future<void> showPaidAlready(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.hug,
  maxWidth: Responsive.sheetCompactMaxWidth,
  builder: (sheet) => Consumer(
    builder: (_, ref, _) => Padding(
      key: const ValueKey('paid.already'),
      padding: const EdgeInsetsDirectional.all(Space.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          NoticeBanner(
            text: chargeTr(ref.bridge, 'bill.paid_give_back'),
            tone: ChipTone.danger,
            icon: 'exclamationmark.circle',
          ),
          MadarButton(
            key: const ValueKey('paid.already.ok'),
            label: chargeTr(ref.bridge, 'bill.seen'),
            onTap: () => Navigator.of(sheet).maybePop(),
          ),
        ],
      ),
    ),
  ),
);

enum _Doing { send, table, noTable, record }

/// Why the server refused the bill, with "Send again" and the other ways on.
class RefusedBillNotice extends ConsumerStatefulWidget {
  const RefusedBillNotice({
    required this.ticket,
    required this.onChanged,
    this.pickTable,
    this.sendAtOnce,
    this.onTake,
    this.canCharge = true,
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

  /// The guest pays now, whatever the server says: on to the payment of this
  /// bill. The word is given to the core first and counts for that one Charge.
  /// Null: no payment is taken from here.
  final ValueChanged<TicketView>? onTake;

  /// Whether this person takes payments (a waiter does not).
  final bool canCharge;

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

  void _take() {
    final bridge = ref.read(bridgeProvider);
    try {
      bridge.takeRefusedAnyway(ticketId: _ticket.id);
    } on MadarError catch (e) {
      return _say(bridge.humanMessage(e), bad: true);
    }
    widget.onTake!(_ticket);
  }

  /// The payment that waits for this bill, booked as a sale. The bill is sent
  /// once more first: taken this time, it is the bill's payment.
  Future<void> _record() => _run(_Doing.record, () async {
    final bridge = ref.read(bridgeProvider);
    final order = await bridge.recordRefusedPayment(ticketId: _ticket.id);
    _say(
      chargeTr(
        bridge,
        order == null ? 'bill.payment_waits' : 'bill.payment_recorded',
      ),
    );
    if (mounted) widget.onChanged(_ticket);
  });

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
    final paid = billPaidWord(bridge, _ticket.id);
    final record = refused.paid && widget.canCharge;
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
        if (paid != null) ...[
          Text(
            paid,
            style: MadarType.bodySm.copyWith(fontWeight: FontWeight.w600),
          ),
          if (record)
            button(
              _Doing.record,
              'bill.record_payment',
              () => unawaited(_record()),
              variant: MadarButtonVariant.primary,
            ),
          hint(record ? 'bill.record_payment_way' : 'bill.paid_waiting_way'),
        ] else if (widget.onTake != null) ...[
          MadarButton(
            key: const ValueKey('refused.take'),
            label: tr('bill.take_anyway'),
            enabled: !busy,
            onTap: _take,
          ),
          hint(refused.whole ? 'bill.take_anyway_way' : 'bill.take_round_way'),
        ] else
          hint(widget.canCharge ? 'bill.refused_way' : 'bill.refused_ask'),
      ],
    );
  }
}
