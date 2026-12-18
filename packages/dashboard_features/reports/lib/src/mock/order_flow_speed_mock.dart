/// The mock backend for the order flow's speed report (MadarRust
/// `order_flow::handlers::speed_report`): `GET /reports/order-flow/speed`.
///
/// The mock org has the flow off everywhere, so the honest answer is a report
/// with nothing in it. A test that wants figures stores a whole report (the
/// API's `FlowSpeedReport` JSON) as the one row of [flowSpeedTable].
library;

import 'package:dashboard_api/mock.dart';

/// At most one row: the report to answer with, under `report`.
const String flowSpeedTable = 'order_flow_speed';

const Map<String, Object?> _none = {
  'handed_over': 0,
  'avg_seconds': null,
  'median_seconds': null,
  'p90_seconds': null,
  'avg_ready_seconds': null,
  'late': 0,
  'closed_at_till_close': 0,
  'open': 0,
};

void registerOrderFlowSpeedMocks(MockServer server, MockDb db) {
  server.on('GET', '/reports/order-flow/speed', (req) {
    req.requireCap('reports.read');
    final rows = db[flowSpeedTable].rows;
    return MockResponse.ok(
      rows.isEmpty
          ? const {
              'total': _none,
              'by_branch': <Object?>[],
              'by_hour': <Object?>[],
              'by_person': <Object?>[],
              'by_kind': <Object?>[],
            }
          : rows.first['report'],
    );
  });
}
