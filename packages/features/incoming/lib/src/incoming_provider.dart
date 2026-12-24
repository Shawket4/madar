/// Queue state — the Riverpod spine behind `QueueScreen`: the bills waiting
/// to be charged, the branch's live online orders with their accepting
/// overrides, and the per-card lifecycle actions. All business rules
/// (status steps, reject-vs-cancel, finalize replay, settle dedup) live in
/// the CORE; this only sequences bridge calls and keeps the screen honest
/// about what it could not reach. Actions that book a real sale on the open
/// till (finalize, settle) refresh the shell.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_incoming/src/queue_strings.dart';
import 'package:feature_incoming/src/widgets.dart'
    show inTheShop, isStreetOrder;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The wire statuses the Queue keeps — everything not yet terminal. Finished
/// orders belong to history, not an inbox.
const String kActiveDeliveryStatuses =
    'received,confirmed,preparing,ready,out_for_delivery';

/// The Ready-in chips, as offsets on the branch's base prep time. The wire
/// takes a non-negative multiple of 5, so nothing sits below the base; the
/// base itself is preselected so Accept is one tap.
const List<int> kPrepOffsets = [0, 10, 25, 40];

/// The two segments the till can back today. Kitchen (routing mode `till`)
/// stays out until the bridge can read the routing mode — shown ungated it
/// would let a till bump lines behind a KDS.
/// The Queue's segments. `kitchen` only exists when the branch routes fired
/// rounds to the TILL (mode `till` or `both`) — see [tillShowsKitchen]. In
/// `kds` mode the kitchen owns its board and the counter must not bump
/// behind it, so the segment is not offered at all.
///
/// `orders` is the order flow's list (paid, preparing, ready, handed over);
/// it exists only while the branch's switch is on.
enum QueueSegment { bills, online, kitchen, orders }

/// copyWith sentinel — lets callers CLEAR the nullable `error` by passing an
/// explicit `null`.
const Object _unset = Object();

/// The wire status an Accept moves a new online order to.
const String _kAccepted = 'confirmed';

/// Immutable Queue state: both feeds plus everything the segments render.
class IncomingState {
  const IncomingState({
    this.segment,
    this.isBusy = false,
    this.busyOrderIds = const {},
    this.error,
    this.deliveryOrders = const [],
    this.isLoadingDelivery = false,
    this.onlineStale = false,
    this.deliverySettings,
    this.notices = const {},
    this.openTickets = const [],
    this.ticketsLoaded = false,
    this.tableLabels = const {},
    this.hasFloor = false,
  });

  /// Selected segment. Null until the screen's first [IncomingNotifier.enter]
  /// — the screen falls back to its `initialSegment` for that first frame.
  final QueueSegment? segment;

  /// Busy flag for the sheet confirms (decline, cancel, charge).
  final bool isBusy;

  /// Orders with a lifecycle call in flight — the card's own button spins,
  /// the rest of the board stays live. While an order is here nothing moves
  /// its card: a second tap is dropped, and a read that lands keeps the card
  /// as it was until the call answers (see [IncomingNotifier.stepDelivery]).
  final Set<String> busyOrderIds;

  /// The bills list has answered at least once (with bills or a failure) —
  /// until then the list draws skeleton rows, never "nothing waiting".
  final bool ticketsLoaded;

  /// Banner text from the last failed bridge call.
  final UiText? error;

  /// The branch's live online orders (online-only read).
  final List<DeliveryOrderView> deliveryOrders;

  /// True while the online list refresh is in flight.
  final bool isLoadingDelivery;

  /// The last online refresh could not reach the server: [deliveryOrders] is
  /// the last list we had, and the segment says so.
  final bool onlineStale;

  /// The branch's delivery accepting settings + base prep time (online-only).
  final DeliverySettingsView? deliverySettings;

  /// One-line notices pinned to a card by order id — the server's sentence
  /// when an order changed under the teller (409) or a follow-up call failed
  /// after the main one landed.
  final Map<String, UiText> notices;

