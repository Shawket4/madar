/// What a person is, in small: what they sign in to, where they stand.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'people.dart';

/// What someone can sign in to; nothing at all is said in words, not left
/// blank.
class PersonSignIns extends ConsumerWidget {
  const PersonSignIns(this.person, {super.key});
  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final all = signInsOf(person);
    if (all.isEmpty) {
      return Text(
        t('people.signIn_none'),
        style: DashType.body.copyWith(color: c.textSecondary),
      );
    }
    return Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        for (final s in all)
          DashStatusPill(label: t(s.key), icon: s.icon, small: true),
      ],
    );
  }
}

class PersonStatuses extends ConsumerWidget {
  const PersonStatuses(this.person, {super.key});
  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        for (final s in statusesOf(person))
          DashStatusPill(
            label: t(s.key),
            tone: switch (s) {
              PersonStatus.active => DashTone.success,
              PersonStatus.suspended => DashTone.warning,
              _ => DashTone.neutral,
            },
          ),
      ],
    );
  }
}

/// A note in a quiet box (a locked record).
class QuietNote extends StatelessWidget {
  const QuietNote(this.text, {this.icon, super.key});
  final String text;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      constraints: const BoxConstraints(maxWidth: DashMetrics.pageReading),
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: c.muted.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        spacing: Space.sm,
        children: [
          if (icon != null) DashIcon(icon!, color: c.textSecondary),
          Expanded(
            child: Text(
              text,
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
