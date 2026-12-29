/// "Till closed", the blind close (Release D, A1): what a till shows after it
/// closes when its rule is `hide`. Only the teller's OWN count (the amount
/// they typed), never the expected cash or the difference, and no Print: the
/// full report stays in the dashboard for the manager.
library;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart' show TillView;

/// The small sheet shown in place of the Z report. [countedMinor] is what the
/// teller counted, in minor units, exactly as the close sent it.
class TillClosedSheet extends ConsumerWidget {
  /// Creates the sheet.
  const TillClosedSheet({required this.countedMinor, this.till, super.key});

  /// The till that just closed, read before the close: whose it was, where and
  /// since when. Nothing here says what the drawer should have held.
  final TillView? till;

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
    final branch = bridge.deviceConfig().branchName?.trim() ?? '';
    final till = this.till;
    // Scrolls when large letters outgrow a short window.
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xl,
        children: [
          Row(
            spacing: Space.lg,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.successBg,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: Metrics.glyphTileLarge,
                  child: Center(
                    child: MadarGlyphIcon(
                      MadarGlyph.checkCircle,
                      size: IconSize.xl,
                      color: colors.success,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t('till.closed_blind_title'),
                      style: MadarType.h2.copyWith(color: colors.textPrimary),
                    ),
                    if (branch.isNotEmpty)
                      MadarClippedText(
                        branch,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.bodySm.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          MadarCard.column(
            children: [
              Text(
                t('till.closed_blind_counted'),
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  amount,
                  style: MadarType.moneyDisplay.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
              if (till != null) ...[
                const MadarHairline(),
                _Fact(label: t('till.teller'), value: till.tellerName),
                _Fact(
                  label: t('till.opened_at'),
                  value: MadarFormat.isolate(
                    bridge.formatStamp(rfc3339: till.openedAt),
                  ),
                ),
              ],
            ],
          ),
          Text(
            t('till.closed_blind_note'),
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

/// One fact about the closed till. The value drops under its label when both
/// do not fit on a line (large letters on a phone), so neither is cut.
class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: MadarSummaryLine.height),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.lg,
        children: [
          Text(
            label,
            style: MadarType.body.copyWith(color: colors.textSecondary),
          ),
          Text(
            MadarFormat.ltr(value),
            style: MadarType.money.copyWith(color: colors.textPrimary),
          ),
        ],
      ),
    );
  }
}
