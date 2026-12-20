import 'dart:async';

import 'package:tayar/data/backend.dart';
import 'package:tayar/data/mock_data.dart';
import 'package:tayar/data/models.dart';

/// A pretend server that lives in memory: orders arrive while the rider is
/// online, shops finish preparing, offers run out. Closing the app resets it.
class MockRiderBackend implements RiderBackend {
  MockRiderBackend({
    bool signedIn = false,
    DateTime Function()? clock,
    this.onSignedIn,
  }) : _clock = clock ?? DateTime.now {
    if (signedIn) _open();
  }

  static const latency = Duration(milliseconds: 350);
  static const firstOfferAfter = Duration(seconds: 4);
  static const nextOfferAfter = Duration(seconds: 25);
  static const offers = Duration(seconds: 45);
  static const shopTakes = Duration(seconds: 40);
  static const maxActive = 3;

  final DateTime Function() _clock;

  /// Told when someone signs in or out, so the next start remembers.
  final void Function({required bool signedIn})? onSignedIn;

  final _changes = StreamController<RiderSnapshot>.broadcast();
  final _timers = <Timer>{};
  Timer? _nextOffer;
  RiderSnapshot _now = const RiderSnapshot();
  int _made = 0;

  @override
  RiderSnapshot get snapshot => _now;

  @override
  Stream<RiderSnapshot> get changes => _changes.stream;

  @override
  DateTime now() => _clock();

  @override
  Duration get offerLasts => offers;

  void _emit(RiderSnapshot next) {
    _now = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  void _open() =>
      _emit(RiderSnapshot(me: mockRider, orders: mockHistory(now())));

  void _after(Duration wait, void Function() run) {
    late final Timer t;
    t = Timer(wait, () {
      _timers.remove(t);
      run();
    });
    _timers.add(t);
  }

  void _put(RiderOrder order) => _emit(
    _now.copyWith(
      orders: [for (final o in _now.orders) o.id == order.id ? order : o],
    ),
  );

  void _drop(String id) =>
      _emit(_now.copyWith(orders: [..._now.orders.where((o) => o.id != id)]));

  RiderOrder _at(String id, Set<RideStage> stages) {
    final order = _now.order(id);
    if (order == null || !stages.contains(order.stage)) {
      throw RiderError.wrongStep;
    }
    return order;
  }

  /// One offer at a time, and none past what a rider may carry.
  void _schedule(Duration wait) {
    _nextOffer?.cancel();
    _nextOffer = null;
    if (!_now.online ||
        _now.offers.isNotEmpty ||
        _now.active.length >= maxActive) {
      return;
    }
    _nextOffer = Timer(wait, _offer);
  }

  void _offer() {
    final t = mockOffers[_made % mockOffers.length];
    final ref = '${1042 + _made}';
    _made++;
    final order = RiderOrder(
      id: ref,
      ref: ref,
      source: t.source,
      branch: t.branch,
      drop: t.drop,
      lines: t.lines,
      subtotal: t.subtotal,
      fee: t.fee,
      payment: t.payment,
      distanceMeters: t.distanceMeters,
      pay: t.pay,
      stage: RideStage.offered,
      readyAt: now().add(shopTakes),
      offerEndsAt: now().add(offers),
    );
    _emit(_now.copyWith(orders: [..._now.orders, order]));
    _after(offers, () {
      if (_now.order(ref)?.stage == RideStage.offered) {
        _drop(ref);
        _schedule(nextOfferAfter);
      }
    });
    _after(shopTakes, () {
      final o = _now.order(ref);
      if (o != null) _put(o.copyWith(shopReady: true));
    });
  }

  Future<void> _answer() => Future<void>.delayed(latency);

  @override
  Future<void> requestCode(String phone) async {
    await _answer();
    if (!RegExp(r'^01\d{9}$').hasMatch(phone)) throw RiderError.badPhone;
  }

  /// Any six digits open the demo.
  @override
  Future<void> signIn(String phone, String code) async {
    await _answer();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) throw RiderError.badCode;
    _open();
    onSignedIn?.call(signedIn: true);
  }

  @override
  Future<void> signOut() async {
    _cancelTimers();
    _emit(const RiderSnapshot());
    onSignedIn?.call(signedIn: false);
  }

  @override
  Future<void> setOnline({required bool online}) async {
    await _answer();
    // Going offline turns an open offer down; orders already taken stay.
    _emit(
      _now.copyWith(
        online: online,
        orders: online
            ? null
            : [..._now.orders.where((o) => o.stage != RideStage.offered)],
      ),
    );
    _schedule(firstOfferAfter);
  }

  @override
  Future<void> accept(String orderId) async {
    await _answer();
    final order = _now.order(orderId);
    if (order == null || order.stage != RideStage.offered) {
      throw RiderError.offerGone;
    }
    if (_now.active.length >= maxActive) throw RiderError.tooMany;
    _put(order.copyWith(stage: RideStage.accepted));
    _schedule(nextOfferAfter);
  }

  @override
  Future<void> decline(String orderId) async {
    await _answer();
    // Already gone is what declining wanted.
    if (_now.order(orderId)?.stage == RideStage.offered) _drop(orderId);
    _schedule(nextOfferAfter);
  }

  @override
  Future<void> giveBack(String orderId) async {
    await _answer();
    _at(orderId, {RideStage.accepted});
    _drop(orderId);
    _schedule(nextOfferAfter);
  }

  @override
  Future<void> pickUp(String orderId) async {
    await _answer();
    _put(
      _at(orderId, {
        RideStage.accepted,
      }).copyWith(stage: RideStage.pickedUp, shopReady: true),
    );
  }

  @override
  Future<void> deliver(String orderId) async {
    await _answer();
    _put(
      _at(orderId, {
        RideStage.pickedUp,
      }).copyWith(stage: RideStage.delivered, doneAt: now()),
    );
    _schedule(nextOfferAfter);
  }

  @override
  Future<void> fail(String orderId, FailReason reason) async {
    await _answer();
    _put(
      _at(orderId, {
        RideStage.pickedUp,
      }).copyWith(stage: RideStage.returning, failReason: reason),
    );
  }

  @override
  Future<void> returned(String orderId) async {
    await _answer();
    _put(
      _at(orderId, {
        RideStage.returning,
      }).copyWith(stage: RideStage.returned, doneAt: now()),
    );
    _schedule(nextOfferAfter);
  }

  /// The cashier took this branch's cash in.
  void settle(String branchId) {
    _emit(
      _now.copyWith(
        orders: [
          for (final o in _now.orders)
            o.branch.id == branchId && o.cashHeld > 0
                ? o.copyWith(handedIn: true)
                : o,
        ],
      ),
    );
  }

  void _cancelTimers() {
    _nextOffer?.cancel();
    _nextOffer = null;
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  @override
  void dispose() {
    _cancelTimers();
    unawaited(_changes.close());
  }
}
