import 'package:app_core/app_core.dart';
import 'package:feature_checkout/src/kitchen_papers.dart';
import 'package:feature_checkout/src/receipt_printing.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// What a counter sale's kitchen chits are built from, read BEFORE Charge
/// clears the cart: the sale's line views, the ones the kitchen has not had
/// yet, and the two cart-level notes.
class AutoChitCapture {
  const AutoChitCapture({
    required this.lines,
    required this.dineIn,
    List<CartLineView>? unsent,
    this.orderNote,
    this.kitchenNote,
    this.tableLabel,
  }) : _unsent = unsent;

  /// Every line of the sale: what the Done card's Kitchen reprint prints.
  final List<CartLineView> lines;

  /// The lines "Send to kitchen" did not already send (or sent with another
  /// quantity): what prints by itself after the receipt. All of [lines]
  /// when none were sent.
  List<CartLineView> get unsentLines => _unsent ?? lines;
  final List<CartLineView>? _unsent;

  final bool dineIn;
  final String? orderNote;
  final String? kitchenNote;
  final String? tableLabel;
}

/// Read the cart a counter sale is about to take, for its chits. Null when
/// this till never prints them (its own "Never") or the read failed: the sale
/// must not notice either way.
Future<AutoChitCapture?> captureAutoChitCart(
  MadarBridge bridge, {
  required String? tableId,
  required bool dineIn,
  String? tableLabel,
}) async {
  try {
    if (bridge.kitchenChitOverride() == 'never') return null;
    final lines = await bridge.cartLines(tableId: tableId);
    if (lines.isEmpty) return null;
    return AutoChitCapture(
      lines: lines,
      // A cart already sent to the kitchen ("Send to kitchen", printed or on
      // the screen) does not print the same chits again after the receipt; a
      // line added or changed since does.
      unsent: await bridge.cartLinesUnsentToKitchen(tableId: tableId),
      dineIn: dineIn,
      orderNote: await bridge.cartNote(tableId: tableId),
      kitchenNote: await bridge.cartKitchenNote(tableId: tableId),
      tableLabel: tableLabel,
    );
    // Capturing is best effort: a failed read is a sale without auto chits.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return null;
  }
}

/// Ask the core for the sale's chits (empty when the rule is off for this
/// till, or the branch routes nothing to paper). Never throws.
///
/// By default the lines the kitchen has not had yet, as they print by
/// themselves after the receipt. [reprint]: every line of the sale, headed as
/// a reprint, for the Done card's Kitchen button (a deliberate tap for a lost
/// or smudged chit), also when "Send to kitchen" had already sent them all.
Future<List<CartLineChit>> buildAutoKitchenChits(
  MadarBridge bridge,
  AutoChitCapture capture, {
  String? soldBy,
  bool reprint = false,
}) async {
  try {
    return await bridge.autoKitchenChits(
      lines: reprint ? capture.lines : capture.unsentLines,
      tableLabel: capture.tableLabel,
      dineIn: capture.dineIn,
      orderNote: capture.orderNote,
      kitchenNote: capture.kitchenNote,
      width: kReceiptChars,
      tillBrand: printerBrandOf(bridge.deviceConfig().printerBrand),
      soldBy: soldBy,
      reprint: reprint,
    );
    // Any failure: printing never gates the sale.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return const [];
  }
}

/// The sentence for a chit that did not print: names its station, or the
/// till printer when it had none.
String chitFailureText(MadarBridge bridge, CartLineChit chit) {
  final station = chit.target.stationName;
  return station == null
      ? bridge.tr(key: 'printing.chit_failed_till')
      : bridge
            .tr(key: 'printing.chit_failed_at')
            .replaceAll('{station}', station);
}

/// Send [chits] one after another, each to the printer the core routed it
/// to. A chit that fails is reported on its own through [onFailure] (its
/// words name the station) and the rest still go. Returns how many failed.
/// Never throws: printing never gates anything.
Future<int> printKitchenChits(
  MadarBridge bridge,
  PrinterService printer,
  List<CartLineChit> chits, {
  required void Function(String message) onFailure,
  Duration timeout = kPrintTimeout,
}) async {
  var failed = 0;
  for (final chit in chits) {
    var result = PrintState.failed;
    try {
      result = await printCartLineChit(bridge, printer, chit, timeout: timeout);
      // Any failure: printing never gates the sale.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      result = PrintState.failed;
    }
    if (result != PrintState.printed) {
      failed++;
      try {
        onFailure(chitFailureText(bridge, chit));
        // Any failure: printing never gates the sale.
        // ignore: avoid_catches_without_on_clauses
      } catch (_) {
        // A toast that cannot show changes nothing.
      }
    }
  }
  return failed;
}

/// The whole after-sale act: wait for the receipt job (whatever it ends as;
/// at once when there is none), then build and print the chits of the lines
/// the kitchen has not had yet. Resolves with what the Done card's Kitchen
/// reprint sends: EVERY kitchen line of the sale, headed as a reprint (also
/// when "Send to kitchen" had sent them all, so nothing printed by itself);
/// empty when the rule is off or nothing is kitchen-bound. Never throws.
///
/// [sale]: what was sold. Its papers are written down as it lands, before the
/// receipt, so an app closed in between leaves them to be offered; every chit
/// carries its number, which a cancelled slip names later.
Future<List<CartLineChit>> runAutoKitchenChits({
  required MadarBridge bridge,
  required PrinterService printer,
  required AutoChitCapture capture,
  required ReceiptView sale,
  required void Function(String message) onFailure,
  Future<PrintState>? receiptJob,
  String? soldBy,
  Duration timeout = kPrintTimeout,
}) async {
  try {
    await _keepPapers(bridge, capture, sale, soldBy);
    if (receiptJob != null) {
      try {
        await receiptJob;
        // Any failure: printing never gates the sale.
        // ignore: avoid_catches_without_on_clauses
      } catch (_) {
        // The receipt's own failure stays on the Done card.
      }
    }
    for (final lost in await printOwnKitchenPapers(bridge, printer)) {
      onFailure(chitFailureText(bridge, lost.chit));
    }
    return await buildAutoKitchenChits(
      bridge,
      capture,
      soldBy: soldBy,
      reprint: true,
    );
    // Any failure: printing never gates the sale.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return const [];
  }
}

/// A sale's papers that cannot be written down never touch the sale.
Future<void> _keepPapers(
  MadarBridge bridge,
  AutoChitCapture capture,
  ReceiptView sale,
  String? soldBy,
) async {
  try {
    await bridge.keepSalePapers(
      orderId: sale.localOrderId,
      orderRef: sale.orderRef ?? sale.displayNumber,
      lines: capture.lines,
      unsent: capture.unsentLines,
      tableLabel: capture.tableLabel,
      dineIn: capture.dineIn,
      orderNote: capture.orderNote,
      kitchenNote: capture.kitchenNote,
      soldBy: soldBy,
    );
    // Any failure: printing never gates the sale.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {}
}
