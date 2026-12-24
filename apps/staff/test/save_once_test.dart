// A button pressed again while its first press is still being answered does
// nothing: one bonus, one salary advance, one punch.
import 'dart:async';
import 'dart:io';

import 'package:design_system/design_system.dart';
import 'package:feature_dawam_pay/feature_dawam_pay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madar_staff/main.dart';
import 'package:madar_staff/shell.dart';
import 'package:staff_core/staff_core.dart';

import 'support.dart';

/// Answers two seconds after the press: the save, then the whole picture
/// read again.
class _SlowCore extends FakeCore {
  _SlowCore() : super('e3');

  @override
  Future<String> act(Map<String, dynamic> action) async {
    final answer = await super
        .act(action)
        .then<Object>((v) => v, onError: (Object e) => e);
    await Future<void>.delayed(const Duration(seconds: 2));
    return answer is String ? answer : throw answer;
  }
}

void main() {
  useCoreWords();
  setUpAll(loadFonts);

  /// The owner's phone, on the Manage side.
  Future<_SlowCore> open(WidgetTester t) async {
    t.view.physicalSize = const Size(390, 844) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final core = _SlowCore();
    testContainer = ProviderContainer(
      overrides: [
        dawamBackendProvider.overrideWithValue(core),
        localeProvider.overrideWith(() => LocaleNotifier(initial: 'en')),
      ],
    );
    testContainer.read(localeProvider);
    await testContainer.read(dawamProvider).enter();
    testContainer.read(shellProvider.notifier).toggle();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: testContainer,
        child: const DawamApp(),
      ),
    );
    await frames(t);
    return core;
  }

  BuildContext inApp(WidgetTester t) =>
      t.element(find.byType(MadarShellScaffold));

  Iterable<Map<String, dynamic>> sent(FakeCore core, String action) =>
      core.acts.where((a) => a['action'] == action);

  /// Presses [button] and, a second later, the same spot again.
  Future<void> pressTwice(WidgetTester t, String button) async {
    final at = t.getCenter(find.text(tr(button)).last);
    await t.tapAt(at);
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(at);
    await frames(t, 100);
  }

  testWidgets('Add pressed twice is one bonus', (t) async {
    final core = await open(t);
    unawaited(adjustmentSheet(inApp(t), emp: 'e1'));
    await frames(t);
    await t.enterText(find.byType(EditableText).at(0), '50');
    await t.enterText(find.byType(EditableText).last, 'Eid');
    await frames(t, 4);
    await pressTwice(t, 'staff.add');
    expect(sent(core, 'add_adjustment'), hasLength(1));
    expect(find.text(tr('staff.bonus_or_deduction')), findsNothing);
    await finish(t);
  });

  testWidgets('a refused bonus can be sent again, as it was typed', (t) async {
    final core = await open(t);
    unawaited(adjustmentSheet(inApp(t), emp: 'e1'));
    await frames(t);
    await t.enterText(find.byType(EditableText).at(0), '50');
    await t.enterText(find.byType(EditableText).last, 'Eid');
    await frames(t, 4);
    core.refuse = DawamError('No connection', 'No connection');
    await t.tap(find.text(tr('staff.add')).last);
    await frames(t, 100);
    core.refuse = null;
    await t.tap(find.text(tr('staff.add')).last);
    await frames(t, 100);
    final acts = sent(core, 'add_adjustment').toList();
    expect(acts, hasLength(2));
    expect(acts.first, acts.last);
    await finish(t);
  });

  testWidgets('Record pressed twice is one salary advance', (t) async {
    final core = await open(t);
    unawaited(recordAdvanceSheet(inApp(t), 'e1'));
    await frames(t);
    await t.enterText(find.byType(EditableText).at(0), '500');
    await frames(t, 4);
    await pressTwice(t, 'staff.record');
    expect(sent(core, 'record_advance'), hasLength(1));
    await finish(t);
  });

  testWidgets('Punch pressed twice is one punch', (t) async {
    final core = await open(t);
    final sara = find.text('Sara Ahmed').first;
    await t.ensureVisible(sara);
    await t.tap(sara);
    await frames(t, 30);
    await t.tap(find.text(tr('staff.punch_in')).last);
    await frames(t, 30);
    await t.enterText(find.byType(EditableText).last, 'Phone died');
    await frames(t, 4);
    await pressTwice(t, 'staff.punch');
    expect(sent(core, 'punch_for'), [containsPair('direction', 'in')]);
    await finish(t);
  });

  // `attempt` is what makes a second press wait, so a button that calls the
  // store without it is a button that can save twice.
  test('every save a screen makes goes through attempt()', () {
    final store = File(
      '../../packages/staff_core/lib/src/data.dart',
    ).readAsStringSync();
    final writes =
        {
            for (final method in store.split('\n  Future<').skip(1))
              if (method.contains(RegExp(r'_act(At)?\(')))
                RegExp(r'(\w+)\(').firstMatch(method)![1]!,
          }
          ..removeWhere((name) => name.startsWith('_'))
          // Marks the inbox read when it closes: no button.
          ..remove('readAll');
    expect(writes, containsAll(['clockIn', 'addAdjustment', 'markPaid']));
    final bare = <String>[];
    for (final dir in [
      for (final d in Directory('../../packages/features').listSync())
        if (d.path.contains('dawam_')) Directory('${d.path}/lib'),
      Directory('../../packages/staff_core/lib/src'),
      Directory('lib'),
    ]) {
      for (final f in dir.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart') || f.path.endsWith('/data.dart')) {
          continue;
        }
        final src = f.readAsStringSync();
        final call = RegExp('\\.(${writes.join('|')})\\((?!\\))');
        for (final m in call.allMatches(src)) {
          final before = src.substring(0, m.start).split('\n');
          final near = before.skip(before.length - 8).join('\n');
          // `yes:` and `no:` are run by the approval cards' own attempt().
          if (!RegExp(r'\b(attempt\(|_save\(|yes: |no: )').hasMatch(near)) {
            bare.add('${f.path}:${before.length} ${m[1]}');
          }
        }
      }
    }
    expect(bare, isEmpty);
  });
}
