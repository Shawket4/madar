// Named stops on the dose dial in the choice-group editor (P3, Sash's
// Turkish-coffee sugar): "Use the standard sugar levels" fills the whole
// form and nothing is written until Save; "Optional" (untouched sells none)
// with the open-above-zero hint, suggested and never forced; the
// organisation's stops editor with the server's checks said first; the
// server's DOSE_STOP_INVALID in words; the list's Optional and stop-count
// marks.
//
// Seed facts: Sweetness (four options that deduct nothing) is on the Turkish
// coffee. No seeded group is a dose: a test makes one.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/groups/group_editor_dialog.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const String amountT = '/modifier-groups/{gid}/amount';

Finder editor() => find.byType(GroupEditorDialog);
Finder inEditor(Finder f) => find.descendant(of: editor(), matching: f);

Finder field(String label) => inEditor(
  find.byWidgetPredicate((w) => w is DashTextField && w.label == label),
);

String valueOf(WidgetTester tester, Finder f) =>
    tester.widget<DashTextField>(f).value;

Finder switchNamed(String label) => inEditor(
  find.byWidgetPredicate((w) => w is DashSwitch && w.semanticLabel == label),
);

Finder stopField(String what, int i) =>
    find.byKey(ValueKey('dose-stops-org-$what-$i'));

Future<void> save(DashHarness h) =>
    h.tap(inEditor(find.widgetWithText(DashButton, 'Save')));

Map<String, Object?> body(MockCall c) => (c.body! as Map).cast();

/// A server where Sweetness is already Sash's sugar dial (0 to 4 tsp in
/// halves, starting at [start]), with [stops] and [optional].
({MockServer server, MockDb db}) sugarServer({
  List<Map<String, Object?>> stops = const [],
  bool optional = false,
  double start = 0,
}) {
  final s = groupsServer();
  s.db[MenuTables.groups].update(sweetnessId, {
    'effect': 'adds',
    'amount': {
      'min': 0.0,
      'max': 4.0,
      'step': 0.5,
      'default': start,
      'decimals': 1,
      'unit': 'tsp',
      'optional': optional,
      'stops': stops,
    },
  });
  return s;
}

Future<DashHarness> openSweetness(
  WidgetTester tester, {
  ({MockServer server, MockDb db})? seeded,
  DashSize size = DashSize.desktop,
  String locale = 'en',
}) => pumpGroups(
  tester,
  path: '$groupsPath?edit=$sweetnessId',
  seeded: seeded,
  size: size,
  locale: locale,
);

