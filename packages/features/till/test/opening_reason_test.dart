// The opening count asks for a reason exactly when the server records it as
// edited (sweep 2026-12-11): against the drawer's last DECLARED close, 0
// included — never against a suggestion that is only the standard float.
import 'package:feature_till/src/till_providers.dart' show OpenTillState;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a float-only suggestion never asks for a reason', () {
    const state = OpenTillState(suggestedMinor: 50000, openingMinor: 30000);
    expect(state.carryoverMinor, isNull);
    expect(state.needsReason, isFalse);
  });

  test(
    'a drawer closed at 0 asks when the count differs, not when it matches',
    () {
      const state = OpenTillState(carryoverMinor: 0, openingMinor: 30000);
      expect(state.needsReason, isTrue);
      expect(state.copyWith(openingMinor: 0).needsReason, isFalse);
    },
  );

  test('a carryover above zero asks for any other count', () {
    const state = OpenTillState(
      suggestedMinor: 48000,
      carryoverMinor: 48000,
      openingMinor: 48000,
    );
    expect(state.needsReason, isFalse);
    expect(state.copyWith(openingMinor: 50000).needsReason, isTrue);
    expect(
      state.copyWith(carryoverMinor: null, openingMinor: 50000).needsReason,
      isFalse,
    );
  });

  // Review round 1, N3: a device that does not know the drawer's last close
  // yet asks for a reason, rather than skip it.
  test('an unknown carryover asks for a reason whatever the count', () {
    const state = OpenTillState(carryoverUnknown: true, openingMinor: 48000);
    expect(state.needsReason, isTrue);
    expect(state.copyWith(openingMinor: 0).needsReason, isTrue);
    expect(
      state
          .copyWith(carryoverUnknown: false, carryoverMinor: 48000)
          .needsReason,
      isFalse,
    );
  });
}
