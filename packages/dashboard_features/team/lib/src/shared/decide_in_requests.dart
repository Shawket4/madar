/// What waits is decided in one place, Requests: every other page says so and
/// leads there (the web's `WaitingLink`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class DecideInRequests extends ConsumerWidget {
  const DecideInRequests({required this.section, super.key});

  /// Waiting's filter: `money` or `shifts`.
  final String section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final to = '/staff/requests?tab=waiting&section=$section';
    return DashButton(
      label: ref.watch(tProvider)('dawam.decideInRequests'),
      size: DashButtonSize.compact,
      variant: DashButtonVariant.outline,
      to: to,
      onPressed: () => context.go(to),
    );
  }
}
