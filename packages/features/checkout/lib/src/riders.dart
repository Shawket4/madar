/// The shop's own riders at the till: the strip of who is out, the sheet that
/// sends orders with one, and the pane that takes the cash when they are back.
///
/// Presentation only. Who has what, what they said at the doors, what they
/// owe, and why a count cannot be taken are the core's answers (`riders()`,
/// `riderCount()`): every edit asks again and draws what comes back. With
/// nobody out the strip takes no room.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/delivery_printing.dart';
import 'package:feature_checkout/src/order_flow.dart' show flowStripHeight;
import 'package:feature_checkout/src/payment_ways.dart' show paymentGlyph;
import 'package:feature_checkout/src/receipt_printing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:rust_bridge/rust_bridge.dart';

// ── Words ────────────────────────────────────────────────────────────────

/// "2 orders", in the form the count takes.
String _orders(MadarBridge bridge, int n) =>
    bridge.trCount(key: 'riders.n_orders', n: n).replaceAll('{count}', '$n');

/// "Ahmed · 3" while they have orders, else the name alone.
String _nameAndCount(RiderView r) =>
    r.ordersOut == 0 ? r.name : '${r.name} · ${r.ordersOut}';

/// "2 of 3 done" once they say how it goes at the doors; null before.
String? _doneOf(MadarBridge bridge, RiderView r) => (r.done ?? 0) == 0
    ? null
    : bridge
          .tr(key: 'riders.done_of')
          .replaceAll('{done}', '${r.done}')
          .replaceAll('{count}', '${r.ordersOut}');

/// "1 coming back"; null when nothing is.
String? _comingBack(MadarBridge bridge, RiderView r) => (r.comingBack ?? 0) == 0
    ? null
    : bridge
          .tr(key: 'riders.coming_back')
          .replaceAll('{count}', '${r.comingBack}');

/// "Out 42m".
String _outFor(MadarBridge bridge, RiderView r) => switch (r.outSince) {
  final since? =>
    bridge
        .tr(key: 'riders.out')
        .replaceAll('{time}', bridge.formatElapsedSince(rfc3339: since)),
  null => '',
};

String _money(BuildContext context, WidgetRef ref, int minor) =>
    MadarFormat.money(
      minor,
      currency: ref.watch(_currency),
      locale: MadarFormat.localeOf(context),
    );

/// "Today: 14 orders · delivery fees EGP 280": what a shop pays riders by.
String _today(BuildContext context, WidgetRef ref, RiderView r) => ref.bridge
    .tr(key: 'riders.today')
    .replaceAll('{orders}', _orders(ref.bridge, r.todayOrders))
    .replaceAll('{amount}', _money(context, ref, r.todayFeesMinor));

/// `D42 Omar`: the number on the bag, then who it is for.
String deliveryTitle(DeliveryOrderView o) =>
    [?o.number, o.customerName].where((s) => s.trim().isNotEmpty).join(' ');

/// What went wrong with a live act, for the screen that asked: no answer is
/// said as what it is, and an expired sign-in raises the app's own request.
/// [money]: an act the core sends again as the same act.
UiText _failure(Ref ref, MadarError e, {bool money = false}) {
  if (isTransportError(e)) {
    ref.read(tillConnectionProvider.notifier).reportError(e);
    return UiText.key(money ? 'err.money_unsure' : 'err.network');
  }
  if (e is MadarError_Unauthenticated) {
    ref.read(reauthRequestProvider.notifier).request();
  }
  return UiText.error(e);
}

final ProviderListenable<String> _currency = shellProvider.select(
  (s) => s.session?.currencyCode ?? '',
);

/// How often a shown wait is re-read; waits are shown in whole minutes.
final StreamProvider<int> _beatProvider = StreamProvider.autoDispose<int>(
  (ref) => Stream<int>.periodic(kOrderFlowBeat, (i) => i),
);

/// Does this shop send orders with riders: its phone orders are on, or it has
/// a rider? Everywhere else the queue keeps the steps it always had.
final shopUsesRidersProvider = Provider<bool>(
  (ref) =>
      ref.watch(phoneOrdersOnProvider) ||
      ref.watch(ridersProvider).any((r) => r.onList || r.ordersOut > 0),
);

/// Ring [phone] from this device, where it can.
void _call(WidgetRef ref, String phone) => unawaited(
  ref.read(externalLinkOpenerProvider)(Uri(scheme: 'tel', path: phone)),
);

/// Print the slip for an order's bag, again.
void printBagSlip(WidgetRef ref, String orderId) {
  final bridge = ref.read(bridgeProvider);
  final toast = ref.read(appToastProvider.notifier);
  void failed(String text) => toast.show(text, tone: ChipTone.danger);
  final slip = bridge.deliverySlip(orderId: orderId);
  if (slip == null) {
    failed(bridge.tr(key: 'receipt.print_failed'));
    return;
  }
  unawaited(
    printDeliveryPaper(
      bridge,
      ref.read(printerServiceProvider),
      slip: slip,
      onFailure: failed,
    ),
  );
}

// ── The strip ────────────────────────────────────────────────────────────

/// Who is out with orders: a chip each, "Ahmed · 3" over the cash they bring
/// and how long they have been gone; "Ahmed · 2 of 3 done" as they say how it
/// goes, and a warning when something comes back. A tap opens their pane.
/// After them, who is back and delivered today: how many orders and the
/// delivery fees, which is what they are paid by when the day closes. Zero
/// height with neither.
class RidersStrip extends ConsumerWidget {
  const RidersStrip({
    this.padding = EdgeInsetsDirectional.zero,
    this.onOpen,
    this.selectedId,
    super.key,
  });

  /// Around the strip when it shows.
  final EdgeInsetsGeometry padding;

  /// Where the pane opens beside the list; null opens it over the screen.
  final ValueChanged<String>? onOpen;

  /// The rider whose pane is open beside the list.
  final String? selectedId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(ridersProvider);
    final shown = [
      ...all.where(_isOut),
      ...all.where((r) => !_isOut(r) && r.todayOrders > 0),
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    ref.watch(_beatProvider);
    return Padding(
      padding: padding,
      child: Semantics(
        container: true,
        label: ref.bridge.tr(key: 'riders.with'),
        child: SizedBox(
          height: flowStripHeight(context),
          child: ListView.separated(
            key: const ValueKey('riders-strip'),
            scrollDirection: Axis.horizontal,
            itemCount: shown.length,
            separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
            itemBuilder: (context, i) => _RiderChip(
              rider: shown[i],
              selected: shown[i].id == selectedId,
              onTap: () => !_isOut(shown[i])
                  ? unawaited(_showRiderForm(context, rider: shown[i]))
                  : onOpen == null
                  ? unawaited(showRiderPane(context, shown[i].id))
                  : onOpen!(shown[i].id),
            ),
          ),
        ),
      ),
    );
  }
}

/// There is something of theirs to count.
bool _isOut(RiderView r) => r.ordersOut > 0 || r.unsaved;

class _RiderChip extends ConsumerWidget {
  const _RiderChip({
    required this.rider,
    required this.selected,
    required this.onTap,
  });

