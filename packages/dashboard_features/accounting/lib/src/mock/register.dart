/// The accounting area's mock backend: its handlers on the shared
/// [MockServer] over the seeded [MockDb] (registered after the core's).
library;

import 'package:dashboard_api/mock.dart';

import 'accounting_mock.dart';

void registerAccountingMocks(MockServer server, MockDb db) =>
    registerAccountingRoutes(server, db);
