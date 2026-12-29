// The whole cart's kitchen paper from its preview: the kitchen's notes stay with
// the order when it prints, and a second Print is a paper that says REPRINT.

import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

CartKitchenChit _chit(int byte, {String? mark}) => CartKitchenChit(
  slip: KitchenSlip(
    at: '13:05',
    topNotes: const [],
    items: const [],
    tableLabel: '5',
    serviceMode: 'dine_in',
    mark: mark,
  ),
  bytes: Uint8List.fromList([byte]),
  preview: const [],
);

/// The core: once the paper is marked printed, the next one is a reprint.
class _Fake implements MadarBridge {
  bool onPaper = false;
  final List<String> cleared = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #tr:
        return a[#key] as String;
      case #cartMarkKitchenSent:
        onPaper = true;
        return Future<void>.value();
      case #cartKitchenChit:
        expect(a[#tableId], 't5');
        expect(a[#tableLabel], '5');
        expect(a[#dineIn], true);
        return Future<CartKitchenChit>.value(
          onPaper ? _chit(2, mark: 'REPRINT 13:06') : _chit(1),
        );
      case #cartClearAllKitchenNotes || #cartClearLineKitchenNote:
        cleared.add('$invocation');
        return Future<void>.value();
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    return fakeCanInvocation(invocation, () => null);
  }
}

class _Printer extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _Printer(super.bridge);

  bool works = true;
  final List<int> sent = [];

  @override
  PrinterTransport? activeTransport() => _Paper(this);
}

class _Paper implements PrinterTransport {
  _Paper(this.printer);

  final _Printer printer;

  @override
  Future<void> send(Uint8List bytes) async {
    if (!printer.works) throw StateError('no paper');
    printer.sent.addAll(bytes);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fakeCanInvocation(invocation, () => null);
}

void main() {
  test('a second Print says REPRINT, a first that failed does not', () async {
    final bridge = _Fake();
    final printer = _Printer(bridge)..works = false;
    final c = ProviderContainer(
      overrides: [
        bridgeProvider.overrideWithValue(bridge),
        printerServiceProvider.overrideWithValue(printer),
      ],
    );
    addTearDown(c.dispose);
    final open = c.listen(cartChitPreviewProvider, (_, _) {});
    addTearDown(open.close);
    final sheet = c.read(cartChitPreviewProvider.notifier);
    Future<void> press() => sheet.print(_chit(1), tableId: 't5');
    await press();
    printer.works = true;
    await press();
    expect(printer.sent, [1], reason: 'nothing came out the first time');
    await press();
    await press();
    expect(printer.sent, [1, 2, 2]);
    var ended = 0;
    await sheet.print(
      _chit(1),
      tableId: 't5',
      start: () => false,
      end: () => ended++,
    );
    expect(
      (printer.sent.length, ended),
      (3, 0),
      reason: 'the paper before it is still printing',
    );
    expect(bridge.cleared, isEmpty, reason: 'the notes are the order’s');
  });
}
