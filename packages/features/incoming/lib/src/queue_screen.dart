/// The Queue — the teller's one inbox: bills to charge, online orders, and
/// (only where the branch routes fired rounds to the counter) the kitchen
/// board, as segments with their counts in the label.
///
/// The Kitchen segment is gated on [tillShowsKitchen]: in `kds` mode the
/// kitchen owns its own board, and a till bumping from here would clear a
/// line off a screen a cook is still working from. Unknown mode hides it
/// too — a device that has never reached the server does not get to guess.
///
/// Both feeds are live: the screen reloads on the shell's `ticket.*` and
/// `delivery.*` ticks, so a waiter's fire on another device and a new online
/// order reach the teller at once, and both segment counts stay right
/// whichever segment is showing. The shell mounts this as a tab body; pushed
/// on its own (the sticky new-order toast's *View*) it draws a back tile.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_incoming/src/bills_segment.dart';
import 'package:feature_incoming/src/incoming_provider.dart';
import 'package:feature_incoming/src/online_segment.dart';
import 'package:feature_incoming/src/orders_segment.dart';
import 'package:feature_incoming/src/queue_strings.dart';
import 'package:feature_kds/feature_kds.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Each segment's width on a tablet or a computer: its glyph, its word and
/// its count, whole. The bar was one 420 for every segment, so with four
/// (Bills, Online, Orders, Kitchen) each word was cut to "Bi…" on a Windows
/// till with room to spare (owner, 2026-12-05).
const double _segmentWidth = 160;

class QueueScreen extends ConsumerStatefulWidget {
  const QueueScreen({
    this.initialSegment = QueueSegment.bills,
    this.onOpenBill,
    super.key,
  });

  /// Which segment opens first — the new-order toast's *View* lands on
  /// Online; the tab lands on Bills.
  final QueueSegment initialSegment;

  /// Opens the Bill for a row; the shell supplies its Bill screen. Null falls
  /// back to the shared details sheet with Charge under it.
  final OpenBill? onOpenBill;

