/// Tap to identify at the till: the question a waiting tap raises.
///
/// A member taps the stand on the counter; the core keeps the tap and
/// refuses every add and ring-up until the teller answers it (owner,
/// 2026-12-01). This is the answer's surface: ONE question over the whole
/// till, the oldest tap first, with two answers, Accept and Ignore. It
/// cannot be put away any other way; it goes by itself when the tap is
/// answered on another till or runs out.
///
/// Nothing here decides anything. The core holds the waiting list
/// (`pendingTaps`, local) and says when it changed (the `loyalty_taps` table
/// tick); the server is asked only when a person presses a button. A tap that
/// lands while a payment is being taken waits for that sale to finish
/// (`chargeOpenProvider`): a payment is never interrupted.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show
        CustomerTierTag,
        chargeOpenProvider,
        customerProfileProvider,
        lastSaleProvider,
        loyaltyTrackProgress,
        loyaltyUnit,
        showCustomerProfile,
        tapMemberId,
        tapQueueProvider;
import 'package:feature_order/src/customer_picks.dart' show addProfileLines;
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/sale_on_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The taps waiting for this till's answer, and whether one is being
/// answered right now.
@immutable
class TapQuestionState {
  const TapQuestionState({this.taps = const [], this.busy = false});

  /// Oldest first, as the core lists them.
  final List<TapView> taps;

  /// An Accept or an Ignore is on its way; a second press does nothing.
  final bool busy;

  @override
  bool operator ==(Object other) =>
      other is TapQuestionState &&
      other.busy == busy &&
      listEquals(other.taps, taps);

  @override
  int get hashCode => Object.hash(busy, Object.hashAll(taps));
}

/// Reads the core's waiting list and performs the teller's answer.
class TapQuestionNotifier extends Notifier<TapQuestionState> {
  /// Runs ONLY while a tap waits: a tap's time runs out by itself, and the
  /// seconds on the question must move. Each beat is a local read.
  Timer? _clock;

  MadarBridge get _bridge => ref.read(bridgeProvider);

  @override
  TapQuestionState build() {
    if (kEdition) return const TapQuestionState();
    ref
      ..listen(tapTickProvider, (_, _) => _reread())
      ..onDispose(() => _clock?.cancel());
    final taps = _read();
    _keepTime(taps);
    return TapQuestionState(taps: taps);
  }

  List<TapView> _read() {
    // A list that cannot be read is an empty one: the question must never
    // be what breaks the till.
    try {
      return _bridge.pendingTaps();
    } on Object {
      return const [];
    }
  }

  void _keepTime(List<TapView> taps) {
    if (taps.isEmpty) {
      _clock?.cancel();
      _clock = null;
    } else {
      _clock ??= Timer.periodic(const Duration(seconds: 1), (_) => _reread());
    }
  }

  void _reread() {
    if (!ref.mounted) return;
    final taps = _read();
    _keepTime(taps);
    state = TapQuestionState(taps: taps, busy: state.busy);
  }

  void _say(String text, {required bool ok}) => ref
      .read(appToastProvider.notifier)
      .show(
        text,
        tone: ok ? ChipTone.success : ChipTone.danger,
        icon: ok ? 'checkmark.circle' : 'xmark.circle',
      );

