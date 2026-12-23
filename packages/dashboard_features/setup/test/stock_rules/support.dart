// The stock rules' reads and writes on the mock server: the inventory area
// owns their mocks, and this package's tests run without that area.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_setup/src/stock_rules/stock_rules_page.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const stockPath = '/inventory/orgs/{org_id}/settings';
const purchasingPath = '/purchasing/orgs/{org_id}/settings';
const termsPath = '/purchasing/orgs/{org_id}/payment-terms';
const termPath = '/purchasing/payment-terms/{id}';

typedef StockBackend = ({
  MockServer server,
  MockDb db,
  Map<String, Object?> stock,
  Map<String, Object?> purchasing,
  List<Map<String, Object?>> terms,
});

Map<String, Object?> _line(int bp, String mode, int days, [int? day]) => {
  'id': 'l-$bp-$days',
  'kind': 'percent',
  'percent_bp': bp,
  'amount': null,
  'due_mode': mode,
  'days': days,
  'day_of_month': day,
  'seq': 0,
};

StockBackend stockBackend({Persona persona = Persona.owner}) {
  final m = setupMockServer(persona: persona);
  m.db['orgs'].get(SeedIds.sabahOrg)['modules'] = ['pos', 'dawam', 'payables'];
  final stock = <String, Object?>{
    'stocktake_variance_threshold_pct': 5.0,
    'transfer_rule': 'open',
    'transfer_pricing': 'cost_plus',
    'transfer_markup_bp': 1000,
    'transfer_overdue_hours': 24,
    'transfer_location_markups': [
      <String, Object?>{
        'branch_id': SeedIds.zamalek,
        'branch_name': 'Zamalek',
        'kind': 'branch',
        'markup_bp': 2000,
      },
      {
        'branch_id': SeedIds.maadi,
        'branch_name': 'Maadi',
        'kind': 'branch',
        'markup_bp': null,
      },
    ],
  };
  final purchasing = <String, Object?>{
    'po_approve_over': 100000,
    'bill_control': 'received',
    'bill_price_tolerance_bp': 250,
    'bill_match_blocks': false,
  };
  final terms = <Map<String, Object?>>[
    {
      'id': 'term-1',
      'org_id': SeedIds.sabahOrg,
      'name': 'Half now',
      'note': 'kept',
      'is_active': true,
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'lines': [
        _line(5000, 'days_after', 0),
        _line(5000, 'day_of_next_month', 0, 10),
      ],
    },
  ];
  Map<String, Object?> body(MockRequest r) => r.body! as Map<String, Object?>;
  m.server
    ..on('GET', stockPath, (_) => MockResponse.ok(stock))
    ..on('PUT', stockPath, (r) {
      final sent = {...body(r)}..remove('transfer_location_markups');
      final markups = {
        for (final m
            in (body(r)['transfer_location_markups'] as List? ?? const []))
          (m as Map)['branch_id']: m['markup_bp'],
      };
      for (final place in stock['transfer_location_markups']! as List) {
        final id = (place as Map<String, Object?>)['branch_id'];
        if (markups.containsKey(id)) place['markup_bp'] = markups[id];
      }
      return MockResponse.ok(stock..addAll(sent));
    })
    ..on('GET', purchasingPath, (_) => MockResponse.ok(purchasing))
    ..on(
      'PUT',
      purchasingPath,
      (r) => MockResponse.ok(purchasing..addAll(body(r))),
    )
    ..on('GET', termsPath, (_) => MockResponse.ok(terms))
    ..on('POST', termsPath, (_) => MockResponse.ok(terms.first))
    ..on('PATCH', termPath, (_) => MockResponse.ok(terms.first))
    ..on('DELETE', termPath, (_) {
      terms.clear();
      return MockResponse.empty();
    });
  return (
    server: m.server,
    db: m.db,
    stock: stock,
    purchasing: purchasing,
    terms: terms,
  );
}

Future<DashHarness> pumpStockRules(
  WidgetTester tester,
  StockBackend b, {
  String? tab,
  DashSize size = DashSize.desktop,
  String locale = 'en',
}) => pumpSetup(
  tester,
  path: '${StockRulesPage.path}${tab == null ? '' : '?tab=$tab'}',
  persona: b.server.persona,
  size: size,
  locale: locale,
  server: b.server,
  db: b.db,
);