  final RiderView rider;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final out = _isOut(rider);
    final since = rider.outSince;
    final done = _doneOf(bridge, rider);
    final back = _comingBack(bridge, rider);
    final warns = rider.unsaved || back != null;
    final detail = rider.unsaved
        ? bridge.tr(key: 'riders.not_saved')
        : out
        ? [
            ?back,
            _money(context, ref, rider.cashMinor),
            if (since != null) bridge.formatElapsedSince(rfc3339: since),
          ].join(' · ')
        : [
            _orders(bridge, rider.todayOrders),
            _money(context, ref, rider.todayFeesMinor),
          ].join(' · ');
    return Semantics(
      button: true,
      selected: selected,
      label: [
        rider.name,
        if (out) done ?? _orders(bridge, rider.ordersOut),
        if (out) detail else _today(context, ref, rider),
      ].join('. '),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: warns
            ? colors.warningBg
            : out
            ? colors.surfaceAlt
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.control),
          side: BorderSide(
            color: selected
                ? colors.accent
                : warns
                ? colors.warning
                : colors.border,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('rider-chip:${rider.id}'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: 150,
              maxWidth: MediaQuery.textScalerOf(context).scale(320),
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: Space.md,
                vertical: Space.xs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Space.sm,
                children: [
                  MadarGlyphIcon(
                    rider.unsaved
                        ? MadarGlyph.alertTriangle
                        : back != null
                        ? MadarGlyph.undo
                        : out
                        ? MadarGlyph.bike
                        : MadarGlyph.user,
                    color: warns ? colors.warning : colors.textSecondary,
                  ),
                  Flexible(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MadarClippedText(
                          done == null
                              ? _nameAndCount(rider)
                              : '${rider.name} · $done',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MadarType.title.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                        MadarClippedText(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MadarType.bodySm.copyWith(
                            color: warns
                                ? colors.warning
                                : colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Send ─────────────────────────────────────────────────────────────────

/// What a Send sheet is for: the order whose Send was tapped, or the rider
/// whose orders another one takes.
typedef _SendFor = ({String? orderId, String? fromRider});

/// The orders the sheet offers: what a rider still has in the bag when it
/// changes hands, else every one that may go. Local rows.
final FutureProviderFamily<List<DeliveryOrderView>, _SendFor>
_sendableProvider = FutureProvider.autoDispose
    .family<List<DeliveryOrderView>, _SendFor>((ref, target) async {
      ref
        ..watch(deliveryTickProvider)
        ..watch(syncTickProvider);
      final bridge = ref.localizedBridge;
      try {
        final rows = await bridge.listDeliveryOrders(
          status: 'confirmed,preparing,ready,out_for_delivery',
        );
        if (target.fromRider case final from?) {
          final count = bridge.riderCount(riderId: from, lines: const []);
          final handedOver = {
            for (final r in count?.rows ?? const <CountRow>[])
              if (r.doorAt != null && r.line.outcome == _delivered) r.order.id,
          };
          // As their pane lists them: the first to leave first.
          String left(DeliveryOrderView o) => '${o.outAt ?? ''} ${o.createdAt}';
          return [
            for (final o in rows)
              if (o.riderId == from &&
                  (o.withRider ?? false) &&
                  !handedOver.contains(o.id))
                o,
          ]..sort((a, b) => left(a).compareTo(left(b)));
        }
        final zone = rows
            .where((o) => o.id == target.orderId)
            .firstOrNull
            ?.zoneName;
        // The one tapped, then its neighbours, then who was promised first.
        int rank(DeliveryOrderView o) => o.id == target.orderId
            ? 0
            : zone != null && o.zoneName == zone
            ? 1
            : 2;
        String due(DeliveryOrderView o) => o.promisedReadyAt ?? o.createdAt;
        return [
          for (final o in rows)
            if (o.canSend ?? false) o,
        ]..sort((a, b) {
          final byRank = rank(a) - rank(b);
          return byRank != 0 ? byRank : due(a).compareTo(due(b));
        });
      } on MadarError {
        return const [];
      }
    });

@immutable
class _SendState {
  const _SendState({
    this.riderId,
    this.addedId,
    this.picked,
    this.busy = false,
    this.error,
  });

  final String? riderId;

  /// Whoever was added to the list from this sheet: their phone is still to
  /// connect, and they are standing there.
  final String? addedId;

  /// The ticked orders; null: every order the sheet offers.
  final Set<String>? picked;
  final bool busy;
  final UiText? error;

  bool isPicked(DeliveryOrderView o) => picked?.contains(o.id) ?? true;

  _SendState copyWith({
    String? Function()? riderId,
    String? addedId,
    Set<String>? picked,
    bool busy = false,
    UiText? error,
  }) => _SendState(
    riderId: riderId == null ? this.riderId : riderId(),
    addedId: addedId ?? this.addedId,
    picked: picked ?? this.picked,
    busy: busy,
    error: error,
  );
}

class _SendNotifier extends Notifier<_SendState> {
  _SendNotifier(this.target);

  final _SendFor target;

  /// What was sent and got no answer, and what to say when it had landed.
  ({RiderView rider, Set<String> orders, VoidCallback say})? _unanswered;

  @override
  _SendState build() {
    // The shop's one rider is who takes it. With more the teller says who: a
    // rider with no orders may be at home.
    final list = [
      for (final r in ref.read(ridersProvider))
        if (r.onList && r.id != target.fromRider) r,
    ];
    return _SendState(
      riderId: list.length == 1 ? list.single.id : null,
      picked: target.orderId == null ? null : {target.orderId!},
    );
  }

  void pickRider(String id) => state = state.copyWith(riderId: () => id);

  void pickAdded(String id) =>
      state = state.copyWith(riderId: () => id, addedId: id);

  void toggle(DeliveryOrderView order, List<DeliveryOrderView> offered) {
    final picked = {
      for (final o in offered)
        if (state.isPicked(o)) o.id,
    };
    if (!picked.remove(order.id)) picked.add(order.id);
    state = state.copyWith(picked: picked);
  }

  /// Send [orders] with [rider]. No answer keeps everything: the same tap
  /// sends the same thing. [showCode] connects their phone: the toast offers
  /// it while none is.
  Future<bool> send(
    RiderView rider,
    List<DeliveryOrderView> orders, {
    required VoidCallback showCode,
  }) async {
    final toast = ref.read(appToastProvider.notifier);
    final bridge = ref.read(bridgeProvider);
    final offer = rider.app == false;
    void say() => toast.show(
      bridge.tr(key: 'riders.sent').replaceAll('{name}', rider.name),
      tone: ChipTone.success,
      icon: 'bicycle',
      actionLabel: bridge.tr(key: 'riders.show_code'),
      action: offer ? showCode : null,
      seconds: offer ? 10 : 2.6,
    );
    _unanswered = (
      rider: rider,
      orders: {for (final o in orders) o.id},
      say: say,
    );
    final sent = await _run(
      (bridge) => bridge.sendWithRider(
        riderId: rider.id,
        orderIds: [for (final o in orders) o.id],
        fromRider: target.fromRider,
      ),
      done: say,
    );
    // The rows may have said so while the call was still out.
    return sent || (ref.mounted && landed());
  }

  /// The answer was lost, and the rows say the orders left with that rider
  /// after all: said now, and there is nothing left to do here.
  bool landed() {
    final asked = _unanswered;
    if (state.busy || asked == null) return false;
    final bridge = ref.read(bridgeProvider);
    final now = bridge.riderCount(riderId: asked.rider.id, lines: const []);
    final theirs = {
      for (final r in now?.rows ?? const <CountRow>[]) r.order.id,
    };
    if (!theirs.containsAll(asked.orders)) return false;
    _unanswered = null;
    asked.say();
    return true;
  }

  /// The tapped order leaves with nobody the till knows: today's own step.
  Future<bool> sendWithoutRider(DeliveryOrderView order) => _run(
    (bridge) => bridge.deliverySetStatus(
      id: order.id,
      status: 'out_for_delivery',
      from: order.status,
    ),
  );

  Future<bool> _run(
    Future<void> Function(MadarBridge bridge) act, {
    VoidCallback? done,
  }) async {
    if (state.busy) return false;
    state = state.copyWith(busy: true);
    final bridge = ref.read(bridgeProvider);
    try {
      await act(bridge);
      done?.call();
      return true;
    } on MadarError catch (e) {
      if (!ref.mounted) return false;
      if (!isTransportError(e)) _unanswered = null;
      final error = _failure(ref, e);
      // The core has read the server's rows again: an order that can no
      // longer go is unticked, a rider taken off the list unpicked.
      ref
        ..invalidate(_sendableProvider(target))
        ..invalidate(ridersProvider);
      final offered = await ref.read(_sendableProvider(target).future);
      if (!ref.mounted) return false;
      final riders = ref.read(ridersProvider);
      state = state.copyWith(
        error: error,
        riderId: () => riders.any((r) => r.onList && r.id == state.riderId)
            ? state.riderId
            : null,
        picked: {
          for (final o in offered)
            if (state.isPicked(o)) o.id,
        },
      );
      return false;
    }
  }
}

final NotifierProviderFamily<_SendNotifier, _SendState, _SendFor>
_sendProvider = NotifierProvider.autoDispose
    .family<_SendNotifier, _SendState, _SendFor>(_SendNotifier.new);

/// Pick who takes [orderId], and what else goes with them. True once sent.
Future<bool> showSendSheet(BuildContext context, {required String orderId}) =>
    _showSend(context, (orderId: orderId, fromRider: null));

Future<bool> _showSend(BuildContext context, _SendFor target) async =>
    await showMadarSheet<bool>(
      context,
      size: SheetSize.large,
      builder: (_) => _SendSheet(target: target),
    ) ??
    false;

class _SendSheet extends ConsumerWidget {
  const _SendSheet({required this.target});

  final _SendFor target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final state = ref.watch(_sendProvider(target));
    final notifier = ref.read(_sendProvider(target).notifier);
    final offered =
        ref.watch(_sendableProvider(target)).value ??
        const <DeliveryOrderView>[];
    final all = [
      for (final r in ref.watch(ridersProvider))
        if (r.onList && r.id != target.fromRider) r,
    ];
    // Who has nothing first; the core's own order otherwise.
    final riders = [
      ...all.where((r) => r.ordersOut == 0),
      ...all.where((r) => r.ordersOut > 0),
    ];
    final rider = riders.where((r) => r.id == state.riderId).firstOrNull;
    final picked = offered.where(state.isPicked).toList();
    final tapped = offered.where((o) => o.id == target.orderId).firstOrNull;
    ref.listen(_sendableProvider(target), (_, _) {
      if (notifier.landed()) MadarSheet.close(context, true);
    });

    Future<void> run(Future<bool> Function() act) async {
      if (await act() && context.mounted) MadarSheet.close(context, true);
    }

    return _PinnedSheet(
      key: const ValueKey('send-sheet'),
      title: t(
        target.fromRider == null ? 'riders.send_title' : 'riders.change',
      ),
      pinned: [
        if (state.error case final error?) _ErrorBanner(error.of(bridge)),
        if (rider == null)
          MadarButton(
            label: t('riders.pick_first'),
            enabled: false,
            onTap: () {},
          )
        else
          MadarButton(
            key: const ValueKey('send-bar'),
            label: picked.isEmpty
                ? t('riders.send')
                : t('riders.send_bar')
                      .replaceAll('{orders}', _orders(bridge, picked.length))
                      .replaceAll('{name}', rider.name),
            glyph: MadarGlyph.bike,
            enabled: picked.isNotEmpty,
            loading: state.busy,
            onTap: () => unawaited(
              run(
                () => notifier.send(
                  rider,
                  picked,
                  showCode: _codeLater(context, rider),
                ),
              ),
            ),
          ),
        if (tapped != null && tapped.status != 'out_for_delivery')
          MadarButton(
            key: const ValueKey('send-without'),
            label: t('riders.send_without'),
            variant: MadarButtonVariant.ghost,
            enabled: !state.busy,
            onTap: () =>
                unawaited(run(() => notifier.sendWithoutRider(tapped))),
          ),
      ],
      children: [
        _RiderTiles(
          riders: riders,
          selectedId: rider?.id,
          onPick: notifier.pickRider,
          onAdded: notifier.pickAdded,
        ),
        if (rider != null && rider.id == state.addedId && rider.app == false)
          _ConnectButton(rider: rider),
        MadarCard.column(
          flush: true,
          children: [
            for (final (i, o) in offered.indexed) ...[
              if (i > 0) const MadarHairline(),
              MadarListRow.pick(
                key: ValueKey('send-order:${o.id}'),
                title: deliveryTitle(o),
                meta: _sendMeta(context, ref, o),
                selected: state.isPicked(o),
                onTap: () => notifier.toggle(o, offered),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// `Zone 2 · Cash EGP 250.00 · Ready by 07:25 PM`.
  String _sendMeta(BuildContext context, WidgetRef ref, DeliveryOrderView o) {
    final bridge = ref.bridge;
    final stamp = o.readyAt ?? o.promisedReadyAt;
    return [
      ?o.zoneName,
      if (o.prepaidMethod != null)
        bridge.tr(key: 'phone_order.already_paid')
      else
        [?o.paymentHint, _money(context, ref, o.totalMinor)].join(' '),
      if (o.status == 'confirmed' || o.status == 'preparing')
        bridge.tr(key: 'delivery.status.${o.status}'),
      if (stamp != null)
        [
          bridge.tr(
            key: o.readyAt == null ? 'queue.ready_by' : 'queue.ready_at',
          ),
          bridge.formatTime(rfc3339: stamp, style: TimeStyle.time),
        ].join(' '),
    ].where((s) => s.isNotEmpty).join(' · ');
  }
}

/// The least a rider's tile is wide: two to a row on a phone.
const double _tileMinWidth = 160;

/// The riders to pick from, and New rider as the last tile.
class _RiderTiles extends ConsumerWidget {
  const _RiderTiles({
    required this.riders,
    required this.selectedId,
    required this.onPick,
    required this.onAdded,
  });

  final List<RiderView> riders;
  final String? selectedId;
  final ValueChanged<String> onPick;
  final ValueChanged<String> onAdded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String standing(RiderView r) => r.ordersOut == 0
        ? bridge.tr(key: 'riders.no_orders')
        : _outFor(bridge, r);
    return LayoutBuilder(
      builder: (context, c) {
        final columns = ((c.maxWidth + Space.sm) / (_tileMinWidth + Space.sm))
            .floor()
            .clamp(1, 3);
        final width = (c.maxWidth - Space.sm * (columns - 1)) / columns;
        return Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final r in riders)
              SizedBox(
                width: width,
                child: _Tile(
                  key: ValueKey('rider-tile:${r.id}'),
                  title: _nameAndCount(r),
                  subtitle: standing(r),
                  selected: r.id == selectedId,
                  onTap: () => onPick(r.id),
                  onMore: () => unawaited(_showRiderForm(context, rider: r)),
                  moreLabel: bridge.tr(key: 'riders.edit'),
                ),
              ),
            SizedBox(
              width: width,
              child: _Tile(
                key: const ValueKey('rider-tile:new'),
                title: bridge.tr(key: 'riders.new'),
                glyph: MadarGlyph.plus,
                onTap: () async {
                  final added = await _showRiderForm(context);
                  if (added != null) onAdded(added.id);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.title,
    required this.onTap,
    this.subtitle,
    this.glyph,
    this.selected = false,
    this.onMore,
    this.moreLabel,
    super.key,
  });

  final String title;
  final String? subtitle;
  final MadarGlyph? glyph;
  final bool selected;
  final VoidCallback onTap;

  /// The small button at the tile's end, and its long press.
  final VoidCallback? onMore;
  final String? moreLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.accentBg : colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.control),
          side: BorderSide(
            color: selected ? colors.accent : colors.border,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        // The long press is the tile's own.
        child: MadarHoldHints.off(
          child: InkWell(
            onTap: onTap,
            onLongPress: onMore,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Metrics.rowHeight),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: Space.md,
                  end: Space.xs,
                ),
                child: Row(
                  spacing: Space.sm,
                  children: [
                    if (glyph case final g?)
                      MadarGlyphIcon(g, color: colors.textSecondary),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MadarClippedText(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MadarType.title.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                          if (subtitle case final s?)
                            MadarClippedText(
                              s,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MadarType.bodySm.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (onMore case final more?)
                      MadarGlyphTile(
                        glyph: MadarGlyph.more,
                        dense: true,
                        background: Colors.transparent,
                        tint: colors.textSecondary,
                        semanticLabel: moreLabel,
                        onTap: more,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── A rider's name and number ────────────────────────────────────────────

/// Add a rider, or edit [rider]. Answers the one added.
Future<RiderView?> _showRiderForm(BuildContext context, {RiderView? rider}) =>
    showMadarSheet<RiderView>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _RiderForm(rider: rider),
    );

/// The form's one call in flight, and why the last was refused.
class _RiderFormNotifier extends Notifier<({bool busy, UiText? error})> {
  @override
  ({bool busy, UiText? error}) build() => (busy: false, error: null);

  /// True when the server took it.
  Future<bool> run(Future<void> Function(MadarBridge bridge) act) async {
    if (state.busy) return false;
    state = (busy: true, error: null);
    try {
      await act(ref.read(bridgeProvider));
      // The core has changed its list; the branch settings tick follows.
      ref.invalidate(ridersProvider);
      if (ref.mounted) state = (busy: false, error: null);
      return true;
    } on MadarError catch (e) {
      if (ref.mounted) state = (busy: false, error: _failure(ref, e));
      return false;
    }
  }
}

final NotifierProvider<_RiderFormNotifier, ({bool busy, UiText? error})>
_riderFormProvider =
    NotifierProvider.autoDispose<
      _RiderFormNotifier,
      ({bool busy, UiText? error})
    >(_RiderFormNotifier.new);

class _RiderForm extends ConsumerStatefulWidget {
  const _RiderForm({this.rider});

  final RiderView? rider;

  @override
  ConsumerState<_RiderForm> createState() => _RiderFormState();
}

class _RiderFormState extends ConsumerState<_RiderForm> {
  late final _name = TextEditingController(text: widget.rider?.name);
  late final _phone = TextEditingController(text: widget.rider?.phone);
  final _phoneFocus = FocusNode();

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _phoneFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final typed = _phone.text.trim();
    final phone = typed.isEmpty ? null : typed;
    RiderView? added;
    final ok = await ref.read(_riderFormProvider.notifier).run((bridge) async {
      if (widget.rider case final r?) {
        await bridge.updateRider(riderId: r.id, name: name, phone: phone);
      } else {
        added = await bridge.addRider(name: name, phone: phone);
      }
    });
    if (ok && mounted) MadarSheet.close(context, added);
  }

  Future<void> _stop(RiderView rider) async {
    final bridge = ref.read(bridgeProvider);
    final stop = bridge.tr(key: 'riders.stop').replaceAll('{name}', rider.name);
    final sure = await showMadarConfirm(
      context,
      title: stop,
      body: bridge.tr(key: 'riders.stop_body'),
      confirmLabel: stop,
      cancelLabel: bridge.tr(key: 'common.cancel'),
    );
    if (!sure || !mounted) return;
    final ok = await ref
        .read(_riderFormProvider.notifier)
        .run((bridge) => bridge.stopRider(riderId: rider.id));
    if (ok && mounted) MadarSheet.close<RiderView>(context);
  }

  Future<void> _disconnect(RiderView rider) async {
    final bridge = ref.read(bridgeProvider);
    final sure = await showMadarConfirm(
      context,
      title: bridge
          .tr(key: 'riders.disconnect_title')
          .replaceAll('{name}', rider.name),
      body: bridge.tr(key: 'riders.disconnect_body'),
      confirmLabel: bridge.tr(key: 'riders.disconnect'),
      cancelLabel: bridge.tr(key: 'common.cancel'),
    );
    if (!sure || !mounted) return;
    await ref
        .read(_riderFormProvider.notifier)
        .run((bridge) => bridge.disconnectRiderPhone(riderId: rider.id));
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final (:busy, :error) = ref.watch(_riderFormProvider);
    // As they stand now: their phone may connect while this is open.
    final rider = widget.rider == null
        ? null
        : ref
                  .watch(ridersProvider)
                  .where((r) => r.id == widget.rider!.id)
                  .firstOrNull ??
              widget.rider;
    return SingleChildScrollView(
      key: const ValueKey('rider-form'),
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            bridge.tr(key: rider == null ? 'riders.new' : 'riders.edit'),
            style: MadarType.h2.copyWith(color: colors.textPrimary),
          ),
          if (rider != null && rider.todayOrders > 0)
            Text(
              _today(context, ref, rider),
              style: MadarType.body.copyWith(color: colors.textSecondary),
            ),
          if (error != null) _ErrorBanner(error.of(bridge)),
          MadarField(
            key: const ValueKey('rider-name'),
            controller: _name,
            placeholder: bridge.tr(key: 'riders.name'),
            kind: MadarFieldKind.name,
            glyph: MadarGlyph.user,
            autofocus: rider == null,
            nextFocus: _phoneFocus,
          ),
          MadarField(
            key: const ValueKey('rider-phone'),
            controller: _phone,
            placeholder: bridge.tr(key: 'riders.phone'),
            kind: MadarFieldKind.phone,
            glyph: MadarGlyph.phone,
            focusNode: _phoneFocus,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_save()),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _name,
            builder: (_, v, _) => MadarButton(
              label: bridge.tr(key: 'common.save'),
              enabled: v.text.trim().isNotEmpty,
              loading: busy,
              onTap: () => unawaited(_save()),
            ),
          ),
          if (rider != null && (rider.app ?? false))
            Row(
              spacing: Space.sm,
              children: [
                MadarGlyphIcon(MadarGlyph.checkCircle, color: colors.success),
                Expanded(
                  child: Text(
                    bridge
                        .tr(key: 'riders.phone_connected')
                        .replaceAll('{name}', rider.name),
                    style: MadarType.body.copyWith(color: colors.textPrimary),
                  ),
                ),
                MadarButton(
                  key: const ValueKey('rider-disconnect'),
                  label: bridge.tr(key: 'riders.disconnect'),
                  size: MadarButtonSize.compact,
                  variant: MadarButtonVariant.secondary,
                  enabled: !busy,
                  onTap: () => unawaited(_disconnect(rider)),
                ),
              ],
            )
          else if (rider != null)
            _ConnectButton(rider: rider),
          if (rider != null)
            MadarButton(
              label: bridge
                  .tr(key: 'riders.stop')
                  .replaceAll('{name}', rider.name),
              variant: MadarButtonVariant.ghost,
              enabled: !busy,
              onTap: () => unawaited(_stop(rider)),
            ),
        ],
      ),
    );
  }
}

// ── The count ────────────────────────────────────────────────────────────

const _delivered = 'delivered';
const _back = 'back';
const _stillOut = 'still_out';

@immutable
class _CountState {
  const _CountState({
    this.lines = const [],
    this.counted,
    this.typing = false,
    this.difference,
    this.busy = false,
    this.refused = false,
    this.error,
  });

  /// What the teller has said so far; empty: as the core fills it in.
  final List<CountLine> lines;

  /// The typed figure; null while it is exactly what is due.
  final int? counted;

  /// "Different amount" is open.
  final bool typing;

  /// Why the cash is short: `owes` | `pay`.
  final String? difference;
  final bool busy;

  /// The server answered, and [error] is why it said no.
  final bool refused;
  final UiText? error;
}

/// What the teller marked outlives the pane by this much: the phone rang, or
/// another rider came in. Later the core fills the count in afresh.
const _marksKept = Duration(minutes: 10);

typedef _Marks = ({DateTime at, List<CountLine> lines});

/// The marks of each rider's count that was not taken yet, by rider.
final _marksProvider = Provider<Map<String, _Marks>>((ref) => {});

/// One rider's count while their pane is open.
class _CountNotifier extends Notifier<_CountState> {
  _CountNotifier(this.riderId);

  final String riderId;

  Map<String, _Marks> get _marks => ref.read(_marksProvider);

  DateTime _now() => ref.read(connectionClockProvider)();

  @override
  _CountState build() {
    final marks = _marks[riderId];
    return marks == null || _now().difference(marks.at) > _marksKept
        ? const _CountState()
        : _CountState(lines: marks.lines);
  }

  /// The teller says what became of one order, and that stands. Every other
  /// row goes back as the core drew it, for the core to draw again.
  void say(
    RiderCountView view,
    String orderId,
    String outcome, {
    CountMethod? by,
    int? part,
  }) {
    if (state.busy) return;
    final lines = [
      for (final CountRow(:line) in view.rows)
        if (line.orderId == orderId)
          CountLine(
            orderId: orderId,
            outcome: outcome,
            method: by?.name,
            cashMinor: part,
            prepaid: line.prepaid,
            touched: true,
          )
        else
          line,
    ];
    _marks[riderId] = (at: _now(), lines: lines);
    state = _CountState(
      lines: lines,
      counted: state.counted,
      typing: state.typing,
    );
  }

  void openAmount() => _typed(null);

  void setCounted(int? minor) => _typed(minor);

  /// Why [view]'s cash is short. The figure may be the core's (a count kept
  /// since the last time), so it is named with its reason.
  void setDifference(RiderCountView view, String? why) =>
      _typed(view.countedMinor, difference: why);

  /// The count that waited for an answer is waiting no more. What was typed
  /// for it is not the next one's, and if it was booked the teller hears now
  /// what they were not told then. A refusal is not that, and keeps what it
  /// was about.
  void letGo() {
    if (state.busy || state.refused) return;
    state = const _CountState();
    final booked = ref.read(bridgeProvider).riderCountBooked(riderId: riderId);
    if (booked != null) {
      _say(booked, ref.read(appToastProvider.notifier), delivered: true);
    }
  }

  /// The money is in: the drawer opens, and the toast says whose it was.
  void _say(
    RiderTakenView taken,
    AppToastNotifier toast, {
    required bool delivered,
  }) {
    final bridge = ref.read(bridgeProvider);
    if (taken.takenMinor > 0) {
      unawaited(openCashDrawer(bridge, ref.read(printerServiceProvider)));
    }
    ref.read(drawerTickProvider.notifier).bump();
    ref.read(shellProvider.notifier).refresh();
    final said = taken.takenMinor > 0
        ? bridge
              .tr(key: 'riders.taken')
              .replaceAll(
                '{amount}',
                bridge.formatMoney(
                  minor: taken.takenMinor,
                  currency: ref.read(_currency),
                  signed: false,
                ),
              )
              .replaceAll('{name}', taken.riderName)
        : bridge.tr(
            key: delivered ? 'delivery.status.delivered' : 'riders.back',
          );
    final warned = taken.warnings.isNotEmpty;
    toast.show(
      [said, ...taken.warnings].join('\n'),
      tone: warned ? ChipTone.warning : ChipTone.success,
      icon: 'checkmark.circle',
      seconds: warned ? 6 : 2.6,
    );
  }

  void _typed(int? counted, {String? difference}) {
    if (state.busy) return;
    state = _CountState(
      lines: state.lines,
      counted: counted,
      typing: true,
      difference: difference,
    );
  }

  /// Book the count as [view] shows it. Too much is never taken: the bar
  /// stays at what is due. What was sent is what stays on screen, for the same
  /// tap after no answer, and to correct after a refusal.
  Future<RiderTakenView?> take(RiderCountView view) async {
    if (state.busy) return null;
    final short = view.shortMinor > 0;
    final sent = _CountState(
      lines: [for (final r in view.rows) r.line],
      counted: state.counted ?? (short ? view.countedMinor : null),
      typing: state.typing || short,
      difference: short ? state.difference : null,
      busy: true,
    );
    state = sent;
    // The core keeps what was sent until its answer comes.
    _marks.remove(riderId);
    // The pane may close before the answer: whatever it is, it is said.
    final open = ref.keepAlive();
    final bridge = ref.read(bridgeProvider);
    final toast = ref.read(appToastProvider.notifier);
    try {
      final taken = await bridge.riderTakeCash(
        riderId: riderId,
        lines: sent.lines,
        expectedMinor: view.expectedMinor,
        countedMinor: _takes(view),
        difference: sent.difference,
      );
      if (ref.mounted) {
        _say(taken, toast, delivered: view.delivered > 0);
        state = const _CountState();
      }
      return taken;
    } on MadarError catch (e) {
      if (!ref.mounted) return null;
      final refused = !isTransportError(e);
      // It was booked and only the answer was lost: the rows came while the
      // call was still out, when [letGo] could not say it.
      final booked = refused ? null : bridge.riderCountBooked(riderId: riderId);
      if (booked != null) {
        state = const _CountState();
        _say(booked, toast, delivered: true);
        return booked;
      }
      final error = _failure(ref, e, money: true);
      if (refused) _marks[riderId] = (at: _now(), lines: sent.lines);
      state = _CountState(
        lines: sent.lines,
        counted: sent.counted,
        typing: sent.typing,
        difference: sent.difference,
        refused: refused,
        error: error,
      );
      // Another till counted this rider, or their orders were cancelled: there
      // is no pane left to say it on, and the cash is still in the hand.
      final left = bridge.riderCount(riderId: riderId, lines: const []);
      if (left == null) {
        toast.show(
          error.of(bridge),
          tone: ChipTone.danger,
          icon: 'exclamationmark.circle',
          seconds: 6,
        );
      }
      return null;
    } finally {
      open.close();
    }
  }
}

final NotifierProviderFamily<_CountNotifier, _CountState, String>
_countProvider = NotifierProvider.autoDispose
    .family<_CountNotifier, _CountState, String>(_CountNotifier.new);

/// The count as the core draws it now; null when the rider has nothing.
final ProviderFamily<RiderCountView?, String> _countViewProvider = Provider
    .autoDispose
    .family<RiderCountView?, String>((ref, riderId) {
      ref
        ..watch(catalogTickProvider)
        ..watch(deliveryTickProvider)
        ..watch(drawerTickProvider)
        ..watch(syncTickProvider)
        ..watch(shellProvider.select((s) => s.tillOpen))
        ..watch(tillConnectionProvider.select((c) => c.isOnline))
        // An order that just left is a delivered one ten minutes later.
        ..watch(_beatProvider);
      final bridge = ref.localizedBridge;
      final (lines, counted) = ref.watch(
        _countProvider(riderId).select((s) => (s.lines, s.counted)),
      );
      return bridge.riderCount(
        riderId: riderId,
        lines: lines,
        countedMinor: counted,
      );
    });

/// "Short by EGP 20.00".
String _shortBy(
  BuildContext context,
  MadarBridge bridge,
  String currency,
  RiderCountView view,
) {
  final short = MadarFormat.money(
    view.shortMinor,
    currency: currency,
    locale: MadarFormat.localeOf(context),
  );
  return '${bridge.tr(key: 'order.short_by')} $short';
}

/// The cash the bar takes: the counted figure, never more than is due.
int _takes(RiderCountView view) =>
    view.overMinor > 0 ? view.expectedMinor : view.countedMinor;

/// Open a rider's count over whatever is on screen.
Future<void> showRiderPane(BuildContext context, String riderId) =>
    showMadarSheet<void>(
      context,
      size: SheetSize.large,
      builder: (_) => RiderPane(riderId: riderId),
    );

/// A rider is back: their orders, filled in as they said at the doors or else
/// as the customers said, and one bar that takes the cash.
class RiderPane extends ConsumerStatefulWidget {
  const RiderPane({required this.riderId, this.onClose, super.key});

  final String riderId;

  /// Leaves the pane's place beside the list; null closes the sheet it is in.
  final VoidCallback? onClose;

  @override
  ConsumerState<RiderPane> createState() => _RiderPaneState();
}

/// Under this height (a tablet with its keyboard up) the header and the bar
/// leave no room for the orders: everything scrolls together.
const double _shortPane = 400;

class _RiderPaneState extends ConsumerState<RiderPane> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _close() => widget.onClose == null
      ? MadarSheet.close<void>(context)
      : widget.onClose!();

  @override
  Widget build(BuildContext context) {
    final riderId = widget.riderId;
    ref.listen(_countViewProvider(riderId), (before, now) {
      if (before == null) return;
      if (before.rider.unsaved && !(now?.rider.unsaved ?? false)) {
        ref.read(_countProvider(riderId).notifier).letGo();
      }
      // Nothing left with them (taken here or on another till, or handed to
      // another rider): there is nothing to count.
      if (now == null) _close();
    });
    final view = ref.watch(_countViewProvider(riderId));
    if (view == null) return const SizedBox.shrink();
    // A count kept since the last time may be short: its figure and the two
    // reasons show with no tap.
    final typing =
        ref.watch(_countProvider(riderId).select((s) => s.typing)) ||
        view.shortMinor > 0;
    final header = _PaneHeader(rider: view.rider);
    final bar = Padding(
      padding: const EdgeInsetsDirectional.all(Space.lg),
      child: _Bar(
        riderId: riderId,
        view: view,
        typing: typing,
        onTaken: _close,
        // The figure is typed over the orders, where a keyboard leaves room.
        onOtherAmount: () {
          ref.read(_countProvider(riderId).notifier).openAmount();
          if (_scroll.hasClients) _scroll.jumpTo(0);
        },
      ),
    );
    return LayoutBuilder(
      key: ValueKey('rider-pane:$riderId'),
      builder: (context, c) {
        final short = c.maxHeight < _shortPane;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!short) ...[header, const MadarHairline()],
            Expanded(
              // Keyed: the field keeps its focus as the keyboard comes up.
              key: const ValueKey('orders'),
              child: SingleChildScrollView(
                controller: _scroll,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (short) header,
                    if (typing)
                      _Amount(
                        key: const ValueKey('amount'),
                        riderId: riderId,
                        view: view,
                      ),
                    for (final row in view.rows) ...[
                      _CountTile(riderId: riderId, row: row),
                      const MadarHairline(),
                    ],
                    for (final o in view.other)
                      Padding(
                        padding: const EdgeInsetsDirectional.symmetric(
                          horizontal: Space.lg,
                        ),
                        child: MadarSummaryLine(
                          label: [
                            o.label,
                            ref.bridge.tr(key: 'riders.check_arrived'),
                          ].join(' · '),
                          minor: o.amountMinor,
                          currency: ref.watch(_currency),
                        ),
                      ),
                    if (short) bar,
                  ],
                ),
              ),
            ),
            if (!short) ...[const MadarHairline(), bar],
          ],
        );
      },
    );
  }
}

class _PaneHeader extends ConsumerWidget {
  const _PaneHeader({required this.rider});

  final RiderView rider;

  Future<void> _more(BuildContext context) async {
    final handedOver = (rider.done ?? 0) - (rider.comingBack ?? 0);
    final act = await showMadarSheet<_More>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _MoreSheet(hasBag: handedOver < rider.ordersOut),
    );
    if (act == null || !context.mounted) return;
    await switch (act) {
      _More.change => _showSend(context, (orderId: null, fromRider: rider.id)),
      _More.code => _showCode(context, rider),
      _More.edit => _showRiderForm(context, rider: rider),
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final quiet = MadarType.bodySm.copyWith(color: colors.textSecondary);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        Space.lg,
        Space.md,
        Space.sm,
        Space.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.xs,
        children: [
          Row(
            spacing: Space.xs,
            children: [
              Expanded(
                child: MadarClippedText(
                  rider.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.h2.copyWith(color: colors.textPrimary),
                ),
              ),
              if (rider.phone case final phone?)
                MadarGlyphTile(
                  key: const ValueKey('rider-call'),
                  glyph: MadarGlyph.phone,
                  semanticLabel: MadarFormat.ltr(phone),
                  onTap: () => _call(ref, phone),
                ),
              MadarGlyphTile(
                key: const ValueKey('rider-more'),
                glyph: MadarGlyph.more,
                semanticLabel: bridge.tr(key: 'history.more'),
                onTap: () => unawaited(_more(context)),
              ),
            ],
          ),
          Text(
            [
              _doneOf(bridge, rider) ?? _orders(bridge, rider.ordersOut),
              _outFor(bridge, rider),
              if (rider.phone case final phone?) MadarFormat.ltr(phone),
            ].where((s) => s.isNotEmpty).join(' · '),
            style: quiet,
          ),
          Text(_today(context, ref, rider), style: quiet),
        ],
      ),
    );
  }
}

enum _More { change, code, edit }

class _MoreSheet extends ConsumerWidget {
  const _MoreSheet({required this.hasBag});

  /// Something is still in their bag, for another rider to take.
  final bool hasBag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(vertical: Space.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (act, key, glyph) in [
            if (hasBag) (_More.change, 'riders.change', MadarGlyph.move),
            (_More.code, 'riders.show_code', MadarGlyph.scan),
            (_More.edit, 'riders.edit', MadarGlyph.edit),
          ])
            MadarListRow.nav(
              key: ValueKey('rider-act:${act.name}'),
              title: bridge.tr(key: key),
              glyph: glyph,
              onTap: () => MadarSheet.close(context, act),
            ),
        ],
      ),
    );
  }
}

/// "Customer said Cash".
String? _customerSaid(MadarBridge bridge, CountRow row) => switch (row.said) {
  final said? => bridge.tr(key: 'riders.said').replaceAll('{method}', said),
  null => null,
};

/// One order of the count: what became of it, how it was paid, and what was
/// said at the door.
class _CountTile extends ConsumerWidget {
  const _CountTile({required this.riderId, required this.row});

  final String riderId;
  final CountRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final o = row.order;
    final part = row.line.cashMinor;
    final said = row.riderSaid;
    final at = switch (row.doorAt) {
      // Unbreakable: a narrow row must not leave its AM on the next line.
      final at? =>
        bridge
            .formatTime(rfc3339: at, style: TimeStyle.time)
            .replaceAll(' ', '\u00A0'),
      null => null,
    };
    // Two words that differ stand side by side; where they agree the time is
    // all there is to add. Each part keeps its own direction: a method's Latin
    // name would pull the time after it to the wrong side of an Arabic row.
    final detail = [
      if (part != null)
        '${bridge.tr(key: 'riders.part_cash')} ${_money(context, ref, part)}',
      if (said != null) ...[
        if (row.line.outcome == _delivered) ?_customerSaid(bridge, row),
        said,
        ?at,
      ] else if (at != null)
        '${bridge.tr(key: 'delivery.status.delivered')} $at',
    ].map(MadarFormat.isolate).join(' · ');
    final status = switch (row.line.outcome) {
      // Only the teller knows that the bag is here.
      _back => MadarStatus(
        bridge.tr(
          key: row.line.touched == false
              ? 'riders.not_delivered'
              : 'riders.back',
        ),
        tone: MadarTone.warning,
        glyph: MadarGlyph.undo,
      ),
      _stillOut => MadarStatus(
        bridge.tr(key: 'riders.still_out'),
        glyph: MadarGlyph.bike,
      ),
      // Marked paid, and nobody has said since that it was collected after all.
      _
          when row.line.prepaid != null &&
              row.line.prepaid == row.line.method &&
              part == null =>
        MadarStatus(
          bridge.tr(key: 'phone_order.already_paid'),
          tone: MadarTone.success,
        ),
      _ => MadarStatus(
        row.methodLabel ?? row.line.method ?? '',
        glyph: MadarGlyph.wallet,
      ),
    };
    final tile = MadarListRow.bill(
      key: ValueKey('count-row:${o.id}'),
      title: deliveryTitle(o),
      meta: [
        ?o.zoneName,
        if (o.address case final a?) MadarFormat.isolate(a),
      ].join(' · '),
      minor: o.totalMinor,
      currency: ref.watch(_currency),
      status: status,
      detail: detail.isEmpty ? null : detail,
      detailLines: 3,
      onTap: () => unawaited(
        showMadarSheet<void>(
          context,
          size: SheetSize.hug,
          maxWidth: Responsive.sheetCompactMaxWidth,
          builder: (_) => _LineSheet(riderId: riderId, orderId: o.id),
        ),
      ),
    );
    // Not in the money below.
    return row.line.outcome == _stillOut
        ? Opacity(opacity: 0.55, child: tile)
        : tile;
  }
}

/// "Different amount": the one figure that is typed, and what a figure that
/// is not what is due asks.
class _Amount extends ConsumerWidget {
  const _Amount({required this.riderId, required this.view, super.key});

  final String riderId;
  final RiderCountView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final currency = ref.watch(_currency);
    String money(int minor) => _money(context, ref, minor);
    final state = ref.watch(_countProvider(riderId));
    final notifier = ref.read(_countProvider(riderId).notifier);
    final notCash = {
      for (final m in view.methods)
        if (!m.isCash) m.name,
    };
    final cash = view.methods.where((m) => m.isCash).firstOrNull;
    // Whose money may have come in cash after all, an order taken to be on
    // the road included. Not what was paid before the order left.
    final perhapsCash = view.overMinor > 0 && cash != null
        ? [
            for (final r in view.rows)
              if (r.line.prepaid == null &&
                  (r.line.outcome == _stillOut ||
                      r.line.outcome == _delivered &&
                          notCash.contains(r.line.method)))
                r,
          ]
        : const <CountRow>[];
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          MadarAmountField(
            key: const ValueKey('count-amount'),
            amountMinor: state.typing ? state.counted : view.countedMinor,
            currencyCode: currency,
            autofocus: state.typing,
            onAmount: notifier.setCounted,
          ),
          if (view.shortMinor > 0) ...[
            Text(
              _shortBy(context, bridge, currency, view),
              style: MadarType.title.copyWith(color: colors.danger),
            ),
            MadarSegmented<String?>(
              items: [
                MadarSegmentItem('owes', bridge.tr(key: 'riders.owes')),
                MadarSegmentItem('pay', bridge.tr(key: 'riders.pay')),
              ],
              value: state.difference,
              onChanged: (why) => notifier.setDifference(view, why),
            ),
          ] else if (perhapsCash.isNotEmpty) ...[
            Text(
              bridge
                  .tr(key: 'riders.more')
                  .replaceAll('{amount}', money(view.overMinor)),
              style: MadarType.title.copyWith(color: colors.textPrimary),
            ),
            for (final r in perhapsCash)
              MadarButton(
                key: ValueKey('paid-cash:${r.order.id}'),
                label:
                    '${deliveryTitle(r.order)} · ${money(r.order.totalMinor)}',
                glyph: MadarGlyph.banknote,
                variant: MadarButtonVariant.secondary,
                size: MadarButtonSize.compact,
                onTap: () =>
                    notifier.say(view, r.order.id, _delivered, by: cash),
              ),
          ] else if (view.overMinor > 0)
            Text(
              bridge
                  .tr(key: 'riders.give_back')
                  .replaceAll('{amount}', money(view.overMinor)),
              style: MadarType.title.copyWith(color: colors.textPrimary),
            ),
        ],
      ),
    );
  }
}

