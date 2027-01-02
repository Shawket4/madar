// "Table 5's round has not printed": offered over whatever the app shows, with
// Print here and Not needed; gone when it printed, asked about again when it
// did not. The core decides when; the app never polls.

import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Fake implements MadarBridge {
  _Fake({this.rtl = false});

  final bool rtl;
  List<KitchenPapersDueView> due = const [];
  int? nextMs;
  int asked = 0;
  final List<String> letGo = [];
  final List<String> printed = [];
  final List<String> printedHere = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => null);
    if (can != null) return can;
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #tr:
        return coreWord(a[#key] as String, arabic: rtl);
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #kitchenPapersDue:
        asked++;
        return KitchenPapersNotice(papers: due, nextMs: nextMs);
      case #kitchenPapersLetGo:
        letGo.add(a[#act] as String);
        due = due.where((d) => d.act != a[#act]).toList();
        return true;
      case #kitchenPapersPrintHere:
        printedHere.add(a[#act] as String);
        due = due.where((d) => d.act != a[#act]).toList();
        return [
          KitchenPaperView(
            id: 'p1',
            chit: CartLineChit(
              chit: const KitchenSlip(at: '19:05', topNotes: [], items: []),
              preview: const [],
              bytes: Uint8List(1),
              target: const ChitPrinterTarget(),
            ),
          ),
        ];
      case #kitchenPaperPrinted:
        printed.add(a[#id] as String);
        return null;
    }
    return null;
  }
}

class _Printer extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _Printer(super.bridge);

  bool works = true;

  @override
  PrinterTransport? activeTransport() => _Paper(this);
}

class _Paper implements PrinterTransport {
  _Paper(this.printer);

  final _Printer printer;

  @override
  Future<void> send(Uint8List bytes) async {
    if (!printer.works) throw StateError('no paper');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fakeCanInvocation(invocation, () => null);
}

KitchenPapersDueView _due(String act, String words, {bool canPrint = true}) =>
    KitchenPapersDueView(act: act, words: words, count: 1, canPrint: canPrint);

const _table5 = "Table 5's round has not printed";

Future<_Printer> _pump(
  WidgetTester tester,
  _Fake bridge, {
  Size size = const Size(1194, 834),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final printer = _Printer(bridge);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bridgeProvider.overrideWithValue(bridge),
        printerServiceProvider.overrideWithValue(printer),
      ],
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: Directionality(
          textDirection: bridge.rtl ? TextDirection.rtl : TextDirection.ltr,
          // As the shell places it: over the screens, with no Material above.
          child: const KitchenPapersHost(child: Material(child: _Screen())),
        ),
      ),
    ),
  );
  await tester.pump();
  return printer;
}

/// The screen under the notice, counting how often it is made.
class _Screen extends StatefulWidget {
  const _Screen();

  static int made = 0;

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> {
  @override
  void initState() {
    super.initState();
    _Screen.made++;
  }

  @override
  Widget build(BuildContext context) => const Text('the sale');
}

void main() {
  testWidgets('nothing waits: nothing is said, and nothing is polled', (
    tester,
  ) async {
    final bridge = _Fake();
    await _pump(tester, bridge);
    expect(find.byType(NoticeBanner), findsNothing);
    final asked = bridge.asked;
    await tester.pump(const Duration(minutes: 5));
    expect(bridge.asked, asked);
  });

  testWidgets('a round that did not print is named, and Print here prints it', (
    tester,
  ) async {
    _Screen.made = 0;
    final bridge = _Fake()..nextMs = 4000;
    await _pump(tester, bridge);
    expect(find.byType(NoticeBanner), findsNothing);
    bridge
      ..due = [_due('r1', _table5)]
      ..nextMs = null;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text(_table5), findsOneWidget);
    for (final words in [_table5, 'Print here', 'Not needed']) {
      final drawn = tester.widget<RichText>(
        find.descendant(of: find.text(words), matching: find.byType(RichText)),
      );
      expect(
        drawn.text.style?.decoration ?? TextDecoration.none,
        TextDecoration.none,
        reason: '"$words" is underlined',
      );
    }

    await tester.tap(find.text('Print here'));
    await tester.pumpAndSettle();
    expect(bridge.printedHere, ['r1']);
    expect(bridge.printed, ['p1']);
    expect(find.byType(NoticeBanner), findsNothing);
    expect(_Screen.made, 1, reason: 'the sale under it was never made again');
  });

  testWidgets('a printer that is still off says so; the core offers it again', (
    tester,
  ) async {
    final bridge = _Fake()..due = [_due('r1', _table5)];
    final printer = await _pump(tester, bridge);
    printer.works = false;
    await tester.tap(find.text('Print here'));
    await tester.pump();
    await tester.pump();
    expect(bridge.printed, isEmpty);
    final scope = ProviderScope.containerOf(
      tester.element(find.text('the sale')),
    );
    expect(scope.read(appToastProvider), isNotNull);
    scope
        .read(appToastProvider.notifier)
        .dismiss(scope.read(appToastProvider)!.id);
    await tester.pumpAndSettle();
  });

  testWidgets('not needed: asked no more; the next one is named', (
    tester,
  ) async {
    final bridge = _Fake()
      ..due = [_due('r1', _table5), _due('r2', 'Order 7 has not printed')];
    await _pump(tester, bridge);
    expect(find.byType(NoticeBanner), findsOneWidget, reason: 'one at a time');
    await tester.tap(find.text('Not needed'));
    await tester.pump();
    expect(bridge.letGo, ['r1']);
    expect(find.text('Order 7 has not printed'), findsOneWidget);
  });

  testWidgets('a device that cannot print it does not offer to', (
    tester,
  ) async {
    final bridge = _Fake()..due = [_due('s1', _table5, canPrint: false)];
    await _pump(tester, bridge);
    expect(find.text(_table5), findsOneWidget);
    expect(find.text('Print here'), findsNothing);
    expect(find.text('Not needed'), findsOneWidget);
  });

  for (final rtl in [false, true]) {
    testWidgets('it fits a phone${rtl ? ' in Arabic' : ''}', (tester) async {
      final bridge = _Fake(rtl: rtl)
        ..due = [
          _due(
            'r1',
            coreWord(
              'kitchen.cancel_not_printed_table',
              arabic: rtl,
            ).replaceAll('{table}', '12'),
          ),
        ];
      await _pump(tester, bridge, size: const Size(360, 640));
      expect(tester.takeException(), isNull);
      final words = tester.getSize(
        find
            .descendant(
              of: find.byType(NoticeBanner),
              matching: find.byType(Text),
            )
            .first,
      );
      expect(words.width, greaterThan(150), reason: 'the sentence is readable');
      await expectLater(
        find.text(coreWord('kitchen.print_here', arabic: rtl)).hitTestable(),
        findsOneWidget,
      );
    });
  }
}
