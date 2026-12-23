// Set-up's dialogs (TEAM-SET-036…038) and the set-up nav leaf (TEAM-ALL-003,
// 004), plus the refresh-failure rule for its one read outside `/staff`
// (TEAM-ALL-022), driven through the real shell on the mock server.
import 'dart:convert';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show DashCommandPalette, DashSidebar;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_team/src/team_setup/import_people_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../menu_support.dart';
import 'setup_support.dart';

/// The open dialog / sheet.
Finder _inSurface(Finder f) =>
    find.descendant(of: find.byType(DashSurface).last, matching: f);

Finder _surfaceText(String s) => _inSurface(find.text(s));

Finder _inSidebar(String s) =>
    find.descendant(of: find.byType(DashSidebar), matching: find.text(s));

List<Map<String, Object?>> _posts(DashHarness h) => [
  for (final c in h.server.callsTo('/staff/employees', method: 'POST'))
    (c.body! as Map).cast<String, Object?>(),
];

String _progress(DashHarness h, int n) =>
    h.t('dawam.setupProgress', args: {'n': n, 'total': 4});

Future<void> _openPalette(WidgetTester tester, DashHarness h) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await h.settle();
}

void main() {
  // ── Step 2's dialogs ─────────────────────────────────────────────────

  testWidgets('TEAM-SET-036 "Add employee" opens the page for a new person', (
    tester,
  ) async {
    final h = await pumpSetup(tester, edit: noActivePeople);
    // Nobody active: the page opens on step 2's empty state.
    expect(byKey('setup-no-people'), findsOneWidget);
    expect(find.text(_progress(h, 3)), findsOneWidget);
    // People's page is the admin area's: not mounted here.
    h.allowUnmatched = true;
    await h.tapKey(const ValueKey('setup-add-employee'));
    expect(h.location.path, '/people/new');
    expect(_posts(h), isEmpty);
  });

  testWidgets('TEAM-SET-037 "Import from a spreadsheet" opens the import '
      'dialog; its creates tick the step', (tester) async {
    final h = await pumpSetup(tester, edit: noActivePeople);
    await h.tapKey(const ValueKey('setup-import-people'));
    expect(find.byType(ImportPeopleDialog), findsOneWidget);
    await h.shot('import-people');
    h.files.fileQueue.add(
      PickedFile(
        name: 'people.csv',
        bytes: utf8.encode(
          'Name,WhatsApp,Branch\r\n'
          'Yara Nabil,01001114444,Maadi\r\n'
          'Sara Lotfy,01001234567,Zamalek\r\n',
        ),
      ),
    );
    await h.tap(_surfaceText(h.t('teamEmployees.chooseFile')));
    await h.tap(_surfaceText('Add 2'));
    expect(
      [for (final p in _posts(h)) p['name']],
      ['Yara Nabil', 'Sara Lotfy'],
    );
    await h.flushTimers();
    await h.tap(_inSurface(find.widgetWithText(DashButton, 'Close')).first);
    expect(find.byType(ImportPeopleDialog), findsNothing);
    expect(find.text(_progress(h, 4)), findsOneWidget);
    expect(
      find.text(h.t('dawam.setupEmployeeCount', count: 2)),
      findsOneWidget,
    );
  });

  testWidgets('TEAM-SET-036 someone added elsewhere ticks the step', (
    tester,
  ) async {
    final h = await pumpSetup(tester, edit: noActivePeople);
    expect(find.text(_progress(h, 3)), findsOneWidget);
    h.db!['employees'].find(SeedIds.employee('ziad'))!['employment_status'] =
        'active';
    // What People says once it saved.
    h.container.read(realtimeBusProvider).invalidate(const ['/staff']);
    await h.settle();
    expect(find.text(_progress(h, 4)), findsOneWidget);
    expect(byKey('setup-complete'), findsOneWidget);
  });

  // ── The nav leaf ─────────────────────────────────────────────────────

  testWidgets('TEAM-ALL-003 the Set-up leaf shows while the checklist is '
      'incomplete and leaves once the last step is done', (tester) async {
    final h = await pumpSetup(tester, edit: rulesNeverSaved);
    expect(_inSidebar(h.t('nav.staffSetup')), findsOneWidget);
    await h.tapKey(const ValueKey('setup-save-rules'));
    await h.flushTimers();
    expect(find.text(_progress(h, 4)), findsOneWidget);
    expect(_inSidebar(h.t('nav.staffSetup')), findsNothing);
    // The page itself stays open on its "all set" panel.
    expect(byKey('setup-complete'), findsOneWidget);
  });

  testWidgets('TEAM-ALL-003 all done: no Set-up leaf', (tester) async {
    final h = await pumpSetup(tester, path: '/staff/attendance');
    expect(_inSidebar(h.t('nav.attendance')), findsOneWidget);
    expect(_inSidebar(h.t('nav.staffSetup')), findsNothing);
  });

  testWidgets('TEAM-ALL-003 refusal: without hr.rules.edit no leaf, and the '
      'sidebar asks for no checklist', (tester) async {
    final s = setupServer(persona: Persona.manager, edit: rulesNeverSaved);
    // Nor the right to view the rules, which the top bar's pay periods read.
    answerAuthz(s.server, [
      for (final c in Persona.manager.capabilities)
        if (c != 'hr.rules.view') c,
    ], owner: false);
    final h = await pumpSetup(
      tester,
      persona: Persona.manager,
      s: s,
      // Records: Now asks for the rules itself (the rules-first banner).
      path: '/staff/attendance?tab=records',
    );
    expect(_inSidebar(h.t('nav.attendance')), findsOneWidget);
    expect(_inSidebar(h.t('nav.staffSetup')), findsNothing);
    expect(h.server.callsTo('/staff/attendance/settings'), isEmpty);
    expect(h.server.callsTo('/staff/work-shifts'), isEmpty);
  });

  testWidgets('TEAM-ALL-004 the command palette offers Set-up only while the '
      'checklist is incomplete', (tester) async {
    Finder inPalette(String s) => find.descendant(
      of: find.byType(DashCommandPalette),
      matching: find.text(s),
    );
    var h = await pumpSetup(tester, edit: rulesNeverSaved);
    await _openPalette(tester, h);
    await h.enterText(find.byType(DashCommandPalette), 'staff/setup');
    expect(inPalette(h.t('nav.staffSetup')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    h = await pumpSetup(tester, path: '/staff/attendance');
    await _openPalette(tester, h);
    await h.enterText(find.byType(DashCommandPalette), 'staff/setup');
    expect(inPalette(h.t('nav.staffSetup')), findsNothing);
  });

  // ── Refresh failures ─────────────────────────────────────────────────

  testWidgets('TEAM-ALL-022 a failed refresh of the branches (outside '
      '/staff) keeps the data and never toasts', (tester) async {
    final h = await pumpSetup(tester);
    final boom = MockResponse.error(500, 'branches unavailable');
    h.server.fail('GET', '/branches', boom);
    await pageRefresh(h);
    expect(byKey('setup-ready'), findsOneWidget);
    expect(find.text(h.refusalWords(boom)), findsNothing);
  });
}
