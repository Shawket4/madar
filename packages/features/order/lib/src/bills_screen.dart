// Bills — the waiter's second tab: every open bill in the branch, MINE first.
//
// A waiter covers a colleague's table constantly, so the tab shows all of
// them and groups rather than filters. "Mine" is a display-name match: the
// ticket view carries the waiter's name and no `opened_by` id, and the
// grouping is honest about being that coarse. A bill whose kitchen round is
// ready leads its group; the rest sit longest-open first.
//
// A branch with no floor has no tables to tap, so this tab grows a "+ New
// bill" that asks only for a name and hands over to Sell.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show afterPaymentWord, refusedBillWord;
import 'package:feature_order/src/bill_screen.dart';
import 'package:feature_order/src/floor_list.dart';
import 'package:feature_order/src/order_customer_row.dart';
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/round_in_hand.dart';
import 'package:feature_order/src/sell_screen.dart';
import 'package:feature_order/src/widgets.dart' show serverNow;
import 'package:feature_order/src/words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The open bills, grouped.
class BillsScreen extends ConsumerStatefulWidget {
  const BillsScreen({this.canCharge, super.key});

  /// Handed to the Bill a row opens — see [BillScreen.canCharge]. The
  /// waiter's shell passes false; Queue › Bills is a different screen.
  final bool? canCharge;

