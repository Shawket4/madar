import 'package:flutter/foundation.dart';

/// A name or address the shop keeps in both languages.
@immutable
class Words2 {
  const Words2(this.en, this.ar);

  final String en;
  final String ar;

  String of(String locale) => locale.startsWith('ar') ? ar : en;
}

/// A shop the rider carries for. One rider may ride for many.
@immutable
class Org {
  const Org(this.id, this.name);

  final String id;
  final Words2 name;
}

/// Where the rider picks the order up.
@immutable
class Branch {
  const Branch({
    required this.id,
    required this.org,
    required this.name,
    required this.address,
    required this.phone,
    required this.lat,
    required this.lng,
  });

  final String id;
  final Org org;
  final Words2 name;
  final Words2 address;
  final String phone;
  final double lat;
  final double lng;
}

/// Where the rider takes it, and who is waiting.
@immutable
class DropOff {
  const DropOff({
    required this.customer,
    required this.phone,
    required this.area,
    required this.address,
    required this.lat,
    required this.lng,
    this.notes,
  });

  final Words2 customer;
  final String phone;

  /// The neighbourhood: all a rider sees before accepting.
  final Words2 area;
  final Words2 address;
  final double lat;
  final double lng;
  final Words2? notes;
}

@immutable
class OrderLine {
  const OrderLine(this.qty, this.name);

  final int qty;
  final Words2 name;
}

/// How the order came to the shop.
enum OrderSource { till, online }

/// What is owed at the door.
enum Payment { cash, card, paid }

/// Where the order is for this rider.
enum RideStage {
  /// Offered; waiting for an answer.
  offered,

  /// Taken; the rider is heading to the branch.
  accepted,

  /// With the rider, on the way to the customer.
  pickedUp,

  /// Could not be delivered; going back to the branch.
  returning,
  delivered,
  returned;

  bool get isActive => switch (this) {
    accepted || pickedUp || returning => true,
    _ => false,
  };

  bool get isDone => this == delivered || this == returned;
}

enum FailReason { noAnswer, wrongAddress, refused, other }

@immutable
class RiderOrder {
  const RiderOrder({
    required this.id,
    required this.ref,
    required this.source,
    required this.branch,
    required this.drop,
    required this.lines,
    required this.subtotal,
    required this.fee,
    required this.payment,
    required this.distanceMeters,
    required this.stage,
    this.shopReady = false,
    this.readyAt,
    this.offerEndsAt,
    this.doneAt,
    this.failReason,
    this.handedIn = false,
  });

  final String id;
  final String ref;
  final OrderSource source;
  final Branch branch;
  final DropOff drop;
  final List<OrderLine> lines;

  /// Minor units (piastres), like every Madar amount.
  final int subtotal;
  final int fee;
  final Payment payment;
  final int distanceMeters;
  final RideStage stage;

  /// The shop has accepted every order a rider sees; this says it is packed.
  final bool shopReady;

  /// When the shop expects it, on the branch's clock.
  final DateTime? readyAt;
  final DateTime? offerEndsAt;

  /// Delivered or returned, on the branch's clock.
  final DateTime? doneAt;
  final FailReason? failReason;

  /// The cash of this order is back with the branch.
  final bool handedIn;

  int get total => subtotal + fee;

  /// What the customer pays the rider at the door.
  int get toCollect => payment == Payment.paid ? 0 : total;

  /// Cash of this order the rider is still carrying.
  int get cashHeld =>
      stage == RideStage.delivered && payment == Payment.cash && !handedIn
      ? total
      : 0;

  RiderOrder copyWith({
    RideStage? stage,
    bool? shopReady,
    DateTime? doneAt,
    FailReason? failReason,
    bool? handedIn,
  }) => RiderOrder(
    id: id,
    ref: ref,
    source: source,
    branch: branch,
    drop: drop,
    lines: lines,
    subtotal: subtotal,
    fee: fee,
    payment: payment,
    distanceMeters: distanceMeters,
    stage: stage ?? this.stage,
    shopReady: shopReady ?? this.shopReady,
    readyAt: readyAt,
    offerEndsAt: offerEndsAt,
    doneAt: doneAt ?? this.doneAt,
    failReason: failReason ?? this.failReason,
    handedIn: handedIn ?? this.handedIn,
  );
}

@immutable
class Rider {
  const Rider({
    required this.name,
    required this.phone,
    required this.branches,
  });

  final Words2 name;
  final String phone;

  /// Every branch this rider carries for, across orgs.
  final List<Branch> branches;
}

/// Everything the screens draw, at one moment.
@immutable
class RiderSnapshot {
  const RiderSnapshot({this.me, this.online = false, this.orders = const []});

  final Rider? me;
  final bool online;
  final List<RiderOrder> orders;

  RiderOrder? order(String id) {
    for (final o in orders) {
      if (o.id == id) return o;
    }
    return null;
  }

  List<RiderOrder> get offers => [
    for (final o in orders)
      if (o.stage == RideStage.offered) o,
  ];

  /// What to do next, first: carrying, then packed, then still preparing.
  List<RiderOrder> get active {
    int rank(RiderOrder o) => switch (o.stage) {
      RideStage.pickedUp => 0,
      RideStage.returning => 1,
      _ => o.shopReady ? 2 : 3,
    };
    return [
      for (final o in orders)
        if (o.stage.isActive) o,
    ]..sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.ref.compareTo(b.ref);
    });
  }

  /// Finished orders, newest first.
  List<RiderOrder> get done => [
    for (final o in orders)
      if (o.stage.isDone) o,
  ]..sort((a, b) => b.doneAt!.compareTo(a.doneAt!));

  int get cashHeld => orders.fold(0, (sum, o) => sum + o.cashHeld);

  /// Cash to hand in, per branch, in the rider's branch order.
  List<({Branch branch, int amount, int count})> get cashByBranch => [
    for (final b in me?.branches ?? const <Branch>[])
      if (orders.any((o) => o.branch.id == b.id && o.cashHeld > 0))
        (
          branch: b,
          amount: orders
              .where((o) => o.branch.id == b.id)
              .fold(0, (sum, o) => sum + o.cashHeld),
          count: orders
              .where((o) => o.branch.id == b.id && o.cashHeld > 0)
              .length,
        ),
  ];

  List<RiderOrder> deliveredOn(DateTime day) => [
    for (final o in orders)
      if (o.stage == RideStage.delivered && sameDay(o.doneAt!, day)) o,
  ];

  RiderSnapshot copyWith({bool? online, List<RiderOrder>? orders}) =>
      RiderSnapshot(
        me: me,
        online: online ?? this.online,
        orders: orders ?? this.orders,
      );
}

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
