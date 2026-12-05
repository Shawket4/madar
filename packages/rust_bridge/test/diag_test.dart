import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'host_library.dart';

/// The diagnostic screen's functions run with NO core started (a crash loop,
/// a failed migration): only the library is loaded here.
void main() {
  final dylib = hostLibrary();
  if (!dylib.existsSync()) {
    test('diagnostics (SKIPPED — dylib not built)', () {
      markTestSkipped(buildItFirst());
    });
    return;
  }

  late Directory store;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await MadarCore.initForTest(dylibPath: dylib.path);
  });

  setUp(() => store = Directory.systemTemp.createTempSync('madar-diag-test'));
  tearDown(() => store.deleteSync(recursive: true));

  test('words come from the core table in either language', () {
    expect(diagTr(locale: 'en', key: 'diag.title'), 'Diagnostics');
    expect(diagTr(locale: 'ar', key: 'diag.title'), 'التشخيص');
  });

  test('unfinished boots are counted until one finishes', () {
    File('${store.path}/madar.db').writeAsStringSync('db');
    for (var before = 0; before <= diagCrashLoop(); before++) {
      expect(diagBootBegin(storeDir: store.path), before);
    }
    expect(
      Directory('${store.path}/diag-preboot').existsSync(),
      isTrue,
      reason: 'kept from before the second boot',
    );
    diagBootFinished(storeDir: store.path);
    expect(diagBootBegin(storeDir: store.path), 0);
  });

  test('a copy is sealed only with the owner keys in the build', () async {
    File('${store.path}/madar.db').writeAsStringSync('db');
    final seal = diagSeal(
      storeDir: store.path,
      workDir: '${store.path}/work',
      capture: 'gesture',
      meta: const DiagMeta(
        app: 'pos',
        appVersion: '0',
        build: '0',
        platform: 'test',
        osVersion: '',
        deviceModel: '',
        installId: '',
      ),
    );
    // RECIPIENTS ships empty until the owner pastes the public keys.
    if (!diagAvailable()) {
      return await expectLater(seal, throwsA(isA<MadarError>()));
    }
    final dump = await seal;
    expect(File(dump.path).lengthSync(), dump.size.toInt());
    expect(dump.sendable, isTrue);
  });
}
