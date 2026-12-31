import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/receipt_printing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Whether this device has a printer of its own.
bool hasOwnPrinter(PrinterService printer) => printer.activeTransport() != null;

/// What the core is asked for when a whole-cart chit did not come out: the
/// dishes of it whose order was sold or put on a bill meanwhile (`FAILED_CHIT`
/// in the core's `kitchen_papers.rs`).
const kFailedChit = 'failed-chit';

/// The same when no printer was asked for it (`UNSENT_CHIT` there).
const kUnsentChit = 'unsent-chit';

/// The whole-cart chits at the printer now, and whether the last one failed.
final Set<Future<PrintState>> _chits = {};
bool _chitFailed = false;

/// Print the whole cart's chit and tell the core that it came out, so nothing on
/// it reaches the kitchen twice. The order may be sold or put on a bill before
/// the printer is done: [printOwnKitchenPapers] waits for this.
Future<PrintState> printCartToKitchen(
  MadarBridge bridge,
  PrinterService printer,
  Future<CartKitchenChit> Function() build, {
  String? tableId,
}) async {
  Future<PrintState> run() async {
    try {
      final result = await printCartKitchenChit(printer, await build());
      if (result == PrintState.printed) {
        await bridge.cartMarkKitchenSent(tableId: tableId);
      }
      return result;
      // Printing never throws at anybody.
    } on Object {
      return PrintState.failed;
    }
  }

  final job = run();
  _chits.add(job);
  final result = await job;
  _chitFailed = result == PrintState.failed;
  _chits.remove(job);
  return result;
}

/// Print what this device sent to the kitchen and has not printed yet: a
/// round, a sale's dishes, a cancelled slip. The core hands each paper out
/// once, so calling this twice prints nothing twice. A whole-cart chit still at
/// this device's printer comes first there: what is on it prints here only when
/// it fails, and says REPRINT. A section's own printer does not wait for it with
/// anything else. Returns the ones that did not come out. Never throws: printing
/// never gates anything.
Future<List<KitchenPaperView>> printOwnKitchenPapers(
  MadarBridge bridge,
  PrinterService printer,
) async {
  try {
    final brand = printerBrandOf(bridge.deviceConfig().printerBrand);
    List<KitchenPaperView> toPrint({required bool hasPrinter}) =>
        bridge.kitchenPapersToPrint(
          width: kReceiptChars,
          tillBrand: brand,
          hasPrinter: hasPrinter,
        );
    final lost = <KitchenPaperView>[];
    if (_chits.isNotEmpty) {
      // A printer on a cable may take a minute and a half to say it is stuck.
      final sections = printKitchenPapers(
        bridge,
        printer,
        toPrint(hasPrinter: false),
      );
      while (_chits.isNotEmpty) {
        await Future.wait(_chits.toList());
      }
      lost.addAll(await sections);
    }
    final hasPrinter = hasOwnPrinter(printer);
    final waited = bridge.kitchenPapersPrintHere(
      act: _chitFailed ? kFailedChit : kUnsentChit,
      width: kReceiptChars,
      tillBrand: brand,
      hasPrinter: hasPrinter,
    );
    if (waited.isNotEmpty) _chitFailed = false;
    return lost..addAll(
      await printKitchenPapers(bridge, printer, [
        ...waited,
        ...toPrint(hasPrinter: hasPrinter),
      ]),
    );
    // Any failure: printing never gates the sale.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return const [];
  }
}

/// Send [papers] one after another, each to the printer the core routed it to,
/// and tell the core which came out. A section's printer that is off does not
/// stop the rest (review S12): its dish goes to this device's own printer, in
/// that printer's brand. Returns the ones that printed nowhere.
Future<List<KitchenPaperView>> printKitchenPapers(
  MadarBridge bridge,
  PrinterService printer,
  List<KitchenPaperView> papers,
) async {
  final lost = <KitchenPaperView>[];
  for (final paper in papers) {
    var result = await printCartLineChit(bridge, printer, paper.chit);
    if (result != PrintState.printed && paper.chit.target.host != null) {
      result = await _onOwnPrinter(bridge, printer, paper.chit.chit);
    }
    if (result == PrintState.printed) {
      bridge.kitchenPaperPrinted(id: paper.id);
    } else {
      lost.add(paper);
    }
  }
  return lost;
}