  /// Accept the tap being asked about: the core asks the server, and the
  /// customer it answers with goes on the sale on screen. Never adds points.
  Future<void> accept() async {
    if (kEdition) return;
    final tap = state.taps.firstOrNull;
    if (tap == null || state.busy) return;
    final bridge = _bridge;
    state = TapQuestionState(taps: state.taps, busy: true);
    try {
      final answer = await bridge.acceptTap(tapId: tap.tapId);
      if (!ref.mounted) return;
      // The core always answers with someone to attach: the till's own row,
      // or one made from the tap for a member its list has not heard of yet.
      // None at all is an older core: nothing is attached, and nothing is
      // said to have been.
      final customer = answer.customer;
      if (customer == null) return;
      final name = customer.name.trim();
      final member = tapMemberId(customer);
      // Tapped while paying: the question waited for the payment, and the
      // sale it belongs to is the one just paid, not the next customer's.
      // Its points are added now, which also puts the customer on it.
      final paid = ref.read(lastSaleProvider);
      final now = DateTime.now();
      final madeAt = now.subtract(Duration(milliseconds: tap.waitedMs));
      if (paid != null &&
          paid.takesTapMadeAt(madeAt, now) &&
          _nothingOnScreen) {
        ref.read(lastSaleProvider.notifier).set(null);
        final outcome = await bridge.loyaltyAward(
          orderId: paid.orderId,
          orderKey: paid.orderId == null ? paid.orderKey : null,
          orderCreatedAt: paid.createdAt,
          customerId: member,
        );
        if (!ref.mounted) return;
        _say(
          name.isEmpty ? outcome.headline : '$name · ${outcome.headline}',
          ok: true,
        );
        return;
      }
      // They join the queue at the counter (tap_queue.dart): the points of
      // a sale that names them are added when it is paid, with no second
      // press (tap_award.dart).
      ref.read(tapQueueProvider.notifier).add(customer);
      // The order on screen is already someone's: this customer waits their
      // turn, and the teller switches when they get to them. Nobody is
      // replaced by a tap.
      if (_someoneOnTheCart) {
        final waits = bridge.tr(key: 'tap.queue_joined');
        _say(name.isEmpty ? waits : '$name $waits', ok: true);
        return;
      }
      await _attach(customer);
      if (!ref.mounted) return;
      final done = bridge.tr(key: 'tap.attached');
      _say(name.isEmpty ? done : '$name · $done', ok: true);
      // Their profile opens over the sale they are now on: their usual and
      // their favourites, one tap from the cart (owner, 2026-12-12).
      final onScreen = ref.read(saleOnScreenProvider);
      ref
          .read(tapProfileProvider.notifier)
          .ask(
            TapProfileRequest(
              customer.id,
              tableId: onScreen is CartOnScreen ? onScreen.tableId : null,
              addsToCart: onScreen is CartOnScreen,
            ),
          );
    } on MadarError catch (e) {
      // Expired, or answered on another till: the core cleared the tap and
      // the question moves on. No connection: the tap is still there, and
      // Ignore is the way out.
      if (ref.mounted) _say(UiText.error(e).of(bridge), ok: false);
    } finally {
      _done();
    }
  }

  /// Ignore the tap being asked about. It leaves this till at once.
  Future<void> ignore() async {
    final tap = state.taps.firstOrNull;
    if (tap == null || state.busy) return;
    final bridge = _bridge;
    state = TapQuestionState(taps: state.taps, busy: true);
    try {
      await bridge.ignoreTap(tapId: tap.tapId);
    } on MadarError catch (e) {
      if (ref.mounted) _say(UiText.error(e).of(bridge), ok: false);
    } finally {
      _done();
    }
  }

  void _done() {
    if (!ref.mounted) return;
    state = TapQuestionState(taps: state.taps);
    _reread();
  }

  /// The cart on screen already names a customer (a bill is always attached
  /// to: it is one table's, and the tap was made at it).
  bool get _someoneOnTheCart => switch (ref.read(saleOnScreenProvider)) {
    BillOnScreen() => false,
    CartOnScreen(:final tableId) =>
      cartTicket(ref.read(orderProvider), ref.read(cartProvider(tableId))) ==
              null &&
          ref.read(cartProvider(tableId)).meta.customerId != null,
  };

  /// No sale is in front of the teller: no open bill, and an empty cart.
  bool get _nothingOnScreen => switch (ref.read(saleOnScreenProvider)) {
    BillOnScreen() => false,
    CartOnScreen(:final tableId) =>
      cartTicket(ref.read(orderProvider), ref.read(cartProvider(tableId))) ==
              null &&
          ref.read(cartProvider(tableId)).lines.isEmpty,
  };

  /// Put [customer] on the sale on screen: the open bill in front (or the
  /// one this cart's round goes on), else the cart, which may be empty (the
  /// next sale then starts with them).
  Future<void> _attach(CustomerView customer) {
    final order = ref.read(orderProvider.notifier);
    switch (ref.read(saleOnScreenProvider)) {
      case BillOnScreen(:final ticketId):
        return order.setBillCustomer(ticketId, customer.id);
      case CartOnScreen(:final tableId):
        final cart = cartProvider(tableId);
        final ticket = cartTicket(ref.read(orderProvider), ref.read(cart));
        return ticket != null
            ? order.setBillCustomer(ticket.id, customer.id)
            : ref.read(cart.notifier).setCustomer(customer);
    }
  }
}

