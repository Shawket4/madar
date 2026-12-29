import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/receipt_printing.dart';
import 'package:feature_checkout/src/receipt_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// State of the kitchen chit preview — the print-in-flight flag. How the
/// print went is said through the app's one toast ([sayChitPrint]), so it is
/// seen even when the sheet has closed by the time the printer answers.
@immutable
class ChitPreviewState {
  const ChitPreviewState({this.printing = false});

  final bool printing;
}

/// The chit preview's state holder — autoDispose, one per presented sheet.
/// [print] goes through [printCartLineChit], the same path as the cart line's
/// tap, then says how it went.
class ChitPreviewNotifier extends Notifier<ChitPreviewState> {
  bool _live = false;

  @override
  ChitPreviewState build() {
    _live = true;
    ref.onDispose(() => _live = false);
    return const ChitPreviewState();
  }

  void _set(ChitPreviewState s) {
    if (_live) state = s;
  }

  Future<void> print(CartLineChit chit) async {
    if (state.printing) return;
    final bridge = ref.read(bridgeProvider);
    final toasts = ref.read(appToastProvider.notifier);
    _set(const ChitPreviewState(printing: true));
    final result = await printCartLineChit(
      bridge,
      ref.read(printerServiceProvider),
      chit,
    );
    _set(const ChitPreviewState());
    sayChitPrint(toasts, bridge, result);
  }
}

/// One chit preview session per presented sheet.
final NotifierProvider<ChitPreviewNotifier, ChitPreviewState>
chitPreviewProvider = NotifierProvider.autoDispose(ChitPreviewNotifier.new);

/// Say how a chit print went, through the app's one toast — shared by the
/// cart line's tap, the cart's chit and the preview sheets, so they all say
/// the same thing.
void sayChitPrint(
  AppToastNotifier toasts,
  MadarBridge bridge,
  PrintState result, {
  String sentKey = 'printing.chit_sent',
}) {
  String tr(String key) => bridge.tr(key: key);
  switch (result) {
    case PrintState.printed:
      toasts.show(tr(sentKey), tone: ChipTone.success, icon: 'printer');
    case PrintState.noPrinter:
      toasts.show(
        tr('printing.no_printer'),
        tone: ChipTone.warning,
        icon: 'printer',
      );
    case PrintState.failed || PrintState.idle || PrintState.printing:
      toasts.show(
        tr('printing.failed'),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
  }
}

/// Preview of one cart line's kitchen chit with Print + Done — the same
/// preview frame as the receipt. Pure-DATA param: the core-built [chit].
class KitchenChitSheet extends ConsumerWidget {
  const KitchenChitSheet({required this.chit, super.key});

  final CartLineChit chit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final preview = ref.watch(chitPreviewProvider);
    final notifier = ref.read(chitPreviewProvider.notifier);
    return PrintPreviewFrame(
      title: bridge.tr(key: 'printing.chit_preview'),
      printLabel: bridge.tr(key: 'printing.chit'),
      printing: preview.printing,
      onPrint: () => unawaited(notifier.print(chit)),
      paper: Center(child: KitchenChitPaper(lines: chit.preview)),
    );
  }
}

/// State of the whole-cart kitchen chit preview — mirrors [ChitPreviewState].
@immutable
class CartChitPreviewState {
  const CartChitPreviewState({this.printing = false});

  final bool printing;
}

/// The whole-cart chit preview's state holder. [print] goes through
/// [printCartKitchenChit] and, on success, tells the core it is on paper —
/// exactly what the cart-level tap does.
class CartChitPreviewNotifier extends Notifier<CartChitPreviewState> {
  bool _live = false;

  /// This sheet's paper came out: the next is another one, which says so.
  bool _printed = false;

  @override
  CartChitPreviewState build() {
    _live = true;
    ref.onDispose(() => _live = false);
    return const CartChitPreviewState();
  }

  void _set(CartChitPreviewState s) {
    if (_live) state = s;
  }

  /// [start] false: this cart's paper is printing already, perhaps for the order
  /// before this one; [end] when this one is done, the sheet closed or not.
  Future<void> print(
    CartKitchenChit chit, {
    String? tableId,
    bool Function()? start,
    void Function()? end,
  }) async {
    if (state.printing || !(start?.call() ?? true)) return;
    final bridge = ref.read(bridgeProvider);
    final toasts = ref.read(appToastProvider.notifier);
    _set(const CartChitPreviewState(printing: true));
    PrintState result;
    try {
      final slip = chit.slip;
      result = await printCartKitchenChit(
        ref.read(printerServiceProvider),
        _printed
            ? await buildCartKitchenChit(
                bridge,
                tableId: tableId,
                dineIn: slip.serviceMode == 'dine_in',
                tableLabel: slip.tableLabel,
                ticketRef: slip.ticketRef,
              )
            : chit,
      );
      if (result == PrintState.printed) {
        _printed = true;
        // What it carried is sent: the automatic chits after the receipt leave
        // it out, so no line reaches the kitchen twice.
        await bridge.cartMarkKitchenSent(tableId: tableId);
      }
    } on Object {
      result = PrintState.failed;
    } finally {
      end?.call();
    }
    _set(const CartChitPreviewState());
    sayChitPrint(toasts, bridge, result);
  }
}

/// One whole-cart chit preview session per presented sheet.
final NotifierProvider<CartChitPreviewNotifier, CartChitPreviewState>
cartChitPreviewProvider = NotifierProvider.autoDispose(
  CartChitPreviewNotifier.new,
);

/// Preview of the WHOLE cart's kitchen chit with Print + Done. Pure-DATA
/// params: the core-built [chit] and the [tableId] it was built for.
class CartKitchenChitSheet extends ConsumerWidget {
  const CartKitchenChitSheet({
    required this.chit,
    this.tableId,
    this.start,
    this.end,
    super.key,
  });

  final CartKitchenChit chit;
  final String? tableId;

  /// See [CartChitPreviewNotifier.print].
  final bool Function()? start;
  final void Function()? end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final preview = ref.watch(cartChitPreviewProvider);
    final notifier = ref.read(cartChitPreviewProvider.notifier);
    return PrintPreviewFrame(
      title: bridge.tr(key: 'printing.cart_chit_preview'),
      printLabel: bridge.tr(key: 'printing.cart_chit'),
      printing: preview.printing,
      onPrint: () => unawaited(
        notifier.print(chit, tableId: tableId, start: start, end: end),
      ),
      paper: Center(child: KitchenChitPaper(lines: chit.preview)),
    );
  }
}

/// Paper metrics — the receipt paper's card.
const double _paperMaxWidth = 360;
const double _paperRadius = 10;
const double _paperPad = 18;

/// The chit on white paper: the core's lines, as they print.
class KitchenChitPaper extends StatelessWidget {
  const KitchenChitPaper({required this.lines, super.key});

  final List<ChitLineView> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: _paperMaxWidth),
      padding: const EdgeInsetsDirectional.all(_paperPad),
      decoration: BoxDecoration(
        color: Paper.paper,
        borderRadius: BorderRadius.circular(_paperRadius),
        border: Border.all(color: Paper.rule),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          for (final l in lines)
            MadarClippedText(
              l.text,
              textAlign: l.centered ? TextAlign.center : TextAlign.start,
              maxLines: 1,
              overflow: TextOverflow.clip,
              softWrap: false,
              style: (l.large ? MadarType.h3 : MadarType.bodySm).copyWith(
                color: Paper.ink,
                fontWeight: l.bold ? FontWeight.w800 : FontWeight.w400,
              ),
            ),
        ],
      ),
    );
  }
}