  @override
  ConsumerState<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends ConsumerState<QueueScreen> {
  @override
  void initState() {
    super.initState();
    // Provider writes are illegal while the tree is building — seed the
    // landing segment + kick the loads right after this first build.
    unawaited(
      Future<void>.microtask(() {
        if (!mounted) return;
        ref
            .read(incomingProvider.notifier)
            .enter(segment: widget.initialSegment);
      }),
    );
  }

  /// A person's pull: the manual sync, then every feed (and the kitchen
  /// board when the till shows it) re-read from the local rows.
  Future<void> _pull({required bool kitchen}) => pullThenReread(
    ref,
    () => Future.wait([
      ref.read(incomingProvider.notifier).reload(),
      if (!kEdition && kitchen) ref.read(kdsProvider(null).notifier).load(),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    // Live ticks — listened HERE (not per-segment) so both counts stay live
    // whichever segment is showing.
    ref
      ..listen(deliveryTickProvider, (_, _) {
        unawaited(ref.read(incomingProvider.notifier).loadDeliveryOrders());
      })
      ..listen(ticketTickProvider, (_, _) {
        unawaited(ref.read(incomingProvider.notifier).loadOpenTickets());
      });
    final bridge = ref.bridge;
    var segment =
        ref.watch(incomingProvider.select((s) => s.segment)) ??
        widget.initialSegment;
    final billsCount = ref.watch(
      incomingProvider.select((s) => s.settleableTickets.length),
    );
    final onlineCount = ref.watch(
      incomingProvider.select((s) => s.onlineOrders.length),
    );
    // Null while the first read is in flight, and null forever on a device
    // that has never reached the server — both hide the segment.
    // The plan decides first: Free has bills (floor) but no online orders and
    // no kitchen board, and a paid plan shows exactly what it always did.
    final plan = ref.watch(entitlementsProvider);
    final showBills = plan.has(PlanFeature.floor);
    final showOnline = !kEdition && plan.has(PlanFeature.online);
    final showKitchen =
        !kEdition &&
        plan.has(PlanFeature.kitchen) &&
        tillShowsKitchen(ref.watch(kitchenRoutingModeProvider));
    // The mode (or the plan) can change under a teller who is standing on the
    // segment. Fall back rather than leave the control pointing at an item it
    // no longer has.
    // The order flow's list: only while the branch's switch is on. Counted
    // only then (the provider is empty and holds no beat while it is off).
    final showOrders = ref.watch(
      orderFlowSettingsProvider.select((s) => s.enabled),
    );
    final ordersCount = showOrders
        ? ref.watch(orderFlowUnitsProvider.select((units) => units.length))
        : 0;
    final available = [
      if (showBills) QueueSegment.bills,
      if (showOnline) QueueSegment.online,
      if (showOrders) QueueSegment.orders,
      if (showKitchen) QueueSegment.kitchen,
    ];
    if (available.isNotEmpty && !available.contains(segment)) {
      segment = available.first;
    }
    // Only counted when the segment exists: watching the board's family
    // member mounts it, and an unrouted till has no business holding a feed.
    final kitchenCount = !kEdition && showKitchen
        ? ref.watch(
            kdsProvider(null).select(
              (s) => s.tickets.where((t) => t.status == 'firing').length,
            ),
          )
        : 0;
    final layout = context.madarLayout;

    final segmented = MadarSegmented<QueueSegment>(
      items: [
        if (showBills)
          MadarSegmentItem(
            QueueSegment.bills,
            bridge.trOr(QueueKeys.bills),
            count: billsCount,
            glyph: MadarGlyph.receipt,
          ),
        if (!kEdition && showOnline)
          MadarSegmentItem(
            QueueSegment.online,
            bridge.trOr(QueueKeys.online),
            count: onlineCount,
            glyph: MadarGlyph.bike,
          ),
        if (!kEdition && showOrders)
          MadarSegmentItem(
            QueueSegment.orders,
            bridge.trOr(QueueKeys.orders),
            count: ordersCount,
            glyph: MadarGlyph.bag,
          ),
        if (!kEdition && showKitchen)
          MadarSegmentItem(
            QueueSegment.kitchen,
            bridge.trOr(QueueKeys.kitchen),
            count: kitchenCount,
            glyph: MadarGlyph.flame,
          ),
      ],
      value: segment,
      onChanged: ref.read(incomingProvider.notifier).setSegment,
    );

    // The segments choose what the page lists, so they sit under the title,
    // leading, on every size — not squeezed against the header's trailing
    // edge. On a tablet Online's accepting switch shares that row at its end;
    // the phone keeps accepting at the foot of Online.
    final below = layout.isPhone
        ? segmented
        : LayoutBuilder(
            builder: (context, box) {
              final online = segment == QueueSegment.online;
              // Each segment whole where the row has the room; Online's
              // accepting chips keep at least the last two fifths.
              final width = math.min(
                available.length * _segmentWidth,
                online ? box.maxWidth * 0.6 : box.maxWidth,
              );
              return Row(
                children: [
                  SizedBox(width: width, child: segmented),
                  // The accepting chips get ALL the leftover width, wrapping
                  // at its end — a Spacer beside a Flexible split it in two,
                  // and on an 8" tablet the widest chip no longer fit its half.
                  if (!kEdition && online)
                    const Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: AcceptingRow(compact: true),
                      ),
                    )
                  else
                    const Spacer(),
                ],
              );
            },
          );

    // Scaffold: every screen root owns its own Scaffold in this app.
    // A tab body — the shell's top bar above it already paid the top inset.
    return MadarPageScaffold(
      safeTop: false,
      title: bridge.trOr(QueueKeys.title),
      // One list: nothing to choose between.
      below: kEdition ? null : below,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const SizedBox(height: Space.xs),
            // Swapping widget types remounts the segment so its own
            // init (refresh) runs on (re)entry. Pulled, every segment
            // syncs and re-reads (the segments' lists sit at different
            // depths, and a short one does not scroll: pullable).
            Expanded(
              child: MadarRefresh(
                nested: true,
                onRefresh: () => _pull(kitchen: showKitchen),
                child: MadarPullable(
                  child: switch (segment) {
                    _ when kEdition => BillsSegment(
                      onOpenBill: widget.onOpenBill,
                    ),
                    QueueSegment.bills => BillsSegment(
                      onOpenBill: widget.onOpenBill,
                    ),
                    QueueSegment.online => const OnlineSegment(),
                    // The cook's own board, minus its header — one widget
                    // and one provider family, so the counter and the
                    // kitchen cannot disagree about a line. Falls back to
                    // Bills if the mode changed out from under a selected
                    // segment.
                    QueueSegment.kitchen => const KdsBoardBody(stationId: null),
                    QueueSegment.orders => const OrdersSegment(),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
