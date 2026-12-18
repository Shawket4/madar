// Named stops on the dose dial in the choice-group editor (P3, Sash's
// Turkish-coffee sugar): "Use the standard sugar levels" fills the whole
// form and nothing is written until Save; "Optional" (untouched sells none)
// with the open-above-zero hint, suggested and never forced; the
// organisation's stops editor with the server's checks said first; the
// server's DOSE_STOP_INVALID in words; the list's Optional and stop-count
// marks; the unit's Arabic word (optional, always sent, "" clears it); and
// against today's production server, from before named stops (review S1),
// none of those is offered or sent.
//
// Seed facts: Sweetness (four options that deduct nothing) is on the Turkish
// coffee. No seeded group is a dose: a test makes one.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/groups/group_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/mock/dose_mock.dart'
    show registerDoseServerBeforeStops;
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
/// halves, starting at [start]), with [stops], [optional] and the unit's
/// Arabic word [unitAr].
({MockServer server, MockDb db}) sugarServer({
  List<Map<String, Object?>> stops = const [],
  bool optional = false,
  double start = 0,
  String? unitAr,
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
      'unit_ar': ?unitAr,
      'optional': optional,
      'stops': stops,
    },
  });
  return s;
}

/// The rule Sweetness holds now, as the mock stored it.
Map<String, Object?> storedRule(MockDb db) =>
    (db[MenuTables.groups].find(sweetnessId)!['amount']! as Map).cast();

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
        valueOf(tester, field('Unit in Arabic')),
      ),
      ('0.0', '4.0', '0.5', '0.0', 'tsp', 'معلقة'),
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
      'unit_ar': 'معلقة',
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

  group('DOSE-UNIT-AR the unit in Arabic', () {
    testWidgets('DOSE-UNIT-AR-001 beside Unit, empty by default; typed, '
        'Save sends it trimmed and the server keeps it', (tester) async {
      final s = sugarServer();
      final h = await openSweetness(tester, seeded: s);
      expect(field('Unit'), findsOneWidget);
      expect(valueOf(tester, field('Unit in Arabic')), '');
      final f = tester.widget<DashTextField>(field('Unit in Arabic'));
      expect((f.placeholder, f.textDirection), ('معلقة', TextDirection.rtl));
      expect(
        inEditor(
          find.text(
            'Arabic receipts and the Arabic menu read this word. Leave it '
            'empty to use the unit above.',
          ),
        ),
        findsOneWidget,
      );
      await h.enterText(field('Unit in Arabic'), ' معلقة ');
      await save(h);
      expect(body(callsTo(h, 'PUT', amountT).single)['unit_ar'], 'معلقة');
      await h.flushTimers();
      expect(storedRule(s.db)['unit_ar'], 'معلقة');
    });

    testWidgets('DOSE-UNIT-AR-002 a stored word opens in the field; '
        'unchanged, nothing is written', (tester) async {
      final h = await openSweetness(
        tester,
        seeded: sugarServer(unitAr: 'معلقة'),
      );
      expect(valueOf(tester, field('Unit in Arabic')), 'معلقة');
      await save(h);
      expect(callsTo(h, 'PUT', amountT), isEmpty);
      await h.flushTimers();
    });

    testWidgets('DOSE-UNIT-AR-003 cleared, Save sends "" and the server '
        'forgets it (the unit is read in every language again)', (
      tester,
    ) async {
      final s = sugarServer(unitAr: 'معلقة');
      final h = await openSweetness(tester, seeded: s);
      await h.enterText(field('Unit in Arabic'), '');
      await save(h);
      final sent = body(callsTo(h, 'PUT', amountT).single);
      expect((sent['unit'], sent['unit_ar']), ('tsp', ''));
      await h.flushTimers();
      expect(storedRule(s.db).containsKey('unit_ar'), isFalse);
      expect(storedRule(s.db)['unit'], 'tsp');
    });

    testWidgets('DOSE-UNIT-AR-004 over 12 characters: said under the field, '
        'nothing is written', (tester) async {
      final h = await openSweetness(tester, seeded: sugarServer());
      await h.enterText(field('Unit in Arabic'), 'ثلاثة عشر حرف');
      await save(h);
      expect(
        tester.widget<DashTextField>(field('Unit in Arabic')).errorText,
        '12 characters at most.',
      );
      expect(callsTo(h, 'PUT', amountT), isEmpty);
      expect(editor(), findsOneWidget);
    });

    testWidgets('DOSE-UNIT-AR-005 phone, Arabic: its words, and the stops '
        'read the Arabic word', (tester) async {
      final h = await openSweetness(
        tester,
        seeded: sugarServer(
          unitAr: 'معلقة',
          stops: [
            {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1.0},
          ],
        ),
        size: DashSize.phone,
        locale: 'ar',
      );
      expect(valueOf(tester, field('الوحدة بالعربية')), 'معلقة');
      expect(
        inEditor(
          find.text(
            'تظهر هذه الكلمة في الإيصالات والقائمة بالعربية. اتركها فارغة '
            'لاستخدام الوحدة أعلاه.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<DashTextField>(stopField('amount', 0)).label,
        'الكمية (معلقة)',
      );
      await tester.ensureVisible(field('الوحدة بالعربية'));
      await tester.pumpAndSettle();
      await h.shot('groups/dose-unit-ar');
    });

    testWidgets('DOSE-UNIT-AR-006 English: the stops read the unit word', (
      tester,
    ) async {
      await openSweetness(
        tester,
        seeded: sugarServer(
          unitAr: 'معلقة',
          stops: [
            {'label': 'Mazboot', 'amount': 1.0},
          ],
        ),
      );
      expect(
        tester.widget<DashTextField>(stopField('amount', 0)).label,
        'Amount (tsp)',
      );
    });
  });

  group('DOSE-S1 a server from before named stops', () {
    /// Today's production server, with Sweetness already a dose when
    /// [dose] (stored before named stops: none of their fields).
    ({MockServer server, MockDb db}) olderServer({bool dose = true}) {
      final s = groupsServer();
      registerDoseServerBeforeStops(s.server, s.db);
      if (dose) {
        s.db[MenuTables.groups].update(sweetnessId, {
          'effect': 'adds',
          'amount': {
            'min': 0.0,
            'max': 4.0,
            'step': 0.5,
            'default': 0.0,
            'decimals': 1,
            'unit': 'tsp',
          },
        });
      }
      return s;
    }

    void expectNoNamedStops() {
      expect(switchNamed('Optional'), findsNothing);
      expect(field('Unit in Arabic'), findsNothing);
      expect(inEditor(find.text('Named stops')), findsNothing);
      expect(find.byKey(const ValueKey('dose-stops-org-add')), findsNothing);
      expect(find.byKey(const ValueKey('dose-preset-sugar')), findsNothing);
    }

    testWidgets('DOSE-S1-001 a stored dose: its rule shows, none of the new '
        'controls; a change is saved without their fields', (tester) async {
      final s = olderServer();
      final h = await openSweetness(tester, seeded: s);
      expect(valueOf(tester, field('Most')), '4.0');
      expectNoNamedStops();
      await h.enterText(field('Most'), '5');
      await save(h);
      expect(body(callsTo(h, 'PUT', amountT).single), {
        'decimals': 1,
        'default': 0.0,
        'max': 5.0,
        'min': 0.0,
        'step': 0.5,
        'unit': 'tsp',
      });
      await h.expectToast('Changes saved');
      expect(storedRule(s.db)['max'], 5.0);
    });

    testWidgets('DOSE-S1-002 not a dose yet: GET /dose-presets is a 404, so '
        'switched on it offers the rule alone and sends only that', (
      tester,
    ) async {
      final h = await openSweetness(tester, seeded: olderServer(dose: false));
      await h.tap(switchNamed('Sold as an amount'));
      expect(callsTo(h, 'GET', '/dose-presets'), isNotEmpty);
      expect(field('Most'), findsOneWidget);
      expectNoNamedStops();
      await h.enterText(field('Most'), '20');
      await h.enterText(field('Starts at'), '16');
      await h.enterText(field('Unit'), 'g');
      await save(h);
      expect(body(callsTo(h, 'PUT', amountT).single), {
        'decimals': 0,
        'default': 16.0,
        'max': 20.0,
        'min': 0.0,
        'step': 1.0,
        'unit': 'g',
      });
      await h.expectToast('Changes saved');
    });

    testWidgets('DOSE-S1-003 the same new dose on this server: offered once '
        'GET /dose-presets answers', (tester) async {
      final h = await openSweetness(tester);
      await h.tap(switchNamed('Sold as an amount'));
      expect(switchNamed('Optional'), findsOneWidget);
      expect(field('Unit in Arabic'), findsOneWidget);
      expect(find.byKey(const ValueKey('dose-stops-org-add')), findsOneWidget);
      expect(find.byKey(const ValueKey('dose-preset-sugar')), findsOneWidget);
    });
  });

  testWidgets('M0 the sugar preset: only on a new dose or a teaspoon one', (
    tester,
  ) async {
    await openSweetness(tester, seeded: sugarServer());
    expect(find.byKey(const ValueKey('dose-preset-sugar')), findsOneWidget);
  });

  testWidgets('M0 a stored dose in grams has no sugar preset', (tester) async {
    final s = sugarServer();
    s.db[MenuTables.groups].update(sweetnessId, {
      'amount': {...storedRule(s.db), 'unit': 'g'},
    });
    await openSweetness(tester, seeded: s);
    expect(find.byKey(const ValueKey('dose-preset-sugar')), findsNothing);
  });
}
