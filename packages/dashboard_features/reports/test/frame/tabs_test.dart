// Which report tabs show, for whom (the web's `tabs.test.ts`), and where the
// old addresses land (`redirects.test.ts`).
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_reports/src/tabs.dart';
import 'package:flutter_test/flutter_test.dart';

const _paid = {'inventory', 'loyalty', 'online', 'floor', 'dawam', 'basira'};
const _free = {'floor'};

ReportAccess _as(
  List<String> modules,
  List<String> caps, [
  Set<String>? features = _paid,
]) => (
  can: caps.contains,
  canEverywhere: caps.contains,
  modules: modules,
  features: features,
);

ReportAccess _all(List<String> modules, [Set<String>? features = _paid]) => (
  can: (_) => true,
  canEverywhere: (_) => true,
  modules: modules,
  features: features,
);

List<String> _tabs(Report r, ReportAccess a) => [
  for (final t in r.visible(a)) t.id,
];

void main() {
  test('opens on the asked tab when it is visible, else the first visible', () {
    final a = _all(['pos']);
    expect(openReportTab('revenue', Report.sales.visible(a))?.id, 'revenue');
    expect(openReportTab('nope', Report.sales.visible(a))?.id, 'overview');
    expect(openReportTab('tax', const []), isNull);
  });

  test('Sales opens on Overview, and keeps Tables with the floor, which every '
      'plan has', () {
    expect(_tabs(Report.sales, _all(['pos'])), [
      'overview',
      'revenue',
      'channels',
      'items',
      'combos',
      'branches',
      'tables',
      'speed',
    ]);
    expect(_tabs(Report.sales, _all(['pos'], _free)), contains('tables'));
  });

  test('each Sales tab keeps its own right', () {
    expect(_tabs(Report.sales, _as(['pos'], [Cap.reportsBundles])), ['combos']);
    expect(_tabs(Report.sales, _as(['pos'], [Cap.reportsRead])), ['speed']);
  });

  test('Profit per item needs "See recipes and costs" beside the orders', () {
    expect(_tabs(Report.profit, _as(['pos'], [Cap.ordersRead])), isEmpty);
    expect(
      _tabs(Report.profit, _as(['pos'], [Cap.ordersRead, Cap.recipesRead])),
      ['profitability', 'repricing', 'decisions'],
    );
  });

  test("Tills and its pay-outs need till.read.branch: till.read alone is a "
      "teller's own drawer", () {
    expect(_tabs(Report.tills, _as(['pos'], [Cap.tillRead])), isEmpty);
    expect(_tabs(Report.tills, _as(['pos'], [Cap.tillReadBranch])), [
      'sessions',
      'sales',
      'timing',
      'payouts',
    ]);
  });

  const buyer = [
    Cap.inventoryRead,
    Cap.purchasingOrdersRead,
    Cap.purchasingBillsRead,
  ];
  const bought = [
    'consumption',
    'shrinkage',
    'waste',
    'purchases',
    'suppliers',
    'prices',
    'openOrders',
  ];

  test('without Payables, purchases and suppliers stay; only the bill tabs '
      'go', () {
    expect(_tabs(Report.stock, _as(['pos'], buyer)), bought);
    expect(_tabs(Report.stock, _as(['pos', 'payables'], buyer)), [
      ...bought,
      'differences',
      'exceptions',
      'inputVat',
    ]);
  });

  test('a factory with Payables and no till keeps its purchasing reports', () {
    expect(
      _tabs(
        Report.stock,
        _as(
          ['factory', 'payables'],
          [Cap.purchasingOrdersRead, Cap.purchasingBillsRead],
        ),
      ),
      [
        'purchases',
        'suppliers',
        'openOrders',
        'differences',
        'exceptions',
        'inputVat',
      ],
    );
  });

  test("a Free shop's Stock report is its staff drinks", () {
    expect(
      _tabs(Report.stock, _as(['pos'], [Cap.ordersStaffDrinkRecord], _free)),
      ['staffDrinks'],
    );
  });

  test("a Dawam-only shop has People without the till's tabs, labour against "
      'sales included', () {
    expect(_tabs(Report.people, _all(['dawam'])), [
      'attendance',
      'payroll',
      'advances',
    ]);
    // The payroll history is the whole business's; the other two are a
    // branch's too.
    expect(
      _tabs(Report.people, (
        can: (c) => c == Cap.hrPayrollRead,
        canEverywhere: (_) => false,
        modules: ['pos', 'dawam'],
        features: _paid,
      )),
      ['labour', 'advances'],
    );
    expect(
      _tabs(Report.people, _as(['pos', 'dawam'], [Cap.hrAttendanceRead])),
      ['attendance'],
    );
    expect(_tabs(Report.people, _all(['pos'])), [
      'tellers',
      'waiters',
      'riders',
    ]);
  });

  test('Riders needs the online plan and every right the server asks for', () {
    const caps = [Cap.ordersRead, Cap.reportsRead];
    expect(_tabs(Report.people, _as(['pos'], caps)), contains('riders'));
    expect(
      _tabs(Report.people, _as(['pos'], caps, _free)),
      isNot(contains('riders')),
    );
    for (final missing in caps) {
      expect(
        _tabs(
          Report.people,
          _as(
            ['pos'],
            [
              for (final c in caps)
                if (c != missing) c,
            ],
          ),
        ),
        isNot(contains('riders')),
        reason: missing,
      );
    }
  });

  test('Tax & audit follows the module, and pay and attendance their own '
      'rights', () {
    expect(_tabs(Report.legal, _as(['pos'], [Cap.reportsLegal])).first, 'tax');
    expect(_tabs(Report.legal, _as(['dawam'], [Cap.reportsLegal])), isEmpty);
    expect(
      _tabs(
        Report.legal,
        _as(['dawam'], [Cap.reportsLegal, Cap.hrAttendanceRead]),
      ),
      ['attendance_corrections'],
    );
    expect(
      _tabs(Report.legal, _as(['pos', 'dawam'], [Cap.hrPayrollRead])),
      isEmpty,
    );
  });

  test('an unknown plan reads as Paid', () {
    expect(_tabs(Report.stock, _all(['pos'], null)), contains('consumption'));
  });

  test('what the SHOP lacks is said with its reason, never as a right', () {
    // The tab a link asked for: its own reason.
    expect(
      Report.stock.closure('inputVat', ['pos'], _paid),
      const ReportClosure.module(OrgModule.payables),
    );
    expect(
      Report.stock.closure('waste', ['pos'], _free),
      const ReportClosure.feature('inventory'),
    );
    // A bare link: only when the shop has none of them.
    expect(
      Report.sales.closure(null, ['dawam'], _paid),
      const ReportClosure.module(OrgModule.pos),
    );
    expect(Report.stock.closure(null, ['pos'], _free), isNull);
  });

  group('old addresses', () {
    for (final (from, query, to) in [
      (
        '/reports/operations',
        <String, String>{},
        '/reports/sales?tab=overview',
      ),
      (
        '/reports/operations',
        {'tab': 'waiters', 'from': 'x', 'preset': '7d'},
        '/reports/people?tab=waiters',
      ),
      ('/reports/financial', {'tab': 'channel'}, '/reports/sales?tab=channels'),
      (
        '/reports/financial',
        {'ptab': 'decisions'},
        '/reports/profit?tab=decisions',
      ),
      (
        '/reports/financial',
        {'tab': 'materialCostTrend'},
        '/reports/stock?tab=prices',
      ),
      ('/reports/inventory', {'tab': 'lowStock'}, '/inventory/today'),
      (
        '/reports/purchasing',
        {'tab': 'ppv', 'supplier': 's1'},
        '/reports/stock?supplier=s1&tab=differences',
      ),
      (
        '/reports/payouts',
        {'type': 'expense'},
        '/reports/tills?type=expense&tab=payouts',
      ),
      ('/reports/staff', <String, String>{}, '/reports/people?tab=attendance'),
      ('/staff/reports', {'tab': 'labour'}, '/reports/people?tab=labour'),
      ('/reports/loyalty', {'preset': '7d'}, '/rewards'),
      ('/analytics', <String, String>{}, '/reports/sales?tab=overview'),
    ]) {
      test('$from $query -> $to', () {
        final got = resolveLegacyRedirect(
          Uri(path: from, queryParameters: query.isEmpty ? null : query),
        )!;
        final want = Uri.parse(to);
        expect(got.path, want.path);
        expect(got.queryParameters['tab'], want.queryParameters['tab']);
        final report = Report.values.where((r) => r.path == got.path);
        if (report.isEmpty) return;
        expect(report.single.tab(got.queryParameters['tab']), isNotNull);
      });
    }
  });
}
