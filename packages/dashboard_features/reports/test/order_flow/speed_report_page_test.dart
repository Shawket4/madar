// The order flow's speed report over the mock backend: the server's figures
// laid out as sent, the empty answer, and Arabic. (The page's gate is the
// reports' shared `Restricted` pattern; the web's test pins who gets it.)
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_reports/src/mock/order_flow_speed_mock.dart';
import 'package:dashboard_reports/src/order_flow/speed_report_page.dart';
import 'package:flutter_test/flutter_test.dart';

const _path = '/reports/order-flow';

const DashArea _area = DashArea(
  key: 'reports',
  routes: [
    DashRoute(
      path: _path,
      builder: flowSpeedReportPageBuilder,
      titleKey: 'orderFlow.speed.title',
      titleFallback: 'Order speed',
      module: OrgModule.pos,
      prefetch: prefetchFlowSpeedReport,
    ),
  ],
  registerMocks: registerOrderFlowSpeedMocks,
  i18nSupplements: [
    'packages/dashboard_reports/assets/i18n/en.json',
    'packages/dashboard_reports/assets/i18n/ar.json',
  ],
);

({MockServer server, MockDb db}) _server({Persona persona = Persona.owner}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerOrderFlowSpeedMocks(server, db);
  return (server: server, db: db);
}

Future<DashHarness> _pump(
  WidgetTester tester,
  ({MockServer server, MockDb db}) s, {
  String locale = 'en',
  Persona persona = Persona.owner,
}) => DashHarness.pump(
  tester,
  areas: const [_area],
  path: _path,
  persona: persona,
  locale: locale,
  server: s.server,
  db: s.db,
);

Finder _inPage(Finder f) =>
    find.descendant(of: find.byType(FlowSpeedReportPage), matching: f);

Map<String, Object?> _figures({
  int handed = 3,
  int? avg = 360,
  int? median = 240,
  int? p90 = 720,
}) => {
  'handed_over': handed,
  'avg_seconds': avg,
  'median_seconds': median,
  'p90_seconds': p90,
  'avg_ready_seconds': null,
  'late': 1,
  'closed_at_till_close': 1,
  'open': 0,
};

void main() {
  testWidgets('nothing tracked in the period: it says so', (tester) async {
    await _pump(tester, _server());
    expect(
      _inPage(find.text('No tracked orders in this period')),
      findsOneWidget,
    );
  });

  testWidgets("the server's figures, by branch, person, hour and type", (
    tester,
  ) async {
    final s = _server();
    s.db[flowSpeedTable].rows.add({
      'id': 'only',
      'report': {
        'total': _figures(),
        'by_branch': [
          {'key': 'b1', 'name': 'Zamalek', 'figures': _figures()},
        ],
        'by_hour': [
          {'hour': 9, 'figures': _figures()},
        ],
        'by_person': [
          {
            'key': 'u1',
            'name': 'Badr',
            'figures': _figures(handed: 2, avg: 180),
          },
        ],
        'by_kind': [
          {'kind': 'counter', 'figures': _figures()},
        ],
      },
    });
    await _pump(tester, s);
    expect(_inPage(find.text('Order speed')), findsWidgets);
    expect(_inPage(find.text('Zamalek')), findsOneWidget);
    expect(_inPage(find.text('Badr')), findsOneWidget);
    expect(_inPage(find.textContaining('09:00')), findsOneWidget);
    expect(_inPage(find.text('Counter')), findsOneWidget);
    // 360 s, 240 s, 720 s and Badr's 180 s, as minutes and seconds.
    expect(_inPage(find.textContaining('6 min 00 s')), findsWidgets);
    expect(_inPage(find.textContaining('4 min 00 s')), findsWidgets);
    expect(_inPage(find.textContaining('12 min 00 s')), findsWidgets);
    expect(_inPage(find.textContaining('3 min 00 s')), findsOneWidget);
  });

  testWidgets('Arabic', (tester) async {
    await _pump(tester, _server(), locale: 'ar');
    expect(_inPage(find.text('سرعة الطلبات')), findsWidgets);
    expect(
      _inPage(find.text('لا توجد طلبات متابَعة في هذه الفترة')),
      findsOneWidget,
    );
  });
}