  /// The waiter-fired open tickets (the Bills segment's feed).
  final List<TicketView> openTickets;

  /// Table id → label, from the floor mirror, so a bill can say "T3".
  final Map<String, String> tableLabels;

  /// The branch has an authored floor (tables mirrored).
  final bool hasFloor;

  // Whether a till is open (Charge needs one) is the shell's —
  // `shellProvider.tillOpen`, the one owner — never loaded here.

  // What the Queue has to say (accepted, declined, a refusal) is the app's
  // one toast (`appToastProvider`), drawn over the Bill and sheets the Queue
  // pushes as well as the Queue itself.

  /// The bills that owe money, one still on its way to the server (`queued`)
  /// too: kitchen-ready first, then the oldest first (the ones a party has
  /// waited longest on).
  List<TicketView> get settleableTickets {
    return openTickets
        .where(
          (t) =>
              t.status == 'open' || t.status == 'ready' || t.status == 'queued',
        )
        .toList()
      ..sort((a, b) {
        final ra = a.ready ? 0 : 1;
        final rb = b.ready ? 0 : 1;
        if (ra != rb) return ra - rb;
        return a.openedAt.compareTo(b.openedAt);
      });
  }

  /// Bills whose kitchen work is done.
  int get billsReadyCount => openTickets.where((t) => t.ready).length;

  /// The online orders the Queue lists: one a rider has lives on the riders'
  /// strip until they are back.
  Iterable<DeliveryOrderView> get onlineOrders =>
      deliveryOrders.where((o) => !(o.withRider ?? false));

  /// Online orders nobody has accepted yet.
  int get onlineNewCount =>
      deliveryOrders.where((o) => o.status == 'received').length;

  /// The tab badge: what actually needs a human — new online orders plus
  /// bills ready to charge. A bill still cooking is not a number to nag with.
  int get queueBadge => billsReadyCount + onlineNewCount;

  /// The Ready-in choices, in minutes, on the branch's base. Null while the
  /// base is unknown (settings not yet read): a chip whose minutes we cannot
  /// name is not offered.
  List<int>? get prepChoices {
    final base = deliverySettings?.prepTimeMinutes;
    if (base == null) return null;
    return [for (final o in kPrepOffsets) base + o];
  }

  /// At least one delivery channel is enabled — otherwise there is nothing
  /// to accept from and the Accepting row is noise.
  bool get anyChannelEnabled =>
      (deliverySettings?.inMallEnabled ?? false) ||
      (deliverySettings?.outsideEnabled ?? false);

  /// Copy with the given fields replaced. `null` keeps the current value,
  /// except [error] which clears on an explicit `null`.
  IncomingState copyWith({
    QueueSegment? segment,
    bool? isBusy,
    Set<String>? busyOrderIds,
    Object? error = _unset,
    List<DeliveryOrderView>? deliveryOrders,
    bool? isLoadingDelivery,
    bool? onlineStale,
    DeliverySettingsView? deliverySettings,
    Map<String, UiText>? notices,
    List<TicketView>? openTickets,
    bool? ticketsLoaded,
    Map<String, String>? tableLabels,
    bool? hasFloor,
  }) {
    return IncomingState(
      segment: segment ?? this.segment,
      isBusy: isBusy ?? this.isBusy,
      busyOrderIds: busyOrderIds ?? this.busyOrderIds,
      error: identical(error, _unset) ? this.error : error as UiText?,
      deliveryOrders: deliveryOrders ?? this.deliveryOrders,
      isLoadingDelivery: isLoadingDelivery ?? this.isLoadingDelivery,
      onlineStale: onlineStale ?? this.onlineStale,
      deliverySettings: deliverySettings ?? this.deliverySettings,
      notices: notices ?? this.notices,
      openTickets: openTickets ?? this.openTickets,
      ticketsLoaded: ticketsLoaded ?? this.ticketsLoaded,
      tableLabels: tableLabels ?? this.tableLabels,
      hasFloor: hasFloor ?? this.hasFloor,
    );
  }
}

