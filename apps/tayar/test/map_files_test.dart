import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/platform/links.dart';
import 'package:tayar/providers.dart';

import 'map_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<MapFiles?> open(RideCore core, Directory folder) async {
    final box = ProviderContainer(
      overrides: [
        tayarCoreProvider.overrideWithValue(core),
        mapFolderProvider.overrideWith((_) => folder),
      ],
    );
    addTearDown(box.dispose);
    return await box.read(mapFilesProvider.future);
  }

  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tayar map'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('a map says itself which streets it holds', () async {
    final core = RideCore()..mapPath = 'assets/map/demo.pmtiles';
    final map = (await open(core, folder))!;
    expect(map.southWest, (29.958, 30.927));
    expect(map.northEast, (29.986, 30.962));
    expect(map.holds(const (29.97, 30.94)), isTrue);
    expect(map.holds(const (30.05, 31.24)), isFalse);
  });

  test('every letter has a file, also those Plex does not have', () async {
    final core = RideCore()..mapPath = 'assets/map/demo.pmtiles';
    final map = (await open(core, folder))!;
    // A folder with a space in it, as an iPhone's is.
    expect(map.glyphs, startsWith('file:///'));
    expect(map.glyphs, isNot(contains(' ')));
    for (final font in ['Plex-Medium', 'Plex-Bold']) {
      final files = Directory.fromUri(Uri.parse('${map.glyphs}/$font'));
      expect(files.listSync(), hasLength(256));
      final arabic = File('${files.path}/1536-1791.pbf');
      expect(arabic.lengthSync(), greaterThan(100000));
      expect(File('${files.path}/1024-1279.pbf').lengthSync(), 0);
    }
  });

  test('half a file, or something else, is no map', () async {
    final half = File('${folder.path}/half.pmtiles')
      ..writeAsBytesSync(
        File('assets/map/demo.pmtiles').readAsBytesSync().sublist(0, 60),
      );
    final page = File('${folder.path}/page.pmtiles')
      ..writeAsStringSync('<html>${'Sign in to the Wi-Fi ' * 20}</html>');
    for (final path in [half.path, page.path, '${folder.path}/none.pmtiles']) {
      expect(await open(RideCore()..mapPath = path, folder), isNull);
    }
    expect(await open(RideCore(), folder), isNull);
  });

  group('the branch’s map comes by itself', () {
    void kept(void Function(FakeAsync time, RideCore core) what) =>
        fakeAsync((time) {
          final core = RideCore();
          final box = ProviderContainer(
            overrides: [tayarCoreProvider.overrideWithValue(core)],
          )..listen(mapKeeperProvider, (_, _) {});
          what(time, core);
          box.dispose();
        });

    test('at the start, and with every new list', () {
      kept((time, core) {
        time.flushMicrotasks();
        expect(core.mapsAsked, 1);
        core.changed();
        time.flushMicrotasks();
        // The core knows that nothing is new, without asking anybody.
        expect(core.mapsAsked, 2);
      });
    });

    test('not over and over on a bad line: it costs the rider’s data', () {
      kept((time, core) {
        core.signal = false;
        time.flushMicrotasks();
        for (var i = 0; i < 8; i++) {
          core.changed();
          time.elapse(const Duration(seconds: 15));
        }
        expect(core.mapsAsked, 1);
        core.signal = true;
        time.elapse(const Duration(minutes: 2));
        expect(core.mapsAsked, 2);
      });
    });

    test('it goes on when the rider opens the app again', () {
      kept((time, core) {
        core.signal = false;
        time.elapse(const Duration(seconds: 10));
        expect(core.mapsAsked, 1);
        core.signal = true;
        const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ].forEach(
          TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged,
        );
        time.flushMicrotasks();
        expect(core.mapsAsked, 2);
        time.elapse(const Duration(minutes: 5));
        expect(core.mapsAsked, 2, reason: 'it is here now');
      });
    });
  });

  test('links as the phone and the other apps take them', () {
    expect(callLink('01001234567').toString(), 'tel:01001234567');
    for (final (said, abroad) in [
      ('01001234567', '201001234567'),
      ('+201001234567', '201001234567'),
      ('00201001234567', '201001234567'),
      ('201001234567', '201001234567'),
      ('1001234567', '201001234567'),
      ('0100 123 4567', '201001234567'),
      // A landline in 6th of October.
      ('0238371234', '20238371234'),
      // Dubai, as the core writes it, and as a customer does.
      ('00971501234567', '971501234567'),
      ('+971 50 123 4567', '971501234567'),
    ]) {
      expect(whatsAppLink(said, 'x').path, '/$abroad', reason: said);
    }
    final words = whatsAppLink(
      '01001234567',
      'أنا الطيار ومعايا الأوردر & more',
    );
    expect(words.host, 'wa.me');
    expect(
      words.queryParameters['text'],
      'أنا الطيار ومعايا الأوردر & more',
      reason: 'the words arrive whole',
    );
    expect(
      googleWay(29.97, 30.94).queryParameters['travelmode'],
      'two-wheeler',
    );
    expect(
      googleSearch('12 شارع الندى').queryParameters['query'],
      '12 شارع الندى',
    );
  });
}
