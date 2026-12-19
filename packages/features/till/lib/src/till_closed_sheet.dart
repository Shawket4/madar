/// "Till closed", the blind close (Release D, A1): what a till shows after it
/// closes when its rule is `hide`. Only the teller's OWN count (the amount
/// they typed), never the expected cash or the difference, and no Print: the
/// full report stays in the dashboard for the manager.
library;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The small sheet shown in place of the Z report. [countedMinor] is what the
/// teller counted, in minor units, exactly as the close sent it.
class TillClosedSheet extends ConsumerWidget {
  /// Creates the sheet.
  const TillClosedSheet({required this.countedMinor, super.key});

  /// The counted drawer, minor units.
  final int countedMinor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final amount = bridge.formatMoney(
      minor: countedMinor,
      currency: bridge.currentSession()?.currencyCode ?? '',
      signed: false,
    );
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Center(
            child: MadarGlyphIcon(
              MadarGlyph.checkCircle,
              size: IconSize.xxl,
              color: colors.accent,
            ),
          ),
          Text(
            t('till.closed_blind_title'),
            textAlign: TextAlign.center,
            style: MadarType.h3.copyWith(color: colors.textPrimary),
          ),
          Text(
            t('till.closed_blind_counted'),
            textAlign: TextAlign.center,
            style: MadarType.body.copyWith(color: colors.textSecondary),
          ),
          Text(
            amount,
            textAlign: TextAlign.center,
            style: MadarType.moneyDisplay.copyWith(color: colors.textPrimary),
          ),
          Text(
            t('till.closed_blind_note'),
            textAlign: TextAlign.center,
            style: MadarType.bodySm.copyWith(color: colors.textSecondary),
          ),
          MadarButton(
            label: t('common.done'),
            onTap: () => MadarSheet.close<void>(context),
          ),
        ],
      ),
    );
  }
}
