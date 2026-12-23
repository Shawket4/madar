// Fixing a pay-out, or reading its history, with no connection says so in the
// app's language. The core raises it in English (`madar-core/src/payout_fix.rs`,
// `NEEDS_CONNECTION`); unmapped, it read as the offline SIGN-IN refusal.

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #tr ? invocation.namedArguments[#key] : null;
}

void main() {
  test('a pay-out act with no connection has its own words', () {
    expect(
      _Bridge().humanMessage(
        const MadarError.offline(detail: 'fixing a pay-out needs a connection'),
      ),
      'cash.fix.offline',
    );
  });
}
