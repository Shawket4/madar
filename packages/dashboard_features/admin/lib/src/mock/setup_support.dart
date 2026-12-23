/// What the Kitchen and Delivery mocks share: registering a route, and seeding
/// a table, only when no other area has.
library;

import 'package:dashboard_api/mock.dart';

/// Registers [handler] for `method template` unless another area already
/// answers it. In the app every area shares one server and one database: a
/// route another area owns (catalog_offers' `GET /discounts`, sell's
/// `GET /branches/{id}/tables`, admin's `GET /devices`) keeps that area's
/// handler; in this package's own tests ours answers.
void onIfAbsent(
  MockServer server,
  String method,
  String template,
  MockHandler handler,
) {
  if (server.handles(method, template)) return;
  server.on(method, template, handler);
}

/// Fills [table] from [rows] (on first read) unless the table already
/// exists — another area may have seeded the same rows first, and two areas
/// must never disagree about one record.
void seedTableIfAbsent(
  MockDb db,
  String table,
  Iterable<MockRow> Function() rows,
) {
  if (db.hasTable(table)) return;
  db.lazyTable(table, rows);
}
