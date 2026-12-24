import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'host_library.dart';

/// Host-side bridge regression gate: loads the cargo-built dylib directly
/// (no emulator, no Cargokit) and exercises every bridge mechanism that can
/// run without a backend. Build the dylib first (release only — debug target dirs are huge):
///   cargo build -p madar_frb --release --manifest-path rust-core/Cargo.toml
void main() {
  // Release only: debug rust builds are ~8 GB of target dir on this machine.
  final dylib = hostLibrary();

  if (!dylib.existsSync()) {
    test('bridge smoke (SKIPPED — dylib not built)', () {
      markTestSkipped(buildItFirst());
    });
    return;
  }

  late MadarCore core;
  late Directory tmp;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await MadarCore.initForTest(dylibPath: dylib.path);
    tmp = Directory.systemTemp.createTempSync('madar-frb-test');
    core = await MadarCore.start(
      config: MadarConfig(
        baseUrl: 'http://127.0.0.1:1', // never reached in this suite
        environment: 'dev',
        dbPath: '${tmp.path}/test.db',
        locale: 'en',
      ),
    );
  });

  tearDownAll(() {
    // Best-effort: the core still holds the SQLite file open, and Windows
    // refuses to remove a directory containing an open handle where POSIX
    // happily unlinks it. Every one of these tests had already passed when
    // this threw, so failing the suite on temp-directory housekeeping reports
    // a bug that is not there — and the OS reclaims the directory anyway.
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Left for the OS to sweep.
    }
  });

  test('ffi surface version matches the wrapper contract', () {
    expect(ffiSurfaceVersion(), 6);
    expect(coreVersion(), isNotEmpty);
    expect(greet(name: 'test'), contains('test'));
  });

  test('fresh store routes to device setup', () {
    expect(core.bridge.appRoute(), AppRoute.deviceSetup);
    expect(core.bridge.isAuthenticated(), isFalse);
    expect(core.bridge.currentSession(), isNull);
  });

  test('i18n: tr resolves, locale flips RTL', () {
    final en = core.bridge.tr(key: 'login.sign_in');
    expect(en, isNot('login.sign_in'));
    core.bridge.setLocale(locale: 'ar');
    expect(core.bridge.isRtl(), isTrue);
    expect(core.bridge.tr(key: 'login.sign_in'), isNot(en));
    core.bridge.setLocale(locale: 'en');
    expect(core.bridge.isRtl(), isFalse);
  });

  test('async reads run on the worker pool', () async {
    expect(await core.bridge.pendingOutboxCount(), 0);
    final status = core.bridge.syncStatus();
    expect(status.pendingOutbox, 0);
    expect(status.deadOutbox, 0);
  });

  test('typed errors cross the boundary with localized messages', () async {
    try {
      await core.bridge.openTill(openingCashMinor: 0);
      fail('open_shift must throw while signed out');
    } on MadarError catch (e) {
      expect(
        e,
        anyOf(isA<MadarError_Unauthenticated>(), isA<MadarError_Validation>()),
      );
      expect(core.bridge.humanMessage(e), isNotEmpty);
    }
  });

  test('a refused payment method reads as one clear sentence', () {
    const refused = MadarError.validation(
      field: 'payment_method',
      detail: 'payment method not available here',
    );
    final words = core.bridge.humanMessage(refused);
    expect(words, core.bridge.tr(key: 'err.payment_method_unavailable'));
    expect(words, isNot(contains('payment_method')));
  });

  test('a coded refusal says why, a plain one stays "no permission"', () {
    final b = core.bridge;
    final why = b.tr(key: 'login.wrong_branch');
    expect(
      b.humanMessage(
        MadarError.forbidden(resource: 'PIN_WRONG_BRANCH', action: why),
      ),
      why,
    );
    expect(
      b.humanMessage(
        const MadarError.forbidden(resource: 'orders', action: 'void'),
      ),
      b.tr(key: 'err.not_allowed'),
    );
  });

  test('a network that blocks the server is not "needs a connection"', () {
    final b = core.bridge;
    expect(
      b.humanMessage(
        const MadarError.offline(
          detail:
              'blocked before reaching the Madar server (403 without a Madar answer)',
        ),
      ),
      b.tr(key: 'err.blocked_upstream'),
    );
    expect(
      b.humanMessage(const MadarError.offline(detail: 'connection refused')),
      b.tr(key: 'err.needs_connection'),
    );
    // A member card scanned offline is no sign-in to set up.
    expect(
      b.humanMessage(
        const MadarError.offline(
          detail: 'a points balance can only be looked up online',
        ),
      ),
      b.tr(key: 'err.needs_connection'),
    );
  });

  test('realtime is gated on auth', () async {
    expect(core.startRealtime, throwsA(isA<MadarError_Unauthenticated>()));
  });

  test('cached session restore is empty on a fresh store', () {
    // Session durability is core-owned (session:blob in its SQLite) — a
    // fresh store must restore to signed-out, not error.
    expect(core.bridge.restoreSessionCached(), isNull);
  });

  test('concurrent calls on the opaque handle do not deadlock', () async {
    final results = await Future.wait([
      core.bridge.listMenuItems(),
      core.bridge.cartLines(),
      core.bridge.listDrafts(),
      core.bridge.listCategories(),
    ]);
    expect(results, hasLength(4));
  });

  test('cart round-trip: add, total, clear (pure local)', () async {
    final lines = await core.bridge.cartAdd(
      itemId: 'itm-1',
      name: 'Espresso',
      unitPriceMinor: 4500,
    );
    expect(lines, hasLength(1));
    expect(lines.first.qty, 1);
    final totals = await core.bridge.cartTotals();
    expect(totals.subtotalMinor, 4500);
    await core.bridge.cartClear();
    expect(await core.bridge.cartLines(), isEmpty);
  });
}
