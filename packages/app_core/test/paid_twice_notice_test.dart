// Money taken twice is said until somebody has tapped it, one entry after
// another, whatever other message comes in between.

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  List<PaidTwiceView> open = const [];

  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #paidTwice => open,
    #tr when i.namedArguments[#key] == 'bill.seen' => 'OK',
    #tr => i.namedArguments[#key],
    _ => super.noSuchMethod(i),
  };
}

class _Connection extends TillConnectionNotifier {
  @override
  TillConnection build() => const TillConnection();

  void counted(int dead, {int pending = 0}) =>
      state = state.copyWith(dead: dead, pending: pending);
}

PaidTwiceView _one(String id, {String? words}) => PaidTwiceView(
  id: id,
  tillId: 't',
  certain: true,
  amountMinor: 17100,
  cashMinor: 17100,
  words: words ?? 'Give $id back',
  short: id,
  who: '',
);

(ProviderContainer, _Connection) _app(_Bridge bridge) {
  final c = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(bridge),
      tillConnectionProvider.overrideWith(_Connection.new),
    ],
  );
  addTearDown(c.dispose);
  c.listen(paidTwiceNoticeProvider, (_, _) {});
  return (c, c.read(tillConnectionProvider.notifier) as _Connection);
}

void main() {
  test('it goes when a manager has settled it', () async {
    final bridge = _Bridge()..open = [_one('a')];
    final (c, connection) = _app(bridge);
    connection.counted(1);
    await pumpEventQueue();
    expect(c.read(paidTwiceNoticeProvider)?.words, 'Give a back');
    bridge.open = const [];
    connection.counted(0);
    await pumpEventQueue();
    expect(c.read(paidTwiceNoticeProvider), isNull);
  });

  test('each entry is said until it is read, and only once', () async {
    final bridge = _Bridge()..open = [_one('a'), _one('b')];
    final (c, connection) = _app(bridge);
    String? id() => c.read(paidTwiceNoticeProvider)?.id;
    final notice = c.read(paidTwiceNoticeProvider.notifier);
    await pumpEventQueue();
    expect(id(), 'a');
    connection.counted(2, pending: 4);
    c.read(appToastProvider.notifier).show('Sale done');
    await pumpEventQueue();
    expect(id(), 'a', reason: 'nobody has tapped it');
    notice.seen('a');
    await pumpEventQueue();
    expect(id(), 'b');
    notice.seen('b');
    await pumpEventQueue();
    connection.counted(2, pending: 5);
    await pumpEventQueue();
    expect(id(), isNull);
  });

  test('a new entry is said though as many are stuck as before', () async {
    final bridge = _Bridge();
    final (c, connection) = _app(bridge);
    connection.counted(1, pending: 1);
    await pumpEventQueue();
    // Another stuck row went as this one came.
    bridge.open = [_one('a')];
    c.read(syncTickProvider.notifier).bump();
    await pumpEventQueue();
    expect(c.read(paidTwiceNoticeProvider)?.id, 'a');
  });

  test('it is said in the language chosen since', () async {
    final bridge = _Bridge()..open = [_one('a')];
    final (c, _) = _app(bridge);
    await pumpEventQueue();
    bridge.open = [_one('a', words: 'Rendez a')];
    c.read(localeGenerationProvider.notifier).bump();
    await pumpEventQueue();
    expect(c.read(paidTwiceNoticeProvider)?.words, 'Rendez a');
  });

  testWidgets('a tap already on its way does not read it', (tester) async {
    final bridge = _Bridge()..open = [_one('a'), _one('b')];
    final c = ProviderContainer(
      overrides: [
        bridgeProvider.overrideWithValue(bridge),
        tillConnectionProvider.overrideWith(_Connection.new),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: MadarTheme.light(),
          builder: (_, child) => PaidTwiceLayer(child: child!),
          home: const Scaffold(body: SizedBox.expand()),
        ),
      ),
    );
    await tester.pump();
    final ok = find.byKey(const ValueKey('paid.twice.ok'));
    Future<void> tap() async {
      await tester.tap(ok);
      await tester.pump(const Duration(milliseconds: 200));
    }

    await tap();
    expect(find.text('Give a back'), findsOneWidget);
    await tester.tap(find.text('Give a back'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Give a back'), findsOneWidget, reason: 'only OK does');
    await tap();
    // The second tap of a double tap.
    await tap();
    expect(find.text('Give b back'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tap();
    expect(ok, findsNothing);
  });

  // Words as long as they get: three ways of paying, in big letters.
  const long =
      'This bill was already paid. Give EGP 1,150.00 back '
      '(Cash 400.00, Card 350.00, Digital Wallet 400.00).';
  const longAr =
      'هذه الفاتورة مدفوعة بالفعل. أعد 1,150.00 ج.م للضيف '
      '(نقدي 400.00، بطاقة 350.00، محفظة إلكترونية 400.00).';
  for (final size in const [
    Size(320, 568),
    Size(360, 640),
    Size(640, 360),
    Size(1194, 834),
  ]) {
    for (final scale in const [1.0, 2.0, 3.1]) {
      for (final (dir, words) in const [
        (TextDirection.ltr, long),
        (TextDirection.rtl, longAr),
      ]) {
        testWidgets('OK is in reach: $size x$scale ${dir.name}', (t) async {
          t.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.view.reset);
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          final c = ProviderContainer(
            overrides: [
              bridgeProvider.overrideWithValue(
                _Bridge()..open = [_one('a', words: words)],
              ),
              tillConnectionProvider.overrideWith(_Connection.new),
            ],
          );
          addTearDown(c.dispose);
          await t.pumpWidget(
            UncontrolledProviderScope(
              container: c,
              child: MaterialApp(
                theme: MadarTheme.light(),
                builder: (_, child) => Directionality(
                  textDirection: dir,
                  child: PaidTwiceLayer(child: child!),
                ),
                home: const Scaffold(body: SizedBox.expand()),
              ),
            ),
          );
          await t.pump();
          await t.pump(const Duration(seconds: 1));
          expect(t.takeException(), isNull);
          final band = t.getRect(find.byKey(const ValueKey('paid.twice')));
          expect(
            band.height,
            lessThanOrEqualTo(size.height / 2),
            reason: 'the app keeps at least half',
          );
          // The last words can be brought into view.
          final text = find.text(words);
          final scroll = find.ancestor(
            of: text,
            matching: find.byType(SingleChildScrollView),
          );
          if (scroll.evaluate().isNotEmpty) {
            await t.drag(scroll, const Offset(0, -9000));
          }
          await t.pump();
          expect(t.getRect(text).bottom, lessThanOrEqualTo(band.bottom));
          final ok = find.byKey(const ValueKey('paid.twice.ok'));
          final r = t.getRect(ok);
          expect(band.contains(r.topLeft), isTrue);
          expect(band.contains(r.bottomRight), isTrue);
          await t.tap(ok);
          await t.pump(const Duration(milliseconds: 200));
          expect(ok, findsNothing);
        });
      }
    }
  }
}
