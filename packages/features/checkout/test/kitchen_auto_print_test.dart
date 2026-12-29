// Kitchen chits after the receipt: the receipt first, then each chit to its
// own printer; a failed receipt still prints them; every failure says so once,
// naming its station (or the till printer); an off rule prints nothing.

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_checkout/feature_checkout.dart' show PrintState;
import 'package:feature_checkout/src/kitchen_auto_print.dart';
import 'package:feature_checkout/src/kitchen_papers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

CartLineChit _chit(String? station, {String? host}) => CartLineChit(
  chit: const KitchenSlip(at: '10:00', topNotes: [], items: []),
  preview: const [],
  bytes: Uint8List.fromList(const [1, 2, 3]),
  target: ChitPrinterTarget(
    stationId: station,
    stationName: station,
    host: host,
    port: host == null ? null : 9100,
  ),
);

/// A cart line the fake core routes to its own station host (`key` = host).
CartLineView _line(String host) => CartLineView(
  dealCutMinor: 0,
  kind: 'item',
  parts: const [],
  key: host,
  itemId: host,
  name: host,
  addons: const [],
  optionals: const [],
  unitPriceMinor: 5000,
  qty: 1,
  lineTotalMinor: 5000,
);

class _Fake implements MadarBridge {
  /// What the core answers to `autoKitchenChits`; when null, one chit per line
  /// asked for, printed at the host the line is named after.
  List<CartLineChit>? chits = [];
  String tillOverride = 'follow';
  final Set<String> failingHosts = {};

  /// The cart as `captureAutoChitCart` reads it.
  List<CartLineView> cart = const [];
  List<CartLineView> unsent = const [];

  /// Everything that reached a printer, in order: `till` or the station host.
  final List<String> log = [];
  int askedForChits = 0;

  /// The sales whose papers were written down, those papers, and the ones the
  /// core was told came out.
  final List<String> kept = [];
  final List<KitchenPaperView> waiting = [];
  final List<String> printed = [];

  /// The cart's own paper was heard of; asked for what it had, by whom.
  bool chitCameOut = false;

  /// The section whose dish is on the cart's paper: its own waits for that one.
  String? onChit;
  final List<String> askedHere = [];

