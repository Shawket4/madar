/// The factory area's mock backend: its handlers on the shared [MockServer]
/// over the seeded [MockDb] (registered after the core's).
library;

import 'package:dashboard_api/mock.dart';

import 'factory_mock.dart';

void registerFactoryMocks(MockServer server, MockDb db) =>
    registerFactoryRoutes(server, db);
