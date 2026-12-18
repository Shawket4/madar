// The core's two tap refusals reach the teller in the app's language: the
// details below are raised in English by `madar-core/src/tap.rs`
// (`ANSWER_FIRST`, `ACCEPT_OFFLINE`) and swapped for keys here.

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

void main() {
  test('a refused add or ring-up while a tap waits has its own words', () {
    expect(
      coreDetailKeys["answer the customer's tap first"],
      'tap.answer_first',
    );
  });

  test('accepting a tap with no connection has its own words', () {
    expect(
      coreDetailKeys['accepting a tap needs a connection'],
      'tap.accept_offline',
    );
  });
}
