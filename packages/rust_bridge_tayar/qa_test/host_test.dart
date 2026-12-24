// The real library, through the real bindings, on this machine. Fakes never see
// a name the bindings got wrong or a record that changed on one side only.
//
//   cd rust-core && cargo build -p madar_frb_tayar
//   cd packages/rust_bridge_tayar && flutter test qa_test \
//     --dart-define=TAYAR_LIB=<target>/debug/libmadar_frb_tayar.so

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_tayar/rust_bridge_tayar.dart';

const _library = String.fromEnvironment('TAYAR_LIB');

void main() {
  late Directory dir;
  late BridgeTayar core;

  setUp(() async {
    expect(File(_library).existsSync(), isTrue, reason: 'TAYAR_LIB: $_library');
    await BridgeTayar.initForTest(_library);
    dir = await Directory.systemTemp.createTemp('tayar-host-');
    core = await BridgeTayar.open(
      dir: dir.path,
      // Nobody listens here.
      baseUrl: 'http://127.0.0.1:9',
      lang: 'en',
      installId: '5b0a7a6e-1b1e-4b7e-9a55-0123456789ab',
      platform: 'android',
      model: 'A test',
      appVersion: '0.1.0',
    );
  });

  tearDown(() => dir.delete(recursive: true));

  test('an evening of the demo', () async {
    expect(core.picture().connected, isFalse);
    core.startDemo();
    var p = core.picture();
    expect((p.connected, p.demo, p.stops.length), (true, true, 5));
    expect((p.shop, p.rider), ('Madar Café · October', 'Karim'));

    final first = p.stops.first;
    expect(first.state, TayarStopState.toDo);
    final before = p.bringMinor;
    await core.say(
      first.id,
      const TayarWord(delivered: false, reason: 'refused'),
    );
    p = core.picture();
    expect(p.bringMinor, before - first.collectMinor);
    final word = p.stops.firstWhere((s) => s.id == first.id).word!;
    expect((word.delivered, word.reasonLabel), (false, 'They refused it'));
    await core.unsay(first.id);
    expect(core.picture().bringMinor, before);

    final road = await core.road(first.id, 0, 0);
    expect(road.points.length, greaterThan(20));
    expect(road.points.last.$1, closeTo(first.lat!, 0.001));
    expect(road.points.last.$2, closeTo(first.lng!, 0.001));

    core.setLang('ar');
    expect(core.lang, 'ar');
    expect(core.tr('tayar.orders.count', {'count': '5'}), '5 أوردرات');
    expect(core.messageFor(first.id, 'location'), contains('لوكيشن'));
    expect(core.restLabel(first.id, 0), isNull);
    expect(core.picture().stops.first.collectLabel, contains('ج.م'));

    await core.leave();
    expect(core.picture().connected, isFalse);
    expect(core.lang, 'ar', reason: 'the language stays');
  });

  test('a refusal is thrown in words', () async {
    final code = 'https://order.example/rider?lang=ar#${'A' * 48}';
    await expectLater(
      core.connect(code),
      throwsA(
        isA<TayarRefusal>()
            .having((r) => r.lost, 'lost', isTrue)
            .having((r) => r.words, 'words', 'No signal. Try again.'),
      ),
    );
    await expectLater(
      core.connect('5449000000996'),
      throwsA(isA<TayarRefusal>().having((r) => r.lost, 'lost', isFalse)),
    );
    expect(await core.refresh(), isFalse);
    expect(await core.fetchMap(), isNull);
  });

  test('a second engine works through the same core', () async {
    final second = await BridgeTayar.open(
      dir: dir.path,
      baseUrl: 'http://127.0.0.1:9',
      lang: 'en',
      installId: 'another',
      platform: 'android',
    );
    core.startDemo();
    expect(second.picture().demo, isTrue);
  });
}