void main() {
  testWidgets('DOSE-STOP-001 the standard sugar levels fill the whole form; '
      'Save writes them and the list wears the marks', (tester) async {
    final h = await openSweetness(tester);
    expect(find.byKey(const ValueKey('dose-preset-sugar')), findsNothing);
    await h.tap(switchNamed('Sold as an amount'));
    await h.tap(find.byKey(const ValueKey('dose-preset-sugar')));
    expect(callsTo(h, 'PUT', amountT), isEmpty, reason: 'only Save writes');
    expect(
      (
        valueOf(tester, field('Least')),
        valueOf(tester, field('Most')),
        valueOf(tester, field('Step')),
        valueOf(tester, field('Starts at')),
        valueOf(tester, field('Unit')),
      ),
      ('0.0', '4.0', '0.5', '0.0', 'tsp'),
    );
    expect(tester.widget<DashSwitch>(switchNamed('Optional')).value, isTrue);
    expect(
      [for (var i = 0; i < 4; i++) valueOf(tester, stopField('label', i))],
      ['Sada', 'Ala el-riha', 'Mazboot', 'Ziyada'],
    );
    expect(valueOf(tester, stopField('ar', 2)), 'مظبوط');
    expect(valueOf(tester, stopField('amount', 3)), '2.0');
    // Editable before saving: Ziyada goes up to 2.5.
    await h.enterText(stopField('amount', 3), '2.5');
    await h.shot('groups/dose-stops-editor');
    await save(h);
    expect(body(callsTo(h, 'PUT', amountT).single), {
      'decimals': 1,
      'default': 0.0,
      'max': 4.0,
      'min': 0.0,
      'step': 0.5,
      'unit': 'tsp',
      'optional': true,
      'stops': [
        {'amount': 0.0, 'label': 'Sada', 'label_ar': 'سادة'},
        {'amount': 0.5, 'label': 'Ala el-riha', 'label_ar': 'ع الريحة'},
        {'amount': 1.0, 'label': 'Mazboot', 'label_ar': 'مظبوط'},
        {'amount': 2.5, 'label': 'Ziyada', 'label_ar': 'زيادة'},
      ],
    });
    await h.flushTimers();
    final row = rowOf(sweetnessId);
    expect(
      find.descendant(of: row, matching: find.text('Optional')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text('4 named stops')),
      findsOneWidget,
    );
  });

  testWidgets("DOSE-STOP-002 the server's checks on a stop, said before the "
      'request', (tester) async {
    final h = await openSweetness(tester, seeded: sugarServer());
    await h.tap(find.byKey(const ValueKey('dose-stops-org-add')));
    await h.enterText(stopField('amount', 0), '0.7');
    await save(h);
    expect(find.text("Must be on the dial's step of 0.5."), findsOneWidget);
    expect(find.text('Each stop needs a name.'), findsOneWidget);
    await h.enterText(stopField('label', 0), 'Mazboot');
    await h.enterText(stopField('amount', 0), '4.5');
    expect(find.text('Must be between 0.0 and 4.0.'), findsOneWidget);
    await h.enterText(stopField('amount', 0), '1');
    await h.tap(find.byKey(const ValueKey('dose-stops-org-add')));
    await h.enterText(stopField('label', 1), 'Again');
    await h.enterText(stopField('amount', 1), '1.0');
    expect(find.text('Another stop is on this amount.'), findsOneWidget);
    await save(h);
    expect(callsTo(h, 'PUT', amountT), isEmpty);
    // Removing the second row leaves a list the server takes.
    await h.tap(find.byKey(const ValueKey('dose-stops-org-remove-1')));
    await save(h);
    expect(body(callsTo(h, 'PUT', amountT).single)['stops'], [
      {'amount': 1.0, 'label': 'Mazboot'},
    ]);
    await h.flushTimers();
  });

  testWidgets('DOSE-STOP-003 stored stops open in the editor; an unchanged '
      'rule is not written; removing one is', (tester) async {
    final h = await openSweetness(
      tester,
      seeded: sugarServer(
        optional: true,
        stops: [
          {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1.0},
          {'label': 'Sada', 'amount': 0.0},
        ],
      ),
    );
    expect(
      valueOf(tester, stopField('label', 0)),
      'Sada',
      reason: 'least first',
    );
    expect(valueOf(tester, stopField('amount', 1)), '1.0');
    expect(tester.widget<DashSwitch>(switchNamed('Optional')).value, isTrue);
    await save(h);
    expect(callsTo(h, 'PUT', amountT), isEmpty);
    await h.flushTimers();
  });

  testWidgets('DOSE-STOP-003b removing a stored stop is a change', (
    tester,
  ) async {
    final h = await openSweetness(
      tester,
      seeded: sugarServer(
        stops: [
          {'label': 'Sada', 'amount': 0.0},
          {'label': 'Mazboot', 'amount': 1.0},
        ],
      ),
    );
    await h.tap(find.byKey(const ValueKey('dose-stops-org-remove-0')));
    expect(valueOf(tester, stopField('label', 0)), 'Mazboot');
    await save(h);
    expect(body(callsTo(h, 'PUT', amountT).single)['stops'], [
      {'amount': 1.0, 'label': 'Mazboot'},
    ]);
    await h.flushTimers();
  });

  testWidgets('DOSE-STOP-004 optional opening above zero: the hint, never a '
      'refusal', (tester) async {
    final h = await openSweetness(tester, seeded: sugarServer(start: 1));
    const hint =
        'Start an optional dose at 0: older tills ring the starting amount '
        'when the dial is untouched.';
    expect(find.text(hint), findsNothing);
    await h.tap(switchNamed('Optional'));
    expect(find.text(hint), findsOneWidget);
    await save(h);
    final sent = body(callsTo(h, 'PUT', amountT).single);
    expect((sent['optional'], sent['default']), (true, 1.0));
    await h.flushTimers();
  });

  testWidgets('DOSE-STOP-005 the server refuses the stops: its words, the '
      'dialog stays', (tester) async {
    final s = sugarServer();
    final refused = MockResponse.badRequest(
      'Each stop must be inside the dial\'s range and on its step',
      code: 'DOSE_STOP_INVALID',
    );
    s.server.fail('PUT', amountT, refused);
    final h = await openSweetness(tester, seeded: s);
    await h.tap(find.byKey(const ValueKey('dose-stops-org-add')));
    await h.enterText(stopField('label', 0), 'Mazboot');
    await h.enterText(stopField('amount', 0), '1');
    await save(h);
    final words = h.refusalWords(refused);
    expect(words, startsWith('A named stop must have a name'));
    expect(find.text(words), findsWidgets);
    expect(editor(), findsOneWidget);
    await h.flushTimers();
  });

  testWidgets('DOSE-STOP-006 phone, Arabic: the stops and the preset in its '
      'words', (tester) async {
    final h = await openSweetness(
      tester,
      seeded: sugarServer(
        optional: true,
        stops: [
          {'label': 'Sada', 'label_ar': 'سادة', 'amount': 0.0},
          {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1.0},
        ],
      ),
      size: DashSize.phone,
      locale: 'ar',
    );
    expect(find.text('الكميات المسمّاة'), findsOneWidget);
    expect(find.text('استخدم مستويات السكر المعتادة'), findsOneWidget);
    expect(find.text('Named stops'), findsNothing);
    await h.shot('groups/dose-stops-editor');
  });
}
