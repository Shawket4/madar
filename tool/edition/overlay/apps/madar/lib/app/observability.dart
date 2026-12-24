import 'dart:async';

/// The edition sends its errors nowhere.
Future<void> initObservability(FutureOr<void> Function() runner) async =>
    runner();

void setRouteTransaction(String routePattern) {}