/// The pane's one act, and why it is off when it is.
class _Bar extends ConsumerWidget {
  const _Bar({
    required this.riderId,
    required this.view,
    required this.typing,
    required this.onTaken,
    required this.onOtherAmount,
  });

  final String riderId;
  final RiderCountView view;

  /// The amount is open for typing already.
  final bool typing;
  final VoidCallback onTaken;
  final VoidCallback onOtherAmount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final state = ref.watch(_countProvider(riderId));
    final notifier = ref.read(_countProvider(riderId).notifier);
    final currency = ref.watch(_currency);
    final short = view.shortMinor > 0 && state.difference == null;

    Future<void> take() async {
      final taken = await notifier.take(view);
      if (taken != null && context.mounted) onTaken();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        if (state.error case final error?)
          _ErrorBanner(error.of(bridge))
        else if (view.rider.unsaved)
          NoticeBanner(
            text: bridge.tr(key: 'riders.not_saved'),
            icon: 'exclamationmark.triangle',
          ),
        if (view.expectedMinor > 0)
          MadarMoneyBar(
            key: const ValueKey('take-cash'),
            label: bridge.tr(key: 'riders.take'),
            amountMinor: _takes(view),
            currency: currency,
            enabled: view.block == null && !short,
            loading: state.busy,
            reason: view.block ?? _shortBy(context, bridge, currency, view),
            onTap: () => unawaited(take()),
          )
        else ...[
          if (view.block case final why?)
            Text(
              why,
              textAlign: TextAlign.center,
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
          MadarButton(
            key: const ValueKey('close-orders'),
            label: view.delivered == 0 && view.back > 0
                ? bridge
                      .tr(key: 'riders.put_back')
                      .replaceAll('{orders}', _orders(bridge, view.back))
                : bridge.tr(key: 'riders.close_orders'),
            enabled: view.block == null,
            loading: state.busy,
            onTap: () => unawaited(take()),
          ),
        ],
        // Where none was due too: a customer who said InstaPay may have paid
        // in cash.
        if (view.delivered > 0 && !typing)
          MadarButton(
            key: const ValueKey('different-amount'),
            label: bridge.tr(key: 'riders.other_amount'),
            variant: MadarButtonVariant.ghost,
            enabled: !state.busy,
            onTap: onOtherAmount,
          ),
      ],
    );
  }
}

