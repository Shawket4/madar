// The accounting pages against the accounting mock: the journal with its
// filters in the address and the Not posted tab, the entry's panel, the
// ledger, the statements, the chart of accounts, and Arabic.
import 'package:dashboard_accounting/src/shared/accounting_exports.dart';
import 'package:dashboard_accounting/src/shared/accounting_format.dart';
import 'package:dashboard_accounting/src/shared/statement_words.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'caps_support.dart';
import 'support.dart';

Finder byKey(String key) => find.byKey(ValueKey(key));

/// The whole October of the seed, in the top bar.
Future<void> october(DashHarness h) async {
  h.container
      .read(scopeProvider.notifier)
      .setCustomDays(DateTime(2026, 10), DateTime(2026, 10, 8));
  await h.settle();
}

const rent = '/accounting/journal?q=October%20rent';

void main() {
  test('dates: the day before, and a year before', () {
    expect(dayBefore('2026-03-01'), '2026-02-28');
    expect(yearBefore('2026-10-31'), '2025-10-31');
    expect(yearBefore('2028-02-29'), '2027-02-28');
  });

  group('journal', () {
    testWidgets('follows the period; its filters are in the address', (
      tester,
    ) async {
      final h = await pumpAccounting(tester, path: rent);
      await october(h);
      expect(find.text('October rent'), findsWidgets);
      final asked = h.server.callsTo('/accounting/orgs/{org_id}/entries').last;
      expect(asked.query['q']?.single, 'October rent');
      expect(asked.query['from']?.single, '2026-10-01');
      expect(asked.query['to']?.single, '2026-10-08');
      expect(h.location.queryParameters['q'], 'October rent');
    });

    testWidgets('an entry: its lines, one total each side, and Reverse', (
      tester,
    ) async {
      final h = await pumpAccounting(tester, path: rent);
      await october(h);
      await h.tap(find.text('JE-16').first);
      expect(byKey('entry-lines'), findsOneWidget);
      expect(
        find.descendant(
          of: byKey('entry-lines'),
          matching: find.text('EGP 12,000.00'),
        ),
        findsNWidgets(4),
      );
      expect(byKey('entry-reverse'), findsOneWidget);
    });

    testWidgets('on a phone: the debits, then the credits, with no sideways '
        'scroll; the branch under its account', (tester) async {
      final h = await pumpAccounting(tester, size: DashSize.phone);
      await october(h);
      await h.go('/accounting/journal?q=October%20rent');
      await h.tap(find.text('JE-16').first);
      Finder inLines(Finder f) =>
          find.descendant(of: byKey('entry-lines'), matching: f);
      expect(inLines(find.text('Debit')), findsOneWidget);
      expect(inLines(find.text('Credit')), findsOneWidget);
      expect(inLines(find.text('Heliopolis')), findsOneWidget);
      expect(inLines(find.text('EGP 12,000.00')), findsNWidgets(4));
      expect(
        tester.getRect(inLines(find.text('AMOUNT'))).right,
        lessThanOrEqualTo(DashSize.phone.size.width),
      );
    });

    testWidgets('the export asks for what the list shows', (tester) async {
      final h = await pumpAccounting(tester, path: '$rent&kind=manual');
      await october(h);
      await h.exportVia();
      await h.expectToast('Exported 2 rows');
      final asked = h.server
          .callsTo('/accounting/orgs/{org_id}/export/journal')
          .single;
      expect(asked.query['q']?.single, 'October rent');
      expect(asked.query['kind']?.single, 'manual');
      expect(h.exports.built.single.sheets.single.rows, hasLength(2));
    });

    testWidgets('Reverse needs accounting.entries.post', (tester) async {
      final s = accountingServer();
      grantWithout(s.server, Persona.owner, {'accounting.entries.post'});
      final h = await pumpAccounting(
        tester,
        path: rent,
        server: s.server,
        db: s.db,
      );
      await october(h);
      await h.tap(find.text('JE-16').first);
      expect(byKey('entry-lines'), findsOneWidget);
      expect(byKey('entry-reverse'), findsNothing);
    });

    testWidgets('New entry needs accounting.entries.create', (tester) async {
      final s = accountingServer();
      grantWithout(s.server, Persona.owner, {'accounting.entries.create'});
      await pumpAccounting(tester, server: s.server, db: s.db);
      expect(byKey('journal-new-entry'), findsNothing);
    });

    testWidgets('an opening entry balances on the opening-balance account', (
      tester,
    ) async {
      final h = await pumpAccounting(tester);
      await h.tapKey(const ValueKey('journal-new-entry'));
      await h.tapText('Opening balance');
      expect(byKey('entry-fill-balancing'), findsOneWidget);
      await h.enterText(
        find.descendant(
          of: byKey('line-debit-0'),
          matching: find.byType(EditableText),
        ),
        '100',
      );
      expect(byKey('entry-out-of-balance'), findsOneWidget);
      await h.tapKey(const ValueKey('entry-fill-balancing'));
      expect(byKey('entry-out-of-balance'), findsNothing);
      expect(byKey('entry-balanced'), findsOneWidget);
    });
  });

  group('not posted', () {
    const path = '/accounting/journal?tab=unposted';

    testWidgets('says what is not mapped, in words, and links to its row', (
      tester,
    ) async {
      final h = await pumpAccounting(tester, path: path);
      expect(find.text('Not posted (1)'), findsOneWidget);
      expect(find.textContaining('No account is mapped for'), findsOneWidget);
      expect(byKey('unposted-open-mapping'), findsOneWidget);
      expect(byKey('journal-new-entry'), findsNothing);
      expect(h.location.queryParameters['tab'], 'unposted');
    });

    testWidgets('posts one by its id, and all with an empty request', (
      tester,
    ) async {
      final h = await pumpAccounting(tester, path: path);
      await h.tapText('Post again');
      Map<String, Object?> sent() =>
          h.server.callsTo('/accounting/orgs/{org_id}/post-now').last.body!
              as Map<String, Object?>;
      expect(sent()['source_ids'], [mockUuid('acc:unposted:1')]);
      await h.flushTimers();
      await h.tapKey(const ValueKey('unposted-post-all'));
      expect(sent().containsKey('source_ids'), isFalse);
      await h.flushTimers();
    });

    testWidgets('is not there without accounting.settings.edit', (
      tester,
    ) async {
      final s = accountingServer();
      grantWithout(s.server, Persona.owner, {'accounting.settings.edit'});
      await pumpAccounting(tester, path: path, server: s.server, db: s.db);
      expect(find.textContaining('Not posted'), findsNothing);
      expect(byKey('journal-table'), findsOneWidget);
    });
  });

  testWidgets('the ledger opens, runs and closes; a line opens its entry', (
    tester,
  ) async {
    final h = await pumpAccounting(tester, path: '/accounting/ledger');
    expect(byKey('ledger-pick'), findsOneWidget);
    await october(h);
    final accounts = h.server.callsTo('/accounting/orgs/{org_id}/accounts');
    expect(accounts, isNotEmpty);
    await h.tapKey(const ValueKey('account-picker'));
    await h.enterText(find.byType(EditableText).last, '6210');
    await h.tap(find.textContaining('6210').last);
    expect(h.location.queryParameters['account'], isNotNull);
    expect(find.text('Opening balance'), findsOneWidget);
    expect(find.text('Period totals'), findsOneWidget);
    expect(find.text('Closing balance'), findsOneWidget);
    await h.tap(find.text('JE-16').first);
    expect(byKey('entry-lines'), findsOneWidget);
  });

  group('statements', () {
    testWidgets('the trial balance balances, quietly', (tester) async {
      final h = await pumpAccounting(tester, path: '/accounting/statements');
      await october(h);
      expect(byKey('tb-table'), findsOneWidget);
      expect(find.text('Balanced'), findsOneWidget);
      expect(find.text('Assets'), findsOneWidget);
      expect(byKey('posted-through'), findsOneWidget);
      expect(find.text('Consolidated · All branches'), findsOneWidget);
    });

    testWidgets('profit and loss compares with the year before', (
      tester,
    ) async {
      final h = await pumpAccounting(
        tester,
        path: '/accounting/statements?tab=pl',
      );
      await october(h);
      expect(find.text('Net profit'), findsOneWidget);
      expect(find.text('COMPARISON'), findsNothing);
      await h.tapKey(const ValueKey('pl-compare'));
      expect(find.text('COMPARISON'), findsOneWidget);
      final asked = h.server
          .callsTo('/accounting/orgs/{org_id}/reports/profit-loss')
          .last;
      expect(asked.query['compare_from']?.single, '2025-10-01');
      expect(asked.query['compare_to']?.single, '2025-10-08');
      await h.tapKey(const ValueKey('pl-by-branch'));
      expect(h.location.queryParameters['byBranch'], 'true');
      expect(find.text('HELIOPOLIS'), findsWidgets);
    });

    testWidgets('the balance sheet is a day: the period’s last, never later', (
      tester,
    ) async {
      final h = await pumpAccounting(
        tester,
        path: '/accounting/statements?tab=bs',
      );
      expect(
        h.server
            .callsTo('/accounting/orgs/{org_id}/reports/balance-sheet')
            .last
            .query['as_of']
            ?.single,
        '2026-10-08',
      );
      expect(find.text('Current year earnings'), findsOneWidget);
      expect(find.text("Prior years' earnings"), findsOneWidget);
      expect(find.text('Balanced'), findsOneWidget);
    });

    testWidgets('figures that disagree: one branch is explained, all alarm', (
      tester,
    ) async {
      final s = accountingServer();
      String? branch = 'b1';
      s.server.on(
        'GET',
        '/accounting/orgs/{org_id}/reports/trial-balance',
        (req) => MockResponse.ok(_open(branch)),
      );
      final h = await pumpAccounting(
        tester,
        path: '/accounting/statements',
        server: s.server,
        db: s.db,
      );
      expect(
        find.textContaining("One branch on its own doesn't have to balance"),
        findsOneWidget,
      );
      expect(find.textContaining('Tell Madar support'), findsNothing);
      branch = null;
      await october(h);
      expect(find.textContaining('Tell Madar support'), findsOneWidget);
    });

    testWidgets('the profit and loss file has a column per branch when the '
        'report is split', (tester) async {
      final h = await pumpAccounting(tester, path: '/accounting/statements');
      final revenue = (_loss['sections']! as List).first as Map;
      final file = profitLossExcel(
        h.container.read(tProvider),
        h.container.read(formatProvider),
        ProfitLoss.fromJson({
          ..._loss,
          'branches': [
            {'branch_id': 'b1', 'branch_name': 'Maadi'},
            {'branch_id': 'b2', 'branch_name': 'Zamalek'},
          ],
          'sections': [
            {
              ...revenue,
              'rows': [
                {
                  'account_id': 'r1',
                  'code': '4010',
                  'name': 'Sales',
                  'amount': 1000000,
                  'by_branch': [
                    {
                      'branch_id': 'b2',
                      'branch_name': 'Zamalek',
                      'amount': 400000,
                    },
                    {
                      'branch_id': 'b1',
                      'branch_name': 'Maadi',
                      'amount': 600000,
                    },
                  ],
                },
              ],
            },
          ],
        }),
      );
      final sheet = file.sheets.single as ExcelSheet<Object?>;
      expect(sheet.columns.map((c) => c.header).skip(3), [
        'Amount',
        'Maadi',
        'Zamalek',
      ]);
      // Sales, then its total, which has no split.
      expect(
        [
          for (final row in sheet.rows.take(2))
            [for (final c in sheet.columns.skip(3)) c.valueOf(row)],
        ],
        [
          [1000000, 600000, 400000],
          [1000000, null, null],
        ],
      );
    });

    test('a loss is shown as sent, in the order the statement reads', () {
      final pl = ProfitLoss.fromJson(_loss);
      expect(plTotal(pl, 'net_profit')!.amount, -120000);
      final figures = [
        for (final key in plOrder)
          plTotal(pl, key)?.amount ?? plSection(pl, key)?.total,
      ];
      expect(figures, [
        1000000,
        700000,
        300000,
        420000,
        -120000,
        null,
        null,
        -120000,
      ]);
    });
  });

  group('chart of accounts', () {
    const path = '/accounting/accounts';

    testWidgets('groups by type; what can’t be deleted says why', (
      tester,
    ) async {
      final h = await pumpAccounting(tester, path: path);
      expect(byKey('acc-group-asset'), findsOneWidget);
      expect(find.textContaining('Mapped to:'), findsWidgets);
      await h.tap(find.bySemanticsLabel(RegExp('^Actions for')).first);
      expect(find.textContaining('This account has entries'), findsOneWidget);
    });

    testWidgets('search and With archived are in the address', (tester) async {
      final h = await pumpAccounting(tester, path: '$path?q=6210');
      expect(byKey('acc-group-expense'), findsOneWidget);
      expect(byKey('acc-group-asset'), findsNothing);
      await h.tapText('With archived');
      expect(h.location.queryParameters['show'], 'all');
      expect(h.location.queryParameters['q'], '6210');
    });

    testWidgets('reads only without accounting.settings.edit', (tester) async {
      final s = accountingServer();
      grantWithout(s.server, Persona.owner, {'accounting.settings.edit'});
      await pumpAccounting(tester, path: path, server: s.server, db: s.db);
      expect(byKey('acc-new'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^Actions for')), findsNothing);
    });
  });

  testWidgets('the journal reads right to left in Arabic', (tester) async {
    await pumpAccounting(tester, locale: 'ar');
    final dir = Directionality.of(tester.element(byKey('journal-table')));
    expect(dir, TextDirection.rtl);
  });

  for (final (size, locale) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    testWidgets('pictures: ${size.name} $locale', (tester) async {
      final h = await pumpAccounting(tester, size: size, locale: locale);
      await october(h);
      await h.shot('journal');
      await h.go('/accounting/journal?tab=unposted');
      await h.shot('unposted');
      await h.go('/accounting/journal?q=October%20rent');
      await h.tap(find.text('JE-16').first);
      await h.shot('entry');
      await h.tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle();
      await h.go('/accounting/statements');
      await h.shot('trial');
      await h.go('/accounting/statements?tab=pl&compare=true&byBranch=true');
      await h.shot('pl');
      await h.go('/accounting/accounts');
      await h.shot('accounts');
    });
  }
}

/// A trial balance whose sides differ, of [branch] or of them all.
Map<String, Object?> _open(String? branch) => {
  'from': '2026-10-01',
  'to': '2026-10-08',
  'branch_id': branch,
  'rows': [
    {
      'account_id': 'a',
      'code': '1010',
      'name': 'Cash in safe',
      'type': 'asset',
      'subtype': 'cash',
      'opening_debit': 0,
      'opening_credit': 0,
      'period_debit': 5000,
      'period_credit': 0,
      'closing_debit': 5000,
      'closing_credit': 0,
    },
  ],
  'totals': {
    'opening_debit': 0,
    'opening_credit': 0,
    'period_debit': 5000,
    'period_credit': 1,
    'closing_debit': 5000,
    'closing_credit': 1,
  },
};

/// A loss month: the server says -1,200.00.
const Map<String, Object?> _loss = {
  'from': '2026-12-01',
  'to': '2026-12-31',
  'sections': [
    {
      'key': 'revenue',
      'total': 1000000,
      'rows': [
        {
          'account_id': 'r1',
          'code': '4010',
          'name': 'Sales',
          'amount': 1000000,
        },
      ],
    },
    {
      'key': 'cost_of_sales',
      'total': 700000,
      'rows': [
        {'account_id': 'c1', 'code': '5010', 'name': 'COGS', 'amount': 700000},
      ],
    },
    {
      'key': 'operating_expenses',
      'total': 420000,
      'rows': [
        {'account_id': 'o1', 'code': '6010', 'name': 'Rent', 'amount': 420000},
      ],
    },
  ],
  'net_sales': 1000000,
  'gross_profit': 300000,
  'operating_profit': -120000,
  'net_profit': -120000,
};
