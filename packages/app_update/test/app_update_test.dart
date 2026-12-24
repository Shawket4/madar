import 'dart:ui' show AppExitResponse;

import 'package:app_update/app_update.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _en = <String, String>{
  'update.title': 'Updates',
  'update.version': 'Version',
  'update.build': 'build',
  'update.check': 'Check for updates',
  'update.ready': 'A new version is ready to install:',
  'update.restart_now': 'Restart now',
  'update.later': 'Later',
  'update.not_now': 'Restart now appears once no sale is open.',
  'update.installs_at_close': 'It installs when you close the app.',
  'update.required_title': 'Update required',
  'update.required_body': 'This version is no longer supported.',
  'update.install_now': 'Install and restart',
  'update.result_reverted': 'The new version did not start.',
  'update.result_blocked': 'Windows blocked the update.',
  'update.result_failed': 'The update could not be installed.',
  'update.dismiss': 'OK',
  'update.beta': 'Beta updates',
};

const _ar = <String, String>{
  'update.title': 'التحديثات',
  'update.version': 'الإصدار',
  'update.build': 'البناء',
  'update.check': 'البحث عن تحديثات',
  'update.ready': 'إصدار جديد جاهز للتثبيت:',
  'update.restart_now': 'إعادة التشغيل الآن',
  'update.later': 'لاحقًا',
  'update.required_title': 'التحديث مطلوب',
  'update.install_now': 'التثبيت وإعادة التشغيل',
};

class FakeEngine implements UpdateEngine {
  FakeEngine(this.current, {this.words = _en});

  UpdateStatus current;
  Map<String, String> words;
  UpdateStatus? onCheck;
  UpdateStatus? onDownload;
  String? applyRefusal;
  bool order = false;
  bool safe = true;
  int checks = 0;
  int downloads = 0;
  final List<bool> applied = [];
  final List<String> lines = [];

  @override
  UpdateStatus status() => current;

  @override
  Future<UpdateStatus> check() async {
    checks++;
    return current = onCheck ?? current;
  }

  @override
  Future<UpdateStatus> download() async {
    downloads++;
    return current = onDownload ?? current;
  }

  @override
  String? apply({required bool restart}) {
    if (applyRefusal != null) return applyRefusal;
    applied.add(restart);
    return null;
  }

  @override
  void ackResult() => current = _status(current.state);

  @override
  UpdateStatus setBeta({required bool beta}) =>
      current = _status(current.state, beta: beta);

  @override
  void log(String line) => lines.add(line);

  @override
  bool orderInProgress() => order;

  @override
  bool safeToRestart() => safe;

  @override
  String t(String key) => words[key] ?? key;
}

UpdateStatus _status(
  String state, {
  bool mandatory = false,
  String? result,
  bool beta = false,
  String notes = 'Faster checkout',
}) => UpdateStatus(
  state: state,
  currentVersion: '0.21.9',
  currentBuild: 30,
  version: state == 'ready' || state == 'available' ? '0.22.0' : null,
  build: state == 'ready' || state == 'available' ? 40 : null,
  notes: state == 'ready' ? notes : '',
  mandatory: mandatory,
  total: 100,
  downloaded: state == 'ready' ? 100 : 0,
  lastResult: result,
  beta: beta,
);

Widget _app(Widget child, {TextDirection dir = TextDirection.ltr}) =>
    MaterialApp(
      theme: MadarTheme.light(),
      home: Directionality(
        textDirection: dir,
        child: Scaffold(body: child),
      ),
    );

