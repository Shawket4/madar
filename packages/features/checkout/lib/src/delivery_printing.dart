import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:feature_checkout/src/kitchen_auto_print.dart';
import 'package:feature_checkout/src/receipt_printing.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The last delivery print job sent to each printer service.
final Expando<Future<void>> _lastJob = Expando('delivery print job');

/// Print a delivery order's paper: the kitchen's [chits], each to the printer
/// the core routed it to, then the [slip] for the bag.
///
/// One job at a time, in the order asked: three orders accepted in a row are
/// three whole sets of paper, never mixed on the printer. A paper that did not
/// print is said through [onFailure] and the rest still go. Resolves when this
/// job is done; callers need not wait. Never throws: printing never gates an
/// order.
Future<void> printDeliveryPaper(
  MadarBridge bridge,
  PrinterService printer, {
  required void Function(String message) onFailure,
  List<CartLineChit> chits = const [],
  ReceiptView? slip,
  Duration timeout = kPrintTimeout,
}) {
  final before = _lastJob[printer];
  Future<void> run() async {
    await before;
    await printKitchenChits(
      bridge,
      printer,
      chits,
      onFailure: onFailure,
      timeout: timeout,
    );
    if (slip == null) return;
    final result = await printReceiptView(
      bridge,
      printer,
      slip,
      kickDrawer: false,
      timeout: timeout,
    );
    if (result == PrintState.printed) return;
    try {
      onFailure(
        bridge.tr(
          key: result == PrintState.noPrinter
              ? 'printing.no_printer'
              : 'receipt.print_failed',
        ),
      );
      // Any failure: printing never gates an order.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      // A toast that cannot show changes nothing.
    }
  }

  return _lastJob[printer] = run();
}