  /// Each `autoKitchenChits` call: the lines' keys, then `reprint` when it
  /// was the Done card's set.
  final List<String> asked = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => null);
    if (can != null) return can;
    final name = invocation.memberName;
    final args = invocation.namedArguments;
    if (name == #tr) {
      return switch (args[#key]) {
        'printing.chit_failed_at' => "The chit for {station} didn't print",
        'printing.chit_failed_till' => "The kitchen chit didn't print",
        final key => key,
      };
    }
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #kitchenChitOverride) return tillOverride;
    if (name == #cartLines) return Future.value(cart);
    if (name == #cartLinesUnsentToKitchen) return Future.value(unsent);
    if (name == #cartNote || name == #cartKitchenNote) {
      return Future<String?>.value();
    }
    if (name == #keepSalePapers) {
      kept.add('${args[#orderId]} ${args[#orderRef]}');
      final lines = args[#unsent] as List<CartLineView>;
      final papers =
          chits ?? [for (final l in lines) _chit(l.key, host: l.key)];
      waiting.addAll([
        for (final (i, chit) in papers.indexed)
          KitchenPaperView(id: '$i', chit: chit),
      ]);
      return Future<void>.value();
    }
    bool waits(KitchenPaperView p) =>
        onChit != null && p.chit.target.stationName == onChit;
    if (name == #cartMarkKitchenSent) {
      chitCameOut = true;
      waiting.removeWhere(waits);
      return Future<void>.value();
    }
    if (name == #kitchenPapersPrintHere) {
      askedHere.add(args[#act] as String);
      final now = waiting.where(waits).toList();
      waiting.removeWhere(waits);
      return now;
    }
    if (name == #kitchenPapersToPrint) {
      final printer = args[#hasPrinter] as bool;
      final now = [
        for (final p in waiting)
          if (!waits(p) && (printer || p.chit.target.host != null)) p,
      ];
      waiting.removeWhere(now.contains);
      return now;
    }
    if (name == #kitchenPaperPrinted) {
      printed.add(args[#id] as String);
      return null;
    }
    if (name == #renderKitchenSlip) return Uint8List(0);
    if (name == #autoKitchenChits) {
      askedForChits++;
      final lines = args[#lines] as List<CartLineView>;
      final reprint = args[#reprint] as bool;
      asked.add(
        [for (final l in lines) l.key, if (reprint) 'reprint'].join(' '),
      );
      return Future.value(
        chits ?? [for (final l in lines) _chit(l.key, host: l.key)],
      );
    }
    if (name == #sendToPrinter) {
      final host = args[#host] as String;
      if (failingHosts.contains(host)) {
        return Future<void>.error(StateError('refused'));
      }
      log.add(host);
      return Future<void>.value();
    }
    return null;
  }
}

class _TillPrinter extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _TillPrinter(super.bridge, this.log, {this.present = true});

  final List<String> log;
  final bool present;

  @override
  PrinterTransport? activeTransport() => present ? _Till(log) : null;
}

/// A till printer that answers when it is told to.
class _SlowPrinter extends _TillPrinter {
  _SlowPrinter(super.bridge, super.log);

  final answer = Completer<void>();

  @override
  PrinterTransport? activeTransport() => _Till(log, answer.future);
}

class _Till implements PrinterTransport {
  _Till(this.log, [this.answer]);

  final List<String> log;
  final Future<void>? answer;

  @override
  Future<void> send(Uint8List bytes) async {
    await answer;
    log.add('till');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fakeCanInvocation(invocation, () => null);
}

const _sale = ReceiptView(
  deals: [],
  localOrderId: 'order-1',
  orderNumber: 7,
  orderRef: 'A-12',
  isVoided: false,
  lines: [],
  paymentLabel: 'Cash',
  subtotalMinor: 15000,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 15000,
  tipMinor: 0,
  amountTenderedMinor: 15000,
  changeMinor: 0,
  isCash: true,
  tellerName: 'Sara',
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-09-10T17:45:00Z',
  payments: [],
  displayNumber: '36B-12',
  serviceChargeWaivedMinor: 0,
  taxInclusive: true,
  taxRate: 0,
);

const _capture = AutoChitCapture(lines: [], dineIn: false);

void main() {
  test('the chits print after the receipt, each to its own printer', () async {
    final bridge = _Fake()
      ..chits = [_chit('Grill', host: '10.0.0.5'), _chit(null)];
    final printer = _TillPrinter(bridge, bridge.log);
    final receipt = Completer<PrintState>();
    final done = runAutoKitchenChits(
      bridge: bridge,
      printer: printer,
      sale: _sale,
      capture: _capture,
      receiptJob: receipt.future,
      onFailure: (_) => fail('nothing failed'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(bridge.kept, [
      'order-1 A-12',
    ], reason: 'written down before the receipt: an app closed now loses none');
    expect(bridge.log, isEmpty);
    receipt.complete(PrintState.printed);
    final built = await done;
    expect(built, hasLength(2));
    expect(bridge.log, ['10.0.0.5', 'till']);
    expect(bridge.printed, ['0', '1']);
  });

  test('a failed receipt still prints the chits', () async {
    final bridge = _Fake()..chits = [_chit('Grill', host: '10.0.0.5')];
    final built = await runAutoKitchenChits(
      bridge: bridge,
      printer: _TillPrinter(bridge, bridge.log),
      sale: _sale,
      capture: _capture,
      receiptJob: Future.value(PrintState.failed),
      onFailure: (_) => fail('nothing failed'),
    );
    expect(built, hasLength(1));
    expect(bridge.log, ['10.0.0.5']);
  });

  test('no receipt: the chits print at once', () async {
    final bridge = _Fake()..chits = [_chit(null)];
    final built = await runAutoKitchenChits(
      bridge: bridge,
      printer: _TillPrinter(bridge, bridge.log),
      sale: _sale,
      capture: _capture,
      onFailure: (_) => fail('nothing failed'),
    );
    expect(built, hasLength(1));
    expect(bridge.log, ['till']);
  });

  test('each failure is said once, naming its station', () async {
    final bridge = _Fake()
      ..chits = [
        _chit('Grill', host: '10.0.0.5'),
        _chit('Bar', host: '10.0.0.6'),
        _chit(null),
      ]
      ..failingHosts.addAll(['10.0.0.5']);
    final said = <String>[];
    final built = await runAutoKitchenChits(
      bridge: bridge,
      // No till printer: the till chit fails too.
      printer: _TillPrinter(bridge, bridge.log, present: false),
      sale: _sale,
      capture: _capture,
      receiptJob: Future.value(PrintState.printed),
      onFailure: said.add,
    );
    expect(built, hasLength(3), reason: 'the Done card can resend them');
    expect(bridge.log, ['10.0.0.6'], reason: 'the Bar still printed');
    expect(said, ["The chit for Grill didn't print"]);
    expect(bridge.printed, ['1']);
    expect(
      bridge.waiting,
      hasLength(1),
      reason: 'the till one waits: the notice names it',
    );
  });

  test('a rule that is off prints nothing and says nothing', () async {
    final bridge = _Fake();
    final built = await runAutoKitchenChits(
      bridge: bridge,
      printer: _TillPrinter(bridge, bridge.log),
      sale: _sale,
      capture: _capture,
      receiptJob: Future.value(PrintState.printed),
      onFailure: (_) => fail('nothing to fail'),
    );
    expect(built, isEmpty);
    expect(bridge.log, isEmpty);
  });

  // "Send to kitchen" before Charge (madar #21): the chits that print by
  // themselves leave out what the kitchen already had, but the Done card's
  // Kitchen reprint (a deliberate tap for a lost or smudged chit) prints
  // every kitchen line of the sale, headed as a reprint.
  test(
    'the chits at Charge skip sent lines; the reprint has them all',
    () async {
      final bridge = _Fake()..chits = null;
      final burger = _line('10.0.0.5');
      final fries = _line('10.0.0.6');
      final capture = AutoChitCapture(
        lines: [burger, fries],
        unsent: [fries],
        dineIn: false,
      );
      final reprint = await runAutoKitchenChits(
        bridge: bridge,
        printer: _TillPrinter(bridge, bridge.log),
        sale: _sale,
        capture: capture,
        receiptJob: Future.value(PrintState.printed),
        onFailure: (_) => fail('nothing failed'),
      );
      expect(bridge.log, ['10.0.0.6'], reason: 'only the line not sent prints');
      expect(bridge.asked, ['10.0.0.5 10.0.0.6 reprint']);
      expect(
        [for (final c in reprint) c.target.host],
        ['10.0.0.5', '10.0.0.6'],
        reason: 'the Done card reprints every kitchen line',
      );

      // The Done card's tap sends those, each to its own printer.
      bridge.log.clear();
      await printKitchenChits(
        bridge,
        _TillPrinter(bridge, bridge.log),
        reprint,
        onFailure: (_) => fail('nothing failed'),
      );
      expect(bridge.log, ['10.0.0.5', '10.0.0.6']);
    },
  );

  test(
    'everything sent: nothing prints by itself, the Done card still can',
    () async {
      final bridge = _Fake()..chits = null;
      final burger = _line('10.0.0.5');
      final reprint = await runAutoKitchenChits(
        bridge: bridge,
        printer: _TillPrinter(bridge, bridge.log),
        sale: _sale,
        capture: AutoChitCapture(
          lines: [burger],
          unsent: const [],
          dineIn: false,
        ),
        onFailure: (_) => fail('nothing failed'),
      );
      expect(bridge.log, isEmpty, reason: 'the kitchen had it all');
      expect(bridge.asked, ['10.0.0.5 reprint']);
      expect(reprint, hasLength(1), reason: 'the Kitchen reprint is offered');
    },
  );

  test('the capture keeps every line and the ones not sent yet', () async {
    final burger = _line('10.0.0.5');
    final fries = _line('10.0.0.6');
    final bridge = _Fake()
      ..cart = [burger, fries]
      ..unsent = [fries];
    final capture = await captureAutoChitCart(
      bridge,
      tableId: null,
      dineIn: false,
    );
    expect([for (final l in capture!.lines) l.key], ['10.0.0.5', '10.0.0.6']);
    expect([for (final l in capture.unsentLines) l.key], ['10.0.0.6']);
    expect(
      [
        for (final l in const AutoChitCapture(
          lines: [],
          dineIn: false,
        ).unsentLines)
          l.key,
      ],
      isEmpty,
      reason: 'never sent: the unsent lines are all of them',
    );
  });

  // Charged while the cart's own paper was still at the printer: a dish added
  // since goes to its section's printer at once.
  for (final comesOut in [true, false]) {
    test('a sale waits for its cart’s paper: comes out $comesOut', () async {
      final bridge = _Fake()
        ..onChit = 'Grill'
        ..chits = [
          _chit('Grill', host: '10.0.0.5'),
          _chit('Bar', host: '10.0.0.6'),
        ];
      final slow = _SlowPrinter(bridge, bridge.log);
      final chit = CartKitchenChit(
        slip: const KitchenSlip(at: '10:00', topNotes: [], items: []),
        bytes: Uint8List.fromList(const [9]),
        preview: const [],
      );
      final paper = printCartToKitchen(bridge, slow, () async => chit);
      final done = runAutoKitchenChits(
        bridge: bridge,
        printer: _TillPrinter(bridge, bridge.log),
        sale: _sale,
        capture: _capture,
        receiptJob: Future.value(PrintState.printed),
        onFailure: (_) => fail('nothing failed'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(bridge.log, ['10.0.0.6'], reason: 'the grill’s waits');
      if (comesOut) {
        slow.answer.complete();
      } else {
        slow.answer.completeError(StateError('no paper'));
      }
      expect(await paper, comesOut ? PrintState.printed : PrintState.failed);
      await done;
      expect(bridge.chitCameOut, comesOut);
      expect(bridge.log, ['10.0.0.6', if (comesOut) 'till' else '10.0.0.5']);
      expect(bridge.askedHere, [if (comesOut) kUnsentChit else kFailedChit]);
      // Said once: the next order is no reprint.
      bridge.waiting.add(KitchenPaperView(id: '9', chit: _chit(null)));
      await printOwnKitchenPapers(bridge, _TillPrinter(bridge, bridge.log));
      expect(bridge.askedHere.last, kUnsentChit);
      expect(bridge.printed.last, '9');
    });
  }

  test('this till set to Never captures nothing', () async {
    final bridge = _Fake()..tillOverride = 'never';
    final capture = await captureAutoChitCart(
      bridge,
      tableId: null,
      dineIn: false,
    );
    expect(capture, isNull);
  });
}