/// The Queue controller. All bridge writes flow through here; the widgets
/// only render [IncomingState] and forward taps.
class IncomingNotifier extends Notifier<IncomingState> {
  MadarBridge get _bridge => ref.read(bridgeProvider);

  @override
  IncomingState build() {
    // The core phrases parts of an online order when it is fetched — the
    // composed address says "Unit 4, Floor 2" in the language in force then.
    // Keeping the board across a language switch (its segment, its busy
    // cards) means re-fetching those words, not rebuilding the notifier.
    ref.listen(localeGenerationProvider, (_, _) {
      if (state.segment != null) unawaited(loadDeliveryOrders());
    });
    return const IncomingState();
  }

  /// Screen entry: land on [segment], clear stale failures, and load every
  /// feed so the segment counts populate immediately (each segment also
  /// reloads on its live tick).
  void enter({required QueueSegment segment}) {
    state = state.copyWith(segment: segment, error: null);
    unawaited(loadDeliveryOrders());
    unawaited(loadOpenTickets());
    unawaited(loadFloorLabels());
  }

  /// A pull to refresh, after the manual sync: every feed re-read from the
  /// local rows, awaited, so the spinner holds until the board shows them.
  Future<void> reload() async {
    await Future.wait([
      loadDeliveryOrders(),
      loadOpenTickets(),
      loadFloorLabels(),
    ]);
  }

  /// Switching segment drops the banner: a failure on the online board is
  /// not the Bills segment's to show.
  void setSegment(QueueSegment segment) {
    if (state.segment != segment) {
      state = state.copyWith(segment: segment, error: null);
    }
  }

  /// Dismiss the banner (a sheet opening over the board starts clean).
  void clearError() {
    if (state.error != null) state = state.copyWith(error: null);
  }

  /// Bumped by every online-list read AND every card replaced in place. A
  /// read only lands if nothing newer happened since it began: a slow pull
  /// that started before an Accept used to land after it and put the card
  /// back to "received", with Accept live again.
  int _onlineGen = 0;

  /// The generation of the newest READ started — it alone owns the spinner.
  int _latestRead = 0;

  /// A superseded read drops its data but still lets go of the spinner if
  /// nothing newer is reading.
  void _discardRead(int gen) {
    if (gen == _latestRead) state = state.copyWith(isLoadingDelivery: false);
  }

  // ── online orders (online-only; the teller works the live branch queue) ──

  /// The branch's active online orders. Unreachable → keep the last list and
  /// mark it stale; the segment says so instead of going blank. The accepting
  /// settings ride along quietly.
  Future<void> loadDeliveryOrders() async {
    if (kEdition) return;
    // Online ordering is off on Free: no delivery load at boot, none ever.
    if (!ref.read(entitlementsProvider).has(PlanFeature.online)) {
      if (state.deliveryOrders.isNotEmpty || state.isLoadingDelivery) {
        state = state.copyWith(
          deliveryOrders: const [],
          isLoadingDelivery: false,
        );
      }
      return;
    }
    final gen = ++_onlineGen;
    _latestRead = gen;
    state = state.copyWith(isLoadingDelivery: true);
    try {
      final orders = await _bridge.listDeliveryOrders(
        status: kActiveDeliveryStatuses,
      );
      if (gen != _onlineGen) return _discardRead(gen);
      state = state.copyWith(
        // A good read clears the failure it replaces.
        error: null,
        deliveryOrders: _holdingBusy(orders),
        isLoadingDelivery: false,
        onlineStale: false,
        // A card that left the list takes its notice with it.
        notices: {
          for (final e in state.notices.entries)
            if (orders.any((o) => o.id == e.key)) e.key: e.value,
        },
      );
      _printTurned(orders);
    } on MadarError catch (e) {
      if (gen != _onlineGen) return _discardRead(gen);
      final transport = isTransportError(e);
      state = state.copyWith(
        isLoadingDelivery: false,
        onlineStale: transport,
        error: transport ? null : _fail(e),
      );
      if (transport) {
        ref.read(tillConnectionProvider.notifier).reportError(e);
      }
    }
    try {
      final settings = await _bridge.deliverySettings();
      state = state.copyWith(deliverySettings: settings);
    } on MadarError {
      // Best-effort — the list is the thing; the chips wait for the next pull.
    }
  }

