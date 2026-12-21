// The printer sheet offers Bluetooth only where the till can print to it: not
// on Linux, which has no Bluetooth backend (print_bluetooth_thermal has no
// Linux build). This runs on the host's real platform, so CI (Linux) checks
// the Network / USB sheet and a Mac checks the three-transport one.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_settings/feature_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => null);
    if (can != null) return can;
    final usb = fakeUsbInvocation(invocation);
    if (usb != null) return usb;
    final name = invocation.memberName;
    if (name == #tr) return invocation.namedArguments[#key];
    if (name == #appRoute) return AppRoute.login;
    if (name == #currentSession) return null;
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #entitlements) {
      return const EntitlementsView(
        plan: 'paid',
        features: [],
        realtime: true,
        tillInactive: false,
      );
    }
    if (name == #kitchenChitOverride) return 'follow';
    return null;
  }
}

void main() {
  testWidgets('Bluetooth is offered only where the till prints to it', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(_Bridge())],
    );
    addTearDown(container.dispose);
    final service = container.read(printerServiceProvider);
    final supported = service.bluetoothSupported;
    // The connection choice shows wherever there is a second way to print:
    // Bluetooth, or USB (every till platform but iPad).
    final choice = supported || service.usbSupported;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MadarTheme.light(),
          home: Builder(
            builder: (context) => Center(
              child: GestureDetector(
                onTap: () => showPrinterSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // The network printer's address is always there.
    expect(find.text('settings.printer_hint'), findsOneWidget);
    // Bluetooth only where Bluetooth printing works.
    expect(
      find.text('settings.printer_bluetooth'),
      supported ? findsOneWidget : findsNothing,
    );
    expect(
      find.text('settings.printer_lan'),
      choice ? findsOneWidget : findsNothing,
    );
  });
}
