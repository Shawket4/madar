import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// A till closes with riders still out: say who has how many orders and how
/// much. It never blocks, since the next till takes their money. True to go
/// on closing (nobody is out, or "Close anyway"), false to go back.
Future<bool> confirmRidersOutBeforeClose(
  BuildContext context,
  WidgetRef ref,
) async {
  if (kEdition) return true;
  final out = [
    for (final r in ref.read(ridersProvider))
      if (r.ordersOut > 0) r,
  ];
  if (out.isEmpty) return true;
  final go = await showMadarSheet<bool>(
    context,
    size: SheetSize.hug,
    maxWidth: Responsive.sheetCompactMaxWidth,
    builder: (sheetContext) => RidersOutCloseWarning(
      riders: out,
      onBack: () => MadarSheet.close(sheetContext, false),
      onContinue: () => MadarSheet.close(sheetContext, true),
    ),
  );
  return go ?? false;
}

/// The warning itself: one line per rider.
class RidersOutCloseWarning extends ConsumerWidget {
  const RidersOutCloseWarning({
    required this.riders,
    required this.onBack,
    required this.onContinue,
    super.key,
  });

  final List<RiderView> riders;
  final VoidCallback onBack;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    String line(RiderView r) => bridge
        .tr(key: 'till.riders_out')
        .replaceAll('{name}', r.name)
        .replaceAll(
          '{orders}',
          bridge
              .trCount(key: 'riders.n_orders', n: r.ordersOut)
              .replaceAll('{count}', '${r.ordersOut}'),
        )
        .replaceAll(
          '{amount}',
          MadarFormat.money(
            r.cashMinor,
            currency: currency,
            locale: MadarFormat.localeOf(context),
          ),
        );
    // Only the names scroll: the buttons are always there to press.
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            bridge.tr(key: 'riders.with'),
            style: MadarType.h3.copyWith(color: colors.textPrimary),
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [
                  for (final r in riders)
                    Text(
                      line(r),
                      key: ValueKey('rider-out:${r.id}'),
                      style: MadarType.body.copyWith(color: colors.textPrimary),
                    ),
                ],
              ),
            ),
          ),
          Text(
            bridge.tr(key: 'till.riders_out_body'),
            style: MadarType.body.copyWith(color: colors.textSecondary),
          ),
          MadarButton(
            label: bridge.tr(key: 'till.held_open_back'),
            onTap: onBack,
          ),
          MadarButton(
            label: bridge.tr(key: 'till.held_open_continue'),
            variant: MadarButtonVariant.secondary,
            onTap: onContinue,
          ),
        ],
      ),
    );
  }
}
