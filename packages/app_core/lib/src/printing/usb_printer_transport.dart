/// USB transport: hands the core's ESC/POS bytes, unchanged, to a
/// [UsbPrinterBackend]. Every failure becomes a [PrinterTransportException]
/// with a reason, and a hung native call can never hang a print.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/src/printing/printer_transport.dart';
import 'package:app_core/src/printing/usb_backend.dart';

/// What a send may take on top of its bytes' own time on a serial wire
/// ([UsbPrinterTransport.send]); this only catches a call that never returns.
const Duration kUsbSendTimeout = Duration(seconds: 90);

/// Sends to one bound USB printer.
class UsbPrinterTransport implements PrinterTransport {
  const UsbPrinterTransport(
    this._backend, {
    required this.id,
    this.baud,
    this.timeout = kUsbSendTimeout,
  });

  final UsbPrinterBackend _backend;
  final String id;
  final int? baud;
  final Duration timeout;

  @override
  Future<void> send(Uint8List bytes) async {
    // 10 bits a byte, at the speed the printer has when none is set (9600).
    final wire = Duration(seconds: bytes.length * 10 ~/ (baud ?? 9600));
    try {
      await _backend.send(id, bytes, baud: baud).timeout(timeout + wire);
    } on PrinterTransportException {
      rethrow;
    } on TimeoutException {
      throw const PrinterTransportException(
        'USB printer timed out',
        reason: 'timeout',
      );
    } on Object catch (e) {
      throw PrinterTransportException('USB print failed: $e', reason: 'io');
    }
  }
}