/// A profile to open after a tap was accepted onto the sale on screen.
@immutable
class TapProfileRequest {
  const TapProfileRequest(
    this.customerId, {
    this.tableId,
    this.addsToCart = false,
  });

  final String customerId;

  /// The cart a line from the profile goes on (its table; null: the
  /// counter's).
  final String? tableId;

  /// A line can be added: the sale on screen is a cart. A bill on screen
  /// only shows the profile.
  final bool addsToCart;
}

class TapProfileNotifier extends Notifier<TapProfileRequest?> {
  @override
  TapProfileRequest? build() => null;

  // A request, not a property: the host opens the profile and calls done.
  // ignore: use_setters_to_change_properties
  void ask(TapProfileRequest request) => state = request;

  void done() => state = null;
}

/// The profile [TapQuestionHost] opens once the question has gone.
final tapProfileProvider =
    NotifierProvider<TapProfileNotifier, TapProfileRequest?>(
      TapProfileNotifier.new,
    );

/// The taps waiting for an answer. See [TapQuestionNotifier].
final tapQuestionProvider =
    NotifierProvider<TapQuestionNotifier, TapQuestionState>(
      TapQuestionNotifier.new,
    );

/// Whether the question should be up: a tap waits and no payment is being
/// taken. A tap that lands during a payment is asked about once Charge has
/// closed.
final tapQuestionDueProvider = Provider<bool>(
  (ref) =>
      ref.watch(tapQuestionProvider.select((s) => s.taps.isNotEmpty)) &&
      !ref.watch(chargeOpenProvider),
);

/// Raises the question over [child] whenever one is due. Mount it ONCE,
/// under the app's navigator: the question is a modal on the root navigator,
/// so it covers every tab, pushed page, sheet and panel.
///
/// With nothing waiting it draws nothing and runs nothing.
class TapQuestionHost extends ConsumerStatefulWidget {
  const TapQuestionHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<TapQuestionHost> createState() => _TapQuestionHostState();
}

class _TapQuestionHostState extends ConsumerState<TapQuestionHost> {
  /// The question's route is on the navigator (or about to be).
  bool _up = false;

  @override
  void initState() {
    super.initState();
    ref
      ..listenManual(tapQuestionDueProvider, (_, due) {
        if (due) _raise();
      }, fireImmediately: true)
      ..listenManual(tapProfileProvider, (_, request) {
        if (request != null) _openProfile(request);
      });
  }

