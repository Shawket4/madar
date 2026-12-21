// The Printer sheet's USB choice: offered only where the till prints to USB,
// the iPad caption, the list and binding, the serial baud choice, and the
// Linux permission help. Plus the labels for a USB-bound till.
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_settings/feature_settings.dart';
import 'package:feature_settings/src/labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _kRule =
    'echo \'SUBSYSTEMS=="usb", ATTRS{idVendor}=="0fe6", '
    'ATTRS{idProduct}=="811e", MODE="0666"\' | sudo tee '
    '/etc/udev/rules.d/60-madar-printer.rules && sudo udevadm control '
    '--reload-rules && sudo udevadm trigger';

DeviceConfigView _cfg({
  String? transport,
  String? usbId,
  String? usbName,
  int? usbBaud,
  int? paper,
}) => DeviceConfigView(
  reconfiguring: false,
  configured: true,
  printerTransport: transport,
  printerUsbId: usbId,
  printerUsbName: usbName,
  printerUsbBaud: usbBaud,
  printerPaperDots: paper,
);

class _Bridge implements MadarBridge {
  _Bridge(this.config);

  DeviceConfigView config;
  final usbBound = <(String?, String?)>[];
  final bauds = <int?>[];

  @override
  Future<void> setDevicePrinterTransport({required String kind}) async {
    config = _cfg(transport: kind);
  }

  @override
  Future<void> setDevicePrinterUsb({String? id, String? name}) async {
    usbBound.add((id, name));
    config = _cfg(transport: 'usb', usbId: id, usbName: name);
  }