Future<PrintState> _onOwnPrinter(
  MadarBridge bridge,
  PrinterService printer,
  KitchenSlip slip,
) async {
  try {
    final tx = printer.activeTransport();
    if (tx == null) return PrintState.failed;
    final brand = printerBrandOf(bridge.deviceConfig().printerBrand);
    await withinPrintTimeout(
      tx,
      tx.send(bridge.renderKitchenSlip(slip: slip, brand: brand)),
    );
    return PrintState.printed;
    // Every failure: a platform channel can throw an `Error`.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return PrintState.failed;
  }
}

/// The kitchen papers that did not print, on this device or another of the
/// shop. The core says when to look again, so nothing is polled.
class KitchenPapersNotifier extends Notifier<List<KitchenPapersDueView>> {
  Timer? _next;

  @override
  List<KitchenPapersDueView> build() {
    ref
      ..watch(kitchenTickProvider)
      ..onDispose(() => _next?.cancel());
    return _read();
  }

  List<KitchenPapersDueView> _read() {
    _next?.cancel();
    _next = null;
    try {
      final notice = ref
          .read(bridgeProvider)
          .kitchenPapersDue(
            hasPrinter: hasOwnPrinter(ref.read(printerServiceProvider)),
          );
      final next = notice.nextMs;
      if (next != null) {
        _next = Timer(
          Duration(milliseconds: next.clamp(250, 60000)),
          () => state = _read(),
        );
      }
      return notice.papers;
      // A notice that cannot be read is not worth an error on every screen.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return const [];
    }
  }

  /// Print it here. What fails is offered again.
  Future<void> printHere(String act) async {
    final bridge = ref.read(bridgeProvider);
    final printer = ref.read(printerServiceProvider);
    final papers = bridge.kitchenPapersPrintHere(
      act: act,
      width: kReceiptChars,
      tillBrand: printerBrandOf(bridge.deviceConfig().printerBrand),
      hasPrinter: hasOwnPrinter(printer),
    );
    state = _read();
    final lost = await printKitchenPapers(bridge, printer, papers);
    if (!ref.mounted) return;
    if (lost.isNotEmpty) {
      ref
          .read(appToastProvider.notifier)
          .show(
            bridge.tr(key: 'printing.failed'),
            tone: ChipTone.danger,
            icon: 'printer',
          );
    }
    state = _read();
  }

  /// The kitchen knows already: nobody is asked again, on any device.
  void letGo(String act) {
    ref.read(bridgeProvider).kitchenPapersLetGo(act: act);
    state = _read();
  }
}

/// See [KitchenPapersNotifier].
final kitchenPapersProvider =
    NotifierProvider<KitchenPapersNotifier, List<KitchenPapersDueView>>(
      KitchenPapersNotifier.new,
    );

/// "Table 5's round has not printed", with Print here and Not needed, over
/// whatever the app shows. One at a time, oldest first; nothing while all is
/// well.
class KitchenPapersHost extends ConsumerWidget {
  const KitchenPapersHost({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final due = ref.watch(kitchenPapersProvider);
    final papers = ref.read(kitchenPapersProvider.notifier);
    final bridge = ref.read(bridgeProvider);
    final first = due.firstOrNull;
    // Beside the words on a tablet; under them on a phone, which has no room.
    final phone = context.madarLayout.isPhone;
    final answers = first == null
        ? null
        : Wrap(
            alignment: WrapAlignment.end,
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              MadarButton(
                label: bridge.tr(key: 'kitchen.print_not_needed'),
                size: MadarButtonSize.compact,
                variant: MadarButtonVariant.secondary,
                onTap: () => papers.letGo(first.act),
              ),
              if (first.canPrint)
                MadarButton(
                  label: bridge.tr(key: 'kitchen.print_here'),
                  size: MadarButtonSize.compact,
                  onTap: () => unawaited(papers.printHere(first.act)),
                ),
            ],
          );
    return Column(
      children: [
        if (first != null)
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.all(Space.sm),
              // Over the screens, so no Material is above it: without one its
              // words are drawn underlined in yellow.
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  spacing: Space.sm,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    NoticeBanner(
                      text: first.words,
                      icon: 'printer',
                      trailing: phone ? null : answers,
                    ),
                    if (phone) ?answers,
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: first != null,
            // The same place in the tree either way: a notice that comes or
            // goes never remounts the screen under it.
            child: child,
          ),
        ),
      ],
    );
  }
}
