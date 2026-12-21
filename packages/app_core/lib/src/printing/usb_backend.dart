/// The platform USB-printer backend behind `UsbPrinterTransport` and
/// `PrinterService`.
///
///   • Android → a native channel (`UsbPrinter.kt`): list, ask the user's
///     permission, write.
///   • Windows / Linux / macOS → the Rust bridge (`madar-usbprint`).
///   • iOS / anything else → none: an empty list, and a send throws
///     `unsupported`.
///
/// Every failure surfaces as a [PrinterTransportException] carrying a reason
/// (`unplugged|permission|busy|timeout|unsupported|io`).
library;

import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:app_core/src/printing/printer_transport.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:rust_bridge/rust_bridge.dart';

/// USB printer discovery + writes.
abstract interface class UsbPrinterBackend {
  /// The USB printers the OS shows right now.
  Future<List<UsbPrinterInfo>> list();

  /// Ask the user to allow access to [id]; true when granted (always true
  /// where the OS has no per-device prompt).
  Future<bool> requestPermission(String id);

  /// Write [bytes] UNCHANGED to the printer; [baud] only for serial ones.
  Future<void> send(String id, Uint8List bytes, {int? baud});
}

bool? _supportedOverride;

/// Test hook: pretend this platform does (true) or does not (false) print to
/// USB; null restores the real answer.
@visibleForTesting
// A setter takes its value positionally by definition.
// ignore: avoid_positional_boolean_parameters
set usbPrintingSupportedOverride(bool? value) => _supportedOverride = value;

/// Whether this platform prints to USB printers at all (never iOS).
bool get usbPrintingSupported =>
    _supportedOverride ??
    (Platform.isAndroid ||
        Platform.isWindows ||
        Platform.isLinux ||
        Platform.isMacOS);

/// The backend for this platform.
UsbPrinterBackend usbPrinterBackend(MadarBridge bridge) {
  if (Platform.isAndroid) return const AndroidUsbBackend();
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    return BridgeUsbBackend(bridge);
  }
  return const _NoUsbBackend();
}

/// Native Android channel — see `UsbPrinter.kt`.
class AndroidUsbBackend implements UsbPrinterBackend {
  const AndroidUsbBackend();

  static const MethodChannel _ch = MethodChannel('com.madar.madar/usb_printer');

  @override
  Future<List<UsbPrinterInfo>> list() async {
    try {
      final raw =
          await _ch.invokeMethod<List<Object?>>('list') ?? const <Object?>[];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map(
            (m) => UsbPrinterInfo(
              id: (m['id'] as String?) ?? '',
              name: (m['name'] as String?) ?? '',
              kind: (m['kind'] as String?) ?? 'printer',
              vendorId: (m['vendorId'] as num?)?.toInt(),
              productId: (m['productId'] as num?)?.toInt(),
              path: (m['path'] as String?) ?? '',
              needsPermission: !((m['hasPermission'] as bool?) ?? false),
            ),
          )
          .where((p) => p.id.isNotEmpty)
          .toList(growable: false);
    } on PlatformException catch (e) {
      throw _fromPlatform(e);
    }
  }

  @override
  Future<bool> requestPermission(String id) async {
    try {
      return await _ch.invokeMethod<bool>('requestPermission', {'id': id}) ??
          false;
    } on PlatformException catch (e) {
      throw _fromPlatform(e);
    }
  }

  @override
  Future<void> send(String id, Uint8List bytes, {int? baud}) async {
    try {
      await _ch.invokeMethod<void>('write', {
        'id': id,
        'bytes': bytes,
        'baud': baud,
      });
    } on PlatformException catch (e) {
      throw _fromPlatform(e);
    }
  }
}

const _kReasons = {
  'unplugged',
  'permission',
  'busy',
  'timeout',
  'unsupported',
  'io',
};

PrinterTransportException _fromPlatform(PlatformException e) {
  final reason = _kReasons.contains(e.code) ? e.code : 'io';
  return PrinterTransportException(
    'USB printer: ${e.message ?? e.code}',
    reason: reason,
  );
}

/// Desktop: the Rust core's USB module through the bridge.
class BridgeUsbBackend implements UsbPrinterBackend {
  const BridgeUsbBackend(this._bridge);

  final MadarBridge _bridge;

  @override
  Future<List<UsbPrinterInfo>> list() async {
    final views = await _bridge.usbPrinters();
    return views
        .map(
          (v) => UsbPrinterInfo(
            id: v.id,
            name: v.name,
            kind: v.kind,
            vendorId: v.vendorId,
            productId: v.productId,
            path: v.path,
            needsPermission: v.needsPermission,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<bool> requestPermission(String id) async => true;

  @override
  Future<void> send(String id, Uint8List bytes, {int? baud}) async {
    final result = await _bridge.usbPrinterSend(
      id: id,
      bytes: bytes,
      baud: baud,
    );
    if (result.ok) return;
    final reason = _kReasons.contains(result.reason) ? result.reason : 'io';
    throw PrinterTransportException(
      'USB printer: ${result.detail ?? reason}',
      reason: reason,
    );
  }
}

/// No USB printing (iOS): nothing listed, a write is refused.
class _NoUsbBackend implements UsbPrinterBackend {
  const _NoUsbBackend();

  @override
  Future<List<UsbPrinterInfo>> list() async => const [];

  @override
  Future<bool> requestPermission(String id) async => false;

  @override
  Future<void> send(String id, Uint8List bytes, {int? baud}) async {
    throw const PrinterTransportException(
      'USB printing is not supported on this device',
      reason: 'unsupported',
    );
  }
}