  /// After an accepted tap: the customer's profile over the sale, once the
  /// question has gone, when there is something to show (their usual, their
  /// favourites). Another tap waiting comes first.
  void _openProfile(TapProfileRequest request) {
    scheduleMicrotask(() async {
      ref.read(tapProfileProvider.notifier).done();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || ref.read(tapQuestionDueProvider)) return;
      final CustomerProfileView? profile;
      try {
        profile = await ref
            .read(bridgeProvider)
            .customerProfile(customerId: request.customerId);
      } on Object {
        return;
      }
      if (!mounted || profile == null || !profile.hasHistory) return;
      if (ref.read(tapQuestionDueProvider)) return;
      await showCustomerProfile(
        context,
        request.customerId,
        onAddLines: request.addsToCart
            ? (lines) => addProfileLines(ref, request.tableId, lines)
            : null,
      );
    });
  }

  void _raise() {
    if (_up) return;
    _up = true;
    // After the frame in hand: a route is never pushed during a build.
    scheduleMicrotask(() async {
      if (mounted && ref.read(tapQuestionDueProvider)) {
        await showMadarModal<void>(
          context,
          dismissible: false,
          builder: (_) => const TapQuestion(),
        );
      }
      _up = false;
      // One became due while this one was leaving.
      if (mounted && ref.read(tapQuestionDueProvider)) _raise();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The question itself: who tapped, where they stand, Accept or Ignore.
/// Shown by [TapQuestionHost] in the kit's modal; it takes itself down when
/// nothing is due any more.
class TapQuestion extends ConsumerWidget {
  const TapQuestion({super.key});

  /// Take the question's own route down, wherever it sits in the stack: a
  /// surface raised over it meanwhile is never the one closed.
  static void _leave(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(tapQuestionDueProvider, (_, due) {
      if (!due) _leave(context);
    });
    final bridge = ref.bridge;
    String tr(String key) => bridge.tr(key: key);
    final colors = context.madarColors;
    final taps = ref.watch(tapQuestionProvider.select((s) => s.taps));
    final tap = taps.firstOrNull;
    // Between the last tap going and the route leaving.
    if (tap == null) return const SizedBox.shrink();
    final notifier = ref.read(tapQuestionProvider.notifier);
    final others = taps.length - 1;
    final muted = MadarType.bodySm.copyWith(color: colors.textMuted);
    final left = tr(
      'tap.seconds_left',
    ).replaceAll('{seconds}', '${tap.secondsLeft}');
    final stand = tap.standName.trim();
    // Accepting is a loyalty act: someone who may not use loyalty can only
    // send the tap away.
    final mayAccept = bridge.can(cap: Cap.loyaltyUse);
    return PopScope(
      // Not the back button, not Escape, not a tap outside: an answer.
      canPop: false,
      // The kit's modal body, with its two answers one above the other:
      // "Attach to this order" does not fit half a modal, in either language.
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Text(
            tr('tap.title'),
            style: MadarType.h2.copyWith(color: colors.textPrimary),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              MadarClippedText(
                tap.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: MadarType.h3.copyWith(color: colors.textPrimary),
              ),
              if (tap.phoneHint.trim().isNotEmpty)
                Text(
                  MadarFormat.ltr(tap.phoneHint),
                  style: MadarType.body.copyWith(color: colors.textSecondary),
                ),
              Text(
                '${tap.balance} ${loyaltyUnit(tr, tap.mode)} · '
                '${MadarFormat.ltr(loyaltyTrackProgress(tr, tap.balance, tap.nextRewardCost))}',
                style: MadarType.body.copyWith(color: colors.textPrimary),
              ),
              if (tap.rewardsReady > 0)
                MadarTag(
                  label: tr('tap.rewards_ready'),
                  tone: MadarTone.success,
                ),
              // Who they are to this shop, and what they usually have, from
              // the till's own list: the teller knows before answering. The
              // member is found the way accepting finds them (their own row,
              // else the row an older server linked to them).
              _TapProfileLine(customerId: _memberRow(bridge, tap.customerId)),
              Text(stand.isEmpty ? left : '$stand · $left', style: muted),
              if (others > 0)
                Text('$others ${tr('tap.more_waiting')}', style: muted),
            ],
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              if (mayAccept)
                MadarButton(
                  label: tr('tap.accept'),
                  onTap: () => unawaited(notifier.accept()),
                ),
              MadarButton(
                label: tr('tap.ignore'),
                onTap: () => unawaited(notifier.ignore()),
                variant: MadarButtonVariant.secondary,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The till's row for a tapped member: `customerForMember`, as accepting
/// finds them; their own id when the list holds neither.
String _memberRow(MadarBridge bridge, String memberId) {
  if (memberId.isEmpty) return memberId;
  try {
    return bridge.customerForMember(memberId: memberId)?.id ?? memberId;
  } on MadarError {
    return memberId;
  }
}

/// The tapper's standing and usual, when this till's list knows them, and
/// their whole profile one tap away.
class _TapProfileLine extends ConsumerWidget {
  const _TapProfileLine({required this.customerId});

  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (customerId.isEmpty) return const SizedBox.shrink();
    final p = ref.watch(customerProfileProvider(customerId)).value;
    if (p == null || !p.hasHistory) return const SizedBox.shrink();
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final usual = p.usual;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        CustomerTierTag(tier: p.row.tier, label: p.row.tierLabel),
        if (usual != null)
          Row(
            spacing: Space.xs,
            children: [
              MadarGlyphIcon(
                MadarGlyph.star,
                size: IconSize.xs,
                color: colors.brand,
                filled: true,
              ),
              Flexible(
                child: Text(
                  bridge
                      .tr(key: 'customers.usually')
                      .replaceAll(
                        '{usual}',
                        [
                          usual.name,
                          if (usual.words.isNotEmpty) usual.words,
                        ].join(' · '),
                      ),
                  style: MadarType.body.copyWith(
                    color: colors.brand,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        MadarButton(
          key: const ValueKey('tap.view-profile'),
          label: bridge.tr(key: 'customers.view_profile'),
          glyph: MadarGlyph.user,
          size: MadarButtonSize.compact,
          variant: MadarButtonVariant.secondary,
          onTap: () => unawaited(showCustomerProfile(context, customerId)),
        ),
      ],
    );
  }
}
