// Kitchen chits after the receipt: the receipt first, then each chit to its
// own printer; a failed receipt still prints them; every failure says so once,
// naming its station (or the till printer); an off rule prints nothing.

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_checkout/feature_checkout.dart' show PrintState;
import 'package:feature_checkout/src/kitchen_auto_print.dart';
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

class _Fake implements MadarBridge {
  /// What the core answers to `autoKitchenChits`.
  List<CartLineChit> chits = [];
  String override = 'follow';
  final Set<String> failingHosts = {};

  /// Everything that reached a printer, in order: `till` or the station host.
  final List<String> log = [];
  int askedForChits = 0;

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
      return const DeviceConfigView(
        reconfiguring: false,
        configured: true,
        receiptStub: true,
        receiptGetMadar: true,
        receiptFooterLocked: false,
      );
    }
    if (name == #kitchenChitOverride) return override;
    if (name == #cartLines) return Future.value(<CartLineView>[]);
    if (name == #cartNote || name == #cartKitchenNote) {
      return Future<String?>.value();
    }
    if (name == #autoKitchenChits) {
      askedForChits++;
      return Future.value(chits);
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

class _Till implements PrinterTransport {
  _Till(this.log);

  final List<String> log;

  @override
  Future<void> send(Uint8List bytes) async => log.add('till');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fakeCanInvocation(invocation, () => null);
}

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
      capture: _capture,
      receiptJob: receipt.future,
      onFailure: (_) => fail('nothing failed'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(bridge.askedForChits, 0, reason: 'the chits wait for the receipt');
    expect(bridge.log, isEmpty);
    receipt.complete(PrintState.printed);
    final built = await done;
    expect(built, hasLength(2));
    expect(bridge.log, ['10.0.0.5', 'till']);
  });

  test('a failed receipt still prints the chits', () async {
    final bridge = _Fake()..chits = [_chit('Grill', host: '10.0.0.5')];
    final built = await runAutoKitchenChits(
      bridge: bridge,
      printer: _TillPrinter(bridge, bridge.log),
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
      capture: _capture,
      onFailure: (_) => fail('nothing failed'),
    );
    expect(built, hasLength(1));
    expect(bridge.log, ['till']);
  });

  test('each failure is said once, naming its station or the till', () async {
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
      capture: _capture,
      receiptJob: Future.value(PrintState.printed),
      onFailure: said.add,
    );
    expect(built, hasLength(3), reason: 'the Done card can resend them');
    expect(bridge.log, ['10.0.0.6'], reason: 'the Bar still printed');
    expect(said, [
      "The chit for Grill didn't print",
      "The kitchen chit didn't print",
    ]);
  });

  test('a rule that is off prints nothing and says nothing', () async {
    final bridge = _Fake();
    final built = await runAutoKitchenChits(
      bridge: bridge,
      printer: _TillPrinter(bridge, bridge.log),
      capture: _capture,
      receiptJob: Future.value(PrintState.printed),
      onFailure: (_) => fail('nothing to fail'),
    );
    expect(built, isEmpty);
    expect(bridge.askedForChits, 1);
    expect(bridge.log, isEmpty);
  });

  test('this till set to Never captures nothing', () async {
    final bridge = _Fake()..override = 'never';
    final capture = await captureAutoChitCart(
      bridge,
      tableId: null,
      dineIn: false,
    );
    expect(capture, isNull);
  });
}
