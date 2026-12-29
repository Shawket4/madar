// The papers the core wrote down for a round are printed by the device that
// sent it, each once. A fired round's automatic chits go to each dish's station printer, else the
// till's own (sweep 2026-12, TILL-U2; owner, 2026-12-12). They used to go to
// the till printer for every dish, and nowhere when the till had none.

import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

CartLineChit _chit(String? host, int byte) => CartLineChit(
  // The slip carries its marker in `at`, so the fake can render it again.
  chit: KitchenSlip(
    at: '$byte',
    topNotes: const ['Allergy: nuts'],
    items: const [],
  ),
  preview: const [],
  bytes: Uint8List.fromList([byte]),
  target: ChitPrinterTarget(host: host, port: host == null ? null : 9100),
);

class _Fake implements MadarBridge {
  /// What the core routes each dish of the line to.
  List<CartLineChit> chits = [_chit('10.0.0.50', 1), _chit(null, 2)];
  bool hadPrinter = false;
  final List<(String, List<int>)> sentToStation = [];

  /// The papers the core was told came out, by their place in [chits].
  final List<String> printed = [];

  /// The notes on each slip drawn again for another printer.
  final List<List<String>> renderedNotes = [];

  /// Station printers that are off.
  Set<String> down = {};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => null);
    if (can != null) return can;
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr) return coreWord(a[#key] as String);
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #kitchenPapersPrintHere) return <KitchenPaperView>[];
    if (name == #kitchenPapersToPrint) {
      hadPrinter = a[#hasPrinter] as bool;
      final now = [
        for (final (i, chit) in chits.indexed)
          if (hadPrinter || chit.target.host != null)
            KitchenPaperView(id: '$i', chit: chit),
      ];
      chits = [];
      return now;
    }
    if (name == #kitchenPaperPrinted) {
      printed.add(a[#id] as String);
      return null;
    }
    if (name == #renderKitchenSlip) {
      renderedNotes.add((a[#slip] as KitchenSlip).topNotes);
      return Uint8List.fromList([int.parse((a[#slip] as KitchenSlip).at)]);
    }
    if (name == #sendToPrinter) {
      final host = a[#host] as String;
      if (down.contains(host)) {
        return Future<void>.error(const MadarError.offline(detail: 'no route'));
      }
      sentToStation.add((host, (a[#bytes] as Uint8List).toList()));
      return Future<void>.value();
    }
    return null;
  }
}

class _TillPrinter extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _TillPrinter(super.bridge, {this.present = true});

  final bool present;
  final List<List<int>> sent = [];

  @override
  PrinterTransport? activeTransport() => present ? _Record(sent) : null;
}

class _Record implements PrinterTransport {
  _Record(this.sent);

  final List<List<int>> sent;

  @override
  Future<void> send(Uint8List bytes) async => sent.add(bytes.toList());

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fakeCanInvocation(invocation, () => null);
}

ProviderContainer _container(_Fake bridge, _TillPrinter printer) {
  final c = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(bridge),
      printerServiceProvider.overrideWithValue(printer),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('each dish goes to its station printer, the rest to the till', () async {
    final bridge = _Fake();
    final till = _TillPrinter(bridge);
    final c = _container(bridge, till);
    await c.read(orderProvider.notifier).printKitchenWork();
    expect(bridge.sentToStation.map((s) => s.$1), ['10.0.0.50']);
    expect(bridge.sentToStation.single.$2, [1]);
    expect(till.sent, [
      [2],
    ]);
    expect(bridge.printed, ['0', '1'], reason: 'the core hears each came out');
    await c.read(orderProvider.notifier).printKitchenWork();
    expect(till.sent, hasLength(1), reason: 'asked again, nothing twice');
  });

  // It stays the core's to offer, twenty seconds later.
  test('a paper that printed nowhere is not called printed', () async {
    final bridge = _Fake()..down = {'10.0.0.50'};
    final c = _container(bridge, _TillPrinter(bridge, present: false));
    await c.read(orderProvider.notifier).printKitchenWork();
    expect(bridge.hadPrinter, isFalse);
    expect(bridge.printed, isEmpty);
    expect(c.read(appToastProvider), isNotNull);
  });

  test('a station printer still prints when the till has none', () async {
    final bridge = _Fake();
    final till = _TillPrinter(bridge, present: false);
    final c = _container(bridge, till);
    await c.read(orderProvider.notifier).printKitchenWork();
    expect(bridge.sentToStation.map((s) => s.$1), ['10.0.0.50']);
    expect(till.sent, isEmpty);
  });

  // Review S12: one station printer that is off must not stop the round.
  test(
    'a station printer that is off: its dish goes to the till, the rest go on',
    () async {
      final bridge = _Fake()
        ..chits = [_chit('10.0.0.50', 1), _chit('10.0.0.51', 2), _chit(null, 3)]
        ..down = {'10.0.0.50'};
      final till = _TillPrinter(bridge);
      final c = _container(bridge, till);
      await c.read(orderProvider.notifier).printKitchenWork();
      expect(bridge.sentToStation.map((s) => s.$1), [
        '10.0.0.51',
      ], reason: 'the bar printer still gets its dish');
      expect(till.sent, [
        [1],
        [3],
      ], reason: 'the grill dishes fall back to the till printer');
      expect(bridge.renderedNotes, [
        ['Allergy: nuts'],
      ], reason: 'and keep the order notes');
    },
  );
}
