// The PIN pad and device setup must never strand the person at the till:
// a refused sign-in says why and leaves the pad usable, and a failed branch
// bind stays on the branch list instead of silently logging the manager out.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_auth/feature_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  bool failBind = false;
  int logouts = 0;
  int signIns = 0;
  String? lastName = 'unset';
  int pinWait = 0;
  bool badCode = false;
  String boundTo = 'br-1';

  /// The sign-in (and the mid-till re-auth) goes through.
  bool accepts = false;
  String? lastPin;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final name = invocation.memberName;
    if (name == #tr) return invocation.namedArguments[#key];
    if (name == #appRoute) return AppRoute.login;
    if (name == #currentSession) return null;
    if (name == #pinWaitSeconds) return pinWait;
    if (name == #activateDevice) {
      if (badCode) {
        return Future<BranchView>.error(
          const MadarError.validation(
            field: 'activation_code',
            detail: 'activation code not valid',
          ),
        );
      }
      boundTo = invocation.namedArguments[#code] == '20000002'
          ? 'br-2'
          : 'br-1';
      return Future<BranchView>.value(
        BranchView(id: boundTo, name: 'Maadi', isActive: true),
      );
    }
    if (name == #deviceConfig) {
      return DeviceConfigView(
        reconfiguring: true,
        configured: true,
        branchId: boundTo,
      );
    }
    if (name == #setDeviceBranch) {
      if (failBind) {
        return Future<void>.error(const MadarError.offline(detail: 'offline'));
      }
      return Future<void>.value();
    }
    if (name == #logout) {
      logouts++;
      return Future<void>.value();
    }
    if (name == #signIn || name == #login) {
      signIns++;
      final req = invocation.namedArguments[#req] as LoginRequest;
      lastName = req.name;
      lastPin = req.pin;
      if (accepts) {
        return Future<SessionSnapshot>.value(
          const SessionSnapshot(
            userId: 'u-1',
            displayName: 'Amr',
            role: 'teller',
            currencyCode: 'EGP',
            taxRate: 0,
            taxInclusive: false,
            serviceChargeRate: 0,
            serviceChargeTaxable: false,
            requireTableForOrders: false,
            online: true,
            permissionsLoaded: true,
          ),
        );
      }
      return Future<SessionSnapshot>.error(
        const MadarError.offline(detail: 'offline'),
      );
    }
    return null;
  }
}

void main() {
  late _Bridge bridge;
  late ProviderContainer container;

  setUp(() {
    bridge = _Bridge();
    container = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
  });
  tearDown(() => container.dispose());

  AuthNotifier auth() => container.read(authProvider.notifier);

  test('an activation code binds the device; a bad one says why', () async {
    bridge.badCode = true;
    await auth().activateDevice('00000000');
    var s = container.read(authProvider);
    expect(s.error, isNotNull);
    expect(s.busy, isFalse);
    expect(s.error!.of(bridge), 'err.activation_code_invalid');

    bridge.badCode = false;
    final version = s.configVersion;
    await auth().activateDevice('40721958');
    s = container.read(authProvider);
    expect(s.error, isNull);
    expect(s.configVersion, greaterThan(version), reason: 'screens re-read');
  });

  test(
    'set up at another branch, the app starts over; at its own, not',
    () async {
      for (final (code, resets) in [('10000001', 0), ('20000002', 1)]) {
        final c = ProviderContainer(
          overrides: [bridgeProvider.overrideWithValue(_Bridge())],
        );
        addTearDown(c.dispose);
        var started = 0;
        c.read(deviceResetProvider.notifier).register(() => started++);
        await c.read(authProvider.notifier).activateDevice(code);
        expect(started, resets, reason: code);
      }
    },
  );

  test('too many wrong PINs disable the pad and count down', () async {
    '1234'.split('').forEach(auth().pushDigit);
    // The server refused with PIN_THROTTLED; the core stored the wait.
    bridge.pinWait = 15;
    await auth().signInTeller();
    final s = container.read(authProvider);
    expect(s.pinWaitSeconds, 15);
    expect(s.error, isNull, reason: 'the countdown speaks, not a banner');
    expect(auth().pushDigit('1'), isFalse, reason: 'keypad disabled');

    bridge.pinWait = 14;
    auth().tickPinWait();
    expect(container.read(authProvider).pinWaitSeconds, 14);

    bridge.pinWait = 0;
    auth().tickPinWait();
    expect(auth().pushDigit('1'), isFalse, reason: 'first digit, not full');
    expect(container.read(authProvider).pin, '1');
  });

  test('a sixth digit signs in with the PIN alone', () async {
    for (final d in '12345'.split('')) {
      expect(auth().pushDigit(d), isFalse);
    }
    expect(auth().pushDigit('6'), isTrue);
    await auth().signInTeller();
    expect(bridge.signIns, 1);
    expect(bridge.lastName, isNull, reason: 'no name on the wire');
    // The refusal cleared the pad, which takes digits again.
    final s = container.read(authProvider);
    expect(s.pin, isEmpty);
    expect(s.error, isNotNull);
    expect(auth().pushDigit('1'), isFalse);
    expect(container.read(authProvider).pin, '1');
  });

  // The pad outlives the session: it kept the PIN that signed in, so after a
  // sign-out one press of Sign in was the last cashier again, and the next
  // person's own digits were ignored (walk of 0.30.0).
  test(
    'a PIN that signed in never waits on the pad for the next one',
    () async {
      bridge.accepts = true;
      '481516'.split('').forEach(auth().pushDigit);
      await auth().signInTeller();
      expect(bridge.lastPin, '481516');
      expect(container.read(authProvider).pin, isEmpty);

      // Signed out. Sign in with nothing typed is nobody.
      await auth().signInTeller();
      expect(bridge.signIns, 1);
      '592637'.split('').forEach(auth().pushDigit);
      await auth().signInTeller();
      expect(bridge.lastPin, '592637');

      // The mid-till re-auth keeps none either.
      '592637'.split('').forEach(auth().pushDigit);
      expect(await auth().reauthenticate(), isTrue);
      expect(container.read(authProvider).pin, isEmpty);
    },
  );

  test('a four digit PIN signs in on submit', () async {
    '1234'.split('').forEach(auth().pushDigit);
    await auth().signInTeller();
    expect(bridge.signIns, 1);
  });

  test('a hardware key that is not a digit is ignored', () {
    expect(auth().pushDigit('a'), isFalse);
    expect(container.read(authProvider).pin, isEmpty);
  });

  test('a failed branch bind stays on the list with the reason', () async {
    bridge.failBind = true;
    await auth().bindBranch(
      const BranchView(id: 'br-2', name: 'Zamalek', isActive: true),
    );
    final s = container.read(authProvider);
    expect(s.error, isNotNull);
    expect(s.busy, isFalse);
    expect(bridge.logouts, 0, reason: 'the manager is not signed out');
  });
}