void main() {
  group('UpdateController', () {
    testWidgets('an off build checks nothing and arms nothing', (t) async {
      final e = FakeEngine(UpdateStatus.off);
      final c = UpdateController(engine: e)..start();
      await t.pump(const Duration(hours: 7));
      expect(e.checks, 0);
      c.dispose();
    });

    testWidgets('checks soon after launch, then every 6 h, and downloads', (
      t,
    ) async {
      final e = FakeEngine(_status('idle'))
        ..onCheck = _status('available')
        ..onDownload = _status('ready');
      final c = UpdateController(engine: e)..start();
      await t.pump(const Duration(seconds: 19));
      expect(e.checks, 0, reason: 'launch is never held up');
      await t.pump(const Duration(seconds: 2));
      expect(e.checks, 1);
      expect(e.downloads, 1);
      expect(c.status.isReady, isTrue);
      e.onCheck = null;
      await t.pump(const Duration(hours: 6));
      expect(e.checks, 2);
      expect(e.applied, isEmpty, reason: 'never restarts on its own');
      c.dispose();
    });

    testWidgets('restart now hands off and exits; a refusal stays', (t) async {
      var exited = 0;
      final e = FakeEngine(_status('ready'));
      final c = UpdateController(engine: e, exitApp: () async => exited++)
        ..start();
      expect(await c.restartNow(), isNull);
      expect(e.applied, [true]);
      expect(exited, 1);

      final e2 = FakeEngine(_status('ready'))..applyRefusal = 'helper_missing';
      final c2 = UpdateController(engine: e2, exitApp: () async => exited++)
        ..start();
      expect(await c2.restartNow(), 'helper_missing');
      expect(exited, 1, reason: 'the app keeps running');
      expect(c2.applyError, 'helper_missing');
      c.dispose();
      c2.dispose();
    });

    testWidgets('closing the app installs a ready build, once', (t) async {
      final e = FakeEngine(_status('ready'));
      final c = UpdateController(engine: e, exitApp: () async {})..start();
      final r = await t.binding.handleRequestAppExit();
      expect(r, AppExitResponse.exit);
      expect(e.applied, [false], reason: 'at close: verify unseen');
      await t.binding.handleRequestAppExit();
      expect(e.applied, [false]);
      c.dispose();
    });

    testWidgets('closing with nothing ready just closes', (t) async {
      final e = FakeEngine(_status('up_to_date'));
      final c = UpdateController(engine: e)..start();
      expect(await t.binding.handleRequestAppExit(), AppExitResponse.exit);
      expect(e.applied, isEmpty);
      c.dispose();
    });

    test('blocks only for a staged mandatory build with no order', () {
      final e = FakeEngine(_status('ready', mandatory: true));
      final c = UpdateController(engine: e)..start();
      expect(c.shouldBlock, isTrue);
      e.order = true;
      expect(c.shouldBlock, isFalse, reason: 'never mid-order');
      e
        ..order = false
        ..current = _status('downloading', mandatory: true);
      c.refresh();
      expect(c.shouldBlock, isFalse, reason: 'nothing to install yet');
      e.current = _status('ready');
      c.refresh();
      expect(c.shouldBlock, isFalse, reason: 'not mandatory');
      c.dispose();
    });
  });

  group('widgets', () {
    testWidgets('settings show the version and Restart now only when safe', (
      t,
    ) async {
      final e = FakeEngine(_status('ready'));
      final c = UpdateController(engine: e)..start();
      await t.pumpWidget(
        _app(
          SingleChildScrollView(child: UpdateSettingsSection(controller: c)),
        ),
      );
      expect(find.text('Version 0.21.9 · build 30'), findsOneWidget);
      expect(find.text('Restart now'), findsOneWidget);
      e.safe = false;
      c.refresh();
      await t.pumpWidget(
        _app(
          SingleChildScrollView(
            key: const ValueKey('again'),
            child: UpdateSettingsSection(controller: c),
          ),
        ),
      );
      expect(find.text('Restart now'), findsNothing);
      expect(find.textContaining('installs when you close'), findsOneWidget);
      c.dispose();
    });

    testWidgets('an off build shows no settings section', (t) async {
      final c = UpdateController(engine: FakeEngine(UpdateStatus.off))..start();
      await t.pumpWidget(_app(UpdateSettingsSection(controller: c)));
      expect(find.text('Updates'), findsNothing);
      c.dispose();
    });

    testWidgets('the prompt offers Restart now / Later; Later hides it', (
      t,
    ) async {
      final e = FakeEngine(_status('ready'));
      final c = UpdateController(engine: e, exitApp: () async {})..start();
      await t.pumpWidget(
        _app(UpdateOverlay(controller: c, child: const Text('till'))),
      );
      expect(find.byKey(const ValueKey('update-prompt')), findsOneWidget);
      await t.tap(find.text('Later'));
      await t.pump();
      expect(find.byKey(const ValueKey('update-prompt')), findsNothing);
      expect(e.lines, contains('later pressed'));
      c.dispose();
    });

    testWidgets('the mandatory screen waits for the order, then blocks', (
      t,
    ) async {
      final e = FakeEngine(_status('ready', mandatory: true))..order = true;
      final c = UpdateController(engine: e, exitApp: () async {})..start();
      await t.pumpWidget(
        _app(UpdateOverlay(controller: c, child: const Text('till'))),
      );
      expect(find.byKey(const ValueKey('update-mandatory')), findsNothing);
      e.order = false;
      await t.pump(const Duration(seconds: 3));
      expect(find.byKey(const ValueKey('update-mandatory')), findsOneWidget);
      await t.tap(find.text('Install and restart'));
      await t.pump();
      expect(e.applied, [true]);
      c.dispose();
    });

    testWidgets('a required build that could not be installed says why, and '
        'the shop goes on selling', (t) async {
      final screen = find.byKey(const ValueKey('update-mandatory'));
      final blocked = FakeEngine(
        _status('ready', mandatory: true, result: 'blocked'),
      );
      final c = UpdateController(engine: blocked, exitApp: () async {})
        ..start();
      await t.pumpWidget(
        _app(UpdateOverlay(controller: c, child: const Text('till'))),
      );
      expect(find.text('Windows blocked the update.'), findsOneWidget);
      expect(screen, findsNothing);
      // Reading it does not bring the lock back.
      await t.tap(find.text('OK'));
      blocked.current = _status('ready', mandatory: true);
      await t.pump(const Duration(seconds: 3));
      expect(screen, findsNothing);
      c.dispose();

      final refused = FakeEngine(_status('ready', mandatory: true))
        ..applyRefusal = 'helper_start_failed';
      final c2 = UpdateController(engine: refused, exitApp: () async {})
        ..start();
      await t.pumpWidget(
        _app(UpdateOverlay(controller: c2, child: const Text('till'))),
      );
      expect(screen, findsOneWidget);
      await t.tap(find.text('Install and restart'));
      await t.pump(const Duration(seconds: 3));
      expect(screen, findsNothing);
      expect(find.text('The update could not be installed.'), findsOneWidget);
      c2.dispose();
    });

    testWidgets('a card left on screen follows the till, the sale and the '
        'language', (t) async {
      final e = FakeEngine(_status('ready'));
      final c = UpdateController(engine: e, exitApp: () async {})..start();
      await t.pumpWidget(
        _app(UpdateOverlay(controller: c, child: const Text('till'))),
      );
      e.safe = false;
      // Pressed before the card has caught up: nothing.
      await t.tap(find.text('Restart now'));
      await t.pump();
      expect(e.applied, isEmpty);
      expect(find.text('Restart now'), findsNothing);
      e
        ..safe = true
        ..current = _status('ready', notes: 'أسرع');
      await t.pump(const Duration(seconds: 3));
      expect(find.text('Restart now'), findsOneWidget);
      expect(find.text('أسرع'), findsOneWidget);
      e.safe = false;
      await t.pump(const Duration(seconds: 3));
      expect(find.text('Restart now'), findsNothing);
      c.dispose();
    });

    testWidgets('the last result is shown once, then acknowledged', (t) async {
      final e = FakeEngine(_status('idle', result: 'reverted'));
      final c = UpdateController(engine: e)..start();
      await t.pumpWidget(
        _app(UpdateOverlay(controller: c, child: const Text('till'))),
      );
      expect(find.text('The new version did not start.'), findsOneWidget);
      await t.tap(find.text('OK'));
      await t.pump();
      expect(find.text('The new version did not start.'), findsNothing);
      c.dispose();
    });

    testWidgets('Arabic: right to left, the core words', (t) async {
      final e = FakeEngine(_status('ready'), words: _ar);
      final c = UpdateController(engine: e, exitApp: () async {})..start();
      await t.pumpWidget(
        _app(
          UpdateOverlay(controller: c, child: const SizedBox.expand()),
          dir: TextDirection.rtl,
        ),
      );
      expect(find.text('إعادة التشغيل الآن'), findsOneWidget);
      final prompt = t.getRect(find.byKey(const ValueKey('update-prompt')));
      final screen = t.getRect(find.byType(Scaffold));
      expect(
        (prompt.left - screen.left) < (screen.right - prompt.right),
        isTrue,
        reason: 'the corner card sits on the end side: the left in RTL',
      );
      c.dispose();
    });
  });

  group('headless starts', () {
    test('a verify boot starts the core and exits 0', () async {
      final e = FakeEngine(_status('idle'));
      var booted = 0;
      final code = await runHeadlessUpdate([verifyBootArg], () async {
        booted++;
        return e;
      });
      expect((code, booted, e.checks), (0, 1, 0));
    });

    test('the selftest checks, downloads and hands off at close', () async {
      final e = FakeEngine(_status('idle'))
        ..onCheck = _status('available')
        ..onDownload = _status('ready');
      final code = await runHeadlessUpdate([selftestArg], () async => e);
      expect(code, 0);
      expect(e.applied, [false]);
      final r = FakeEngine(_status('idle'))
        ..onCheck = _status('available')
        ..onDownload = _status('ready');
      await runHeadlessUpdate([selftestArg, selftestRestartArg], () async => r);
      expect(r.applied, [true]);
    });

    test('the selftest says why it stopped', () async {
      final none = FakeEngine(_status('idle'))..onCheck = _status('up_to_date');
      expect(await runHeadlessUpdate([selftestArg], () async => none), 3);
      final bad = FakeEngine(_status('idle'))
        ..onCheck = _status('available')
        ..onDownload = _status('error');
      expect(await runHeadlessUpdate([selftestArg], () async => bad), 4);
      expect(
        await runHeadlessUpdate([selftestArg], () => Future.error('no core')),
        6,
      );
      expect(isHeadlessUpdateStart(['--foo']), isFalse);
      expect(isHeadlessUpdateStart([selftestArg]), isTrue);
    });
  });
}
