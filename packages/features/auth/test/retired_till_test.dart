// A till the shop removed in the dashboard: the sign-in is refused with words
// and the till goes back to set-up, where they still show. A code made for
// the other app is refused there with words too.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_auth/feature_auth.dart';
import 'package:feature_auth/src/device_setup_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  _Bridge(this.retired, this.otherApp);

  final String retired;
  final String otherApp;
  bool reconfiguring = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #tr:
        return invocation.namedArguments[#key];
      case #locale:
        return 'en';
      case #deviceConfig:
        return DeviceConfigView(
          reconfiguring: reconfiguring,
          configured: !reconfiguring,
          branchId: 'br-1',
          branchName: 'Maadi',
        );
      case #appRoute:
        return reconfiguring ? AppRoute.deviceSetup : AppRoute.login;
      case #pinWaitSeconds:
        return 0;
      case #signIn:
        // The core flags the set-up as it words the refusal.
        reconfiguring = true;
        return Future<SessionSnapshot>.error(
          MadarError.forbidden(resource: 'DEVICE_RETIRED', action: retired),
        );
      case #activateDevice:
        return Future<BranchView>.error(
          MadarError.server(
            status: 409,
            code: 'ACTIVATION_CODE_OTHER_APP',
            detail: otherApp,
          ),
        );
      default:
        return null;
    }
  }
}

void main() {
  for (final (locale, retired, otherApp) in [
    ('en', 'This tablet was removed.', 'This code is for a kitchen screen.'),
    ('ar', 'أُزيل هذا الجهاز.', 'هذا الرمز لشاشة مطبخ.'),
  ]) {
    testWidgets('a retired till goes back to set-up, saying why ($locale)', (
      tester,
    ) async {
      final bridge = _Bridge(retired, otherApp);
      final container = ProviderContainer(
        overrides: [
          bridgeProvider.overrideWithValue(bridge),
          tillConnectionOverride(kOnlineConnection),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: MadarTheme.light(),
            home: Directionality(
              textDirection: locale == 'ar'
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              child: const Scaffold(body: LoginScreen()),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(DeviceSetupForm), findsNothing);

      final auth = container.read(authProvider.notifier);
      '1234'.split('').forEach(auth.pushDigit);
      await auth.signInTeller();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(DeviceSetupForm), findsOneWidget);
      expect(find.text(retired), findsOneWidget);

      await auth.activateDevice('40721958');
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(DeviceSetupForm), findsOneWidget);
      expect(find.text(otherApp), findsOneWidget);
      expect(find.text(retired), findsNothing);
    });
  }
}
