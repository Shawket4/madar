// A camera that cannot be opened (no permission, none attached, a plugin
// fault) must never take the scan sheet down or leave a black box with a raw
// error code: the teller is told plainly, and the USB scanner and the phone
// number keep working.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/loyalty_scan_capture.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Cfg implements DeviceConfigView {
  @override
  String? get scanCamera => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Fake implements MadarBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #tr) return coreWord(invocation.namedArguments[#key] as String);
    if (name == #deviceConfig) return _Cfg();
    return null;
  }
}

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  ProviderScope(
    overrides: [bridgeProvider.overrideWithValue(_Fake())],
    child: MaterialApp(
      theme: MadarTheme.light(),
      home: Scaffold(body: child),
    ),
  ),
);

void main() {
  testWidgets('a camera error shows the plain panel, in words', (tester) async {
    await _pump(
      tester,
      const CameraUnavailablePanel(
        error: MobileScannerException(
          errorCode: MobileScannerErrorCode.permissionDenied,
        ),
      ),
    );
    expect(find.text(coreWord('loyalty.camera_blocked')), findsOneWidget);
    expect(find.textContaining('permissionDenied'), findsNothing);

    await _pump(
      tester,
      const CameraUnavailablePanel(
        error: MobileScannerException(
          errorCode: MobileScannerErrorCode.genericError,
        ),
      ),
    );
    expect(find.text(coreWord('loyalty.camera_unavailable')), findsOneWidget);
  });

  testWidgets('on a Mac whose camera cannot start, the sheet stays up and '
      'the phone number still works', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final got = <String?>[];
    // A Mac that refuses the camera: every call to the plugin fails the way
    // the platform fails it.
    const methods = MethodChannel(
      'dev.steenbakker.mobile_scanner/scanner/method',
    );
    const events = EventChannel('dev.steenbakker.mobile_scanner/scanner/event');
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        methods,
        (call) async => throw PlatformException(code: 'MOBILE_SCANNER_GENERIC'),
      )
      ..setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(methods, null)
        ..setMockStreamHandler(events, null);
    });
    try {
      await _pump(
        tester,
        LoyaltyScanCapture(
          busy: false,
          onCaptured: ({token, phone}) async => got.add(phone),
        ),
      );
      // Let the platform call fail for real, then draw what it left.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(CameraUnavailablePanel), findsOneWidget);
      expect(find.text(coreWord('loyalty.use_phone')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
