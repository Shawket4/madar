// The accounting pages against the accounting mock: the journal and its
// sheet, the capability gates, the trial balance, profit and loss, the
// balance sheet's earnings lines, and one page in Arabic.
import 'package:dashboard_accounting/src/journal/journal_page.dart';
import 'package:dashboard_accounting/src/shared/accounting_data.dart';
import 'package:dashboard_accounting/src/shared/accounting_format.dart';
import 'package:dashboard_accounting/src/statements/statements_page.dart';
import 'package:dashboard_api/mock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'caps_support.dart';
import 'support.dart';

Finder byKey(String key) => find.byKey(ValueKey(key));

String textIn(WidgetTester tester, Finder within) => tester
    .widgetList<Text>(find.descendant(of: within, matching: find.byType(Text)))
    .map((t) => t.data ?? '')
    .join('|');

void main() {
  final rentOnly = [
    journalQueryProvider.overrideWith(() => Cell<String>(() => 'October rent')),
  ];

  test('previousPeriod is the same length, ending the day before', () {
    final p = previousPeriod('2026-10-01', '2026-10-31');
    expect(p.to, '2026-09-30');
    expect(p.from, '2026-08-31');
    expect(addDays('2026-03-01', -1), '2026-02-28');
  });

  testWidgets('the journal lists entries and the sheet totals balance', (
    tester,
  ) async {
    final h = await pumpAccounting(tester, overrides: rentOnly);
    expect(find.text('October rent'), findsWidgets);
    expect(h.server.callsTo('/accounting/orgs/{org_id}/entries'), isNotEmpty);
    await h.tap(find.text('JE-16').first);
    final debit = textIn(tester, byKey('entry-total-debit'));
    final credit = textIn(tester, byKey('entry-total-credit'));
    expect(debit.split('|').last, credit.split('|').last);
    expect(byKey('entry-balanced'), findsOneWidget);
    expect(byKey('entry-reverse'), findsOneWidget);
  });

  testWidgets('Reverse needs accounting.entries.post', (tester) async {
    final s = accountingServer();
    grantWithout(s.server, Persona.owner, {'accounting.entries.post'});
    final h = await pumpAccounting(
      tester,
      server: s.server,
      db: s.db,
      overrides: rentOnly,
    );
    await h.tap(find.text('JE-16').first);
    expect(byKey('entry-reverse'), findsNothing);
    expect(byKey('entry-balanced'), findsOneWidget);
  });

  testWidgets('New entry needs accounting.entries.create', (tester) async {
    final s = accountingServer();
    grantWithout(s.server, Persona.owner, {'accounting.entries.create'});
    await pumpAccounting(tester, server: s.server, db: s.db);
    expect(byKey('journal-new-entry'), findsNothing);
  });

  testWidgets('the trial balance balances', (tester) async {
    await pumpAccounting(tester, path: '/accounting/statements');
    expect(byKey('tb-totals'), findsOneWidget);
    expect(byKey('tb-balanced'), findsOneWidget);
    expect(byKey('tb-unbalanced'), findsNothing);
    expect(byKey('posted-through'), findsOneWidget);
  });

  testWidgets('profit and loss shows a negative net profit', (tester) async {
    // 4 Oct: a day of sales and the month's rent.
    final h = await pumpAccounting(
      tester,
      path: '/accounting/statements',
      overrides: [
        statementFromProvider.overrideWith(
          () => Cell<String?>(() => '2026-10-04'),
        ),
        statementToProvider.overrideWith(
          () => Cell<String?>(() => '2026-10-04'),
        ),
      ],
    );
    await h.tap(find.text('Profit and loss'));
    final net = byKey('pl-netProfit');
    expect(net, findsOneWidget);
    expect(RegExp('[-\u2212]').hasMatch(textIn(tester, net)), isTrue);
  });

  testWidgets('the balance sheet shows the earnings lines once, and balances', (
    tester,
  ) async {
    final h = await pumpAccounting(tester, path: '/accounting/statements');
    await h.tap(find.text('Balance sheet'));
    expect(byKey('bs-current-earnings'), findsOneWidget);
    expect(byKey('bs-prior-earnings'), findsOneWidget);
    expect(find.text('Current year earnings'), findsOneWidget);
    expect(find.text('Prior years earnings'), findsOneWidget);
    expect(byKey('bs-balanced'), findsOneWidget);
  });

  testWidgets('the journal reads right to left in Arabic', (tester) async {
    await pumpAccounting(tester, locale: 'ar');
    expect(find.text('قيود اليومية'), findsWidgets);
    final dir = Directionality.of(tester.element(byKey('journal-table')));
    expect(dir, TextDirection.rtl);
  });
}