  /// [orders] as read, except a card with a call in flight: it stays exactly
  /// as the teller last saw it — in its place, or kept if the read no longer
  /// lists it — until the call answers and replaces it once. A read that
  /// lands mid-call used to change the card under its spinner.
  List<DeliveryOrderView> _holdingBusy(List<DeliveryOrderView> orders) {
    final busy = state.busyOrderIds;
    if (busy.isEmpty) return orders;
    final shown = {for (final o in state.deliveryOrders) o.id: o};
    final read = {for (final o in orders) o.id};
    return [
      for (final o in orders)
        if (busy.contains(o.id)) shown[o.id] ?? o else o,
      for (final id in busy)
        if (!read.contains(id) && shown[id] != null) shown[id]!,
    ];
  }

  /// Cycle a channel's accepting override: auto → open → closed → auto.
  Future<void> cycleAccepting(String channel, String current) async {
    final next = switch (current) {
      'auto' => 'open',
      'open' => 'closed',
      _ => 'auto',
    };
    state = state.copyWith(isBusy: true, error: null);
    try {
      final settings = await _bridge.deliverySetAccepting(
        channel: channel,
        mode: next,
      );
      state = state.copyWith(deliverySettings: settings, isBusy: false);
    } on MadarError catch (e) {
      state = state.copyWith(error: _fail(e), isBusy: false);
    }
  }