  @override
  Future<void> setDevicePrinterUsbBaud({int? baud}) async {
    bauds.add(baud);
  }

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
    if (name == #deviceConfig) return config;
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

class _Service extends PrinterService {
  // PrinterService's own field is private (`_bridge`), so a super parameter
  // could not share its name.
  // ignore: use_super_parameters
  _Service(
    MadarBridge bridge, {
    this.usb = true,
    this.bluetooth = false,
    this.ipad = false,
    this.linux = false,
    this.printers = const [],
  }) : super(bridge);

  final bool usb;
  final bool bluetooth;
  final bool ipad;
  final bool linux;
  final List<UsbPrinterInfo> printers;

  @override
  bool get usbSupported => usb;
  @override
  bool get bluetoothSupported => bluetooth;
  @override
  bool get usbNotOnThisDevice => ipad;
  @override
  bool get usbNeedsLinuxHelp => linux;
  @override
  bool get asksUsbPermission => false;
  @override
  Future<List<UsbPrinterInfo>> listUsbPrinters() async => printers;
}

const _receiptPrinter = UsbPrinterInfo(
  id: 'usb1;linux;printer;0fe6;811e;;',
  name: 'POS-80',
  kind: 'printer',
  vendorId: 0x0fe6,
  productId: 0x811e,
);
const _serialPrinter = UsbPrinterInfo(
  id: 'usb1;linux;serial;1a86;7523;;',
  name: 'CH340 serial',
  kind: 'serial',
);

Future<_Bridge> _open(
  WidgetTester tester, {
  required DeviceConfigView config,
  bool usb = true,
  bool ipad = false,
  bool linux = false,
  bool bluetooth = false,
  List<UsbPrinterInfo> printers = const [],
}) async {
  tester.view.physicalSize = const Size(1000, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final bridge = _Bridge(config);
  final container = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(bridge),
      printerServiceProvider.overrideWithValue(
        _Service(
          bridge,
          usb: usb,
          ipad: ipad,
          linux: linux,
          bluetooth: bluetooth,
          printers: printers,
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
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
  return bridge;
}

void main() {
  testWidgets('USB is offered where supported', (tester) async {
    await _open(tester, config: _cfg());
    expect(find.text('settings.printer_usb'), findsOneWidget);
    expect(find.text('settings.printer_lan'), findsOneWidget);
    expect(find.text('settings.printer_usb_not_on_ipad'), findsNothing);
  });

  testWidgets('on iPad there is no USB option, only the caption', (
    tester,
  ) async {
    await _open(tester, config: _cfg(), usb: false, ipad: true);
    expect(find.text('settings.printer_usb'), findsNothing);
    expect(find.text('settings.printer_usb_not_on_ipad'), findsOneWidget);
  });

  testWidgets('the list renders and picking binds the printer', (tester) async {
    final bridge = await _open(
      tester,
      config: _cfg(transport: 'usb'),
      printers: const [_receiptPrinter],
    );
    expect(find.text('POS-80'), findsOneWidget);
    expect(find.text('settings.printer_usb_kind_printer'), findsOneWidget);
    // Not a serial printer: no baud choice.
    expect(find.text('SETTINGS.PRINTER_USB_BAUD'), findsNothing);
    await tester.tap(find.text('POS-80'));
    await tester.pumpAndSettle();
    expect(bridge.usbBound, [(_receiptPrinter.id, 'POS-80')]);
  });

  testWidgets('the baud choice shows only for a serial printer', (
    tester,
  ) async {
    await _open(
      tester,
      config: _cfg(
        transport: 'usb',
        usbId: _serialPrinter.id,
        usbName: 'CH340 serial',
      ),
      printers: const [_serialPrinter],
    );
    expect(find.text('SETTINGS.PRINTER_USB_BAUD'), findsOneWidget);
    expect(find.text('9600'), findsOneWidget);
    expect(find.text('115200'), findsOneWidget);
  });

  testWidgets('the empty list says so', (tester) async {
    await _open(tester, config: _cfg(transport: 'usb'));
    expect(find.text('settings.printer_usb_none'), findsOneWidget);
  });

  testWidgets('Linux help shows the exact command and the udev rule', (
    tester,
  ) async {
    const needs = UsbPrinterInfo(
      id: 'usb1;linux;printer;0fe6;811e;;/dev/usb/lp0',
      name: 'POS-80',
      kind: 'printer',
      vendorId: 0x0fe6,
      productId: 0x811e,
      path: '/dev/usb/lp0',
      needsPermission: true,
    );
    await _open(
      tester,
      config: _cfg(transport: 'usb', usbId: needs.id, usbName: needs.name),
      linux: true,
      printers: const [needs],
    );
    expect(find.text('settings.printer_usb_linux_fix'), findsOneWidget);
    expect(find.text(r'sudo usermod -aG lp,dialout $USER'), findsOneWidget);
    expect(find.text('settings.printer_usb_linux_udev'), findsOneWidget);
    expect(find.text(_kRule), findsOneWidget);
  });

  testWidgets('a printer written straight over USB gets only the udev rule', (
    tester,
  ) async {
    // /dev/bus/usb belongs to no group: the lp/dialout command cannot open it.
    const needs = UsbPrinterInfo(
      id: 'usb1;linux;vendor;0fe6;811e;;usb:1-2',
      name: 'POS-80',
      kind: 'vendor',
      vendorId: 0x0fe6,
      productId: 0x811e,
      path: 'usb:1-2',
      needsPermission: true,
    );
    await _open(
      tester,
      config: _cfg(transport: 'usb', usbId: needs.id, usbName: needs.name),
      linux: true,
      printers: const [needs],
    );
    expect(find.text('settings.printer_usb_linux_rule'), findsOneWidget);
    expect(find.text(_kRule), findsOneWidget);
    expect(find.text('settings.printer_usb_linux_fix'), findsNothing);
    expect(find.text(r'sudo usermod -aG lp,dialout $USER'), findsNothing);
  });

  testWidgets('no Linux help when the printer is usable', (tester) async {
    await _open(
      tester,
      config: _cfg(transport: 'usb', usbId: _receiptPrinter.id),
      linux: true,
      printers: const [_receiptPrinter],
    );
    expect(find.text('settings.printer_usb_linux_fix'), findsNothing);
  });

  group('labels', () {
    test('the udev rule is built from the vendor and product ids', () {
      expect(linuxUsbUdevCommand(vendorId: 0x0fe6, productId: 0x811e), _kRule);
      expect(
        linuxUsbUdevCommand(vendorId: 0x1, productId: 0x2),
        contains('ATTRS{idVendor}=="0001", ATTRS{idProduct}=="0002"'),
      );
      expect(
        linuxUsbUdevCommand(),
        contains('KERNEL=="lp[0-9]*|ttyUSB[0-9]*|ttyACM[0-9]*", MODE="0666"'),
      );
    });

    test('printerBound for usb needs the id; lan and bluetooth unchanged', () {
      expect(printerBound(_cfg(transport: 'usb')), isFalse);
      expect(printerBound(_cfg(transport: 'usb', usbId: 'x')), isTrue);
      expect(
        printerBound(
          const DeviceConfigView(
            reconfiguring: false,
            configured: true,
            printerHost: '10.0.0.5',
          ),
        ),
        isTrue,
      );
      expect(
        printerBound(
          const DeviceConfigView(
            reconfiguring: false,
            configured: true,
            printerTransport: 'bluetooth',
            printerBtAddress: 'AA',
          ),
        ),
        isTrue,
      );
    });

    test('paper: usb 80 mm unless pinned; bluetooth 58, lan 80', () {
      expect(effectivePaperDots(_cfg(transport: 'usb')), paperDots80);
      expect(
        effectivePaperDots(_cfg(transport: 'usb', paper: paperDots58)),
        paperDots58,
      );
      expect(
        effectivePaperDots(
          const DeviceConfigView(
            reconfiguring: false,
            configured: true,
            printerTransport: 'bluetooth',
          ),
        ),
        paperDots58,
      );
      expect(effectivePaperDots(_cfg()), paperDots80);
    });

    test('the summary names USB', () {
      final bridge = _Bridge(_cfg());
      expect(
        printerSummary(bridge, _cfg(transport: 'usb', usbId: 'x')),
        'settings.printer_epson · settings.printer_usb · '
        'settings.printer_paper_80',
      );
    });
  });
}