  @override
  ConsumerState<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends ConsumerState<BillsScreen> {
  Timer? _clock;

  OrderNotifier get _notifier => ref.read(orderProvider.notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        _notifier.ensureInit().then((_) => _notifier.loadOpenTickets()),
      );
    });
    _clock = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _open(TicketView t) async {
    await MadarPages.push<void>(
      context,
      (_) => BillScreen(ticketId: t.id, canCharge: widget.canCharge),
    );
  }

  /// "+ New bill": a name, then Sell as the round builder.
  Future<void> _newBill() async {
    if (!await askRoundInHand(context, ref, null) || !mounted) return;
    final bridge = ref.read(bridgeProvider);
    final controller = TextEditingController();
    // A real customer picked for the bill; the typed name stays a name.
    CustomerView? customer;
    final name = await showMadarSheet<String>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Text(
              orderWord(bridge, 'bills.new_bill'),
              style: MadarType.h2.copyWith(
                color: sheetContext.madarColors.textPrimary,
              ),
            ),
            MadarField(
              controller: controller,
              placeholder: orderWord(bridge, 'sell.guest_name'),
              kind: MadarFieldKind.name,
              glyph: MadarGlyph.user,
              autofocus: true,
              onSubmitted: (v) => Navigator.of(sheetContext).maybePop(v),
            ),
            StatefulBuilder(
              builder: (context, setSheet) => OrderCustomerRow(
                customerId: customer?.id,
                onChanged: (c) => setSheet(() {
                  customer = c;
                  if (c != null) controller.text = c.name;
                }),
              ),
            ),
            MadarButton(
              label: bridge.tr(key: 'setup.continue'),
              onTap: () => Navigator.of(sheetContext).maybePop(controller.text),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (name == null || !mounted) return;
    if (!await _notifier.startNewBill(name, customer: customer) || !mounted) {
      return;
    }
    await MadarPages.push<void>(
      context,
      (_) => const TakeawaySellScreen(pushed: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    ref.listen(ticketTickProvider, (_, _) {
      unawaited(_notifier.loadOpenTickets());
    });

    final state = ref.watch(orderProvider);
    final me = state.displayName;
    final myId = bridge.currentSession()?.userId;
    final live = state.openTickets.where(isLiveTicket).toList(growable: false)
      ..sort((a, b) {
        final ar = a.ready ? 0 : 1;
        final br = b.ready ? 0 : 1;
        if (ar != br) return ar - br;
        return a.openedAt.compareTo(b.openedAt);
      });
    final mine = live
        .where((t) => isMyBill(t, myId: myId, myName: me))
        .toList(growable: false);
    final others = live.where((t) => !mine.contains(t)).toList(growable: false);
    final now = serverNow(ref.watch(tillConnectionProvider)).toUtc();
    final paying = ref.watch(hubBillsProvider);

    Widget group(String? title, List<TicketView> list) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          MadarSectionHeader(
            text: title,
            trailing: Text(
              '${list.length}',
              textDirection: TextDirection.ltr,
              style: MadarType.numMd.copyWith(
                color: context.madarColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: Space.md),
        ],
        MadarCard(
          flush: true,
          child: Column(
            children: [
              for (final (i, t) in list.indexed) ...[
                if (i > 0) const MadarHairline(light: true),
                _BillRow(
                  ticket: t,
                  paying: paying[t.id],
                  tableLabel: state.floorLayout?.tables
                      .where((x) => x.id == t.tableId)
                      .firstOrNull
                      ?.label,
                  currency: state.currency,
                  now: now,
                  bridge: bridge,
                  onTap: () => unawaited(_open(t)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Space.xl),
      ],
    );

    // A tab body — the shell's top bar above it already paid the top inset.
    return MadarPageScaffold(
      safeTop: false,
      title: orderWord(bridge, 'bills.title'),
      width: MadarContentWidth.full,
      actions: [
        if (!state.hasFloor)
          MadarButton(
            label: orderWord(bridge, 'bills.new_bill'),
            glyph: MadarGlyph.plus,
            size: MadarButtonSize.compact,
            onTap: () => unawaited(_newBill()),
          ),
      ],
      // Pulled: the manual sync, then the open bills re-read from the local
      // rows. The empty state pulls too.
      body: SafeArea(
        top: false,
        child: MadarRefresh(
          onRefresh: () => pullThenReread(ref, _notifier.loadOpenTickets),
          child: live.isEmpty
              ? MadarPullable(
                  child: EmptyState(
                    icon: 'doc.text',
                    title: bridge.tr(key: 'waiter.no_tickets'),
                  ),
                )
              : ListView(
                  physics: MadarRefresh.physics,
                  padding: const EdgeInsetsDirectional.only(bottom: Space.xl),
                  children: [
                    if (mine.isNotEmpty)
                      group(orderWord(bridge, 'bills.mine'), mine),
                    if (others.isNotEmpty)
                      // A section header only when the list is grouped — never
                      // "BILLS" under the page's own title.
                      group(
                        mine.isEmpty ? null : orderWord(bridge, 'bills.others'),
                        others,
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// "▌T3   ✓ Ready · 42m · Sara        235.00 ›"
class _BillRow extends StatelessWidget {
  const _BillRow({
    required this.ticket,
    required this.paying,
    required this.tableLabel,
    required this.currency,
    required this.now,
    required this.bridge,
    required this.onTap,
  });

  final TicketView ticket;

  /// Someone in the shop is charging it.
  final HubBillView? paying;
  final String? tableLabel;
  final String currency;
  final DateTime now;
  final MadarBridge bridge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final t = ticket;
    final ready = t.ready;
    final refused = refusedBillWord(bridge, t);
    final queued = t.queuedOffline || t.status == 'queued';
    final opened = DateTime.tryParse(t.openedAt);
    final age = opened == null
        ? null
        : MadarFormat.elapsed(
            now.difference(opened.toUtc()),
            locale: bridge.locale(),
          );
    final rounds = t.lines.isEmpty
        ? 0
        : t.lines.map((l) => l.roundNumber).reduce((a, b) => a > b ? a : b);
    final total = t.bill?.totalMinor ?? t.subtotalMinor;
    return MadarListRow.bill(
      title: tableLabel ?? t.customerName ?? t.ticketRef ?? '',
      meta: [
        ?afterPaymentWord(bridge, t, atTable: tableLabel != null),
        ?age,
        if (rounds > 0) '${bridge.tr(key: 'tables.round')} $rounds',
        if (t.waiterName?.trim().isNotEmpty ?? false) t.waiterName!,
        // The linked customer (and their member badge), else the typed name.
        ?billCustomerLabel(bridge, t, nameIsTitle: tableLabel == null),
      ].join(' · '),
      // What the party owes, as the server priced it — not the lines alone.
      minor: total > 0 ? total : null,
      currency: currency,
      // A sentence with a device's name in it: a line of its own, so a phone
      // shows all of it and the bill keeps its status.
      detail: paying?.words,
      status: refused != null
          ? MadarStatus(
              refused,
              tone: MadarTone.danger,
              glyph: MadarGlyph.alertCircle,
            )
          : ready
          ? MadarStatus(
              orderWord(bridge, 'bill.ready'),
              tone: MadarTone.success,
              glyph: MadarGlyph.checkCircle,
            )
          : queued
          ? MadarStatus(
              orderWord(bridge, 'bill.queued'),
              tone: MadarTone.warning,
              glyph: MadarGlyph.wifiOff,
            )
          : null,
      rail: refused != null
          ? MadarTone.danger
          : ready
          ? MadarTone.success
          : queued
          ? MadarTone.warning
          : null,
      railColor: refused != null || ready || queued ? null : colors.info,
      onTap: onTap,
    );
  }
}

/// Is [t] the signed-in waiter's own bill? By the waiter's id when the bill
/// carries one (P1 review N3: two waiters whose names differ only in spacing
/// or case are two people); else — a bill fired here and not yet back from the
/// server — by name, compared the way sign-in compares names
/// (`madar_ids::person_name::key`: trimmed, spaces collapsed, invisible marks
/// dropped, lower case).
@visibleForTesting
bool isMyBill(TicketView t, {required String? myId, required String myName}) {
  final id = t.waiterId;
  if (id != null && id.isNotEmpty && myId != null && myId.isNotEmpty) {
    return id == myId;
  }
  final mine = personNameKey(myName);
  return mine.isNotEmpty && personNameKey(t.waiterName ?? '') == mine;
}

/// The name key sign-in compares people by, in Dart for the one screen that
/// groups by name (`madar_ids::person_name::key`).
@visibleForTesting
String personNameKey(String name) => name
    .replaceAll(
      RegExp(
        '[\u200B\u200E\u200F\u061C\u202A-\u202E\u2060\u2066-\u2069\uFEFF]',
      ),
      '',
    )
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ')
    .toLowerCase();
