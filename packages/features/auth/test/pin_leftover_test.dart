// The "sign in again" sheet and the sign-in screen share one PIN buffer: what
// one person typed into the sheet is never the next person's sign-in.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_auth/feature_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _mona = SessionSnapshot(
  userId: 'u-1',
  displayName: 'Mona',
  role: 'teller',
  currencyCode: 'EGP',
  taxRate: 0,
  taxInclusive: false,
  serviceChargeRate: 0,
  serviceChargeTaxable: false,
  requireTableForOrders: false,
  online: true,
  permissionsLoaded: true,
);

class _Bridge implements MadarBridge {
  SessionSnapshot? session = _mona;
  final pins = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #tr:
        return coreWord(invocation.namedArguments[#key] as String);
      case #locale:
        return 'en';
      case #isRtl:
        return false;
      case #currentSession:
        return session;
      case #appRoute:
        return session == null ? AppRoute.login : AppRoute.order;
      case #pinWaitSeconds:
        return 0;
      case #signedOutNotice || #ownOpenTill:
        return null;
      case #currentTill:
        return Future<TillView?>.value();
      case #deviceConfig:
        return const DeviceConfigView(
          reconfiguring: false,
          configured: true,
          branchId: 'br-1',
          branchName: 'Zamalek',
        );
      case #logout:
        session = null;
        return Future<void>.value();
      case #login:
        return Future<SessionSnapshot>.error(
          const MadarError.unauthenticated(detail: 'PIN not recognized.'),
        );
      case #signIn:
        final pin = (invocation.namedArguments[#req] as LoginRequest).pin!;
        pins.add(pin);
        if (pin != '444555') {
          return Future<SessionSnapshot>.error(
            const MadarError.unauthenticated(detail: 'PIN not recognized.'),
          );
        }
        session = _mona;
        return Future<SessionSnapshot>.value(_mona);
    }
    final can = fakeCanInvocation(invocation, () => session?.role);
    return can ?? fakeConnectionInvocation(invocation);
  }
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Mona's till asks her to sign in again; she types [typed] on the pad (six
/// digits send themselves), closes the sheet and signs out. The sign-in screen
/// is then up for the next person.
Future<(_Bridge, ProviderContainer)> _nextPerson(
  WidgetTester tester,
  String typed,
) async {
  tester.view
    ..physicalSize = const Size(1194, 1000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final bridge = _Bridge();
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: Consumer(
          builder: (context, ref, _) =>
              ref.watch(shellProvider.select((s) => s.route)) == AppRoute.login
              ? const LoginScreen()
              : Scaffold(
                  body: TextButton(
                    onPressed: () => showReauthSheet(context),
                    child: const Text('ask again'),
                  ),
                ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.text('ask again'));
  await _frames(tester);
  for (final d in typed.split('')) {
    await tester.tap(find.text(d).last);
    await tester.pump();
  }
  await _frames(tester);
  // Dismissed: a tap outside the sheet.
  await tester.tapAt(const Offset(5, 5));
  await _frames(tester);
  expect(find.byType(ReauthSheet), findsNothing);

  await c.read(authProvider.notifier).signOut();
  await _frames(tester);
  expect(find.byType(LoginScreen), findsOneWidget);
  return (bridge, c);
}

/// Karim's PIN, tapped on the sign-in pad.
Future<void> _karim(WidgetTester tester) async {
  for (final d in '444555'.split('')) {
    await tester.tap(find.text(d).last);
    await tester.pump();
  }
}

void main() {
  testWidgets('nothing was typed before: his PIN is what is sent', (
    tester,
  ) async {
    final (bridge, _) = await _nextPerson(tester, '');
    expect(find.byType(NoticeBanner), findsNothing);
    await _karim(tester);
    expect(bridge.pins, ['444555']);
  });

  testWidgets('two digits left by Mona are not part of his PIN', (
    tester,
  ) async {
    final (bridge, _) = await _nextPerson(tester, '33');
    await _karim(tester);
    expect(bridge.pins, ['444555'], reason: 'he typed 444555');
  });

  testWidgets("Mona's wrong PIN is not said to the next person", (
    tester,
  ) async {
    await _nextPerson(tester, '333332');
    expect(
      find.byType(NoticeBanner),
      findsNothing,
      reason: 'he has not typed anything yet',
    );
  });
}
