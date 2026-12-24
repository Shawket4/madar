// The salary calculator (TEAM-EMP-070…072) where People uses it: adding a
// person, and their Employment tab.
import 'package:dashboard_admin/src/people/salary_calculator.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'people_support.dart';

/// The calculator's boxes: a month, a day, an hour.
Finder _box(int i) => find
    .descendant(
      of: find.byType(SalaryCalculator),
      matching: find.byType(DashTextInput),
    )
    .at(i);

String _text(WidgetTester tester, int i) => tester
    .widget<EditableText>(
      find.descendant(of: _box(i), matching: find.byType(EditableText)),
    )
    .controller
    .text;

Finder _firstPay(String words) => find.descendant(
  of: find.byType(SalaryCalculator),
  matching: find.text(words),
);

Finder get _anyFirstPay => find.descendant(
  of: find.byType(SalaryCalculator),
  matching: find.textContaining('First pay'),
);

/// Adding someone who uses the staff app alone.
Future<DashHarness> _add(WidgetTester tester, AdminBackend b) async {
  final h = await pumpAdmin(tester, '/people/new', backend: b);
  await h.tap(byKey('use-till'));
  await h.tap(byKey('use-app'));
  expect(find.byType(SalaryCalculator), findsOneWidget);
  return h;
}

void main() {
  testWidgets('TEAM-EMP-070/071 a month fills the day and the hour from the '
      'rules; a day or an hour fills the month; Arabic digits', (tester) async {
    final b = AdminBackend();
    final h = await _add(tester, b);
    expect(
      find.text('From the rules: 26 working days of 12 h a month.'),
      findsOneWidget,
    );
    await h.enterText(_box(0), '9000');
    expect(_text(tester, 1), '346.15');
    expect(_text(tester, 2), '28.85');
    await h.enterText(_box(1), '400');
    expect(_text(tester, 0), '10400');
    expect(_text(tester, 2), '33.33');
    await h.enterText(_box(2), '50');
    expect(_text(tester, 0), '15600');
    await h.enterText(_box(0), '٩٬٠٠٠٫٥٠');
    expect(_text(tester, 1), '346.17');
    await h.enterText(byKey('add-name'), 'Rania Adel');
    await h.enterText(byKey('add-phone'), '01001234567');
    await h.tap(byKey('works-at-${SeedIds.zamalek}'));
    await h.tap(
      find
          .byWidgetPredicate((w) => w is DashButton && w.label == 'Add person')
          .last,
    );
    expect(b.sent(staffRoute, method: 'POST')['base_salary_piastres'], 900050);
    await h.flushTimers();
  });

  testWidgets('no day or hour rate while the rules cannot be read, and it says '
      'so', (tester) async {
    final b = AdminBackend();
    b.server.fail(
      'GET',
      '/staff/attendance/settings',
      MockResponse.error(500, 'down'),
    );
    final h = await _add(tester, b);
    await h.enterText(_box(0), '9000');
    for (final i in [1, 2]) {
      expect(tester.widget<DashTextInput>(_box(i)).enabled, isFalse);
      expect(_text(tester, i), '');
    }
    expect(find.textContaining('From the rules'), findsNothing);
    expect(_anyFirstPay, findsNothing);
    expect(
      find.textContaining("Couldn't load attendance rules"),
      findsOneWidget,
    );
    await h.flushTimers();
  });

  testWidgets('TEAM-EMP-072/TEAM-ALL-012 the first pay: from today, then from '
      'the hire date', (tester) async {
    final h = await _add(tester, AdminBackend());
    await h.enterText(_box(0), '3100');
    expect(
      _firstPay('First pay (from 08 Oct 2026 to 31 Oct 2026): EGP 2,400.00'),
      findsOneWidget,
    );
    await h.tap(byKey('add-hired'));
    await h.tap(find.text('16').hitTestable().last);
    expect(
      _firstPay('First pay (from 16 Oct 2026 to 31 Oct 2026): EGP 1,600.00'),
      findsOneWidget,
    );
  });

  group("a person's Employment names the first pay", () {
    Future<void> open(
      WidgetTester tester, {
      String? hired,
      DateTime? now,
    }) async {
      final b = AdminBackend();
      if (now != null) b.db.clock.set(now);
      if (hired != null) b.employee('adham')['hire_date'] = hired;
      final row = b.employee('adham');
      final id = (row['user_id'] ?? row['id'])! as String;
      await pumpAdmin(tester, person(id, 'employment'), backend: b);
      expect(find.byType(SalaryCalculator), findsOneWidget);
    }

    testWidgets('TEAM-EMP-072 while that period is open', (tester) async {
      await open(tester, hired: '2026-10-01');
      expect(
        _firstPay('First pay (from 01 Oct 2026 to 31 Oct 2026): EGP 7,500.00'),
        findsOneWidget,
      );
    });

    testWidgets('TEAM-EMP-072 not once it is over', (tester) async {
      await open(tester);
      expect(_anyFirstPay, findsNothing);
    });

    testWidgets("FDASH-U6 the shop's day decides: at 00:30 on 1 November in "
        'Cairo October is over, though UTC still reads the 31st', (
      tester,
    ) async {
      await open(
        tester,
        hired: '2026-10-01',
        now: DateTime.utc(2026, 10, 31, 22, 30),
      );
      expect(_anyFirstPay, findsNothing);
    });
  });
}
