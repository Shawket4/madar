/// The mock backend for the order flow (MadarRust `src/order_flow`):
/// `GET /order-flow/live` and `GET /order-flow/orders/{order_id}`.
///
/// The mock org's branches have the flow off, as every real branch does
/// until someone switches it on, so the live view answers "off" and a sale
/// has no steps. A test seeds [orderFlowUnitsTable] (rows shaped like the
/// API's `FlowUnit`, plus an optional `history` list) and flips the
/// branch's `order_flow_enabled` to show the rest.
library;

import 'package:dashboard_api/mock.dart';

/// Rows shaped like the API's `FlowUnit` (plus `history`, a list of
/// `FlowHistoryEntry` maps, for the steps read).
const String orderFlowUnitsTable = 'order_flow_units';

void registerOrderFlowMocks(MockServer server, MockDb db) {
  List<Map<String, Object?>> units() => db[orderFlowUnitsTable].rows;
  Map<String, Object?> unitOf(Map<String, Object?> row) => {
    for (final e in row.entries)
      if (e.key != 'history') e.key: e.value,
  };

  server
    ..on('GET', '/order-flow/live', (req) {
      req.requireCap('orders.read');
      final branchId = req.q('branch_id') ?? '';
      final branch = db['branches'].get(branchId, what: 'Branch not found');
      final enabled = branch['order_flow_enabled'] == true;
      const open = {'preparing', 'ready'};
      final rows = [
        if (enabled)
          for (final u in units())
            if (u['branch_id'] == branchId && open.contains(u['step']))
              unitOf(u),
      ]..sort((a, b) => '${a['started_at']}'.compareTo('${b['started_at']}'));
      return MockResponse.ok({
        'branch_id': branchId,
        'enabled': enabled,
        'receipt_qr': branch['order_flow_receipt_qr'] == true,
        'late_after_minutes': branch['order_flow_late_minutes'] ?? 10,
        'now': req.now.toUtc().toIso8601String(),
        'units': rows,
      });
    })
    ..on('GET', '/order-flow/orders/{order_id}', (req) {
      req.requireCap('orders.read');
      final orderId = req.param('order_id');
      return MockResponse.ok({
        'order_id': orderId,
        'units': [
          for (final u in units())
            if (u['order_id'] == orderId)
              {'unit': unitOf(u), 'history': u['history'] ?? const []},
        ],
      });
    });
}