/// What became of one order: delivered and how it was paid, back at the shop,
/// or still out. A choice that needs nothing more closes the sheet.
class _LineSheet extends ConsumerWidget {
  const _LineSheet({required this.riderId, required this.orderId});

  final String riderId;
  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final currency = ref.watch(_currency);
    final view = ref.watch(_countViewProvider(riderId));
    final row = view?.rows.where((r) => r.order.id == orderId).firstOrNull;
    if (view == null || row == null) return const SizedBox.shrink();
    final line = row.line;
    final delivered = line.outcome == _delivered;
    final method = delivered
        ? view.methods.where((m) => m.name == line.method).firstOrNull
        : null;
    void say(String outcome, {CountMethod? by, int? part}) => ref
        .read(_countProvider(riderId).notifier)
        .say(view, orderId, outcome, by: by, part: part);
    final customer = _customerSaid(bridge, row);
    final phone = row.order.customerPhone;
    return SingleChildScrollView(
      key: ValueKey('count-line:$orderId'),
      padding: const EdgeInsetsDirectional.symmetric(vertical: Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          _Inset(
            child: Row(
              spacing: Space.md,
              children: [
                Expanded(
                  child: MadarClippedText(
                    deliveryTitle(row.order),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MadarType.h2.copyWith(color: colors.textPrimary),
                  ),
                ),
                MoneyText(
                  row.order.totalMinor,
                  currency: currency,
                  style: MadarType.moneyMd,
                ),
              ],
            ),
          ),
          _Inset(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                if (customer != null || row.riderSaid != null)
                  Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.sm,
                    children: [
                      if (customer != null)
                        MadarTag(label: customer, tone: MadarTone.accent),
                      if (row.riderSaid case final said?)
                        MadarTag(
                          key: const ValueKey('rider-said'),
                          label: said,
                          tone: MadarTone.warning,
                        ),
                    ],
                  ),
                MadarSectionHeader(
                  text: bridge.tr(key: 'delivery.status.delivered'),
                ),
                Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.sm,
                  children: [
                    for (final m in [
                      ...view.methods.where((m) => m.isCash),
                      ...view.methods.where((m) => !m.isCash),
                    ])
                      MadarChip(
                        key: ValueKey('count-method:${m.name}'),
                        label: m.label,
                        glyph: paymentGlyph(m.icon),
                        selected: m.name == method?.name,
                        onTap: () {
                          say(_delivered, by: m);
                          if (m.isCash) MadarSheet.close<void>(context);
                        },
                      ),
                  ],
                ),
                if (method != null && !method.isCash) ...[
                  Text(
                    bridge.tr(key: 'riders.part_cash'),
                    style: MadarType.label.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  MadarAmountField(
                    key: const ValueKey('part-cash'),
                    amountMinor: line.cashMinor,
                    currencyCode: currency,
                    onAmount: (v) =>
                        say(_delivered, by: method, part: v == 0 ? null : v),
                  ),
                  MadarButton(
                    label: bridge.tr(key: 'common.done'),
                    onTap: () => MadarSheet.close<void>(context),
                  ),
                ],
              ],
            ),
          ),
          Column(
            children: [
              for (final (outcome, key) in const [
                (_back, 'riders.back'),
                (_stillOut, 'riders.still_out'),
              ]) ...[
                const MadarHairline(),
                MadarListRow.pick(
                  key: ValueKey('count-outcome:$outcome'),
                  title: bridge.tr(key: key),
                  glyph: outcome == _back ? MadarGlyph.undo : MadarGlyph.bike,
                  selected: line.outcome == outcome,
                  onTap: () {
                    say(outcome);
                    MadarSheet.close<void>(context);
                  },
                ),
              ],
              const MadarHairline(),
            ],
          ),
          _Inset(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (phone.isNotEmpty)
                  MadarButton(
                    key: const ValueKey('customer-call'),
                    label: MadarFormat.ltr(phone),
                    glyph: MadarGlyph.phone,
                    variant: MadarButtonVariant.ghost,
                    onTap: () => _call(ref, phone),
                  ),
                MadarButton(
                  label: bridge.tr(key: 'slip.print'),
                  glyph: MadarGlyph.printer,
                  variant: MadarButtonVariant.ghost,
                  onTap: () => printBagSlip(ref, orderId),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Inset extends StatelessWidget {
  const _Inset({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.xl),
    child: child,
  );
}

// ── The code for their phone ─────────────────────────────────────────────

final FutureProviderFamily<RiderLinkView, String> _linkProvider = FutureProvider
    .autoDispose
    .family<RiderLinkView, String>(
      (ref, riderId) => ref.watch(bridgeProvider).riderLink(riderId: riderId),
      // A person is looking at it: say why, do not keep asking.
      retry: (_, _) => null,
    );

/// The widest the code is drawn: a phone's camera at arm's length.
const double _codeMax = 300;

Future<void> _showCode(BuildContext context, RiderView rider) =>
    showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _CodeSheet(rider: rider),
    );

/// [rider]'s code, for a toast to open: the sheet it was raised from is gone by
/// then, the app's own navigator is not.
VoidCallback _codeLater(BuildContext context, RiderView rider) {
  final app = Navigator.of(context, rootNavigator: true).context;
  return () => unawaited(_showCode(app, rider));
}

class _ConnectButton extends ConsumerWidget {
  const _ConnectButton({required this.rider});

  final RiderView rider;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MadarButton(
    key: const ValueKey('rider-connect'),
    label: ref.bridge.tr(key: 'riders.show_code'),
    glyph: MadarGlyph.scan,
    variant: MadarButtonVariant.secondary,
    onTap: () => unawaited(_showCode(context, rider)),
  );
}

/// The code that connects Tayar, the riders' app, on the rider's phone; that
/// phone's own camera opens their page instead. It goes by itself once the
/// phone is connected.
class _CodeSheet extends ConsumerWidget {
  const _CodeSheet({required this.rider});

  final RiderView rider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final link = ref.watch(_linkProvider(rider.id));
    ref.listen(ridersProvider, (before, now) {
      bool connected(List<RiderView>? all) =>
          all?.any((r) => r.id == rider.id && (r.app ?? false)) ?? false;
      if (connected(before) || !connected(now)) return;
      ref
          .read(appToastProvider.notifier)
          .show(
            bridge
                .tr(key: 'riders.phone_connected')
                .replaceAll('{name}', rider.name),
            tone: ChipTone.success,
            icon: 'checkmark.circle',
          );
      MadarSheet.close<void>(context);
    });
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Text(
            rider.name,
            textAlign: TextAlign.center,
            style: MadarType.h2.copyWith(color: colors.textPrimary),
          ),
          switch (link) {
            AsyncData(:final value) => Column(
              spacing: Space.lg,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _codeMax),
                  child: AspectRatio(
                    aspectRatio: 1,
                    // Ink on white in both themes: a camera needs it.
                    child: Semantics(
                      image: true,
                      label: bridge.tr(key: 'riders.show_code'),
                      child: CustomPaint(
                        key: const ValueKey('rider-code'),
                        painter: _CodePainter(value.rows),
                      ),
                    ),
                  ),
                ),
                Text(
                  bridge
                      .tr(key: 'riders.code_hint')
                      .replaceAll(
                        '{time}',
                        MadarFormat.isolate(
                          bridge.formatTime(
                            rfc3339: value.endsAt,
                            style: TimeStyle.dateTime,
                          ),
                        ),
                      ),
                  textAlign: TextAlign.center,
                  style: MadarType.body.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
            AsyncError(:final error) => _ErrorBanner(
              error is! MadarError
                  ? bridge.tr(key: 'err.generic')
                  : isTransportError(error)
                  ? bridge.tr(key: 'err.network')
                  : bridge.humanMessage(error),
            ),
            _ => const Padding(
              padding: EdgeInsets.all(Space.xxl),
              child: Center(child: MadarSpinner()),
            ),
          },
          MadarButton(
            label: bridge.tr(key: 'common.close'),
            variant: MadarButtonVariant.secondary,
            onTap: () => MadarSheet.close<void>(context),
          ),
        ],
      ),
    );
  }
}

