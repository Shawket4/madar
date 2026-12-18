// P1 (2026-12-12): when a manager removes or turns off the account of the
// person signed in on a till, the core signs them out and the sign-in screen
// says who and why, until someone signs in. Without a notice, nothing extra
// shows.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_auth/feature_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _words =
    "Mona's account was removed by a manager, so they were signed out. "
    'Ask someone else to sign in.';

class _Bridge implements MadarBridge {
  _Bridge(this.notice);

  final String? notice;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final name = invocation.memberName;
    if (name == #tr) return invocation.namedArguments[#key];
    if (name == #appRoute) return AppRoute.login;
    if (name == #currentSession) return null;
    if (name == #pinWaitSeconds) return 0;
    if (name == #signedOutNotice) return notice;
    if (name == #deviceConfig) {
      return const DeviceConfigView(
        reconfiguring: false,
        configured: true,
        branchId: 'br-1',
        branchName: 'Maadi',
      );
    }
    return null;
  }
}

Future<void> _pump(WidgetTester tester, _Bridge bridge) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1024, 1366);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
      child: MaterialApp(theme: MadarTheme.light(), home: const LoginScreen()),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('the sign-in screen says who was signed out and why', (
    tester,
  ) async {
    await _pump(tester, _Bridge(_words));
    expect(find.text(_words), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no notice, nothing extra', (tester) async {
    await _pump(tester, _Bridge(null));
    expect(find.byType(NoticeBanner), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
