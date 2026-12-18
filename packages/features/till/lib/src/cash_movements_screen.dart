/// Cash in / out as its own page — pushed from the Till, on the spec's form
/// width (docs/design/SPEC.md §3): the record form and the till's ledger
/// ([CashInOutPanel]), leading-aligned under the header, the amount focused.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart' show openCashDrawer;
import 'package:feature_till/src/cash_in_out_panel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart'
    show MadarError, MadarErrorMessage;

/// The open till's cash in / out, pushed over the shell. The header's back
/// pops it; the shell hand-off after a recorded movement happens inside
/// `CashMovementsNotifier`.
class CashMovementsScreen extends ConsumerWidget {
  /// Creates the cash in/out screen.
  const CashMovementsScreen({super.key});

  /// Record the press (who, when, which till: the owner sees every opening
  /// with no sale behind it on the till's report), then pop the drawer. The
  /// record is queued, so no connection is needed; with no till open here it
  /// is filed under this device's last till. If it still cannot be recorded
  /// the drawer opens anyway (a till must work) and the person is told why,
  /// never silently (review round 1, S4).
  static Future<void> _openDrawer(WidgetRef ref) async {
    final bridge = ref.bridge;
    try {
      await bridge.recordDrawerOpen();
    } on MadarError catch (e) {
      ref
          .read(appToastProvider.notifier)
          .show(
            bridge.humanMessage(e),
            tone: ChipTone.warning,
            icon: 'exclamationmark.triangle',
          );
    }
    await openCashDrawer(bridge, ref.read(printerServiceProvider));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MadarPageScaffold(
      title: ref.bridge.tr(key: 'cash.title'),
      width: MadarContentWidth.form,
      // The drawer on its own (TILL-4): change for a float, a note swapped,
      // a drawer that did not pop for a sale. Every cash movement recorded
      // here opens it too.
      actions: [
        MadarButton(
          label: ref.bridge.tr(key: 'cash.open_drawer'),
          glyph: MadarGlyph.banknote,
          size: MadarButtonSize.compact,
          onTap: () => unawaited(_openDrawer(ref)),
        ),
      ],
      body: const SingleChildScrollView(
        padding: EdgeInsetsDirectional.only(bottom: Space.xl),
        child: CashInOutPanel(autofocusAmount: true),
      ),
    );
  }
}
