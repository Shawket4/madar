// A till with riders, for the tests of the strip, the Send sheet, the pane and
// the Queue they stand in: the rows, and just enough of the core's rules (who
// has an order, how a count opens, what they owe) to draw every state. The
// real rules and their tests are madar-shared's `madar-delivery` and the core's
// `riders.rs`; `riders_fake_test.dart` holds this copy to the core's own table.

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// When it is in this shop: 42 minutes after the riders left, unless an order
/// says otherwise.
final DateTime _now = DateTime.utc(2026, 12, 24, 18, 42);

String _ago(int minutes) =>
    _now.subtract(Duration(minutes: minutes)).toIso8601String();

/// What a rider said at one door, as the order's row carries it.
class DoorWord {
  const DoorWord({
    required this.outcome,
    this.method,
    this.cash,
    this.reason,
    this.ago = 1,
    this.by,
  });

  const DoorWord.delivered({this.method, this.cash, this.ago = 1, this.by})
    : outcome = 'delivered',
      reason = null;

  const DoorWord.notDelivered(this.reason, {this.ago = 1, this.by})
    : outcome = 'not_delivered',
      method = null,
      cash = null;

  final String outcome;
  final String? method;
  final int? cash;
  final String? reason;

  /// Minutes since they said it.
  final int ago;

  /// Whose word it is; null: whoever has the order.
  final String? by;
}

DeliveryOrderView streetOrder(
  String number, {
  String status = 'ready',
  String channel = 'outside',
  String name = 'Omar',
  String? zone = 'Zone 2',
  String? address = '12 Tahrir St, floor 3',
  int total = 32000,
  String? hint = 'Cash',
  String? prepaid,
  String? rider,
  String? riderName,
  bool byPhone = false,
  String? promised,
  int minutesOut = 42,
  List<TicketLineView> lines = const [],
}) => DeliveryOrderView(
  id: number,
  orderRef: 'D-OCT-261224-$number',
  number: number,
  channel: channel,
  status: status,
  customerName: name,
  customerPhone: '0100 123 4567',
  address: address,
  zoneName: zone,
  paymentHint: hint,
  prepaidMethod: prepaid,
  prepaidLabel: prepaid,
  byPhone: byPhone,
  riderId: rider,
  riderName: riderName,
  withRider: rider != null && status == 'out_for_delivery',
  canSend:
      const {
        'confirmed',
        'preparing',
        'ready',
        'out_for_delivery',
      }.contains(status) &&
      (rider == null || status != 'out_for_delivery'),
  outAt: status == 'out_for_delivery' ? _ago(minutesOut) : null,
  promisedReadyAt: promised,
  subtotalMinor: total - 4000,
  discountMinor: 0,
  deliveryFeeMinor: 4000,
  taxMinor: 0,
  taxInclusive: true,
  totalMinor: total,
  itemCount: 2,
  lines: lines,
  createdAt: '2026-12-24T17:30:00Z',
  extraPrepMinutes: 0,
  isTerminal: const {'delivered', 'cancelled', 'rejected'}.contains(status),
  contactOverride: false,
);

const cashMethod = CountMethod(
  name: 'Cash',
  label: 'Cash',
  isCash: true,
  icon: 'cash',
  color: '#000',
);
const instapay = CountMethod(
  name: 'InstaPay',
  label: 'InstaPay',
  isCash: false,
  icon: 'instapay',
  color: '#000',
);
const cardMethod = CountMethod(
  name: 'Card',
  label: 'Card',
  isCash: false,
  icon: 'card',
  color: '#000',
);

/// A printer that notes what reached it.
class NotingPrinter extends PrinterService implements PrinterTransport {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  NotingPrinter(super.bridge, {this.present = true});

  final bool present;
  int sent = 0;

  @override
  PrinterTransport? activeTransport() => present ? this : null;

