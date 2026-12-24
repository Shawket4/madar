// Getting in: one scan, and the ways round a camera or a signal that is not
// there.
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/screens/orders.dart';

import 'fake/fake_tayar.dart';
import 'support.dart';

void main() {
  setUpAll(loadFonts);

  Future<Walk> open(WidgetTester t) async {
    final a = Walk(t, core: FakeTayar(connected: false));
    await a.start();
    return a;
  }

  testWidgets('one look at the code and the orders are there', (t) async {
    final a = await open(t);
    a.show(goodCode);
    await a.frames();
    expect(find.byType(OrdersTab), findsOneWidget);
    expect(a.core.codes, [goodCode]);
    await a.finish();
  });

  testWidgets('a refused code is said once and not tried again while the '
      'camera still sees it; the next code is', (t) async {
    final a = await open(t);
    for (var i = 0; i < 5; i++) {
      a.show('https://a.menu/table/4');
      await a.frames(4);
    }
    expect(a.core.codes, hasLength(1));
    expect(a.say('tayar.err.not_a_code'), findsOneWidget);
    a.show(goodCode);
    await a.frames();
    expect(find.byType(OrdersTab), findsOneWidget);
    await a.finish();
  });

  testWidgets('no signal: the same code again, on a tap', (t) async {
    final a = await open(t);
    a.core.online = false;
    a.show(goodCode);
    await a.frames();
    expect(a.say('tayar.err.no_signal'), findsOneWidget);
    a.core.online = true;
    await a.tapKey('again');
    expect(find.byType(OrdersTab), findsOneWidget);
    await a.finish();
  });

  testWidgets('one code at a time', (t) async {
    final a = await open(t);
    a.core.answers = const Duration(seconds: 1);
    a.show(goodCode);
    await a.frames(4);
    expect(a.say('tayar.scan.connecting'), findsOneWidget);
    a.show('${goodCode}2');
    await a.frames(4);
    expect(a.core.codes, hasLength(1));
    await a.frames(30);
    await a.finish();
  });

  testWidgets('a broken camera: the link that was copied is there already', (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': '$goodCode\n'} : null,
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final a = await open(t);
    await a.tapKey('paste');
    expect(
      t.widget<MadarField>(find.byType(MadarField)).controller.text,
      goodCode,
    );
    await a.tapKey('connect');
    expect(a.core.codes, [goodCode]);
    expect(find.byType(OrdersTab), findsOneWidget);
    expect(find.byType(MadarField), findsNothing);
    await a.finish();
  });

  testWidgets('without a shop: a made-up evening that says so, and a way '
      'out of it', (t) async {
    final a = await open(t);
    await a.tapKey('demo');
    expect(find.byType(OrdersTab), findsOneWidget);
    expect(find.text(a.w('tayar.demo.tag').toUpperCase()), findsOneWidget);
    await a.tapOn(find.byType(MadarAvatar).first);
    expect(a.say('tayar.demo.on'), findsOneWidget);
    await a.tapKey('leave');
    expect(find.byKey(Walk.camera), findsOneWidget);
    await a.finish();
  });
}
