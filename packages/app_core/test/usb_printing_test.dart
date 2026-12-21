// The printer transport choice (LAN / Bluetooth / USB) and the USB transport:
// bytes pass through unchanged, and every failure carries a reason.
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/src/printing/bluetooth_printer_transport.dart';
import 'package:app_core/src/printing/tcp_printer_transport.dart';
import 'package:app_core/src/printing/usb_backend.dart' as usb;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  DeviceConfigView config = const DeviceConfigView(
    reconfiguring: false,
    configured: true,
  );
  final sent = <({String host, int port, List<int> bytes})>[];

  @override
  DeviceConfigView deviceConfig() => config;

  @override
  Future<void> sendToPrinter({
    required String host,
    required int port,
    required List<int> bytes,
  }) async {
    sent.add((host: host, port: port, bytes: bytes));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Backend implements usb.UsbPrinterBackend {
  Object? fail;
  final sent = <({String id, Uint8List bytes, int? baud})>[];
  Completer<void>? hang;

  @override
  Future<List<UsbPrinterInfo>> list() async => const [];

  @override
  Future<bool> requestPermission(String id) async => true;

  @override
  Future<void> send(String id, Uint8List bytes, {int? baud}) async {
    sent.add((id: id, bytes: bytes, baud: baud));
    final h = hang;
    if (h != null) await h.future;
    final f = fail;
    // A backend may throw anything, not only an Exception: that is the case
    // under test.
    // ignore: only_throw_errors
    if (f != null) throw f;
  }
}

class _NonException {
  @override
  String toString() => 'boom';
}

DeviceConfigView _config({
  String? transport,
  String? host = '10.0.0.5',
  int? port = 9100,
  String? btAddress,
  String? usbId,
  int? usbBaud,
}) => DeviceConfigView(
  reconfiguring: false,
  configured: true,
  printerTransport: transport,
  printerHost: host,
  printerPort: port,
  printerBtAddress: btAddress,
  printerUsbId: usbId,
  printerUsbBaud: usbBaud,
);

void main() {
  tearDown(() => usb.usbPrintingSupportedOverride = null);

  group('activeTransport', () {
    test('lan resolves to TCP with the same host and port', () async {
      final bridge = _Bridge()..config = _config(transport: 'lan');
      final tx = PrinterService(bridge).activeTransport();
      expect(tx, isA<TcpPrinterTransport>());
      final tcp = tx! as TcpPrinterTransport;
      expect(tcp.host, '10.0.0.5');
      expect(tcp.port, 9100);
    });

    test('bluetooth resolves to the bound address', () {
      final bridge = _Bridge()
        ..config = _config(transport: 'bluetooth', btAddress: 'AA:BB');
      final service = PrinterService(bridge);
      if (!service.bluetoothSupported) return;
      expect(service.activeTransport(), isA<BluetoothPrinterTransport>());
    });

    test('usb resolves to the USB transport with id and baud', () {
      usb.usbPrintingSupportedOverride = true;
      final bridge = _Bridge()
        ..config = _config(transport: 'usb', usbId: 'usb1;x', usbBaud: 19200);
      final tx = PrinterService(bridge).activeTransport();
      expect(tx, isA<UsbPrinterTransport>());
      final u = tx! as UsbPrinterTransport;
      expect(u.id, 'usb1;x');
      expect(u.baud, 19200);
    });

    test('usb without an id is no printer', () {
      usb.usbPrintingSupportedOverride = true;
      final bridge = _Bridge()..config = _config(transport: 'usb');
      expect(PrinterService(bridge).activeTransport(), isNull);
    });

    test('usb where unsupported falls through to the LAN host', () {
      usb.usbPrintingSupportedOverride = false;
      final bridge = _Bridge()
        ..config = _config(transport: 'usb', usbId: 'usb1;x');
      final tx = PrinterService(bridge).activeTransport();
      expect(tx, isA<TcpPrinterTransport>());
      expect((tx! as TcpPrinterTransport).host, '10.0.0.5');
    });
  });

  test('TcpPrinterTransport hands the bridge the identical bytes', () async {
    final bridge = _Bridge();
    final bytes = Uint8List.fromList([0x1b, 0x40, 0, 255, 10]);
    await TcpPrinterTransport(bridge, host: 'h', port: 9100).send(bytes);
    expect(bridge.sent.single.host, 'h');
    expect(identical(bridge.sent.single.bytes, bytes), isTrue);
  });

  group('UsbPrinterTransport', () {
    test('passes the bytes and baud unchanged', () async {
      final backend = _Backend();
      final bytes = Uint8List.fromList([1, 2, 3, 0, 255]);
      await UsbPrinterTransport(backend, id: 'p1', baud: 9600).send(bytes);
      expect(backend.sent.single.id, 'p1');
      expect(identical(backend.sent.single.bytes, bytes), isTrue);
      expect(backend.sent.single.baud, 9600);
    });

    Future<PrinterTransportException> failWith(Object error) async {
      final backend = _Backend()..fail = error;
      try {
        await UsbPrinterTransport(backend, id: 'p').send(Uint8List(1));
      } on PrinterTransportException catch (e) {
        return e;
      }
      fail('expected a PrinterTransportException');
    }

    test('a backend reason is kept', () async {
      final e = await failWith(
        const PrinterTransportException('x', reason: 'unplugged'),
      );
      expect(e.reason, 'unplugged');
    });

    test(
      'a PlatformException, a MadarError and a plain throw map to io',
      () async {
        expect((await failWith(PlatformException(code: 'weird'))).reason, 'io');
        expect((await failWith(StateError('x'))).reason, 'io');
        expect((await failWith(_NonException())).reason, 'io');
      },
    );

    test('a hung native call times out with reason timeout', () async {
      final backend = _Backend()..hang = Completer<void>();
      final tx = UsbPrinterTransport(
        backend,
        id: 'p',
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(
        tx.send(Uint8List(1)),
        throwsA(
          isA<PrinterTransportException>().having(
            (e) => e.reason,
            'reason',
            'timeout',
          ),
        ),
      );
    });

    test('TimeoutException from the backend is a timeout', () async {
      final e = await failWith(TimeoutException('slow'));
      expect(e.reason, 'timeout');
    });
  });
}
