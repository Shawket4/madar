// A delivery order's paper: the kitchen's chits then the bag's slip, one job
// at a time, and never an error out of it.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

CartLineChit _chit(String host) => CartLineChit(
  chit: const KitchenSlip(at: '', topNotes: [], items: []),
  preview: const [],
  bytes: Uint8List(0),
  target: ChitPrinterTarget(stationName: host, host: host, port: 9100),
);

class _Slip implements ReceiptView {
  const _Slip(this.name);
  final String name;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Bridge implements MadarBridge {
  final log = <String>[];

  /// Held open until completed, so a job can still be printing.
  Completer<void>? hold;
  String? failingHost;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final args = invocation.namedArguments;
    switch (invocation.memberName) {
      case #tr:
        return args[#key];
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #currentSession:
        return null;
      case #sendToPrinter:
        final host = args[#host] as String;
        if (host == failingHost) {
          return Future<void>.error(StateError('refused'));
        }
        log.add(host);
        return hold?.future ?? Future<void>.value();
      case #renderReceipt:
        log.add((args[#receipt] as _Slip).name);
        return Future.value(Uint8List(0));
      case #cashDrawerKick:
        log.add('drawer');
        return Future.value(Uint8List(0));
    }
    return null;
  }
}

class _Printer extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _Printer(super.bridge, {this.present = true});

  final bool present;

  @override
  PrinterTransport? activeTransport() => present ? _Paper() : null;
}

class _Paper implements PrinterTransport {
  @override
  Future<void> send(Uint8List bytes) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('orders accepted in a row print one whole set after another', () async {
    final bridge = _Bridge()..hold = Completer<void>();
    final printer = _Printer(bridge);
    Future<void> print(int n) => printDeliveryPaper(
      bridge,
      printer,
      chits: [_chit('grill-$n'), _chit('bar-$n')],
      slip: _Slip('slip-$n'),
      onFailure: fail,
    );
    final jobs = [print(1), print(2), print(3)];
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(bridge.log, ['grill-1'], reason: 'the rest wait their turn');
    bridge.hold!.complete();
    await Future.wait(jobs);
    expect(bridge.log, [
      for (final n in [1, 2, 3]) ...['grill-$n', 'bar-$n', 'slip-$n'],
    ], reason: 'and the cash drawer stays shut');
  });

  test('a printer that refuses is said, and the rest still print', () async {
    final bridge = _Bridge()..failingHost = 'grill';
    final said = <String>[];
    await printDeliveryPaper(
      bridge,
      _Printer(bridge, present: false),
      chits: [_chit('grill'), _chit('bar')],
      slip: const _Slip('slip'),
      onFailure: said.add,
    );
    expect(bridge.log, ['bar']);
    expect(said, ['printing.chit_failed_at', 'printing.no_printer']);
  });

  test('a toast that throws breaks neither this job nor the next', () async {
    final bridge = _Bridge();
    final printer = _Printer(bridge, present: false);
    await printDeliveryPaper(
      bridge,
      printer,
      slip: const _Slip('slip'),
      onFailure: (_) => throw StateError('gone'),
    );
    await printDeliveryPaper(
      bridge,
      printer,
      chits: [_chit('bar')],
      onFailure: fail,
    );
    expect(bridge.log, ['bar']);
  });
}
