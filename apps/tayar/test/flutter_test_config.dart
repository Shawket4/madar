import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// A tap that misses the widget it names fails the test.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  WidgetController.hitTestWarningShouldBeFatal = true;
  await testMain();
}