/// The code's rows (`#` is ink) with the four clear modules it needs around.
class _CodePainter extends CustomPainter {
  const _CodePainter(this.rows);

  final List<String> rows;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final module = size.width / (rows.length + 8);
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (final (y, row) in rows.indexed) {
      for (var x = 0; x < row.length; x++) {
        if (row[x] != '#') continue;
        canvas.drawRect(
          Rect.fromLTWH((x + 4) * module, (y + 4) * module, module, module),
          ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CodePainter old) => !identical(old.rows, rows);
}

// ── Shared pieces ────────────────────────────────────────────────────────

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => NoticeBanner(
    text: text,
    tone: ChipTone.danger,
    icon: 'exclamationmark.circle',
  );
}

/// A sheet whose content scrolls under a title, its acts pinned at the foot.
class _PinnedSheet extends StatelessWidget {
  const _PinnedSheet({
    required this.title,
    required this.children,
    required this.pinned,
    super.key,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> pinned;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsetsDirectional.all(Space.xl),
            children: [
              Text(
                title,
                style: MadarType.h2.copyWith(color: colors.textPrimary),
              ),
              for (final child in children) ...[
                const SizedBox(height: Space.lg),
                child,
              ],
            ],
          ),
        ),
        const MadarHairline(),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.xl,
            vertical: Space.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs,
            children: pinned,
          ),
        ),
      ],
    );
  }
}