  /// ACCEPT a new order with its ready-in time in one act: the wire's
  /// received → confirmed step, then the extra prep on top of the branch's
  /// base (skipped when the chip IS the base — extra 0 is nothing to say).
  /// If the prep call fails after the accept landed, the order stays
  /// accepted — there is no un-accept — and the card carries the reason.
  ///
  /// The paper prints on this till's own yes and nowhere else: `from` makes a
  /// second till's accept a conflict, which prints nothing.
  Future<void> acceptDelivery(
    DeliveryOrderView o, {
    int? readyInMinutes,
  }) async {
    // One call per card at a time: a second tap is not a second accept.
    if (state.busyOrderIds.contains(o.id)) return;
    _setBusy(o.id, busy: true);
    try {
      var updated = await _bridge.deliverySetStatus(
        id: o.id,
        status: _kAccepted,
        from: o.status,
      );
      _unanswered.remove(o.id);
      unawaited(_printPaper(updated));
      final base = state.deliverySettings?.prepTimeMinutes;
      final extra = (readyInMinutes != null && base != null)
          ? readyInMinutes - base
          : 0;
      if (extra > 0) {
        try {
          updated = await _bridge.deliverySetPrepTime(
            id: o.id,
            extraMinutes: extra,
          );
        } on MadarError catch (e) {
          _notice(o.id, _fail(e));
        }
      }
      _replace(updated);
      showToast(
        '${_bridge.trOr(QueueKeys.accepted)}${_refSuffix(updated)}',
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    } on MadarError catch (e) {
      if (isTransportError(e)) _unanswered.add(o.id);
      if (await _applyConflict(o, e, target: _kAccepted)) {
        _printTurned(state.deliveryOrders);
      } else {
        state = state.copyWith(error: _fail(e));
      }
    } finally {
      _setBusy(o.id, busy: false);
    }
  }

  /// Accepts sent and never answered. The server may have taken one: its paper
  /// then prints once, headed as a reprint, when the order's row says so.
  final _unanswered = <String>{};

  /// The same for "already paid" and "not paid": whether each order was paid
  /// before the tap.
  final _markUnanswered = <String, bool>{};

  /// [orders] as just read: an unanswered accept that landed prints its paper;
  /// one that did not is still there to accept again. Past the kitchen, the
  /// order was made from another till's paper.
  void _printTurned(List<DeliveryOrderView> orders) {
    _markUnanswered.removeWhere((id, _) => !orders.any((o) => o.id == id));
    for (final o in orders) {
      if (_markUnanswered[o.id] case final was? when was != _isPaid(o)) {
        _markUnanswered.remove(o.id);
        _printMarked(o);
      }
      if (o.status == 'received' || !_unanswered.remove(o.id)) continue;
      if (o.status == 'confirmed' || o.status == 'preparing') {
        unawaited(_printPaper(o, reprint: true));
      }
    }
  }

  /// The paper of an order just accepted: the kitchen's ([kitchen]), by the
  /// branch's own rule, then the bag's slip for a street order a rider will
  /// take. Printing never holds the queue.
  Future<void> _printPaper(
    DeliveryOrderView o, {
    bool kitchen = true,
    bool reprint = false,
  }) async {
    // Read before the first wait: the paper outlives the screen.
    final bridge = _bridge;
    final printer = ref.read(printerServiceProvider);
    // A till with no printer has no slip to miss.
    final slips =
        isStreetOrder(o) &&
        ref.read(shopUsesRidersProvider) &&
        printer.activeTransport() != null;
    try {
      await printDeliveryPaper(
        bridge,
        printer,
        chits: kitchen
            ? await _kitchenSlips(o.id, auto: true, reprint: reprint)
            : const [],
        slip: slips ? bridge.deliverySlip(orderId: o.id) : null,
        onFailure: _printFailed,
      );
      // Printing never gates an order.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {}
  }

  Future<List<CartLineChit>> _kitchenSlips(
    String orderId, {
    required bool auto,
    required bool reprint,
  }) async {
    try {
      return await _bridge.deliveryKitchenSlips(
        orderId: orderId,
        width: kReceiptChars,
        tillBrand: printerBrandOf(_bridge.deviceConfig().printerBrand),
        auto: auto,
        reprint: reprint,
      );
      // A slip that cannot be built is one that did not print.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return const [];
    }
  }

  void _printFailed(String text) => showToast(text, tone: ChipTone.danger);

  /// "Print for the kitchen": a deliberate tap, for a lost chit or an order
  /// accepted on another till.
  Future<void> printForKitchen(DeliveryOrderView o) async {
    final chits = await _kitchenSlips(o.id, auto: false, reprint: true);
    if (chits.isEmpty) {
      _printFailed(_bridge.tr(key: 'receipt.print_failed'));
      return;
    }
    await printDeliveryPaper(
      _bridge,
      ref.read(printerServiceProvider),
      chits: chits,
      onFailure: _printFailed,
    );
  }

  /// Mark an order already paid with [method] (its name), or not (null): what
  /// the rider's count then says, and the bag's slip, which prints again: the
  /// one on the bag says COLLECT. True once saved.
  Future<bool> setPrepaid(DeliveryOrderView o, String? method) async {
    if (state.isBusy) return false;
    state = state.copyWith(isBusy: true, error: null);
    try {
      final now = await _bridge.deliverySetPrepaid(
        orderId: o.id,
        method: method,
      );
      _markUnanswered.remove(o.id);
      _replace(now);
      state = state.copyWith(isBusy: false);
      if (_isPaid(now) != _isPaid(o)) _printMarked(now);
      return true;
    } on MadarError catch (e) {
      if (isTransportError(e)) {
        _markUnanswered[o.id] = _isPaid(o);
        // The rows may have come while the call was still out.
        _printTurned(state.deliveryOrders);
      }
      final applied = await _applyConflict(o, e);
      state = state.copyWith(isBusy: false, error: applied ? null : _fail(e));
      return applied;
    }
  }

  static bool _isPaid(DeliveryOrderView o) => o.prepaidMethod != null;

  void _printMarked(DeliveryOrderView o) {
    if (inTheShop(o)) unawaited(_printPaper(o, kitchen: false));
  }

  /// DECLINE a new order. The server's cancel-from-received flips it to
  /// `rejected`; the food was never made, so stock goes back. A reason is
  /// required by the sheet, not the wire — a refusal without a why is the
  /// kind of thing the owner asks about the next morning.
  Future<bool> declineDelivery(DeliveryOrderView o, {required String reason}) {
    return _cancel(
      o,
      reason: reason,
      restoreInventory: true,
      toast: _bridge.trOr(QueueKeys.declined),
    );
  }

  /// Move an order one step, TO [to] (confirmed → preparing → ready → out).
  ///
  /// Blocking and idempotent. The card's button spins until the server
  /// answers and nothing else moves the card meanwhile
  /// ([IncomingState.busyOrderIds]); a
  /// second tap while it spins is dropped. The call names the target, never
  /// "next", so a retry cannot carry the order two steps, and the server
  /// answers a step to where the order already is with the order. The card
  /// changes ONCE, to the server's answer — which the core has also folded
  /// into its row, so the tick the step sets off reads the new step too.
  Future<void> stepDelivery(DeliveryOrderView o, {required String to}) async {
    if (state.busyOrderIds.contains(o.id)) return;
    _setBusy(o.id, busy: true);
    try {
      _replace(
        await _bridge.deliverySetStatus(id: o.id, status: to, from: o.status),
      );
    } on MadarError catch (e) {
      if (!await _applyConflict(o, e, target: to)) {
        state = state.copyWith(error: _fail(e));
      }
    } finally {
      _setBusy(o.id, busy: false);
    }
  }

  /// Cancel a live order later in its life (the ⋯ menu), optionally putting
  /// ingredients back. `restoreInventory = false` = the food is made and
  /// wasted; the core deducts the frozen plan and logs the waste.
  Future<bool> cancelDelivery(
    DeliveryOrderView o, {
    required bool restoreInventory,
    String? reason,
  }) => _cancel(o, reason: reason, restoreInventory: restoreInventory);

  Future<bool> _cancel(
    DeliveryOrderView o, {
    required bool restoreInventory,
    String? reason,
    String? toast,
  }) async {
    state = state.copyWith(isBusy: true, error: null);
    try {
      final updated = await _bridge.deliveryCancel(
        id: o.id,
        reason: reason,
        restoreInventory: restoreInventory,
      );
      _replace(updated);
      if (toast != null) {
        showToast('$toast${_refSuffix(updated)}', icon: 'xmark.circle');
      }
      state = state.copyWith(isBusy: false);
      return true;
    } on MadarError catch (e) {
      if (await _applyConflict(o, e)) {
        state = state.copyWith(isBusy: false);
        return true;
      }
      state = state.copyWith(error: _fail(e), isBusy: false);
      return false;
    }
  }

  /// A card whose status changed under the teller (the server's 409) flips
  /// to its new state with the server's sentence as a one-line notice — no
  /// dialog. Returns true when [e] was such a race and has been applied.
  /// A race that left the order where this call was taking it ([target]) is
  /// no race to the teller: the card lands, and nothing is said.
  Future<bool> _applyConflict(
    DeliveryOrderView o,
    MadarError e, {
    String? target,
  }) async {
    if (e is! MadarError_Server || e.status != 409) return false;
    try {
      final fresh = await _bridge.deliveryOrderDetail(id: o.id);
      _replace(fresh);
      if (target != null && fresh.status == target) return true;
    } on MadarError {
      // Could not re-read the one card — refresh the board instead.
      await loadDeliveryOrders();
    }
    // Finished on another till: no card is left to say it on.
    if (state.deliveryOrders.any((x) => x.id == o.id)) {
      _notice(o.id, UiText.error(e));
    } else {
      showToast(UiText.error(e).of(_bridge), tone: ChipTone.warning);
    }
    return true;
  }

  /// Swap an order in place; a terminal one leaves the board, and takes its
  /// notice with it (there is no card left to pin it to).
  void _replace(DeliveryOrderView updated) {
    // Anything read before this write is older than it.
    _onlineGen++;
    final orders = [
      for (final o in state.deliveryOrders)
        if (o.id != updated.id) o else if (!updated.isTerminal) updated,
    ];
    if (!state.deliveryOrders.any((o) => o.id == updated.id) &&
        !updated.isTerminal) {
      orders.add(updated);
    }
    final notices = updated.isTerminal
        ? ({...state.notices}..remove(updated.id))
        : null;
    state = state.copyWith(deliveryOrders: orders, notices: notices);
  }

  void _notice(String orderId, UiText text) =>
      state = state.copyWith(notices: {...state.notices, orderId: text});

  /// Dismiss a card's notice.
  void clearNotice(String orderId) =>
      state = state.copyWith(notices: {...state.notices}..remove(orderId));

  void _setBusy(String orderId, {required bool busy}) {
    final ids = {...state.busyOrderIds};
    if (busy) {
      ids.add(orderId);
    } else {
      ids.remove(orderId);
    }
    state = state.copyWith(busyOrderIds: ids, error: busy ? null : state.error);
  }

  String _refSuffix(DeliveryOrderView o) {
    final number = o.number ?? o.orderRef;
    return number == null ? '' : ' · $number';
  }

  // ── bills (the settle segment) ───────────────────────────────────────────

  int _ticketsGen = 0;

  Future<void> loadOpenTickets() async {
    // Open tickets are the floor's: none on Free.
    if (!ref.read(entitlementsProvider).has(PlanFeature.floor)) {
      state = state.copyWith(openTickets: const [], ticketsLoaded: true);
      return;
    }
    final gen = ++_ticketsGen;
    try {
      final tickets = await _bridge.listOpenTickets();
      // Two ticks close together: only the newer answer lands.
      if (gen != _ticketsGen) return;
      state = state.copyWith(openTickets: tickets, ticketsLoaded: true);
    } on MadarError catch (e) {
      // The cached list stands until the next tick — but a failure the teller
      // should know about (not a dropped connection) is said.
      if (gen != _ticketsGen) return;
      if (isTransportError(e)) {
        state = state.copyWith(ticketsLoaded: true);
        return;
      }
      state = state.copyWith(error: _fail(e), ticketsLoaded: true);
    }
  }

  /// Table id → label from the floor mirror, so a bill row reads "T3" and a
  /// floorless shop is known to be one (its rows then lead with the guest).
  Future<void> loadFloorLabels() async {
    if (!ref.read(entitlementsProvider).has(PlanFeature.floor)) return;
    final layout = await _quiet(_bridge.floorLayout);
    if (layout == null) return;
    state = state.copyWith(
      tableLabels: {for (final t in layout.tables) t.id: t.label},
      hasFloor: layout.tables.isNotEmpty,
    );
  }

  // ── messages ───────────────────────────────────────────────────────────────

  /// Say [text] through the app's one toast, over whatever is in front.
  void showToast(
    String text, {
    ChipTone tone = ChipTone.neutral,
    String? icon,
  }) => ref.read(appToastProvider.notifier).show(text, tone: tone, icon: icon);

  /// Human message for a failed bridge call; an expired/missing bearer with
  /// a live session additionally raises the app-wide re-auth request.
  UiText _fail(MadarError e) {
    if (e is MadarError_Unauthenticated && _bridge.currentSession() != null) {
      ref.read(reauthRequestProvider.notifier).request();
    }
    return UiText.error(e);
  }

  /// Best-effort bridge read — returns null instead of throwing, so lookups
  /// inside unawaited flows can't escape as unhandled async errors. A
  /// transport-class failure nudges the connectivity service (one probe).
  Future<T?> _quiet<T>(Future<T> Function() op) async {
    try {
      return await op();
    } on MadarError catch (e) {
      ref.read(tillConnectionProvider.notifier).reportError(e);
      return null;
    }
  }
}

/// The Queue spine — app-lifetime; [IncomingNotifier.enter] resets it per
/// screen entry.
final incomingProvider = NotifierProvider<IncomingNotifier, IncomingState>(
  IncomingNotifier.new,
);
