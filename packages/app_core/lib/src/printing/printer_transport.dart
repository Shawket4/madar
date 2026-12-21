/// The provider-agnostic print transport boundary.
///
/// The Rust core produces the COMPLETE ESC/POS buffer — layout, Arabic as a
/// raster image, the cut, the cash-drawer kick — and hands Dart a `Uint8List`.
/// A [PrinterTransport] is a dumb pipe: it opens its link and writes those
/// bytes UNCHANGED. Bluetooth is the transport today; raw-TCP/Wi‑Fi is another;
/// a new one drops in behind this interface without touching the core or any
/// call site.
library;

import 'dart:typed_data';

/// A destination for pre-rendered ESC/POS bytes. Implementations connect on
/// demand and transmit the bytes verbatim — they never generate tickets, text,
/// or images of their own (that would fight the core's output).
// One method by design: this is the transport strategy seam (Bluetooth, TCP,
// and future providers), not a candidate for a top-level function.
abstract interface class PrinterTransport {
  /// Transmit a complete ESC/POS buffer, connecting if needed. Throws on any
  /// failure (not connected, out of range, out of paper, write rejected) so the
  /// caller can surface a print failure.
  Future<void> send(Uint8List bytes);
}

/// A paired Bluetooth printer offered in Settings. The underlying plugin's
/// device type never leaks past this package — features see only this.
class BtDevice {
  const BtDevice({required this.name, required this.address});

  /// Human label (falls back to the address when the OS reports no name).
  final String name;

  /// The bonded device's MAC address — the stable id we persist and connect by.
  final String address;
}

/// A USB printer offered in Settings. Features see only this: never the
/// bridge's view type or the Android channel's maps.
class UsbPrinterInfo {
  const UsbPrinterInfo({
    required this.id,
    required this.name,
    required this.kind,
    this.vendorId,
    this.productId,
    this.path = '',
    this.needsPermission = false,
  });

  /// The stable printer id (`usb1;...`) we persist and print by.
  final String id;

  /// Human label.
  final String name;

  /// `printer` | `vendor` | `serial` | `queue`.
  final String kind;

  final int? vendorId;
  final int? productId;

  /// The OS path / device name (diagnostics only).
  final String path;

  /// True when the OS will not let Madar use it yet (Android grant, Linux
  /// device permissions).
  final bool needsPermission;

  /// A serial-bridge printer: the baud choice applies.
  bool get isSerial => kind == 'serial';
}

/// A print-transport failure, carrying a short human reason for logs/toasts.
class PrinterTransportException implements Exception {
  const PrinterTransportException(this.message, {this.reason});

  final String message;

  /// USB only: `unplugged|permission|busy|timeout|unsupported|io`. Null for
  /// the TCP and Bluetooth failures.
  final String? reason;

  @override
  String toString() => 'PrinterTransportException: $message';
}
