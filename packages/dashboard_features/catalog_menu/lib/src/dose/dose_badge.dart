/// The quiet mark on a choice whose amount the cashier sets: "Dose 0–20 g".
/// With [details] (the Choices page), also "Optional" and how many named stops
/// the organisation gave its dial.
library;

import 'package:dashboard_api/dashboard_api.dart' show GroupAmount;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dose_model.dart';

class DoseBadge extends ConsumerWidget {
  const DoseBadge(this.rule, {this.details = false, super.key});

  final GroupAmount rule;
  final bool details;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final range = doseRange(rule, amountText(ref.watch(formatProvider)));
    final stops = rule.stops?.length ?? 0;
    return Wrap(
      spacing: Space.xs + DashMetrics.hair,
      runSpacing: Space.xs,
      children: [
        DashBadge(t('menu.dose.badge', args: {'range': range}), outline: true),
        if (details && (rule.optional ?? false))
          DashBadge(t('menu.dose.optional'), outline: true),
        if (details && stops > 0)
          DashBadge(t('menu.dose.stopsBadge', count: stops), outline: true),
      ],
    );
  }
}