  @override
  Future<void> send(Uint8List bytes) async => sent++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RidersCore implements MadarBridge {
  RidersCore({
    required this.orders,
    this.people = const {},
    this.arabic = false,
    this.tillOpen = true,
    this.today = 14,
  });

  List<DeliveryOrderView> orders;

  /// What was said at the doors, by order.
  final Map<String, DoorWord> doors = {};

  /// The branch's list: id to name.
  Map<String, String> people;

  /// Whose phone has the riders' app connected. Somebody not named here is
  /// another server's: it knows of no phones.
  Map<String, bool> phones = {};
  final bool arabic;
  final bool tillOpen;

  /// Orders each rider delivered today.
  final int today;

  /// A rider whose count was never answered, and that count.
  String? unsaved;
  ({List<CountLine> lines, int counted})? kept;

  /// The rows have said since that it was booked.
  RiderTakenView? booked;

  /// What the screens asked the server for, in order.
  final sent = <String>[];

  /// Set: the next live act fails with it.
  MadarError? refuse;

  /// Runs as the act is refused: another till was faster.
  void Function()? meanwhile;

  /// Held open until completed: the act is still out.
  Completer<void>? hold;

  /// Every kitchen paper asked for: `order:auto:reprint`.
  final kitchen = <String>[];
  final slips = <String>[];

  String word(String key) => coreWord(key, arabic: arabic);

  List<DeliveryOrderView> _with(String rider) => [
    for (final o in orders)
      if (o.riderId == rider && (o.withRider ?? false)) o,
  ];

  static const List<CountMethod> _methods = [cashMethod, instapay, cardMethod];

  bool _takes(String? method) => _methods.any((m) => m.name == method);

  bool _isPart(int? cash, String? method, int total) =>
      cash != null && cash > 0 && cash < total && method != 'Cash';

  int _cash(CountLine l, int total) => switch (l) {
    _ when l.outcome != 'delivered' => 0,
    _ when l.method == 'Cash' => total,
    _ => l.cashMinor ?? 0,
  };

  // ── How a count opens: `door::opens` and `of_this_trip` in madar-delivery,
  //    `rider_count` in the core. The same order, the same answers. ─────────

  int _minutesOut(DeliveryOrderView o) =>
      _now.difference(DateTime.parse(o.outAt!)).inMinutes;

  /// The word of the rider who has it, about this trip.
  DoorWord? _word(DeliveryOrderView o) {
    final said = doors[o.id];
    if (said == null || !(o.withRider ?? false)) return null;
    final known = const {'delivered', 'not_delivered'}.contains(said.outcome);
    final theirs = (said.by ?? o.riderId) == o.riderId;
    return known && theirs && said.ago <= _minutesOut(o) ? said : null;
  }

  CountLine _line(
    DeliveryOrderView o,
    String outcome, {
    String? method,
    int? cash,
  }) => CountLine(
    orderId: o.id,
    outcome: outcome,
    method: method,
    cashMinor: cash,
    prepaid: o.prepaidMethod,
    touched: false,
  );

  String _pays(DeliveryOrderView o) =>
      o.prepaidMethod ?? (_takes(o.paymentHint) ? o.paymentHint! : 'Cash');

  CountLine _asSaid(DeliveryOrderView o) =>
      _line(o, 'delivered', method: _pays(o));

  CountLine _open(DeliveryOrderView o, {required bool unsure}) {
    final said = _word(o);
    if (said == null) {
      return unsure || _minutesOut(o) < 10 ? _line(o, 'still_out') : _asSaid(o);
    }
    if (said.outcome == 'not_delivered') return _line(o, 'back');
    if (o.prepaidMethod != null || !_takes(said.method)) return _asSaid(o);
    return _line(
      o,
      'delivered',
      method: said.method,
      cash: _isPart(said.cash, said.method, o.totalMinor) ? said.cash : null,
    );
  }

  /// `rider_said` in the core: the word where the row does not say it.
  String? _riderSaid(String rider, DeliveryOrderView o, CountLine l) {
    final said = _word(o);
    if (said == null) return null;
    final part = _isPart(said.cash, said.method, o.totalMinor)
        ? said.cash
        : null;
    final asExpected =
        said.outcome == 'delivered' &&
        l.outcome == 'delivered' &&
        l.method == (said.method ?? o.prepaidMethod) &&
        l.method == _pays(o) &&
        l.cashMinor == part;
    if (asExpected) return null;
    final what = switch (said) {
      DoorWord(outcome: 'delivered', :final method?) =>
        part == null || part == l.cashMinor
            ? method
            : word('riders.word_part')
                  .replaceAll('{method}', method)
                  .replaceAll('{amount}', _money(part)),
      DoorWord(outcome: 'delivered') => word('riders.word_paid'),
      DoorWord(reason: 'no_answer' || 'refused' || 'wrong_address') => word(
        'riders.word_${said.reason}',
      ),
      _ => word('riders.word_not_delivered'),
    };
    return word(
      'riders.rider_said',
    ).replaceAll('{name}', rider).replaceAll('{what}', what);
  }

  String _money(int minor) =>
      MadarFormat.money(minor, currency: 'EGP', locale: arabic ? 'ar' : 'en');

  RiderView _rider(String id) {
    final mine = _with(id);
    final said = [for (final o in mine) ?_word(o)];
    CountLine settles(DeliveryOrderView o) =>
        _word(o) == null ? _asSaid(o) : _open(o, unsure: false);
    return RiderView(
      id: id,
      name: people[id] ?? 'Gone',
      phone: '01001234567',
      onList: people.containsKey(id),
      ordersOut: mine.length,
      outSince: mine.isEmpty ? null : _ago(42),
      cashMinor: mine.fold(0, (s, o) => s + _cash(settles(o), o.totalMinor)),
      todayOrders: today,
      todayFeesMinor: today * 2000,
      unsaved: unsaved == id,
      done: said.length,
      comingBack: said.where((w) => w.outcome == 'not_delivered').length,
      app: phones[id],
    );
  }

  RiderCountView? _count(String id, List<CountLine> lines, int? typed) {
    final mine = _with(id);
    if (mine.isEmpty) return null;
    final waiting = unsaved == id ? kept : null;
    final speaks = mine.any((o) => _word(o) != null);
    CountLine draw(DeliveryOrderView o) {
      final l = lines.where((l) => l.orderId == o.id).firstOrNull;
      if (l != null && l.touched != false) return l;
      if (waiting != null) {
        return waiting.lines.where((l) => l.orderId == o.id).firstOrNull ??
            _line(o, 'still_out');
      }
      final out = lines.isNotEmpty && (l == null || l.outcome == 'still_out');
      return _open(o, unsure: speaks || out);
    }

    final rows = [
      for (final o in mine)
        CountRow(line: draw(o), order: o, said: o.paymentHint),
    ];
    Iterable<CountRow> of(String outcome) =>
        rows.where((r) => r.line.outcome == outcome);
    final due = of(
      'delivered',
    ).fold(0, (s, r) => s + _cash(r.line, r.order.totalMinor));
    final counted = typed ?? (lines.isEmpty ? waiting?.counted : null) ?? due;
    final other = <String, int>{};
    for (final r in of('delivered')) {
      final rest = r.order.totalMinor - _cash(r.line, r.order.totalMinor);
      if (rest > 0) other[r.line.method!] = (other[r.line.method] ?? 0) + rest;
    }
    return RiderCountView(
      rider: _rider(id),
      rows: [
        for (final r in rows)
          CountRow(
            line: r.line,
            order: r.order,
            methodLabel: r.line.method,
            said: r.said,
            riderSaid: _riderSaid(people[id] ?? 'Gone', r.order, r.line),
            doorAt: switch (_word(r.order)) {
              final w? => _ago(w.ago),
              null => null,
            },
          ),
      ],
      methods: _methods,
      expectedMinor: due,
      countedMinor: counted,
      shortMinor: counted < due ? due - counted : 0,
      overMinor: counted > due ? counted - due : 0,
      other: [
        for (final e in other.entries)
          CountTotal(label: e.key, amountMinor: e.value),
      ],
      delivered: of('delivered').length,
      back: of('back').length,
      stillOut: of('still_out').length,
      block: !tillOpen
          ? word('queue.need_shift')
          : of('still_out').length == rows.length
          ? word('riders.tap_delivered')
          : null,
    );
  }

  Future<T> _live<T>(String what, T Function() done) async {
    sent.add(what);
    await hold?.future;
    if (refuse case final e?) {
      refuse = null;
      // Answered: nothing waits for an answer any more.
      if (e is MadarError_Server) unsaved = null;
      meanwhile?.call();
      throw e;
    }
    return done();
  }

  void replace(DeliveryOrderView Function(DeliveryOrderView o) change) =>
      orders = [for (final o in orders) change(o)];

  DeliveryOrderView _moved(
    DeliveryOrderView o, {
    required String status,
    String? rider,
  }) => streetOrder(
    o.id,
    status: status,
    channel: o.channel,
    name: o.customerName,
    zone: o.zoneName,
    address: o.address,
    total: o.totalMinor,
    hint: o.paymentHint,
    prepaid: o.prepaidMethod,
    rider: rider ?? o.riderId,
    riderName: rider == null ? o.riderName : people[rider],
    byPhone: o.byPhone ?? false,
    promised: o.promisedReadyAt,
    lines: o.lines,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => 'teller');
    if (can != null) return can;
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #tr:
        return word(a[#key] as String);
      case #trChecked:
        return word(a[#key] as String);
      case #trCount:
        return coreWordCount(a[#key] as String, a[#n] as int, arabic: arabic);
      case #isRtl:
        return arabic;
      case #locale:
        return arabic ? 'ar' : 'en';
      case #currentSession:
        return const SessionSnapshot(
          userId: 'u',
          displayName: 'Sara',
          role: 'teller',
          currencyCode: 'EGP',
          taxRate: 0.14,
          taxInclusive: true,
          serviceChargeRate: 0,
          serviceChargeTaxable: false,
          requireTableForOrders: false,
          online: true,
          permissionsLoaded: true,
        );
      case #appRoute:
        return AppRoute.order;
      case #ownOpenTill:
        return null;
      case #currentTill:
        return Future<TillView?>.value();
      case #refreshConnectivity:
        return Future<bool>.value(true);
      case #isRealtimeSubscribed:
        return true;
      case #clockSkewMinutes:
        return 0;
      case #listOutbox:
        return Future<List<OutboxItemView>>.value(const []);
      case #kitchenRoutingMode:
        return Future<String?>.value();
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #formatElapsedSince:
        return arabic ? '42 د' : '42m';
      case #formatTime:
        return arabic ? '07:25 م' : '07:25 PM';
      case #formatMoney:
        final minor = a[#minor] as int;
        return 'EGP ${(minor / 100).toStringAsFixed(2)}';
      case #listOpenTickets:
        return Future<List<TicketView>>.value(const []);
      case #floorLayout:
        return Future<FloorLayoutView>.value(
          const FloorLayoutView(sections: [], tables: []),
        );
      case #deliverySettings:
        return Future<DeliverySettingsView>.value(
          const DeliverySettingsView(
            inMallEnabled: true,
            inMallOverride: 'auto',
            inMallFeeMinor: 0,
            outsideEnabled: true,
            outsideOverride: 'auto',
            prepTimeMinutes: 15,
          ),
        );
      case #deliveryMethods:
        return _methods;
      case #listDeliveryOrders:
        final wanted = (a[#status] as String).split(',');
        return Future<List<DeliveryOrderView>>.value([
          for (final o in orders)
            if (wanted.contains(o.status)) o,
        ]);
      case #deliveryOrderDetail:
        return Future<DeliveryOrderView>.value(
          orders.firstWhere((o) => o.id == a[#id]),
        );
      case #riders:
        final ids = {
          ...people.keys,
          for (final o in orders)
            if (o.withRider ?? false) o.riderId!,
        };
        return [for (final id in ids) _rider(id)];
      case #phoneOrdersOn:
        return false;
      case #riderCount:
        return _count(
          a[#riderId] as String,
          a[#lines] as List<CountLine>,
          a[#countedMinor] as int?,
        );
      case #sendWithRider:
        final ids = a[#orderIds] as List<String>;
        final rider = a[#riderId] as String;
        return _live('send:$rider:${ids.join('+')}:${a[#fromRider]}', () {
          replace(
            (o) => ids.contains(o.id)
                ? _moved(o, status: 'out_for_delivery', rider: rider)
                : o,
          );
        });
      case #riderTakeCash:
        final rider = a[#riderId] as String;
        final lines = a[#lines] as List<CountLine>;
        final counted = a[#countedMinor] as int;
        final expected = a[#expectedMinor] as int;
        String line(CountLine l) => [
          l.orderId,
          l.outcome,
          ?l.method,
          if (l.cashMinor != null) '${l.cashMinor}',
        ].join('/');
        unsaved = rider;
        kept = (lines: lines, counted: counted);
        return _live('take:$rider:$counted/$expected:${a[#difference]}:'
            '${lines.map(line).join(',')}', () {
          unsaved = null;
          for (final l in lines) {
            replace(
              (o) => o.id != l.orderId || l.outcome == 'still_out'
                  ? o
                  : _moved(
                      o,
                      status: l.outcome == 'back' ? 'ready' : 'delivered',
                    ),
            );
          }
          return RiderTakenView(
            riderName: people[rider]!,
            takenMinor: counted,
            shortMinor: expected - counted,
            warnings: const [],
          );
        });
      case #riderCountBooked:
        final said = booked;
        booked = null;
        return said;
      case #addRider:
        final name = a[#name] as String;
        return _live('add:$name:${a[#phone]}', () {
          people = {...people, 'k': name};
          phones = {...phones, 'k': false};
          return _rider('k');
        });
      case #updateRider:
        return _live('update:${a[#riderId]}:${a[#name]}:${a[#phone]}', () {
          people = {...people, a[#riderId] as String: a[#name] as String};
        });
      case #stopRider:
        return _live('stop:${a[#riderId]}', () {
          people = {...people}..remove(a[#riderId]);
        });
      case #disconnectRiderPhone:
        return _live('disconnect:${a[#riderId]}', () {
          phones = {...phones, a[#riderId] as String: false};
        });
      case #riderLink:
        return _live('link:${a[#riderId]}', () {
          const n = 29;
          return RiderLinkView(
            rows: [
              for (var y = 0; y < n; y++)
                [
                  for (var x = 0; x < n; x++)
                    if ((x * 7 + y * 13 + x * y) % 3 == 0) '#' else '.',
                ].join(),
            ],
            endsAt: '2026-12-25T18:00:00Z',
          );
        });
      case #deliverySetPrepaid:
        return _live('prepaid:${a[#orderId]}:${a[#method]}', () {
          replace(
            (o) => o.id == a[#orderId]
                ? streetOrder(
                    o.id,
                    status: o.status,
                    prepaid: a[#method] as String?,
                  )
                : o,
          );
          return orders.firstWhere((o) => o.id == a[#orderId]);
        });
      case #deliverySetStatus:
        final id = a[#id] as String;
        final status = a[#status] as String;
        return _live('status:$id:$status:${a[#from]}', () {
          replace((o) => o.id == id ? _moved(o, status: status) : o);
          return orders.firstWhere((o) => o.id == id);
        });
      case #deliveryKitchenSlips:
        kitchen.add('${a[#orderId]}:${a[#auto]}:${a[#reprint]}');
        return Future.value([
          CartLineChit(
            chit: const KitchenSlip(at: '', topNotes: [], items: []),
            preview: const [],
            bytes: Uint8List(0),
            target: const ChitPrinterTarget(),
          ),
        ]);
      case #deliverySlip:
        slips.add(a[#orderId] as String);
        return const _Slip();
      case #renderReceipt || #cashDrawerKick:
        if (invocation.memberName == #cashDrawerKick) sent.add('drawer');
        return Future.value(Uint8List(0));
    }
    return null;
  }
}

class _Slip implements ReceiptView {
  const _Slip();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
